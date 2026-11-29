--!strict
local Codec = require("../kernel/codec")
local Run = require("../core/quest/run")
local Value = require("../kernel/value")

export type RunState = Run.RunState
export type TransitionResult = Run.TransitionResult
export type Refused = { ok: false, reason: string }
export type Rejected<S> = { ok: false, reason: string, state: S? }
export type Refusal = { ok: false, reason: string, state: unknown }
export type Applied<V> = { ok: true, value: V, replayed: boolean }
export type Identity = {
	read requestId: string,
	read runId: string,
	read leaderId: string,
	read fingerprint: string,
	read memberIds: { string },
}
export type Plan<A> = {
	state: RunState,
	acceptance: A,
	expectedRevision: number,
}
export type Planned<A> = {
	ok: true,
	state: RunState,
	acceptance: A,
	expectedRevision: number,
}
export type Retired = { ok: true, replayed: boolean }
export type Steps<A, M> = {
	read accept: (unknown) -> Applied<A> | Refusal,
	read enter: (string, string, number) -> TransitionResult,
	read transition: (string, unknown, number) -> TransitionResult,
	read replacementPlan: (string, string, M, number) -> Planned<A> | Rejected<RunState>,
	read beginReplacement: (Plan<A>) -> boolean,
	read endReplacement: (string) -> (),
	read commitReplacement: (Plan<A>) -> { ok: true, state: RunState } | Rejected<RunState>,
	read runState: (string) -> RunState?,
	read retire: (string, number) -> Retired | Rejected<RunState>,
}
export type Ledger<A, M> = Steps<A, M> & {
	read acceptance: (string) -> A?,
	read restore: (unknown, unknown) -> Applied<RunState> | Refusal,
}
export type LedgerConfig<A, M> = {
	read core: Run.Core,
	read package: unknown,
	read recoveryWindowSec: number,
	read instanced: boolean,
	read admit: (unknown) -> (A?, string?),
	read identity: (A) -> Identity,
	read memberId: (M) -> string,
	read substitute: (A, string, M, string) -> (A?, string?),
}

export type PartyMember = {
	userId: number,
	displayName: string,
	present: boolean,
}
export type Party = {
	read partyId: string,
	read leaderUserId: number,
	read members: { PartyMember },
}
export type PartyProjection = { party: Party | false | nil }
export type Run<Rd, X> = {
	runId: string,
	partyId: string,
	readiness: Rd,
	rejoinable: { [number]: boolean },
	closed: boolean,
	extension: X,
}
export type Admission<Rd> = {
	read ok: boolean,
	read reason: string?,
	read readiness: Rd?,
	read runId: string?,
	read request: unknown,
}
export type Replacement<M, Row> = { ok: true, member: M, row: Row } | Refused
export type ViewKind = "run" | "ready" | "refused"
export type View<Rd, Row, X> = {
	kind: ViewKind,
	userId: number,
	readiness: Rd,
	state: RunState?,
	run: Run<Rd, X>?,
	feedbackId: string?,
	reason: string?,
	seats: { Row }?,
	candidates: { PartyMember }?,
	replacementReady: boolean?,
	leaderUserId: number?,
}
export type Seat<Row> = {
	read user: (Row) -> number,
	read character: (Row) -> string?,
}
export type JourneyConfig<R, Row, Rd, P, X, A, M> = {
	read ledger: Steps<A, M>,
	read returnId: string,
	read recoveryWindowSec: number,
	read instanced: boolean,
	read phaseIds: { string },
	read runPrefix: string,
	read party: (number) -> PartyProjection,
	read recordFor: (number) -> R?,
	read seat: Seat<Row>,
	read members: (Rd) -> { Row },
	read readiness: ({ Row }, number) -> Rd,
	read readRows: (unknown) -> { Row }?,
	read admit: (number, PartyProjection, { [number]: R }, string, string, unknown?) -> Admission<Rd>,
	read replacement: (number, R) -> Replacement<M, Row>,
	read project: (View<Rd, Row, X>) -> P,
	read publish: (number, P) -> (),
	read recover: ({ string }, string, string) -> (),
	read clock: () -> number,
	read extension: () -> X,
	read replacementSafe: ((string) -> boolean)?,
	read commitReplacement: ((Run<Rd, X>, Plan<A>, { Row }, number, number) -> boolean)?,
	read beforeComplete: ((Run<Rd, X>, RunState, string, string) -> Refused?)?,
	read completed: ((Run<Rd, X>) -> ())?,
	read pending: ((Run<Rd, X>) -> boolean)?,
}
export type Started = { ok: true, runId: string, state: RunState }
export type StartResult = Refused | Started
export type ReplacementSeatResult<Rd, X> = Refused | { ok: true, run: Run<Rd, X>, state: RunState }
export type ReplacementResult = Refused | { ok: true, state: RunState }
export type MemberResult = TransitionResult | Refused | { ok: true, pending: true } | { ok: true, closed: true }
export type RestoreResult = Refused | { ok: true, replayed: boolean }
export type LeaveResult = Refused | { ok: true }
export type Journey<Rd, P, X> = {
	read readiness: (number, unknown?) -> P,
	read project: (Run<Rd, X>, number, string?) -> P,
	read start: (number, unknown?) -> StartResult,
	read replacementSeat: (number, number, string) -> ReplacementSeatResult<Rd, X>,
	read replace: (number, number, string) -> ReplacementResult,
	read observeWorldOutcome: (string, string, string) -> TransitionResult | Refused,
	read wipe: (number) -> MemberResult,
	read disconnect: (number) -> MemberResult,
	read reconnect: (number) -> MemberResult,
	read depart: (number) -> MemberResult,
	read expireLapsed: (string) -> (),
	read restore: (unknown) -> RestoreResult,
	read release: (string) -> boolean,
	read retireSettled: () -> number,
	read memberUserIds: (string) -> { number },
	read openRunIds: () -> { string },
	read runs: () -> { Run<Rd, X> },
	read leave: (number) -> LeaveResult,
	read verifyParty: (number) -> boolean,
	read activeUserIds: (string) -> { number },
	read runForUser: (number) -> Run<Rd, X>?,
	read stop: () -> (),
}

