--!strict

local Codec = require("../../kernel/codec")
local Ops = require("./account-ops")
local Run = require("../../core/quest/run")
local Types = require("./party-run-types")
local Value = require("../../kernel/value")

type RunState = Run.RunState
type Rejected = Types.Rejected<RunState>

local function copy<T>(value: T): T
	local probe: unknown = value
	if type(probe) ~= "table" then
		return value
	end
	local copied = Codec.copyData(probe)
	assert(copied.ok, "invalid party run snapshot")
	local fields = copied.value
	assert(type(fields) == "table", "party run snapshot required")
	local result = table.clone(value)
	for key, child in fields do
		rawset(result, key, child)
	end
	return Value.freezeDeep(result)
end

local function refusal(reason: string, state: unknown): Types.Refusal
	return Value.freezeDeep({ ok = false, reason = reason, state = state })
end

local function refusedRun(reason: string): Rejected
	local result: Rejected = { ok = false, reason = reason }
	return Value.freezeDeep(result)
end

local function applied<V>(value: V, replayed: boolean): Types.Applied<V>
	return Value.freezeDeep({ ok = true, value = value, replayed = replayed })
end

local function usable<A, M>(config: Types.LedgerConfig<A, M>): boolean
	return Ops.methods(config, { "admit", "identity", "memberId", "substitute" })
		and Ops.methods(config.core, { "transition", "projectRunState" })
		and type(config.recoveryWindowSec) == "number"
end

