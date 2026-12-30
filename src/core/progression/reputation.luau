--!strict
--!native
local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Trust = require("../internal/trust")
local Value = require("../../kernel/value")
export type EventKind = string

export type Event = {
	eventId: string,
	kind: EventKind,
	accountId: string,
	realmId: string,
	seasonId: string,
	units: number,
	at: number,
}

export type State = {
	events: { Event },
}

export type ApplyResult = {
	state: State,
	replayed: boolean,
	points: number,
}

export type Ladder = {
	seasonId: string,
	thresholds: { number },
	pointsPerUnit: { [string]: number },
	rankNames: { [string]: { string } },
}

export type Standing = {
	accountId: string,
	realmId: string,
	seasonId: string,
	points: number,
	rank: number,
	rankName: string?,
	nextRankAt: number?,
	pointsToNextRank: number?,
	lifetimePoints: number,
}

export type Config = {
	maxText: number,
	maxAt: number,
	maxUnits: number,
	maxPointsPerUnit: number,
	maxThreshold: number,
	kinds: { [string]: boolean },
	realms: { [string]: boolean },
	increasingIncrements: boolean,
	firstGrantReachesRank: boolean,
}

local EVENT_FIELDS = Fields.set("eventId", "kind", "accountId", "realmId", "seasonId", "units", "at")
local STATE_FIELDS = Fields.set("events")
local LADDER_FIELDS = Fields.set("seasonId", "thresholds", "pointsPerUnit", "rankNames")

local function eventsEqual(a: Event, b: Event): boolean
	return a.eventId == b.eventId
		and a.kind == b.kind
		and a.accountId == b.accountId
		and a.realmId == b.realmId
		and a.seasonId == b.seasonId
		and a.units == b.units
		and a.at == b.at
end

local function rankOf(thresholds: { number }, points: number): number
	local rank = 0
	for index, threshold in thresholds do
		if points < threshold then
			break
		end
		rank = index
	end
	return rank
end

