--!strict

local Engagement = require("../../src/core/actors/engagement")
local Group = require("../../src/core/actors/group")
local Route = require("../../src/core/actors/route")

type Squad = { side: string, position: Route.Point, strength: number }

local function approach(side: string, from: number, to: number): Squad
	local _, anchor, heading = Group.advance({ { x = from, z = 0 }, { x = to, z = 0 } }, 0, 2, 2)
	return { side = side, position = Group.slot(anchor, heading, 0, 0), strength = 3 }
end

local groups = { approach("east", 10, 0), approach("west", 0, 10) }
local count = Engagement.step(groups, {
	side = function(group: Squad)
		return group.side
	end,
	eligible = function(left: Squad, right: Squad)
		return Route.distance(left.position, right.position) <= 2
	end,
	resolve = function(left: Squad, right: Squad)
		left.strength -= 1
		right.strength -= 1
	end,
})
assert(count == 1 and groups[1].strength == 2 and groups[2].strength == 2)
print("Skirmish: two squads closed to range and each lost one strength in one clash")
