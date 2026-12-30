--!strict

local Run = require("../../core/quest/run")
local Types = require("./party-run-types")

type RunState = Run.RunState
type Transition = Run.TransitionResult
type Run<Rd, X> = Types.Run<Rd, X>
type Kind = "wipe" | "disconnect" | "reconnect" | "depart"

local NOBODY: { [number]: boolean } = {}
table.freeze(NOBODY)

local function lapsedIds(state: RunState, windowSec: number, nowSec: number, departed: boolean): { [string]: boolean }?
	local found: { [string]: boolean }? = nil
	for _, member in state.members do
		local since = if member.connected or (member.departed and not departed) then nil else member.disconnectedAtSec
		if since ~= nil and nowSec > since + windowSec then
			local ids: { [string]: boolean } = found or {}
			ids[member.id] = true
			found = ids
		end
	end
	return found
end

local function partyOf(projection: Types.PartyProjection?): Types.Party?
	return if type(projection) == "table" and type(projection.party) == "table" then projection.party else nil
end

local function create<R, Row, Rd, P, X, A, M>(
	host: Types.JourneyConfig<R, Row, Rd, P, X, A, M>,
	projectionFor: (Run<Rd, X>, number, string?) -> P
)
	local ledger, seat = host.ledger, host.seat
	local runs: { [string]: Run<Rd, X> } = {}
	local runByUserId: { [number]: string } = {}
	local suspended: { [string]: { { kind: Kind, userId: number } } } = {}

	local function rows(run: Run<Rd, X>): { Row }
		return host.members(run.readiness)
	end

	local function userIds(run: Run<Rd, X>): { number }
		local ids: { number } = {}
		for _, row in rows(run) do
			ids[#ids + 1] = seat.user(row)
		end
		return ids
	end

	local function usersOf(run: Run<Rd, X>, characters: { [string]: boolean }): { number }
		local ids: { number } = {}
		for _, row in rows(run) do
			local character = seat.character(row)
			if character ~= nil and characters[character] then
				ids[#ids + 1] = seat.user(row)
			end
		end
		return ids
	end

	local function departedUsers(run: Run<Rd, X>): { [number]: boolean }
		local characters: { [string]: boolean } = {}
		local state = ledger.runState(run.runId)
		for _, member in if state ~= nil then state.members else {} do
			if member.departed then
				characters[member.id] = true
			end
		end
		if next(characters) == nil then
			return NOBODY
		end
		local gone: { [number]: boolean } = {}
		for _, userId in usersOf(run, characters) do
			gone[userId] = true
		end
		return gone
	end

	local function publishTo(run: Run<Rd, X>, userId: number, feedbackId: string?)
		host.publish(userId, projectionFor(run, userId, feedbackId))
	end

	local function publishRun(run: Run<Rd, X>, feedbackId: string?)
		local gone = departedUsers(run)
		for _, userId in userIds(run) do
			if not gone[userId] then
				publishTo(run, userId, feedbackId)
			end
		end
	end

	local function close(run: Run<Rd, X>)
		run.closed = true
		for _, row in rows(run) do
			local user = seat.user(row)
			if runByUserId[user] == run.runId then
				runByUserId[user] = nil
			end
		end
	end

	local function recoverRun(run: Run<Rd, X>, feedbackId: string)
		local characters: { string } = {}
		local gone = departedUsers(run)
		for _, row in rows(run) do
			local user, character = seat.user(row), seat.character(row)
			if runByUserId[user] == run.runId and not gone[user] and character ~= nil then
				characters[#characters + 1] = character
			end
		end
		close(run)
		host.recover(characters, host.returnId, feedbackId)
		publishRun(run, feedbackId)
	end

	local function release(runId: string): boolean
		local run = runs[runId]
		if run == nil or run.closed then
			return false
		end
		close(run)
		return true
	end

	local function defer(runId: string?, kind: Kind, userId: number): boolean
		local pending = if runId ~= nil then suspended[runId] else nil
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

	local function runForUser(userId: number): Run<Rd, X>?
		local runId = runByUserId[userId]
		return if runId ~= nil then runs[runId] else nil
	end

	local function rowFor(run: Run<Rd, X>, userId: number): (Row?, string?)
		for _, row in rows(run) do
			if seat.user(row) == userId then
				return row, seat.character(row)
			end
		end
		return nil, nil
	end

	local function memberStep(
		kind: Kind,
		apply: (Run<Rd, X>, string, RunState, number) -> Types.MemberResult
	): (number) -> Types.MemberResult
		return function(userId: number): Types.MemberResult
			if defer(runByUserId[userId], kind, userId) then
				return { ok = true, pending = true }
			end
			local run = runForUser(userId)
			if run == nil or run.closed then
				return { ok = false, reason = "run_not_active" }
			end
			local row, character = rowFor(run, userId)
			local state = ledger.runState(run.runId)
			if row == nil or state == nil or character == nil then
				return { ok = false, reason = "member_missing" }
			end
			return apply(run, character, state, userId)
		end
	end

	local function advance(run: Run<Rd, X>, id: string, state: RunState, kind: string, label: Kind): Transition
		return ledger.transition(run.runId, {
			kind = kind,
			eventId = ("%s:%s:%s:%d"):format(label, run.runId, id, state.revision),
			expectedRevision = state.revision,
			memberId = id,
		}, host.clock())
	end

	local depart = memberStep("depart", function(run, character, state, userId): Types.MemberResult
		local leaving = state.leaderId == character
		local result = advance(run, character, state, if leaving then "leader_departure" else "depart", "depart")
		if not result.ok and leaving then
			recoverRun(run, "journey_left")
			return { ok = true, closed = true }
		end
		if not result.ok then
			return result
		end
		runByUserId[userId] = nil
		host.recover({ character }, host.returnId, "member_departed")
		publishTo(run, userId, "member_departed")
		if leaving and result.recovery ~= nil then
			local successors: { [string]: boolean } = {}
			for _, id in result.recovery.memberIds do
				successors[id] = true
			end
			for _, successor in usersOf(run, successors) do
				publishTo(run, successor, "leader_departed")
			end
		else
			publishRun(run, "member_departed")
		end
		return result
	end)

	local function expireLapsed(runId: string)
		local run, state = runs[runId], ledger.runState(runId)
		if run == nil or run.closed or state == nil or state.status ~= "active" then
			return
		end
		local expired = lapsedIds(state, host.recoveryWindowSec, host.clock(), false)
		if expired == nil then
			return
		end
		for _, row in rows(run) do
			local user, character = seat.user(row), seat.character(row)
			if character ~= nil and expired[character] and runByUserId[user] == runId then
				run.rejoinable[user] = nil
				depart(user)
			end
		end
	end

	local function observeWorldOutcome(runId: string, phaseId: string, outcomeId: string): Transition | Types.Refused
		local run = runs[runId]
		if run ~= nil and not run.closed then
			expireLapsed(runId)
		end
		if run == nil or run.closed then
			return { ok = false, reason = "run_not_active" }
		end
		local state = ledger.runState(runId)
		if state == nil or host.phaseIds[state.phaseIndex] ~= phaseId then
			return { ok = false, reason = "phase_conflict" }
		end
		local gate = host.beforeComplete
		local held = if gate ~= nil then gate(run, state, phaseId, outcomeId) else nil
		if held ~= nil then
			publishRun(run, held.reason)
			return held
		end
		local result = ledger.transition(runId, {
			kind = "complete_phase",
			eventId = "world:" .. outcomeId,
			expectedRevision = state.revision,
			phaseId = phaseId,
		}, host.clock())
		if result.ok and result.state.status == "completed" then
			local completed = host.completed
			if completed ~= nil then
				completed(run)
			end
			publishRun(run, "journey_completed")
			close(run)
		elseif result.ok then
			publishRun(run, "phase_completed")
		end
		return result
	end

	local function wipe(userId: number): Types.MemberResult
		if defer(runByUserId[userId], "wipe", userId) then
			return { ok = true, pending = true }
		end
		local run = runForUser(userId)
		local state = if run ~= nil and not run.closed then ledger.runState(run.runId) else nil
		if run == nil or state == nil then
			return { ok = false, reason = "run_not_active" }
		end
		local memberIds: { string } = {}
		for _, member in state.members do
			if member.connected then
				memberIds[#memberIds + 1] = member.id
			end
		end
		local result = ledger.transition(run.runId, {
			kind = "wipe",
			eventId = ("wipe:%s:%d"):format(run.runId, state.attempt),
			expectedRevision = state.revision,
			memberIds = memberIds,
		}, host.clock())
		if result.ok then
			host.recover(assert(result.recovery, "wipe recovery required").memberIds, host.returnId, "party_wiped")
			publishRun(run, "party_wiped")
		end
		return result
	end

	local disconnect = memberStep("disconnect", function(run, character, state, userId): Types.MemberResult
		if state.leaderId == character then
			return depart(userId)
		end
		local result = advance(run, character, state, "disconnect", "disconnect")
		if result.ok then
			run.rejoinable[userId] = true
		end
		return result
	end)

	local reconnect = memberStep("reconnect", function(run, character, state, userId): Types.MemberResult
		local result = advance(run, character, state, "reconnect", "reconnect")
		if result.ok then
			local recovery = assert(result.recovery, "reconnect recovery required")
			host.recover(recovery.memberIds, host.returnId, "member_rejoined")
			publishRun(run, "member_rejoined")
		elseif result.reason == "recovery_window_expired" then
			run.rejoinable[userId] = nil
			depart(userId)
		end
		return result
	end)

	local steps: { [Kind]: (number) -> Types.MemberResult } =
		{ wipe = wipe, disconnect = disconnect, reconnect = reconnect, depart = depart }

	local function verifyParty(userId: number): boolean
		local run = runForUser(userId)
		if run == nil or run.closed then
			return false
		end
		expireLapsed(run.runId)
		if run.closed or runByUserId[userId] ~= run.runId then
			return false
		end
		local party = partyOf(host.party(userId))
		if party ~= nil and party.partyId == run.partyId and type(party.members) == "table" then
			for _, member in party.members do
				if type(member) == "table" and member.userId == userId then
					return true
				end
			end
		end
		if not run.rejoinable[userId] then
			depart(userId)
			return false
		end
		return true
	end

	local function activeUserIds(runId: string): { number }
		local run, state = runs[runId], ledger.runState(runId)
		if run == nil or run.closed or state == nil then
			return {}
		end
		local connected: { [string]: boolean } = {}
		for _, member in state.members do
			if member.connected then
				connected[member.id] = true
			end
		end
		return usersOf(run, connected)
	end

	local function retireSettled(): number
		if not host.instanced then
			return 0
		end
		local retired = 0
		local unsettled = host.pending
		for runId, run in runs do
			if not run.closed or suspended[runId] ~= nil then
				continue
			end
			local pending = unsettled ~= nil and unsettled(run)
			for _, row in rows(run) do
				pending = pending or runByUserId[seat.user(row)] == runId
			end
			if not pending and ledger.retire(runId, host.clock()).ok then
				runs[runId] = nil
				retired += 1
			end
		end
		return retired
	end

	return {
		runs = runs,
		runByUserId = runByUserId,
		rows = rows,
		rowFor = rowFor,
		publishRun = publishRun,
		release = release,
		suspend = function(runId: string)
			suspended[runId] = {}
		end,
		resume = function(runId: string)
			local pending = suspended[runId]
			suspended[runId] = nil
			for _, event in pending do
				steps[event.kind](event.userId)
			end
		end,
		runForUser = runForUser,
		memberUserIds = function(runId: string): { number }
			local run = runs[runId]
			return if run ~= nil then userIds(run) else {}
		end,
		activeUserIds = activeUserIds,
		expireLapsed = expireLapsed,
		observeWorldOutcome = observeWorldOutcome,
		wipe = wipe,
		disconnect = disconnect,
		reconnect = reconnect,
		depart = depart,
		leave = function(userId: number): Types.Refused | { ok: true }
			local run = runForUser(userId)
			if run == nil or run.closed then
				return { ok = false, reason = "run_not_active" }
			end
			recoverRun(run, "journey_left")
			return { ok = true }
		end,
		verifyParty = verifyParty,
		retireSettled = retireSettled,
		stop = function()
			for _, run in runs do
				if not run.closed then
					recoverRun(run, "journey_closed")
				end
			end
		end,
	}
end

return table.freeze({ lapsedIds = lapsedIds, partyOf = partyOf, create = create })
