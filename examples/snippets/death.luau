--!strict

local Death = require("@play/src/core/death")

local function point(x: number, z: number): Death.ReleasePoint
	return { x = x, y = 0, z = z }
end
local function xpForLevel(level: number): number
	return level * 1000
end
local echo = point(40, 0)

local release = Death.release.release({ holdSec = 3 })
local revive = Death.revive.revive({ windowSec = 60, nearbyRange = 80, reach = 12, healthFraction = 0.25 })
local debt = Death.debt.debt({ startLevel = 10, slice = 0.1 })
local deadAt = assert(release.nextPendingAt(true, false, nil, 100))
assert(not release.canRecover(0, true, deadAt, 102, release.delaySec(1)))
assert(release.canRecover(0, true, deadAt, 103, release.delaySec(1)))
local owed = debt.amount(12, 12400, xpForLevel)
assert(owed == 100 and debt.floor(12, 12050, -owed, xpForLevel) == 12000)
local outcome = release.choose("bind", { anchor = point(0, 0), corpse = echo, bind = point(200, 50) })
assert(outcome.target.x == 200 and outcome.clearsEcho and outcome.debt == "forgive")
local window = revive.open(7, 100)
local claim: Death.ReviveClaim = {
	reviverIsTarget = false,
	reviverAlive = true,
	reviverPartyId = "party-a",
	targetPartyId = "party-a",
	reviverPosition = point(45, 0),
	echo = echo,
	targetDefeated = true,
	windowOpen = revive.isOpen(window, 7, 130),
}
assert(revive.refusal(claim) == nil and revive.health(400) == 100)

assert(release.HOLD_SEC == 3 and release.delaySec(10) == 10)
assert(release.lethalForEngineDeath(35) == 35 and release.lethalForEngineDeath(35, true) == nil)
assert(release.lethalForReset(0) == nil and release.nextPendingAt(false, true, deadAt, 110) == nil)
local unbound = release.choose("bind", { anchor = point(0, 0), corpse = echo, release = point(9, 9) })
assert(unbound.target.x == 9 and not unbound.clearsEcho and unbound.debt == "keep")
local revived = release.choose("revive", { anchor = point(0, 0), corpse = echo })
assert(revived.revive and revived.target.x == 40 and revived.target ~= echo and revived.debt == "restore")
assert(debt.amount(9, 9400, xpForLevel) == 0 and debt.amount(12, 12040, xpForLevel) == 40)
assert(debt.settles(true, 10, 12) and not debt.settles(false, 10, 12) and not debt.settles(true, nil, 12))
assert(not revive.isOpen(window, 8, 130) and not revive.isOpen(window, 7, 160))
assert(revive.remainingSec(window.untilAt, 130) == 30)
claim.reviverPosition = point(60, 0)
assert(revive.refusal(claim) == "out_of_reach")
claim.reviverPartyId = ""
claim.targetPartyId = ""
assert(revive.refusal(claim) == "not_allied")
claim.reviverIsTarget = true
assert(revive.refusal(claim) == "self")
local allies: { Death.ReviveAlly } = { { partyId = "party-a", alive = true, position = point(100, 0) } }
assert(revive.allyNearby("party-a", echo, allies) and not revive.allyNearby("party-b", echo, allies))

local places = Death.places.places({
	zones = { "hall" },
	places = { hall = { { poiId = "hall.camp", name = "Camp", kind = "camp", wake = { x = 4, z = 0 } } } },
	arrivals = {},
	posts = { hall = { { poiId = "hall.post", name = "Post", faction = "side-a" } } },
})
local camp = assert(places.pick("hall", echo, { ["hall.camp"] = point(100, 0) }))
local beacons: { Death.PlacesBeacon } = { { poiId = "hall.beacon", x = 50, z = 0, holder = "side-a" } }
local offers = places.offers("hall", "side-a", camp.poiId, echo, beacons)
assert(#offers == 2 and offers[1].kind == "camp" and offers[2].kind == "post")
assert(assert(places.resolve(offers, nil)).poiId == "hall.camp")
assert(assert(places.resolve(offers, places.POST_CHOICE)).poiId == "hall.post")
assert(select(2, places.resolve(offers, "elsewhere")) == "unknown_choice")
beacons[1].holder = "side-b"
assert(#places.offers("hall", "side-a", camp.poiId, echo, beacons) == 1)
