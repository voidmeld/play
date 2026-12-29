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

export type WorldPoint = {
	x: number,
	z: number,
}

export type NormalizedPoint = {
	u: number,
	v: number,
}

local BOUNDS_FIELDS: { [string]: boolean } = Fields.set("minX", "maxX", "minZ", "maxZ")

local need = Read.need

local function positive(value: number): number
	Read.check(Value.finite(value) and value > 0)
	return value
end

type Spans = { bounds: Bounds, x: number, z: number }

local function spans(value: unknown): Spans?
	return Read.from(Value.record(value, BOUNDS_FIELDS, false, false), function(raw): Spans
		local bounds: Bounds = {
			minX = need(Read.finite(raw.minX)),
			maxX = need(Read.finite(raw.maxX)),
			minZ = need(Read.finite(raw.minZ)),
			maxZ = need(Read.finite(raw.maxZ)),
		}
		return { bounds = bounds, x = positive(bounds.maxX - bounds.minX), z = positive(bounds.maxZ - bounds.minZ) }
	end)
end

local ZoneMapProjectionCore = {}

function ZoneMapProjectionCore.worldToMap(boundsValue: unknown, worldValue: unknown): NormalizedPoint?
	local span, world = spans(boundsValue), MapRead.xz(worldValue)
	if span == nil or world == nil then
		return nil
	end
	local bounds = span.bounds
	return Value.freezeDeep({
		u = (math.clamp(world.x, bounds.minX, bounds.maxX) - bounds.minX) / span.x,
		v = (math.clamp(world.z, bounds.minZ, bounds.maxZ) - bounds.minZ) / span.z,
	})
end

function ZoneMapProjectionCore.mapToWorld(boundsValue: unknown, normalizedValue: unknown): WorldPoint?
	local span, normalized = spans(boundsValue), MapRead.uv(normalizedValue, Read.finite)
	if span == nil or normalized == nil then
		return nil
	end
	return Value.freezeDeep({
		x = span.bounds.minX + math.clamp(normalized.u, 0, 1) * span.x,
		z = span.bounds.minZ + math.clamp(normalized.v, 0, 1) * span.z,
	})
end

return table.freeze(ZoneMapProjectionCore)
