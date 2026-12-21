--!strict

local Membership = require("@play/src/core/social/membership")
local Party = require("@play/src/roblox/party")
local Rally = require("@play/src/core/social/rally")
local SocialParty = require("@play/src/roblox/social-party")

type Host = { values: { [string]: unknown }, membership: { [string]: string }, now: number, refusals: { string } }

local host: Host = { values = {}, membership = {}, now = 100, refusals = {} }
local core = Membership.membership({
	maxMembers = 3,
	minimumPartyMembers = 2,
	disconnectGraceSec = 30,
	leaderSuccessionSec = 10,
	leaderTransferTtlSec = 5,
	inviteTtlSec = 10,
	maxText = 64,
	maxAt = 10000,
	realms = { realm_a = true, realm_b = true },
	defaultLootMode = "need_greed",
})
local rally = Rally.rally({
	maxRows = 4,
	maxTime = 10000,
	maxId = 64,
	kinds = { rally = true },
	titles = { call = true },
	landmarks = { post = true },
	realms = { realm_a = true, all = true },
	sharedRealm = "all",
})
local function membershipFor(accountId: string): unknown
	return host.membership[accountId]
end
local mounted = Party.party({ core = core, schemaVersion = 2, maxText = 64 }).mount({
	keyForParty = function(partyId: string): string
		return partyId
	end,
	readMembership = membershipFor,
	store = {
		read = function(key: string): Party.StoreOutcome
			return { ok = true, value = host.values[key] }
		end,
		update = function(key: string, apply: (unknown) -> unknown): Party.StoreOutcome
			local value = apply(host.values[key])
			if value == nil then
				return { ok = false, value = host.values[key], reason = "callback_cancelled" }
			end
			host.values[key] = value
			return { ok = true, value = value }
		end,
	},
})
local parties = assert(mounted.service)
local deps: SocialParty.Dependencies = {
	projectPartyMembership = function(accountId: string, partyId: string?): string?
		host.membership[accountId] = partyId
		return nil
	end,
	partyMembership = membershipFor,
	candidateRows = function(_userId: number): unknown
		return {
			{ userId = 2, displayName = "player-2", source = "nearby" },
			{ userId = 3, displayName = "player-3", source = "nearby" },
		}
	end,
	realmFor = function(userId: number): string?
		return if userId == 3 then "realm_b" else "realm_a"
	end,
	characterFor = function(userId: number): string?
		return "character-" .. userId
	end,
	displayNameFor = function(userId: number): string?
		return "player-" .. userId
	end,
	clock = function(): number
		return host.now
	end,
	projectRallyJoin = function(_userId: number, _objectiveId: string?) end,
	objectiveRows = function(): unknown
		return {}
	end,
}
local function newPartyId(actorUserId: number, _at: number, sequence: number): string
	return "party-" .. actorUserId .. "-" .. sequence
end
local function fallbackName(accountId: string): string
	return "player-" .. accountId
end
local function reportRefusal(accountId: string, reason: string)
	table.insert(host.refusals, accountId .. ":" .. reason)
end

local social = SocialParty.configure({
	lootMode = "round_robin",
	rally = rally.project,
	inviteTtlSec = 10,
	leaderTransferTtlSec = 5,
	maxProjectionRefusals = 8,
	maxDisplayName = 16,
	maxCandidates = 2,
	partyId = newPartyId,
	memberFallback = fallbackName,
	inviterFallback = "player",
	reportProjectionRefusal = reportRefusal,
}).create(deps, parties)
local invited = social.partyInvite(1, 2)
local accepted = social.partyAccept(2)
local elsewhere = social.partyInvite(1, 3)

assert(invited.ok and accepted.ok and assert(accepted.party).partyId == "party-1-1")
assert(not elsewhere.ok and #host.refusals == 0)
assert(host.membership["1"] == "party-1-1" and host.membership["2"] == "party-1-1")
local view = social.partyProjection(2)
assert(view.party ~= false and #view.party.members == 2 and view.party.leaderUserId == 1)
assert(#social.partyAudience(1) == 2 and social.pendingInviteCount() == 0)
local left = social.partyLeave(2)
assert(left.ok and left.dissolved == true and host.membership["2"] == nil)
