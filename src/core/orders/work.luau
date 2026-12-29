--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Phase = "unaccepted" | "accepted" | "completed"

export type WorkOrderStep = {
	id: string,
	tag: string,
	targetCount: number,
}

export type WorkOrder = {
	id: string,
	rewardId: string,
	repeatable: boolean,
	steps: { WorkOrderStep },
}

export type State = {
	lastClockSec: number,
	phase: Phase,
	stepProgress: { [string]: number },
	claimed: boolean,
	claims: { [string]: string },
}

export type CommandKind = "accept" | "progress" | "complete" | "claim"

export type Command = {
	kind: CommandKind,
	stepTag: string?,
	amount: number?,
	eventId: string?,
}

export type Result = {
	state: State,
	phase: Phase,
	accepted: boolean,
	progressed: boolean,
	completed: boolean,
	claimed: boolean,
	replayed: boolean,
	rewardId: string?,
	eventId: string?,
}

local PHASES: { [string]: Phase } = { unaccepted = "unaccepted", accepted = "accepted", completed = "completed" }
local KINDS: { [string]: CommandKind } =
	{ accept = "accept", progress = "progress", complete = "complete", claim = "claim" }
local STEP_FIELDS = Fields.set("id", "tag", "targetCount")
local ORDER_FIELDS = Fields.set("id", "rewardId", "repeatable", "steps")
local STATE_FIELDS = Fields.set("lastClockSec", "phase", "stepProgress", "claimed", "claims")
local COMMAND_FIELDS = Fields.set("kind", "stepTag", "amount", "eventId")

local need, check = Read.need, Read.check

local function text(value: unknown): string?
	return Value.opaque(value, math.huge)
end

local function tally(value: unknown): number?
	return Value.whole(value, 0, math.huge)
end

local function decodeStep(value: unknown): WorkOrderStep
	local raw = need(Value.record(value, STEP_FIELDS, false, false))
	return {
		id = need(text(raw.id)),
		tag = need(text(raw.tag)),
		targetCount = need(Value.whole(raw.targetCount, 1, math.huge)),
	}
end

local function projectOrder(value: unknown): WorkOrder?
	return Value.freezeDeep(Read.from(Value.record(value, ORDER_FIELDS, false, false), function(raw): WorkOrder
		local steps = need(Read.uniqueArrayOf(raw.steps, math.huge, decodeStep, function(step: WorkOrderStep): unknown
			return step.id
		end, false))
		local tags: { [string]: boolean } = {}
		for _, step in steps do
			check(not tags[step.tag])
			tags[step.tag] = true
		end
		check(#steps > 0)
		return {
			id = need(text(raw.id)),
			rewardId = need(text(raw.rewardId)),
			repeatable = need(Shape.boolean(raw.repeatable)),
			steps = steps,
		}
	end))
end

local function copyState(value: unknown): State?
	return Read.from(Value.record(value, STATE_FIELDS, false, false), function(raw): State
		local state: State = {
			lastClockSec = need(Read.finite(raw.lastClockSec)),
			phase = need(Read.lookup(PHASES, raw.phase)),
			stepProgress = need(Read.mapOf(Value.raw(raw.stepProgress), math.huge, text, tally)),
			claimed = need(Shape.boolean(raw.claimed)),
			claims = need(Read.mapOf(Value.raw(raw.claims), math.huge, text, text)),
		}
		check(state.lastClockSec >= 0 and (state.phase == "completed" or not state.claimed))
		return state
	end)
end

local function reconcileProgress(state: State, order: WorkOrder): boolean
	local progress = state.stepProgress
	if state.phase == "unaccepted" then
		return next(progress) == nil
	end
	for _, step in order.steps do
		if (progress[step.id] or math.huge) > step.targetCount then
			return false
		end
	end
	return Read.count(progress) == #order.steps
end

local function allStepsMet(state: State, order: WorkOrder): boolean
	for _, step in order.steps do
		if state.stepProgress[step.id] < step.targetCount then
			return false
		end
	end
	return true
end

local function readCommand(value: unknown): Command?
	return Read.from(Value.record(value, COMMAND_FIELDS, false, false), function(raw): Command
		local kind = need(Read.lookup(KINDS, raw.kind))
		if kind == "progress" then
			check(raw.eventId == nil)
			return {
				kind = kind,
				stepTag = need(text(raw.stepTag)),
				amount = need(Value.whole(raw.amount, 1, math.huge)),
			}
		end
		check(raw.stepTag == nil and raw.amount == nil and (kind == "claim" or raw.eventId == nil))
		return { kind = kind, eventId = if kind == "claim" then need(text(raw.eventId)) else nil }
	end)
end

local function conclude(state: State, kind: CommandKind): Result
	return {
		state = state,
		phase = state.phase,
		accepted = kind == "accept",
		progressed = kind == "progress",
		completed = kind == "complete",
		claimed = kind == "claim",
		replayed = false,
		rewardId = nil,
		eventId = nil,
	}
end

local WorkOrderCore = {}

function WorkOrderCore.emptyState(): State
	return { lastClockSec = 0, phase = "unaccepted", stepProgress = {}, claimed = false, claims = {} }
end

function WorkOrderCore.projectOrder(value: unknown): WorkOrder?
	return projectOrder(value)
end

function WorkOrderCore.projectState(value: unknown, orderValue: unknown): State?
	local state, order = copyState(value), projectOrder(orderValue)
	return if state ~= nil and order ~= nil and reconcileProgress(state, order) then state else nil
end

function WorkOrderCore.step(
	previousStateValue: unknown,
	orderValue: unknown,
	commandValue: unknown,
	nowSecValue: unknown
): Result?
	local state, order = copyState(previousStateValue), projectOrder(orderValue)
	local command, nowSec = readCommand(commandValue), Read.finite(nowSecValue)
	if
		state == nil
		or order == nil
		or command == nil
		or nowSec == nil
		or nowSec < state.lastClockSec
		or not reconcileProgress(state, order)
	then
		return nil
	end
	state.lastClockSec = nowSec

	if command.kind == "accept" then
		if state.phase ~= "unaccepted" then
			return nil
		end
		state.phase = "accepted"
		for _, step in order.steps do
			state.stepProgress[step.id] = 0
		end
	elseif command.kind == "progress" then
		local index = Read.indexOf(order.steps, function(step: WorkOrderStep): boolean
			return step.tag == command.stepTag
		end)
		if state.phase ~= "accepted" or index == nil then
			return nil
		end
		local step = order.steps[index]
		state.stepProgress[step.id] = math.min(step.targetCount, state.stepProgress[step.id] + (command.amount or 0))
	elseif command.kind == "complete" then
		if state.phase ~= "completed" and (state.phase ~= "accepted" or not allStepsMet(state, order)) then
			return nil
		end
		state.phase = "completed"
	else
		local eventId = assert(command.eventId)
		local priorReward = state.claims[eventId]
		if priorReward == nil then
			if state.phase ~= "completed" or state.claimed then
				return nil
			end
			state.claims[eventId] = order.rewardId
			state.claimed = not order.repeatable
			if order.repeatable then
				state.phase, state.stepProgress = "unaccepted", {}
			end
		end
		local result = conclude(state, command.kind)
		result.replayed = priorReward ~= nil
		result.rewardId = priorReward or order.rewardId
		result.eventId = eventId
		return result
	end
	return conclude(state, command.kind)
end

return table.freeze(WorkOrderCore)
