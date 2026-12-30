--!strict
--!native

local Read = require("../../internal/read")
local Record = require("./run-record")
local Trust = require("../../internal/trust")
local Value = require("../../../kernel/value")

type Command = Record.Command
type Member = Record.Member
type RunState = Record.RunState
export type Package = {
	id: string,
	entryId: string,
	returnId: string,
	recoveryWindowSec: number,
	group: { minPlayers: number, maxPlayers: number },
	phases: { { id: string, kind: string, contentId: string } },
}
export type Recovery = {
	kind: "wipe" | "reconnect" | "leader_departure",
	returnAnchorId: string,
	memberIds: { string },
}
export type TransitionApplied = {
	ok: true,
	state: RunState,
	replayed: boolean,
	recovery: Recovery?,
}
export type TransitionRejected = {
	ok: false,
	state: RunState?,
	reason: string,
}
export type TransitionResult = TransitionApplied | TransitionRejected
export type Core = {
	transition: (unknown, unknown, unknown, unknown) -> TransitionResult,
	projectRunState: (unknown, unknown) -> RunState?,
	Reason: { [string]: string },
}
export type Config<P> = {
	readPackage: (unknown) -> P?,
	describe: (P) -> Package,
	validCheckpoint: (P, RunState) -> boolean,
	wipePhase: (P, RunState) -> number,
	replacementAllowed: (P, RunState) -> boolean,
	maxMembers: number,
}

local RECOVERIES: { [string]: "wipe" | "reconnect" | "leader_departure" } =
	{ wipe = "wipe", reconnect = "reconnect", leader_departure = "leader_departure" }
local Reason: { [string]: string } = Value.freezeDeep({
	invalidPackage = "invalid_package",
	invalidState = "invalid_state",
	invalidEvent = "invalid_event",
	invalidClock = "invalid_clock",
	missingState = "missing_state",
	runAlreadyStarted = "run_already_started",
	receiptConflict = "receipt_conflict",
	revisionConflict = "revision_conflict",
	runNotActive = "run_not_active",
	phaseConflict = "phase_conflict",
	unknownMember = "unknown_member",
	alreadyDisconnected = "already_disconnected",
	alreadyConnected = "already_connected",
	memberDeparted = "member_departed",
	recoveryWindowExpired = "recovery_window_expired",
	leaderDepartureRequired = "leader_departure_required",
	leaderMismatch = "leader_mismatch",
	noConnectedSuccessor = "no_connected_successor",
	wipeRosterMismatch = "wipe_roster_mismatch",
	invalidHistory = "invalid_history",
	invalidPersonalState = "invalid_personal_state",
	invalidRewardRequest = "invalid_reward_request",
	runNotCompleted = "run_not_completed",
	characterNotInRun = "character_not_in_run",
	unknownRole = "unknown_role",
	runAlreadyRewarded = "run_already_rewarded",
	receiptStateMismatch = "receipt_state_mismatch",
	personalTransactionRejected = "personal_transaction_rejected",
})

local function rejected(state: RunState?, reason: string): TransitionRejected
	return Value.freezeDeep({ ok = false, state = state, reason = reason })
end

