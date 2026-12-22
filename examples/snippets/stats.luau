--!strict

local Stats = require("@play/src/core/stats")

local slots: { [string]: string } = { head = "head", hand = "weapon" }
local items: { [string]: unknown } = {
	cap = { slot = "head", stats = { armor = 100, vigor = 2 } },
	blade = { slot = "weapon", stats = { might = 26 } },
}
local function resolve(itemId: string): unknown
	return items[itemId]
end

local sheets = Stats.sheet.rules({
	keys = { "armor", "might", "vigor" },
	slotAccepts = function(slot: string, category: string): boolean
		return slots[slot] == category
	end,
	tier = { levels = 10, soft = { might = 20 }, overSoft = 0.5 },
	health = { base = 50, perLevel = 10, stat = "vigor" },
	armor = { stat = "armor", constant = 100 },
	values = { attack = { terms = { { stat = "might" } } } },
})
local sheet = sheets.forSubject({ level = 3, equipment = { head = "cap", hand = "blade" } }, resolve)
assert(sheet.total.might == 26 and sheet.effective.might == 23)
assert(sheet.maxHealth == 72 and sheet.mitigation == 0.5)
assert(sheets.value("attack", sheet.effective) == 23)
assert(sheets.mitigate(40, sheet.effective.armor) == 20)

assert(sheet.level == 3 and sheet.gear.armor == 100 and sheet.base.might == 0)
assert(sheets.tierOf(3) == 1 and sheets.tierOf(11) == 2)
local misplaced = sheets.forSubject({ level = 3, equipment = { head = "blade" } }, resolve)
assert(misplaced.total.might == 0 and misplaced.maxHealth == 70 and misplaced.mitigation == 0)
assert(sheets.forSubject({ level = "high" }, resolve).level == 1)
assert(sheets.mitigate(1, 100000) == 1 and sheets.mitigate(0, 0) == 0)
assert(not pcall(sheets.value, "unknown", sheet.effective, nil))
