--!strict

local Membership = require("@play/src/core/social/membership")
local Social = require("../../tools/fixtures/social")
local SocialWarband = require("@play/src/roblox/social-warband")
local Warband = require("@play/src/core/social/warband")

local core = Warband.warband({
	maxParties = 20,
	inviteSeconds = 60,
	transferSeconds = 30,
	successionSeconds = 60,
	orders = { Regroup = true },
	realms = { realm_a = true },
	maxId = 128,
	maxInteger = 9007199254740991,
	maxAssistants = 2,
})
local membership = Membership.membership({
	maxMembers = 4,
	minimumPartyMembers = 2,
	disconnectGraceSec = 180,
	leaderSuccessionSec = 90,
	leaderTransferTtlSec = 20,
	inviteTtlSec = 90,
	maxText = 128,
	maxAt = 1000000000000,
	realms = { realm_a = true },
	defaultLootMode = "round_robin",
})
local records, _values, counters = Social.rig()
local parties: { [string]: Membership.State } = {}
local partyOf: { [string]: string } = {}
for _, leader in { 1, 3 } do
	local partyId = "party-" .. leader
	local opened = assert(membership.open({
		partyId = partyId,
		realmId = "realm_a",
		founderId = tostring(leader),
		founderCharacterId = "character-" .. leader,
		at = 100,
	}))
	local invited = assert(membership.invite(opened.state, {
		accountId = tostring(leader + 1),
		invitedBy = tostring(leader),
		targetRealmId = "realm_a",
		targetGrouped = false,
		at = 100,
	}))
	parties[partyId] = assert(membership.accept(invited.state, {
		accountId = tostring(leader + 1),
		characterId = "character-" .. (leader + 1),
		accepterGrouped = false,
		at = 100,
	})).state
	partyOf[tostring(leader)], partyOf[tostring(leader + 1)] = partyId, partyId
end
local function fallbackName(userId: number): string
	return "player-" .. userId
end
local deps: SocialWarband.Dependencies = {
	records = records,
	membership = function(accountId: string): unknown
		return partyOf[accountId]
	end,
	readParty = function(partyId: string): SocialWarband.PartyResult
		return { ok = true, found = parties[partyId] ~= nil, party = parties[partyId] }
	end,
	clock = function(): number
		return counters.clock
	end,
	nameFor = fallbackName,
	objectiveAllowed = function(_userId: number, objectiveId: string, zoneId: string): boolean
		return objectiveId == "objective_a" and zoneId == "zone_a"
	end,
	inviteAllowed = function(_inviter: number, _target: number): boolean
		return true
	end,
}

local warbands = SocialWarband.configure({
	unitOf = core.unitOf,
	command = core.command,
	maxParties = 20,
	requestTtlSec = 30,
	rallyZone = "zone_a",
	warbandId = function(partyId: string, _now: number, sequence: number): string
		return partyId .. ":band:" .. sequence
	end,
	memberFallback = fallbackName,
}).create(deps)
local founded = warbands.act(1, "found", 0, warbands.project(1, true).revision, "objective_a", "zone_a")
local invited = warbands.act(1, "invite", 3, warbands.project(1, true).revision, "objective_a", "zone_a")
local denied = warbands.act(2, "order:Regroup", 0, warbands.project(2, true).revision, "objective_a", "zone_a")
local view = warbands.project(1, true)

assert(founded.ok and invited.ok)
assert(not denied.ok and denied.reason == "warband_not_leader")
assert(view.available and view.isCommander and view.warbandId == "party-1:band:1" and #view.units == 1)
assert(warbands.project(3, true).canAccept)
local accepted = warbands.act(3, "accept", 0, warbands.project(3, true).revision, "objective_a", "zone_a")
assert(accepted.ok and #accepted.audience == 4 and #warbands.project(4, true).units == 2)
assert(parties["party-1"].lootMode == "round_robin")
