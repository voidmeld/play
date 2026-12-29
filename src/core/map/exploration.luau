--!strict
--!native
local Fields = require("../internal/fields")
local MapRead = require("../internal/map-read")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")
export type Record<K> = {
	zoneId: string,
	poiId: string,
	displayName: string,
	kind: K,
	position: { u: number, v: number },
	hub: boolean?,
}
export type CatalogValue<K> = { records: { Record<K> }, byZone: { [string]: { Record<K> } } }
export type ExploredState = { [string]: { [string]: true } }
export type Identity = { zoneId: string, poiId: string }
export type WorldPoint = { x: number, z: number }
export type Poi = { zoneId: string, poiId: string, position: WorldPoint }
export type Observation = { zoneId: string, position: WorldPoint }
export type RevealResult = { ok: boolean, reason: string?, state: ExploredState, discoveries: { Identity } }
export type Presentation<K> = { zoneId: string, poiId: string, name: string, kind: K, hub: boolean? }
export type Transition<K> = { state: ExploredState, presentations: { Presentation<K> } }
export type System<K> = {
	catalog: { normalize: (unknown) -> CatalogValue<K>? },
	reveal: {
		emptyState: () -> ExploredState,
		transition: (ExploredState, Observation, { Poi }) -> RevealResult,
		REVEAL_RADIUS_STUDS: number,
	},
	state: {
		defaultState: () -> ExploredState,
		resetState: () -> ExploredState,
		normalize: (unknown, unknown) -> ExploredState?,
		merge: (unknown, unknown, unknown) -> ExploredState?,
		ordered: (unknown, unknown) -> { Identity }?,
	},
	discovery: { project: (unknown, unknown) -> { Presentation<K> }? },
	pipeline: { transition: (unknown, unknown, unknown, unknown) -> Transition<K>? },
}
type Index = MapRead.Index

local markerFields = Fields.set("zoneId", "poiId", "displayName", "kind", "position", "hub")
local poiFields = Fields.set("zoneId", "poiId", "position")
local observationFields = Fields.set("zoneId", "position")
local identityFields = Fields.set("zoneId", "poiId")
local need, check = Read.need, Read.check
local text, claim, readState = MapRead.text, MapRead.claim, MapRead.explored

local function readIdentity(value: unknown): Identity?
	return Read.from(Value.record(value, identityFields, false, false), function(raw): Identity
		return { zoneId = need(text(raw.zoneId)), poiId = need(text(raw.poiId)) }
	end)
end

local function reveal(state: ExploredState, zoneId: string, poiId: string)
	local zone = state[zoneId]
	if zone == nil then
		zone = {}
		state[zoneId] = zone
	end
	zone[poiId] = true
end

local function readPois(value: unknown): ({ Poi }?, Index?, string?)
	local raw = Value.raw(value)
	if raw == nil then
		return nil, nil, "poi_rows_not_table"
	end
	local count = 0
	for key in raw do
		if type(key) ~= "number" or key ~= math.floor(key) or key < 1 then
			return nil, nil, "poi_rows_not_array"
		end
		count += 1
	end
	if count == 0 then
		return nil, nil, "poi_rows_empty"
	end
	local rows: { Poi } = {}
	local index: Index = {}
	for at = 1, count do
		if raw[at] == nil then
			return nil, nil, "poi_rows_not_contiguous"
		elseif type(raw[at]) ~= "table" then
			return nil, nil, "poi_row_not_table"
		end
		local row = Value.record(raw[at], poiFields, false, false)
		if row == nil then
			return nil, nil, "poi_row_unknown_field"
		end
		local zoneId, poiId, position = text(row.zoneId), text(row.poiId), MapRead.xz(row.position)
		if zoneId == nil then
			return nil, nil, "invalid_poi_zone_id"
		elseif poiId == nil then
			return nil, nil, "invalid_poi_id"
		elseif position == nil then
			return nil, nil, "invalid_poi_position"
		elseif not claim(index, zoneId, poiId) then
			return nil, nil, "duplicate_poi"
		end
		table.insert(rows, { zoneId = zoneId, poiId = poiId, position = position })
	end
	return rows, index, nil
end

local function readObservation(value: unknown, index: Index): (Observation?, string?)
	if type(value) ~= "table" then
		return nil, "observation_not_table"
	end
	local raw = Value.record(value, observationFields, false, false)
	if raw == nil then
		return nil, "observation_unknown_field"
	end
	local zone, position = text(raw.zoneId), MapRead.xz(raw.position)
	if zone == nil then
		return nil, "invalid_observation_zone_id"
	elseif index[zone] == nil then
		return nil, "unknown_observation_zone"
	elseif position == nil then
		return nil, "invalid_observation_position"
	end
	return { zoneId = zone, position = position }, nil
end

local function discover(
	previous: unknown,
	observationValue: unknown,
	poiValues: unknown,
	radius: number
): (ExploredState?, { Identity }, string?)
	local rows, index, rowReason = readPois(poiValues)
	if rows == nil or index == nil then
		return nil, {}, rowReason
	end
	local state, stateReason = readState(previous, index)
	if state == nil then
		return nil, {}, stateReason
	end
	local observation, observationReason = readObservation(observationValue, index)
	if observation == nil then
		return nil, {}, observationReason
	end
	local discoveries: { Identity } = {}
	local zone = state[observation.zoneId]
	for _, row in rows do
		if row.zoneId == observation.zoneId and (zone == nil or zone[row.poiId] ~= true) then
			local dx, dz = observation.position.x - row.position.x, observation.position.z - row.position.z
			local distance = Read.finite(dx * dx + dz * dz)
			if distance == nil then
				return nil, {}, "nonfinite_distance"
			elseif distance <= radius * radius then
				table.insert(discoveries, { zoneId = row.zoneId, poiId = row.poiId })
			end
		end
	end
	for _, row in discoveries do
		reveal(state, row.zoneId, row.poiId)
	end
	return state, discoveries, nil
