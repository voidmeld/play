--!strict
--!native
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type RealmId = string

export type SpaceKind = "pve" | "contested"

export type Phase = "ready" | "gathering"

export type Node = {
	id: string,
	materialId: string,
	spaceKind: SpaceKind,
	gatherDurationSec: number,
	respawnPeriodSec: number,
	baseYield: number,
}

export type State = {
	lastClockSec: number,
	phase: Phase,
	startedAtSec: number?,
	completesAtSec: number?,
	harvestedSlot: number?,
	claims: { [string]: number },
}

export type CommandKind = "start" | "interrupt" | "complete"

export type Command = {
	kind: CommandKind,
	eventId: string?,
	gatheringRealmId: RealmId?,
	populationMultiplier: number?,
}

export type Result = {
	state: State,
	phase: Phase,
	available: boolean,
	completed: boolean,
	interrupted: boolean,
	replayed: boolean,
	yieldAmount: number,
	materialId: string?,
	eventId: string?,
}

local NODE_FIELDS: { [string]: boolean } =
	Fields.set("id", "materialId", "spaceKind", "gatherDurationSec", "respawnPeriodSec", "baseYield")
local STATE_FIELDS: { [string]: boolean } =
	Fields.set("lastClockSec", "phase", "startedAtSec", "completesAtSec", "harvestedSlot", "claims")
local COMMAND_FIELDS: { [string]: boolean } = Fields.set("kind", "eventId", "gatheringRealmId", "populationMultiplier")
local SPACES: { [string]: SpaceKind } = { pve = "pve", contested = "contested" }
local PHASES: { [string]: Phase } = { ready = "ready", gathering = "gathering" }
local COMMANDS: { [string]: CommandKind } = { start = "start", interrupt = "interrupt", complete = "complete" }
local need, check = Read.need, Read.check

local function text(value: unknown): string?
	return Value.opaque(value, math.huge)
end

local function amountOf(value: unknown): number?
	return Value.whole(value, 1, math.huge)
end

local function seconds(value: unknown): number?
	local duration = Read.finite(value)
	return if duration ~= nil and duration > 0 then duration else nil
end

local function instant(value: unknown): number?
	local at = Read.finite(value)
	return if at ~= nil and at >= 0 then at else nil
end

local function copyState(value: unknown): State?
	return Read.from(Value.record(value, STATE_FIELDS, false, false), function(source): State
		local phase, lastClockSec = need(Read.lookup(PHASES, source.phase)), need(instant(source.lastClockSec))
		local startedAtSec = Read.optional(source.startedAtSec, instant)
		local completesAtSec = Read.optional(source.completesAtSec, instant)
		if phase == "gathering" then
			check(need(startedAtSec) <= lastClockSec and need(completesAtSec) > need(startedAtSec))
		else
			check(startedAtSec == nil and completesAtSec == nil)
		end
		return {
			lastClockSec = lastClockSec,
			phase = phase,
			startedAtSec = startedAtSec,
			completesAtSec = completesAtSec,
			harvestedSlot = Read.optWhole(source.harvestedSlot, 0, math.huge),
			claims = need(Read.mapOf(Value.raw(source.claims), math.huge, text, amountOf)),
		}
	end)
end

local function report(
	state: State,
	available: boolean,
	materialId: string?,
	eventId: string?,
	yieldAmount: number?
): Result
	return {
		state = state,
		phase = state.phase,
		available = available,
		completed = false,
		interrupted = false,
		replayed = false,
		yieldAmount = yieldAmount or 0,
		materialId = materialId,
		eventId = eventId,
	}
end

local function settle(state: State)
	state.phase, state.startedAtSec, state.completesAtSec = "ready", nil, nil
end

local System = {}

