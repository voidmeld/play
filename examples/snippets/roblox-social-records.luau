--!strict

local Fellowship = require("@play/src/core/social/fellowship")
local Formation = require("@play/src/core/social/formation")
local Records = require("@play/src/roblox/social-records")
local Warband = require("@play/src/core/social/warband")

local Ports = require("../../tools/fixtures/ports")
local Scene = require("../../tools/fixtures/persistence/store")
local Social = require("../../tools/fixtures/social")

local fellowship = Fellowship.fellowship(Social.fellowship)
local formation = Formation.formation(Social.formation)
local warband = Warband.warband(Social.warband)
local clock = Ports.always(100)
local scene = Scene.new(clock)
local store = scene.store
local function fellowshipKey(fellowshipId: string): string
	return "fellowship/" .. fellowshipId
end
local function memberKey(userId: number): string
	return "member/" .. userId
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
assert(scene.values["fellowship/f1"] ~= nil and scene.values["member/1"] ~= nil)
local reread = records.read("f1")
assert(reread.ok and reread.state.revision == founded.state.revision)
assert(assert(records.readMembership(1).membership).fellowshipId == "f1")
