--!strict

local Group = require("../../src/core/actors/group")
local Route = require("../../src/core/actors/route")

local refuge: { Route.Point } = { { x = 0, z = 0 }, { x = 8, z = 0 } }
local function step(distance: number, danger: boolean, elapsed: number): (number, string, Route.Point)
	local mode = if danger then "flee" elseif distance > 0 then "regroup" else "graze"
	local speed = if danger then 4 elseif distance > 0 then -2 else 0
	local nextDistance, center, heading = Group.advance(refuge, distance, speed, elapsed)
	return nextDistance, mode, Group.slot(center, heading, 0, if danger then 3 else 1)
end
local away, flee, scattered = step(0, true, 2)
local home, regroup, together = step(away, false, 4)
local _, graze = step(home, false, 1)
assert(flee == "flee" and scattered.z == 3 and away == 8)
assert(regroup == "regroup" and together.z == 1 and graze == "graze")
print("Wildlife herd: flee, regroup and graze passed")

return step
