--!strict

local Bdd = require("@verify/src/bdd")
local Lease = require("./character-lease")
local LeaseStore = require("./character-lease-store")
local Result = require("../../kernel/result")
local Scene = require("../../../tools/fixtures/character-leases")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local ID, SESSION_A, ACQUISITION_A, SESSION_B, ACQUISITION_B =
	"actor-a", "session-a", "acquire-a", "session-b", "acquire-b"
local function idFn(v: unknown): unknown
	return v
end
local function config(ch: number?, z: number?, s: number?): Lease.Config
	return {
		schemaVersion = 7,
		maxRevision = 100,
		maxTime = 10000,
		maxFence = 100,
		characterIdLimit = ch or 32,
		zoneIdLimit = z or 16,
		sessionIdLimit = s or 32,
		acquisitionIdLimit = 32,
		operationIdLimit = 32,
		fingerprintLimit = 64,
		migrate = idFn,
	}
end
local baseRec = Lease.create(config())
local function own(cid: string?, rev: number?, exp: number?, sid: string?, aid: string?): Lease.Record
	local o = assert((baseRec.create(cid or ID)))
	o.revision, o.sessionId, o.acquisitionId, o.expiresAt = rev or 4, sid or SESSION_A, aid or ACQUISITION_A, exp or 280
	return o
end
local function retRec(): Lease.Record
	local r = own()
	r.retirement = { operationId = "retire-a", fingerprint = "identity", fence = 3, retiredAtUnix = 900 }
	return r
end
local function free(rev: number): Lease.Record
	local o = assert((baseRec.create(ID)))
	o.revision = rev
	return o
end
local function witness(n: number, o: string?, f: string?, c: string?): Lease.Witness
	return {
		characterId = c or ID,
		operationId = o or "retire-a",
		fingerprint = f or "identity",
		fence = n,
		atUnix = 900,
	}
end
local function claim(n: number, r: number?, s: string?, a: string?): Lease.Claim
	return {
		characterId = ID,
		sessionId = s or SESSION_A,
		acquisitionId = a or ACQUISITION_A,
		revision = r or 4,
		fence = n,
		atUnix = 900,
	}
end
local function keyFor(id: string): string
	return "lease/" .. id
end
local function noRead(): Result.Result<unknown>
	error("unexpected readback")
end
local function port(
	rd: (string) -> Result.Result<unknown>,
	up: (string, (unknown) -> unknown) -> Result.Result<unknown>
): LeaseStore.Store
	return { read = rd, update = up }
end
local function ans(out: Result.Result<unknown>): LeaseStore.Store
	return port(noRead, Spec.always(out))
end
local function unexplained(): Result.Result<unknown>
	local empty: { string } = {}
	return Result.fail(empty[1])
end
local function counted(inner: LeaseStore.Store)
	local c = { r = 0, u = 0 }
	return port(function(k)
		c.r += 1
		return inner.read(k)
	end, function(k, tx)
		c.u += 1
		return inner.update(k, tx)
	end),
		c
end
local function settle(seed: (string, unknown) -> (), r: LeaseStore.API, state: LeaseStore.Store, a: number, b: number)
	for i = a, b do
		local id = "other-" .. i
		seed(keyFor(id), own(id))
		assert(r.release(state, keyFor, id, SESSION_A, ACQUISITION_A, 4).ok)
	end
end
local function silent(r: Lease.API, create: ((string) -> (Lease.Record?, string?))?): Lease.API
	return {
		SCHEMA_VERSION = r.SCHEMA_VERSION,
		MAX_REVISION = r.MAX_REVISION,
		MAX_TIME = r.MAX_TIME,
		MAX_FENCE = r.MAX_FENCE,
		retirementOf = r.retirementOf,
		arrivalOf = r.arrivalOf,
		copy = function(v: unknown): (Lease.Record?, string?)
			return (r.copy(v)), nil
		end,
		create = create or r.create,
		equal = r.equal,
		witness = r.witness,
		claim = r.claim,
		retire = r.retire,
		restore = r.restore,
		arrive = r.arrive,
		retired = r.retired,
	}
