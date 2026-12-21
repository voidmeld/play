--!strict

local MovementIntake = require("@play/src/roblox/movement-intake")
local Value = require("@play/src/kernel/value")

type Point = MovementIntake.Point
type Player = { userId: number }
type Body = { x: number, z: number, hp: number }
type Host = {
	now: number,
	state: MovementIntake.State,
	receive: (boolean, Player, unknown) -> (),
	step: () -> (),
	applied: Point,
	acks: { MovementIntake.Ack },
	snapshots: { Point },
	marks: { string },
}

local function unbound() end

local player: Player = { userId = 101 }
local body: Body = { x = 0, z = 0, hp = 100 }
local host: Host = {
	now = 1,
	state = {
		hp = 100,
		facing = { x = 0, z = -1 },
		movement = { x = 0, z = 0 },
		movementEpoch = 1,
		movementSequence = 0,
	},
	receive = unbound,
	step = unbound,
	applied = { x = 0, z = 0 },
	acks = {},
	snapshots = {},
	marks = {},
}

local function readPoint(raw: unknown): Point?
	local record = Value.record(raw, { x = true, z = true }, true)
	if record == nil or type(record.x) ~= "number" or type(record.z) ~= "number" then
		return nil
	end
	return { x = record.x, z = record.z }
end

local function normalize(raw: unknown): MovementIntake.Normalized?
	local record = Value.record(raw, { sequence = true, intent = true, epoch = true }, false)
	local intent = if record ~= nil then readPoint(record.intent) else nil
	if record == nil or intent == nil or type(record.sequence) ~= "number" then
		return nil
	end
	return {
		sequence = record.sequence,
		intent = intent,
		epoch = if type(record.epoch) == "number" then record.epoch else nil,
	}
end

local dependencies: MovementIntake.Dependencies<Player, Body> = {
	clock = function(): number
		return host.now
	end,
	registerClose = function(_close: () -> ()): () -> ()
		return unbound
	end,
	remote = {
		connect = function(receive: (boolean, Player, unknown) -> ()): () -> ()
			host.receive = receive
			return unbound
		end,
		acknowledge = function(_player: Player, ack: MovementIntake.Ack)
			table.insert(host.acks, ack)
		end,
	},
	step = {
		connect = function(step: () -> ()): () -> ()
			host.step = step
			return unbound
		end,
	},
	players = {
		validatePlayer = function(subject: Player): boolean
			return subject == player
		end,
		isPresent = function(subject: Player): boolean
			return subject == player
		end,
		identity = function(subject: Player): number
			return subject.userId
		end,
		currentBody = function(_subject: Player): Body?
			return body
		end,
	},
	normalize = normalize,
	control = {
		apply = function(_body: Body, intent: Point, _facing: Point?): boolean
			host.applied = { x = intent.x, z = intent.z }
			return true
		end,
		restore = function(target: Body, x: number, z: number): boolean
			target.x, target.z = x, z
			return true
		end,
	},
	snapshot = {
		state = function(_subject: Player): MovementIntake.State?
			return host.state
		end,
		reset = function(_subject: Player, epoch: number)
			host.state = {
				hp = host.state.hp,
				facing = host.state.facing,
				movement = { x = 0, z = 0 },
				movementEpoch = epoch + 1,
				movementSequence = 0,
			}
		end,
		move = function(_subject: Player, intent: Point, _strafe: boolean, epoch: number, sequence: number): boolean
			host.state = {
				hp = host.state.hp,
				facing = host.state.facing,
				movement = intent,
				movementEpoch = epoch,
				movementSequence = sequence,
			}
			return true
		end,
		observe = function(observed: Body): MovementIntake.Observation?
			return { x = observed.x, z = observed.z, hp = observed.hp }
		end,
		setPlayerSnapshot = function(_subject: Player, x: number, z: number, _hp: number, _active: boolean?): boolean
			table.insert(host.snapshots, { x = x, z = z })
			return true
		end,
		travelRevision = function(_body: Body): number
			return 0
		end,
	},
	mark = function(phase: string, _detail: string?)
		table.insert(host.marks, phase)
	end,
}

local authority = MovementIntake.start(dependencies)
assert(authority.phase == "movement_authority_started")
assert(authority.admitPlayer(player))
host.receive(true, player, { sequence = 1, epoch = 1, intent = { x = 1, z = 0 } })
body.x = 2
host.step()
local ack = host.acks[#host.acks]
assert(ack.epoch == 1 and ack.sequence == 1 and ack.acceptedCount == 1)
assert(host.applied.x == 1 and host.snapshots[#host.snapshots].x == 2)
body.x = 600
host.step()
assert(body.x == 0 and table.find(host.marks, "movement_revoked_step_displacement") ~= nil)

assert(host.applied.x == 0 and host.state.movementEpoch == 2)
assert(not authority.removePlayer(player))
assert(authority.admitPlayer(player))
host.receive(true, player, { sequence = 1, epoch = 1, intent = { x = 1, z = 0 } })
assert(host.acks[#host.acks].epoch == 2 and host.state.movementSequence == 0)
assert(authority.stop().phase == "movement_authority_stopped")
assert(not authority.admitPlayer(player))
