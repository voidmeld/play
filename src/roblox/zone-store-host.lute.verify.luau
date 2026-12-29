--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("../kernel/codec")
local Host = require("./zone-store-host")
local Result = require("../kernel/result")
local Spec = require("../../tools/fixtures/spec")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Tally = { total: number }
type Add = { read amount: number }
type Fault = "none" | "refuse" | "lose_reply" | "raise"
type Handle = Host.Handle<Tally, Add>

local Z, A = "zone-a", "actor-a"
local function copyTally(raw: unknown): (Tally?, string?)
	local r = Value.record(raw, { total = true }, true)
	local total = if r then Value.whole(r.total, 0, 1000) else nil
	return if total then { total = total } else nil, if total then nil else "tally_invalid"
end
local function config(mig: ((unknown) -> unknown)?, pend: number?, step: number?, att: number?): Host.Config<Tally, Add>
	return {
		state = {
			copy = copyTally,
			equal = function(l: Tally, r: Tally)
				return l.total == r.total
			end,
		},
		empty = function(): Tally
			return { total = 0 }
		end,
		apply = function(s: Tally, e: Add): (Tally?, string?)
			assert(e.amount ~= 666, "broken reducer")
			local n = s.total + e.amount
			return if n > 100 then nil else { total = n }, if n > 100 then "tally_full" else nil
		end,
		idLimit = 32,
		pendingLimit = pend or 3,
		journalLimit = 4,
		flushDelay = 5,
		flushesPerStep = step or 2,
		maxAttempts = att or 3,
		backoff = function(n: number)
			return 10 * n
		end,
		migrate = mig,
	}
end
local SERVICE = Host.configure<<Tally, Add>>(config())
local function scene(shared: { [string]: unknown }?, service: Host.Service<Tally, Add>?)
	local data: { [string]: unknown }, dropped: { Host.Dropped<Add> } = shared or {}, {}
	local state: { now: number, fault: Fault, reads: number, writes: number, during: (() -> ())? } =
		{ now = 0, fault = "none", reads = 0, writes = 0 }
	local store = (service or SERVICE).new({
		store = {
			read = function(k: string): Result.Result<unknown>
				state.reads += 1
				return if state.fault == "refuse" then Result.fail("offline") else Codec.copyData(data[k])
			end,
			update = function(k: string, tr: (unknown) -> unknown): Result.Result<unknown>
				state.writes += 1
				if state.during then
					local fn = state.during
					state.during = nil
					fn()
				end
				assert(state.fault ~= "raise", "backend raised")
				if state.fault == "refuse" then
					return Result.fail("offline")
				end
				local following = tr(Result.unwrap(Codec.copyData(data[k])))
				if following == nil then
					return Result.fail("callback_cancelled")
				end
				data[k] = Result.unwrap(Codec.copyData(following))
				if state.fault == "lose_reply" then
					state.fault = "none"
					return Result.fail("reply_lost")
				end
				return Codec.copyData(following)
			end,
		},
		keyFor = function(z: string, s: string)
			return z .. "/" .. s
		end,
		clock = function()
			return state.now
		end,
		wait = function(sec: number)
			state.now += sec
		end,
		dropped = function(e: Host.Dropped<Add>)
			table.insert(dropped, e)
		end,
	})
	return store, state, data, dropped
end
local function open(shared: { [string]: unknown }?)
	local s, state, data, dr = scene(shared)
	s.load(Z, A)
	return s, state, data, dr
end
local function row(data: { [string]: unknown }, k: string?): Value.Raw
	return assert(Value.raw(data[k or "zone-a/actor-a"]))
end
local function subject(s: Handle, id: string, n: number, z: string?, a: string?)
	return s.submit(z or Z, a or A, id, { amount = n })
end
local function fl(s: Handle): number
	return Result.unwrap(s.flush(Z, A)).total
end
local function fr(s: Handle): string?
	return Result.reason(s.flush(Z, A))
end

