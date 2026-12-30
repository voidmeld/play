--!strict

local Bdd = require("@verify/src/bdd")
local Intake = require("./movement-intake")
local Spec = require("../../tools/fixtures/spec")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Point = Intake.Point
type Subject = { userId: number, valid: boolean }
type Body = { x: number, z: number, hp: number, travelRevision: number? }
type Ack = Intake.Ack
type State = Intake.State
type Options = {
	allow: ((Subject, number) -> boolean)?,
	queueRefused: boolean?,
	controlFalseFor: number?,
	disconnectThrows: string?,
	closeThrows: boolean?,
	controlFalse: boolean?,
	remoteConnectThrows: boolean?,
	restoreThrows: boolean?,
	stepConnectThrows: boolean?,
}

local function point(x: number, z: number): Point
	return { x = x, z = z }
end
local function packet(seq: number, x: number, z: number, ep: number?, strafe: boolean?)
	return { sequence = seq, intent = point(x, z), epoch = ep, strafe = strafe }
end
local function mkState(x: number, z: number, seq: number, ep: number?, fx: number?, fz: number?): State
	return {
		hp = 100,
		facing = point(fx or x, fz or z),
		movement = point(x, z),
		movementEpoch = ep or 1,
		movementSequence = seq,
	}
end
local function parse(raw: unknown): Intake.Normalized?
	local r = Value.record(raw, { sequence = true, intent = true, strafe = true, epoch = true }, false)
	local p = if r then Value.record(r.intent, { x = true, z = true }, true) else nil
	if not r or type(r.sequence) ~= "number" or not p or type(p.x) ~= "number" or type(p.z) ~= "number" then
		return nil
	end
	return {
		sequence = r.sequence,
		intent = point(p.x, p.z),
		strafe = if type(r.strafe) == "boolean" then r.strafe else nil,
		epoch = if type(r.epoch) == "number" then r.epoch else nil,
	}
end

