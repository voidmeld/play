--!strict
--!native
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Package = {
	id: string,
	entryId: string,
	returnId: string,
	recoveryWindowSec: number,
	group: { minPlayers: number, maxPlayers: number },
	phases: { { id: string, kind: string, contentId: string } },
}
export type RunStatus = "active" | "completed"
export type Member = {
	id: string,
	connected: boolean,
	disconnectedAtSec: number?,
	departed: boolean,
}

export type RunState = {
	schemaVersion: number,
	expeditionId: string,
	runId: string,
	revision: number,
	startedAtSec: number,
	lastClockSec: number,
	status: RunStatus,
	phaseIndex: number,
	checkpointId: string?,
	attempt: number,
	leaderId: string,
	members: { Member },
	receipts: { [string]: string },
}

export type StartEvent = {
	kind: "start",
	eventId: string,
	runId: string,
	leaderId: string,
	memberIds: { string },
}

export type CompletePhaseEvent = {
	kind: "complete_phase",
	eventId: string,
	expectedRevision: number,
	phaseId: string,
}

export type MemberEvent = {
	kind: "disconnect" | "reconnect" | "leader_departure" | "depart" | "replace",
	replacementId: string?,
	eventId: string,
	expectedRevision: number,
	memberId: string,
}

export type WipeEvent = {
	kind: "wipe",
	eventId: string,
	expectedRevision: number,
	memberIds: { string },
}

export type Event = StartEvent | CompletePhaseEvent | MemberEvent | WipeEvent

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
local SCHEMA_VERSION = 1
local MEMBER_EVENT_FIELDS = Fields.set("kind", "eventId", "expectedRevision", "memberId")
local EVENT_FIELDS: { [string]: { [string]: boolean } } = {
	start = Fields.set("kind", "eventId", "runId", "leaderId", "memberIds"),
	complete_phase = Fields.set("kind", "eventId", "expectedRevision", "phaseId"),
	wipe = Fields.set("kind", "eventId", "expectedRevision", "memberIds"),
	replace = Fields.set("kind", "eventId", "expectedRevision", "memberId", "replacementId"),
	disconnect = MEMBER_EVENT_FIELDS,
	reconnect = MEMBER_EVENT_FIELDS,
	leader_departure = MEMBER_EVENT_FIELDS,
	depart = MEMBER_EVENT_FIELDS,
}
local MEMBER_KINDS: { [string]: "disconnect" | "reconnect" | "leader_departure" | "depart" | "replace" } = {
	disconnect = "disconnect",
	reconnect = "reconnect",
	leader_departure = "leader_departure",
	depart = "depart",
	replace = "replace",
}
local STATUSES: { [string]: RunStatus } = { active = "active", completed = "completed" }
local need, check = Read.need, Read.check

local function text(value: unknown): string?
	return Value.opaque(value, math.huge)
end

local function instant(value: unknown, low: number, high: number): number?
	local at = Read.finite(value)
	return if at ~= nil and at >= low and at <= high then at else nil
end

