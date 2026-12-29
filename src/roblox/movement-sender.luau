--!strict

export type Planar = { read x: number, read z: number }

export type Refused = { read phase: "movement_sender_refused", read reason: string }
export type Stopped = { read phase: "movement_sender_stopped" | "movement_sender_stop_failed" }
export type Started = {
	read phase: "movement_sender_started",
	read activate: (unknown) -> boolean,
	read revoke: (unknown) -> boolean,
	read sample: (unknown) -> boolean,
	read stop: () -> Stopped,
	read dispose: () -> Stopped,
}
export type StartResult = Started | Refused
export type Payload = { read intent: Planar, read sequence: number, read sentAt: number, read epoch: number? }
type Entry = {
	body: unknown,
	ledger: { [number]: Payload },
	pending: number,
	pendingIntentSequence: number?,
	held: Planar,
	lastSent: Planar?,
	lastSendTime: number,
	lastFiniteTime: number?,
	serverEpoch: number?,
	nonzeroSent: boolean,
	releaseSequences: { [number]: boolean },
	inert: boolean,
	revoking: boolean,
}

local MovementSender = {}
local Fields = require("../core/internal/fields")
local Read = require("../core/internal/read")
local Value = require("../kernel/value")
export type Connection = { read Disconnect: ((Connection) -> ())? }
export type Subscription = Connection | (() -> ())
export type Dependencies = {
	clock: () -> number,
	remote: { send: (Payload) -> boolean, connect: ((unknown) -> ()) -> Subscription },
	heartbeat: { connect: (() -> ()) -> Subscription },
	action: { connect: ((unknown) -> boolean) -> Subscription, setEnabled: (boolean) -> boolean },
	motion: { resendDecision: (Planar, Planar, Planar, Planar?, number, number, number, number) -> (Planar, boolean) },
	camera: { read: () -> unknown },
	mark: (string) -> (),
}
local MAX_SEQUENCE = 2147483647
local MAX_SAFE_INTEGER = 9007199254740991
local MAX_PENDING = 64
local COS_2DEG = math.cos(math.rad(2))
local RESEND_INTERVAL = 0.05
local PENDING_RECLAIM_SECONDS = 1
local WIRE_COMPONENT = buffer.create(4)

local function wireComponent(value: number): number
	buffer.writef32(WIRE_COMPONENT, 0, value)
	return buffer.readf32(WIRE_COMPONENT, 0)
end

local DEPENDENCY_FIELDS = Fields.set("clock", "remote", "heartbeat", "action", "motion", "camera", "mark")
local PORT_FIELDS: { [string]: { [string]: boolean } } = {
	remote = { send = true, connect = true },
	heartbeat = { connect = true },
	action = { connect = true, setEnabled = true },
	motion = { resendDecision = true },
	camera = { read = true },
}
local SAMPLE_FIELDS = { x = true, y = true }
local PLANAR_FIELDS = { x = true, z = true }
local CAMERA_FIELDS = { look = true, up = true }
local ACK_FIELDS = { epoch = true, sequence = true, intent = true, acceptedCount = true }

local finite = Value.finite

local function readPlanar(raw: unknown): Planar?
	local value = Value.record(raw, PLANAR_FIELDS, true, false)
	if value == nil then
		return nil
	end
	local x, z = Read.finite(value.x), Read.finite(value.z)
	if x == nil or z == nil or math.abs(x) > 1 or math.abs(z) > 1 or x * x + z * z > 1 + 1e-6 then
		return nil
	end
	return { x = x, z = z }
end

local function subscribe<T>(connect: (T) -> Subscription, handler: T): (() -> ())?
	local connected, value = pcall(connect, handler)
	if not connected or value == nil then
		return nil
	end
	if type(value) == "function" then
		return value
	end
	local ok, method = pcall(function()
		return value.Disconnect
	end)
	if ok and type(method) == "function" then
		return function()
			method(value)
		end
	end
	return nil
end

local function disconnect(cleanup: (() -> ())?): boolean
	return cleanup ~= nil and (pcall(cleanup))
end

