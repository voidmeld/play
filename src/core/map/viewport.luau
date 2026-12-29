--!strict
--!native
local Fields = require("../internal/fields")
local MapRead = require("../internal/map-read")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

local MapRevealCore = require("./exploration")
local MinimapGeometry = require("./geometry")

export type NormalizedPoint = {
	u: number,
	v: number,
}

export type MarkerRow = {
	zoneId: string,
	poiId: string,
	position: NormalizedPoint,
}

export type TrackedWaypoint = {
	zoneId: string,
	position: NormalizedPoint,
}

export type Input = {
	zoneId: string,
	exploredMap: MapRevealCore.ExploredState,
	markerRows: { MarkerRow },
	player: NormalizedPoint,
	imageScale: number,
	trackedWaypoint: TrackedWaypoint?,
}

export type PoiMarker = {
	zoneId: string,
	poiId: string,
	projection: MinimapGeometry.MarkerProjection,
}

export type Viewport = {
	imagePan: MinimapGeometry.PanOffset,
	player: MinimapGeometry.MarkerProjection,
	poiMarkers: { PoiMarker },
	trackedWaypoint: MinimapGeometry.MarkerProjection?,
}

local INPUT_FIELDS: { [string]: boolean } =
	Fields.set("zoneId", "exploredMap", "markerRows", "player", "imageScale", "trackedWaypoint")

local MARKER_FIELDS: { [string]: boolean } = Fields.set("zoneId", "poiId", "position")

local WAYPOINT_FIELDS: { [string]: boolean } = Fields.set("zoneId", "position")
local need, check = Read.need, Read.check

local function marker(value: unknown): MarkerRow
	local raw = need(Value.record(value, MARKER_FIELDS, false, false))
	return {
		zoneId = need(MapRead.text(raw.zoneId)),
		poiId = need(MapRead.text(raw.poiId)),
		position = need(MapRead.uv(raw.position)),
	}
end

local MapViewportModel = {}
function MapViewportModel.build(value: unknown): Viewport?
	return Read.from(Value.record(value, INPUT_FIELDS, false, false), function(input): Viewport
		local zone, at, scale = need(MapRead.text(input.zoneId)), need(MapRead.uv(input.player)), input.imageScale
		local index: MapRead.Index = {}
		local rows = need(Read.arrayOf(input.markerRows, math.huge, function(value: unknown): MarkerRow?
			local row = marker(value)
			return if MapRead.claim(index, row.zoneId, row.poiId) then row else nil
		end, false))
		check(index[zone] ~= nil)
		local explored = need((MapRead.explored(input.exploredMap, index)))
		local tracked: MinimapGeometry.MarkerProjection? = nil
		if input.trackedWaypoint ~= nil then
			local raw = need(Value.record(input.trackedWaypoint, WAYPOINT_FIELDS, false, false))
			check(raw.zoneId == zone)
			local waypoint = need(MapRead.uv(raw.position))
			tracked = need(MinimapGeometry.projectTrackedWaypoint(at.u, at.v, waypoint.u, waypoint.v, scale))
		end
		local markers: { PoiMarker } = {}
		local revealed = explored[zone] or {}
		for _, row in rows do
			if row.zoneId == zone and revealed[row.poiId] then
				local projection =
					need(MinimapGeometry.projectMarker(at.u, at.v, row.position.u, row.position.v, scale))
				if projection.withinWindow then
					table.insert(markers, { zoneId = zone, poiId = row.poiId, projection = projection })
				end
			end
		end
		return {
			imagePan = need(MinimapGeometry.imagePan(at.u, at.v, scale)),
			player = need(MinimapGeometry.projectMarker(at.u, at.v, at.u, at.v, scale)),
			poiMarkers = markers,
			trackedWaypoint = tracked,
		}
	end)
end

return table.freeze(MapViewportModel)
