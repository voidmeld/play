--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Result = require("../../kernel/result")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Identity = { read id: string, read characterId: string?, read epoch: number?, read contentId: string? }
export type Plan<P> = {
	read source: Identity,
	read target: Identity,
	read equipmentToken: string?,
	read sequence: number,
	read startedTick: number,
	read anticipationSec: number,
	read contactSec: number,
	read recoverySec: number,
	read rangeStuds: number,
	read payload: P,
}
export type State<P> = {
	read plan: Plan<P>,
	read elapsedSec: number,
	read lastTick: number,
	read contacted: boolean,
	read reserved: boolean,
}
export type Status = "waiting" | "contact" | "complete" | "cancelled" | "missed"
export type Transition<P> = { read status: Status, read next: State<P>?, read reason: string? }
export type Config<P> = { read copyPayload: (unknown) -> (P?, string?), read epsilon: number, read idLimit: number }
export type API<P> = {
	read admit: (unknown) -> Result.Result<State<P>>,
	read advance: (unknown, unknown) -> Transition<P>,
	read resolve: (unknown, unknown) -> Transition<P>,
}

local IDENTITY = Fields.set("id", "characterId", "epoch", "contentId")
local PLAN = Fields.set(
	"source",
	"target",
	"equipmentToken",
	"sequence",
	"startedTick",
	"anticipationSec",
	"contactSec",
	"recoverySec",
	"rangeStuds",
	"payload"
)
local STATE = Fields.set("plan", "elapsedSec", "lastTick", "contacted", "reserved")
local OWNER = Fields.set("identity", "alive", "equipmentToken", "blocked")
local ADVANCE = Fields.set("tick", "dt", "source")
local RESOLVE = Fields.set("source", "target", "distanceStuds", "spatial", "spatialExempt", "allowed")
local TARGET = Fields.set("identity", "alive")
local SPATIAL = Fields.set("clear", "distanceStuds")
local need, check = Read.need, Read.check
local MAX_INTEGER = 9007199254740991
local function nonnegative(raw: unknown): number?
	local amount = Read.finite(raw)
	return if amount ~= nil and amount >= 0 then amount else nil
end
local function frozen(raw: unknown): boolean
	if type(raw) ~= "table" then
		return true
	end
	if not table.isfrozen(raw) then
		return false
	end
	for _, value in raw do
		if not frozen(value) then
			return false
		end
	end
	return true
