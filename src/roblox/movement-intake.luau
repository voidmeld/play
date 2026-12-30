--!strict
--!native

local Links = require("./internal/movement-links")
local Rules = require("./internal/movement-rules")
local Value = require("../kernel/value")

local MovementIntake = {}

export type Point = Rules.Point
export type State = {
	hp: number,
	facing: Point?,
	movement: Point?,
	movementEpoch: number?,
	movementSequence: number?,
}
export type Observation = Rules.Observation
export type Normalized = Rules.Normalized
export type Ack = { epoch: number, sequence: number, intent: Point, acceptedCount: number }
export type Dependencies<P, B> = {
	clock: () -> number,
	registerClose: (() -> ()) -> () -> (),
	remote: {
		connect: ((boolean, P, unknown) -> ()) -> () -> (),
		acknowledge: (P, Ack) -> (),
	},
	step: { connect: (() -> ()) -> () -> () },
	players: {
		validatePlayer: (P) -> boolean,
		isPresent: (P) -> boolean,
		identity: (P) -> number,
		currentBody: (P) -> B?,
	},
	normalize: (unknown) -> Normalized?,
	control: {
		apply: (B, Point, Point?) -> boolean,
		restore: (B, number, number) -> boolean,
	},
	snapshot: {
		state: (P) -> State?,
		reset: (P, number) -> (),
		move: (P, Point, boolean, number, number) -> boolean,
		observe: (B) -> Observation?,
		setPlayerSnapshot: (P, number, number, number, boolean?) -> boolean,
		travelRevision: (B) -> number,
	},
	mark: (string, string?) -> (),
}

export type StopResult = { read phase: string }
export type Started<P> = {
	read phase: "movement_authority_started",
	read admitPlayer: (P) -> boolean,
	read removePlayer: (P) -> boolean,
	read stop: () -> StopResult,
	read dispose: () -> StopResult,
}
export type Refused = { read phase: "movement_authority_refused", read reason: string }
type Entry<P, B> = {
	player: P,
	userId: number,
	body: B,
	epoch: number,
	sequence: number,
	acceptedCount: number,
	acknowledgedSequence: number,
	stopSequence: number?,
	invalidObservations: number,
	intent: Point,
	inert: boolean,
	measured: Rules.Measured?,
	travelRevision: number?,
}

local MAX_INVALID_OBSERVATIONS = 3

local finite = Value.finite
local positiveWhole, validIntent, unitFacing = Rules.positiveWhole, Rules.validIntent, Rules.unitFacing
local observationFault = Rules.observationFault

local function refusal(reason: string): Refused
	local result: Refused = { phase = "movement_authority_refused", reason = reason }
	return table.freeze(result)
end

local function moving(intent: Point): boolean
	return intent.x ~= 0 or intent.z ~= 0
end

