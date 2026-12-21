--!strict

local Value = require("@play/src/kernel/value")

local fields = { id = true, count = true, tags = true }

local function decode(raw: unknown): { id: string, count: number, tags: { unknown } }?
	local row = Value.record(raw, fields, true)
	if row == nil then
		return nil
	end
	local id, count, tags = Value.identifier(row.id, 16), Value.whole(row.count, 0, 99), Value.dense(row.tags, 4)
	if id == nil or count == nil or tags == nil then
		return nil
	end
	return Value.freezeDeep({ id = id, count = count, tags = tags })
end
local item = assert(decode({ id = "copper_ore", count = 3, tags = { "ore" } }))
assert(item.count == 3 and table.isfrozen(item.tags))
assert(decode({ id = "copper_ore", count = 3, tags = { "ore" }, extra = true }) == nil)
assert(decode({ id = "copper ore", count = 3, tags = {} }) == nil)

assert(decode({ id = "copper_ore", count = 2.5, tags = {} }) == nil)
assert(decode({ id = "copper_ore", count = 3, tags = { [1] = "a", [3] = "c" } }) == nil)
assert(decode({ id = "copper_ore", count = 3 }) == nil)
local virtual = setmetatable({ id = "copper_ore" }, { __index = { count = 3 } })
assert(Value.hasMetatable(virtual) and Value.record(virtual, fields) == nil)
local copied = assert(Value.raw(virtual))
assert(copied.id == "copper_ore" and copied.count == nil and not Value.hasMetatable(copied))
assert(Value.record(virtual, fields, false, false) ~= nil)
assert(Value.finite(0) and not Value.finite(math.huge) and not Value.finite(math.nan))
assert(Value.nonempty(" ") and not Value.nonempty(""))
assert(Value.opaque("raw text", 8) == "raw text" and Value.opaque("raw text!", 8) == nil)
assert(Value.whole(5, 0, 5) == 5 and Value.whole(6, 0, 5) == nil)
