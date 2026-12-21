--!strict

local Inventory = require("@play/src/roblox/inventory")
local Stacks = require("@play/src/core/inventory/stacks")

type Profile = {
	inventory: Inventory.Inventory,
	coin: number,
	experience: number,
	receipts: { [string]: boolean },
}
type Cell = { profile: Profile? }

local rules = Stacks.stacks({ maxStack = 10, baseCapacity = 2, permanentItems = { key = true }, bagBonus = {} })
local cell: Cell = { profile = { inventory = { ore = 2 }, coin = 0, experience = 0, receipts = {} } }

local function peek(value: Cell): Profile?
	return value.profile
end

local function withInventory(profile: Profile, bag: Inventory.Inventory): Profile
	local out = table.clone(profile)
	out.inventory = bag
	return out
end

local config: Inventory.Config<number, string, Cell, Profile> = {
	context = function(subject: number): string?
		return if subject == 1 then "session-1" else nil
	end,
	readable = function(_context: string): Cell
		return cell
	end,
	peek = peek,
	update = function(_context: string, apply: (Profile) -> Profile)
		cell.profile = apply(assert(cell.profile))
	end,
	inventory = function(profile: Profile): Inventory.Inventory
		return profile.inventory
	end,
	withInventory = withInventory,
	capacity = function(_profile: Profile): number
		return 2
	end,
	exists = function(id: string): boolean
		return id == "ore" or id == "bar" or id == "wood" or id == "key"
	end,
	permanent = rules.permanent,
	maxStack = 10,
	transactionIdLimit = 16,
	copyBag = rules.copyBag,
	validCount = rules.isValidCount,
	addToBag = rules.addToBag,
	removeFromBag = rules.removeFromBag,
	fits = rules.fits,
	recorded = function(profile: Profile, id: string): boolean
		return profile.receipts[id] == true
	end,
	reward = function(profile: Profile, id: string, bag: Inventory.Inventory, xp: number, coin: number): Profile
		local out = withInventory(profile, bag)
		out.coin += coin
		out.experience += xp
		out.receipts = table.clone(profile.receipts)
		out.receipts[id] = true
		return out
	end,
}

local inventory = Inventory.create(config)
assert(inventory.addItem(1, "ore", 3))
assert(inventory.getCount(peek, 1, "ore") == 5)
assert(inventory.removeItem(1, "ore", 1))
assert(not inventory.addItem(1, "key", 1))
local reward = { { id = "bar", count = 2 } }
assert(inventory.commitRewardTransaction(1, "reward-1", reward, 50, 7))
assert(not inventory.commitRewardTransaction(1, "reward-1", reward, 50, 7))
assert(inventory.hasItem(peek, 1, "bar", 2))

local profile = assert(cell.profile)
assert(profile.inventory.ore == 4 and profile.inventory.bar == 2)
assert(profile.coin == 7 and profile.experience == 50 and profile.receipts["reward-1"])
assert(not inventory.addItem(1, "wood", 1))
assert(not inventory.addItem(2, "ore", 1))
assert(next(inventory.getItems(peek, 2)) == nil)