local function harness(options: Options?)
	local opt: Options = options or {}
	local remote: ((boolean, Subject, unknown) -> ())?, stepped: (() -> ())?, close: (() -> ())? = nil, nil, nil
	local applied: { { body: Body, intent: Point, facing: Point? } } = {}
	local acknowledgements: { { subject: Subject, ack: Ack } } = {}
	local snapshots: { { subject: Subject, x: number, z: number, hp: number } } = {}
	local active: { boolean }, disconnects: { string }, marks: { string } = {}, {}, {}
	local players: { [Subject]: boolean }, bodies: { [Subject]: Body }, states: { [Subject]: State } = {}, {}, {}
	local requests: { { subject: Subject, intent: Point, strafe: boolean, epoch: number, sequence: number } } = {}
	local markDetails: { [string]: string? }, now = {}, 1
	local function connection(name: string): () -> ()
		return function()
			table.insert(disconnects, name)
			assert(opt.disconnectThrows ~= name, name)
		end
	end
	local deps: Intake.Dependencies<Subject, Body> = {
		clock = function()
			return now
		end,
		registerClose = function(cb: () -> ()): () -> ()
			assert(not opt.closeThrows, "close")
			close = cb
			return function()
				close = nil
			end
		end,
		remote = {
			connect = function(cb: (boolean, Subject, unknown) -> ()): () -> ()
				assert(not opt.remoteConnectThrows, "remote_connect")
				remote = cb
				return connection("remote")
			end,
			acknowledge = function(s: Subject, ack: Ack)
				table.insert(acknowledgements, { subject = s, ack = ack })
			end,
		},
		step = {
			connect = function(cb: () -> ()): () -> ()
				assert(not opt.stepConnectThrows, "step_connect")
				stepped = cb
				return connection("step")
			end,
		},
		players = {
			validatePlayer = function(s: Subject)
				return s.valid
			end,
			isPresent = function(s: Subject)
				return players[s] == true
			end,
			identity = function(s: Subject)
				return s.userId
			end,
			currentBody = function(s: Subject)
				return bodies[s]
			end,
		},
		normalize = parse,
		control = {
			apply = function(b: Body, intent: Point, facing: Point?): boolean
				table.insert(
					applied,
					{ body = b, intent = table.clone(intent), facing = if facing then table.clone(facing) else nil }
				)
				return opt.controlFalse ~= true and (opt.controlFalseFor ~= b.x or (intent.x == 0 and intent.z == 0))
			end,
			restore = function(b: Body, x: number, z: number): boolean
				assert(not opt.restoreThrows, "restore")
				b.x, b.z = x, z
				return true
			end,
		},
		snapshot = {
			state = function(s: Subject)
				return states[s]
			end,
			reset = function(s: Subject, ep: number)
				local state = states[s]
				if state and state.movementEpoch == ep then
					states[s] = { hp = state.hp, movementEpoch = ep + 1, movementSequence = 0, movement = point(0, 0) }
				end
			end,
			move = function(s: Subject, intent: Point, strafe: boolean, ep: number, seq: number): boolean
				table.insert(requests, { subject = s, intent = intent, strafe = strafe, epoch = ep, sequence = seq })
				return opt.queueRefused ~= true
			end,
			travelRevision = function(b: Body)
				return b.travelRevision or 0
			end,
			observe = function(b: Body): Intake.Observation?
				return { x = b.x, z = b.z, hp = b.hp }
			end,
			setPlayerSnapshot = function(s: Subject, x: number, z: number, hp: number, act: boolean?): boolean
				table.insert(snapshots, { subject = s, x = x, z = z, hp = hp })
				table.insert(active, act == true)
				return true
			end,
		},
		mark = function(phase: string, detail: string?)
			table.insert(marks, phase)
			markDetails[phase] = detail
		end,
	}
	local observed = {
		add = function(u: number): Subject
			local s: Subject = { userId = u, valid = true }
			players[s], states[s], bodies[s] = true, mkState(0, 0, 0, 1, 0, -1), { x = u, z = -u, hp = 100 }
			return s
		end,
		commit = function(s: Subject, state: State)
			states[s] = state
		end,
		setBody = function(s: Subject, b: Body)
			bodies[s] = b
		end,
		mutate = function(s: Subject, x: number, z: number)
			bodies[s].x, bodies[s].z = x, z
		end,
		advance = function(dt: number)
			now += dt
		end,
		travel = function(s: Subject)
			bodies[s].travelRevision = (bodies[s].travelRevision or 0) + 1
		end,
		remote = function(s: Subject, payload: unknown)
			assert(remote)(if opt.allow then opt.allow(s, now) else true, s, payload)
		end,
		step = function()
			assert(stepped)()
		end,
		close = function()
			assert(close)()
		end,
		requests = requests,
		applied = applied,
		acks = acknowledgements,
		snaps = snapshots,
		active = active,
		disconnects = disconnects,
		marks = marks,
		details = markDetails,
	}
	return deps, observed
end

local function boot(opt: Options?, userId: number?)
	local deps, observed = harness(opt)
	local r = Intake.start(deps)
	assert(r.phase == "movement_authority_started")
	local sub = if userId then observed.add(userId) else nil
	if sub then
		assert(r.admitPlayer(sub))
	end
	return r, observed, sub, deps
end

