--!strict

local Map = require("@play/src/core/map")

local rows = { "..#..", "..#..", "....." }
local bounds = { minX = -100, maxX = 100, minZ = 0, maxZ = 400 }

local marker = assert(Map.coordinates.worldToMap(bounds, { x = 0, z = 100 }))
assert(marker.u == 0.5 and marker.v == 0.25)
local world = assert(Map.coordinates.mapToWorld(bounds, marker))
assert(world.x == 0 and world.z == 100)
local grid: Map.GridPathGrid = {
	width = 5,
	height = 3,
	open = function(x: number, y: number): boolean
		return string.sub(rows[y], x, x) ~= "#"
	end,
}
local path = Map.gridPath.find(grid, { x = 1, y = 1 }, { x = 5, y = 1 })
assert(path[1].x == 1 and path[#path].x == 5 and path[#path].y == 1)

for _, cell in path do
	assert(grid.open(cell.x, cell.y))
end
assert(#path == 7)
local outside = assert(Map.coordinates.worldToMap(bounds, { x = 900, z = -5 }))
assert(outside.u == 1 and outside.v == 0 and table.isfrozen(outside))
assert(Map.coordinates.worldToMap({ minX = 1, maxX = 1, minZ = 0, maxZ = 1 }, { x = 0, z = 0 }) == nil)
local walled: Map.GridPathGrid = {
	width = 3,
	height = 1,
	open = function(x: number): boolean
		return x ~= 2
	end,
}
assert(#Map.gridPath.find(walled, { x = 1, y = 1 }, { x = 3, y = 1 }) == 0)
assert(#Map.gridPath.find(walled, { x = 1, y = 1 }, { x = 2, y = 1 }, { snap = 1 }) == 1)
