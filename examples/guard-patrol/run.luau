--!strict

local Group = require("../../src/core/actors/group")
local Route = require("../../src/core/actors/route")

local route: { Route.Point } = { { x = 0, z = 0 }, { x = 10, z = 0 } }
local distance, anchor, heading = Group.advance(route, 0, 2, 3)
local guard = Group.slot(anchor, heading, 0, 2)
assert(distance == 6 and guard.x == 6 and guard.z == 2)

type Patrol = { distance: number, returning: boolean }
local patrol: Patrol = { distance = distance, returning = false }
local policies: { Group.Policy<Patrol> } = {
	function(state: Patrol, elapsed: number)
		state.distance = Group.advance(route, state.distance, if state.returning then -2 else 2, elapsed)
	end,
	function(state: Patrol)
		if state.distance == Route.length(route) then
			state.returning = true
		elseif state.distance == 0 then
			state.returning = false
		end
	end,
}
Group.update(patrol, 2, policies)
Group.update(patrol, 1, policies)
assert(patrol.returning and patrol.distance == 8)