local Reputation = {}
function Reputation.create(config: Config)
	local MAX_TEXT = config.maxText
	local MAX_AT = config.maxAt
	local MAX_UNITS = config.maxUnits
	local MAX_POINTS_PER_UNIT = config.maxPointsPerUnit
	local MAX_THRESHOLD = config.maxThreshold
	local KINDS = table.freeze(table.clone(config.kinds))
	local REALMS = table.freeze(table.clone(config.realms))

	local function text(value: unknown): string?
		return Value.opaque(value, MAX_TEXT)
	end

	local function decodeEvent(value: unknown, needed: Codec.RequireField): Event
		local raw = needed(Value.record(value, EVENT_FIELDS, false, false), "event_shape_invalid")
		local event: Event = {
			eventId = needed(text(raw.eventId), "event_id_invalid"),
			kind = needed(Read.known(KINDS, raw.kind), "event_kind_invalid"),
			accountId = needed(text(raw.accountId), "account_invalid"),
			realmId = needed(Read.known(REALMS, raw.realmId), "realm_unknown"),
			seasonId = needed(text(raw.seasonId), "season_invalid"),
			units = needed(Value.whole(raw.units, 1, MAX_UNITS), "units_invalid"),
			at = needed(Read.finite(raw.at), "time_invalid"),
		}
		Read.demand(needed, event.at >= 0 and event.at <= MAX_AT, "time_invalid")
		return event
	end

	local function projectEvent(value: unknown): (Event?, string?)
		local event, reason = Read.attempt(function(needed): Event
			return decodeEvent(value, needed)
		end)
		return Value.freezeDeep(event), reason
	end

	local function decodeLadder(value: unknown): (Ladder?, string?)
		local source = Value.record(value, LADDER_FIELDS, false, false)
		if source == nil then
			return nil, "ladder_shape_invalid"
		end
		local seasonId = text(source.seasonId)
		if seasonId == nil then
			return nil, "season_invalid"
		end

		local thresholds: { number } = {}
		local previousThreshold, previousIncrement = 0, 0
		for index, candidate in Value.dense(source.thresholds, math.huge, false) or {} do
			local threshold = Value.whole(candidate, 1, MAX_THRESHOLD)
			if threshold == nil or threshold - previousThreshold < 1 then
				return nil, "thresholds_invalid"
			end
			local increment = threshold - previousThreshold
			if config.increasingIncrements and increment <= previousIncrement then
				return nil, "curve_not_front_loaded"
			end
			thresholds[index] = threshold
			previousThreshold, previousIncrement = threshold, increment
		end
		if #thresholds == 0 then
			return nil, "thresholds_invalid"
		end

		if type(source.pointsPerUnit) ~= "table" then
			return nil, "rates_incomplete"
		end
		local pointsPerUnit: { [string]: number } = {}
		local cheapestGrant = math.huge
		for key, candidate in source.pointsPerUnit do
			local kind, rate = Read.known(KINDS, key), Value.whole(candidate, 1, MAX_POINTS_PER_UNIT)
			if kind == nil then
				return nil, "rates_incomplete"
			elseif rate == nil then
				return nil, "rate_invalid"
			end
			pointsPerUnit[kind] = rate
			cheapestGrant = math.min(cheapestGrant, rate)
		end
		for kind in KINDS do
			if pointsPerUnit[kind] == nil then
				return nil, "rates_incomplete"
			end
		end
		if cheapestGrant == math.huge or (config.firstGrantReachesRank and thresholds[1] > cheapestGrant) then
			return nil, "first_rung_unreachable"
		end

		if type(source.rankNames) ~= "table" then
			return nil, "rank_names_incomplete"
		end
		local rankNames: { [string]: { string } } = {}
		for key, ladder in source.rankNames do
			local realmId, rows = Read.known(REALMS, key), Value.dense(ladder, math.huge, false)
			if realmId == nil then
				return nil, "rank_names_incomplete"
			elseif rows ~= nil and #rows ~= #thresholds then
				return nil, "rank_names_length_mismatch"
			end
			local names = Read.uniqueStrings(rows, math.huge, MAX_TEXT)
			if names == nil then
				return nil, "rank_name_invalid"
			end
			rankNames[realmId] = names
		end
		for realmId in REALMS do
			if rankNames[realmId] == nil then
				return nil, "rank_names_incomplete"
			end
		end

		return {
			seasonId = seasonId,
			thresholds = thresholds,
			pointsPerUnit = pointsPerUnit,
			rankNames = rankNames,
		},
			nil
	end

	local knownLadder = Trust(function(value: unknown): Ladder?
		return (decodeLadder(value))
	end)

	local function projectLadder(value: unknown): (Ladder?, string?)
		local ladder = knownLadder(value)
		return ladder, if ladder == nil then select(2, decodeLadder(value)) else nil
	end

	local project, admit = Trust(function(value: unknown): State?
		return (
			Read.attempt(function(needed): State
				local source = needed(Value.record(value, STATE_FIELDS, false, false), "state_invalid")
				local rows: { Event }, seen: { [string]: boolean }, lastAt = {}, {}, 0
				for index, entry in needed(Value.dense(source.events, math.huge, false), "state_invalid") do
					local row = decodeEvent(entry, needed)
					Read.demand(needed, not seen[row.eventId] and row.at >= lastAt, "state_invalid")
					rows[index], seen[row.eventId], lastAt = row, true, row.at
				end
				return { events = rows }
			end)
		)
	end)

	local function open(stateValue: unknown, ladderValue: unknown): (State?, Ladder?, string?)
		local state = project(stateValue)
		if state == nil then
			return nil, nil, "state_invalid"
		end
		local ladder, ladderReason = projectLadder(ladderValue)
		return state, ladder, ladderReason
	end

	local function applied(state: State, replayed: boolean, points: number): ApplyResult
		return Value.freezeDeep({ state = state, replayed = replayed, points = points })
	end

	local Ledger = {}

	function Ledger.emptyState(): State
		return Value.freezeDeep({ events = {} })
	end

	function Ledger.projectEvent(value: unknown): (Event?, string?)
		return projectEvent(value)
	end

	function Ledger.projectState(value: unknown): (State?, string?)
		local state = project(value)
		return state, if state == nil then "state_invalid" else nil
	end

	function Ledger.projectLadder(value: unknown): (Ladder?, string?)
		return projectLadder(value)
	end

	function Ledger.pointsFor(ladder: Ladder, kind: EventKind, units: number): number
		return ladder.pointsPerUnit[kind] * units
	end

	function Ledger.rankFor(ladderValue: unknown, pointsValue: unknown): (number?, string?)
		local ladder, ladderReason = projectLadder(ladderValue)
		if ladder == nil then
			return nil, ladderReason
		end
		local points = Value.whole(pointsValue, 0, math.huge)
		if points == nil then
			return nil, "units_invalid"
		end
		return rankOf(ladder.thresholds, points), nil
	end

	function Ledger.apply(stateValue: unknown, eventValue: unknown, ladderValue: unknown): (ApplyResult?, string?)
		local state, ladder, reason = open(stateValue, ladderValue)
		if state == nil or ladder == nil then
			return nil, reason
		end
		local row, eventReason = projectEvent(eventValue)
		if row == nil then
			return nil, eventReason
		end
		for _, existing in state.events do
			if existing.eventId == row.eventId then
				if not eventsEqual(existing, row) then
					return nil, "event_id_conflict"
				end
				return applied(state, true, 0), nil
			end
		end
		local latest = state.events[#state.events]
		if latest ~= nil and row.at < latest.at then
			return nil, "time_regressed"
		end
		local events = table.clone(state.events)
		table.insert(events, row)
		table.freeze(events)
		return applied(admit({ events = events }), false, ladder.pointsPerUnit[row.kind] * row.units), nil
	end

	function Ledger.standings(stateValue: unknown, ladderValue: unknown): ({ Standing }?, string?)
		local state, ladder, reason = open(stateValue, ladderValue)
		if state == nil or ladder == nil then
			return nil, reason
		end

		local keys: { string } = {}
		local byKey: { [string]: Standing } = {}
		local lifetimeByRealmKey: { [string]: number } = {}
		for _, row in state.events do
			local points = ladder.pointsPerUnit[row.kind] * row.units
			local realmKey = row.accountId .. "\0" .. row.realmId
			local key = realmKey .. "\0" .. row.seasonId
			local standing: Standing = byKey[key]
				or {
					accountId = row.accountId,
					realmId = row.realmId,
					seasonId = row.seasonId,
					points = 0,
					rank = 0,
					lifetimePoints = 0,
				}
			if byKey[key] == nil then
				table.insert(keys, key)
				byKey[key] = standing
			end
			standing.points += points
			lifetimeByRealmKey[realmKey] = (lifetimeByRealmKey[realmKey] or 0) + points
		end
		table.sort(keys)

		local rows: { Standing } = {}
		for index, key in keys do
			local standing = byKey[key]
			local rank = rankOf(ladder.thresholds, standing.points)
			local nextRankAt: number? = ladder.thresholds[rank + 1]
			standing.rank = rank
			standing.rankName = if rank > 0 then ladder.rankNames[standing.realmId][rank] else nil
			standing.nextRankAt = nextRankAt
			standing.pointsToNextRank = if nextRankAt == nil then nil else nextRankAt - standing.points
			standing.lifetimePoints = lifetimeByRealmKey[standing.accountId .. "\0" .. standing.realmId]
			rows[index] = standing
		end
		return Value.freezeDeep(rows), nil
	end

	Ledger.REASONS = Value.freezeDeep({
		"state_invalid",
		"event_shape_invalid",
		"event_id_invalid",
		"event_kind_invalid",
		"account_invalid",
		"realm_unknown",
		"season_invalid",
		"units_invalid",
		"time_invalid",
		"event_id_conflict",
		"time_regressed",
		"ladder_shape_invalid",
		"thresholds_invalid",
		"curve_not_front_loaded",
		"rates_incomplete",
		"rate_invalid",
		"first_rung_unreachable",
		"rank_names_incomplete",
		"rank_names_length_mismatch",
		"rank_name_invalid",
	})
	Ledger.KINDS = KINDS
	Ledger.REALMS = REALMS
	Ledger.MAX_TEXT = MAX_TEXT
	Ledger.MAX_AT = MAX_AT
	Ledger.MAX_UNITS = MAX_UNITS
	Ledger.MAX_POINTS_PER_UNIT = MAX_POINTS_PER_UNIT
	Ledger.MAX_THRESHOLD = MAX_THRESHOLD

	return Value.freezeDeep(Ledger)
end
return Value.freezeDeep(Reputation)
