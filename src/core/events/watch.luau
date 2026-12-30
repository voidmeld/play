--!strict
--!native
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Phase = "dormant" | "active" | "succeeded" | "failed" | "recovery"

export type WorkPoint = { id: string, actionText: string, position: { x: number, y: number, z: number } }

export type Event = {
	workPoints: { WorkPoint },
	protectionPlacementIds: { string },
	id: string,
	realmId: string,
	zoneKey: string,
	surfacePoiId: string,
	surfaceName: string,
	questId: string,
	mobId: string,
	arrivalText: string,
	activeText: string,
	successText: string,
	failureText: string,
	rewardId: string,
	durationSec: number,
	recoverySec: number,
	maxParticipants: number,
}

export type State = {
	workDone: { [string]: boolean },
	protectionCount: number,
	lastClockSec: number,
	cycle: number,
	phase: Phase,
	startedAtSec: number?,
	endsAtSec: number?,
	recoversAtSec: number?,
	target: number,
	progress: number,
	participantCount: number,
	participants: { [string]: boolean },
	contributions: { [string]: number },
	contributionEvents: { [string]: string },
	claims: { [string]: string },
}

export type Result = {
	state: State,
	ok: boolean,
	reason: string?,
	replayed: boolean,
	rewardId: string?,
	rewardTicket: string?,
}

export type Config = {
	realms: { [string]: boolean },
	workPointCount: number,
	minProtectionPlacements: number,
	protectionTarget: number,
	ticketPrefix: string,
	ordinaryTiers: { [string]: boolean },
}
local EVENT_KEYS: { [string]: boolean } = Fields.set(
	"workPoints",
	"protectionPlacementIds",
	"id",
	"realmId",
	"zoneKey",
	"surfacePoiId",
	"surfaceName",
	"questId",
	"mobId",
	"arrivalText",
	"activeText",
	"successText",
	"failureText",
	"rewardId",
	"durationSec",
	"recoverySec",
	"maxParticipants"
)
local WORK_POINT_KEYS: { [string]: boolean } = Fields.set("id", "actionText", "position")
local POINT_KEYS: { [string]: boolean } = Fields.set("x", "y", "z")
local SETTLED: { [string]: boolean } = Fields.set("succeeded", "failed", "recovery")
local need, check = Read.need, Read.check

local function text(value: unknown): string?
	return Value.opaque(value, math.huge)
end

local function count(value: unknown): number?
	return Value.whole(value, 1, math.huge)
end

local function readWorkPoint(value: unknown): WorkPoint
	local raw = need(Value.record(value, WORK_POINT_KEYS, false, false))
	local position = need(Value.record(raw.position, POINT_KEYS, false, false))
	return {
		id = need(text(raw.id)),
		actionText = need(text(raw.actionText)),
		position = {
			x = need(Read.finite(position.x)),
			y = need(Read.finite(position.y)),
			z = need(Read.finite(position.z)),
		},
	}
end

local function copyState(state: State): State
	local copy = table.clone(state)
	copy.workDone, copy.participants = table.clone(state.workDone), table.clone(state.participants)
	copy.contributions = table.clone(state.contributions)
	copy.contributionEvents, copy.claims = table.clone(state.contributionEvents), table.clone(state.claims)
	return copy
end

local function dormant(lastClockSec: number, cycle: number): State
	return {
		workDone = {},
		protectionCount = 0,
		lastClockSec = lastClockSec,
		cycle = cycle,
		phase = "dormant",
		startedAtSec = nil,
		endsAtSec = nil,
		recoversAtSec = nil,
		target = 0,
		progress = 0,
		participantCount = 0,
		participants = {},
		contributions = {},
		contributionEvents = {},
		claims = {},
	}
end

local function refused(state: State, reason: string): Result
	return { state = state, ok = false, reason = reason, replayed = false }
end

local function accepted(state: State, replayed: boolean, rewardId: string?, rewardTicket: string?): Result
	return { state = state, ok = true, replayed = replayed, rewardId = rewardId, rewardTicket = rewardTicket }
end

local function credit(state: State, actorId: string)
	state.contributions[actorId] = (state.contributions[actorId] or 0) + 1
end