end
local function configure<P>(config: Config<P>): API<P>
	assert(nonnegative(config.epsilon) ~= nil, "invalid contact epsilon")
	assert(Value.whole(config.idLimit, 1, MAX_INTEGER), "invalid contact identity limit")
	config = table.freeze(table.clone(config))
	local function identity(raw: unknown): Identity?
		return Read.from(Value.record(raw, IDENTITY), function(fields): Identity
			return table.freeze({
				id = need(Value.opaque(fields.id, config.idLimit)),
				characterId = Read.optText(fields.characterId, config.idLimit),
				contentId = Read.optText(fields.contentId, config.idLimit),
				epoch = Read.optWhole(fields.epoch, 0, MAX_INTEGER),
			})
		end)
	end
	local function same(expected: Identity, raw: unknown): boolean
		local current = identity(raw)
		return current ~= nil
			and current.id == expected.id
			and current.characterId == expected.characterId
			and current.epoch == expected.epoch
			and current.contentId == expected.contentId
	end
	local function payloadOf(raw: unknown): (P?, string)
		local copied = Codec.copyData(raw)
		if not copied.ok then
			return nil, "payload_invalid"
		end
		local decoded, payload, reason = pcall(config.copyPayload, copied.value)
		if not decoded or payload == nil then
			return nil, if decoded then reason or "payload_invalid" else "payload_invalid"
		end
		return if Codec.copyData(payload).ok then payload else nil, "payload_invalid"
	end
	local admitted: { [unknown]: Plan<P> } = setmetatable({}, { __mode = "kv" })
	local function admit(raw: unknown): Result.Result<State<P>>
		local plan, refusal = Codec.project(raw, "plan_invalid", function(_, required): Plan<P>
			local function valid<V>(field: V?): V
				return required(field, "plan_invalid")
			end
			local fields = valid(Value.record(raw, PLAN))
			local source, target = valid(identity(fields.source)), valid(identity(fields.target))
			local sequence = valid(Value.whole(fields.sequence, 1, MAX_INTEGER))
			local startedTick = valid(Value.whole(fields.startedTick, 0, MAX_INTEGER))
			local anticipation, contact =
				valid(nonnegative(fields.anticipationSec)), valid(nonnegative(fields.contactSec))
			local recovery, range = valid(nonnegative(fields.recoverySec)), valid(nonnegative(fields.rangeStuds))
			local token = Value.opaque(fields.equipmentToken, config.idLimit)
			valid(Read.finite(anticipation + contact + recovery))
			valid(if fields.equipmentToken == nil or token ~= nil then true else nil)
			local payload, reason = payloadOf(fields.payload)
			return Value.freezeDeep({
				source = source,
				target = target,
				equipmentToken = token,
				sequence = sequence,
				startedTick = startedTick,
				anticipationSec = anticipation,
				contactSec = contact,
				recoverySec = recovery,
				rangeStuds = range,
				payload = required(payload, reason),
			})
		end)
		if plan == nil then
			return Result.fail(refusal or "plan_invalid")
		elseif frozen(plan) then
			admitted[plan] = plan
		end
		return Result.ok(table.freeze({
			plan = plan,
			elapsedSec = 0,
			lastTick = plan.startedTick,
			contacted = false,
			reserved = false,
		}))
	end
	local function state(raw: unknown): State<P>?
		return Read.from(Value.record(raw, STATE, true), function(fields): State<P>
			local plan = admitted[fields.plan]
			if plan == nil then
				check(type(fields.plan) == "table" and table.isfrozen(fields.plan))
				local copied = admit(fields.plan)
				plan = need(if copied.ok then copied.value.plan else nil)
				check(frozen(fields.plan))
			end
			local elapsed = need(nonnegative(fields.elapsedSec))
			local contacted, reserved = need(Shape.boolean(fields.contacted)), need(Shape.boolean(fields.reserved))
			check(not (contacted and reserved))
			check(not (contacted or reserved) or elapsed + config.epsilon >= plan.anticipationSec)
			return {
				plan = plan,
				elapsedSec = elapsed,
				lastTick = need(Value.whole(fields.lastTick, plan.startedTick, MAX_INTEGER)),
				contacted = contacted,
				reserved = reserved,
			}
		end)
	end
	local function transition(status: Status, nextState: State<P>?, reason: string?): Transition<P>
		local result: Transition<P> = { status = status, next = nextState, reason = reason }
		return table.freeze(result)
	end
	local function finished(plan: Plan<P>, elapsed: number): boolean
		return elapsed + config.epsilon >= plan.anticipationSec + plan.contactSec + plan.recoverySec
	end
	local function cancelled(reason: string): Transition<P>
		return transition("cancelled", nil, reason)
	end
	local function owns(plan: Plan<P>, raw: unknown): boolean
		local fields = Value.record(raw, OWNER)
		return fields ~= nil
			and fields.alive == true
			and fields.blocked == false
			and same(plan.source, fields.identity)
			and fields.equipmentToken == plan.equipmentToken
	end
	local function advance(raw: unknown, observation: unknown): Transition<P>
		local current = state(raw)
		local fields = Value.record(observation, ADVANCE)
		if current == nil or fields == nil then
			return cancelled("state_invalid")
		end
		local tick, dt = Value.whole(fields.tick, 0, MAX_INTEGER), nonnegative(fields.dt)
		if tick == nil or dt == nil or tick < current.lastTick then
			return cancelled("clock_invalid")
		end
		if not owns(current.plan, fields.source) then
			return cancelled("source_invalidated")
		end
		if tick == current.lastTick then
			return transition("waiting", Value.freezeDeep(current), nil)
		end
		local elapsed = current.elapsedSec + dt
		if not Value.finite(elapsed) then
			return cancelled("clock_invalid")
		end
		local reserved = current.reserved
			or (not current.contacted and elapsed + config.epsilon >= current.plan.anticipationSec)
		local nextState: State<P> = table.freeze({
			plan = current.plan,
			elapsedSec = elapsed,
			lastTick = tick,
			contacted = current.contacted,
			reserved = reserved,
		})
		if reserved and not current.reserved then
			return transition("contact", nextState, nil)
		end
		if current.contacted and finished(current.plan, elapsed) then
			return transition("complete", nil, nil)
		end
		return transition("waiting", nextState, nil)
	end
	local function resolve(raw: unknown, observation: unknown): Transition<P>
		local current = state(raw)
		local fields = Value.record(observation, RESOLVE)
		if current == nil or fields == nil then
			return cancelled("state_invalid")
		end
		if not current.reserved or current.contacted then
			return cancelled("contact_not_reserved")
		end
		if not owns(current.plan, fields.source) then
			return cancelled("source_invalidated")
		end
		local target = Value.record(fields.target, TARGET)
		if target == nil or target.alive ~= true or not same(current.plan.target, target.identity) then
			return cancelled("target_invalidated")
		end
		local function within(raw: unknown): boolean
			local distance = nonnegative(raw)
			return distance ~= nil and distance <= current.plan.rangeStuds + config.epsilon
		end
		local spatial = Value.record(fields.spatial, SPATIAL)
		local exempt = fields.spatialExempt == true and current.plan.source.id == current.plan.target.id
		local hit = fields.allowed == true
			and within(fields.distanceStuds)
			and (exempt or spatial ~= nil and spatial.clear == true and within(spatial.distanceStuds))
		local nextState: State<P>? = if finished(current.plan, current.elapsedSec)
			then nil
			else table.freeze({
				plan = current.plan,
				elapsedSec = current.elapsedSec,
				lastTick = current.lastTick,
				contacted = true,
				reserved = false,
			})
		return transition(
			if hit then "contact" else "missed",
			nextState,
			if hit then nil else "spatial_or_policy_refused"
		)
	end
	return table.freeze({ admit = admit, advance = advance, resolve = resolve })
end

return table.freeze({ configure = configure })
