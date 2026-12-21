--!strict

local Codec = require("@play/src/kernel/codec")
local Value = require("@play/src/kernel/value")

type Row = { schemaVersion: number, amount: number }

local copy = Codec.versioned({
	version = 2,
	fields = { schemaVersion = true, amount = true },
	required = true,
	decode = function(raw: Value.Raw): (Row?, string?)
		local amount = Value.whole(raw.amount, 0, 100)
		if amount == nil then
			return nil, "amount_invalid"
		end
		return { schemaVersion = 2, amount = amount }, nil
	end,
})
local row = assert(copy({ schemaVersion = 2, amount = 7 }))
assert(row.amount == 7)
assert(select(2, copy({ schemaVersion = 1, amount = 7 })) == "schema_unsupported")
local bound = Codec.storable({ maxEntries = 8, maxDepth = 2, maxString = 16, maxKey = 16, maxBytes = 64 })
local stored = bound(row)
assert(stored.ok and stored.value ~= row and Codec.equalData(stored.value, row))
local holed = bound({ [1] = "a", [3] = "c" })
assert(not holed.ok and holed.reason == "table_invalid")

assert(select(2, copy({ schemaVersion = 2, amount = 7, extra = true })) == "record_invalid")
assert(select(2, copy({ schemaVersion = 2, amount = 101 })) == "amount_invalid")
local projected, problem = Codec.project({ count = 0, extra = 1 }, "row_invalid", function(raw, need)
	return { count = need(Value.whole(raw.count, 0, 5), "count_invalid") }
end)
assert(projected ~= nil and projected.count == 0 and problem == nil)
local shared = { 1 }
local detached = Codec.copyData({ left = shared, right = shared })
assert(detached.ok and Codec.equalData(detached.value, { left = { 1 }, right = { 1 } }))
assert(not Codec.copyData(math.nan).ok)
assert(not Codec.equalData(math.nan, math.nan))
local long = bound("12345678901234567")
assert(not long.ok and long.reason == "string_exceeded")
