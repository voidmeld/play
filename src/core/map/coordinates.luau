--!strict
--!native
local Fields = require("../internal/fields")
local MapRead = require("../internal/map-read")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type Bounds = {
	minX: number,
	maxX: number,
	minZ: number,
	maxZ: number,
}

export type WorldPoint = MapRead.WorldPoint

export type NormalizedPoint = MapRead.NormalizedPoint

local BOUNDS_FIELDS: { [string]: boolean } = Fields.set("minX", "maxX", "minZ", "maxZ")

local function spans(value: unknown): (Bounds?, number, number)
	local raw = Value.record(value, BOUNDS_FIELDS, false, false)
	if raw == nil then
		return nil, 0, 0
	end
	local minX, maxX = Read.finite(raw.minX), Read.finite(raw.maxX)
	local minZ, maxZ = Read.finite(raw.minZ), Read.finite(raw.maxZ)
	if minX == nil or maxX == nil or minZ == nil or maxZ == nil then
		return nil, 0, 0
	end
	local x, z = maxX - minX, maxZ - minZ
	if not (Value.finite(x) and x > 0 and Value.finite(z) and z > 0) then
		return nil, 0, 0
	end
	return { minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ }, x, z
end

local ZoneMapProjectionCore = {}

function ZoneMapProjectionCore.worldToMap(boundsValue: unknown, worldValue: unknown): NormalizedPoint?
	local bounds, spanX, spanZ = spans(boundsValue)
	local world = MapRead.xz(worldValue)
	if bounds == nil or world == nil then
		return nil
	end
	return Value.freezeDeep({
		u = (math.clamp(world.x, bounds.minX, bounds.maxX) - bounds.minX) / spanX,
		v = (math.clamp(world.z, bounds.minZ, bounds.maxZ) - bounds.minZ) / spanZ,
	})
end

function ZoneMapProjectionCore.mapToWorld(boundsValue: unknown, normalizedValue: unknown): WorldPoint?
	local bounds, spanX, spanZ = spans(boundsValue)
	local normalized = MapRead.uv(normalizedValue, Read.finite)
	if bounds == nil or normalized == nil then
		return nil
	end
	return Value.freezeDeep({
		x = bounds.minX + math.clamp(normalized.u, 0, 1) * spanX,
		z = bounds.minZ + math.clamp(normalized.v, 0, 1) * spanZ,
	})
end

return table.freeze(ZoneMapProjectionCore)
