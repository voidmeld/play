--!strict

local Actors = require("@play/src/core/actors")

local origin = { x = 0, z = 0 }
local watch: Actors.LeashWatch = {
	origin = origin,
	radius = 30,
	position = { x = 10, z = 0 },
	aggroRadius = 12,
	target = { x = 12, z = 0 },
	unreachable = false,
	fleeing = false,
}

local leash = Actors.leash.rules({
	pursuitTimeoutSec = 6,
	strayMultiplier = 2,
	unreachableSec = 4,
	evadeSpeedMultiplier = 2,
})
local pursuit = leash.engage({ x = 5, z = 0 })
local chasing, verdict = leash.pursue(pursuit, watch, 1)
assert(verdict == "hold" and chasing.idleSec == 1)
watch.position = { x = 31, z = 0 }
local _, broken = leash.pursue(chasing, watch, 1)
assert(broken == "leash")
local home, arrived = leash.evade(watch.position, origin, 8, 1)
assert(home.x == 15 and not arrived)

assert(pursuit.idleSec == 0)
assert(leash.inside(origin, 30, { x = 30, z = 0 }) and leash.radius(0) == nil)
watch.position = { x = 10, z = 0 }
watch.target = { x = 40, z = 0 }
local _, timedOut = leash.pursue({ idleSec = 5, anchor = { x = 5, z = 0 } }, watch, 1)
assert(timedOut == "timeout")

local aggro = Actors.aggro.rules({ curve = { perLevel = 0.1, minFraction = 0.5, maxFraction = 1.5 } })
assert(aggro.radius(10, 5, 3) == 12 and aggro.radius(10, 1, 20) == 5)
local alert = assert(aggro.alert("actor-a", 1))
local pending, fired = aggro.advance(alert, 0.5)
assert(pending ~= nil and not fired)
assert(select(2, aggro.advance(pending, 0.5)))

local respawn = Actors.respawn.rules({ delayTicks = 30, graceSec = 5 })
local at = respawn.at(100, nil)
assert(at == 130 and not respawn.due(129, at) and respawn.due(130, at))
local grace = assert(respawn.grace("player-1"))
assert(assert(respawn.hold(grace, 2, true)).remainingSec == 3 and respawn.hold(grace, 2, false) == nil)

local sample = Actors.circuit.compile({
	{ point = { x = 0, z = 0 }, wait = 2 },
	{ point = { x = 10, z = 0 }, wait = 0 },
}, 5)
assert(sample(1).resting and sample(1).index == 1)
local moving = sample(3)
assert(not moving.resting and moving.point.x == 5)
