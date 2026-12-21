--!strict

local Bank = require("@play/src/core/bank")

type Profile = { inventory: Bank.VaultInventory, bank: Bank.VaultState, bagSlots: number }
local function slots(inventory: Bank.VaultInventory): number
	local count = 0
	for _ in inventory do
		count += 1
	end
	return count
end

local settings: Bank.VaultConfig<Profile> = {
	maxStack = 99,
	maxBagSlots = 16,
	maxBankSlots = 8,
	maxReceipts = 4,
	itemIdLimit = 32,
	bankerIdLimit = 32,
	requestIdLimit = 32,
	readProfile = function(profile: Profile): unknown
		return { inventory = profile.inventory, bank = profile.bank }
	end,
	writeProfile = function(profile: Profile, inventory: Bank.VaultInventory, bank: Bank.VaultState): Profile
		return { inventory = inventory, bank = bank, bagSlots = profile.bagSlots }
	end,
	permanent = function(itemId: string): boolean
		return itemId == "keepsake"
	end,
	fits = function(profile: Profile, _before: Bank.VaultInventory, after: Bank.VaultInventory): boolean
		return slots(after) <= profile.bagSlots
	end,
	transfer = function(profile: Profile, _request: Bank.VaultRequest): Profile
		return profile
	end,
}

local vault = Bank.vault.vault(settings)
local carried: Profile = { inventory = { copper_ore = 3, keepsake = 1 }, bank = vault.default(), bagSlots = 2 }
local deposit = { kind = "deposit", itemId = "copper_ore", count = 2, bankerId = "banker-a", requestId = "request-1" }
local stored = assert(vault.apply(carried, deposit))
assert(stored.inventory.copper_ore == 1 and stored.bank.items.copper_ore == 2)
assert(vault.apply(stored, deposit) == stored)
local changed = { kind = "deposit", itemId = "copper_ore", count = 1, bankerId = "banker-a", requestId = "request-1" }
assert(select(2, vault.apply(stored, changed)) == "request_conflict")
local keepsake = { kind = "deposit", itemId = "keepsake", count = 1, bankerId = "banker-a", requestId = "request-2" }
assert(select(2, vault.apply(stored, keepsake)) == "item_permanent")

assert(carried.inventory.copper_ore == 3 and carried.bank.items.copper_ore == nil)
local withdraw = { kind = "withdraw", itemId = "copper_ore", count = 2, bankerId = "banker-a", requestId = "request-3" }
local returned = assert(vault.apply(stored, withdraw))
assert(returned.inventory.copper_ore == 3 and returned.bank.items.copper_ore == nil)
assert(#returned.bank.receiptOrder == 2 and returned.bank.receipts["request-3"].kind == "withdraw")
local excess = { kind = "withdraw", itemId = "copper_ore", count = 3, bankerId = "banker-a", requestId = "request-4" }
assert(select(2, vault.apply(stored, excess)) == "item_insufficient")
assert(select(2, vault.apply(stored, { kind = "deposit" })) == "bank_request_invalid")
assert(vault.project(returned.bank) ~= nil and vault.project({ items = { copper_ore = 0 } }) == nil)
local grown = assert(Bank.vault.adjust({ copper_ore = 1 }, "copper_ore", 2, 99, 8))
assert(grown.copper_ore == 3)
assert(select(2, Bank.vault.adjust({ copper_ore = 1 }, "copper_ore", -2, 99, 8)) == "goods_insufficient")