local function memberIdsOf(value: unknown): { string }
	local ids = need(Read.sortedUniqueStrings(value, math.huge, math.huge, false))
	check(#ids >= 1)
	return ids
end

local function readEvent(value: unknown, maxMembers: number): Event?
	local source = Value.raw(value)
	local fields = if source ~= nil then Read.lookup(EVENT_FIELDS, source.kind) else nil
	if fields == nil then
		return nil
	end
	return Read.from(Value.record(source, fields), function(event): Event
		local eventId = need(text(event.eventId))
		if event.kind == "start" then
			local runId, leader = need(text(event.runId)), need(text(event.leaderId))
			local members = memberIdsOf(event.memberIds)
			check(not (#members > maxMembers) and table.find(members, leader) ~= nil)
			return {
				kind = "start",
				eventId = eventId,
				runId = runId,
				leaderId = leader,
				memberIds = members,
			}
		end
		local revision = need(Value.whole(event.expectedRevision, 0, math.huge))
		if event.kind == "complete_phase" then
			return {
				kind = "complete_phase",
				eventId = eventId,
				expectedRevision = revision,
				phaseId = need(text(event.phaseId)),
			}
		elseif event.kind == "wipe" then
			return {
				kind = "wipe",
				eventId = eventId,
				expectedRevision = revision,
				memberIds = memberIdsOf(event.memberIds),
			}
		end
		local kind = need(Read.lookup(MEMBER_KINDS, event.kind))
		return {
			kind = kind,
			eventId = eventId,
			expectedRevision = revision,
			memberId = need(text(event.memberId)),
			replacementId = if kind == "replace" then need(text(event.replacementId)) else nil,
		}
	end)
end

local function eventFingerprint(event: Event): string
	if event.kind == "complete_phase" then
		return Receipts.fingerprint(event.kind, event.phaseId)
	elseif event.kind == "start" or event.kind == "wipe" then
		local parts = {
			if event.kind == "start"
				then Receipts.fingerprint(event.kind, event.runId, event.leaderId)
				else Receipts.segment(event.kind),
			Receipts.segment(#event.memberIds),
		}
		for _, memberId in event.memberIds do
			table.insert(parts, Receipts.segment(memberId))
		end
		return table.concat(parts)
	elseif event.kind == "replace" then
		return Receipts.fingerprint(event.kind, event.memberId, event.replacementId)
	end
	return Receipts.fingerprint(event.kind, event.memberId)
end

local function rejected(state: RunState?, reason: string): TransitionRejected
	return Value.freezeDeep({ ok = false, state = state, reason = reason })
end

local function applied(state: RunState, replayed: boolean, recovery: Recovery?): TransitionApplied
	return Value.freezeDeep({ ok = true, state = state, replayed = replayed, recovery = recovery })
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

local function memberIndex(state: RunState, memberId: string?): number?
	return Read.indexOf(state.members, function(member: Member): boolean
		return member.id == memberId
	end)
end

local function leave(member: Member, departed: boolean, nowSec: number)
	if member.connected then
		member.disconnectedAtSec = nowSec
	end
	member.connected, member.departed = false, departed
end

local System = {}
function System.run<P>(config: Config<P>): Core
	local RUN_FIELDS: { [string]: boolean } = Fields.set(
		"schemaVersion",
		"expeditionId",
		"runId",
		"revision",
		"startedAtSec",
		"lastClockSec",
		"status",
		"phaseIndex",
		"checkpointId",
		"attempt",
		"leaderId",
		"members",
		"receipts"
	)
	local MEMBER_FIELDS: { [string]: boolean } = Fields.set("id", "connected", "disconnectedAtSec", "departed")
	local Reason: { [string]: string } = {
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
	}

	local function copyRunState(value: unknown, package: P): RunState?
		return Read.from(Value.record(value, RUN_FIELDS, false, false), function(source): RunState
			local description = config.describe(package)
			check(source.schemaVersion == SCHEMA_VERSION and source.expeditionId == description.id)
			local runId, revision = need(text(source.runId)), need(Value.whole(source.revision, 1, math.huge))
			local started = need(instant(source.startedAtSec, 0, math.huge))
			local clock = need(instant(source.lastClockSec, started, math.huge))
			local status = need(Read.lookup(STATUSES, source.status))
			local phase = need(Value.whole(source.phaseIndex, 1, math.huge))
			check(not (phase > #description.phases))
			local checkpoint = Read.optional(source.checkpointId, Shape.string)
			local attempt, leader = need(Value.whole(source.attempt, 1, math.huge)), need(text(source.leaderId))
			local rows = need(Value.dense(source.members, description.group.maxPlayers, false))
			check(not (#rows < description.group.minPlayers))
			local members: { Member } = {}
			local priorId, leaderConnected = "", false
			for index, raw in rows do
				local row = need(Value.record(raw, MEMBER_FIELDS, false, false))
				local id, connected, departed =
					need(text(row.id)), need(Shape.boolean(row.connected)), need(Shape.boolean(row.departed))
				check(id > priorId and not (connected and (departed or row.disconnectedAtSec ~= nil)))
				priorId = id
				leaderConnected = leaderConnected or connected and id == leader
				members[index] = {
					id = id,
					connected = connected,
					departed = departed,
					disconnectedAtSec = if connected then nil else need(instant(row.disconnectedAtSec, started, clock)),
				}
			end
			local receipts = need(Read.mapOf(Value.raw(source.receipts), revision, text, text))
			check(leaderConnected and Read.count(receipts) == revision)
			local state: RunState = {
				schemaVersion = SCHEMA_VERSION,
				expeditionId = description.id,
				runId = runId,
				revision = revision,
				startedAtSec = started,
				lastClockSec = clock,
				status = status,
				phaseIndex = phase,
				checkpointId = checkpoint,
				attempt = attempt,
				leaderId = leader,
				members = members,
				receipts = receipts,
			}
			check(config.validCheckpoint(package, state))
			return state
		end)
	end

	local function recoveryAnchor(package: P, state: RunState): string
		if state.status == "completed" then
			return config.describe(package).returnId
		end
		return state.checkpointId or config.describe(package).entryId
	end

	local function startRun(package: P, event: StartEvent, nowSec: number): TransitionResult
		if #event.memberIds < config.describe(package).group.minPlayers then
			return rejected(nil, "group_too_small")
		end
		local members: { Member } = {}
		for index, memberId in event.memberIds do
			members[index] = { id = memberId, connected = true, disconnectedAtSec = nil, departed = false }
		end
		return applied({
			schemaVersion = SCHEMA_VERSION,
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
			receipts = { [event.eventId] = eventFingerprint(event) },
		}, false, nil)
	end

	local function applyCompletePhase(package: P, state: RunState, event: CompletePhaseEvent): string?
		local phase = config.describe(package).phases[state.phaseIndex]
		if phase.id ~= event.phaseId then
			return Reason.phaseConflict
		end
		if phase.kind == "boss" then
			state.status = "completed"
			return nil
		end
		if phase.kind == "checkpoint" then
			state.checkpointId = phase.contentId
		end
		state.phaseIndex += 1
		return nil
	end

	local function applyReplace(package: P, state: RunState, event: MemberEvent, nowSec: number): string?
		if not config.replacementAllowed(package, state) then
			return "replacement_checkpoint_required"
		end
		local index = memberIndex(state, event.memberId)
		local prior = if index ~= nil then state.members[index] else nil
		if
			index == nil
			or prior == nil
			or prior.connected
			or prior.disconnectedAtSec == nil
			or nowSec <= prior.disconnectedAtSec + config.describe(package).recoveryWindowSec
		then
			return "replacement_seat_reserved"
		end
		if memberIndex(state, event.replacementId) ~= nil then
			return "duplicate_member"
		end
		state.members[index] = { id = assert(event.replacementId), connected = true, departed = false }
		table.sort(state.members, function(left: Member, right: Member): boolean
			return left.id < right.id
		end)
		return nil
	end

	local function applyReconnect(package: P, member: Member?, nowSec: number): string?
		if member == nil then
			return Reason.unknownMember
		elseif member.connected then
			return Reason.alreadyConnected
		elseif member.departed then
			return Reason.memberDeparted
		end
		local since = member.disconnectedAtSec
		if since == nil or nowSec > since + config.describe(package).recoveryWindowSec then
			return Reason.recoveryWindowExpired
		end
		member.connected, member.disconnectedAtSec = true, nil
		return nil
	end

	local function applyLeaderDeparture(state: RunState, member: Member?, nowSec: number): string?
		if member == nil or not member.connected then
			return Reason.unknownMember
		end
		for _, successor in state.members do
			if successor ~= member and successor.connected then
				leave(member, true, nowSec)
				state.leaderId = successor.id
				return nil
			end
		end
		return Reason.noConnectedSuccessor
	end

	local function applyWipe(package: P, state: RunState, event: WipeEvent): string?
		if not Read.sameStrings(event.memberIds, connectedMemberIds(state)) then
			return Reason.wipeRosterMismatch
		end
		state.attempt += 1
		state.phaseIndex = config.wipePhase(package, state)
		return nil
	end

	local function applyEvent(package: P, state: RunState, event: Event, nowSec: number): string?
		if event.kind == "start" then
			return Reason.runAlreadyStarted
		elseif event.kind == "replace" then
			return applyReplace(package, state, event, nowSec)
		elseif event.kind ~= "reconnect" and state.status ~= "active" then
			return Reason.runNotActive
		elseif event.kind == "complete_phase" then
			return applyCompletePhase(package, state, event)
		elseif event.kind == "wipe" then
			return applyWipe(package, state, event)
		end
		local index = memberIndex(state, event.memberId)
		local member = if index ~= nil then state.members[index] else nil
		if event.kind == "reconnect" then
			return applyReconnect(package, member, nowSec)
		elseif event.kind == "leader_departure" then
			return if event.memberId ~= state.leaderId
				then Reason.leaderMismatch
				else applyLeaderDeparture(state, member, nowSec)
		elseif member == nil then
			return Reason.unknownMember
		elseif event.memberId == state.leaderId then
			return Reason.leaderDepartureRequired
		elseif event.kind == "disconnect" and not member.connected then
			return Reason.alreadyDisconnected
		elseif event.kind == "depart" and member.departed then
			return Reason.memberDeparted
		end
		leave(member, event.kind == "depart", nowSec)
		return nil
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
		local event = readEvent(eventValue, config.maxMembers)
		if event == nil then
			return rejected(nil, Reason.invalidEvent)
		end
		local nowSec = instant(nowSecValue, 0, math.huge)
		if nowSec == nil then
			return rejected(nil, Reason.invalidClock)
		end
		if previousStateValue == nil then
			return if event.kind == "start"
				then startRun(package, event, nowSec)
				else rejected(nil, Reason.missingState)
		end

		local state = copyRunState(previousStateValue, package)
		if state == nil then
			return rejected(nil, Reason.invalidState)
		end
		if nowSec < state.lastClockSec then
			return rejected(state, Reason.invalidClock)
		end
		local fingerprint = eventFingerprint(event)
		local priorReceipt = state.receipts[event.eventId]
		if priorReceipt ~= nil then
			return if priorReceipt ~= fingerprint
				then rejected(state, Reason.receiptConflict)
				else applied(state, true, nil)
		end
		if event.kind ~= "start" and event.expectedRevision ~= state.revision then
			return rejected(state, Reason.revisionConflict)
		end
		local reason = applyEvent(package, state, event, nowSec)
		if reason ~= nil then
			return rejected(state, reason)
		end
		local recovery: Recovery? = nil
		if event.kind == "reconnect" or event.kind == "leader_departure" or event.kind == "wipe" then
			recovery = {
				kind = event.kind,
				returnAnchorId = recoveryAnchor(package, state),
				memberIds = if event.kind == "reconnect" then { event.memberId } else connectedMemberIds(state),
			}
		end
		state.lastClockSec = nowSec
		state.revision += 1
		state.receipts[event.eventId] = fingerprint
		return applied(state, false, recovery)
	end

	local function projectRunState(packageValue: unknown, stateValue: unknown): RunState?
		local package = config.readPackage(packageValue)
		local state = if package == nil then nil else copyRunState(stateValue, package)
		return if state == nil then nil else Value.freezeDeep(state)
	end
	local core: Core = { transition = transition, projectRunState = projectRunState, Reason = Reason }
	return Value.freezeDeep(core)
end
export type Tracker = {
	runId: string,
	attempt: number,
	phaseIndex: number,
	waveIndex: number,
	addsSpawned: boolean,
	spawned: { [string]: string },
	defeated: { [string]: boolean },
	pending: { [string]: boolean },
	calledSequences: { [string]: number },
}

export type WaveReading = {
	read hp: number,
	read maxHp: number,
	read resolvedAbilitySequence: number?,
	read resolvedReinforcementCount: number?,
}
type Readings = { read [string]: WaveReading? }
type Horizontal = { read x: number, read z: number }
export type WaveRoom = {
	read kind: string,
	read position: Horizontal,
	read waves: { read [number]: { read [number]: { read placementId: string } } },
	read adds: { read atHealthFraction: number }?,
}
export type WaveConfig<I, R, S> = {
	room: (I, number) -> R?,
	describe: (R) -> WaveRoom,
	wave: (R, Tracker, number) -> { S },
	adds: (R, Tracker) -> { S },
	call: (R, Tracker, string, number, number) -> S?,
	ids: (S) -> (string, string),
	isCall: (string) -> boolean,
	isCallerSpawn: (string, string) -> boolean,
	perCast: number,
	liveCap: number,
	checkpointRadius: number,
}
export type Decision =
	{ kind: "wait" }
	| { kind: "spawn_wave", waveIndex: number }
	| { kind: "spawn_adds" }
	| { kind: "room_cleared" }

local function copyTracker(tracker: Tracker): Tracker
	local copy = table.clone(tracker)
	copy.spawned, copy.defeated = table.clone(tracker.spawned), table.clone(tracker.defeated)
	copy.pending, copy.calledSequences = table.clone(tracker.pending), table.clone(tracker.calledSequences)
	return copy
end

function System.newTracker(runId: string, attempt: number, phaseIndex: number): Tracker
	return Value.freezeDeep({
		runId = runId,
		attempt = attempt,
		phaseIndex = phaseIndex,
		waveIndex = 0,
		addsSpawned = false,
		spawned = {},
		defeated = {},
		pending = {},
		calledSequences = {},
	})
end

local function decide(room: WaveRoom, tracker: Tracker, readings: Readings): Decision
	if room.kind == "boss" then
		local bossPlacementId = room.waves[1][1].placementId
		if tracker.defeated[bossPlacementId] then
			return { kind = "room_cleared" }
		end
		local reading = readings[bossPlacementId]
		if
			not tracker.addsSpawned
			and reading ~= nil
			and reading.maxHp > 0
			and reading.hp / reading.maxHp <= assert(room.adds).atHealthFraction
		then
			return { kind = "spawn_adds" }
		end
		return { kind = "wait" }
	end
	for placementId in tracker.pending do
		if not tracker.defeated[placementId] then
			return { kind = "wait" }
		end
	end
	if tracker.waveIndex < #room.waves then
		return { kind = "spawn_wave", waveIndex = tracker.waveIndex + 1 }
	end
	return { kind = "room_cleared" }
end

function System.encounters<I, R, S>(config: WaveConfig<I, R, S>)
	local encounters = {}

	local function describe(integration: I, index: number): WaveRoom?
		local room = config.room(integration, index)
		return if room ~= nil then config.describe(room) else nil
	end

	local function trackSpawn(tracker: Tracker, spawn: S, pending: boolean)
		local placementId, instanceId = config.ids(spawn)
		tracker.spawned[placementId] = instanceId
		if pending then
			tracker.pending[placementId] = true
		end
	end

	local function trackSpawns(tracker: Tracker, spawns: { S }, pending: boolean): (Tracker, { S })
		for _, spawn in spawns do
			trackSpawn(tracker, spawn, pending)
		end
		return Value.freezeDeep(tracker), spawns
	end

	function encounters.waveSpawns(integration: I, tracker: Tracker, index: number): (Tracker, { S })
		local room = config.room(integration, tracker.phaseIndex)
		if room == nil then
			return tracker, {}
		end
		local spawns = config.wave(room, tracker, index)
		local updated = copyTracker(tracker)
		updated.waveIndex, updated.pending = index, {}
		return trackSpawns(updated, spawns, true)
	end

	function encounters.addSpawns(integration: I, tracker: Tracker): (Tracker, { S })
		local room = config.room(integration, tracker.phaseIndex)
		if room == nil or config.describe(room).adds == nil or tracker.addsSpawned then
			return tracker, {}
		end
		local spawns = config.adds(room, tracker)
		local updated = copyTracker(tracker)
		updated.addsSpawned = true
		return trackSpawns(updated, spawns, false)
	end

	function encounters.calledSpawns(integration: I, tracker: Tracker, readings: Readings): (Tracker, { S })
		local room = config.room(integration, tracker.phaseIndex)
		local updated = copyTracker(tracker)
		local spawns: { S } = {}
		for caller, mob in readings do
			if mob == nil or not (mob.hp > 0) then
				continue
			end
			local sequence, count = mob.resolvedAbilitySequence, mob.resolvedReinforcementCount
			if sequence == nil or count == nil or not (sequence > (tracker.calledSequences[caller] or 0)) then
				continue
			end
			updated.calledSequences[caller] = sequence
			local living, callerLiving = 0, 0
			for id in tracker.spawned do
				local other = readings[id]
				if other ~= nil and other.hp > 0 then
					if config.isCall(id) then
						living += 1
					end
					if config.isCallerSpawn(id, caller) then
						callerLiving += 1
					end
				end
			end
			for index = 1, math.min(count, config.perCast, config.liveCap - living, count - callerLiving) do
				local spawn = config.call(assert(room), tracker, caller, sequence, index)
				if spawn ~= nil then
					table.insert(spawns, spawn)
					trackSpawn(updated, spawn, true)
				end
			end
		end
		return Value.freezeDeep(updated), spawns
	end

	function encounters.observe(integration: I, tracker: Tracker, readings: Readings): (Tracker, Decision)
		local room = describe(integration, tracker.phaseIndex)
		if room == nil or (room.kind ~= "encounter" and room.kind ~= "boss") or tracker.waveIndex == 0 then
			return tracker, { kind = "wait" }
		end
		local updated = copyTracker(tracker)
		for id in updated.spawned do
			local mob = readings[id]
			if mob ~= nil and mob.hp <= 0 then
				updated.defeated[id] = true
			end
		end
		return Value.freezeDeep(updated), decide(room, updated, readings)
	end

	function encounters.reachedCheckpoint(
		integration: I,
		index: number,
		positions: { read [number]: Horizontal }
	): boolean
		local room = describe(integration, index)
		if room == nil or room.kind ~= "checkpoint" then
			return false
		end
		for _, position in positions do
			local dx, dz = position.x - room.position.x, position.z - room.position.z
			if math.sqrt(dx * dx + dz * dz) <= config.checkpointRadius then
				return true
			end
		end
		return false
	end

	function encounters.enterRoom(integration: I, runId: string, attempt: number, index: number): (Tracker, { S })
		local tracker = System.newTracker(runId, attempt, index)
		local room = assert(describe(integration, index))
		if room.kind == "encounter" or room.kind == "boss" then
			return encounters.waveSpawns(integration, tracker, 1)
		end
		return tracker, {}
	end

	function encounters.advance(
		integration: I,
		tracker: Tracker,
		readMob: (string) -> WaveReading?,
		positions: (string) -> { read [number]: Horizontal },
		spawn: ({ S }) -> (),
		track: (Tracker) -> ()
	): boolean
		local room = assert(describe(integration, tracker.phaseIndex))
		if room.kind == "checkpoint" then
			return encounters.reachedCheckpoint(integration, tracker.phaseIndex, positions(tracker.runId))
		end
		local readings: { [string]: WaveReading? } = {}
		for placementId, instanceId in tracker.spawned do
			readings[placementId] = readMob(instanceId)
		end
		local withCalls, called = encounters.calledSpawns(integration, tracker, readings)
		spawn(called)
		local observed, decision = encounters.observe(integration, withCalls, readings)
		track(observed)
		if decision.kind == "spawn_wave" then
			local nextTracker, wave = encounters.waveSpawns(integration, observed, decision.waveIndex)
			track(nextTracker)
			spawn(wave)
		elseif decision.kind == "spawn_adds" then
			local nextTracker, adds = encounters.addSpawns(integration, observed)
			track(nextTracker)
			spawn(adds)
		end
		return decision.kind == "room_cleared"
	end

	return table.freeze(encounters)
end

type Point = { x: number, y: number?, z: number }
export type Health = { hp: number, maxHp: number }
export type Reinforcement = { hp: number, resolvedAbilitySequence: number?, resolvedReinforcementCount: number? }
export type Repopulation = { dueAt: number?, phase: string?, warnedAt: number? }
export type Retreat = { position: Point, radius: number }
export type CycleConfig = {
	warningSeconds: number,
	perCast: number,
	liveCap: number,
	pocketRadius: number,
	heightTolerance: number,
}

local function within(position: Point, center: Point, radius: number): boolean
	local dx, dz = position.x - center.x, position.z - center.z
	return dx * dx + dz * dz <= radius * radius
end

function System.sharedCycle(config: CycleConfig)
	local cycle = {}
	function cycle.respawnAt(defeatedAt: number, isBoss: boolean, bossSeconds: number, trashSeconds: number): number
		return defeatedAt + (if isBoss then bossSeconds else trashSeconds)
	end

	function cycle.callDue(alreadyCalled: boolean, mob: Health?, fraction: number): boolean
		return not alreadyCalled and mob ~= nil and mob.hp > 0 and mob.maxHp > 0 and mob.hp / mob.maxHp <= fraction
	end

	function cycle.rollCount(sequence: number, mob: Reinforcement, living: number, liveCap: number?): (number, number)
		local latest, count = mob.resolvedAbilitySequence, mob.resolvedReinforcementCount
		if mob.hp <= 0 or latest == nil or count == nil or latest <= sequence then
			return 0, sequence
		end
		return math.max(
			0,
			math.min(count, config.perCast, math.min(liveCap or config.liveCap, config.liveCap) - living)
		),
			latest
	end

	function cycle.repopulation<T>(
		row: T & Repopulation,
		now: number,
		occupied: boolean,
		delayCap: number?
	): (T & Repopulation, boolean)
		local nextRow = table.clone(row)
		local dueAt = row.dueAt
		if dueAt == nil then
			nextRow.phase = "active"
			return nextRow, false
		end
		if occupied and delayCap ~= nil and now >= dueAt + delayCap then
			occupied = false
		end
		if occupied or now < dueAt - config.warningSeconds then
			nextRow.phase = "returning"
			nextRow.warnedAt = nil
			return nextRow, false
		end
		nextRow.phase = "warned"
		local warnedAt: number = row.warnedAt or now
		nextRow.warnedAt = warnedAt
		if now >= dueAt and now - warnedAt >= config.warningSeconds then
			nextRow.phase = "active"
			return nextRow, true
		end
		return nextRow, false
	end

	function cycle.occupiedRetreat(placement: { position: Point }, room: Retreat?, positions: { Point }): boolean
		for _, position in positions do
			if math.abs((position.y or 0) - (placement.position.y or 0)) > config.heightTolerance then
				continue
			end
			if
				within(position, placement.position, config.pocketRadius)
				or room ~= nil and within(position, room.position, room.radius)
			then
				return true
			end
		end
		return false
	end

	function cycle.presenceActive(lastActiveAt: number, now: number, idleSeconds: number): boolean
		return now - lastActiveAt <= idleSeconds
	end

	function cycle.moved(from: Point, to: Point, studs: number): boolean
		local dx, dy, dz = to.x - from.x, (to.y or 0) - (from.y or 0), to.z - from.z
		return dx * dx + dy * dy + dz * dz >= studs * studs
	end

	return table.freeze(cycle)
end

return table.freeze(System)
