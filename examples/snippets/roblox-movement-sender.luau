--!strict

local MovementSender = require("@play/src/roblox/movement-sender")

type Host = {
	now: number,
	sent: { MovementSender.Payload },
	enabled: boolean,
	released: number,
	marks: { string },
	acknowledge: (unknown) -> (),
	heartbeat: () -> (),
	action: (unknown) -> boolean,
}

local host: Host = {
	now = 10,
	sent = {},
	enabled = false,
	released = 0,
	marks = {},
	acknowledge = function(_ack: unknown) end,
	heartbeat = function() end,
	action = function(_sample: unknown): boolean
		return false
	end,
}

local function release()
	host.released += 1
end

local dependencies: MovementSender.Dependencies = {
	clock = function(): number
		return host.now
	end,
	remote = {
		send = function(payload: MovementSender.Payload): boolean
			table.insert(host.sent, payload)
			return true
		end,
		connect = function(receive: (unknown) -> ()): MovementSender.Subscription
			host.acknowledge = receive
			return release
		end,
	},
	heartbeat = {
		connect = function(step: () -> ()): MovementSender.Subscription
			host.heartbeat = step
			return release
		end,
	},
	action = {
		connect = function(sample: (unknown) -> boolean): MovementSender.Subscription
			host.action = sample
			return release
		end,
		setEnabled = function(value: boolean): boolean
			host.enabled = value
			return true
		end,
	},
	motion = {
		resendDecision = function(
			held: MovementSender.Planar,
			_look: MovementSender.Planar,
			_up: MovementSender.Planar,
			last: MovementSender.Planar?,
			_cosine: number,
			_now: number,
			_previous: number,
			_minimum: number
		): (MovementSender.Planar, boolean)
			return { x = held.x, z = held.z }, last == nil or last.x ~= held.x or last.z ~= held.z
		end,
	},
	camera = {
		read = function(): unknown
			return { look = { x = 0, z = -1 }, up = { x = 0, z = 0 } }
		end,
	},
	mark = function(phase: string)
		table.insert(host.marks, phase)
	end,
}
local body = {}

local sender = MovementSender.start(dependencies)
assert(sender.phase == "movement_sender_started")
assert(sender.activate(body) and host.enabled)
local handshake = host.sent[1]
host.acknowledge({ epoch = 7, sequence = handshake.sequence, intent = handshake.intent, acceptedCount = 1 })
assert(host.action({ x = 1, y = 0 }))
local held = host.sent[#host.sent]
assert(held.epoch == 7 and held.intent.x == 1 and held.intent.z == 0)
assert(sender.revoke(body) and not host.enabled)
local stopped = host.sent[#host.sent]
assert(stopped.intent.x == 0 and stopped.intent.z == 0)

assert(handshake.epoch == nil and handshake.intent.x == 0 and #host.sent == 3)
assert(table.find(host.marks, "movement_input_ready") ~= nil)
assert(not sender.sample({ x = 0, y = 1 }) and #host.sent == 3)
assert(sender.activate(body))
host.now = 11
assert(sender.sample({ x = 0, y = 1 }))
assert(host.sent[#host.sent].intent.z == -1)
assert(sender.stop().phase == "movement_sender_stopped" and host.released == 3)
assert(not sender.activate(body))