local Reason = table.freeze({
	invalidConfiguration = "invalid_configuration",
	invalidRequest = "invalid_request",
	acceptanceConflict = "acceptance_conflict",
	runNotAccepted = "run_not_accepted",
	runNotEntered = "run_not_entered",
	replacementUnavailable = "replacement_unavailable",
	unknownMember = "unknown_member",
	replacementPending = "replacement_pending",
	revisionConflict = "revision_conflict",
	runNotSettled = "run_not_settled",
	clockInvalid = "clock_invalid",
	reconnectReserved = "reconnect_reserved",
	journeyDependenciesInvalid = "journey_dependencies_invalid",
	runAlreadyActive = "run_already_active",
	partyMemberRunActive = "party_member_run_active",
	leaderRequired = "leader_required",
	replacementCheckpointRequired = "replacement_checkpoint_required",
	replacementSeatReserved = "replacement_seat_reserved",
	replacementPartyRequired = "replacement_party_required",
	profileMissing = "profile_missing",
	replacementLeaseRefused = "replacement_lease_refused",
	runNotActive = "run_not_active",
	phaseConflict = "phase_conflict",
	memberMissing = "member_missing",
	restoreInvalid = "restore_invalid",
})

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

local function refusal(reason: string, state: unknown): Refusal
	local result: Refusal = { ok = false, reason = reason, state = state }
	return copy(result)
end

local function refusedRun(reason: string): Rejected<RunState>
	local result: Rejected<RunState> = { ok = false, reason = reason }
	return copy(result)
end

local function applied<V>(value: V, replayed: boolean): Applied<V>
	local result: Applied<V> = { ok = true, value = value, replayed = replayed }
	return copy(result)
end

