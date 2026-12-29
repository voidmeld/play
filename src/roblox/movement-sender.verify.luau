--!strict

local Bdd = require("@verify/src/bdd")
local Sender = require("./movement-sender")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

type Config = {
	disconnectThrows: string?,
	clockThrows: boolean?,
	sendThrows: boolean?,
	sendFalse: boolean?,
	actionThrows: boolean?,
	resendThrows: boolean?,
	resendInvalid: boolean?,
	cameraThrows: boolean?,
	camera: unknown,
	markThrows: boolean?,
}
type Callbacks = { ack: ((unknown) -> ())?, heartbeat: (() -> ())?, action: ((unknown) -> boolean)? }

local function resendDecision(
	held: Sender.Planar,
	last: Sender.Planar?,
	now: number,
	prev: number,
	min: number
): (Sender.Planar, boolean)
	local w = { x = held.x, z = held.z }
	local wl = math.sqrt(w.x * w.x + w.z * w.z)
	if wl < 1e-6 then
		return w, false
	end
	local ll = if last then math.sqrt(last.x * last.x + last.z * last.z) else 0
	if not last or ll < 1e-6 then
		return w, true
	end
	if now - prev < min then
		return w, false
	end
	return w, (w.x * last.x + w.z * last.z) / (wl * ll) < math.cos(math.rad(2))
end

local function harness(option: Config?)
	local config: Config = option or {}
	local callbacks: Callbacks = {}
	local sent: { Sender.Payload }, attempts: { Sender.Payload } = {}, {}
	local events: { { kind: string, payload: Sender.Payload?, value: boolean? } } = {}
	local connections: { string }, enabled: { boolean }, marks: { string }, now = {}, {}, {}, 10
	local function connection(name: string): Sender.Connection
		return {
			Disconnect = function(_: Sender.Connection)
				table.insert(connections, name)
				assert(config.disconnectThrows ~= name, name)
			end,
		}
	end
	local deps: Sender.Dependencies = {
		clock = function()
			assert(not config.clockThrows, "clock")
			return now
		end,
		remote = {
			send = function(p: Sender.Payload)
				table.insert(attempts, p)
				table.insert(events, { kind = "send", payload = p })
				assert(not config.sendThrows, "send")
				table.insert(sent, p)
				return config.sendFalse ~= true
			end,
			connect = function(cb: (unknown) -> ())
				callbacks.ack = cb
				return connection("ack")
			end,
		},
		heartbeat = {
			connect = function(cb: () -> ())
				callbacks.heartbeat = cb
				return connection("heartbeat")
			end,
		},
		action = {
			connect = function(cb: (unknown) -> boolean)
				assert(not config.actionThrows, "action")
				callbacks.action = cb
				return connection("action")
			end,
			setEnabled = function(v: boolean)
				table.insert(enabled, v)
				table.insert(events, { kind = "enabled", value = v })
				return true
			end,
		},
		motion = {
			resendDecision = function(held, _l, _u, last, _c, cur, prev, min)
				assert(not config.resendThrows, "resend")
				return if config.resendInvalid
					then { x = math.huge, z = 0 }
					else resendDecision(held, last, cur, prev, min),
					if config.resendInvalid then true else select(2, resendDecision(held, last, cur, prev, min))
			end,
		},
		camera = {
			read = function(): unknown
				assert(not config.cameraThrows, "camera")
				return config.camera or { look = { x = 0, z = -1 }, up = { x = 0, z = 0 } }
			end,
		},
		mark = function(phase: string)
			assert(not config.markThrows, "mark")
			table.insert(marks, phase)
		end,
	}
	local observed = {
		act = function(x: number, y: number)
			return assert(callbacks.action)({ x = x, y = y })
		end,
		rawAct = function(raw: unknown)
			return assert(callbacks.action)(raw)
		end,
		ack = function(e: number, seq: number, x: number, z: number, n: number, extra: boolean?)
			local r: { [string]: unknown } = { epoch = e, sequence = seq, intent = { x = x, z = z }, acceptedCount = n }
			r.extra = extra
			assert(callbacks.ack)(r)
		end,
		step = function()
			assert(callbacks.heartbeat)()
		end,
		now = function(v: number)
			now = v
		end,
		has = function(m: string)
			return table.find(marks, m) ~= nil
		end,
		sent = sent,
		attempts = attempts,
		events = events,
		cfg = config,
		enabled = enabled,
		marks = marks,
		conns = connections,
		cbs = callbacks,
	}
	return deps, observed
