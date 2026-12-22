--!strict

local Invitations = require("./invitations")
local Kernel = require("../../kernel/store")
local Leaderboard = require("./leaderboard")
local Pairing = require("./pairing")
local Result = require("../../kernel/result")

export type Store = Leaderboard.Store

local function fromKernel(port: Kernel.Port, keyFor: ((id: string) -> string)?): Store
	local function key(id: string): string
		return if keyFor ~= nil then keyFor(id) else id
	end
	local function get(id: string): (boolean, unknown)
		local result = port.read(key(id))
		if result.ok then
			return true, result.value
		end
		return false, nil
	end
	local function update(id: string, transform: (unknown) -> unknown?): (boolean, unknown)
		local cancelled = false
		local seen: unknown = nil
		local result = port.update(key(id), function(current: unknown): unknown
			local nextValue = transform(current)
			cancelled = nextValue == nil
			seen = current
			return nextValue
		end)
		if result.ok then
			return true, result.value
		end
		if cancelled and result.reason == "callback_cancelled" then
			return true, seen
		end
		return false, nil
	end
	return { get = get, update = update }
end

local function toKernel(store: Store): Kernel.Port
	local function read(key: string): Result.Result<Kernel.Readback>
		local ok, value = store.get(key)
		if ok then
			return Result.ok(value)
		end
		return Result.fail("read_failed")
	end
	local function update(key: string, transform: Kernel.Transform): Result.Result<Kernel.Readback>
		local cancelled = false
		local ok, value = store.update(key, function(current: unknown): unknown?
			local nextValue = transform(current)
			cancelled = nextValue == nil
			return nextValue
		end)
		if not ok then
			return Result.fail("store_failure")
		end
		if cancelled then
			return Result.fail("callback_cancelled")
		end
		return Result.ok(value)
	end
	return table.freeze({ read = read, update = update })
end

local function pairing<T>(store: Store, decode: (stored: unknown) -> T?): Pairing.Store<T>
	local function get(id: string): (boolean, T?)
		local ok, stored = store.get(id)
		if not ok then
			return false, nil
		end
		if stored == nil then
			return true, nil
		end
		local row = decode(stored)
		return row ~= nil, row
	end
	local function update(id: string, transform: (T?) -> T?): (boolean, T?)
		local unreadable = false
		local ok, stored = store.update(id, function(current: unknown): unknown?
			local row: T? = nil
			if current ~= nil then
				row = decode(current)
			end
			unreadable = current ~= nil and row == nil
			if unreadable then
				return nil
			end
			return transform(row)
		end)
		if not ok or unreadable then
			return false, nil
		end
		if stored == nil then
			return true, nil
		end
		local row = decode(stored)
		return row ~= nil, row
	end
	return { get = get, update = update }
end

local function invitations<T>(store: Store, open: (owner: number, stored: unknown) -> T?): Invitations.Store<T>
	local function read(owner: number): (T?, string)
		local ok, stored = store.get(tostring(owner))
		if not ok then
			return nil, "PERSISTENCE"
		end
		local box = open(owner, stored)
		if box == nil then
			return nil, "PERSISTENCE"
		end
		return box, "READY"
	end
	local function change(owner: number, mutate: (T) -> string?): (T?, string)
		local refusal: string? = nil
		local ok, stored = store.update(tostring(owner), function(current: unknown): unknown?
			local box = open(owner, current)
			if box == nil then
				refusal = "PERSISTENCE"
				return nil
			end
			refusal = mutate(box)
			if refusal ~= nil then
				return nil
			end
			return box
		end)
		if refusal ~= nil then
			return nil, refusal
		end
		if not ok then
			return nil, "PERSISTENCE"
		end
		local saved = open(owner, stored)
		if saved == nil then
			return nil, "PERSISTENCE"
		end
		return saved, "SAVED"
	end
	return { read = read, change = change }
end

export type API = {
	read fromKernel: typeof(fromKernel),
	read toKernel: typeof(toKernel),
	read pairing: typeof(pairing),
	read invitations: typeof(invitations),
}
local api: API = { fromKernel = fromKernel, toKernel = toKernel, pairing = pairing, invitations = invitations }
return table.freeze(api)