local System = {}
function System.watch(config: Config)
	local REALMS = config.realms
	local PublicWatchCore = {}

	function PublicWatchCore.projectEvent(value: unknown): Event?
		return Read.from(Value.record(value, EVENT_KEYS, false, false), function(raw): Event
			local realmId = need(text(raw.realmId))
			local workPoints = need(Read.arrayOf(raw.workPoints, math.huge, readWorkPoint, false))
			local placementIds = need(Read.arrayOf(raw.protectionPlacementIds, math.huge, text, false))
			check(
				REALMS[realmId] == true
					and #workPoints == config.workPointCount
					and not (#placementIds < config.minProtectionPlacements)
			)
			local seen: { [string]: boolean } = {}
			for _, point in workPoints do
				check(not seen[point.id])
				seen[point.id] = true
			end
			for _, id in placementIds do
				check(not seen[id])
				seen[id] = true
			end
			return Value.freezeDeep({
				workPoints = workPoints,
				protectionPlacementIds = placementIds,
				id = need(text(raw.id)),
				realmId = realmId,
				zoneKey = need(text(raw.zoneKey)),
				surfacePoiId = need(text(raw.surfacePoiId)),
				surfaceName = need(text(raw.surfaceName)),
				questId = need(text(raw.questId)),
				mobId = need(text(raw.mobId)),
				arrivalText = need(text(raw.arrivalText)),
				activeText = need(text(raw.activeText)),
				successText = need(text(raw.successText)),
				failureText = need(text(raw.failureText)),
				rewardId = need(text(raw.rewardId)),
				durationSec = need(count(raw.durationSec)),
				recoverySec = need(count(raw.recoverySec)),
				maxParticipants = need(count(raw.maxParticipants)),
			})
		end)
	end

	function PublicWatchCore.protectionBindingsValid(event: Event, placements: unknown, mobs: unknown): boolean
		local entries, rows = Value.raw(placements), Value.raw(mobs)
		if entries == nil or rows == nil then
			return false
		end
		local ordinary: { [unknown]: boolean } = {}
		for _, value in rows do
			local row = Value.raw(value)
			if
				row ~= nil
				and type(row.tier) == "string"
				and type(row.id) == "string"
				and config.ordinaryTiers[row.tier]
			then
				ordinary[row.id] = true
			end
		end
		for _, id in event.protectionPlacementIds do
			local placement = Value.raw(entries[id])
			if placement == nil or type(placement.mobId) ~= "string" or not ordinary[placement.mobId] then
				return false
			end
		end
		return #event.protectionPlacementIds >= config.minProtectionPlacements
	end

	function PublicWatchCore.emptyState(): State
		return dormant(0, 0)
	end

	function PublicWatchCore.sync(state: State, event: Event, nowSec: number): Result
		if not Value.finite(nowSec) or nowSec < state.lastClockSec then
			return refused(state, "sync_refused")
		end
		local nextState = copyState(state)
		nextState.lastClockSec = nowSec
		if nextState.phase == "active" and nowSec >= assert(Shape.number(nextState.endsAtSec)) then
			nextState.phase = if nextState.progress >= nextState.target then "succeeded" else "failed"
			nextState.recoversAtSec = nowSec + event.recoverySec
		end
		if SETTLED[nextState.phase] and nextState.recoversAtSec ~= nil and nowSec >= nextState.recoversAtSec then
			nextState = dormant(nowSec, nextState.cycle)
		end
		return accepted(nextState, false)
	end

	function PublicWatchCore.join(
		state: State,
		event: Event,
		actorId: string,
		actorRealmId: string,
		nowSec: number
	): Result
		local synced = PublicWatchCore.sync(state, event, nowSec)
		if not synced.ok then
			return synced
		end
		local nextState = synced.state
		if text(actorId) == nil or actorRealmId ~= event.realmId then
			return refused(nextState, "participant_refused")
		end
		if nextState.phase == "dormant" then
			nextState = dormant(nowSec, nextState.cycle + 1)
			nextState.phase = "active"
			nextState.startedAtSec, nextState.endsAtSec = nowSec, nowSec + event.durationSec
			nextState.target = config.workPointCount + config.protectionTarget
		elseif nextState.phase ~= "active" then
			return refused(nextState, "event_not_active")
		elseif nextState.participants[actorId] then
			return accepted(nextState, true)
		elseif nextState.participantCount >= event.maxParticipants then
			return refused(nextState, "watch_full")
		end
		nextState.participants[actorId] = true
		nextState.participantCount += 1
		return accepted(nextState, false)
	end

	local function finish(nextState: State, event: Event, nowSec: number): Result
		nextState.progress = nextState.protectionCount
		for _ in nextState.workDone do
			nextState.progress += 1
		end
		if nextState.progress == config.workPointCount + config.protectionTarget then
			nextState.phase = "succeeded"
			nextState.recoversAtSec = nowSec + event.recoverySec
		end
		return accepted(nextState, false)
	end

	function PublicWatchCore.work(
		state: State,
		event: Event,
		actorId: string,
		realmId: string,
		pointId: string,
		nowSec: number
	): Result
		local synced = PublicWatchCore.sync(state, event, nowSec)
		if not synced.ok then
			return synced
		end
		local nextState = synced.state
		if realmId ~= event.realmId or not nextState.participants[actorId] then
			return refused(nextState, "contributor_refused")
		end
		local authored = false
		for _, point in event.workPoints do
			if point.id == pointId then
				authored = true
			end
		end
		if not authored then
			return refused(nextState, "work_refused")
		elseif nextState.workDone[pointId] then
			return accepted(nextState, true)
		elseif nextState.phase ~= "active" then
			return refused(nextState, "event_not_active")
		end
		nextState.workDone[pointId] = true
		credit(nextState, actorId)
		return finish(nextState, event, nowSec)
	end

	function PublicWatchCore.protect(
		state: State,
		event: Event,
		eventId: string,
		actorIds: { string },
		nowSec: number
	): Result
		local synced = PublicWatchCore.sync(state, event, nowSec)
		if not synced.ok then
			return synced
		end
		local nextState = synced.state
		if nextState.contributionEvents[eventId] ~= nil then
			return accepted(nextState, true)
		elseif nextState.phase ~= "active" or nextState.protectionCount >= config.protectionTarget then
			return refused(nextState, "protection_complete")
		end
		local eligible: { [string]: boolean } = {}
		for _, actorId in actorIds do
			if nextState.participants[actorId] then
				eligible[actorId] = true
			end
		end
		if next(eligible) == nil or text(eventId) == nil then
			return refused(nextState, "contributor_refused")
		end
		for actorId in eligible do
			credit(nextState, actorId)
		end
		nextState.contributionEvents[eventId] = "protection"
		nextState.protectionCount += 1
		return finish(nextState, event, nowSec)
	end

	function PublicWatchCore.leave(state: State, event: Event, actorId: string, nowSec: number): Result
		local synced = PublicWatchCore.sync(state, event, nowSec)
		if not synced.ok then
			return synced
		end
		local nextState = synced.state
		if nextState.phase ~= "active" or not nextState.participants[actorId] then
			return accepted(nextState, true)
		end
		nextState.participants[actorId] = nil
		nextState.participantCount -= 1
		return accepted(nextState, false)
	end

	function PublicWatchCore.claim(
		state: State,
		event: Event,
		actorId: string,
		actorRealmId: string,
		nowSec: number
	): Result
		local synced = PublicWatchCore.sync(state, event, nowSec)
		local nextState = synced.state
		if not synced.ok or nextState.phase ~= "succeeded" then
			return refused(nextState, "claim_unavailable")
		elseif text(actorId) == nil or actorRealmId ~= event.realmId or (nextState.contributions[actorId] or 0) < 1 then
			return refused(nextState, "no_eligible_contribution")
		end
		local ticket = table.concat({ config.ticketPrefix, event.id, tostring(nextState.cycle), actorId }, ":")
		local prior = nextState.claims[actorId]
		if prior ~= nil then
			return accepted(nextState, true, event.rewardId, prior)
		end
		nextState.claims[actorId] = ticket
		return accepted(nextState, false, event.rewardId, ticket)
	end

	return table.freeze(PublicWatchCore)
end
return table.freeze(System)
