--!strict

local Banks = require("@play/src/core/social/guildbank")
local GuildBank = require("@play/src/roblox/guild-bank")
local Ledgers = require("@play/src/core/social/guildledger")
local Scene = require("../../tools/fixtures/persistence/store")

type Profile = { inventory: { [string]: number }, ledger: Ledgers.Ledger }

local bankRules = Banks.guildbank({
	maxKinds = 8,
	maxStack = 100,
	maxReceipts = 32,
	maxReceiptsPerOwner = 8,
	maxLog = 8,
	maxWithdrawals = 16,
	daySec = 86400,
	memberDailyWithdrawal = 5,
	healRetentionSec = 1000,
	receiptTtlSec = 500,
	maxOperations = 64,
	maxOperationsPerActor = 16,
	maxId = 64,
	maxTime = 1000000000000,
	maxMembers = 8,
	roles = { member = true, steward = true },
	privilegedRoles = { steward = true },
})
local ledger = Ledgers.guildledger({
	readProfile = function(profile: Profile): Ledgers.ProfileInput
		return { inventory = profile.inventory, guildBank = profile.ledger }
	end,
	writeProfile = function(profile: Profile, inventory: { [string]: number }?, value: Ledgers.Ledger): Profile
		return { inventory = inventory or profile.inventory, ledger = value }
	end,
	maxUnacked = 8,
	withdrawRoom = 4,
	maxPending = 4,
	maxId = 64,
	maxCount = 100,
	maxTime = 1000000000000,
	healRetentionSec = 1000,
})
local config: GuildBank.Config<Profile> = {
	ledger = ledger,
	copy = function(profile: Profile): Profile
		return table.clone(profile)
	end,
	profileLedger = function(profile: Profile): unknown
		return profile.ledger
	end,
	inventory = function(profile: Profile): { [string]: number }
		return profile.inventory
	end,
	capacity = function(_profile: Profile?): number
		return 3
	end,
	receiptsFor = bankRules.receiptsFor,
	maxItemCount = 10,
	maxMove = 10,
	joinRetrySec = 1,
	healRetentionSec = 1000,
	receiptTtlSec = 500,
	memberDailyWithdrawal = 5,
	logRows = 3,
}
local profiles: { [number]: Profile } = {
	{ inventory = { copper_ore = 8 }, ledger = ledger.emptyLedger() },
	{ inventory = {}, ledger = ledger.emptyLedger() },
}
local sequence = 0
local function clock(): number
	return 100
end
local scene = Scene.new(clock)
local function keyFor(fellowshipId: string): string
	return "bank/" .. fellowshipId
end
local function profileFor(userId: number): GuildBank.ProfileAccess<Profile>?
	return {
		read = function(): Profile?
			return profiles[userId]
		end,
		update = function(apply: (Profile) -> Profile)
			profiles[userId] = apply(profiles[userId])
		end,
		save = function(): boolean
			return true
		end,
	}
end
local function membershipFor(userId: number, _fresh: boolean): (GuildBank.Membership?, string?)
	return { fellowshipId = "guild-1", role = if userId == 1 then "steward" else "member", memberIds = { 1, 2 } }, nil
end
local function newOpId(): string
	sequence += 1
	return "operation-" .. sequence
end

local bank = assert(GuildBank.bankLedger(bankRules, { store = scene.store, keyFor = keyFor, clock = clock }))
local guildBank = assert(GuildBank.configure(config).mount({
	bank = bank,
	materials = { { id = "copper_ore", label = "Copper ore" } },
	profileFor = profileFor,
	membershipFor = membershipFor,
	clock = clock,
	newOpId = newOpId,
}))
local deposited = guildBank.deposit(1, "copper_ore", 6)
assert(deposited.ok and profiles[1].inventory.copper_ore == 2)
local withdrawn = guildBank.withdraw(2, "copper_ore", 3)
assert(withdrawn.ok and profiles[2].inventory.copper_ore == 3)
local over = guildBank.withdraw(2, "copper_ore", 3)
assert(not over.ok and over.reason == "withdrawal_limit")

local view = guildBank.projection(2)
assert(view ~= false and view.available and view.role == "member" and view.dailyLimit == 5)
assert(view.materials[1].label == "Copper ore" and view.materials[1].stock == 3 and view.materials[1].held == 3)
assert(#view.log == 2 and view.log[1].materialId == "copper_ore")
local stored = bank.read("guild-1")
assert(stored.ok and assert(stored.state).stock.copper_ore == 3 and scene.values["bank/guild-1"] ~= nil)
assert(guildBank.refresh(2).ok and profiles[2].inventory.copper_ore == 3)
assert(not guildBank.deposit(1, "iron_ore", 1).ok)
guildBank.forget(2)