function MovementIntake.start<P, B>(dependencies: Dependencies<P, B>): Started<P> | Refused
	local clock, registerClose, normalize = dependencies.clock, dependencies.registerClose, dependencies.normalize
	local remote, players, control = dependencies.remote, dependencies.players, dependencies.control
	local connectRemote, acknowledge, connectStep = remote.connect, remote.acknowledge, dependencies.step.connect
	local validatePlayer, isPresent = players.validatePlayer, players.isPresent
	local identity, currentBody = players.identity, players.currentBody
	local apply, restore, snapshot = control.apply, control.restore, dependencies.snapshot
	local readState, reset, move, observe = snapshot.state, snapshot.reset, snapshot.move, snapshot.observe
	local setPlayerSnapshot, travelRevisionOf = snapshot.setPlayerSnapshot, snapshot.travelRevision
	local mark = Links.marker(dependencies.mark)
	local entries: { [P]: Entry<P, B> } = {}
	local users: { [number]: Entry<P, B> } = {}
	local spare: { Entry<P, B> }? = nil
	local stopped = false
	local stoppedResult: StopResult? = nil
	local stop: (() -> StopResult)? = nil

	local function present(player: P): boolean
		local validOk, valid = pcall(validatePlayer, player)
		local presentOk, visible = pcall(isPresent, player)
		return validOk and valid == true and presentOk and visible == true
	end

	local function presentBody(player: P, valid: boolean): B?
		local visible = isPresent(player)
		return if valid and visible == true then currentBody(player) else nil
	end

	local function current(entry: Entry<P, B>): boolean
		local player = entry.player
		if stopped or entries[player] ~= entry or users[entry.userId] ~= entry then
			return false
		end
		local validOk, valid = pcall(validatePlayer, player)
		local bodyOk, body = pcall(presentBody, player, validOk and valid == true)
		return bodyOk and body ~= nil and body == entry.body
	end

	local function movementState(entry: Entry<P, B>): (State?, Point?, number?)
		local state = readState(entry.player)
		if state == nil then
			return nil, nil, nil
		end
		local facing, epoch = state.facing, state.movementEpoch
		if facing == nil or epoch == nil or not unitFacing(facing) or not positiveWhole(epoch) then
			return nil, nil, nil
		end
		return state, facing, epoch
	end

	local function setIntent(entry: Entry<P, B>, x: number, z: number)
		local intent = entry.intent
		if intent.x ~= x or intent.z ~= z then
			entry.intent = { x = x, z = z }
		end
	end

	local function answer(entry: Entry<P, B>, sequence: number, intent: Point)
		entry.acceptedCount += 1
		pcall(acknowledge, entry.player, {
			epoch = entry.epoch,
			sequence = sequence,
			intent = intent,
			acceptedCount = entry.acceptedCount,
		})
	end

	local function zero(entry: Entry<P, B>): boolean
		local _, facing = movementState(entry)
		local appliedOk, applied = pcall(apply, entry.body, { x = 0, z = 0 }, facing)
		return appliedOk and applied == true
	end

	local function finalSnapshot(entry: Entry<P, B>): boolean
		local observedOk, observed = pcall(observe, entry.body)
		if not observedOk or observed == nil or observationFault(observed) ~= nil then
			return false
		end
		local writtenOk, written = pcall(setPlayerSnapshot, entry.player, observed.x, observed.z, observed.hp, nil)
		return writtenOk and written == true
	end

	local function revoke(entry: Entry<P, B>, reason: string?, detail: string?, skipSnapshot: boolean?): boolean
		if entries[entry.player] ~= entry then
			return false
		end
		if reason ~= nil then
			mark("movement_revoked_" .. reason, detail)
		end
		pcall(reset, entry.player, entry.epoch)
		entry.inert = true
		entries[entry.player] = nil
		if users[entry.userId] == entry then
			users[entry.userId] = nil
		end
		local zeroed = zero(entry)
		local snapshotted = if skipSnapshot then true else finalSnapshot(entry)
		return zeroed and snapshotted
	end

	local function admitPlayer(player: P): boolean
		if stopped or not present(player) or entries[player] ~= nil then
			return false
		end
		local identityOk, id = pcall(identity, player)
		local bodyOk, body = pcall(currentBody, player)
		if not identityOk or not positiveWhole(id) or users[id] ~= nil or not bodyOk or body == nil then
			return false
		end
		local state = readState(player)
		if state == nil or state.hp <= 0 or state.facing == nil or state.movementEpoch == nil then
			return false
		end
		local nextEpoch = state.movementEpoch
		if not validIntent(state.facing) or not unitFacing(state.facing) or not positiveWhole(nextEpoch) then
			return false
		end

		local entry: Entry<P, B> = {
			player = player,
			userId = id,
			body = body,
			epoch = nextEpoch,
			sequence = -1,
			acceptedCount = 0,
			acknowledgedSequence = 0,
			invalidObservations = 0,
			intent = { x = 0, z = 0 },
			inert = false,
		}
		entries[player] = entry
		users[id] = entry
		local problem = if not current(entry)
			then "admit_identity"
			elseif not zero(entry) then "admit_control_refused"
			else nil
		if problem == nil and not current(entry) then
			problem = "admit_identity_after_control"
		end
		if problem ~= nil then
			revoke(entry, problem)
			return false
		end
		local observedOk, observed = pcall(observe, entry.body)
		local timeOk, at = pcall(clock)
		local travelOk, travelRevision = pcall(travelRevisionOf, entry.body)
		if
			not observedOk
			or observed == nil
			or observationFault(observed) ~= nil
			or not timeOk
			or not finite(at)
			or not travelOk
			or not finite(travelRevision)
		then
			revoke(entry, "admit_observation_invalid", nil, true)
			return false
		end
		entry.measured = Rules.measured(observed.x, observed.z, at)
		entry.travelRevision = travelRevision
		return true
	end

	local function removePlayer(player: P): boolean
		local entry = entries[player]
		return entry ~= nil and revoke(entry, "player_removed", nil, entry.inert)
	end

	local function receive(allowed: boolean, player: P, raw: unknown)
		local entry = entries[player]
		if stopped or entry == nil then
			return
		end
		if not current(entry) then
			revoke(entry, "receive_identity")
			return
		end
		if entry.inert then
			return
		end
		local normalizedOk, normalized = pcall(normalize, raw)
		if
			not normalizedOk
			or normalized == nil
			or not Rules.validNormalized(normalized)
			or normalized.sequence <= entry.sequence
		then
			return
		end
		local nowOk, now = pcall(clock)
		if not nowOk or not finite(now) then
			return
		end
		local intent, sequence = normalized.intent, normalized.sequence
		local released = not moving(intent)
		if not (allowed == true or (allowed == false and released and moving(entry.intent))) or not current(entry) then
			return
		end
		local state, _, epoch = movementState(entry)
		if state == nil or epoch == nil or state.hp <= 0 then
			return
		end
		if epoch ~= entry.epoch then
			entry.epoch = epoch
			entry.sequence, entry.acceptedCount, entry.acknowledgedSequence = -1, 0, 0
			setIntent(entry, 0, 0)
		end
		if normalized.epoch ~= entry.epoch then
			if normalized.epoch ~= nil or released then
				answer(entry, sequence, { x = 0, z = 0 })
			end
			return
		end
		if released then
			entry.stopSequence = sequence
			setIntent(entry, 0, 0)
			zero(entry)
		end
		if not move(player, intent, normalized.strafe == true, entry.epoch, sequence) then
			revoke(entry, "movement_queue_refused")
			return
		end
		entry.sequence = sequence
	end

	local function stepUnobserved(entry: Entry<P, B>, reason: string)
		if reason == "body_dead" then
			entry.inert = true
			setIntent(entry, 0, 0)
			zero(entry)
			return
		end
		if string.sub(reason, 1, 6) == "shape:" then
			revoke(entry, "step_observation_invalid", reason)
			return
		end
		entry.invalidObservations += 1
		if entry.invalidObservations >= MAX_INVALID_OBSERVATIONS then
			local detail = ("%s after %d consecutive"):format(reason, entry.invalidObservations)
			revoke(entry, "step_observation_invalid", detail)
		else
			mark("movement_observation_skipped", reason)
		end
	end

	local function stepEntry(entry: Entry<P, B>)
		if not current(entry) then
			revoke(entry, "step_identity")
			return
		end
		local state, facing, epoch = movementState(entry)
		if state == nil or state.hp <= 0 then
			zero(entry)
			return
		end
		local accepted, sequence = state.movement, state.movementSequence
		if accepted == nil or sequence == nil or not validIntent(accepted) then
			revoke(entry, "movement_state_invalid")
			return
		end
		if epoch ~= entry.epoch or entry.stopSequence ~= nil and sequence < entry.stopSequence then
			setIntent(entry, 0, 0)
		else
			setIntent(entry, accepted.x, accepted.z)
			entry.stopSequence = nil
		end
		if epoch == entry.epoch and sequence > entry.acknowledgedSequence then
			entry.acknowledgedSequence = sequence
			answer(entry, sequence, { x = accepted.x, z = accepted.z })
			if moving(accepted) then
				mark("movement_server_accepted")
			end
		end
		if apply(entry.body, entry.intent, facing) ~= true then
			revoke(entry, "step_control_refused")
			return
		end
		if not current(entry) then
			revoke(entry, "step_identity_after_control")
			return
		end
		local observed = observe(entry.body)
		local fault = observationFault(observed)
		if fault ~= nil or observed == nil then
			stepUnobserved(entry, fault or "shape:nil")
			return
		end
		entry.invalidObservations = 0
		entry.inert = false
		local time, travelRevision = clock(), travelRevisionOf(entry.body)
		local last = entry.measured
		if last == nil or not finite(time) or time < last.at or not finite(travelRevision) then
			revoke(entry, "step_measurement_invalid", nil, true)
			return
		end
		local x, z, travelled = observed.x, observed.z, travelRevision ~= entry.travelRevision
		if not travelled then
			local displaced, distance = Rules.displaced(last, x, z, time)
			if displaced then
				local restoreOk, restored = pcall(restore, entry.body, last.windowX, last.windowZ)
				revoke(entry, "step_displacement", tostring(distance), not restoreOk or restored ~= true)
				return
			end
		end
		Rules.advance(last, x, z, time, travelled)
		entry.travelRevision = travelRevision
		if setPlayerSnapshot(entry.player, x, z, math.ceil(observed.hp), moving(entry.intent)) ~= true then
			revoke(entry, "step_snapshot_refused")
		elseif moving(entry.intent) then
			mark("movement_snapshot_enqueued")
		end
	end

	local function admitted(detached: { Entry<P, B> }): { Entry<P, B> }
		local count = 0
		for _, entry in entries do
			count += 1
			detached[count] = entry
		end
		return detached
	end

	local function step()
		if stopped then
			return
		end
		local batch = admitted(spare or {})
		spare = nil
		for _, entry in batch do
			if entries[entry.player] == entry then
				local ok, problem = pcall(stepEntry, entry)
				if not ok and entries[entry.player] == entry then
					revoke(entry, "step_error", tostring(problem))
				end
			end
		end
		table.clear(batch)
		spare = batch
	end

	local links = Links.open({
		Links.link("remote_connection_invalid", connectRemote, receive),
		Links.link("step_connection_invalid", connectStep, step),
		Links.link("close_registration_invalid", registerClose, function()
			if assert(stop)().phase ~= "movement_authority_stopped" then
				error("movement authority cleanup failed", 0)
			end
		end),
	})
	if type(links) == "string" then
		return refusal(links)
	end

	local function stopAll(): StopResult
		if stoppedResult ~= nil then
			return stoppedResult
		end
		stopped = true
		local clean = Links.release(links[1])
		clean = Links.release(links[2]) and clean
		for _, entry in admitted({}) do
			clean = revoke(entry, "authority_stopped", nil, entry.inert) and clean
		end
		clean = Links.release(links[3]) and clean
		local result: StopResult =
			table.freeze({ phase = if clean then "movement_authority_stopped" else "movement_authority_stop_failed" })
		stoppedResult = result
		return result
	end
	stop = stopAll

	local started: Started<P> = {
		phase = "movement_authority_started",
		admitPlayer = admitPlayer,
		removePlayer = removePlayer,
		stop = stopAll,
		dispose = stopAll,
	}
	return table.freeze(started)
end

return table.freeze(MovementIntake)
