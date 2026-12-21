--!strict

local Exploration = require("../core/map/exploration")
local Renderer = require("../core/map/renderer")
local Updates = require("../core/map/updates")
local Viewport = require("../core/map/viewport")

export type ScreenPoint = { read x: number, read y: number }
export type MarkerRow = { read zoneId: string, read poiId: string, read x: number, read y: number }
export type WaypointView = { read x: number, read y: number, read edgeClamped: boolean }
export type Host<H> = {
	mountMarker: (MarkerRow) -> H?,
	moveMarker: (H, MarkerRow) -> (),
	unmountMarker: (H) -> (),
	setPan: (ScreenPoint) -> (),
	setPlayer: (ScreenPoint) -> (),
	setWaypoint: (WaypointView?) -> (),
	setVisible: (boolean) -> (),
}
export type Sample<K> = {
	preferredInput: Renderer.PreferredInput,
	explicitEnabled: boolean?,
	sample: Updates.Sample,
	zoneId: string,
	markerRows: { Exploration.Record<K> },
	exploredMap: Exploration.ExploredState,
	imageScale: number,
	trackedWaypoint: Viewport.TrackedWaypoint?,
}
export type Config<H> = {
	compose: (unknown) -> Renderer.Result?,
	host: Host<H>,
}
export type WorldPoint = { x: number, z: number }
export type Waypoint = { read zoneId: string, read position: { read x: number, read z: number } }
type Mounted<H> = { row: MarkerRow, handle: H? }

