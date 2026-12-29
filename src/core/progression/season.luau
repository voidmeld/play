--!strict
--!native

local Allowance = require("../internal/allowance")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Event = { eventId: string, kind: string, units: number, atSec: number, scope: string?, contested: boolean? }

export type State = {
	schemaVersion: number,
	seasonId: string,
	xp: number,
	objectiveProgress: { [string]: number },
	completedObjectives: { [string]: boolean },
	claimedTiers: { [string]: boolean },
	receiptOrder: { { eventId: string, atSec: number } },
	endsAtSec: number,
	earnedTier: number,
	contributionUnitsByWeek: { [string]: number },
	doorCycle: string,
	doorUnits: number,
}

export type Result = { ok: boolean, state: State?, replayed: boolean, reason: string?, awarded: number? }
export type PlaySource = { kind: string, xpPerUnit: number, maxUnitsPerEvent: number }
export type Objective = {
	objectiveId: string,
	week: number,
	kind: string,
	target: number,
	bonusXp: number,
	label: string,
}
export type Reward = { tier: number, threshold: number, kind: string, rewardId: string, label: string }
export type AuthoredDefinition = {
	seasonId: string,
	startsAtUnix: number,
	weeks: number,
	permanent: boolean,
	playSources: { PlaySource },
	objectives: { Objective },
	rewards: { Reward },
}
export type Definition = {
	permanent: boolean,
	seasonId: string,
	startsAtSec: number,
	endsAtSec: number,
	weeks: number,
	sources: { [string]: PlaySource },
	objectives: { Objective },
	rewards: { Reward },
	topThreshold: number,
}
export type ProjectionObjective = {
	objectiveId: string,
	week: number,
	active: boolean,
	label: string,
	target: number,
	progress: number,
	complete: boolean,
}
export type Projection = {
	seasonId: string,
	xp: number,
	tier: number,
	nextThreshold: number | false,
	nextRewardLabel: string | false,
	week: number,
	open: boolean,
	permanent: boolean,
	craftGatherRemaining: number | false,
	unopposedWorkRemaining: number | false,
	objectives: { ProjectionObjective },
	claimable: { number },
	rewards: { Reward & { earned: boolean, claimed: boolean } },
}

export type Config = {
	weekSec: number,
	contributionBucketUnits: number,
	doorCycleUnits: number,
	receiptWindow: number,
	maxSeasons: number,
	maxRewards: number,
	minWeeks: number,
	maxWeeks: number,
	maxObjectiveShare: number,
	maxId: number,
	maxTime: number,
	maxXp: number,
	rewardKinds: { [string]: boolean },
	contributionKinds: { [string]: boolean },
	scopedKind: string,
	allowanceGroups: { [string]: string },
	milestoneKinds: { [string]: string },
	craftGroup: string,
	workGroup: string,
	allowanceUnits: number,
	allowanceSec: number,
	accountingPrefix: string,
	protectedSeasons: { [string]: boolean },
	maxSources: number,
	maxObjectives: number,
	maxSourceXp: number,
	maxSourceUnits: number,
	maxTarget: number,
	maxBonusXp: number,
	maxLabel: number,
	maxEventUnits: number,
}

type Receipt = { eventId: string, atSec: number }

local SCHEMA_VERSION = 2
local RECEIPT_FIELDS = Fields.set("eventId", "atSec")
local EVENT_FIELDS = Fields.set("eventId", "kind", "units", "atSec", "scope", "contested")
local STATE_FIELDS = Fields.set(
	"schemaVersion",
	"seasonId",
	"xp",
	"objectiveProgress",
	"completedObjectives",
	"claimedTiers",
	"receiptOrder",
	"endsAtSec",
	"earnedTier",
	"contributionUnitsByWeek",
	"doorCycle",
	"doorUnits"
)

local whole, opaque, freezeDeep = Shape.whole, Shape.opaque, Value.freezeDeep
local need, check = Read.need, Read.check