local function ledger<A, M>(config: LedgerConfig<A, M>): (Ledger<A, M>?, string?)
	if
		type(config) ~= "table"
		or type(config.core) ~= "table"
		or type(config.core.transition) ~= "function"
		or type(config.core.projectRunState) ~= "function"
		or type(config.admit) ~= "function"
		or type(config.identity) ~= "function"
		or type(config.memberId) ~= "function"
		or type(config.substitute) ~= "function"
		or type(config.recoveryWindowSec) ~= "number"
	then
		return nil, Reason.invalidConfiguration
	end
	local core, package = config.core, config.package
	local acceptances: { [string]: A } = {}
	local receipts: { [string]: string } = {}
	local runs: { [string]: RunState } = {}
	local replacing: { [string]: boolean } = {}

	local function admitted(request: unknown): (A?, Identity?, string?)
		local acceptance, reason = config.admit(request)
		if acceptance == nil then
			return nil, nil, reason or Reason.invalidRequest
		end
		return acceptance, config.identity(acceptance), nil
	end

	local function accept(request: unknown): Applied<A> | Refusal
		local acceptance, identity, reason = admitted(request)
		if acceptance == nil or identity == nil then
			return refusal(reason or Reason.invalidRequest, nil)
		end
		local prior = receipts[identity.requestId]
		if prior ~= nil then
			if prior ~= identity.fingerprint then
				return refusal(Reason.acceptanceConflict, acceptances[identity.runId])
			end
			return applied(acceptances[identity.runId], true)
		end
		local priorRun = acceptances[identity.runId]
		if priorRun ~= nil and config.identity(priorRun).fingerprint ~= identity.fingerprint then
			return refusal(Reason.acceptanceConflict, priorRun)
		end
		acceptances[identity.runId] = copy(acceptance)
		receipts[identity.requestId] = identity.fingerprint
		return applied(acceptances[identity.runId], false)
	end

	local function enter(runId: string, eventId: string, nowSec: number): TransitionResult
		local acceptance = acceptances[runId]
		if acceptance == nil then
			return refusedRun(Reason.runNotAccepted)
		end
		local identity = config.identity(acceptance)
		local memberIds: { string } = table.clone(identity.memberIds)
		local result = core.transition(package, runs[runId], {
			kind = "start",
			eventId = eventId,
			runId = runId,
			leaderId = identity.leaderId,
			memberIds = memberIds,
		}, nowSec)
		if result.ok then
			runs[runId] = result.state
		end
		return result
	end

	local function transition(runId: string, event: unknown, nowSec: number): TransitionResult
		if replacing[runId] then
			return refusedRun(Reason.replacementPending)
		end
		local state = runs[runId]
		if state == nil then
			return refusedRun(Reason.runNotEntered)
		end
		local result = core.transition(package, state, event, nowSec)
		if result.ok then
			runs[runId] = result.state
		end
		return result
	end

	local function replacementPlan(
		runId: string,
		priorId: string,
		member: M,
		nowSec: number
	): Planned<A> | Rejected<RunState>
		local state = runs[runId]
		local acceptance = acceptances[runId]
		if state == nil or acceptance == nil or not config.instanced then
			return refusedRun(Reason.replacementUnavailable)
		end
		local found = false
		for _, id in config.identity(acceptance).memberIds do
			found = found or id == priorId
		end
		if not found then
			return refusedRun(Reason.unknownMember)
		end
		local nextAcceptance, reason = config.substitute(acceptance, priorId, member, state.leaderId)
		if nextAcceptance == nil then
			return refusedRun(reason or Reason.invalidRequest)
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

	local function beginReplacement(plan: Plan<A>): boolean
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

	local function commitReplacement(plan: Plan<A>): { ok: true, state: RunState } | Rejected<RunState>
		local state = if type(plan) == "table" and type(plan.state) == "table" then runs[plan.state.runId] else nil
		if state == nil or state.revision ~= plan.expectedRevision then
			return refusedRun(Reason.revisionConflict)
		end
		runs[plan.state.runId] = copy(plan.state)
		acceptances[plan.state.runId] = copy(plan.acceptance)
		return { ok = true, state = runs[plan.state.runId] }
	end

	local function acceptance(runId: string): A?
		return acceptances[runId]
	end

	local function restore(request: unknown, stateValue: unknown): Applied<RunState> | Refusal
		local accepted, identity, reason = admitted(request)
		if accepted == nil or identity == nil then
			return refusal(reason or Reason.invalidRequest, nil)
		end
		local state = core.projectRunState(package, stateValue)
		if state == nil or state.runId ~= identity.runId then
			return refusal(Reason.invalidRequest, nil)
		end
		local prior = acceptances[identity.runId]
		if prior ~= nil and config.identity(prior).fingerprint ~= identity.fingerprint then
			return refusal(Reason.acceptanceConflict, prior)
		end
		local current = runs[identity.runId]
		if current ~= nil and current.revision > state.revision then
			return applied(current, true)
		end
		acceptances[identity.runId] = copy(accepted)
		receipts[identity.requestId] = identity.fingerprint
		runs[identity.runId] = state
		return applied(state, false)
	end

	local function runState(runId: string): RunState?
		return runs[runId]
	end

	local function retire(runId: string, nowSec: number): Retired | Rejected<RunState>
		local state = runs[runId]
		if state == nil then
			return { ok = true, replayed = true }
		end
		if replacing[runId] or state.status ~= "completed" then
			return refusedRun(Reason.runNotSettled)
		end
		if type(nowSec) ~= "number" or nowSec ~= nowSec or nowSec < state.lastClockSec then
			return refusedRun(Reason.clockInvalid)
		end
		for _, member in state.members do
			if
				not member.connected
				and not member.departed
				and member.disconnectedAtSec ~= nil
				and nowSec <= member.disconnectedAtSec + config.recoveryWindowSec
			then
				return refusedRun(Reason.reconnectReserved)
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

	local result: Ledger<A, M> = {
		accept = accept,
		enter = enter,
		transition = transition,
		replacementPlan = replacementPlan,
		beginReplacement = beginReplacement,
		endReplacement = endReplacement,
		commitReplacement = commitReplacement,
		acceptance = acceptance,
		restore = restore,
		runState = runState,
		retire = retire,
	}
	return table.freeze(result), nil
end

local function usable<R, Row, Rd, P, X, A, M>(deps: JourneyConfig<R, Row, Rd, P, X, A, M>): boolean
	return type(deps) == "table"
		and type(deps.ledger) == "table"
		and type(deps.ledger.accept) == "function"
		and type(deps.ledger.enter) == "function"
		and type(deps.ledger.transition) == "function"
		and type(deps.returnId) == "string"
		and type(deps.recoveryWindowSec) == "number"
		and type(deps.phaseIds) == "table"
		and type(deps.runPrefix) == "string"
		and deps.runPrefix ~= ""
		and type(deps.party) == "function"
		and type(deps.recordFor) == "function"
		and type(deps.seat) == "table"
		and type(deps.seat.user) == "function"
		and type(deps.seat.character) == "function"
		and type(deps.members) == "function"
		and type(deps.readiness) == "function"
		and type(deps.readRows) == "function"
		and type(deps.admit) == "function"
		and type(deps.replacement) == "function"
		and type(deps.project) == "function"
		and type(deps.publish) == "function"
		and type(deps.recover) == "function"
		and type(deps.clock) == "function"
		and type(deps.extension) == "function"