end
local function valueOf(r: LeaseStore.Outcome): Lease.Record
	assert(r.ok, if not r.ok then r.reason else nil)
	return r.value
end
local function raw(state: LeaseStore.Store): unknown
	return Result.unwrap(state.read(keyFor(ID)))
end
local function acquire(r: LeaseStore.API, state: LeaseStore.Store, s: string?, a: string?, now: number?, ttl: number?)
	return r.acquire(state, keyFor, ID, s or SESSION_A, a or ACQUISITION_A, now or 100, ttl or 10)
end
local function renew(
	r: LeaseStore.API,
	state: LeaseStore.Store,
	rev: number?,
	now: number?,
	ttl: number?,
	s: string?,
	a: string?
)
	return r.renew(state, keyFor, ID, s or SESSION_A, a or ACQUISITION_A, rev or 4, now or 100, ttl or 180)
end
local function release(r: LeaseStore.API, state: LeaseStore.Store, rev: number?, s: string?, a: string?, id: string?)
	return r.release(state, keyFor, id or ID, s or SESSION_A, a or ACQUISITION_A, rev or 4)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it = test.describe, test.it
	local is = Spec.is
	local equal = Spec.equal
	local function fail(r: LeaseStore.Outcome, why: string)
		is(r.ok, false, r.value, nil, r.reason, why)
	end
	local function fresh(v: unknown?)
		local scene = Scene.new(config())
		if v ~= nil then
			scene.seed(keyFor(ID), v)
		end
		return scene, scene.repository, scene.store
	end
	local function checkCase(
		run: (
			LeaseStore.API,
			LeaseStore.Store,
			number,
			string?,
			string?,
			string?
		) -> LeaseStore.Outcome,
		why: string,
		v: unknown,
		revs: { number },
		s: string?,
		q: string?
	)
		for _, rev in revs do
			local _, r, state = fresh(v)
			fail(run(r, state, rev, s, q), why)
			equal(raw(state), v)
		end
	end

	describe("character lease store", function()
		it("refuses a rival from the stored lease without an update or a write", function()
			local cases: { { v: Lease.Record, why: string } } = {
				{ v = own(), why = "lease_held" },
				{ v = retRec(), why = "character_retired" },
				{ v = free(100), why = "revision_max" },
				{ v = own("actor-b"), why = "identity_mismatch" },
			}
			for _, c in cases do
				local scene, r, state = fresh(c.v)
				local p, countOf = counted(state)
				local w, result = scene.writes(), acquire(r, p, SESSION_B, ACQUISITION_B)
				fail(result, c.why)
				is(result.takeoverPrior, nil, countOf.r, 1, countOf.u, 0, scene.writes(), w)
				equal(raw(state), c.v)
			end
		end)
		it("leaves the decision to the update when the read fails, throws or would grant", function()
			local _, r, state = fresh(own())
			local missing: { Result.Result<unknown> } = {}
			local readers: { (string) -> Result.Result<unknown> } = {
				Spec.always(Result.fail("read_unavailable")),
				noRead,
				function()
					return missing[1]
				end,
				Spec.always(Result.ok(nil)),
				Spec.always(Result.ok("corrupt")),
				Spec.always(Result.ok(free(4))),
			}
			for _, rd in readers do
				local p, countOf = counted(port(rd, state.update))
				fail(acquire(r, p, SESSION_B, ACQUISITION_B), "lease_held")
				is(countOf.r, 1, countOf.u, 1)
			end
			equal(raw(state), own())
			local p, countOf = counted(state)
			local taken = acquire(r, p, SESSION_B, ACQUISITION_B, 280, 10)
			assert(taken.ok)
			is(taken.value.revision, 5, assert(taken.takeoverPrior).sessionId, SESSION_A, countOf.r, 1, countOf.u, 1)
			local stale, scnt = counted(port(Spec.always(Result.ok(own())), state.update))
			is(acquire(r, stale, "session-c", "acquire-c").reason, "lease_held", scnt.u, 0)
		end)
		it("keeps the refusal its update decided when the holder's liveness changes before readback", function()
			local _, r, state = fresh(own())
			local asked = 0
			fail(
				r.acquire(port(noRead, state.update), keyFor, ID, SESSION_B, ACQUISITION_B, 100, 10, function()
					asked += 1
					return asked == 1
				end),
				"lease_held"
			)
			is(asked, 2)
			equal(raw(state), own())
		end)
		it("reports a lease its record policy refuses as an invalid record, not a store failure", function()
			local cases: { { ch: number?, z: number?, s: number?, zId: string? } } =
				{ { ch = 4 }, { s = 4 }, { z = 2, zId = "hall" } }
			for _, c in cases do
				local scene, _, state = fresh()
				local l = LeaseStore.create({
					record = Lease.create(config(c.ch, c.z, c.s)),
					identityLimit = 32,
					zoneIdLimit = 16,
				})
				fail(l.acquire(state, keyFor, ID, SESSION_A, ACQUISITION_A, 100, 10, nil, nil, c.zId), "record_invalid")
				is(scene.writes(), 0)
			end
		end)
		it("names an undecodable record and an unexplained store failure the same way in every operation", function()
			local scene, r, state = fresh("corrupt")
			local q = LeaseStore.create({ record = silent(scene.record), identityLimit = 32, zoneIdLimit = 16 })
			is(acquire(q, state).reason, "record_invalid", renew(q, state, 4, 100, 10).reason, "record_invalid")
			is(release(q, state).reason, "record_invalid")
			local closed = silent(scene.record, function(): (Lease.Record?, string?)
				return nil, "create_refused"
			end)
			local shut = LeaseStore.create({ record = closed, identityLimit = 32, zoneIdLimit = 16 })
			is(shut.acquire(state, keyFor, "actor-b", SESSION_A, ACQUISITION_A, 100, 10).reason, "create_refused")
			local m = ans(unexplained())
			is(acquire(r, m).reason, "store_failure", renew(r, m, 4, 100, 10).reason, "store_failure")
			is(release(r, m).reason, "store_failure", r.retire(m, keyFor, witness(3)).reason, "store_failure")
			is(r.restore(m, keyFor, witness(3)).reason, "store_failure")
			is(r.arrive(m, keyFor, claim(3)).reason, "store_failure")
			scene.seed(keyFor(ID), own())
			local b = port(unexplained, state.update)
			is(acquire(r, b).reason, "store_failure", r.retire(b, keyFor, witness(3)).ok, true)
			is(r.retire(b, keyFor, witness(3)).reason, "store_failure")
		end)
		it("renews the exact holder to the requested expiry one revision later", function()
			local source = own()
			local _, r, state = fresh(source)
			local got = renew(r, state, 4, 279, 9721)
			assert(got.ok)
			local exp = own(ID, 5, 10000)
			is(got.reason, nil, got.takeoverPrior, nil)
			equal({ got.value, raw(state), source }, { exp, exp, own() })
			is(renew(r, state, 5, 279, 9722).reason, "time_invalid")
			is(renew(r, state, 4, 279, 9720).reason, "lease_stale")
			equal({ valueOf(renew(r, state, 4, 279, 9721)), raw(state) }, { exp, exp })
		end)
		it("answers a late duplicate renewal as stale and keeps a storage fault for its own write", function()
			local scene, r, state = fresh(own())
			local first = valueOf(renew(r, state, 4, 100, 200))
			is(first.revision, 5, first.expiresAt, 300)
			equal({ valueOf(renew(r, state, 4, 100, 200)), valueOf(renew(r, state, 4, 150, 150)) }, { first, first })
			for _, late in { { 150, 200 }, { 100, 100 }, { 400, 200 } } do
				fail(renew(r, state, 4, late[1], late[2]), "lease_stale")
			end
			equal(raw(state), first)
			local forging = port(state.read, function(k, tx)
				local f = assert((scene.record.copy(Result.unwrap(state.update(k, tx)))))
				f.expiresAt += 1
				return Result.ok(f)
			end)
			is(renew(r, forging, 5, 100, 250).reason, "readback_mismatch")
			is(assert((scene.record.copy(raw(state)))).expiresAt, 350)
		end)
		it("maps every refused renewal to its reason without changing the record", function()
			local function run(r: LeaseStore.API, state: LeaseStore.Store, rev: number, s: string?, q: string?)
				return renew(r, state, rev, 110, 180, s, q)
			end
			checkCase(run, "lease_missing", nil, { 4 })
			checkCase(run, "record_invalid", "corrupt", { 4 })
			checkCase(run, "character_retired", retRec(), { 4 })
			checkCase(run, "identity_mismatch", own("actor-b"), { 4 })
			checkCase(run, "lease_not_owned", own(), { 4 }, SESSION_B)
			checkCase(run, "lease_not_owned", own(), { 4 }, nil, ACQUISITION_B)
			checkCase(run, "lease_not_owned", free(4), { 4 })
			checkCase(run, "lease_stale", own(), { 3, 2, 5 })
			checkCase(run, "lease_expired", own(ID, 4, 100), { 4 })
			checkCase(run, "revision_max", own(), { 99, 100 })
			checkCase(run, "revision_invalid", own(), { 101, -1, 0.5 })
			local _, r = fresh()
			is(renew(r, ans(Result.fail("offline"))).reason, "offline")
			is(renew(r, ans(Result.fail("callback_cancelled"))).reason, "store_failure")
			is(renew(r, ans(Result.ok(nil))).reason, "record_invalid")
			is(renew(r, ans(Result.ok(own(ID, 5, 999)))).reason, "lease_stale")
			is(renew(r, ans(Result.ok(own()))).reason, "readback_mismatch")
		end)
		it("settles a replayed release for the holder that freed the lease and refuses a bystander", function()
			local _, r, state = fresh(own())
			assert(release(r, state).ok)
			local replay = release(r, state)
			assert(replay.ok)
			is(replay.reason, nil)
			equal(replay.value, free(5))
			for _, b in { { SESSION_B, ACQUISITION_B }, { SESSION_B, ACQUISITION_A }, { SESSION_A, ACQUISITION_B } } do
				fail(release(r, state, 4, b[1], b[2]), "lease_not_owned")
			end
			is(release(r, state, 3).reason, "lease_not_owned", release(r, state, 5).reason, "lease_not_owned")
			equal(raw(state), free(5))
			assert(release(r, state).ok)
		end)
		it("settles the holder's retry of a release whose commit was reported as a failure", function()
			local _, r, base = fresh(own())
			local lost = true
			local state = port(base.read, function(k, tx)
				local committed = base.update(k, tx)
				if lost then
					lost = false
					return Result.fail("offline")
				end
				return committed
			end)
			is(release(r, state).reason, "offline")
			is(release(r, state, 4, SESSION_B, ACQUISITION_B).reason, "lease_not_owned")
			equal({ raw(state), valueOf(release(r, state)) }, { free(5), free(5) })
		end)
		it("keeps the proof of a release to the repository, store port and key that saw the holder", function()
			local scene, r, state = fresh(own())
			scene.seed(keyFor("actor-b"), own("actor-b"))
			assert(release(r, state).ok)
			local other = LeaseStore.create({ record = scene.record, identityLimit = 32, zoneIdLimit = 16 })
			is(release(other, state).reason, "lease_not_owned")
			is(release(r, port(state.read, state.update)).reason, "lease_not_owned")
			assert(release(other, state, 4, SESSION_A, ACQUISITION_A, "actor-b").ok)
			is(release(r, state, 4, SESSION_A, ACQUISITION_A, "actor-b").reason, "lease_not_owned")
			assert(release(other, state, 4, SESSION_A, ACQUISITION_A, "actor-b").ok)
			assert(release(r, state).ok)
		end)
		it("refuses a release it saw proposed only at an earlier revision", function()
			local scene, r, base = fresh(own())
			local dropped = false
			local state = port(base.read, function(k, tx)
				if not dropped then
					dropped = true
					tx(Result.unwrap(base.read(k)))
					return Result.fail("offline")
				end
				return base.update(k, tx)
			end)
			is(release(r, state).reason, "offline")
			equal(raw(state), own())
			assert(renew(r, state).ok)
			local other = LeaseStore.create({ record = scene.record, identityLimit = 32, zoneIdLimit = 16 })
			assert(release(other, state, 5).ok)
			is(release(r, state, 5).reason, "lease_not_owned")
			equal(raw(state), free(6))
		end)
		it("judges a retried callback by its last run and by every holder it saw", function()
			local _, r = fresh()
			local function retry(a: Lease.Record, b: Lease.Record)
				return port(noRead, function(_k, tx)
					tx(a)
					return Result.ok(tx(b))
				end)
			end
			is(renew(r, retry(own(), own(ID, 5, 999))).reason, "lease_stale")
			equal(valueOf(release(r, retry(own(), free(5)))), free(5))
			is(release(r, retry(own(ID, 4, 280, SESSION_B, ACQUISITION_B), free(5))).reason, "lease_not_owned")
			local won = acquire(r, retry(own(), free(4)), SESSION_B, ACQUISITION_B)
			assert(won.ok)
			is(won.value.revision, 5, won.takeoverPrior, nil)
			local lastRuns: { unknown } = { free(4), "corrupt" }
			for _, last in lastRuns do
				local f = port(noRead, function(_k, tx)
					tx(own())
					tx(last)
					return Result.ok(free(4))
				end)
				is(acquire(r, f, SESSION_B, ACQUISITION_B).reason, "readback_mismatch")
			end
		end)
		it("remembers a holder's release through at least 1024 later releases and at most 2047", function()
			for _, prefix in { 0, 1023 } do
				local scene, r, state = fresh()
				if prefix > 0 then
					settle(scene.seed, r, state, 1, prefix)
				end
				scene.seed(keyFor(ID), own())
				assert(release(r, state).ok)
				settle(scene.seed, r, state, prefix + 1, 2047)
				assert(release(r, state).ok)
				settle(scene.seed, r, state, 2048, 2048)
				is(release(r, state).reason, "lease_not_owned")
				equal(raw(state), free(5))
			end
		end)
		it("settles the release it applied itself however many other releases finish first", function()
			local scene, r, base = fresh(own())
			local crowded, state = false, base
			state = port(base.read, function(k, tx)
				local committed = base.update(k, tx)
				if not crowded then
					crowded = true
					settle(scene.seed, r, state, 1, 2048)
				end
				return committed
			end)
			equal(valueOf(release(r, state)), free(5))
			is(release(r, state).reason, "lease_not_owned")
		end)
		it("maps every refused release to its reason without changing the record", function()
			checkCase(release, "lease_missing", nil, { 4 })
			checkCase(release, "record_invalid", "corrupt", { 4 })
			checkCase(release, "identity_mismatch", own("actor-b"), { 4 })
			checkCase(release, "lease_not_owned", own(), { 4 }, SESSION_B)
			checkCase(release, "lease_not_owned", own(), { 4 }, nil, ACQUISITION_B)
			checkCase(release, "lease_stale", own(), { 3, 5 })
			checkCase(release, "revision_invalid", own(), { 101, -1, 0.5 })
			local _, r = fresh()
			is(release(r, ans(Result.fail("offline")), 100).reason, "offline")
			is(release(r, ans(Result.fail("callback_cancelled")), 100).reason, "store_failure")
			is(release(r, ans(Result.ok(nil)), 100).reason, "readback_mismatch")
			is(release(r, ans(Result.ok("corrupt")), 100).reason, "readback_mismatch")
			is(release(r, ans(Result.ok(own(ID, 100))), 100).reason, "revision_max")
			is(release(r, ans(Result.ok(free(5)))).reason, "lease_not_owned")
		end)
		it("refuses invalid, stale, foreign and conflicting retirement transitions", function()
			local scene, r, state = fresh()
			local bad: LeaseStore.Store, malformed: { unknown } =
				ans(Result.fail("unreachable")),
				{ false, "witness", {}, claim(3), witness(0), witness(101), witness(1.5) }
			for _, v in malformed do
				is(r.retire(bad, keyFor, v).reason, "witness_invalid")
				is(r.restore(bad, keyFor, v).reason, "witness_invalid")
			end
			is(r.retire(bad, keyFor, nil).reason, "witness_invalid")
			assert(r.retire(state, keyFor, witness(5)).ok)
			local w, forged, stranger = scene.writes(), witness(5, nil, "forged"), witness(6, nil, nil, "actor-b")
			is(r.retire(state, keyFor, forged).reason, "receipt_conflict")
			is(r.retire(state, keyFor, witness(4)).reason, "stale_fence")
			is(r.retire(state, keyFor, witness(5, "retire-b")).reason, "stale_fence")
			is(r.restore(state, keyFor, witness(5, "retire-b")).reason, "retirement_not_owned")
			is(r.restore(state, keyFor, forged).reason, "receipt_conflict")
			is(r.restore(state, keyFor, witness(4)).reason, "stale_fence")
			is(r.retire(state, Spec.always(keyFor(ID)), stranger).reason, "identity_mismatch")
			is(scene.record.retired(raw(state)), true, scene.writes(), w)
			local settled, foreign =
				assert((scene.record.retire(nil, witness(5)))), assert((scene.record.retire(nil, stranger)))
			local outs: { { o: Result.Result<unknown>, why: string } } = {
				{ o = Result.fail("offline"), why = "offline" },
				{ o = Result.fail("callback_cancelled"), why = "store_failure" },
				{ o = Result.ok(nil), why = "record_invalid" },
				{ o = Result.ok(foreign), why = "identity_mismatch" },
			}
			for _, c in outs do
				is(r.retire(ans(c.o), keyFor, witness(5)).reason, c.why)
				is(r.restore(ans(c.o), keyFor, witness(5)).reason, c.why)
			end
			is(r.retire(ans(Result.ok(free(0))), keyFor, witness(5)).reason, "retirement_conflict")
			is(r.restore(ans(Result.ok(settled)), keyFor, witness(5)).reason, "retirement_conflict")
		end)
		it("records an arrival only for the exact holder below its acquired revision", function()
			local scene, r, state = fresh(own())
			local proof = claim(3)
			local arrived = valueOf(r.arrive(state, keyFor, proof))
			equal(
				arrived.arrival,
				{ sessionId = SESSION_A, acquisitionId = ACQUISITION_A, fence = 3, arrivedAtUnix = 900 }
			)
			is(arrived.revision, 4)
			equal(proof, claim(3))
			local w = scene.writes()
			equal(r.arrive(state, keyFor, claim(3)).value, arrived)
			is(scene.writes(), w, r.arrive(state, keyFor, claim(2)).reason, "stale_fence")
			is(r.arrive(state, keyFor, claim(4)).reason, "fence_unacquired")
			is(r.arrive(state, keyFor, claim(3, 4, SESSION_B, ACQUISITION_A)).reason, "lease_not_owned")
			is(r.arrive(state, keyFor, claim(3, 4, SESSION_A, ACQUISITION_B)).reason, "lease_not_owned")
			is(r.arrive(state, keyFor, claim(3, 3)).reason, "lease_stale", scene.writes(), w)
			equal(raw(state), arrived)
		end)
	end)
end
