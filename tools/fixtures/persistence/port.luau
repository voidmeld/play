--!strict

local Kernel = require("../../../src/kernel/store")
local Result = require("../../../src/kernel/result")

export type Fault = "dropped" | "lost"
export type Before = (kind: "read" | "update", key: string) -> ()
export type Scene = {
	read port: Kernel.Port,
	read process: (before: Before?) -> Kernel.Port,
	read values: { [string]: unknown },
	read updates: () -> number,
	read writes: () -> number,
	read failUpdate: (offset: number, how: Fault) -> (),
	read failReads: (matches: ((key: string) -> boolean)?) -> (),
	read misreport: (matches: ((key: string) -> boolean)?) -> (),
	read discard: (matches: ((key: string) -> boolean)?) -> (),
	read drop: (matches: ((key: string) -> boolean)?) -> (),
	read heal: () -> (),
	read seed: (key: string, value: unknown) -> (),
	read remove: (key: string) -> Result.Result<unknown>,
	read removals: () -> number,
}

local function stored(value: unknown): unknown
	if type(value) == "number" then
		assert(value == value and value ~= math.huge and value ~= -math.huge, "a store cannot hold a non-finite number")
		return value
	end
	if type(value) ~= "table" then
		assert(value == nil or type(value) == "boolean" or type(value) == "string", "a store holds only data")
		return value
	end
	assert(getmetatable(value) == nil, "a store cannot hold a table with a metatable")
	local count, highest = 0, 0
	local dense = true
	for key in value do
		count += 1
		if type(key) == "number" and key >= 1 and key == math.floor(key) then
			highest = math.max(highest, key)
		else
			dense = false
		end
	end
	local out: { [unknown]: unknown } = {}
	if dense and highest == count then
		for index, child in value do
			out[index] = stored(child)
		end
		return out
	end
	for key, child in value do
		assert(type(key) == "string" or type(key) == "number", "a store key is a string or a number")
		out[tostring(key)] = stored(child)
	end
	return out
end

local function new(): Scene
	local values: { [string]: unknown } = {}
	local updates, writes, failAt, removals = 0, 0, 0, 0
	local mode: Fault? = nil
	local unreadable: ((key: string) -> boolean)? = nil
	local misreported: ((key: string) -> boolean)? = nil
	local discarded: ((key: string) -> boolean)? = nil
	local dropped: ((key: string) -> boolean)? = nil

	local function process(before: Before?): Kernel.Port
		return {
			read = function(key: string): Result.Result<Kernel.Readback>
				if before ~= nil then
					before("read", key)
				end
				if unreadable ~= nil and unreadable(key) then
					return Result.fail("read_failed")
				end
				return Result.ok(stored(values[key]))
			end,
			update = function(key: string, transform: Kernel.Transform): Result.Result<Kernel.Readback>
				if before ~= nil then
					before("update", key)
				end
				updates += 1
				local failing = updates == failAt
				if (failing and mode == "dropped") or (dropped ~= nil and dropped(key)) then
					return Result.fail("store_failure")
				end
				local previous = stored(values[key])
				local nextValue = transform(stored(values[key]))
				if nextValue == nil then
					return Result.fail("callback_cancelled")
				end
				if discarded ~= nil and discarded(key) then
					return Result.ok(stored(nextValue))
				end
				values[key] = stored(nextValue)
				writes += 1
				if failing and mode == "lost" then
					return Result.fail("store_failure")
				end
				if misreported ~= nil and misreported(key) then
					return Result.ok(previous)
				end
				return Result.ok(stored(values[key]))
			end,
		}
	end

	return table.freeze({
		port = process(nil),
		process = process,
		values = values,
		updates = function(): number
			return updates
		end,
		writes = function(): number
			return writes
		end,
		failUpdate = function(offset: number, how: Fault)
			failAt, mode = updates + offset, how
		end,
		failReads = function(matches: ((key: string) -> boolean)?)
			unreadable = matches
		end,
		misreport = function(matches: ((key: string) -> boolean)?)
			misreported = matches
		end,
		discard = function(matches: ((key: string) -> boolean)?)
			discarded = matches
		end,
		drop = function(matches: ((key: string) -> boolean)?)
			dropped = matches
		end,
		heal = function()
			failAt, mode, unreadable, misreported, discarded, dropped = 0, nil, nil, nil, nil, nil
		end,
		seed = function(key: string, value: unknown)
			values[key] = stored(value)
		end,
		remove = function(key: string): Result.Result<unknown>
			if dropped ~= nil and dropped(key) then
				return Result.fail("store_failure")
			end
			local previous = values[key]
			values[key] = nil
			removals += 1
			return Result.ok(previous)
		end,
		removals = function(): number
			return removals
		end,
	})
end

export type API = { read new: typeof(new), read stored: typeof(stored) }
local api: API = { new = new, stored = stored }
return table.freeze(api)
