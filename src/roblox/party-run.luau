--!strict
local Ledgers = require("./internal/party-run-ledger")
local Lifecycle = require("./internal/party-run-lifecycle")
local Ops = require("./internal/account-ops")
local Run = require("../core/quest/run")
local Types = require("./internal/party-run-types")
local Value = require("../kernel/value")

export type RunState = Run.RunState
export type TransitionResult = Run.TransitionResult
export type Refused = Types.Refused
export type Rejected<S> = Types.Rejected<S>
export type Refusal = Types.Refusal
export type Applied<V> = Types.Applied<V>
export type Identity = Types.Identity
export type Plan<A> = Types.Plan<A>
export type Planned<A> = Types.Planned<A>
export type Retired = Types.Retired
export type Steps<A, M> = Types.Steps<A, M>
export type Ledger<A, M> = Steps<A, M> & {
	read acceptance: (string) -> A?,
	read restore: (unknown, unknown) -> Applied<RunState> | Refusal,
}
export type LedgerConfig<A, M> = Types.LedgerConfig<A, M>

export type PartyMember = Types.PartyMember
export type Party = Types.Party
export type PartyProjection = Types.PartyProjection
export type Run<Rd, X> = Types.Run<Rd, X>
export type Admission<Rd> = Types.Admission<Rd>
export type Replacement<M, Row> = Types.Replacement<M, Row>
export type ViewKind = Types.ViewKind
export type View<Rd, Row, X> = Types.View<Rd, Row, X>
export type Seat<Row> = Types.Seat<Row>
export type JourneyConfig<R, Row, Rd, P, X, A, M> = Types.JourneyConfig<R, Row, Rd, P, X, A, M>
export type Started = { ok: true, runId: string, state: RunState }
export type StartResult = Refused | Started
export type ReplacementSeatResult<Rd, X> = Refused | { ok: true, run: Run<Rd, X>, state: RunState }
export type ReplacementResult = Refused | { ok: true, state: RunState }
export type MemberResult = Types.MemberResult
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

local function ledger<A, M>(config: LedgerConfig<A, M>): (Ledger<A, M>?, string?)
	if not Ledgers.usable(config) then
		return nil, Reason.invalidConfiguration
	end
	return Ledgers.create(config), nil
end

local function usable<R, Row, Rd, P, X, A, M>(deps: JourneyConfig<R, Row, Rd, P, X, A, M>): boolean
	return Ops.methods(deps, { "party", "recordFor", "members", "readiness", "readRows", "admit", "replacement" })
		and Ops.methods(deps, { "project", "publish", "recover", "clock", "extension" })
		and Ops.methods(deps.ledger, { "accept", "enter", "transition" })
		and Ops.methods(deps.seat, { "user", "character" })
		and type(deps.returnId) == "string"
		and type(deps.recoveryWindowSec) == "number"
		and type(deps.phaseIds) == "table"
		and type(deps.runPrefix) == "string"
		and deps.runPrefix ~= ""
end