return function(suite: Verify.Harness)
	local t = Bdd.create(suite)
	local describe, it, expect = t.describe, t.it, t.expect
	local equal = Spec.equal
	describe("zone store host", function()
		it("coalesces events into one write once the flush delay passes", function()
			local s, state, data = scene()
			equal({ Result.unwrap(s.load(Z, A)).total, subject(s, "e1", 2).status }, { 0, "accepted" })
			state.now = 4
			equal(
				{ subject(s, "e2", 3).status, assert(s.read(Z, A)).total, s.step(), s.committed(Z, A, "e1") },
				{ "accepted", 5, 0, false }
			)
			state.now = 5
			equal({ s.step(), state.writes, s.step(), s.committed(Z, A, "e1") }, { 1, 1, 0, true })
			local r = row(data)
			equal({ r.revision, r.journal }, { 1, { "e1", "e2" } })
		end)
		it("replays an event id while pending, once committed and after a reload", function()
			local s, _, data = open()
			subject(s, "e1", 2)
			expect(subject(s, "e1", 2).status):toBe("replayed")
			fl(s)
			expect(subject(s, "e1", 2).status):toBe("replayed")
			local other = open(data)
			equal({ subject(other, "e1", 2).status, assert(other.read(Z, A)).total }, { "replayed", 2 })
		end)
		it("rebases pending events when another server wrote first", function()
			local s1, st1, data, dr1 = open()
			local s2 = open(data)
			subject(s2, "other", 10)
			fl(s2)
			subject(s1, "mine", 1)
			equal({ fl(s1), st1.writes, #dr1, row(data).journal }, { 11, 2, 0, { "other", "mine" } })
		end)
		it("reports an accepted event that no longer applies after a rebase", function()
			local s1, _, data, dr1 = open()
			local s2 = open(data)
			subject(s2, "other", 95)
			fl(s2)
			subject(s1, "large", 50)
			subject(s1, "small", 5)
			local g = { fl(s1), #dr1, dr1[1].eventId, dr1[1].reason, s1.committed(Z, A, "large") }
			equal(g, { 100, 1, "large", "tally_full", false })
		end)
		it("applies an event once when the write lands and its reply is lost", function()
			local s, state, data = open()
			subject(s, "e1", 7)
			state.fault = "lose_reply"
			equal({ fr(s), assert(s.status(Z, A)).pending }, { "reply_lost", 1 })
			equal({ fl(s), state.writes, row(data).revision, s.committed(Z, A, "e1") }, { 7, 1, 1, true })
		end)
		it("backs off after a refused or raised write and keeps the events", function()
			local faults: { Fault } = { "refuse", "raise" }
			for _, fault in faults do
				local s, state, data = open()
				subject(s, "e1", 1)
				state.fault, state.now = fault, 5
				expect(s.step()):toBe(0)
				local cur = assert(s.status(Z, A))
				equal({ cur.failures, cur.reason }, { 1, if fault == "refuse" then "offline" else "store_failed" })
				state.fault, state.now = "none", 14
				expect(s.step()):toBe(0)
				state.now = 15
				equal({ s.step(), assert(s.status(Z, A)).failures, row(data).revision }, { 1, 0, 1 })
			end
		end)
		it("stops after its attempts when every write conflicts", function()
			local s, state, data = open()
			local rounds = 0
			subject(s, "mine", 1)
			local function interfere()
				rounds += 1
				local o = open(data)
				subject(o, "other" .. rounds, 1)
				fl(o)
				state.during = interfere
			end
			state.during = interfere
			equal({ fr(s), state.writes }, { "readback_conflict", 3 })
			state.during = nil
			expect(fl(s)):toBe(4)
		end)
		it("keeps an event submitted while a write is in flight for the next flush", function()
			local s, state, data = open()
			subject(s, "e1", 1)
			state.during = function()
				equal({ subject(s, "e2", 2).status, fr(s) }, { "accepted", "flush_in_progress" })
			end
			equal({ fl(s), row(data).state, assert(s.status(Z, A)).pending }, { 3, { total = 1 }, 1 })
			state.now = 5
			equal({ s.step(), row(data).state }, { 1, { total = 3 } })
		end)
		it("refuses invalid, unknown, rejected and excess events without changing state", function()
			local s = scene()
			equal({ subject(s, "e1", 1).reason, Result.reason(s.load("", A)) }, { "not_loaded", "identity_invalid" })
			s.load(Z, A)
			local g = { subject(s, "", 1).reason, subject(s, "big", 101).reason, subject(s, "bad", 666).reason }
			equal(g, { "event_id_invalid", "tally_full", "apply_failed" })
			for i = 1, 3 do
				subject(s, "e" .. i, 1)
			end
			equal({ subject(s, "e4", 1).reason, assert(s.read(Z, A)).total }, { "pending_full", 3 })
		end)
		it("keeps only the newest ids once the journal is full", function()
			local s, _, data = open()
			for i = 1, 6 do
				subject(s, "e" .. i, 1)
				fl(s)
			end
			equal({ row(data).journal, s.committed(Z, A, "e2") }, { { "e3", "e4", "e5", "e6" }, false })
		end)
		it("flushes the oldest work first within the step budget and keeps identities apart", function()
			local s, state, data = scene()
			for i, p in { { "a", "bc" }, { "ab", "c" }, { "a", "d" } } do
				state.now = i
				s.load(p[1], p[2])
				subject(s, "e1", i, p[1], p[2])
			end
			state.now = 20
			local g = { s.step(), row(data, "a/bc").state, row(data, "ab/c").state, data["a/d"] == nil, s.step() }
			equal(g, { 2, { total = 1 }, { total = 2 }, true, 1 })
		end)
		it("unloads only once every event is saved", function()
			local s, state = open()
			subject(s, "e1", 1)
			state.fault = "refuse"
			equal({ Result.reason(s.unload(Z, A)), subject(s, "e2", 1).status }, { "offline", "accepted" })
			state.fault = "none"
			state.during = function()
				local g = { subject(s, "e3", 1).reason, Result.reason(s.unload(Z, A)), Result.reason(s.load(Z, A)) }
				equal(g, { "unloading", "unloading", "unloading" })
			end
			local g = { Result.unwrap(s.unload(Z, A)).total, s.read(Z, A) == nil, Result.reason(s.unload(Z, A)) }
			equal(g, { 2, true, "not_loaded" })
		end)
		it("drains fresh work at once and reports what the deadline left behind", function()
			local s = scene()
			for _, a in { A, "actor-b" } do
				s.load(Z, a)
				subject(s, "e1", 1, Z, a)
			end
			local dr = s.drain(10)
			local g = { dr.ok, dr.flushed, subject(s, "e2", 1).reason, Result.reason(s.load("zone-b", A)) }
			equal(g, { true, 2, "draining", "draining" })
			local d, dst = open()
			subject(d, "e1", 1)
			dst.fault = "refuse"
			local exp = d.drain(3)
			equal({ exp.reason, exp.remaining, dst.writes }, { "deadline_exceeded", 1, 1 })
		end)
		it("refuses damaged records and reads migrated ones", function()
			local s, _, data = scene({ ["zone-a/actor-a"] = { total = 9 } })
			expect(Result.reason(s.load(Z, A))):toBe("record_invalid")
			local service = Host.configure<<Tally, Add>>(config(function(raw: unknown): unknown
				local r = Value.record(raw, { total = true }, true)
				if not r then
					return raw
				end
				return {
					schemaVersion = 1,
					zoneId = Z,
					subjectId = A,
					revision = 0,
					state = { total = r.total },
					journal = {},
				}
			end))
			local up = scene(data, service)
			expect(Result.unwrap(up.load(Z, A)).total):toBe(9)
			subject(up, "e1", 1)
			equal({ fl(up), row(data).schemaVersion }, { 10, 1 })
			local moved = scene({ ["zone-b/actor-a"] = data["zone-a/actor-a"] })
			expect(Result.reason(moved.load("zone-b", A))):toBe("identity_mismatch")
		end)
		it("refuses a journal too short to prove an uncertain write", function()
			expect(function()
				Host.configure<<Tally, Add>>(config(nil, 5, 1, 1))
			end):toThrow("the zone journal must hold every pending event")
		end)
	end)
end
