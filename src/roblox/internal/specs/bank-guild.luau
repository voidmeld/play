--!strict

local Banks = require("../../../core/social/guildbank")
local Host = require("../../guild-bank")
local Ledgers = require("../../../core/social/guildledger")
local Spec = require("../../../../tools/fixtures/spec")

export type Profile = { inventory: { [string]: number }, ledger: Ledgers.Ledger }

local DAY = 86400
local ROOM = 12
local function configure(daily: number, capacity: number)
	local bank = Banks.guildbank({
		maxKinds = 8,
		maxStack = 9999,
		maxReceipts = 64,
		maxReceiptsPerOwner = 16,
		maxLog = 20,
		maxWithdrawals = 128,
		daySec = DAY,
		memberDailyWithdrawal = daily,
		healRetentionSec = 41 * DAY,
		receiptTtlSec = 30 * DAY,
		maxOperations = 512,
		maxOperationsPerActor = 128,
		maxId = 64,
		maxTime = 1000000000000,
		maxMembers = 16,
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
		maxUnacked = 16,
		withdrawRoom = ROOM,
		maxPending = 8,
		maxId = 64,
		maxCount = 9999,
		maxTime = 1000000000000,
		healRetentionSec = 40 * DAY,
	})
	local host = Host.configure({
		ledger = ledger,
		copy = function(profile: Profile): Profile
			return { inventory = table.clone(profile.inventory), ledger = profile.ledger }
		end,
		profileLedger = function(profile: Profile): unknown
			return profile.ledger
		end,
		inventory = function(profile: Profile): { [string]: number }
			return profile.inventory
		end,
		capacity = Spec.always(capacity),
		receiptsFor = bank.receiptsFor,
		maxItemCount = 9999,
		maxMove = 100,
		joinRetrySec = 30,
		healRetentionSec = 40 * DAY,
		receiptTtlSec = 30 * DAY,
		memberDailyWithdrawal = daily,
		logRows = 5,
	})
	return bank, ledger, host
end

return table.freeze({ DAY = DAY, ROOM = ROOM, configure = configure })
