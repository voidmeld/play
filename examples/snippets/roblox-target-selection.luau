--!strict

local Selection = require("@play/src/roblox/target-selection")

type Point = { x: number, y: number }

local candidates: { Selection.Candidate<Point> } = {
	{ npcId = "actor-a", screenPos = { x = 100, y = 100 } },
	{ npcId = "actor-b", screenPos = { x = 130, y = 100 } },
}
local function ranked(): { string }
	return { "actor-a", "actor-b" }
end

local projected = Selection.create(function(point: Point): (number, number)
	return point.x, point.y
end)
local tapped = projected.tapSelection(nil, { x = 124, y = 104 }, candidates, 24)
local missed = projected.pickNearestToTap({ x = 400, y = 400 }, candidates, 24)
local first = assert(Selection.nextInCycle(nil, tapped, 0, 3, "actor-a,actor-b", ranked))
local second = assert(Selection.nextInCycle(first.cycle, first.id, 1, 3, "actor-a,actor-b", ranked))
local release = Selection.release(40, 2)
local held = release.observe(55, 10)
local dropped = release.observe(nil, 12)

assert(tapped == "actor-b" and missed == nil)
assert(first.id == "actor-a" and second.id == "actor-b" and second.cycle.index == 2)
assert(not held and dropped)
assert(not release.observe(10, 13) and Selection.pickNext({ "actor-a", "actor-b" }, "actor-b") == "actor-a")