end

local function boot(options: Config?, body: unknown?)
	local d, o = harness(options)
	local r = Sender.start(d)
	assert(r.phase == "movement_sender_started")
	if body ~= false then
		assert(r.activate(body or {}))
	end
	return r, o
end

return function(suite: Verify.Harness)
	local t = Bdd.create(suite)
	local describe, it, expect = t.describe, t.it, t.expect
	local equal = Spec.equal
	describe("movement sender", function()
		it("echoes the acknowledged body epoch and clears held movement when placement invalidates it", function()
			local body = {}
			local r, o = boot(nil, body)
			local init = o.sent[1]
			expect(init.epoch):toBeNil()
			o.ack(7, init.sequence, init.intent.x, init.intent.z, 1)
			o.act(1, 0)
			local held = o.sent[#o.sent]
			equal({ held.epoch, held.intent }, { 7, { x = 1, z = 0 } })
			o.ack(8, held.sequence, 0, 0, 1)
			o.now(11)
			o.step()
			expect(o.sent[#o.sent]):toBe(held)
			o.ack(7, held.sequence, held.intent.x, held.intent.z, 99)
			expect(r.activate(body)):toBe(true)
			local handshake = o.sent[#o.sent]
			local rows = {
				{ 7, handshake.sequence, handshake.intent.x, handshake.intent.z, 99 },
				{ 8, held.sequence, 0, 0, 99 },
				{ 8, handshake.sequence, handshake.intent.x, handshake.intent.z, 1 },
				{ 8, handshake.sequence, 1, 0, 2 },
			}
			for i, row in rows do
				o.ack(row[1], row[2], row[3], row[4], row[5])
				o.now(11 + i * 0.1)
				o.act(1, 0)
				local nonzero = o.sent[#o.sent]
				expect(nonzero.epoch):toBeNil()
				o.ack(8, nonzero.sequence, nonzero.intent.x, nonzero.intent.z, 99)
				o.act(0, 0)
				expect(o.sent[#o.sent].epoch):toBeNil()
			end
			o.ack(8, handshake.sequence, handshake.intent.x, handshake.intent.z, 2)
			o.now(11.5)
			o.act(0, 1)
			local result = o.sent[#o.sent]
			equal({ result.epoch, result.intent }, { 8, { x = 0, z = -1 } })
			r.stop()
		end)
		it(
			"keeps diagonal travel admitted beyond the pending bound when Vector3 acknowledgements round to float32",
			function()
				local _, o = boot()
				local wire = buffer.create(4)
				local function f32(v: number)
					buffer.writef32(wire, 0, v)
					return buffer.readf32(wire, 0)
				end
				for _ = 1, 128 do
					expect(o.act(1, 1)):toBe(true)
					local p = o.sent[#o.sent]
					o.ack(1, p.sequence, f32(p.intent.x), f32(p.intent.z), p.sequence)
				end
				equal({ o.enabled[#o.enabled], o.has("movement_acknowledged") }, { true, true })
			end
		)
		it("rejects an adjacent float32 intent rather than allowing a numeric tolerance", function()
			local _, o = boot()
			o.act(1, 1)
			local d = 0.7071067690849304
			o.ack(1, 2, d - 2 ^ -24, -d, 2)
			expect(o.has("movement_acknowledged")):toBe(false)
			o.ack(1, 2, d, -d, 2)
			expect(o.has("movement_acknowledged")):toBe(true)
		end)
		it("releases function and method-backed subscriptions once", function()
			local d, o = harness()
			d.heartbeat.connect = function()
				return function()
					table.insert(o.conns, "heartbeat")
				end
			end
			d.remote.connect = function()
				return setmetatable({}, {
					__index = {
						Disconnect = function()
							table.insert(o.conns, "ack")
						end,
					},
				})
			end
			local s = Sender.start(d)
			assert(s.phase == "movement_sender_started")
			expect(s.stop().phase):toBe("movement_sender_stopped")
			s.stop()
			equal(o.conns, { "action", "heartbeat", "ack" })
		end)
		it("compensates partial connection acquisition", function()
			local d, o = harness({ actionThrows = true })
			equal(Sender.start(d), { phase = "movement_sender_refused", reason = "action_connection_invalid" })
			equal(o.conns, { "heartbeat", "ack" })
		end)
		it("contains cleanup throws and returns one stable stop receipt", function()
			local r, o = boot({ disconnectThrows = "heartbeat" })
			local first, second = r.stop(), r.stop()
			equal(
				{ first, first.phase, o.conns },
				{ second, "movement_sender_stop_failed", { "action", "heartbeat", "ack" } }
			)
		end)
		it("sends an initial zero handshake, normalizes action vectors, and resends only held movement", function()
			local r, o = boot(nil, { body = 1 })
			equal(
				{ r.phase, o.enabled, o.sent[1] },
				{ "movement_sender_started", { false, true }, { intent = { x = 0, z = 0 }, sequence = 1, sentAt = 10 } }
			)
			equal({ o.act(3, -4), o.sent[2].intent }, { true, { x = 0.6, z = 0.8 } })
			o.now(10.02)
			o.step()
			expect(#o.sent):toBe(2)
			o.now(10.1)
			o.step()
			equal({ #o.sent, o.act(0, 0), o.act(-1, 0), #o.sent }, { 3, true, true, 4 })
			o.now(10.2)
			o.step()
			equal({ #o.sent, o.sent[5].intent }, { 5, { x = -1, z = 0 } })
		end)
		it(
			"marks readiness, one nonzero send, its exact acknowledgement, and only a post-nonzero zero acknowledgement",
			function()
				local _, o = boot()
				o.ack(1, 1, 0, 0, 1)
				expect(o.act(1, 0)):toBe(true)
				o.ack(1, 2, 1, 0, 2)
				expect(o.act(0, 0)):toBe(true)
				o.ack(1, 3, 0, 0, 3)
				equal(o.marks, {
					"movement_input_ready",
					"movement_intent_sent",
					"movement_acknowledged",
					"movement_release_acknowledged",
				})
			end
		)
		it("marks covered nonzero intent before a cumulative release acknowledgement", function()
			local _, o = boot()
			equal({ o.act(1, 0), o.act(0, 0) }, { true, true })
			o.ack(1, 3, 0, 0, 1)
			o.ack(1, 3, 0, 0, 2)
			equal(o.marks, {
				"movement_input_ready",
				"movement_intent_sent",
				"movement_acknowledged",
				"movement_release_acknowledged",
			})
		end)
		it("does not acknowledge movement for zero-only, malformed, stale, or duplicate acknowledgements", function()
			local _, o = boot()
			o.ack(1, 1, 0, 0, 1, true)
			o.ack(1, 1, 0, 0, 1)
			expect(o.act(0, 0)):toBe(true)
			o.ack(1, 2, 0, 0, 2)
			o.ack(1, 1, 0, 0, 3)
			o.ack(1, 2, 0, 0, 3)
			equal(o.marks, { "movement_input_ready" })
		end)
		it("contains observability failures without changing movement authority", function()
			local _, o = boot({ markThrows = true })
			expect(o.act(1, 0)):toBe(true)
			o.ack(1, 2, 1, 0, 1)
			equal(o.sent[2].intent, { x = 1, z = 0 })
		end)
		it(
			"binds acknowledgements to a known sent intent and monotonically advancing server epoch, sequence, and count",
			function()
				local first, second = {}, {}
				local r, o = boot(nil, first)
				o.ack(1, 1, 0, 0, 1)
				o.act(1, 0)
				o.ack(1, 2, 1, 0, 2)
				o.ack(1, 2, 1, 0, 3)
				r.revoke(first)
				r.activate(second)
				local handshake = o.sent[#o.sent]
				expect(handshake.sequence):toBe(4)
				o.ack(1, handshake.sequence, 0, 0, 4)
				o.ack(2, handshake.sequence, 0, 0, 1)
				o.ack(2, 999, 0, 0, 2)
				r.stop()
				equal(o.conns, { "action", "heartbeat", "ack" })
			end
		)
		it("contains malformed acknowledgements without changing the active sender", function()
			local _, o = boot()
			o.ack(1, 1, 0, 0, 1, true)
			o.ack(1, 1, math.huge, 0, 1)
			equal({ #o.sent, o.act(0, 1), #o.sent }, { 1, true, 2 })
		end)
		it(
			"fails closed after a nonzero send when ordinary input, clock, camera, or world mapping is invalid",
			function()
				local cases: { { why: string, key: string?, cam: boolean?, sample: unknown? } } = {
					{ why = "sample_invalid", sample = { x = math.huge, y = 0 } },
					{ why = "clock_invalid", key = "clock" },
					{ why = "camera_invalid", key = "camera" },
					{ why = "camera_invalid", cam = true },
					{ why = "resend_invalid", key = "resend" },
					{ why = "resend_invalid", key = "badResend" },
				}
				for _, f in cases do
					for _, hb in { false, true } do
						if hb and f.why == "sample_invalid" then
							continue
						end
						local _, o = boot()
						o.act(1, 0)
						if f.key == "clock" then
							o.cfg.clockThrows = true
						elseif f.key == "camera" then
							o.cfg.cameraThrows = true
						elseif f.cam then
							o.cfg.camera = { look = { x = 0, z = 0 }, up = { x = 0, z = 0 }, extra = true }
						elseif f.key == "resend" then
							o.cfg.resendThrows = true
						elseif f.key == "badResend" then
							o.cfg.resendInvalid = true
						end
						if hb then
							o.step()
						else
							expect(o.rawAct(f.sample or { x = 1, y = 0 })):toBe(false)
						end
						local last, prev = o.attempts[#o.attempts], o.events[#o.events - 1]
						local g = {
							o.has("movement_refused_" .. f.why),
							o.enabled[#o.enabled],
							last.intent,
							prev.kind,
							prev.value,
						}
						equal(g, { true, false, { x = 0, z = 0 }, "enabled", false })
						if f.why == "clock_invalid" then
							expect(last.sentAt):toBe(10)
						end
						local n = #o.attempts
						o.act(1, 0)
						o.step()
						expect(#o.attempts):toBe(n)
					end
				end
			end
		)
		it("attempts terminal zero when an ordinary remote send returns false or throws", function()
			for _, th in { false, true } do
				local _, o = boot()
				o.cfg.sendFalse, o.cfg.sendThrows = not th, th
				local ok = o.act(1, 0)
				local g = {
					ok,
					o.has("movement_refused_send_refused"),
					o.enabled[#o.enabled],
					o.attempts[#o.attempts].intent,
				}
				equal(g, { false, true, false, { x = 0, z = 0 } })
			end
		end)
		it("disables before best-effort zero on revocation and leaves late callbacks inert", function()
			local body = {}
			local r, o = boot(nil, body)
			equal(
				{ r.revoke(body), o.enabled, o.sent[#o.sent].intent, o.act(1, 0) },
				{ true, { false, true, false }, { x = 0, z = 0 }, false }
			)
			local n = #o.sent
			r.stop()
			o.act(1, 0)
			o.step()
			o.ack(1, 1, 0, 0, 1)
			expect(#o.sent):toBe(n)
		end)
		it(
			"coalesces unacknowledged bursts and retains the latest heading after a stale ledger acknowledgement",
			function()
				local _, o = boot()
				for _ = 1, 63 do
					expect(o.act(1, 0)):toBe(true)
				end
				expect(#o.sent):toBe(2)
				o.ack(1, 2, 1, 0, 1)
				for _ = 1, 63 do
					expect(o.act(0, 1)):toBe(true)
				end
				o.ack(1, 1, 0, 0, 2)
				o.now(10.1)
				o.step()
				local g = { #o.sent, o.sent[3].intent, o.has("movement_refused_pending_limit"), o.enabled[#o.enabled] }
				equal(g, { 3, { x = 0, z = -1 }, false, true })
			end
		)
		it("reclaims sends the server never answers so an unanswered walk cannot wedge the sender forever", function()
			local _, o = boot()
			for i = 1, 200 do
				o.now(10 + i * 0.05)
				expect(o.act(1, 0)):toBe(true)
			end
			equal({ o.has("movement_refused_pending_limit"), o.enabled[#o.enabled] }, { false, true })
		end)
	end)
end