local function readPlaySource(value: unknown): PlaySource
	local raw = need(Value.raw(value))
	return {
		kind = need(Shape.string(raw.kind)),
		xpPerUnit = need(Shape.number(raw.xpPerUnit)),
		maxUnitsPerEvent = need(Shape.number(raw.maxUnitsPerEvent)),
	}
end

local function readObjective(value: unknown): Objective
	local raw = need(Value.raw(value))
	return {
		objectiveId = need(Shape.string(raw.objectiveId)),
		week = need(Shape.number(raw.week)),
		kind = need(Shape.string(raw.kind)),
		target = need(Shape.number(raw.target)),
		bonusXp = need(Shape.number(raw.bonusXp)),
		label = need(Shape.string(raw.label)),
	}
end

local function readReward(value: unknown): Reward
	local raw = need(Value.raw(value))
	return {
		tier = need(Shape.number(raw.tier)),
		threshold = need(Shape.number(raw.threshold)),
		kind = need(Shape.string(raw.kind)),
		rewardId = need(Shape.string(raw.rewardId)),
		label = need(Shape.string(raw.label)),
	}
end

local function receiptId(receipt: Receipt): unknown
	return receipt.eventId
end

local function refused(reason: string): Result
	local refusal: Result = { ok = false, replayed = false, reason = reason }
	return freezeDeep(refusal)
end

local function accepted(state: State?, replayed: boolean, awarded: number): Result
	local outcome: Result = { ok = true, state = state, replayed = replayed, awarded = awarded }
	return freezeDeep(outcome)
end

local function creditMilestones(state: State, track: Definition, kind: string, units: number, commit: boolean): number
	local bonus = 0
	for _, objective in track.objectives do
		local id = objective.objectiveId
		if objective.kind == kind and not state.completedObjectives[id] and units > 0 then
			local progress = state.objectiveProgress[id] or 0
			local applied = math.min(units, objective.target - progress)
			local complete = progress + applied >= objective.target
			units -= applied
			bonus += if complete then objective.bonusXp else 0
			if commit then
				state.objectiveProgress[id] = if complete then nil else progress + applied
				state.completedObjectives[id] = if complete then true else nil
			end
		end
	end
	return bonus
end

local function fullyClaimed(state: State): boolean
	for tier = 1, state.earnedTier do
		if not state.claimedTiers[tostring(tier)] then
			return false
		end
	end
	return true
end

local function evictsBefore(candidate: State, chosen: State): boolean
	local candidateClaimed, chosenClaimed = fullyClaimed(candidate), fullyClaimed(chosen)
	if candidateClaimed ~= chosenClaimed then
		return candidateClaimed
	end
	if candidate.endsAtSec ~= chosen.endsAtSec then
		return candidate.endsAtSec < chosen.endsAtSec
	end
	return candidate.seasonId < chosen.seasonId
end

local System = {}

