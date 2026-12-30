--!strict
--!native

local Allowance = require("../internal/allowance")
local Decode = require("./internal/season-decode")
local Eviction = require("./internal/season-eviction")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local Trust = require("../internal/trust")
local Value = require("../../kernel/value")

export type Event = Decode.Event
export type State = Decode.State
export type Result = { ok: boolean, state: State?, replayed: boolean, reason: string?, awarded: number? }
export type PlaySource = Decode.PlaySource
export type Objective = Decode.Objective
export type Reward = Decode.Reward
export type AuthoredDefinition = Decode.AuthoredDefinition
export type Definition = Decode.Definition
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
export type Config = Decode.Config

local freezeDeep = Value.freezeDeep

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
		if units <= 0 then
			break
		end
		local id = objective.objectiveId
		if objective.kind == kind and not state.completedObjectives[id] then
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

local System = {}

function System.season(config: Config)
	local WEEK_SEC, RECEIPT_WINDOW = config.weekSec, config.receiptWindow
	local CONTRIBUTION_WEEK_UNITS, DOOR_CYCLE_UNITS = config.contributionBucketUnits, config.doorCycleUnits
	local MAX_SEASONS, MAX_XP, CONTRIBUTION_KINDS = config.maxSeasons, config.maxXp, config.contributionKinds
	local decode = Decode(config)
	local SCHEMA_VERSION = decode.SCHEMA_VERSION
	local project, admit = Trust(decode.state)

	local SeasonTrackCore = {}

	function SeasonTrackCore.definition(value: unknown): (Definition?, string?)
		local track, reason = decode.definition(value)
		return freezeDeep(track), reason
	end

	function SeasonTrackCore.emptyState(track: { seasonId: string, endsAtSec: number }): State?
		if type(track) ~= "table" or decode.identity(track.seasonId) == nil or decode.clock(track.endsAtSec) == nil then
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
		return project(value)
	end

	local function open(previous: unknown, track: Definition): (State?, string)
		local state = project(previous)
		if state == nil then
			return nil, "state_invalid"
		elseif type(track) ~= "table" or state.seasonId ~= track.seasonId then
			return nil, "season_mismatch"
		end
		return state, ""
	end

	local function changed(state: State, held: State, awarded: number): Result
		return accepted(if decode.sound(state, held) then admit(state) else state, false, awarded)
	end

	function SeasonTrackCore.apply(previous: unknown, track: Definition, eventValue: unknown): Result
		local held, refusal = open(previous, track)
		if held == nil then
			return refused(refusal)
		end
		local event = decode.event(eventValue)
		if event == nil then
			return refused("event_invalid")
		end
		local kind = event.kind
		local source = track.sources[kind]
		if source == nil then
			return refused("kind_unknown")
		end
		for _, receipt in held.receiptOrder do
			if receipt.eventId == event.eventId then
				return accepted(held, true, 0)
			end
		end
		local state = table.clone(held)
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
			return accepted(held, true, 0)
		end
		state.objectiveProgress = table.clone(held.objectiveProgress)
		state.completedObjectives = table.clone(held.completedObjectives)
		local awarded = units * source.xpPerUnit + creditMilestones(state, track, milestoneKind, units, true)
		if allowanceGroup ~= nil then
			state.contributionUnitsByWeek = table.clone(held.contributionUnitsByWeek)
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
		state.receiptOrder = table.clone(held.receiptOrder)
		Receipts.push(state.receiptOrder, { eventId = event.eventId, atSec = event.atSec }, RECEIPT_WINDOW)
		return changed(state, held, awarded)
	end

	function SeasonTrackCore.claim(previous: unknown, track: Definition, tierValue: unknown): Result
		local held, refusal = open(previous, track)
		if held == nil then
			return refused(refusal)
		end
		local state = table.clone(held)
		state.endsAtSec = track.endsAtSec
		local tier = Value.whole(tierValue, 1, #track.rewards)
		local reward = if tier ~= nil then track.rewards[tier] else nil
		if reward == nil then
			return refused("tier_unknown")
		end
		local key = tostring(reward.tier)
		if state.claimedTiers[key] then
			return accepted(state, true, 0)
		elseif state.xp < reward.threshold then
			return refused("tier_unearned")
		end
		state.claimedTiers = table.clone(held.claimedTiers)
		state.claimedTiers[key] = true
		return changed(state, held, 0)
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

	local projectTracks = Trust(function(value: unknown): { [string]: State }?
		if Value.hasMetatable(value) then
			return nil
		end
		return Read.from(Value.raw(value), function(raw): { [string]: State }
			local tracks: { [string]: State } = {}
			for seasonId, entry in raw do
				local state = Read.need(project(entry))
				Read.check(state.seasonId == seasonId)
				tracks[state.seasonId] = state
			end
			Read.check(Read.count(tracks) <= MAX_SEASONS)
			return tracks
		end)
	end)

	function SeasonTrackCore.projectTracks(value: unknown): { [string]: State }?
		return projectTracks(value)
	end

	local function enter(tracksValue: unknown, track: Definition): ({ [string]: State }?, State?)
		local tracks = projectTracks(tracksValue)
		if tracks == nil or type(track) ~= "table" then
			return nil, nil
		end
		return tracks, tracks[track.seasonId] or SeasonTrackCore.emptyState(track)
	end

	local function replaced(tracks: { [string]: State }, result: Result): { [string]: State }?
		local state = result.state
		if not result.ok or result.replayed or state == nil then
			return nil
		end
		local nextTracks = table.clone(tracks)
		nextTracks[state.seasonId] = state
		return nextTracks
	end

	function SeasonTrackCore.recordIn(
		tracksValue: unknown,
		track: Definition,
		event: unknown
	): ({ [string]: State }?, Result)
		local tracks, current = enter(tracksValue, track)
		if tracks == nil then
			return nil, refused("tracks_invalid")
		end
		local result = SeasonTrackCore.apply(current, track, event)
		local nextTracks = replaced(tracks, result)
		if nextTracks ~= nil and tracks[track.seasonId] == nil and Read.count(tracks) >= MAX_SEASONS then
			local victim = Eviction(tracks, config.protectedSeasons, assert(decode.event(event)).atSec)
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
		local tracks, current = enter(tracksValue, track)
		if tracks == nil then
			return nil, refused("tracks_invalid")
		end
		local result = SeasonTrackCore.claim(current, track, tier)
		return freezeDeep(replaced(tracks, result)), result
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