end

local function empty(): ExploredState
	return {}
end

local Exploration = {}
function Exploration.new<K>(config: { read readKind: (unknown) -> K?, read revealRadius: number }): System<K>
	assert(
		config.revealRadius == config.revealRadius and config.revealRadius >= 0 and config.revealRadius < math.huge,
		"invalid reveal radius"
	)
	type Catalog = CatalogValue<K>
	type Marker = Record<K>
	local function readMarker(value: unknown): Marker?
		return Read.from(Value.record(value, markerFields, false, false), function(raw): Marker
			local kind = need(config.readKind(raw.kind))
			check(type(raw.kind) == "string" and kind == raw.kind)
			return {
				zoneId = need(text(raw.zoneId)),
				poiId = need(text(raw.poiId)),
				displayName = need(text(raw.displayName)),
				kind = kind,
				position = need(MapRead.uv(raw.position)),
				hub = Read.optional(raw.hub, Shape.boolean),
			}
		end)
	end
	local function readCatalog(value: unknown): (Catalog?, Index)
		local byZone: { [string]: { Marker } } = {}
		local index: Index = {}
		local records = Read.arrayOf(value, math.huge, function(row: unknown): Marker?
			local record = readMarker(row)
			if record == nil or not claim(index, record.zoneId, record.poiId) then
				return nil
			end
			local bucket = byZone[record.zoneId] or {}
			local copy = table.clone(record)
			copy.position = table.clone(record.position)
			table.insert(bucket, copy)
			byZone[record.zoneId] = bucket
			return record
		end, false)
		return if records == nil then nil else { records = records, byZone = byZone }, index
	end
	local function normalize(value: unknown): Catalog?
		return (readCatalog(value))
	end
	local function transitionReveal(
		previous: ExploredState,
		observationValue: Observation,
		poiValues: { Poi }
	): RevealResult
		local state, discoveries, reason = discover(previous, observationValue, poiValues, config.revealRadius)
		return if state == nil
			then { ok = false, reason = reason, state = previous, discoveries = {} }
			else { ok = true, state = state, discoveries = discoveries }
	end
	local function normalizeState(value: unknown, markerRows: unknown): ExploredState?
		local catalog, index = readCatalog(markerRows)
		return if catalog == nil then nil else (readState(value, index))
	end
	local function merge(previousValue: unknown, additionsValue: unknown, markerRows: unknown): ExploredState?
		local catalog, index = readCatalog(markerRows)
		if catalog == nil then
			return nil
		end
		local previous, additions = readState(previousValue, index), readState(additionsValue, index)
		if previous == nil or additions == nil then
			return nil
		end
		for zoneId, entries in additions do
			previous[zoneId] = previous[zoneId] or {}
			for poiId in entries do
				previous[zoneId][poiId] = true
			end
		end
		return previous
	end
	local function ordered(value: unknown, markerRows: unknown): { Identity }?
		local catalog, index = readCatalog(markerRows)
		local state = readState(value, index)
		if catalog == nil or state == nil then
			return nil
		end
		local result: { Identity } = {}
		for _, row in catalog.records do
			local zone = state[row.zoneId]
			if zone ~= nil and zone[row.poiId] then
				table.insert(result, { zoneId = row.zoneId, poiId = row.poiId })
			end
		end
		return result
	end
	local function presentations(values: unknown, markerRows: unknown): { Presentation<K> }?
		local catalog = normalize(markerRows)
		if catalog == nil then
			return nil
		end
		local seen: Index = {}
		return Read.arrayOf(values, math.huge, function(value: unknown): Presentation<K>?
			local row = readIdentity(value)
			if row == nil or not claim(seen, row.zoneId, row.poiId) then
				return nil
			end
			for _, marker in catalog.byZone[row.zoneId] or {} do
				if marker.poiId == row.poiId then
					return {
						zoneId = row.zoneId,
						poiId = row.poiId,
						name = marker.displayName,
						kind = marker.kind,
						hub = marker.hub,
					}
				end
			end
			return nil
		end, false)
	end
	local function transition(
		previousValue: unknown,
		observationValue: unknown,
		poiValues: unknown,
		markerRows: unknown
	): Transition<K>?
		local catalog, expected = readCatalog(markerRows)
		local pois = readPois(poiValues)
		if catalog == nil or pois == nil or #pois ~= #catalog.records then
			return nil
		end
		for _, poi in pois do
			local zone = expected[poi.zoneId]
			if zone == nil or not zone[poi.poiId] then
				return nil
			end
		end
		local state, discoveries = discover(previousValue, observationValue, pois, config.revealRadius)
		local projected = if state == nil then nil else presentations(discoveries, markerRows)
		if state == nil or projected == nil then
			return nil
		end
		local result: Transition<K> = { state = state, presentations = projected }
		return Value.freezeDeep(result)
	end
	local result: System<K> = {
		catalog = { normalize = normalize },
		reveal = { emptyState = empty, transition = transitionReveal, REVEAL_RADIUS_STUDS = config.revealRadius },
		state = {
			defaultState = empty,
			resetState = empty,
			normalize = normalizeState,
			merge = merge,
			ordered = ordered,
		},
		discovery = { project = presentations },
		pipeline = { transition = transition },
	}
	return Value.freezeDeep(result)
end
return Value.freezeDeep(Exploration)