local function create<A, M>(config: Types.LedgerConfig<A, M>)
	local core, package = config.core, config.package
	local acceptances: { [string]: A } = {}
	local receipts: { [string]: string } = {}
	local runs: { [string]: RunState } = {}
	local replacing: { [string]: boolean } = {}

	local function admitted(request: unknown): (A?, Types.Identity?, string)
		local acceptance, reason = config.admit(request)
		if acceptance == nil then
			return nil, nil, reason or "invalid_request"
		end
		return acceptance, config.identity(acceptance), ""
	end

	local function conflicting(identity: Types.Identity): A?
		local prior = acceptances[identity.runId]
		return if prior ~= nil and config.identity(prior).fingerprint ~= identity.fingerprint then prior else nil
	end

	local function hold(identity: Types.Identity, acceptance: A)
		acceptances[identity.runId] = copy(acceptance)
		receipts[identity.requestId] = identity.fingerprint
	end

	local function step(runId: string, state: RunState?, event: unknown, nowSec: number): Run.TransitionResult
		local result = core.transition(package, state, event, nowSec)
		if result.ok then
			runs[runId] = result.state
		end
		return result
	end

	local function accept(request: unknown): Types.Applied<A> | Types.Refusal
		local acceptance, identity, reason = admitted(request)
		if acceptance == nil or identity == nil then
			return refusal(reason, nil)
		end
		local prior = receipts[identity.requestId]
		if prior ~= nil then
			local held = acceptances[identity.runId]
			return if prior == identity.fingerprint then applied(held, true) else refusal("acceptance_conflict", held)
		end
		local conflict = conflicting(identity)
		if conflict ~= nil then
			return refusal("acceptance_conflict", conflict)
		end
		hold(identity, acceptance)
		return applied(acceptances[identity.runId], false)
	end

	local function enter(runId: string, eventId: string, nowSec: number): Run.TransitionResult
		local acceptance = acceptances[runId]
		if acceptance == nil then
			return refusedRun("run_not_accepted")
		end
		local identity = config.identity(acceptance)
		return step(runId, runs[runId], {
			kind = "start",
			eventId = eventId,
			runId = runId,
			leaderId = identity.leaderId,
			memberIds = table.clone(identity.memberIds),
		}, nowSec)
	end

	local function transition(runId: string, event: unknown, nowSec: number): Run.TransitionResult
		if replacing[runId] then
			return refusedRun("replacement_pending")
		end
		local state = runs[runId]
		return if state == nil then refusedRun("run_not_entered") else step(runId, state, event, nowSec)
	end

	local function replacementPlan(
		runId: string,
		priorId: string,
		member: M,
		nowSec: number
	): Types.Planned<A> | Rejected
		local state, acceptance = runs[runId], acceptances[runId]
		if state == nil or acceptance == nil or not config.instanced then
			return refusedRun("replacement_unavailable")
		end
		if table.find(config.identity(acceptance).memberIds, priorId) == nil then
			return refusedRun("unknown_member")
		end
		local nextAcceptance, reason = config.substitute(acceptance, priorId, member, state.leaderId)
		if nextAcceptance == nil then
			return refusedRun(reason or "invalid_request")
		end
		local replacementId = config.memberId(member)
		local result = core.transition(package, state, {
			kind = "replace",
			eventId = ("replace:%s:%s:%d"):format(priorId, replacementId, state.revision),
			expectedRevision = state.revision,
			memberId = priorId,
			replacementId = replacementId,
		}, nowSec)
		if not result.ok then
			return result
		end
		return { ok = true, state = result.state, acceptance = nextAcceptance, expectedRevision = state.revision }
	end

	local function beginReplacement(plan: Types.Plan<A>): boolean
		local runId = plan.state.runId
		local state = runs[runId]
		if replacing[runId] or state == nil or state.revision ~= plan.expectedRevision then
			return false
		end
		replacing[runId] = true
		return true
	end

	local function endReplacement(runId: string)
		replacing[runId] = nil
	end

	local function commitReplacement(plan: Types.Plan<A>): { ok: true, state: RunState } | Rejected
		local state = if type(plan) == "table" and type(plan.state) == "table" then runs[plan.state.runId] else nil
		if state == nil or state.revision ~= plan.expectedRevision then
			return refusedRun("revision_conflict")
		end
		runs[plan.state.runId] = copy(plan.state)
		acceptances[plan.state.runId] = copy(plan.acceptance)
		return { ok = true, state = runs[plan.state.runId] }
	end

	local function restore(request: unknown, stateValue: unknown): Types.Applied<RunState> | Types.Refusal
		local accepted, identity, reason = admitted(request)
		if accepted == nil or identity == nil then
			return refusal(reason, nil)
		end
		local state = core.projectRunState(package, stateValue)
		if state == nil or state.runId ~= identity.runId then
			return refusal("invalid_request", nil)
		end
		local conflict = conflicting(identity)
		if conflict ~= nil then
			return refusal("acceptance_conflict", conflict)
		end
		local current = runs[identity.runId]
		if current ~= nil and current.revision > state.revision then
			return applied(copy(current), true)
		end
		hold(identity, accepted)
		runs[identity.runId] = state
		return applied(copy(state), false)
	end

	local function retire(runId: string, nowSec: number): Types.Retired | Rejected
		local state = runs[runId]
		if state == nil then
			return { ok = true, replayed = true }
		end
		if replacing[runId] or state.status ~= "completed" then
			return refusedRun("run_not_settled")
		end
		if type(nowSec) ~= "number" or nowSec ~= nowSec or nowSec < state.lastClockSec then
			return refusedRun("clock_invalid")
		end
		for _, member in state.members do
			if
				not member.connected
				and not member.departed
				and member.disconnectedAtSec ~= nil
				and nowSec <= member.disconnectedAtSec + config.recoveryWindowSec
			then
				return refusedRun("reconnect_reserved")
			end
		end
		local accepted = acceptances[runId]
		if accepted ~= nil then
			receipts[config.identity(accepted).requestId] = nil
		end
		acceptances[runId] = nil
		runs[runId] = nil
		return { ok = true, replayed = false }
	end

	return table.freeze({
		accept = accept,
		enter = enter,
		transition = transition,
		replacementPlan = replacementPlan,
		beginReplacement = beginReplacement,
		endReplacement = endReplacement,
		commitReplacement = commitReplacement,
		acceptance = function(runId: string): A?
			return acceptances[runId]
		end,
		restore = restore,
		runState = function(runId: string): RunState?
			return runs[runId]
		end,
		retire = retire,
	})
end

return table.freeze({ usable = usable, create = create })
