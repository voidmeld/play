--!strict

local Social = require("@play/src/core/social")

local settings: Social.MembershipConfig = {
	maxMembers = 2,
	minimumPartyMembers = 2,
	disconnectGraceSec = 60,
	leaderSuccessionSec = 30,
	leaderTransferTtlSec = 10,
	inviteTtlSec = 20,
	maxText = 64,
	maxAt = 1000,
	realms = { north = true },
	defaultLootMode = "round_robin",
}
local outsider =
	{ accountId = "player-3", invitedBy = "player-1", targetRealmId = "north", targetGrouped = false, at = 3 }

local membership = Social.membership.membership(settings)
local opened = assert(membership.open({ partyId = "party-1", realmId = "north", founderId = "player-1", at = 0 }))
local invite =
	{ accountId = "player-2", invitedBy = "player-1", targetRealmId = "north", targetGrouped = false, at = 1 }
local invited = assert(membership.invite(opened.state, invite))
local joined = assert(membership.accept(invited.state, { accountId = "player-2", accepterGrouped = false, at = 2 }))
assert(#joined.state.members == 2 and joined.state.leaderId == "player-1")
local full, fullReason = membership.invite(joined.state, outsider)
assert(full == nil and fullReason == "party_full")

assert(#opened.state.members == 1 and #invited.state.invites == 1 and #joined.state.invites == 0)
assert(joined.state.lootMode == "round_robin" and not joined.replayed)
outsider.invitedBy = "player-2"
local unranked, rankReason = membership.invite(invited.state, outsider)
assert(unranked == nil and rankReason == "not_leader")
local restored = assert(membership.projectState(joined.state))
assert(restored ~= joined.state and restored.members[2].accountId == "player-2")
