--!strict
--!native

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
local Links = require("./internal/movement-links")
local Pair = require("../core/internal/pair")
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
local ZERO: Planar = table.freeze({ x = 0, z = 0 })
local ACK_FIELDS = { epoch = true, sequence = true, intent = true, acceptedCount = true }

local finite = Value.finite

local function readPlanar(raw: unknown): (number?, number?)
	local x, z = Pair(raw, "x", "z")
	if type(x) ~= "number" or type(z) ~= "number" or not (math.abs(x) <= 1 and math.abs(z) <= 1) then
		return nil, nil
	end
	if x * x + z * z > 1 + 1e-6 then
		return nil, nil
	end
	return x, z
end

local function planar(x: number, z: number, prior: Planar?): Planar
	if prior ~= nil and prior.x == x and prior.z == z then
		return prior
	end
	return { x = x, z = z }
end

local function subscription<T>(reason: string, connect: (T) -> Subscription, handler: T): Links.Link
	return Links.link(reason, function(attached: T): Links.Release?
		local value = connect(attached)
		if value == nil or type(value) == "function" then
			return value
		end
		local method = value.Disconnect
		return if type(method) == "function"
			then function()
				method(value)
			end
			else nil
	end, handler)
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

local function normalizedSample(raw: unknown): Planar?
	local x, y = Pair(raw, "x", "y")
	if type(x) ~= "number" or type(y) ~= "number" or not finite(x) or not finite(y) then
		return nil
	end
	local z = -y
	local magnitude = math.sqrt(x * x + z * z)
	if magnitude < 1e-4 then
		return ZERO
	end
	return table.freeze({ x = x / magnitude, z = z / magnitude })
end

function MovementSender.start(dependencies: Dependencies): StartResult
	if not validDependencies(dependencies) then
		return refusal("dependencies_invalid")
	end
	local clock, remote, action = dependencies.clock, dependencies.remote, dependencies.action
	local send, connectAcks, connectHeartbeat = remote.send, remote.connect, dependencies.heartbeat.connect
	local connectAction, setEnabled = action.connect, action.setEnabled
	local resendDecision, readCamera = dependencies.motion.resendDecision, dependencies.camera.read
	local emit = dependencies.mark
	local mark = Links.marker(function(phase: string)
		emit(phase)
	end)
	local stopped = false
	local stoppedResult: Stopped? = nil
	local active: Entry? = nil
	local sequence = 0
	local lastServerEpoch = 0
	local lastServerBody: unknown = nil
	local lastAcceptedCount = 0
	local lastAcknowledgedSequence = -1
	local priorLook: Planar?, priorUp: Planar? = nil, nil

	local function current(entry: Entry?): boolean
		return entry ~= nil and not stopped and active == entry and entry.inert ~= true and entry.revoking ~= true
	end

	local function enabled(value: boolean): boolean
		local ok, result = pcall(setEnabled, value)
		return ok and result == true
	end

	local function now(): number?
		local ok, value = pcall(clock)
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

	local function sent(entry: Entry, x: number, z: number, terminal: boolean?): boolean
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
			intent = table.freeze({ x = x, z = z }),
			sequence = sequence,
			sentAt = sentAt,
			epoch = entry.serverEpoch,
		})
		local ok, accepted = pcall(send, payload)
		if not ok or accepted ~= true then
			if not terminal then
				revoke(entry, "send_refused")
			end
			return false
		end
		entry.ledger[sequence] = payload
		entry.pending += 1
		if entry.lastSent == nil or entry.lastSent.x ~= x or entry.lastSent.z ~= z then
			entry.pendingIntentSequence = sequence
		end
		entry.lastSent = payload.intent
		entry.lastSendTime = sentAt
		if x ~= 0 or z ~= 0 then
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
		local zeroed = sent(entry, 0, 0, true)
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
		local x, z = readPlanar(raw.intent)
		if epoch == nil or acknowledged == nil or acceptedCount == nil or x == nil or z == nil then
			return
		end
		local payload = entry.ledger[acknowledged]
		if payload ~= nil and entry.serverEpoch ~= nil and epoch > entry.serverEpoch and x == 0 and z == 0 then
			entry.serverEpoch = epoch
			lastServerEpoch = epoch
			lastAcceptedCount, lastAcknowledgedSequence = acceptedCount, acknowledged
			table.clear(entry.ledger)
			table.clear(entry.releaseSequences)
			entry.pending, entry.pendingIntentSequence = 0, nil
			entry.held, entry.lastSent = ZERO, nil
			return
		end
		local release = entry.releaseSequences[acknowledged] == true
		if payload == nil or wireComponent(payload.intent.x) ~= x or wireComponent(payload.intent.z) ~= z then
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
		local readOk, camera = pcall(readCamera)
		local rawLook, rawUp = Pair(if readOk then camera else nil, "look", "up")
		local lookX, lookZ = readPlanar(rawLook)
		local upX, upZ = readPlanar(rawUp)
		if lookX == nil or lookZ == nil or upX == nil or upZ == nil then
			revoke(entry, "camera_invalid")
			return false
		end
		local look, up = planar(lookX, lookZ, priorLook), planar(upX, upZ, priorUp)
		priorLook, priorUp = look, up
		local decisionOk, rawMapped, resend = pcall(
			resendDecision,
			entry.held,
			look,
			up,
			entry.lastSent,
			COS_2DEG,
			currentTime,
			entry.lastSendTime,
			RESEND_INTERVAL
		)
		local x, z = readPlanar(if decisionOk then rawMapped else nil)
		if type(resend) ~= "boolean" or x == nil or z == nil then
			revoke(entry, "resend_invalid")
			return false
		end
		if x == 0 and z == 0 then
			if entry.lastSent ~= nil and entry.lastSent.x == 0 and entry.lastSent.z == 0 then
				return true
			end
			return sent(entry, 0, 0)
		end
		if entry.nonzeroSent and currentTime - entry.lastSendTime < RESEND_INTERVAL then
			return true
		end
		local retryPending = entry.pendingIntentSequence ~= nil and currentTime - entry.lastSendTime >= RESEND_INTERVAL
		if resend or retryPending or not entry.nonzeroSent then
			return sent(entry, x, z)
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

	if not enabled(false) then
		return refusal("action_disable_invalid")
	end
	local links = Links.open({
		subscription("ack_connection_invalid", connectAcks, receive),
		subscription("heartbeat_connection_invalid", connectHeartbeat, step),
		subscription("action_connection_invalid", connectAction, sample),
	})
	if type(links) == "string" then
		return refusal(links)
	end

	local function stop(): Stopped
		if stoppedResult ~= nil then
			return stoppedResult
		end
		local entry = active
		local clean = if entry ~= nil then revoke(entry) else enabled(false)
		stopped = true
		for index = 3, 1, -1 do
			clean = Links.release(links[index]) and clean
		end
		local receipt: Stopped = {
			phase = if clean then "movement_sender_stopped" else "movement_sender_stop_failed",
		}
		stoppedResult = table.freeze(receipt)
		return receipt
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
			held = ZERO,
			lastSendTime = -math.huge,
			nonzeroSent = false,
			releaseSequences = {},
			inert = false,
			revoking = false,
		}
		active = entry
		if not (sent(entry, 0, 0) and enabled(true)) then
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
