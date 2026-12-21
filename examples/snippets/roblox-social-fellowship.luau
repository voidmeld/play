--!strict

local Fellowships = require("@play/src/roblox/social-fellowship")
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
local function prefixed(id: string): string
	return "fellowship:" .. id
end
local function fallbackName(userId: number): string
	return "player-" .. userId
end
local deps: Fellowships.Dependencies = {
	fellowshipRecords = records,
	realmFor = realmFor,
	clock = clock,
	guildHomeCatalog = homeCatalog,
	relationsFor = relationsFor,
}

local fellowships = Fellowships.configure({
	slots = homes.slots,
	slotFor = homes.slotFor,
	admit = group.admit,
	visibleRoster = group.visibleRoster,
	inviteTtlSec = 300,
	stewardAbsenceSec = 2592000,
	seenRefreshSec = 60,
	fellowshipId = prefixed,
	memberFallback = fallbackName,
}).create(deps, SocialHost.fellowships(records), nameFor, eventId, notify)
local created = fellowships.createFellowship(1, "group_a")
local invited = fellowships.fellowshipInvite(1, 2)
local joined = fellowships.answerFellowshipInvite(2, true)

assert(created.ok and assert(created.state).fellowshipId == "fellowship:event-1")
assert(invited.ok and joined.ok and #assert(joined.state).members == 2)
assert(fellowships.fellowshipInvite(1, 3).reason == "realm_mismatch")
local membership = assert((fellowships.bankMembership(2, true)))
assert(membership.role == "member" and #membership.memberIds == 2)
local view = fellowships.fellowshipProjection(2)
assert(view ~= false and #fellowships.fellowshipAudience(1) == 2)
assert(#notified > 0 and notified[1] == "fellowship:event-1")
assert(fellowships.createFellowship(2, "group_b").reason == "creation_denied")
assert(fellowships.pendingFellowshipInvite(2) == false)