local function journey<R, Row, Rd, P, X, A, M>(deps: JourneyConfig<R, Row, Rd, P, X, A, M>): (Journey<Rd, P, X>?, string?)
	if not usable(deps) then
		return nil, Reason.journeyDependenciesInvalid
	end
	local steps, seat = deps.ledger, deps.seat
	local sequence = 0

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
		local party = Lifecycle.partyOf(projection)
		local authorityUserId = if allowPartyLeader and party ~= nil then party.leaderUserId else actorUserId
		sequence += 1
		local runId = ("%s:%d:%d"):format(deps.runPrefix, math.floor(deps.clock()), sequence)
		return deps.admit(authorityUserId, projection, recordsFor(party), "admit:" .. runId, runId, selection)
	end

	local function vacancies(view: View<Rd, Row, X>, run: Run<Rd, X>, state: RunState)
		local seats: { Row } = {}
		local candidates: { PartyMember } = {}
		local active: { [number]: boolean } = {}
		local lapsed = Lifecycle.lapsedIds(state, deps.recoveryWindowSec, deps.clock(), true)
		for _, row in deps.members(run.readiness) do
			local user, character = seat.user(row), seat.character(row)
			active[user] = true
			if character == state.leaderId then
				view.leaderUserId = user
			end
			if lapsed ~= nil and character ~= nil and lapsed[character] then
				seats[#seats + 1] = row
			end
		end
		local party = Lifecycle.partyOf(deps.party(view.userId))
		if party ~= nil and party.partyId == run.partyId then
			for _, member in party.members do
				if not active[member.userId] then
					candidates[#candidates + 1] = member
				end
			end
		end
		local safe = deps.replacementSafe
		view.seats, view.candidates = seats, candidates
		view.replacementReady = safe ~= nil and safe(run.runId)
	end

	local function project(run: Run<Rd, X>, userId: number, feedbackId: string?): P
		local state = if run.closed then nil else steps.runState(run.runId)
		local view: View<Rd, Row, X> = {
			kind = "run",
			userId = userId,
			readiness = run.readiness,
			state = state,
			run = run,
			feedbackId = feedbackId,
		}
		if deps.instanced and state ~= nil then
			vacancies(view, run, state)
		end
		return deps.project(view)
	end

	local life = Lifecycle.create(deps, project)
	local runs, runByUserId = life.runs, life.runByUserId

	local function open(runId: string, partyId: string, admitted: Rd): Run<Rd, X>
		local run: Run<Rd, X> = {
			runId = runId,
			partyId = partyId,
			readiness = admitted,
			rejoinable = {},
			closed = false,
			extension = deps.extension(),
		}
		runs[runId] = run
		return run
	end

	local function replacementSeat(userId: number, targetUserId: number, priorId: string): ReplacementSeatResult<Rd, X>
		local run = life.runForUser(userId)
		local state = if run ~= nil then steps.runState(run.runId) else nil
		if not deps.instanced or run == nil or state == nil or state.status ~= "active" then
			return { ok = false, reason = "replacement_unavailable" }
		end
		local actor, actorCharacter = life.rowFor(run, userId)
		if actor == nil or state.leaderId ~= actorCharacter then
			return { ok = false, reason = "leader_required" }
		end
		local safe = deps.replacementSafe
		if safe == nil or not safe(run.runId) then
			return { ok = false, reason = "replacement_checkpoint_required" }
		end
		local lapsed = Lifecycle.lapsedIds(state, deps.recoveryWindowSec, deps.clock(), true)
		if lapsed == nil or not lapsed[priorId] then
			return { ok = false, reason = "replacement_seat_reserved" }
		end
		local party = Lifecycle.partyOf(deps.party(userId))
		local grouped = false
		if party ~= nil and party.partyId == run.partyId then
			for _, member in party.members do
				grouped = grouped or member.userId == targetUserId
			end
		end
		if not grouped or runByUserId[targetUserId] ~= nil then
			return { ok = false, reason = "replacement_party_required" }
		end
		return { ok = true, run = run, state = state }
	end

	local function replace(userId: number, targetUserId: number, priorId: string): ReplacementResult
		local permitted = replacementSeat(userId, targetUserId, priorId)
		if not permitted.ok then
			return permitted
		end
		local run = permitted.run
		local runId = run.runId
		local record = deps.recordFor(targetUserId)
		local prior: Row? = nil
		for _, row in life.rows(run) do
			if seat.character(row) == priorId then
				prior = row
			end
		end
		if prior == nil or record == nil then
			return { ok = false, reason = "profile_missing" }
		end
		local replacement = deps.replacement(targetUserId, record)
		if not replacement.ok then
			return replacement
		end
		local plan = steps.replacementPlan(runId, priorId, replacement.member, deps.clock())
		if not plan.ok then
			return { ok = false, reason = plan.reason }
		end
		local nextRows: { Row } = {}
		for _, row in life.rows(run) do
			nextRows[#nextRows + 1] = if seat.character(row) == priorId then replacement.row else row
		end
		if not steps.beginReplacement(plan) then
			return { ok = false, reason = "replacement_pending" }
		end
		life.suspend(runId)
		local function finish()
			steps.endReplacement(runId)
			life.resume(runId)
		end
		local priorRow: Row = prior
		local priorUserId = seat.user(priorRow)
		local commit = deps.commitReplacement
		local saved, accepted = pcall(function(): boolean
			return commit == nil or commit(run, plan, nextRows, targetUserId, priorUserId)
		end)
		if not saved or accepted ~= true then
			finish()
			return { ok = false, reason = "replacement_lease_refused" }
		end
		local committed = steps.commitReplacement(plan)
		if not committed.ok then
			finish()
			return { ok = false, reason = committed.reason }
		end
		runByUserId[priorUserId] = nil
		run.rejoinable[priorUserId] = nil
		run.readiness = deps.readiness(nextRows, userId)
		runByUserId[targetUserId] = runId
		local replacementId = seat.character(replacement.row)
		deps.recover(
			if replacementId ~= nil then { replacementId } else {},
			assert(permitted.state.checkpointId, "replacement checkpoint required"),
			"member_replaced"
		)
		life.publishRun(run, "member_replaced")
		finish()
		return committed
	end

	local function restore(rawSnapshot: unknown): RestoreResult
		local snapshot = Value.raw(rawSnapshot)
		if
			snapshot == nil
			or type(snapshot.runId) ~= "string"
			or type(snapshot.partyId) ~= "string"
			or type(snapshot.leaderUserId) ~= "number"
			or type(snapshot.rows) ~= "table"
		then
			return { ok = false, reason = "restore_invalid" }
		end
		local runId = snapshot.runId
		local state = steps.runState(runId)
		if state == nil or state.status ~= "active" then
			return { ok = false, reason = "run_not_active" }
		end
		local prior = runs[runId]
		if prior ~= nil and not prior.closed then
			return { ok = true, replayed = true }
		end
		local restored = deps.readRows(snapshot.rows)
		if restored == nil then
			return { ok = false, reason = "restore_invalid" }
		end
		local run = open(runId, snapshot.partyId, deps.readiness(restored, snapshot.leaderUserId))
		local members: { [string]: Run.Member } = {}
		for _, member in state.members do
			members[member.id] = member
		end
		for _, row in life.rows(run) do
			local user, character = seat.user(row), seat.character(row)
			local member = if character ~= nil then members[character] else nil
			if member == nil or not member.departed then
				runByUserId[user] = runId
			end
			if member ~= nil and not member.departed and not member.connected then
				run.rejoinable[user] = true
			end
		end
		return { ok = true, replayed = false }
	end

	local function readiness(userId: number, selection: unknown?): P
		local run = life.runForUser(userId)
		if run ~= nil then
			return project(run, userId)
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
				local view: View<Rd, Row, X> =
					{ kind = "refused", userId = userId, readiness = admitted, reason = reason }
				deps.publish(userId, deps.project(view))
			end
			return { ok = false, reason = reason }
		end
		for _, row in deps.members(admitted) do
			if runByUserId[seat.user(row)] ~= nil then
				return { ok = false, reason = Reason.partyMemberRunActive }
			end
		end
		local accepted = steps.accept(derived.request)
		if not accepted.ok then
			return { ok = false, reason = accepted.reason }
		end
		local entered = steps.enter(runId, "enter:" .. runId, deps.clock())
		if not entered.ok then
			return { ok = false, reason = entered.reason }
		end
		local party = Lifecycle.partyOf(deps.party(userId))
		assert(party ~= nil, "party required after admission")
		local run = open(runId, party.partyId, admitted)
		for _, row in deps.members(admitted) do
			runByUserId[seat.user(row)] = runId
		end
		life.publishRun(run, "journey_started")
		return { ok = true, runId = runId, state = entered.state }
	end

	local function sortedIds(includeClosed: boolean): { string }
		local ids: { string } = {}
		for runId, run in runs do
			if includeClosed or not run.closed then
				ids[#ids + 1] = runId
			end
		end
		table.sort(ids)
		return ids
	end

	return table.freeze({
		readiness = readiness,
		project = project,
		start = start,
		replacementSeat = replacementSeat,
		replace = replace,
		observeWorldOutcome = life.observeWorldOutcome,
		wipe = life.wipe,
		disconnect = life.disconnect,
		reconnect = life.reconnect,
		depart = life.depart,
		expireLapsed = life.expireLapsed,
		restore = restore,
		release = life.release,
		retireSettled = life.retireSettled,
		memberUserIds = life.memberUserIds,
		openRunIds = function(): { string }
			return sortedIds(false)
		end,
		runs = function(): { Run<Rd, X> }
			local result: { Run<Rd, X> } = {}
			for _, runId in sortedIds(true) do
				result[#result + 1] = runs[runId]
			end
			return result
		end,
		leave = life.leave,
		verifyParty = life.verifyParty,
		activeUserIds = life.activeUserIds,
		runForUser = life.runForUser,
		stop = life.stop,
	}),
		nil
end

return table.freeze({ ledger = ledger, journey = journey, Reason = Reason })
