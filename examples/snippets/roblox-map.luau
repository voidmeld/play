--!strict

local Map = require("@play/src/core/map")
local MapAdapter = require("@play/src/roblox/map")

type Kind = "landmark"
type Handle = { id: string, x: number, y: number }

local exploration = Map.exploration.new({
	readKind = function(value: unknown): Kind?
		return if value == "landmark" then "landmark" else nil
	end,
	revealRadius = 10,
})
local renderer = Map.renderer.new({
	normalize = exploration.catalog.normalize,
	resolve = function(preferred: unknown, explicit: unknown): Map.RendererSurface?
		if preferred ~= "pointer" and preferred ~= "touch" then
			return nil
		end
		return {
			preferredInput = preferred,
			enabled = explicit ~= false,
			diameterPx = 120,
			northLocked = true,
			rotates = false,
		}
	end,
	update = Map.updates.new(10).transition,
})
local records: { Map.ExplorationRecord<Kind> } = {
	{ zoneId = "hall", poiId = "gate", displayName = "Gate", kind = "landmark", position = { u = 0.5, v = 0.5 } },
	{ zoneId = "hall", poiId = "well", displayName = "Well", kind = "landmark", position = { u = 0.625, v = 0.5 } },
}
local calls = 0
local screen: { visible: boolean, pan: MapAdapter.ScreenPoint?, waypoint: MapAdapter.WaypointView? } =
	{ visible = false, pan = nil, waypoint = nil }
local markers: { [string]: Handle } = {}
local host: MapAdapter.Host<Handle> = {
	mountMarker = function(row: MapAdapter.MarkerRow): Handle?
		calls += 1
		local handle = { id = row.poiId, x = row.x, y = row.y }
		markers[row.poiId] = handle
		return handle
	end,
	moveMarker = function(handle: Handle, row: MapAdapter.MarkerRow)
		calls += 1
		handle.x, handle.y = row.x, row.y
	end,
	unmountMarker = function(handle: Handle)
		calls += 1
		markers[handle.id] = nil
	end,
	setPan = function(pan: MapAdapter.ScreenPoint)
		calls += 1
		screen.pan = pan
	end,
	setPlayer = function(_point: MapAdapter.ScreenPoint)
		calls += 1
	end,
	setWaypoint = function(view: MapAdapter.WaypointView?)
		calls += 1
		screen.waypoint = view
	end,
	setVisible = function(visible: boolean)
		calls += 1
		screen.visible = visible
	end,
}

local waypoint = MapAdapter.waypoint({
	radius = 5,
	normalize = function(_zoneId: string, point: MapAdapter.WorldPoint): Map.ViewportNormalizedPoint?
		return Map.coordinates.worldToMap({ minX = 0, maxX = 100, minZ = 0, maxZ = 100 }, point)
	end,
})

local map = MapAdapter.create({ compose = renderer.compose, host = host })
waypoint.set("hall", { x = 50, z = 62.5 })
local mounted = map.sample({
	preferredInput = "touch",
	sample = { atSeconds = 1, player = { u = 0.5, v = 0.5 }, markerRevision = 0 },
	zoneId = "hall",
	markerRows = records,
	exploredMap = { hall = { gate = true, well = true } },
	imageScale = 2,
	trackedWaypoint = waypoint.tracked("hall"),
})

assert(mounted and screen.visible and map.mounted() == 2)
assert(markers.well.x == 0.75 and markers.well.y == 0.5)
assert(assert(screen.pan).x == -0.5 and assert(screen.waypoint).y == 0.75)
local settled = calls
assert(map.sample({
	preferredInput = "touch",
	sample = { atSeconds = 2, player = { u = 0.5, v = 0.5 }, markerRevision = 0 },
	zoneId = "hall",
	markerRows = records,
	exploredMap = { hall = { gate = true, well = true } },
	imageScale = 2,
	trackedWaypoint = waypoint.tracked("hall"),
}))
assert(calls == settled)
assert(waypoint.arrived("hall", { x = 50, z = 60 }) and not waypoint.arrived("hall", { x = 50, z = 50 }))
map.dispose()
assert(next(markers) == nil and not screen.visible and screen.waypoint == nil)
