--!strict

local Formations = require("@play/src/roblox/social-formation")
local Groups = require("@play/src/core/social/group")
local Homes = require("@play/src/core/social/guildhome")
local Social = require("../../tools/fixtures/social")
local SocialHost = require("@play/src/roblox/social-host")

local group = Groups.group({
	recoveryTtlSec = 100,
	relationsMaxAgeSec = 15,
	maxTickets = 4,
	maxRoster = 8,
	maxRevision = 10000,
	maxTime = 1000000000000,
	maxId = 128,
	maxFingerprint = 512,
})
local homes = Homes.guildhome({ maxIdLength = 128, maxLabelLength = 32, maxSlots = 3, realms = { realm_a = true } })
local catalog = { slots = { { id = "home", hubId = "hall", realmId = "realm_a", label = "Hall" } } }
local records, _values, counters = Social.rig(nil, { requiredFounders = 2, fee = 7 })
local serial = 0
local notified: { string } = {}
local function clock(): number
	return counters.clock
end
local function eventId(): string
	serial += 1
	return "event-" .. serial
end
local function nameFor(userId: number): string?
	return "player-" .. userId
end
local function realmFor(userId: number): string?
	return if userId == 3 then "realm_b" else "realm_a"
end
local function relationsFor(userId: number, _others: { number }, at: number): Groups.Relations?
	return {
		readAtSec = at,
		memberUserId = userId,
		moderationEligible = true,
		blockedUserIds = {},
		moderationDeniedUserIds = {},
		optedOutUserIds = {},
	}
end
local function homeCatalog(): unknown
	return catalog
end
local function notify(fellowshipId: string)
	table.insert(notified, fellowshipId)
end
local balances: { [number]: number } = { 50, 0 }
local held: { [string]: number } = {}
local committed: { [string]: boolean } = {}
local fee: Formations.FeePort = {
	hold = function(userId: number, key: string)
		if held[key] ~= nil then
			return { ok = true, outcome = "replayed" }
		end
		if (balances[userId] or 0) < 7 then
			return { ok = false, outcome = "rejected", reason = "coin_insufficient" }
		end
		balances[userId] -= 7
		held[key] = userId
		return { ok = true, outcome = "committed" }
	end,
	commit = function(_userId: number, key: string)
		if held[key] == nil then
			return { ok = false, outcome = "rejected", reason = "fee_not_held" }
		end
		committed[key] = true
		return { ok = true, outcome = "committed" }
	end,
	refund = function(userId: number, key: string)
		if held[key] == nil or committed[key] then
			return { ok = false, outcome = "rejected", reason = "fee_not_held" }
		end
		balances[userId] += 7
		held[key] = nil
		return { ok = true, outcome = "committed" }
	end,
}
local deps: Formations.Dependencies = {
	fellowshipRecords = records,
	realmFor = realmFor,
	clock = clock,
	guildHomeCatalog = homeCatalog,
	relationsFor = relationsFor,
	guildFee = fee,
}

local formations = Formations.configure({
	slotFor = homes.slotFor,
	admit = group.admit,
	requiredFounders = 2,
	fee = 7,
	proposerFallback = "player",
}).create(deps, SocialHost.fellowships(records), nameFor, eventId, notify)
local poor = formations.start(2, "group_a")
local started = formations.start(1, "group_a")
local invited = formations.invite(1, 2)
local consented = formations.answer(2, "consent")
local completed = formations.complete(1)

assert(not poor.ok and poor.reason == "coin_insufficient" and balances[2] == 0)
assert(started.ok and invited.ok and consented.ok and balances[1] == 43)
assert(completed.ok and completed.fellowshipId ~= nil)
assert(records.read(assert(completed.fellowshipId)).ok)
assert(formations.settle(1).ok and balances[1] == 43)
local committedCount = 0
for _ in committed do
	committedCount += 1
end
assert(committedCount == 1 and formations.start(1, "group_b").reason == "creation_denied")

balances[4] = 7
assert(formations.start(4, "group_b").ok and balances[4] == 0)
counters.clock += 600
local late = formations.invite(4, 5)
assert(not late.ok and late.reason == "formation_expired" and balances[4] == 7)
