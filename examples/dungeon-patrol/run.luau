--!strict

local Circuit = require("../../src/core/actors/circuit")
local Leash = require("../../src/core/actors/leash")
local Route = require("../../src/core/actors/route")

local post: Route.Point = { x = 0, z = 0 }
local patrol = Circuit.compile({ { point = post, wait = 0 }, { point = { x = 4, z = 0 }, wait = 0 } }, 2)
local rules = Leash.rules({ pursuitTimeoutSec = 5, strayMultiplier = 2, unreachableSec = 1, evadeSpeedMultiplier = 1 })
local function returnToPost(position: Leash.Point, elapsed: number): (Leash.Point, boolean)
	return rules.evade(position, post, 2, elapsed)
end
assert(patrol(3).point.x == 2 and patrol(4).point.x == 0)
local observed = { x = 7, z = 0 }
assert(not rules.inside(post, 5, observed))
local returning, arrived = returnToPost(observed, 2)
assert(returning.x == 3 and not arrived)
local home, ready = returnToPost(returning, 2)
assert(ready and home.x == patrol(0).point.x)
print("Dungeon patrol: a two-point patrol, a leash check and a return to the post passed")

return returnToPost
