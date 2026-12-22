--!strict

local Codec = require("./codec")
local Result = require("./result")
local Value = require("./value")

export type Readback = unknown
export type Transform = (unknown) -> unknown
export type Reader = { read read: (string) -> Result.Result<Readback> }
export type Writer = { read update: (string, Transform) -> Result.Result<Readback> }
export type Port = Reader & Writer
export type Codec<T> = Codec.Record<T>

local function compareAndSwap<T>(found: boolean, expected: T, desired: T, codec: Codec<T>): Transform
	return function(current: unknown): unknown
		if found then
			local prior = codec.copy(current)
			if prior == nil or not codec.equal(prior, expected) then
				return nil
			end
		elseif current ~= nil then
			return nil
		end
		return (codec.copy(desired))
	end
end

local function committed<T>(readback: Readback, expected: T, codec: Codec<T>): Result.Result<T>
	local value = codec.copy(readback)
	if value == nil or not codec.equal(value, expected) then
		return Result.fail("readback_conflict")
	end
	return Result.ok(value)
end

local function confirm(reader: Reader, key: string, expected: Result.Result<unknown>): Result.Result<Readback>
	if not expected.ok then
		return expected
	end
	local observed = reader.read(key)
	if not observed.ok then
		return observed
	end
	return if Codec.equalData(observed.value, expected.value) then observed else Result.fail("readback_mismatch")
end

export type Change = (current: unknown, now: number) -> (unknown, string?)
export type Transactor = (key: string, change: Change) -> Result.Result<Readback>

local function transactor(writer: Writer, clock: (() -> number)?, tolerance: number?): Transactor
	local slack = tolerance or 0
	assert(Value.finite(slack) and slack >= 0, "invalid clock tolerance")
	local last = 0
	return function(key: string, change: Change): Result.Result<Readback>
		local intended: unknown, refusal: string? = nil, nil
		local called, outcome = pcall(writer.update, key, function(current: unknown): unknown
			intended, refusal = nil, nil
			local now = if clock == nil then 0 else clock()
			if not Value.finite(now) or now < last - slack then
				refusal = "clock_invalid"
				return nil
			end
			now = math.max(now, last)
			last = now
			intended, refusal = change(current, now)
			if refusal ~= nil then
				intended = nil
			end
			return intended
		end)
		if not called or type(outcome) ~= "table" or outcome.ok ~= true then
			local reason = if called
					and type(outcome) == "table"
					and outcome.ok == false
				then Value.opaque(outcome.reason, 128)
				else nil
			return Result.fail(refusal or reason or "store_failed")
		end
		if refusal ~= nil then
			return Result.fail(refusal)
		end
		if intended == nil or not Codec.equalData(outcome.value, intended) then
			return Result.fail("readback_mismatch")
		end
		return Result.ok(outcome.value)
	end
end

export type API = {
	read compareAndSwap: typeof(compareAndSwap),
	read committed: typeof(committed),
	read confirm: typeof(confirm),
	read transactor: typeof(transactor),
}
local api: API = { compareAndSwap = compareAndSwap, committed = committed, confirm = confirm, transactor = transactor }
return table.freeze(api)
