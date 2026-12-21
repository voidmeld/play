--!strict

local Travel = require("@play/src/roblox/travel-placement")

type Frame = { x: number, height: number }
type Floor = { height: number }
type Host = { blocked: { [number]: boolean }, heights: { [number]: number }, committed: Frame? }

local host: Host = { blocked = { [0] = true, [2] = true }, heights = { [0] = 0, [-2] = 1, [4] = 9 }, committed = nil }
local function frameAt(index: number): Frame
	local step = (index + 1) // 2 * 2
	return { x = if index % 2 == 0 then step else -step, height = 0 }
end
local function clear(frame: Frame): boolean
	return not host.blocked[frame.x]
end
local function floorUnder(frame: Frame): Floor?
	local height = host.heights[frame.x]
	return if height ~= nil then { height = height } else nil
end
local function ground(): Floor?
	return floorUnder(frameAt(0))
end
local function level(floor: Floor, origin: Floor): boolean
	return math.abs(floor.height - origin.height) <= 4
end
local function nothingNear(_frame: Frame): Floor?
	return nil
end
local function walkable(floor: Floor): boolean
	return floor.height <= 4
end
local function standOn(floor: Floor): Frame
	return { x = 0, height = floor.height }
end
local function commit(frame: Frame)
	host.committed = frame
end

local placed = Travel.place({
	count = 2,
	candidate = frameAt,
	clear = clear,
	ground = ground,
	floor = floorUnder,
	safe = level,
	commit = commit,
})
local entered = Travel.entrance({
	count = 2,
	point = frameAt,
	clear = clear,
	near = nothingNear,
	far = floorUnder,
	safe = walkable,
	frame = standOn,
})

assert(placed ~= nil and placed.x == -2 and host.committed == placed)
assert(entered ~= nil and entered.height == 1)
host.blocked = { [0] = true, [2] = true, [-2] = true, [-4] = true }
host.committed = nil
assert(Travel.place({
	count = 2,
	candidate = frameAt,
	clear = clear,
	ground = ground,
	floor = floorUnder,
	safe = level,
	commit = commit,
}) == nil and host.committed == nil)
assert(Travel.entrance({
	count = math.huge,
	point = frameAt,
	clear = clear,
	near = nothingNear,
	far = floorUnder,
	safe = walkable,
	frame = standOn,
}) == nil)
