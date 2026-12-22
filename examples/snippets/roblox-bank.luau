--!strict

local Bank = require("@play/src/roblox/bank")
local Transfer = require("@play/src/roblox/profile-transfer")
local Vault = require("@play/src/core/bank/vault")

type Profile = { inventory: Vault.Inventory, bank: Vault.State, recorded: { [string]: boolean } }
type Store = { value: Profile }

local vault = Vault.vault({
	maxStack = 10,
	maxBagSlots = 3,
	maxBankSlots = 3,
	maxReceipts = 4,
	itemIdLimit = 16,
	bankerIdLimit = 16,
	requestIdLimit = 16,
	readProfile = function(profile: Profile): unknown
		return profile
	end,
	writeProfile = function(profile: Profile, inventory: Vault.Inventory, bank: Vault.State): Profile
		return { inventory = inventory, bank = bank, recorded = profile.recorded }
	end,
	permanent = function(_id: string): boolean
		return false
	end,
	fits = function(_profile: Profile, _before: Vault.Inventory, _after: Vault.Inventory): boolean
		return true
	end,
	transfer = function(profile: Profile, _request: Vault.Request): Profile
		return profile
	end,
})
local store: Store = { value = { inventory = { copper_ore = 3 }, bank = vault.default(), recorded = {} } }
local player: Bank.Subject = { UserId = 1 }
local standing = 0
local config: Bank.Config<Profile, string, Store> = {
	core = vault,
	read = function(profiles: Store, _context: string): Profile?
		return profiles.value
	end,
	commit = function(
		profiles: Store,
		_context: string,
		id: string,
		apply: (Profile) -> (Profile?, string?)
	): Transfer.Result
		if profiles.value.recorded[id] then
			return { ok = true, outcome = "replayed" }
		end
		local updated, reason = apply(profiles.value)
		if updated == nil then
			return { ok = false, outcome = "rejected", reason = reason }
		end
		updated.recorded = table.clone(updated.recorded)
		updated.recorded[id] = true
		profiles.value = updated
		return { ok = true, outcome = "committed" }
	end,
	bank = function(profile: Profile): unknown
		return profile.bank
	end,
	transactionId = function(userId: number, requestId: string): string
		return userId .. ":" .. requestId
	end,
	maxUserId = 100,
	maxReach = 5,
	rateWindowSec = 1,
	rateLimit = 8,
}
local dependencies: Bank.Dependencies<Profile, string, Store> = {
	profiles = store,
	contextFor = function(_userId: number): string?
		return "session-1"
	end,
	playerFor = function(_userId: number): Bank.Subject?
		return player
	end,
	positionFor = function(_userId: number): Bank.Location?
		return { placeId = "hall", position = { x = standing, y = 0, z = 0 } }
	end,
	bankerFor = function(id: string): Bank.Banker?
		return { id = id, placeId = "hall", position = { x = 0, y = 0, z = 0 }, enabled = true }
	end,
	canBank = function(_userId: number, _profile: Profile, itemId: string, _kind: string): boolean
		return itemId ~= "soulbound_key"
	end,
	clock = function(): number
		return 100
	end,
}
local function deposit(requestId: string, itemId: string)
	return { kind = "deposit", requestId = requestId, bankerId = "banker-1", itemId = itemId, count = 1 }
end

local host = Bank.configure(config)
local bank = assert(host.create(dependencies))
local saved = bank.intent(player, deposit("request-1", "copper_ore"))
assert(saved.ok and saved.outcome == "committed" and assert(saved.bank).items.copper_ore == 1)
local replayed = bank.intent(player, deposit("request-1", "copper_ore"))
assert(replayed.ok and replayed.outcome == "replayed" and store.value.inventory.copper_ore == 2)
local forged = bank.intent({ UserId = 1 }, deposit("request-2", "copper_ore"))
assert(not forged.ok and forged.reason == "actor_or_rate_invalid")
local bound = bank.intent(player, deposit("request-3", "soulbound_key"))
assert(not bound.ok and bound.reason == "item_bound")

standing = 10
local far = bank.intent(player, deposit("request-4", "copper_ore"))
assert(not far.ok and far.reason == "banker_unreachable")
assert(bank.intent(player, { kind = "deposit" }).reason == "request_invalid")
assert(store.value.bank.items.copper_ore == 1 and store.value.bank.receipts["request-1"] ~= nil)
assert(host.MAX_REACH == 5 and host.RATE_LIMIT == 8)
local here: Bank.Location = { placeId = "hall", position = { x = 3, y = 0, z = 4 } }
local banker: Bank.Banker = { id = "banker-1", placeId = "hall", position = { x = 0, y = 0, z = 0 }, enabled = true }
assert(host.reachable(here, banker) and not host.reachable({ placeId = "yard", position = here.position }, banker))
for _ = 1, 3 do
	bank.intent(player, deposit("request-1", "copper_ore"))
end
assert(bank.intent(player, deposit("request-1", "copper_ore")).reason == "actor_or_rate_invalid")
bank.forget(1)
standing = 0
assert(bank.intent(player, deposit("request-1", "copper_ore")).ok)
