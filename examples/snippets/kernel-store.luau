--!strict

local Codec = require("@play/src/kernel/codec")
local Result = require("@play/src/kernel/result")
local Store = require("@play/src/kernel/store")
local Value = require("@play/src/kernel/value")

type Record = { revision: number, payload: string }
local function copy(value: unknown): (Record?, string?)
	local fields = Value.record(value, { revision = true, payload = true }, true)
	if fields == nil or type(fields.payload) ~= "string" then
		return nil, "record_invalid"
	end
	local revision = Value.whole(fields.revision, 0, 100)
	if revision == nil then
		return nil, "record_invalid"
	end
	return { revision = revision, payload = fields.payload }, nil
end
local values: { [string]: unknown } = {}
local port: Store.Port = {
	read = function(key: string): Result.Result<unknown>
		return Codec.copyData(values[key])
	end,
	update = function(key: string, transform: Store.Transform): Result.Result<unknown>
		local nextValue = transform(Result.unwrap(Codec.copyData(values[key])))
		if nextValue == nil then
			return Result.fail("callback_cancelled")
		end
		values[key] = nextValue
		return Codec.copyData(nextValue)
	end,
}
local now = 10
local function clock(): number
	return now
end

local codec: Store.Codec<Record> = {
	copy = copy,
	equal = function(left: Record, right: Record): boolean
		return left.revision == right.revision and left.payload == right.payload
	end,
}
local one: Record = { revision = 1, payload = "one" }
local two: Record = { revision = 2, payload = "two" }
local created = port.update("record", Store.compareAndSwap(false, one, one, codec))
assert(created.ok and Store.committed(created.value, one, codec).ok)
local swapped = port.update("record", Store.compareAndSwap(true, one, two, codec))
assert(swapped.ok and Result.unwrap(Store.committed(swapped.value, two, codec)).payload == "two")
local stale = port.update("record", Store.compareAndSwap(true, one, two, codec))
assert(not stale.ok and Store.confirm(port, "record", Codec.copyData(two)).ok)
local transact = Store.transactor(port, clock)
local stamped = transact("stamp", function(_current: unknown, at: number): (unknown, string?)
	return { at = at }, nil
end)
assert(stamped.ok and Codec.equalData(stamped.value, { at = 10 }))

assert(Result.reason(Store.committed(swapped.value, one, codec)) == "readback_conflict")
assert(Result.reason(Store.confirm(port, "record", Codec.copyData(one))) == "readback_mismatch")
assert(Store.confirm(port, "missing", Result.ok(nil)).ok)
local refused = transact("stamp", function(): (unknown, string?)
	return nil, "slot_taken"
end)
assert(Result.reason(refused) == "slot_taken" and Codec.equalData(values.stamp, { at = 10 }))
now = 5
local regressed = transact("stamp", function(_current: unknown, at: number): (unknown, string?)
	return { at = at }, nil
end)
assert(Result.reason(regressed) == "clock_invalid")
local tolerant = Store.transactor(port, clock, 5)
now = 10
assert(tolerant("stamp", function(_current: unknown, at: number): (unknown, string?)
	return { at = at }, nil
end).ok)
now = 7
local held = tolerant("stamp", function(_current: unknown, at: number): (unknown, string?)
	return { at = at }, nil
end)
assert(held.ok and Codec.equalData(held.value, { at = 10 }))
now = 4
local stepped = tolerant("stamp", function(_current: unknown, at: number): (unknown, string?)
	return { at = at }, nil
end)
assert(Result.reason(stepped) == "clock_invalid")
