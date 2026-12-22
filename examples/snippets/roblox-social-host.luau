--!strict

local Social = require("../../tools/fixtures/social")
local SocialHost = require("@play/src/roblox/social-host")

local records, _values, counters = Social.rig()
local charter = {
	fellowshipId = "f1",
	nameId = "group_a",
	realmId = "realm_a",
	homeSlotId = "hall",
	stewardUserId = 1,
	stewardName = "player-1",
}

local host = SocialHost.fellowships(records)
local founded = host.serially(1, function()
	return host.claimThenCommit(1, "f1", function()
		return records.found(charter)
	end)
end)
local membership = host.membershipOf(1, false)
local held = host.claimThenCommit(1, "f2", function()
	return records.found(charter)
end)
local settled = host.settleUnlessBusy(1)

assert(founded.ok and not founded.replayed)
assert(membership ~= nil and membership.fellowshipId == "f1" and not membership.pending)
assert(not held.ok and held.reason == "membership_held")
assert(settled == "f1" and host.cachedMembership(1) ~= nil)
local writes = counters.writes
local cached = host.loadRecord("f1", false)
assert(cached.ok and host.isMember(cached.state, 1) and counters.writes == writes)
local nested = host.serially(2, function()
	return host.serially(2, function()
		return records.read("f1")
	end)
end)
assert(not nested.ok and nested.reason == "social_busy")
assert(not SocialHost.fellowships(nil).loadRecord("f1", true).ok)