return function(suite: Verify.Harness)
	local t = Bdd.create(suite)
	local describe, it, expect = t.describe, t.it, t.expect
	local equal = Spec.equal

	describe("movement intake committed state", function()
		it("refuses and restores a same-body frontier displacement", function()
			local a, o, sub = boot(nil, 101)
			local s = assert(sub)
			o.mutate(s, 601, 601)
			o.step()
			equal(o.snaps[#o.snaps], { subject = s, x = 101, z = -101, hp = 100 })
			expect(o.marks):toContain("movement_revoked_step_displacement")
			expect(a.removePlayer(s)):toBe(false)
			a.stop()
		end)
		it("never snapshots a displacement when physical restoration fails", function()
			local a, o, sub = boot({ restoreThrows = true }, 101)
			o.mutate(assert(sub), 601, 601)
			o.step()
			expect(#o.snaps):toBe(0)
			expect(o.marks):toContain("movement_revoked_step_displacement")
			a.stop()
		end)
		it("allows an explicit server travel revision and refuses sustained excessive speed", function()
			local a, o, sub = boot(nil, 101)
			local s = assert(sub)
			o.travel(s)
			o.mutate(s, 601, 601)
			o.step()
			equal(o.snaps[#o.snaps], { subject = s, x = 601, z = 601, hp = 100 })
			for i = 1, 10 do
				o.advance(0.1)
				o.mutate(s, 601 + i * 8, 601)
				o.step()
			end
			expect(o.snaps[#o.snaps].x):toBe(601)
			expect(o.marks):toContain("movement_revoked_step_displacement")
			a.stop()
		end)
		it("detaches caller-owned ports after startup", function()
			local a, o, sub, deps = boot(nil, 36)
			deps.control.apply = function()
				return false
			end
			deps.snapshot.setPlayerSnapshot = function()
				return false
			end
			o.step()
			equal({ #o.snaps, a.removePlayer(assert(sub)) }, { 1, true })
		end)
		it("attempts both disconnects and every entry once before a stable failed stop receipt", function()
			local a, o = boot({ disconnectThrows = "remote" })
			equal({ a.admitPlayer(o.add(81)), a.admitPlayer(o.add(82)) }, { true, true })
			local stopped = a.stop()
			equal(
				{ stopped.phase, a.stop() == stopped, o.disconnects, #o.snaps },
				{ "movement_authority_stop_failed", true, { "remote", "step" }, 2 }
			)
			equal({ o.applied[#o.applied - 1].intent, o.applied[#o.applied].intent }, { point(0, 0), point(0, 0) })
		end)
		it("refuses unusable connections and rejects an unsafe initial control step", function()
			local a, o = boot({ controlFalse = true })
			expect(a.admitPlayer(o.add(41))):toBe(false)
			local cases: { { opt: Options, why: string, disc: { string } } } = {
				{ opt = { remoteConnectThrows = true }, why = "remote_connection_invalid", disc = {} },
				{ opt = { stepConnectThrows = true }, why = "step_connection_invalid", disc = { "remote" } },
				{ opt = { closeThrows = true }, why = "close_registration_invalid", disc = { "step", "remote" } },
			}
			for _, c in cases do
				local d, ob = harness(c.opt)
				equal(Intake.start(d), { phase = "movement_authority_refused", reason = c.why })
				equal(ob.disconnects, c.disc)
			end
		end)
		it("projects and acknowledges only committed movement, preserving the authoritative heading", function()
			local a, o, sub = boot(nil, 11)
			local s = assert(sub)
			o.remote(s, packet(1, 1, 0, 1))
			equal({ #o.requests, #o.acks }, { 1, 0 })
			o.step()
			equal({ o.applied[#o.applied].intent, #o.acks }, { point(0, 0), 0 })
			o.commit(s, mkState(1, 0, 1))
			o.step()
			local apply = o.applied[#o.applied]
			equal({ apply.intent, apply.facing, o.active[#o.active] }, { point(1, 0), point(1, 0), true })
			equal(o.acks[1].ack, { epoch = 1, sequence = 1, intent = point(1, 0), acceptedCount = 1 })
			o.remote(s, packet(2, 0, 1, 1, true))
			expect(o.requests[2].strafe):toBe(true)
			o.commit(s, mkState(0, 1, 2, 1, 1, 0))
			o.step()
			equal(o.applied[#o.applied].facing, point(1, 0))
			a.stop()
		end)
		it("never projects or acknowledges a queued turn rejected by the store", function()
			for _, ref in { false, true } do
				local a, o, sub = boot({ queueRefused = ref }, 11)
				o.remote(assert(sub), packet(1, 1, 0, 1))
				o.step()
				equal({ o.applied[#o.applied].intent, #o.acks }, { point(0, 0), 0 })
				if ref then
					expect(o.marks):toContain("movement_revoked_movement_queue_refused")
				end
				a.stop()
			end
		end)
		it(
			"releases immediately without acknowledging an uncommitted stop or letting an older commit restart it",
			function()
				local allowed = true
				local a, o, sub = boot({
					allow = function()
						return allowed
					end,
				}, 11)
				local s = assert(sub)
				o.remote(s, packet(1, 1, 0, 1))
				o.commit(s, mkState(1, 0, 1))
				o.step()
				allowed = false
				o.remote(s, packet(2, 0, 0, 1))
				equal({ #o.requests, o.applied[#o.applied].intent }, { 2, point(0, 0) })
				o.step()
				equal({ o.applied[#o.applied].intent, #o.acks }, { point(0, 0), 1 })
				o.commit(s, mkState(0, 0, 2, 1, 1, 0))
				o.step()
				equal(
					{ o.acks[2].ack.intent, o.active[#o.active], o.applied[#o.applied].facing },
					{ point(0, 0), false, point(1, 0) }
				)
				a.stop()
			end
		)
		it(
			"refuses malformed, replayed, foreign and rate-denied requests while allowing the zero epoch handshake",
			function()
				local allowed = true
				local a, o, sub = boot({
					allow = function()
						return allowed
					end,
				}, 11)
				local s = assert(sub)
				o.remote(s, packet(0, 0, 0))
				equal({ o.acks[1].ack.epoch, #o.requests }, { 1, 0 })
				local bad: { unknown } =
					{ false, { bad = true }, packet(1, 1, 0), packet(1, 2, 0, 1), packet(1, math.nan, 0, 1) }
				for _, p in bad do
					o.remote(s, p)
				end
				o.remote(o.add(12), packet(1, 1, 0, 1))
				expect(#o.requests):toBe(0)
				o.remote(s, packet(1, 1, 0, 1))
				o.remote(s, packet(1, 0, 0, 1))
				allowed = false
				o.remote(s, packet(2, 1, 0, 1))
				expect(#o.requests):toBe(1)
				a.stop()
			end
		)
		it("requires a new authored seed after body replacement and rejects the prior body's packets", function()
			local a, o, sub = boot(nil, 11)
			local s = assert(sub)
			o.setBody(s, { x = 11, z = -11, hp = 100 })
			o.step()
			expect(a.admitPlayer(s)):toBe(false)
			o.commit(s, mkState(0, 0, 0, 3, 0, 1))
			expect(a.admitPlayer(s)):toBe(true)
			o.remote(s, packet(99, 1, 0, 1))
			equal({ #o.requests, o.acks[1].ack.epoch }, { 0, 3 })
			o.remote(s, packet(1, 0, 1, 3))
			expect(o.requests[1].epoch):toBe(3)
			a.stop()
		end)
		it(
			"contains transient unreadable observations, preserves fractional health, and retires persistent failures",
			function()
				local a, o = boot()
				local s, b: Body = o.add(11), { x = 11, z = -11, hp = 100 }
				o.setBody(s, b)
				expect(a.admitPlayer(s)):toBe(true)
				b.hp = -1
				o.step()
				expect(o.details.movement_observation_skipped):toBe("hp_not_positive:-1")
				b.hp = 0.3
				o.step()
				expect(o.snaps[#o.snaps].hp):toBe(1)
				b.hp = -1
				for _ = 1, 3 do
					o.step()
				end
				local why = o.details.movement_revoked_step_observation_invalid
				equal({ why, a.removePlayer(s) }, { "hp_not_positive:-1 after 3 consecutive", false })
				a.stop()
			end
		)
		it("contains one failed player while another continues, and stops idempotently", function()
			local a, o, first = boot({ controlFalseFor = 11 }, 11)
			local second = o.add(12)
			expect(a.admitPlayer(second)):toBe(true)
			o.commit(assert(first), mkState(1, 0, 1))
			local before = #o.snaps
			o.step()
			expect(o.marks):toContain("movement_revoked_step_control_refused")
			local continued = false
			for i = before + 1, #o.snaps do
				continued = continued or o.snaps[i].subject == second
			end
			local record = a.stop()
			equal({ continued, a.stop() == record, a.admitPlayer(o.add(13)) }, { true, true, false })
		end)
	end)
end