local function connectedMemberIds(state: RunState): { string }
	local result: { string } = {}
	for _, member in state.members do
		if member.connected then
			result[#result + 1] = member.id
		end
	end
	return result
end

local function memberIndex(state: RunState, memberId: string): number?
	for index, member in state.members do
		if member.id == memberId then
			return index
		end
	end
	return nil
end

local function connected(id: string): Member
	return { id = id, connected = true, disconnectedAtSec = nil, departed = false }
end

local function leave(state: RunState, index: number, departed: boolean, nowSec: number)
	local member = state.members[index]
	state.members[index] = {
		id = member.id,
		connected = false,
		disconnectedAtSec = if member.connected then nowSec else member.disconnectedAtSec,
		departed = departed,
	}
end

local function leaderLeaves(state: RunState, index: number, nowSec: number): string?
	for position, successor in state.members do
		if position ~= index and successor.connected then
			leave(state, index, true, nowSec)
			state.leaderId = successor.id
			return nil
		end
	end
	return Reason.noConnectedSuccessor
end

return function<P>(config: Config<P>): Core
	local project, admit = Trust(Record.state)

	local function applied(state: RunState, replayed: boolean, recovery: Recovery?): TransitionApplied
		return Value.freezeDeep({ ok = true, state = state, replayed = replayed, recovery = recovery })
	end

	local function readState(value: unknown, package: P): RunState?
		local state = project(value)
		if state == nil then
			return nil
		end
		local description = config.describe(package)
		local size = #state.members
		local fits = state.expeditionId == description.id
			and (state.checkpointId == nil or type(state.checkpointId) == "string")
			and Value.whole(state.phaseIndex, 1, #description.phases) ~= nil
			and size <= description.group.maxPlayers
			and size >= description.group.minPlayers
			and config.validCheckpoint(package, state)
		return if fits then state else nil
	end

	local function startRun(package: P, event: Command, nowSec: number): TransitionResult
		if #event.memberIds < config.describe(package).group.minPlayers then
			return rejected(nil, "group_too_small")
		end
		local members: { Member } = {}
		for index, memberId in event.memberIds do
			members[index] = connected(memberId)
		end
		return applied({
			schemaVersion = Record.SCHEMA_VERSION,
			expeditionId = config.describe(package).id,
			runId = event.runId,
			revision = 1,
			startedAtSec = nowSec,
			lastClockSec = nowSec,
			status = "active",
			phaseIndex = 1,
			checkpointId = nil,
			attempt = 1,
			leaderId = event.leaderId,
			members = members,
			receipts = { [event.eventId] = Record.fingerprint(event) },
		}, false, nil)
	end

	local function completePhase(package: P, state: RunState, phaseId: string): string?
		local phase = config.describe(package).phases[state.phaseIndex]
		if phase.id ~= phaseId then
			return Reason.phaseConflict
		elseif phase.kind == "boss" then
			state.status = "completed"
			return nil
		elseif phase.kind == "checkpoint" then
			state.checkpointId = phase.contentId
		end
		state.phaseIndex += 1
		return nil
	end

	local function replace(package: P, state: RunState, event: Command, nowSec: number): string?
		if not config.replacementAllowed(package, state) then
			return "replacement_checkpoint_required"
		end
		local index = memberIndex(state, event.memberId)
		local since = if index ~= nil then state.members[index].disconnectedAtSec else nil
		if index == nil or since == nil or nowSec <= since + config.describe(package).recoveryWindowSec then
			return "replacement_seat_reserved"
		elseif memberIndex(state, event.replacementId) ~= nil then
			return "duplicate_member"
		end
		state.members[index] = connected(event.replacementId)
		table.sort(state.members, function(left: Member, right: Member): boolean
			return left.id < right.id
		end)
		return nil
	end

	local function reconnect(package: P, state: RunState, index: number?, nowSec: number): string?
		if index == nil then
			return Reason.unknownMember
		end
		local member = state.members[index]
		if member.connected then
			return Reason.alreadyConnected
		elseif member.departed then
			return Reason.memberDeparted
		end
		local since = member.disconnectedAtSec
		if since == nil or nowSec > since + config.describe(package).recoveryWindowSec then
			return Reason.recoveryWindowExpired
		end
		state.members[index] = connected(member.id)
		return nil
	end

	local function applyEvent(package: P, state: RunState, event: Command, nowSec: number): string?
		local kind = event.kind
		if kind == "start" then
			return Reason.runAlreadyStarted
		elseif kind == "replace" then
			return replace(package, state, event, nowSec)
		elseif kind ~= "reconnect" and state.status ~= "active" then
			return Reason.runNotActive
		elseif kind == "complete_phase" then
			return completePhase(package, state, event.phaseId)
		elseif kind == "wipe" then
			if not Read.sameStrings(event.memberIds, connectedMemberIds(state)) then
				return Reason.wipeRosterMismatch
			end
			state.attempt += 1
			state.phaseIndex = config.wipePhase(package, state)
			return nil
		end
		local index = memberIndex(state, event.memberId)
		if kind == "reconnect" then
			return reconnect(package, state, index, nowSec)
		elseif kind == "leader_departure" and event.memberId ~= state.leaderId then
			return Reason.leaderMismatch
		elseif index == nil then
			return Reason.unknownMember
		elseif kind == "leader_departure" then
			return leaderLeaves(state, index, nowSec)
		elseif event.memberId == state.leaderId then
			return Reason.leaderDepartureRequired
		elseif kind == "disconnect" and not state.members[index].connected then
			return Reason.alreadyDisconnected
		elseif kind == "depart" and state.members[index].departed then
			return Reason.memberDeparted
		end
		leave(state, index, kind == "depart", nowSec)
		return nil
	end

	local function recoveryFor(package: P, state: RunState, event: Command): Recovery?
		local kind = RECOVERIES[event.kind]
		if kind == nil then
			return nil
		end
		return {
			kind = kind,
			returnAnchorId = if state.status == "completed"
				then config.describe(package).returnId
				else state.checkpointId or config.describe(package).entryId,
			memberIds = if kind == "reconnect" then { event.memberId } else connectedMemberIds(state),
		}
	end

	local function transition(
		packageValue: unknown,
		previousStateValue: unknown,
		eventValue: unknown,
		nowSecValue: unknown
	): TransitionResult
		local package = config.readPackage(packageValue)
		if package == nil then
			return rejected(nil, Reason.invalidPackage)
		end
		local event = Record.event(eventValue, config.maxMembers)
		if event == nil then
			return rejected(nil, Reason.invalidEvent)
		end
		local nowSec = Record.instant(nowSecValue, 0, math.huge)
		if nowSec == nil then
			return rejected(nil, Reason.invalidClock)
		elseif previousStateValue == nil then
			return if event.kind == "start"
				then startRun(package, event, nowSec)
				else rejected(nil, Reason.missingState)
		end
		local previous = readState(previousStateValue, package)
		if previous == nil then
			return rejected(nil, Reason.invalidState)
		elseif nowSec < previous.lastClockSec then
			return rejected(previous, Reason.invalidClock)
		end
		local fingerprint = Record.fingerprint(event)
		local priorReceipt = previous.receipts[event.eventId]
		if priorReceipt ~= nil then
			return if priorReceipt ~= fingerprint
				then rejected(previous, Reason.receiptConflict)
				else applied(previous, true, nil)
		elseif event.kind ~= "start" and event.expectedRevision ~= previous.revision then
			return rejected(previous, Reason.revisionConflict)
		end
		local policyDriven = event.kind == "wipe" or event.kind == "replace"
		local state = if policyDriven then assert(Record.state(previous)) else table.clone(previous)
		state.members = table.clone(state.members)
		local reason = applyEvent(package, state, event, nowSec)
		if reason ~= nil then
			return rejected(if policyDriven then state else previous, reason)
		end
		local recovery = recoveryFor(package, state, event)
		state.lastClockSec = nowSec
		state.revision += 1
		state.receipts = table.clone(state.receipts)
		state.receipts[event.eventId] = fingerprint
		table.freeze(state.receipts)
		return applied(if policyDriven then state else admit(state), false, recovery)
	end

	return Value.freezeDeep({
		transition = transition,
		projectRunState = function(packageValue: unknown, stateValue: unknown): RunState?
			local package = config.readPackage(packageValue)
			return if package == nil then nil else readState(stateValue, package)
		end,
		Reason = Reason,
	})
end