end

type Deferred = "wipe" | "disconnect" | "reconnect" | "depart"

local function journey<R, Row, Rd, P, X, A, M>(
	deps: JourneyConfig<R, Row, Rd, P, X, A, M>
): (Journey<Rd, P, X>?, string?)
	if not usable(deps) then
		return nil, Reason.journeyDependenciesInvalid
	end
	local ledgerPort = deps.ledger
	local seat = deps.seat
	local runs: { [string]: Run<Rd, X> } = {}
	local runByUserId: { [number]: string } = {}
	local sequence = 0
	local replacing: { [string]: { { kind: Deferred, userId: number } } } = {}

	local function rows(run: Run<Rd, X>): { Row }
		return deps.members(run.readiness)
	end

	local function partyOf(projection: PartyProjection?): Party?
		if type(projection) == "table" and type(projection.party) == "table" then
			return projection.party
		end
		return nil
	end

	local function recordsFor(party: Party?): { [number]: R }
		local records: { [number]: R } = {}
		if party ~= nil and type(party.members) == "table" then
			for _, member in party.members do
				if type(member) == "table" and type(member.userId) == "number" then
					local record = deps.recordFor(member.userId)
					if record ~= nil then
						records[member.userId] = record
					end
				end
			end
		end
		return records
	end

	local function derive(actorUserId: number, allowPartyLeader: boolean, selection: unknown?): Admission<Rd>
		local projection = deps.party(actorUserId)
		local party = partyOf(projection)
		local authorityUserId = if allowPartyLeader and party ~= nil then party.leaderUserId else actorUserId
		sequence += 1
		local runId = ("%s:%d:%d"):format(deps.runPrefix, math.floor(deps.clock()), sequence)
		return deps.admit(authorityUserId, projection, recordsFor(party), "admit:" .. runId, runId, selection)
	end

	local function userIds(run: Run<Rd, X>): { number }
		local ids: { number } = {}
		for _, row in rows(run) do
			ids[#ids + 1] = seat.user(row)
		end
		return ids
	end

	local function lapsed(member: Run.Member, nowSec: number): boolean
		return not member.connected
			and member.disconnectedAtSec ~= nil
			and nowSec > member.disconnectedAtSec + deps.recoveryWindowSec
	end

	local function projectionFor(run: Run<Rd, X>, userId: number, feedbackId: string?): P
		local state = if run.closed then nil else ledgerPort.runState(run.runId)
		local view: View<Rd, Row, X> = {
			kind = "run",
			userId = userId,
			readiness = run.readiness,
			state = state,
			run = run,
			feedbackId = feedbackId,
		}
		if deps.instanced and state ~= nil then
			local seats: { Row } = {}
			local candidates: { PartyMember } = {}
			local active: { [number]: boolean } = {}
			local leaderUserId: number? = nil
			local nowSec = deps.clock()
			for _, row in rows(run) do
				local user, character = seat.user(row), seat.character(row)
				active[user] = true
				if character == state.leaderId then
					leaderUserId = user
				end
				for _, member in state.members do
					if member.id == character and lapsed(member, nowSec) then
						seats[#seats + 1] = row
					end
				end
			end
			local party = partyOf(deps.party(userId))
			if party ~= nil and party.partyId == run.partyId then
				for _, member in party.members do
					if not active[member.userId] then
						candidates[#candidates + 1] = member
					end
				end
			end
			local safe = deps.replacementSafe
			view.seats = seats
			view.candidates = candidates
			view.replacementReady = safe ~= nil and safe(run.runId)
			view.leaderUserId = leaderUserId
		end
		return deps.project(view)
	end

	local function departed(runId: string): { [string]: boolean }
		local result: { [string]: boolean } = {}
		local state = ledgerPort.runState(runId)
		if state ~= nil then
			for _, member in state.members do
				if member.departed then
					result[member.id] = true
				end
			end
		end
		return result
	end

	local function departedUsers(run: Run<Rd, X>): { [number]: boolean }
		local characters = departed(run.runId)
		local result: { [number]: boolean } = {}
		for _, row in rows(run) do
			local character = seat.character(row)
			if character ~= nil and characters[character] then
				result[seat.user(row)] = true
			end
		end
		return result
	end

	local function publishRun(run: Run<Rd, X>, feedbackId: string?)
		local gone = departedUsers(run)
		for _, userId in userIds(run) do
			if not gone[userId] then
				deps.publish(userId, projectionFor(run, userId, feedbackId))
			end
		end
	end

	local function recoverRun(run: Run<Rd, X>, anchorId: string, feedbackId: string)
		local characters: { string } = {}
		local gone = departedUsers(run)
		for _, row in rows(run) do
			local user, character = seat.user(row), seat.character(row)
			if runByUserId[user] == run.runId then
				runByUserId[user] = nil
				if not gone[user] and character ~= nil then
					characters[#characters + 1] = character
				end
			end
		end
		run.closed = true
		deps.recover(characters, anchorId, feedbackId)
		publishRun(run, feedbackId)
	end

	local function defer(runId: string?, kind: Deferred, userId: number): boolean
		local pending = if runId ~= nil then replacing[runId] else nil
		if pending == nil then
			return false
		end
		for _, event in pending do
			if event.kind == kind and event.userId == userId then
				return true
			end
		end
		pending[#pending + 1] = { kind = kind, userId = userId }
		return true
	end

	local function activeRun(userId: number): Run<Rd, X>?
		local runId = runByUserId[userId]
		local run = if runId ~= nil then runs[runId] else nil
		if run == nil or run.closed then
			return nil
		end
		return run
	end

	local function rowFor(run: Run<Rd, X>, userId: number): (Row?, string?)
		for _, row in rows(run) do
			if seat.user(row) == userId then
				return row, seat.character(row)
			end
		end
		return nil, nil
	end

	local function readiness(userId: number, selection: unknown?): P
		local run = runs[runByUserId[userId] or ""]
		if run ~= nil then
			return projectionFor(run, userId)
		end
		local result = derive(userId, true, selection)
		local reason = if result.ok then nil else result.reason
		local projected = result.readiness or deps.readiness({}, userId)
		return deps.project({ kind = "ready", userId = userId, readiness = projected, reason = reason })
	end

	local function start(userId: number, selection: unknown?): StartResult
		if runByUserId[userId] ~= nil then
			return { ok = false, reason = Reason.runAlreadyActive }
		end
		local derived = derive(userId, false, selection)
		local admitted, runId = derived.readiness, derived.runId
		if not derived.ok or admitted == nil or runId == nil then
			local reason = derived.reason or Reason.invalidRequest
			if admitted ~= nil then
				deps.publish(
					userId,
					deps.project({ kind = "refused", userId = userId, readiness = admitted, reason = reason })
				)
			end
			return { ok = false, reason = reason }
		end
		for _, row in deps.members(admitted) do
			if runByUserId[seat.user(row)] ~= nil then
				return { ok = false, reason = Reason.partyMemberRunActive }
			end
		end
		local accepted = ledgerPort.accept(derived.request)
		if not accepted.ok then
			return { ok = false, reason = accepted.reason }
		end
		local entered = ledgerPort.enter(runId, "enter:" .. runId, deps.clock())
		if not entered.ok then
			return { ok = false, reason = entered.reason }
		end
		local party = partyOf(deps.party(userId))
		assert(party ~= nil, "party required after admission")
		local run: Run<Rd, X> = {
			runId = runId,
			partyId = party.partyId,
			readiness = admitted,
			rejoinable = {},
			closed = false,
			extension = deps.extension(),
		}
		runs[run.runId] = run
		for _, row in rows(run) do
			runByUserId[seat.user(row)] = run.runId
		end
		publishRun(run, "journey_started")
		return { ok = true, runId = run.runId, state = entered.state }
	end

	local function runForUser(userId: number): Run<Rd, X>?
		local runId = runByUserId[userId]
		return if runId ~= nil then runs[runId] else nil
	end

	local function replacementSeat(userId: number, targetUserId: number, priorId: string): ReplacementSeatResult<Rd, X>
		local run = runForUser(userId)
		local state = if run ~= nil then ledgerPort.runState(run.runId) else nil
		if not deps.instanced or run == nil or state == nil or state.status ~= "active" then
			return { ok = false, reason = Reason.replacementUnavailable }
		end
		local actor, actorCharacter = rowFor(run, userId)
		if actor == nil or state.leaderId ~= actorCharacter then
			return { ok = false, reason = Reason.leaderRequired }
		end
		local safe = deps.replacementSafe
		if safe == nil or not safe(run.runId) then
			return { ok = false, reason = Reason.replacementCheckpointRequired }
		end
		local priorSeat: Run.Member? = nil
		for _, member in state.members do
			if member.id == priorId then
				priorSeat = member
			end
		end
		if priorSeat == nil or priorSeat.connected or not lapsed(priorSeat, deps.clock()) then
			return { ok = false, reason = Reason.replacementSeatReserved }
		end
		local party = partyOf(deps.party(userId))
		local grouped = false
		if party ~= nil and party.partyId == run.partyId then
			for _, member in party.members do
				grouped = grouped or member.userId == targetUserId
			end
		end
		if not grouped or runByUserId[targetUserId] ~= nil then
			return { ok = false, reason = Reason.replacementPartyRequired }
		end
		return { ok = true, run = run, state = state }
	end

	local runtime: { [string]: (number) -> MemberResult } = {}

	local function replace(userId: number, targetUserId: number, priorId: string): ReplacementResult
		local permitted = replacementSeat(userId, targetUserId, priorId)
		if not permitted.ok then
			return permitted
		end
		local run = permitted.run
		local record = deps.recordFor(targetUserId)
		local prior: Row? = nil
		for _, row in rows(run) do
			if seat.character(row) == priorId then
				prior = row
			end
		end
		if prior == nil or record == nil then
			return { ok = false, reason = Reason.profileMissing }
		end
		local replacement = deps.replacement(targetUserId, record)
		if not replacement.ok then
			return replacement
		end
		local plan = ledgerPort.replacementPlan(run.runId, priorId, replacement.member, deps.clock())
		if not plan.ok then
			return { ok = false, reason = plan.reason }
		end
		local nextRows: { Row } = {}
		for _, row in rows(run) do
			nextRows[#nextRows + 1] = if seat.character(row) == priorId then replacement.row else row
		end
		if not ledgerPort.beginReplacement(plan) then
			return { ok = false, reason = Reason.replacementPending }
		end
		replacing[run.runId] = {}
		local function finish()
			ledgerPort.endReplacement(run.runId)
			local pending = replacing[run.runId]
			replacing[run.runId] = nil
			for _, event in pending do
				runtime[event.kind](event.userId)
			end
		end
		local priorRow: Row = prior
		local priorUserId = seat.user(priorRow)
		local commit = deps.commitReplacement
		local saved, accepted = pcall(function(): boolean
			return commit == nil or commit(run, plan, nextRows, targetUserId, priorUserId)
		end)
		if not saved or accepted ~= true then
			finish()
			return { ok = false, reason = Reason.replacementLeaseRefused }
		end
		local committed = ledgerPort.commitReplacement(plan)
		if not committed.ok then
			finish()
			return { ok = false, reason = committed.reason }
		end
		runByUserId[priorUserId] = nil
		run.rejoinable[priorUserId] = nil
		run.readiness = deps.readiness(nextRows, userId)
		runByUserId[targetUserId] = run.runId
		local replacementId = seat.character(replacement.row)
		deps.recover(
			if replacementId ~= nil then { replacementId } else {},
			assert(permitted.state.checkpointId, "replacement checkpoint required"),
			"member_replaced"
		)
		publishRun(run, "member_replaced")
		finish()
		return committed
	end

	local function depart(userId: number): MemberResult
		local runId = runByUserId[userId]
		if defer(runId, "depart", userId) then
			return { ok = true, pending = true }
		end
		local run = activeRun(userId)
		if run == nil then
			return { ok = false, reason = Reason.runNotActive }
		end
		local row, character = rowFor(run, userId)
		local state = ledgerPort.runState(run.runId)
		if row == nil or state == nil or character == nil then
			return { ok = false, reason = Reason.memberMissing }
		end
		local leaving = state.leaderId == character
		local result = ledgerPort.transition(run.runId, {
			kind = if leaving then "leader_departure" else "depart",
			eventId = ("depart:%s:%s:%d"):format(run.runId, character, state.revision),
			expectedRevision = state.revision,
			memberId = character,
		}, deps.clock())
		if not result.ok and leaving then
			recoverRun(run, deps.returnId, "journey_left")
			return { ok = true, closed = true }
		end
		if not result.ok then
			return result
		end
		runByUserId[userId] = nil
		deps.recover({ character }, deps.returnId, "member_departed")
		deps.publish(userId, projectionFor(run, userId, "member_departed"))
		if leaving and result.recovery ~= nil then
			local successors: { [string]: boolean } = {}
			for _, id in result.recovery.memberIds do
				successors[id] = true
			end
			for _, candidate in rows(run) do
				local id = seat.character(candidate)
				if id ~= nil and successors[id] then
					deps.publish(seat.user(candidate), projectionFor(run, seat.user(candidate), "leader_departed"))
				end
			end
		else
			publishRun(run, "member_departed")
		end
		return result
	end

	local function expireLapsed(runId: string)
		local run = runs[runId]
		local state = ledgerPort.runState(runId)
		if run == nil or run.closed or state == nil or state.status ~= "active" then
			return
		end
		local nowSec = deps.clock()
		local expired: { [string]: boolean } = {}
		for _, member in state.members do
			if not member.departed and lapsed(member, nowSec) then
				expired[member.id] = true
			end
		end
		for _, row in rows(run) do
			local user, character = seat.user(row), seat.character(row)
			if character ~= nil and expired[character] and runByUserId[user] == runId then
				run.rejoinable[user] = nil
				depart(user)
			end
		end
	end

	local function observeWorldOutcome(runId: string, phaseId: string, outcomeId: string): TransitionResult | Refused
		local run = runs[runId]
		if run == nil or run.closed then
			return { ok = false, reason = Reason.runNotActive }
		end
		expireLapsed(runId)
		if run.closed then
			return { ok = false, reason = Reason.runNotActive }
		end
		local state = ledgerPort.runState(runId)
		if state == nil or deps.phaseIds[state.phaseIndex] ~= phaseId then
			return { ok = false, reason = Reason.phaseConflict }
		end
		local gate = deps.beforeComplete
		local held = if gate ~= nil then gate(run, state, phaseId, outcomeId) else nil
		if held ~= nil then
			publishRun(run, held.reason)
			return held
		end
		local result = ledgerPort.transition(runId, {
			kind = "complete_phase",
			eventId = "world:" .. outcomeId,
			expectedRevision = state.revision,
			phaseId = phaseId,
		}, deps.clock())
		if result.ok then
			if result.state.status == "completed" then
				local completed = deps.completed
				if completed ~= nil then
					completed(run)
				end
				publishRun(run, "journey_completed")
				run.closed = true
				for _, row in rows(run) do
					if runByUserId[seat.user(row)] == run.runId then
						runByUserId[seat.user(row)] = nil
					end
				end
			else
				publishRun(run, "phase_completed")
			end
		end
		return result
	end

	local function memberEvent(userId: number): (Run<Rd, X>?, string?, RunState?, MemberResult?)
		local run = activeRun(userId)
		if run == nil then
			return nil, nil, nil, { ok = false, reason = Reason.runNotActive }
		end
		local row, character = rowFor(run, userId)
		local state = ledgerPort.runState(run.runId)
		if row == nil or state == nil or character == nil then
			return nil, nil, nil, { ok = false, reason = Reason.memberMissing }
		end
		return run, character, state, nil
	end

	local function wipe(userId: number): MemberResult
		if defer(runByUserId[userId], "wipe", userId) then
			return { ok = true, pending = true }
		end
		local run = activeRun(userId)
		local state = if run ~= nil then ledgerPort.runState(run.runId) else nil
		if run == nil or state == nil then
			return { ok = false, reason = Reason.runNotActive }
		end
		local memberIds: { string } = {}
		for _, member in state.members do
			if member.connected then
				memberIds[#memberIds + 1] = member.id
			end
		end
		local result = ledgerPort.transition(run.runId, {
			kind = "wipe",
			eventId = ("wipe:%s:%d"):format(run.runId, state.attempt),
			expectedRevision = state.revision,
			memberIds = memberIds,
		}, deps.clock())
		if result.ok then
			deps.recover(assert(result.recovery, "wipe recovery required").memberIds, deps.returnId, "party_wiped")
			publishRun(run, "party_wiped")
		end
		return result
	end

	local function disconnect(userId: number): MemberResult
		if defer(runByUserId[userId], "disconnect", userId) then
			return { ok = true, pending = true }
		end
		local run, character, state, refused = memberEvent(userId)
		if run == nil or character == nil or state == nil then
			return refused or { ok = false, reason = Reason.memberMissing }
		end
		if state.leaderId == character then
			return depart(userId)
		end
		local result = ledgerPort.transition(run.runId, {
			kind = "disconnect",
			eventId = ("disconnect:%s:%s:%d"):format(run.runId, character, state.revision),
			expectedRevision = state.revision,
			memberId = character,
		}, deps.clock())
		if result.ok then
			run.rejoinable[userId] = true
		end
		return result
	end

	local function reconnect(userId: number): MemberResult
		if defer(runByUserId[userId], "reconnect", userId) then
			return { ok = true, pending = true }
		end
		local run, character, state, refused = memberEvent(userId)
		if run == nil or character == nil or state == nil then
			return refused or { ok = false, reason = Reason.memberMissing }
		end
		local result = ledgerPort.transition(run.runId, {
			kind = "reconnect",
			eventId = ("reconnect:%s:%s:%d"):format(run.runId, character, state.revision),
			expectedRevision = state.revision,
			memberId = character,
		}, deps.clock())
		if result.ok then
			deps.recover(
				assert(result.recovery, "reconnect recovery required").memberIds,
				deps.returnId,
				"member_rejoined"
			)
			publishRun(run, "member_rejoined")
		elseif result.reason == "recovery_window_expired" then
			run.rejoinable[userId] = nil
			depart(userId)
		end
		return result
	end

	runtime.wipe = wipe
	runtime.disconnect = disconnect
	runtime.reconnect = reconnect
	runtime.depart = depart

	local function restore(rawSnapshot: unknown): RestoreResult
		local snapshot = Value.raw(rawSnapshot)
		if
			snapshot == nil
			or type(snapshot.runId) ~= "string"
			or type(snapshot.partyId) ~= "string"
			or type(snapshot.leaderUserId) ~= "number"
			or type(snapshot.rows) ~= "table"
		then
			return { ok = false, reason = Reason.restoreInvalid }
		end
		local state = ledgerPort.runState(snapshot.runId)
		if state == nil or state.status ~= "active" then
			return { ok = false, reason = Reason.runNotActive }
		end
		local prior = runs[snapshot.runId]
		if prior ~= nil and not prior.closed then
			return { ok = true, replayed = true }
		end
		local restored = deps.readRows(snapshot.rows)
		if restored == nil then
			return { ok = false, reason = Reason.restoreInvalid }
		end
		local run: Run<Rd, X> = {
			runId = snapshot.runId,
			partyId = snapshot.partyId,
			readiness = deps.readiness(restored, snapshot.leaderUserId),
			rejoinable = {},
			closed = false,
			extension = deps.extension(),
		}
		local absent: { [string]: boolean } = {}
		for _, member in state.members do
			if member.departed then
				absent[member.id] = true
			elseif not member.connected then
				absent[member.id] = false
			end
		end
		runs[run.runId] = run
		for _, row in rows(run) do
			local user, character = seat.user(row), seat.character(row)
			local departure = if character == nil then nil else absent[character]
			if departure ~= true then
				runByUserId[user] = run.runId
				if departure == false then
					run.rejoinable[user] = true
				end
			end
		end
		return { ok = true, replayed = false }
	end

	local function release(runId: string): boolean
		local run = runs[runId]
		if run == nil or run.closed then
			return false
		end
		run.closed = true
		for _, row in rows(run) do
			if runByUserId[seat.user(row)] == runId then
				runByUserId[seat.user(row)] = nil
			end
		end
		return true
	end

	local function retireSettled(): number
		if not deps.instanced then
			return 0
		end
		local retired = 0
		local unsettled = deps.pending
		for runId, run in runs do
			if not run.closed or replacing[runId] ~= nil then
				continue
			end
			local pending = unsettled ~= nil and unsettled(run)
			for _, row in rows(run) do
				pending = pending or runByUserId[seat.user(row)] == runId
			end
			if not pending then
				local result = ledgerPort.retire(runId, deps.clock())
				if result.ok then
					runs[runId] = nil
					retired += 1
				end
			end
		end
		return retired
	end

	local function memberUserIds(runId: string): { number }
		local run = runs[runId]
		return if run ~= nil then userIds(run) else {}
	end

	local function openRunIds(): { string }
		local ids: { string } = {}
		for runId, run in runs do
			if not run.closed then
				ids[#ids + 1] = runId
			end
		end
		table.sort(ids)
		return ids
	end

	local function allRuns(): { Run<Rd, X> }
		local ids: { string } = {}
		for runId in runs do
			ids[#ids + 1] = runId
		end
		table.sort(ids)
		local result: { Run<Rd, X> } = {}
		for _, runId in ids do
			result[#result + 1] = runs[runId]
		end
		return result
	end

	local function leave(userId: number): LeaveResult
		local run = activeRun(userId)
		if run == nil then
			return { ok = false, reason = Reason.runNotActive }
		end
		recoverRun(run, deps.returnId, "journey_left")
		return { ok = true }
	end

	local function verifyParty(userId: number): boolean
		local run = activeRun(userId)
		if run == nil then
			return false
		end
		local runId = run.runId
		expireLapsed(runId)
		if run.closed or runByUserId[userId] ~= runId then
			return false
		end
		local party = partyOf(deps.party(userId))
		local stillGrouped = false
		if party ~= nil and party.partyId == run.partyId and type(party.members) == "table" then
			for _, current in party.members do
				if type(current) == "table" and current.userId == userId then
					stillGrouped = true
					break
				end
			end
		end
		if not stillGrouped and run.rejoinable[userId] then
			return true
		end
		if not stillGrouped then
			depart(userId)
			return false
		end
		return true
	end

	local function activeUserIds(runId: string): { number }
		local run = runs[runId]
		local state = ledgerPort.runState(runId)
		local ids: { number } = {}
		if run == nil or run.closed or state == nil then
			return ids
		end
		local connected: { [string]: boolean } = {}
		for _, member in state.members do
			if member.connected then
				connected[member.id] = true
			end
		end
		for _, row in rows(run) do
			local character = seat.character(row)
			if character ~= nil and connected[character] then
				ids[#ids + 1] = seat.user(row)
			end
		end
		return ids
	end

	local function stop()
		for _, run in runs do
			if not run.closed then
				recoverRun(run, deps.returnId, "journey_closed")
			end
		end
	end

	local result: Journey<Rd, P, X> = {
		readiness = readiness,
		project = projectionFor,
		start = start,
		replacementSeat = replacementSeat,
		replace = replace,
		observeWorldOutcome = observeWorldOutcome,
		wipe = wipe,
		disconnect = disconnect,
		reconnect = reconnect,
		depart = depart,
		expireLapsed = expireLapsed,
		restore = restore,
		release = release,
		retireSettled = retireSettled,
		memberUserIds = memberUserIds,
		openRunIds = openRunIds,
		runs = allRuns,
		leave = leave,
		verifyParty = verifyParty,
		activeUserIds = activeUserIds,
		runForUser = runForUser,
		stop = stop,
	}
	return table.freeze(result), nil
end

return table.freeze({
	ledger = ledger,
	journey = journey,
	Reason = Reason,
})
