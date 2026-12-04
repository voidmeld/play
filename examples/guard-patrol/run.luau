--!strict

local Group = require("../../src/core/actors/group")
local Route = require("../../src/core/actors/route")

local route: { Route.Point } = { { x = 0, z = 0 }, { x = 10, z = 0 } }
local distance, anchor, heading = Group.advance(route, 0, 2, 3)
local guard = Group.slot(anchor, heading, 0, 2)
assert(distance == 6 and guard.x == 6 and guard.z == 2)
