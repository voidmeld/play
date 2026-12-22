--!strict

local Fellowship = require("@play/src/core/social/fellowship")
local Formation = require("@play/src/core/social/formation")
local Records = require("@play/src/roblox/social-records")
local Warband = require("@play/src/core/social/warband")

type Host = { values: { [string]: unknown }, now: number, writes: number }

local realms = { realm_a = true }
local nameIds = { group_a = true }
local fellowship = Fellowship.fellowship({
	inviteTtlSec = 300,
	maxMembers = 50,
	maxOfficers = 4,
	maxAudit = 8,
	stewardAbsenceSec = 86400,
	maxInvites = 16,
	maxReceipts = 64,
	maxTime = 1000000000000,
	maxNameLength = 64,
	realms = realms,
	nameIds = nameIds,
	pursuits = { questing = true },
	paces = { steady = true },
	welcomes = { all_levels = true },
	maxId = 128,
	maxRevision = 1000000000,
	maxFingerprint = 512,
	maxPursuits = 3,
	requiredFounders = 5,
})
local formation = Formation.formation({
	requiredFounders = 5,
	fee = 1000,
	formationTtlSec = 600,
	maxReceipts = 32,
	maxTime = 1000000000000,
	maxNameLength = 64,
	realms = realms,
	nameIds = nameIds,
	fellowshipPrefix = "fellowship:",
	maxFormationId = 100,
	maxId = 128,
	maxRevision = 1000000000,
	maxFingerprint = 512,
})
local warband = Warband.warband({
	maxParties = 4,
	inviteSeconds = 60,
	transferSeconds = 30,
	successionSeconds = 60,
	orders = { Regroup = true },
	realms = realms,
	maxId = 128,
	maxInteger = 9007199254740991,
	maxAssistants = 2,
})

local host: Host = { values = {}, now = 100, writes = 0 }
local store: Records.Store = {
	read = function(key: string): Records.Outcome
		return { ok = true, value = host.values[key], reason = nil }
	end,
	update = function(key: string, transform: (unknown) -> unknown): Records.Outcome
		local nextValue = transform(host.values[key])
		if nextValue == nil then
			return { ok = false, value = nil, reason = "callback_cancelled" }
		end
		host.writes += 1
		host.values[key] = nextValue
		return { ok = true, value = nextValue, reason = nil }
	end,
}
local function fellowshipKey(fellowshipId: string): string
	return "fellowship/" .. fellowshipId
end
local function memberKey(userId: number): string
	return "member/" .. userId
end
local function clock(): number
	return host.now
end
local charter = {
	fellowshipId = "f1",
	nameId = "group_a",
	realmId = "realm_a",
	homeSlotId = "hall",
	stewardUserId = 1,
	stewardName = "player-1",
}

local records = assert(Records.create({
	store = store,
	keyFor = fellowshipKey,
	memberKeyFor = memberKey,
	clock = clock,
	fellowship = fellowship,
	formation = formation,
	warband = { project = warband.read, found = warband.found, transition = warband.transition },
}))
local claimed = records.claimMembership(1, "f1")
local founded = records.found(charter)
local confirmed = records.confirmMembership(1, "f1")
local duplicate = records.found(charter)
local missing = records.read("f2")

assert(claimed.ok and assert(claimed.membership).pending)
assert(founded.ok and founded.state.fellowshipId == "f1" and founded.state.members[1].userId == 1)
assert(confirmed.ok and not assert(confirmed.membership).pending)
assert(not duplicate.ok and not missing.ok and missing.reason == "fellowship_unknown")
assert(host.values["fellowship/f1"] ~= nil and host.values["member/1"] ~= nil)
local reread = records.read("f1")
assert(reread.ok and reread.state.revision == founded.state.revision)
assert(assert(records.readMembership(1).membership).fellowshipId == "f1")
