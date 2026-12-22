--!strict

local Inventory = require("@play/src/core/inventory")

local stacks = Inventory.stacks.stacks({
	maxStack = 20,
	baseCapacity = 2,
	permanentItems = { keepsake = true },
	bagBonus = { satchel = 1 },
})
local bag = { keepsake = 1, copper_ore = 18 }
local offered = 5
local room = stacks.MAX_STACK - (bag.copper_ore or 0)
local taken = math.min(offered, room)
local filled = stacks.addToBag(bag, "copper_ore", taken)
assert(stacks.fits(bag, filled, stacks.capacity()))
assert(taken == 2 and offered - taken == 3 and filled.copper_ore == 20 and bag.copper_ore == 18)
assert(stacks.addToBag(bag, "copper_ore", offered).copper_ore == 20)
local spent, removed = stacks.removeFromBag(filled, "copper_ore", 20)
assert(removed and spent.copper_ore == nil)
local kept, refused = stacks.removeFromBag(filled, "keepsake", 1)
assert(not refused and kept == filled)
assert(stacks.capacity("satchel") == 3 and stacks.entries(filled) == 1)

assert(stacks.capacity() == 2 and stacks.MAX_STACK == 20)
assert(stacks.hasItem(filled, "copper_ore", 20) and not stacks.hasItem(spent, "copper_ore"))
local crowded = stacks.addToBag(stacks.addToBag(filled, "herb", 1), "hide", 1)
assert(stacks.entries(crowded) == 3)
assert(not stacks.fits(filled, crowded, stacks.capacity()))
assert(stacks.fits(filled, crowded, stacks.capacity("satchel")))
assert(not stacks.isValidCount(0) and not stacks.isValidCount(1.5))
