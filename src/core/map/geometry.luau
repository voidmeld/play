--!strict
--!native

local MapRead = require("../internal/map-read")
local Read = require("../internal/read")

local MinimapGeometry = {}

export type PanOffset = {
	x: number,
	y: number,
}

export type MarkerProjection = {
	x: number,
	y: number,
	withinWindow: boolean,
	edgeClamped: boolean,
}

local CIRCLE_RADIUS_NORMALIZED = 0.5

local fraction = MapRead.fraction

local function oversizedScale(value: unknown): number?
	local scale = Read.finite(value)
	return if scale ~= nil and scale > 1 then scale else nil
end

function MinimapGeometry.imagePan(playerU: unknown, playerV: unknown, imageScale: unknown): PanOffset?
	local u, v, scale = fraction(playerU), fraction(playerV), oversizedScale(imageScale)
	return if u == nil or v == nil or scale == nil then nil else { x = 0.5 - u * scale, y = 0.5 - v * scale }
end

function MinimapGeometry.projectMarker(
	playerU: unknown,
	playerV: unknown,
	markerU: unknown,
	markerV: unknown,
	imageScale: unknown
): MarkerProjection?
	local fromU, fromV, toU, toV = fraction(playerU), fraction(playerV), fraction(markerU), fraction(markerV)
	local scale = oversizedScale(imageScale)
	if fromU == nil or fromV == nil or toU == nil or toV == nil or scale == nil then
		return nil
	end
	local x, y = 0.5 + (toU - fromU) * scale, 0.5 + (toV - fromV) * scale
	local deltaX, deltaY = x - 0.5, y - 0.5
	local distance = math.sqrt(deltaX * deltaX + deltaY * deltaY)
	return { x = x, y = y, withinWindow = distance <= CIRCLE_RADIUS_NORMALIZED, edgeClamped = false }
end

function MinimapGeometry.projectTrackedWaypoint(
	playerU: unknown,
	playerV: unknown,
	waypointU: unknown,
	waypointV: unknown,
	imageScale: unknown
): MarkerProjection?
	local projection = MinimapGeometry.projectMarker(playerU, playerV, waypointU, waypointV, imageScale)
	if projection == nil or projection.withinWindow then
		return projection
	end
	local deltaX, deltaY = projection.x - 0.5, projection.y - 0.5
	local edgeScale = CIRCLE_RADIUS_NORMALIZED / math.sqrt(deltaX * deltaX + deltaY * deltaY)
	return { x = 0.5 + deltaX * edgeScale, y = 0.5 + deltaY * edgeScale, withinWindow = false, edgeClamped = true }
end

return table.freeze(MinimapGeometry)