local function validDependencies(raw: unknown): boolean
	local value = Value.record(raw, DEPENDENCY_FIELDS, true, false)
	if value == nil or type(value.clock) ~= "function" or type(value.mark) ~= "function" then
		return false
	end
	for name, fields in PORT_FIELDS do
		local port = Value.record(value[name], fields, true)
		if port == nil then
			return false
		end
		for _, method in port do
			if type(method) ~= "function" then
				return false
			end
		end
	end
	return true
end

local function refusal(reason: string): Refused
	local refused: Refused = { phase = "movement_sender_refused", reason = reason }
	return table.freeze(refused)
end

local function zero(): Planar
	return table.freeze({ x = 0, z = 0 })
end

local function normalizedSample(raw: unknown): Planar?
	local value = Value.record(raw, SAMPLE_FIELDS, true, false)
	local x, y = Read.finite(value and value.x), Read.finite(value and value.y)
	if x == nil or y == nil then
		return nil
	end
	local z = -y
	local magnitude = math.sqrt(x * x + z * z)
	if magnitude < 1e-4 then
		return zero()
	end
	return table.freeze({ x = x / magnitude, z = z / magnitude })
end

function MovementSender.start(dependencies: Dependencies): StartResult
	if not validDependencies(dependencies) then
		return refusal("dependencies_invalid")
	end
	local ports = table.freeze({
		clock = dependencies.clock,
		remote = table.freeze({ send = dependencies.remote.send, connect = dependencies.remote.connect }),
		heartbeat = table.freeze({ connect = dependencies.heartbeat.connect }),
		action = table.freeze({ connect = dependencies.action.connect, setEnabled = dependencies.action.setEnabled }),
		resendDecision = dependencies.motion.resendDecision,
		camera = table.freeze({ read = dependencies.camera.read }),
		mark = dependencies.mark,
	})
	local stopped = false
	local stoppedResult: Stopped? = nil
	local ackConnection: (() -> ())? = nil
	local heartbeatConnection: (() -> ())? = nil
	local actionConnection: (() -> ())? = nil
	local active: Entry? = nil
	local sequence = 0
	local lastServerEpoch = 0
	local lastServerBody: unknown = nil
	local lastAcceptedCount = 0
	local lastAcknowledgedSequence = -1
	local marked: { [string]: boolean } = {}

	local function mark(phase: string)
		if marked[phase] == true then
			return
		end
		local ok = pcall(ports.mark, phase)
		if ok then
			marked[phase] = true
		end
	end

	local function current(entry: Entry?): boolean
		return entry ~= nil and not stopped and active == entry and entry.inert ~= true and entry.revoking ~= true
	end

	local function enabled(value: boolean): boolean
		local ok, result = pcall(ports.action.setEnabled, value)
		return ok and result == true
	end

	local function now(): number?
		local ok, value = pcall(ports.clock)
		return if ok and type(value) == "number" and finite(value) then value else nil
	end

	local revoke: (Entry, string?, boolean?) -> boolean

	local function reclaim(entry: Entry)
		local reference = entry.lastFiniteTime
		if reference == nil then
			return
		end
		for candidate, payload in entry.ledger do
			if reference - payload.sentAt >= PENDING_RECLAIM_SECONDS then
				entry.ledger[candidate] = nil
				entry.pending -= 1
			end
		end
	end

	local function sent(entry: Entry, intent: Planar, terminal: boolean?): boolean
		if
			(not terminal and not current(entry))
			or (terminal and (stopped or active ~= entry or entry.inert == true))
			or sequence >= MAX_SEQUENCE
		then
			return false
		end
		if not terminal then
			reclaim(entry)
		end
		if not terminal and (sequence >= MAX_SEQUENCE - 1 or entry.pending >= MAX_PENDING) then
			revoke(entry, if entry.pending >= MAX_PENDING then "pending_limit" else "sequence_limit")
			return false
		end
		local sentAt = now()
		if terminal and sentAt == nil then
			sentAt = entry.lastFiniteTime
		end
		if sentAt == nil then
			if not terminal then
				revoke(entry, "clock_invalid")
			end
			return false
		end
		entry.lastFiniteTime = sentAt
		sequence += 1
		local payload = table.freeze({
			intent = table.freeze({ x = intent.x, z = intent.z }),
			sequence = sequence,
			sentAt = sentAt,
			epoch = entry.serverEpoch,
		})
		local ok, accepted = pcall(ports.remote.send, payload)
		if not ok or accepted ~= true then
			if not terminal then
				revoke(entry, "send_refused")
			end
			return false
		end
		entry.ledger[sequence] = payload
		entry.pending += 1
		if entry.lastSent == nil or entry.lastSent.x ~= intent.x or entry.lastSent.z ~= intent.z then
			entry.pendingIntentSequence = sequence
		end
		entry.lastSent = payload.intent
		entry.lastSendTime = sentAt
		if intent.x ~= 0 or intent.z ~= 0 then
			entry.nonzeroSent = true
			mark("movement_intent_sent")
		elseif entry.nonzeroSent then
			entry.releaseSequences[sequence] = true
		end
		return true
	end

	revoke = function(entry: Entry, reason: string?, keepContext: boolean?): boolean
		if active ~= entry or entry.inert == true or entry.revoking == true then
			return false
		end
		entry.revoking = true
		if reason ~= nil then
			mark("movement_refused_" .. reason)
		end
		local disabled = keepContext == true or enabled(false)
		local zeroed = sent(entry, zero(), true)
		entry.inert = true
		active = nil
		return disabled and zeroed
	end

	local function receive(value: unknown)
		local raw = Value.record(value, ACK_FIELDS, true, false)
		local entry = active
		if stopped or entry == nil or raw == nil then
			return
		end
		local epoch, acknowledged =
			Value.whole(raw.epoch, 1, MAX_SAFE_INTEGER), Value.whole(raw.sequence, 0, MAX_SEQUENCE)
		local acceptedCount = Value.whole(raw.acceptedCount, 1, MAX_SAFE_INTEGER)
		local intent = readPlanar(raw.intent)
		if epoch == nil or acknowledged == nil or acceptedCount == nil or intent == nil then
			return
		end
		local payload = entry.ledger[acknowledged]
		if
			payload ~= nil
			and entry.serverEpoch ~= nil
			and epoch > entry.serverEpoch
			and intent.x == 0
			and intent.z == 0
		then
			entry.serverEpoch = epoch
			lastServerEpoch = epoch
			lastAcceptedCount, lastAcknowledgedSequence = acceptedCount, acknowledged
			table.clear(entry.ledger)
			table.clear(entry.releaseSequences)
			entry.pending, entry.pendingIntentSequence = 0, nil
			entry.held, entry.lastSent = zero(), nil
			return
		end
		local release = entry.releaseSequences[acknowledged] == true
		if
			payload == nil
			or wireComponent(payload.intent.x) ~= intent.x
			or wireComponent(payload.intent.z) ~= intent.z
		then
			return
		end
		if entry.serverEpoch == nil then
			if
				epoch < lastServerEpoch
				or (
					epoch == lastServerEpoch
					and (
						entry.body ~= lastServerBody
						or payload.intent.x ~= 0
						or payload.intent.z ~= 0
						or acknowledged <= lastAcknowledgedSequence
						or acceptedCount <= lastAcceptedCount
					)
				)
			then
				return
			end
			lastServerEpoch, lastServerBody = epoch, entry.body
		elseif
			epoch ~= entry.serverEpoch
			or acceptedCount <= lastAcceptedCount
			or acknowledged <= lastAcknowledgedSequence
		then
			return
		end
		entry.serverEpoch = epoch
		lastAcceptedCount, lastAcknowledgedSequence = acceptedCount, acknowledged
		local coveredNonzero = false
		for candidate, candidatePayload in entry.ledger do
			if candidate <= acknowledged then
				coveredNonzero = coveredNonzero or candidatePayload.intent.x ~= 0 or candidatePayload.intent.z ~= 0
				entry.ledger[candidate] = nil
				entry.pending -= 1
			end
		end
		if coveredNonzero then
			mark("movement_acknowledged")
		end
		if entry.pendingIntentSequence ~= nil and acknowledged >= entry.pendingIntentSequence then
			entry.pendingIntentSequence = nil
		end
		if release then
			mark("movement_release_acknowledged")
		end
		entry.releaseSequences[acknowledged] = nil
	end

	local function update(entry: Entry): boolean
		if not current(entry) then
			return false
		end
		local currentTime = now()
		if currentTime == nil then
			revoke(entry, "clock_invalid")
			return false
		end
		local readOk, cameraValue = pcall(ports.camera.read)
		local camera = if readOk then Value.record(cameraValue, CAMERA_FIELDS, true, false) else nil
		local look, up = readPlanar(camera and camera.look), readPlanar(camera and camera.up)
		if look == nil or up == nil then
			revoke(entry, "camera_invalid")
			return false
		end
		local decisionOk, rawMapped, resend = pcall(
			ports.resendDecision,
			entry.held,
			look,
			up,
			entry.lastSent,
			COS_2DEG,
			currentTime,
			entry.lastSendTime,
			RESEND_INTERVAL
		)
		local mapped = if decisionOk then readPlanar(rawMapped) else nil
		if type(resend) ~= "boolean" or mapped == nil then
			revoke(entry, "resend_invalid")
			return false
		end
		if mapped.x == 0 and mapped.z == 0 then
			if entry.lastSent ~= nil and entry.lastSent.x == 0 and entry.lastSent.z == 0 then
				return true
			end
			return sent(entry, zero())
		end
		if entry.nonzeroSent and currentTime - entry.lastSendTime < RESEND_INTERVAL then
			return true
		end
		local retryPending = entry.pendingIntentSequence ~= nil and currentTime - entry.lastSendTime >= RESEND_INTERVAL
		if resend or retryPending or not entry.nonzeroSent then
			return sent(entry, table.freeze(mapped))
		end
		return true
	end

	local function sample(raw: unknown): boolean
		local entry = active
		if entry == nil or not current(entry) then
			return false
		end
		local held = normalizedSample(raw)
		if held == nil then
			revoke(entry, "sample_invalid")
			return false
		end
		entry.held = held
		return update(entry)
	end

	local function step()
		local entry = active
		if entry ~= nil and (entry.held.x ~= 0 or entry.held.z ~= 0) then
			update(entry)
		end
	end

	local function stop(): Stopped
		if stoppedResult ~= nil then
			return stoppedResult
		end
		local entry = active
		local clean = if entry ~= nil then revoke(entry) else enabled(false)
		stopped = true
		clean = disconnect(actionConnection) and clean
		clean = disconnect(heartbeatConnection) and clean
		clean = disconnect(ackConnection) and clean
		local receipt: Stopped = {
			phase = if clean then "movement_sender_stopped" else "movement_sender_stop_failed",
		}
		stoppedResult = table.freeze(receipt)
		return receipt
	end

	if not enabled(false) then
		return refusal("action_disable_invalid")
	end
	ackConnection = subscribe(ports.remote.connect, receive)
	if ackConnection == nil then
		return refusal("ack_connection_invalid")
	end
	heartbeatConnection = subscribe(ports.heartbeat.connect, step)
	if heartbeatConnection == nil then
		disconnect(ackConnection)
		return refusal("heartbeat_connection_invalid")
	end
	actionConnection = subscribe(ports.action.connect, sample)
	if actionConnection == nil then
		disconnect(heartbeatConnection)
		disconnect(ackConnection)
		return refusal("action_connection_invalid")
	end

	local function activate(body: unknown): boolean
		if stopped or body == nil or sequence >= MAX_SEQUENCE - 1 then
			return false
		end
		if active ~= nil and not revoke(active, nil, active.body == body) then
			enabled(false)
			return false
		end
		local entry: Entry = {
			body = body,
			ledger = {},
			pending = 0,
			held = zero(),
			lastSendTime = -math.huge,
			nonzeroSent = false,
			releaseSequences = {},
			inert = false,
			revoking = false,
		}
		active = entry
		if not (sent(entry, zero()) and enabled(true)) then
			revoke(entry)
			return false
		end
		mark("movement_input_ready")
		return true
	end

	local started: Started = {
		phase = "movement_sender_started",
		activate = activate,
		revoke = function(body: unknown): boolean
			local entry = active
			return entry ~= nil and current(entry) and entry.body == body and revoke(entry)
		end,
		sample = sample,
		stop = stop,
		dispose = stop,
	}
	return table.freeze(started)
end

return table.freeze(MovementSender)
