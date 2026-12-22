--!strict

local Group = require("../../src/core/actors/group")
local Route = require("../../src/core/actors/route")

local road: { Route.Point } = { { x = 0, z = 0 }, { x = 60, z = 0 }, { x = 60, z = 60 } }
local network = Route.roads({ { points = road } }, 0)
local path = Route.alongRoads(network, road[1], road[3])
local distance, wagon, heading = Group.advance(path, 0, 10, 9)
local left = Group.slot(wagon, heading, -2, 3)
local right = Group.slot(wagon, heading, -2, -3)
assert(distance == 90 and wagon.x == 60 and wagon.z == 30)
assert(left.x == 57 and right.x == 63 and left.z == 28 and right.z == 28)
print("Caravan: a wagon and two escorts kept formation along 90 units of road")

return function(elapsed: number): (Route.Point, Route.Point, Route.Point)
	local _, center, direction = Group.advance(path, 0, 10, elapsed)
	return center, Group.slot(center, direction, -2, 3), Group.slot(center, direction, -2, -3)
end
