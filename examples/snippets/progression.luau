--!strict

local Progression = require("@play/src/core/progression")

type Profile = { xp: number, level: number, receipts: { [string]: string } }

local rows = { { level = 1, totalXp = 0 }, { level = 2, totalXp = 100 }, { level = 3, totalXp = 250 } }
local profile: Profile = { xp = 90, level = 1, receipts = {} }

local reward = { xp = 20 }
local ledger: Progression.FingerprintedTransactionsConfig<Profile> = {
	bounds = { maxDepth = 4, maxEntries = 16, maxBytes = 256 },
	copy = function(value: Profile): Profile
		return { xp = value.xp, level = value.level, receipts = table.clone(value.receipts) }
	end,
	receipts = function(value: Profile): { [string]: string }
		return value.receipts
	end,
	withReceipts = function(value: Profile, receipts: { [string]: string }): Profile
		return { xp = value.xp, level = value.level, receipts = receipts }
	end,
}

local levels = Progression.levels.levels({
	curve = { id = "curve-a", maxLevel = 3, rows = rows },
	curveId = "curve-a",
	maxLevel = 3,
})
local transactions = Progression.fingerprinted_transactions.create(ledger)
local function grant(value: Profile): (Profile?, string?)
	return levels.awardXp(value, reward.xp), nil
end
local granted = transactions.commit(profile, "reward-1", reward, grant)
assert(granted.outcome == "committed" and granted.state.xp == 110 and granted.state.level == 2)
local replayed = transactions.commit(granted.state, "reward-1", reward, grant)
assert(replayed.outcome == "replayed" and replayed.state.xp == 110)
local changed = transactions.commit(granted.state, "reward-1", { xp = 500 }, grant)
assert(changed.outcome == "rejected" and changed.reason == "transaction_conflict")

assert(profile.xp == 90 and profile.level == 1 and next(profile.receipts) == nil)
assert(granted.state.receipts["reward-1"] ~= nil)
assert(levels.levelForXp(249) == 2 and levels.levelForXp(9000) == 3 and levels.MAX_LEVEL == 3)
local into, span = levels.xpBracket(110)
assert(into == 10 and span == 150)
local projection = levels.rewardProjection(110, 20)
assert(projection.leveledUp and projection.previousLevel == 1 and projection.currentLevel == 2)
local refused = transactions.commit(profile, "reward-2", reward, function(_value: Profile): (Profile?, string?)
	return nil, "not_eligible"
end)
assert(refused.outcome == "rejected" and refused.reason == "not_eligible" and refused.state == profile)