function System.create(config: {
	realms: { [string]: boolean },
	minYieldMultiplier: number,
	maxYieldMultiplier: number,
	resolveYield: (Node, unknown, unknown) -> number?,
})
	local MIN_YIELD_MULTIPLIER = config.minYieldMultiplier
	local MAX_YIELD_MULTIPLIER = config.maxYieldMultiplier
	local REALMS = table.clone(config.realms)
	local resolveYield = config.resolveYield

	local function knownRealm(value: unknown): string?
		return if type(value) == "string" and REALMS[value] == true then value else nil
	end

	local function admissibleMultiplier(value: unknown): number?
		local multiplier = Read.finite(value)
		return if multiplier ~= nil
				and multiplier >= MIN_YIELD_MULTIPLIER
				and multiplier <= MAX_YIELD_MULTIPLIER
			then multiplier
			else nil
	end

	local function validCommand(value: unknown): Command?
		return Read.from(Value.record(value, COMMAND_FIELDS, false, false), function(source): Command
			local kind = need(Read.lookup(COMMANDS, source.kind))
			if kind ~= "complete" then
				check(source.eventId == nil and source.gatheringRealmId == nil and source.populationMultiplier == nil)
				return { kind = kind }
			end
			return {
				kind = kind,
				eventId = need(text(source.eventId)),
				gatheringRealmId = Read.optional(source.gatheringRealmId, knownRealm),
				populationMultiplier = Read.optional(source.populationMultiplier, admissibleMultiplier),
			}
		end)
	end

	local GatheringCore = {}

	function GatheringCore.emptyState(): State
		return {
			lastClockSec = 0,
			phase = "ready",
			startedAtSec = nil,
			completesAtSec = nil,
			harvestedSlot = nil,
			claims = {},
		}
	end

	function GatheringCore.projectNode(value: unknown): Node?
		return Read.from(Value.record(value, NODE_FIELDS, false, false), function(source): Node
			return Value.freezeDeep({
				id = need(text(source.id)),
				materialId = need(text(source.materialId)),
				spaceKind = need(Read.lookup(SPACES, source.spaceKind)),
				gatherDurationSec = need(seconds(source.gatherDurationSec)),
				respawnPeriodSec = need(seconds(source.respawnPeriodSec)),
				baseYield = need(amountOf(source.baseYield)),
			})
		end)
	end

	function GatheringCore.computeYield(
		nodeValue: unknown,
		gatheringRealmIdValue: unknown,
		populationMultiplierValue: unknown
	): number?
		local node = GatheringCore.projectNode(nodeValue)
		return if node == nil
			then nil
			else amountOf(resolveYield(node, gatheringRealmIdValue, populationMultiplierValue))
	end

	function GatheringCore.step(
		previousStateValue: unknown,
		nodeValue: unknown,
		commandValue: unknown,
		nowSecValue: unknown
	): Result?
		local state, node = copyState(previousStateValue), GatheringCore.projectNode(nodeValue)
		local command, nowSec = validCommand(commandValue), instant(nowSecValue)
		if state == nil or node == nil or command == nil or nowSec == nil or nowSec < state.lastClockSec then
			return nil
		end
		state.lastClockSec = nowSec
		if command.kind == "interrupt" then
			local wasGathering = state.phase == "gathering"
			settle(state)
			local result = report(state, false)
			result.interrupted = wasGathering
			return result
		end

		local slot = math.floor(nowSec / node.respawnPeriodSec)
		local available = state.harvestedSlot == nil or slot > state.harvestedSlot
		if command.kind == "start" then
			if state.phase ~= "ready" then
				return nil
			end
			if available then
				local completesAtSec = Read.finite(nowSec + node.gatherDurationSec)
				if completesAtSec == nil then
					return nil
				end
				state.phase, state.startedAtSec, state.completesAtSec = "gathering", nowSec, completesAtSec
			end
			return report(state, available, node.materialId)
		end

		local eventId = assert(command.eventId)
		local prior = state.claims[eventId]
		if prior ~= nil then
			local result = report(state, true, node.materialId, eventId, prior)
			result.replayed = true
			return result
		end
		if state.phase ~= "gathering" then
			return nil
		elseif nowSec < assert(state.completesAtSec) then
			return report(state, true)
		elseif not available then
			settle(state)
			return report(state, false, node.materialId)
		end
		local yield = amountOf(resolveYield(node, command.gatheringRealmId, command.populationMultiplier))
		if yield == nil then
			return nil
		end
		state.claims[eventId], state.harvestedSlot = yield, slot
		settle(state)
		local result = report(state, true, node.materialId, eventId, yield)
		result.completed = true
		return result
	end

	GatheringCore.MIN_YIELD_MULTIPLIER = MIN_YIELD_MULTIPLIER
	GatheringCore.MAX_YIELD_MULTIPLIER = MAX_YIELD_MULTIPLIER
	GatheringCore.REALMS = Value.freezeDeep(REALMS)

	return Value.freezeDeep(GatheringCore)
end

return Value.freezeDeep(System)