local function finite(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local Map = {}

function Map.create<H>(config: Config<H>)
	local host, compose = config.host, config.compose
	local updateState: Updates.State = {}
	local mounted: { [string]: { [string]: Mounted<H> } } = {}
	local visible: boolean? = nil
	local pan: ScreenPoint? = nil
	local player: ScreenPoint? = nil
	local waypoint: WaypointView? = nil
	local disposed = false

	local function markers(rows: { Viewport.PoiMarker })
		local seen: { [string]: { [string]: boolean } } = {}
		for _, marker in rows do
			local zone = mounted[marker.zoneId]
			if zone == nil then
				zone = {}
				mounted[marker.zoneId] = zone
			end
			local marked = seen[marker.zoneId]
			if marked == nil then
				marked = {}
				seen[marker.zoneId] = marked
			end
			marked[marker.poiId] = true
			local entry = zone[marker.poiId]
			local x, y = marker.projection.x, marker.projection.y
			if entry ~= nil and entry.row.x == x and entry.row.y == y then
				continue
			end
			local row: MarkerRow = table.freeze({ zoneId = marker.zoneId, poiId = marker.poiId, x = x, y = y })
			local handle = if entry ~= nil then entry.handle else nil
			if handle ~= nil then
				zone[marker.poiId] = { row = row, handle = handle }
				host.moveMarker(handle, row)
			else
				zone[marker.poiId] = { row = row, handle = host.mountMarker(row) }
			end
		end
		for zoneId, zone in mounted do
			local marked = seen[zoneId]
			for poiId, entry in zone do
				if marked == nil or not marked[poiId] then
					zone[poiId] = nil
					if entry.handle ~= nil then
						host.unmountMarker(entry.handle)
					end
				end
			end
			if next(zone) == nil then
				mounted[zoneId] = nil
			end
		end
	end

	local function apply(viewport: Viewport.Viewport)
		local nextPan = viewport.imagePan
		if pan == nil or pan.x ~= nextPan.x or pan.y ~= nextPan.y then
			local owned = table.freeze({ x = nextPan.x, y = nextPan.y })
			pan = owned
			host.setPan(owned)
		end
		local nextPlayer = viewport.player
		if player == nil or player.x ~= nextPlayer.x or player.y ~= nextPlayer.y then
			local owned = table.freeze({ x = nextPlayer.x, y = nextPlayer.y })
			player = owned
			host.setPlayer(owned)
		end
		markers(viewport.poiMarkers)
		local tracked = viewport.trackedWaypoint
		if tracked == nil then
			if waypoint ~= nil then
				waypoint = nil
				host.setWaypoint(nil)
			end
		elseif
			waypoint == nil
			or waypoint.x ~= tracked.x
			or waypoint.y ~= tracked.y
			or waypoint.edgeClamped ~= tracked.edgeClamped
		then
			local owned = table.freeze({ x = tracked.x, y = tracked.y, edgeClamped = tracked.edgeClamped })
			waypoint = owned
			host.setWaypoint(owned)
		end
	end

	local function sample<K>(input: Sample<K>): (boolean, string?)
		if disposed then
			return false, "disposed"
		end
		local result = compose({
			preferredInput = input.preferredInput,
			explicitEnabled = input.explicitEnabled,
			previousUpdateState = updateState,
			sample = input.sample,
			zoneId = input.zoneId,
			markerRows = input.markerRows,
			exploredMap = input.exploredMap,
			imageScale = input.imageScale,
			trackedWaypoint = input.trackedWaypoint,
		})
		if result == nil then
			return false, "sample_refused"
		end
		updateState = result.updateState
		if visible ~= result.surface.enabled then
			visible = result.surface.enabled
			host.setVisible(result.surface.enabled)
		end
		if result.viewportUpdate ~= nil then
			apply(result.viewportUpdate)
		end
		return true, nil
	end

	local function count(): number
		local total = 0
		for _, zone in mounted do
			for _, entry in zone do
				total += if entry.handle ~= nil then 1 else 0
			end
		end
		return total
	end

	local function dispose()
		if disposed then
			return
		end
		disposed = true
		for _, zone in mounted do
			for _, entry in zone do
				if entry.handle ~= nil then
					host.unmountMarker(entry.handle)
				end
			end
		end
		table.clear(mounted)
		if waypoint ~= nil then
			waypoint = nil
			host.setWaypoint(nil)
		end
		if visible == true then
			visible = false
			host.setVisible(false)
		end
	end

	return table.freeze({
		sample = sample,
		mounted = count,
		updateState = function(): Updates.State
			return table.clone(updateState)
		end,
		dispose = dispose,
	})
end

function Map.waypoint(config: { radius: number, normalize: (string, WorldPoint) -> Viewport.NormalizedPoint? })
	local radius, normalize = config.radius, config.normalize
	assert(finite(radius) and radius >= 0, "waypoint_radius_invalid")
	local current: Waypoint? = nil

	local function set(zoneId: string, position: WorldPoint): (boolean, string?)
		if type(zoneId) ~= "string" or zoneId == "" then
			return false, "zone_invalid"
		end
		if not finite(position.x) or not finite(position.z) then
			return false, "position_invalid"
		end
		current = table.freeze({ zoneId = zoneId, position = table.freeze({ x = position.x, z = position.z }) })
		return true, nil
	end

	local function clear(): boolean
		local had = current ~= nil
		current = nil
		return had
	end

	local function get(): Waypoint?
		return current
	end

	local function tracked(zoneId: string): Viewport.TrackedWaypoint?
		if current == nil or current.zoneId ~= zoneId then
			return nil
		end
		local position = normalize(zoneId, { x = current.position.x, z = current.position.z })
		return if position ~= nil then { zoneId = zoneId, position = { u = position.u, v = position.v } } else nil
	end

	local function arrived(zoneId: string, position: WorldPoint): boolean
		if current == nil or current.zoneId ~= zoneId then
			return false
		end
		local dx, dz = position.x - current.position.x, position.z - current.position.z
		local distance = math.sqrt(dx * dx + dz * dz)
		return finite(distance) and distance <= radius
	end

	return table.freeze({ set = set, clear = clear, get = get, tracked = tracked, arrived = arrived })
end

return table.freeze(Map)
