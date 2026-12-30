--!strict
--!native

local Fields = require("../../internal/fields")
local Read = require("../../internal/read")
local Shape = require("../../internal/shape")
local Value = require("../../../kernel/value")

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

local whole, opaque = Shape.whole, Shape.opaque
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

return function(config: Config)
	local function identity(value: unknown): string?
		return Value.opaque(value, config.maxId)
	end

	local function clock(value: unknown): number?
		return Value.whole(value, 0, config.maxTime)
	end

	local function counts(value: unknown, maximum: number): { [string]: number }?
		return Read.mapOf(Value.raw(value), math.huge, identity, function(count: unknown): number?
			return Value.whole(count, 1, maximum)
		end)
	end

	local function flags(value: unknown): { [string]: boolean }?
		return Read.mapOf(Value.raw(value), math.huge, identity, function(flag: unknown): boolean?
			return if flag == true then true else nil
		end)
	end

	local function readReceipt(value: unknown): { eventId: string, atSec: number }
		local raw = need(Value.record(value, RECEIPT_FIELDS, false, false))
		return { eventId = need(identity(raw.eventId)), atSec = need(clock(raw.atSec)) }
	end

	local function readState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS), function(raw): State
			local doorCycle = need(Shape.string(raw.doorCycle))
			check(raw.schemaVersion == SCHEMA_VERSION and #doorCycle <= config.maxId)
			return {
				schemaVersion = SCHEMA_VERSION,
				seasonId = need(identity(raw.seasonId)),
				xp = need(Value.whole(raw.xp, 0, config.maxXp)),
				objectiveProgress = need(counts(raw.objectiveProgress, config.maxXp)),
				completedObjectives = need(flags(raw.completedObjectives)),
				claimedTiers = need(flags(raw.claimedTiers)),
				receiptOrder = need(
					Read.uniqueArrayOf(raw.receiptOrder, config.receiptWindow, readReceipt, function(receipt): unknown
						return receipt.eventId
					end, false)
				),
				endsAtSec = need(clock(raw.endsAtSec)),
				earnedTier = need(Value.whole(raw.earnedTier, 0, config.maxRewards)),
				contributionUnitsByWeek = need(counts(raw.contributionUnitsByWeek, config.contributionBucketUnits)),
				doorCycle = doorCycle,
				doorUnits = need(Value.whole(raw.doorUnits, 0, config.doorCycleUnits)),
			}
		end)
	end

	local function sound(state: State, held: State): boolean
		local progress, credited = state.objectiveProgress, state.contributionUnitsByWeek
		return Value.whole(state.xp, 0, config.maxXp) ~= nil
			and Value.whole(state.earnedTier, 0, config.maxRewards) ~= nil
			and Value.whole(state.doorUnits, 0, config.doorCycleUnits) ~= nil
			and clock(state.endsAtSec) ~= nil
			and (progress == held.objectiveProgress or counts(progress, config.maxXp) ~= nil)
			and (state.completedObjectives == held.completedObjectives or flags(state.completedObjectives) ~= nil)
			and (state.claimedTiers == held.claimedTiers or flags(state.claimedTiers) ~= nil)
			and (credited == held.contributionUnitsByWeek or counts(credited, config.contributionBucketUnits) ~= nil)
	end

	local function readEvent(value: unknown): Event?
		return Read.from(Value.record(value, EVENT_FIELDS), function(raw): Event
			local kind = need(Shape.string(raw.kind))
			check(raw.scope == nil or kind == config.scopedKind)
			check(raw.contested == nil or config.contributionKinds[kind] == true)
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

	local function readAuthored(value: unknown): AuthoredDefinition?
		return Read.from(Value.raw(value), function(raw): AuthoredDefinition
			check(raw.permanent == true)
			local rewards = need(Read.arrayOf(raw.rewards, config.maxRewards, readReward, false))
			check(#rewards > 0)
			return {
				seasonId = need(identity(raw.seasonId)),
				startsAtUnix = need(clock(raw.startsAtUnix)),
				weeks = need(Value.whole(raw.weeks, config.minWeeks, config.maxWeeks)),
				permanent = true,
				playSources = need(Read.arrayOf(raw.playSources, config.maxSources, readPlaySource, false)),
				objectives = need(Read.arrayOf(raw.objectives, config.maxObjectives, readObjective, false)),
				rewards = rewards,
			}
		end)
	end

	local function readDefinition(value: unknown): (Definition?, string?)
		return Read.attempt(function(needed): Definition
			local raw = needed(readAuthored(value), "track_invalid")
			local sources: { [string]: PlaySource } = {}
			for _, source in raw.playSources do
				Read.demand(
					needed,
					opaque(source.kind, config.maxId)
						and sources[source.kind] == nil
						and whole(source.xpPerUnit, 1, config.maxSourceXp)
						and whole(source.maxUnitsPerEvent, 1, config.maxSourceUnits),
					"play_source_invalid"
				)
				sources[source.kind] = source
			end
			local objectiveIds: { [string]: boolean }, bonusTotal = {}, 0
			for _, objective in raw.objectives do
				Read.demand(
					needed,
					opaque(objective.objectiveId, config.maxId)
						and not objectiveIds[objective.objectiveId]
						and whole(objective.week, 1, raw.weeks)
						and sources[objective.kind] ~= nil
						and whole(objective.target, 1, config.maxTarget)
						and whole(objective.bonusXp, 1, config.maxBonusXp)
						and opaque(objective.label, config.maxLabel),
					"objective_invalid"
				)
				objectiveIds[objective.objectiveId] = true
				bonusTotal += objective.bonusXp
			end
			local previous = 0
			for index, reward in raw.rewards do
				Read.demand(
					needed,
					reward.tier == index
						and whole(reward.threshold, previous + 1, config.maxXp)
						and config.rewardKinds[reward.kind] == true
						and opaque(reward.rewardId, config.maxId)
						and opaque(reward.label, config.maxLabel),
					"reward_invalid"
				)
				previous = reward.threshold
			end
			Read.demand(needed, not (bonusTotal > previous * config.maxObjectiveShare), "objective_share_exceeded")
			return {
				permanent = true,
				seasonId = raw.seasonId,
				startsAtSec = raw.startsAtUnix,
				endsAtSec = config.maxTime,
				weeks = raw.weeks,
				sources = sources,
				objectives = raw.objectives,
				rewards = raw.rewards,
				topThreshold = previous,
			}
		end)
	end

	return {
		SCHEMA_VERSION = SCHEMA_VERSION,
		identity = identity,
		clock = clock,
		state = readState,
		sound = sound,
		event = readEvent,
		definition = readDefinition,
	}
end