function System.season(config: Config)
	local WEEK_SEC, RECEIPT_WINDOW = config.weekSec, config.receiptWindow
	local CONTRIBUTION_WEEK_UNITS, DOOR_CYCLE_UNITS = config.contributionBucketUnits, config.doorCycleUnits
	local MAX_SEASONS, MAX_REWARDS = config.maxSeasons, config.maxRewards
	local MIN_WEEKS, MAX_WEEKS = config.minWeeks, config.maxWeeks
	local MAX_ID, MAX_TIME = config.maxId, config.maxTime
	local MAX_XP, MAX_OBJECTIVE_SHARE = config.maxXp, config.maxObjectiveShare
	local REWARD_KINDS, CONTRIBUTION_KINDS = config.rewardKinds, config.contributionKinds

	local function identity(value: unknown): string?
		return Value.opaque(value, MAX_ID)
	end

	local function clock(value: unknown): number?
		return Value.whole(value, 0, MAX_TIME)
	end

	local function counts(value: unknown, maximum: number): { [string]: number }
		return need(Read.mapOf(Value.raw(value), math.huge, identity, function(count: unknown): number?
			return Value.whole(count, 1, maximum)
		end))
	end

	local function flags(value: unknown): { [string]: boolean }
		return need(Read.mapOf(Value.raw(value), math.huge, identity, function(flag: unknown): boolean?
			return if flag == true then true else nil
		end))
	end

	local function readReceipt(value: unknown): Receipt
		local raw = need(Value.record(value, RECEIPT_FIELDS, false, false))
		return { eventId = need(identity(raw.eventId)), atSec = need(clock(raw.atSec)) }
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS), function(raw): State
			local doorCycle = need(Shape.string(raw.doorCycle))
			check(raw.schemaVersion == SCHEMA_VERSION and #doorCycle <= MAX_ID)
			return {
				schemaVersion = SCHEMA_VERSION,
				seasonId = need(identity(raw.seasonId)),
				xp = need(Value.whole(raw.xp, 0, MAX_XP)),
				objectiveProgress = counts(raw.objectiveProgress, MAX_XP),
				completedObjectives = flags(raw.completedObjectives),
				claimedTiers = flags(raw.claimedTiers),
				receiptOrder = need(
					Read.uniqueArrayOf(raw.receiptOrder, RECEIPT_WINDOW, readReceipt, receiptId, false)
				),
				endsAtSec = need(clock(raw.endsAtSec)),
				earnedTier = need(Value.whole(raw.earnedTier, 0, MAX_REWARDS)),
				contributionUnitsByWeek = counts(raw.contributionUnitsByWeek, CONTRIBUTION_WEEK_UNITS),
				doorCycle = doorCycle,
				doorUnits = need(Value.whole(raw.doorUnits, 0, DOOR_CYCLE_UNITS)),
			}
		end)
	end

	local function readEvent(value: unknown): Event?
		return Read.from(Value.record(value, EVENT_FIELDS), function(raw): Event
			local kind = need(Shape.string(raw.kind))
			check(raw.scope == nil or kind == config.scopedKind)
			check(raw.contested == nil or CONTRIBUTION_KINDS[kind] == true)
			return {
				eventId = need(identity(raw.eventId)),
				kind = kind,
				units = need(Value.whole(raw.units, 1, config.maxEventUnits)),
				atSec = need(clock(raw.atSec)),
				scope = Read.optional(raw.scope, identity),
				contested = Read.optional(raw.contested, Shape.boolean),
			}
		end)
	end

	local function readAuthoredDefinition(value: unknown): AuthoredDefinition?
		return Read.from(Value.raw(value), function(raw): AuthoredDefinition
			check(raw.permanent == true)
			local rewards = need(Read.arrayOf(raw.rewards, MAX_REWARDS, readReward, false))
			check(#rewards > 0)
			return {
				seasonId = need(identity(raw.seasonId)),
				startsAtUnix = need(clock(raw.startsAtUnix)),
				weeks = need(Value.whole(raw.weeks, MIN_WEEKS, MAX_WEEKS)),
				permanent = true,
				playSources = need(Read.arrayOf(raw.playSources, config.maxSources, readPlaySource, false)),
				objectives = need(Read.arrayOf(raw.objectives, config.maxObjectives, readObjective, false)),
				rewards = rewards,
			}
		end)
	end

	local SeasonTrackCore = {}

	function SeasonTrackCore.definition(value: unknown): (Definition?, string?)
		local raw = readAuthoredDefinition(value)
		if raw == nil then
			return nil, "track_invalid"
		end
		local sources: { [string]: PlaySource } = {}
		for _, source in raw.playSources do
			if
				not opaque(source.kind, MAX_ID)
				or sources[source.kind] ~= nil
				or not whole(source.xpPerUnit, 1, config.maxSourceXp)
				or not whole(source.maxUnitsPerEvent, 1, config.maxSourceUnits)
			then
				return nil, "play_source_invalid"
			end
			sources[source.kind] = source
		end
		local objectiveIds: { [string]: boolean }, bonusTotal = {}, 0
		for _, objective in raw.objectives do
			if
				not opaque(objective.objectiveId, MAX_ID)
				or objectiveIds[objective.objectiveId]
				or not whole(objective.week, 1, raw.weeks)
				or sources[objective.kind] == nil
				or not whole(objective.target, 1, config.maxTarget)
				or not whole(objective.bonusXp, 1, config.maxBonusXp)
				or not opaque(objective.label, config.maxLabel)
			then
				return nil, "objective_invalid"
			end
			objectiveIds[objective.objectiveId] = true
			bonusTotal += objective.bonusXp
		end
		local previous = 0
		for index, reward in raw.rewards do
			if
				reward.tier ~= index
				or not whole(reward.threshold, previous + 1, MAX_XP)
				or REWARD_KINDS[reward.kind] ~= true
				or not opaque(reward.rewardId, MAX_ID)
				or not opaque(reward.label, config.maxLabel)
			then
				return nil, "reward_invalid"
			end
			previous = reward.threshold
		end
		if bonusTotal > previous * MAX_OBJECTIVE_SHARE then
			return nil, "objective_share_exceeded"
		end
		return freezeDeep({
			permanent = true,
			seasonId = raw.seasonId,
			startsAtSec = raw.startsAtUnix,
			endsAtSec = MAX_TIME,
			weeks = raw.weeks,
			sources = sources,
			objectives = raw.objectives,
			rewards = raw.rewards,
			topThreshold = previous,
		}),
			nil
	end

	function SeasonTrackCore.emptyState(track: { seasonId: string, endsAtSec: number }): State?
		if type(track) ~= "table" or identity(track.seasonId) == nil or clock(track.endsAtSec) == nil then
			return nil
		end
		return freezeDeep({
			schemaVersion = SCHEMA_VERSION,
			seasonId = track.seasonId,
			xp = 0,
			objectiveProgress = {},
			completedObjectives = {},
			claimedTiers = {},
			receiptOrder = {},
			endsAtSec = track.endsAtSec,
			earnedTier = 0,
			contributionUnitsByWeek = {},
			doorCycle = "",
			doorUnits = 0,
		})
	end

	function SeasonTrackCore.projectState(value: unknown): State?
		return freezeDeep(copyState(value))
	end

	local function open(previous: unknown, track: Definition): (State?, string)
		local state = copyState(previous)
		if state == nil then
			return nil, "state_invalid"
		end
		if type(track) ~= "table" or state.seasonId ~= track.seasonId then
			return nil, "season_mismatch"
		end
		return state, ""
	end

	function SeasonTrackCore.apply(previous: unknown, track: Definition, eventValue: unknown): Result
		local state, refusal = open(previous, track)
		if state == nil then
			return refused(refusal)
		end
		local event = readEvent(eventValue)
		if event == nil then
			return refused("event_invalid")
		end
		local kind = event.kind
		local source = track.sources[kind]
		if source == nil then
			return refused("kind_unknown")
		end
		for _, receipt in state.receiptOrder do
			if receipt.eventId == event.eventId then
				return accepted(state, true, 0)
			end
		end
		local contribution = CONTRIBUTION_KINDS[kind] == true
		local units = math.min(event.units, source.maxUnitsPerEvent)
		if contribution and event.scope ~= nil then
			if state.doorCycle ~= event.scope then
				state.doorCycle, state.doorUnits = event.scope, 0
			end
			units = math.min(units, DOOR_CYCLE_UNITS - state.doorUnits)
			state.doorUnits += units
		end

		local allowanceGroup = if contribution and event.contested == true
			then nil
			else config.allowanceGroups[tostring(kind)]
		local milestoneKind = config.milestoneKinds[kind] or kind
		if allowanceGroup ~= nil then
			local available = Allowance.remaining(config, state.contributionUnitsByWeek, allowanceGroup, event.atSec)
			while
				units > 0
				and units * source.xpPerUnit + creditMilestones(state, track, milestoneKind, units, false)
					> available
			do
				units -= 1
			end
			if units == 0 then
				return refused("progress_allowance_exhausted")
			end
		end
		if units == 0 then
			return accepted(copyState(previous), true, 0)
		end
		local awarded = units * source.xpPerUnit + creditMilestones(state, track, milestoneKind, units, true)
		if allowanceGroup ~= nil then
			Allowance.credit(
				config,
				state.contributionUnitsByWeek,
				CONTRIBUTION_WEEK_UNITS,
				allowanceGroup,
				event.atSec,
				awarded
			)
		end
		state.endsAtSec = track.endsAtSec
		state.xp = math.min(MAX_XP, state.xp + awarded)
		for _, reward in track.rewards do
			if state.xp >= reward.threshold then
				state.earnedTier = math.max(state.earnedTier, reward.tier)
			end
		end
		Receipts.push(state.receiptOrder, { eventId = event.eventId, atSec = event.atSec }, RECEIPT_WINDOW)
		return accepted(state, false, awarded)
	end

	function SeasonTrackCore.claim(previous: unknown, track: Definition, tierValue: unknown): Result
		local state, refusal = open(previous, track)
		if state == nil then
			return refused(refusal)
		end
		state.endsAtSec = track.endsAtSec
		local tier = Value.whole(tierValue, 1, #track.rewards)
		local reward = if tier ~= nil then track.rewards[tier] else nil
		if reward == nil then
			return refused("tier_unknown")
		end
		local key = tostring(reward.tier)
		if state.claimedTiers[key] then
			return accepted(state, true, 0)
		end
		if state.xp < reward.threshold then
			return refused("tier_unearned")
		end
		state.claimedTiers[key] = true
		return accepted(state, false, 0)
	end

	function SeasonTrackCore.projection(value: unknown, track: Definition, nowSec: number): Projection?
		local state = open(value, track)
		if state == nil then
			return nil
		end
		local tier, claimable: { number } = 0, {}
		local rewards: { Reward & { earned: boolean, claimed: boolean } } = {}
		for _, reward in track.rewards do
			local earned = state.xp >= reward.threshold
			local claimed = state.claimedTiers[tostring(reward.tier)] == true
			table.insert(rewards, {
				tier = reward.tier,
				threshold = reward.threshold,
				kind = reward.kind,
				rewardId = reward.rewardId,
				label = reward.label,
				earned = earned,
				claimed = claimed,
			})
			if earned then
				tier = reward.tier
				if not claimed then
					table.insert(claimable, tier)
				end
			end
		end
		local objectives: { ProjectionObjective } = {}
		local activeFamilies: { [string]: boolean } = {}
		for _, objective in track.objectives do
			local complete = state.completedObjectives[objective.objectiveId] == true
			local active = not complete and not activeFamilies[objective.kind]
			activeFamilies[objective.kind] = active or activeFamilies[objective.kind]
			table.insert(objectives, {
				objectiveId = objective.objectiveId,
				week = objective.week,
				active = active,
				label = objective.label,
				target = objective.target,
				progress = if complete then objective.target else state.objectiveProgress[objective.objectiveId] or 0,
				complete = complete,
			})
		end
		local nextReward = track.rewards[tier + 1]
		local projected: Projection = {
			seasonId = track.seasonId,
			xp = state.xp,
			tier = tier,
			nextThreshold = if nextReward ~= nil then nextReward.threshold else false,
			nextRewardLabel = if nextReward ~= nil then nextReward.label else false,
			week = if nowSec < track.startsAtSec
				then 0
				else math.min(track.weeks, math.floor((nowSec - track.startsAtSec) / WEEK_SEC) + 1),
			open = true,
			permanent = true,
			craftGatherRemaining = Allowance.remaining(
				config,
				state.contributionUnitsByWeek,
				config.craftGroup,
				nowSec
			),
			unopposedWorkRemaining = Allowance.remaining(
				config,
				state.contributionUnitsByWeek,
				config.workGroup,
				nowSec
			),
			objectives = objectives,
			claimable = claimable,
			rewards = rewards,
		}
		return freezeDeep(projected)
	end

	function SeasonTrackCore.projectTracks(value: unknown): { [string]: State }?
		if Value.hasMetatable(value) then
			return nil
		end
		return freezeDeep(Read.from(Value.raw(value), function(raw): { [string]: State }
			local tracks: { [string]: State } = {}
			for seasonId, entry in raw do
				local state = need(copyState(entry))
				check(state.seasonId == seasonId)
				tracks[state.seasonId] = state
			end
			check(Read.count(tracks) <= MAX_SEASONS)
			return tracks
		end))
	end

	local function evictable(tracks: { [string]: State }, nowSec: number): string?
		local chosen: State? = nil
		for _, state in tracks do
			if
				config.protectedSeasons[state.seasonId] ~= true
				and state.endsAtSec <= nowSec
				and (chosen == nil or evictsBefore(state, chosen))
			then
				chosen = state
			end
		end
		return if chosen == nil then nil else chosen.seasonId
	end

	local function enter(tracksValue: unknown, track: Definition): ({ [string]: State }?, State?)
		local tracks = SeasonTrackCore.projectTracks(tracksValue)
		if tracks == nil or type(track) ~= "table" then
			return nil, nil
		end
		return tracks, tracks[track.seasonId] or SeasonTrackCore.emptyState(track)
	end

	local function changeIn(
		tracksValue: unknown,
		track: Definition,
		change: (State?) -> Result
	): (Result, { [string]: State }?, { [string]: State })
		local tracks, current = enter(tracksValue, track)
		if tracks == nil then
			return refused("tracks_invalid"), nil, {}
		end
		local result = change(current)
		if not result.ok or result.replayed then
			return result, nil, tracks
		end
		local nextTracks = table.clone(tracks)
		nextTracks[track.seasonId] = assert(result.state)
		return result, nextTracks, tracks
	end

	function SeasonTrackCore.recordIn(
		tracksValue: unknown,
		track: Definition,
		event: unknown
	): ({ [string]: State }?, Result)
		local result, nextTracks, tracks = changeIn(tracksValue, track, function(current: State?): Result
			return SeasonTrackCore.apply(current, track, event)
		end)
		if nextTracks ~= nil and tracks[track.seasonId] == nil and Read.count(tracks) >= MAX_SEASONS then
			local victim = evictable(tracks, assert(readEvent(event)).atSec)
			if victim == nil then
				return nil, refused("seasons_full")
			end
			nextTracks[victim] = nil
		end
		return freezeDeep(nextTracks), result
	end

	function SeasonTrackCore.claimIn(
		tracksValue: unknown,
		track: Definition,
		tier: unknown
	): ({ [string]: State }?, Result)
		local result, nextTracks = changeIn(tracksValue, track, function(current: State?): Result
			return SeasonTrackCore.claim(current, track, tier)
		end)
		return freezeDeep(nextTracks), result
	end

	function SeasonTrackCore.projectionIn(tracksValue: unknown, track: Definition, nowSec: number): Projection?
		local tracks, current = enter(tracksValue, track)
		return if tracks == nil then nil else SeasonTrackCore.projection(current, track, nowSec)
	end

	SeasonTrackCore.SCHEMA_VERSION = SCHEMA_VERSION
	SeasonTrackCore.WEEK_SEC = WEEK_SEC
	SeasonTrackCore.RECEIPT_WINDOW = RECEIPT_WINDOW
	SeasonTrackCore.CONTRIBUTION_WEEK_UNITS = CONTRIBUTION_WEEK_UNITS
	SeasonTrackCore.DOOR_CYCLE_UNITS = DOOR_CYCLE_UNITS
	SeasonTrackCore.MAX_SEASONS = MAX_SEASONS
	return freezeDeep(SeasonTrackCore)
end
return table.freeze(System)
