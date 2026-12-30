--!strict
--!native

local Pair = require("./pair")
local Read = require("./read")
local Value = require("../../kernel/value")

export type NormalizedPoint = {
	u: number,
	v: number,
}

export type WorldPoint = {
	x: number,
	z: number,
}

export type Index = { [string]: { [string]: boolean } }
export type Explored = { [string]: { [string]: true } }

local MapRead = {}

function MapRead.text(value: unknown): string?
	return Value.opaque(value, math.huge)
end

function MapRead.fraction(value: unknown): number?
	local amount = Read.finite(value)
	return if amount ~= nil and amount >= 0 and amount <= 1 then amount else nil
end

function MapRead.uv(value: unknown, axis: Read.Decode<number>?): NormalizedPoint?
	local decode = axis or MapRead.fraction
	local rawU, rawV = Pair(value, "u", "v")
	local u, v = decode(rawU), decode(rawV)
	return if u == nil or v == nil then nil else { u = u, v = v }
end

function MapRead.xz(value: unknown): WorldPoint?
	local rawX, rawZ = Pair(value, "x", "z")
	local x, z = Read.finite(rawX), Read.finite(rawZ)
	return if x == nil or z == nil then nil else { x = x, z = z }
end

function MapRead.claim(index: Index, zoneId: string, poiId: string): boolean
	local zone = index[zoneId]
	if zone == nil then
		zone = {}
		index[zoneId] = zone
	end
	if zone[poiId] then
		return false
	end
	zone[poiId] = true
	return true
end

function MapRead.explored(value: unknown, index: Index): (Explored?, string?)
	local raw = Value.raw(value)
	if raw == nil then
		return nil, "explored_map_not_table"
	end
	local state: Explored = {}
	for zoneId, rawPois in raw do
		if type(zoneId) ~= "string" or zoneId == "" or index[zoneId] == nil then
			return nil, "unknown_explored_zone"
		end
		local pois = Value.raw(rawPois)
		if pois == nil then
			return nil, "explored_zone_not_table"
		end
		local zone: { [string]: true } = {}
		for poiId, revealed in pois do
			if type(poiId) ~= "string" or poiId == "" or index[zoneId][poiId] == nil then
				return nil, "unknown_explored_poi"
			elseif revealed ~= true then
				return nil, "explored_value_not_true"
			end
			zone[poiId] = true
		end
		state[zoneId] = zone
	end
	return state, nil
end

return table.freeze(MapRead)
