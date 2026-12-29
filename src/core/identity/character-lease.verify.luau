--!strict

local Atomic = require("./character-lease-store")
local Bdd = require("@verify/src/bdd")
local Lease = require("./character-lease")
local Result = require("../../kernel/result")
local Scene = require("../../../tools/fixtures/character-leases")
local Spec = require("../../../tools/fixtures/spec")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local C, S, A = "character", "session", "acquisition"
local function idFn(v: unknown): unknown
	return v
end
local function config(schema: number?, mig: ((unknown) -> unknown)?): Lease.Config
	return {
		schemaVersion = schema or 7,
		maxRevision = 100,
		maxTime = 10000,
		maxFence = 100,
		characterIdLimit = 32,
		zoneIdLimit = 16,
		sessionIdLimit = 32,
		acquisitionIdLimit = 32,
		operationIdLimit = 32,
		fingerprintLimit = 64,
		migrate = mig or idFn,
	}
end
local record = Lease.create(config())
local function own(r: number?, e: number?, c: string?): Lease.Record
	local o = assert((record.create(c or C)))
	o.revision, o.sessionId, o.acquisitionId, o.expiresAt = r or 4, S, A, e or 280
	return o
end
local function witness(n: number, o: string?, f: string?, c: string?): Lease.Witness
	return { characterId = c or C, operationId = o or "delete", fingerprint = f or "identity", fence = n, atUnix = 900 }
end
local function claim(n: number, r: number?, s: string?, a: string?, t: number?): Lease.Claim
	local c: Lease.Claim =
		{ characterId = C, sessionId = s or S, acquisitionId = a or A, revision = r or 4, fence = n, atUnix = t or 900 }
	return c
end
local function keyFor(id: string): string
	return "lease:" .. id
end
local function noRead(): Result.Result<unknown>
	error("unexpected readback")
end
local function port(
	rd: (string) -> Result.Result<unknown>,
	up: (string, (unknown) -> unknown) -> Result.Result<unknown>
): Atomic.Store
	return { read = rd, update = up }
end
local function valueOf(r: Atomic.Outcome): Lease.Record
	assert(r.ok, if not r.ok then r.reason else nil)
	return r.value
end
local function raw(state: Atomic.Store): unknown
	return Result.unwrap(state.read(keyFor(C)))
end
local function r2(_a: unknown, b: unknown): unknown
	return b
end
local function acquire(r: Atomic.API, state: Atomic.Store, now: number?, ttl: number?, s: string?, a: string?)
	return r.acquire(state, keyFor, C, s or S, a or A, now or 100, ttl or 180)
end
local function renew(
	r: Atomic.API,
	state: Atomic.Store,
	rev: number?,
	now: number?,
	ttl: number?,
	s: string?,
	a: string?
)
	return r.renew(state, keyFor, C, s or S, a or A, rev or 4, now or 100, ttl or 180)
end
local function release(r: Atomic.API, state: Atomic.Store, rev: number?, s: string?, a: string?)
	return r.release(state, keyFor, C, s or S, a or A, rev or 4)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local is = Spec.is
	local equal = Spec.equal
	local function fail(r: Atomic.Outcome, why: string)
		is(r.ok, false, r.reason, why)
	end
	local function fresh(opts: Scene.Options?)
		local scene = Scene.new(config(), opts)
		return scene, scene.repository, scene.store
	end
	local function copied(p: { [string]: unknown }): unknown
		return r2(record.copy(Spec.rawPatch(own(), p)))
	end

	describe("character lease custody", function()
		it("confirms absent restoration without a write and preserves read refusals", function()
			local scene, r, state = fresh()
			local result = valueOf(r.restore(state, keyFor, witness(1)))
			is(result.retirement, false, result.sessionId, nil, scene.writes(), 0, raw(state), nil)
			fail(
				r.restore(port(Spec.always(Result.fail("read_unavailable")), state.update), keyFor, witness(1)),
				"read_unavailable"
			)
			is(scene.writes(), 0)
		end)
		it("refuses absent restoration when the uncached read finds a concurrent retirement", function()
			local scene, r, state = fresh()
			local foreign = assert((scene.record.retire(nil, witness(2, "other"))))
			local race = port(function(k)
				scene.seed(k, foreign)
				return state.read(k)
			end, state.update)
			fail(r.restore(race, keyFor, witness(1)), "readback_mismatch")
			is(scene.writes(), 1)
			equal(raw(state), foreign)
		end)
		it("refuses acquisition when a canceled retry has no durable lease", function()
			local scene, r, state = fresh({ rerun = true })
			fail(acquire(r, state), "readback_mismatch")
			is(scene.writes(), 0, raw(state), nil)
		end)
		it("refuses retirement when a canceled retry has not stored the witness", function()
			local scene, r, state = fresh({ rerun = true })
			scene.seed(keyFor(C), assert((scene.record.create(C))))
			fail(r.retire(state, keyFor, witness(1)), "readback_mismatch")
			is(scene.writes(), 1, assert((scene.record.copy(raw(state)))).retirement, false)
		end)
		it("retains a read refusal when an observed acquisition replay cannot be confirmed", function()
			local scene, r, state = fresh()
			scene.seed(keyFor(C), own())
			fail(acquire(r, port(Spec.always(Result.fail("read_unavailable")), state.update)), "read_unavailable")
			is(scene.writes(), 1)
		end)
		it("uses supplied schemas and bounds and returns detached records", function()
			local source = own()
			local c = assert((record.copy(source)))
			is(record.equal(source, c), true)
			c.revision = 5
			is(source.revision, 4, record.equal(source, c), false)
			local e = assert((record.create("new")))
			is(e.schemaVersion, 7, e.revision, 0, e.retirement, false, e.arrival, false)
			for _, rev in { -1, 0.5, 101, math.huge, math.nan } do
				is((record.copy(own(rev))), nil)
			end
			is((record.create(string.rep("x", 33))), nil)
		end)
		it("refuses erased slots, inconsistent owners and unapproved schemas", function()
			for _, f in { "retirement", "arrival" } do
				is(copied({ [f] = Spec.NIL }), f .. "_absent")
			end
			for v = 1, 8 do
				if v ~= 7 then
					is(copied({ schemaVersion = v }), "schema_unsupported")
				end
			end
			is(copied({ acquisitionId = Spec.NIL }), "lease_invalid")
		end)
		it("keeps migration in the caller and still validates the projected result", function()
			local mig = Lease.create(config(9, function(v)
				local m = Value.raw(v)
				if m ~= nil and m.schemaVersion == 7 then
					m.schemaVersion = 9
				end
				return m
			end))
			local prior = own()
			is(assert((mig.copy(prior))).schemaVersion, 9, prior.schemaVersion, 7)
			is(r2(mig.copy(Spec.rawPatch(prior, { arrival = Spec.NIL }))), "arrival_absent")
		end)
		it("rejects unknown fields, empty owners and inconsistent unowned expiry", function()
			local bad: { { [string]: unknown } } =
				{ { future = true }, { sessionId = "" }, { acquisitionId = "" }, { zoneId = "" } }
			for _, p in bad do
				is((record.copy(Spec.rawPatch(own(), p))), nil)
			end
			local u = assert((record.create(C)))
			u.expiresAt = 1
			is((record.copy(u)), nil)
			for _, t in { math.huge, -math.huge, math.nan, -1, 10001 } do
				is((record.copy(own(4, t))), nil)
			end
		end)
		it("rejects incomplete, malformed and foreign fields in both stored receipt slots", function()
			local retB = { operationId = "operation", fingerprint = "fingerprint", fence = 1, retiredAtUnix = 0 }
			local slots: { { n: string, b: { [string]: unknown } } } = {
				{ n = "arrival", b = { sessionId = S, acquisitionId = A, fence = 1, arrivedAtUnix = 0 } },
				{ n = "retirement", b = retB },
			}
			local bad: { { [string]: unknown } } = { { fence = 0 }, { fence = 1.5 }, { fence = 101 }, { extra = true } }
			for _, s in slots do
				local why = s.n .. "_invalid"
				for k, v in s.b do
					for _, x in { Spec.NIL, if type(v) == "string" then "" else -1 } do
						is(copied({ [s.n] = Spec.rawPatch(s.b, { [k] = x }) }), why)
					end
				end
				for _, p in bad do
					is(copied({ [s.n] = Spec.rawPatch(s.b, p) }), why)
				end
			end
		end)
		it("validates every witness and claim field before any transition", function()
			local requests: { { v: { [unknown]: unknown }, why: string, run: (unknown, unknown) -> (Lease.Record?, string?) } } =
				{
					{ v = assert(Value.raw(witness(3))), why = "witness_invalid", run = record.retire },
					{ v = assert(Value.raw(claim(3))), why = "claim_invalid", run = record.arrive },
				}
			local extra: { { [string]: unknown } } =
				{ { fence = 0 }, { fence = 1.5 }, { fence = 101 }, { routeId = "r" } }
			for _, q in requests do
				for k, v in q.v do
					assert(type(k) == "string")
					for _, b in { Spec.NIL, if type(v) == "string" then "" else -1 } do
						local rq = Spec.rawPatch(q.v, { [k] = b })
						is(r2(q.run(own(), rq)), q.why)
						if q.why == "witness_invalid" then
							is(r2(record.restore(own(), rq)), q.why)
						end
					end
				end
				for _, p in extra do
					is(r2(q.run(own(), Spec.rawPatch(q.v, p))), q.why)
				end
			end
			is(r2(record.arrive(own(), claim(3, 0))), "claim_invalid")
			is(r2(record.retire(Spec.rawPatch(own(), { retirement = Spec.NIL }), witness(3))), "retirement_absent")
			is(r2(record.arrive(Spec.rawPatch(own(), { arrival = Spec.NIL }), claim(3))), "arrival_absent")
		end)
		it("retires absent records and replays restoration without inventing ownership", function()
			local retire = assert((record.retire(nil, witness(3))))
			local result, state = record.restore(own(), witness(3))
			local f = own(4, 280, "other")
			is(retire.revision, 0, retire.sessionId, nil, assert(record.retirementOf(retire)).retiredAtUnix, 900)
			is(state, "replayed", record.equal(result, own()), true, record.retired(nil), false)
			is(r2(record.retire(f, witness(3))), "identity_mismatch")
			is(r2(record.restore(f, witness(3))), "identity_mismatch")
		end)
		it("compares only complete valid records including zone and receipt contents", function()
			local source = own()
			local a, b = assert((record.retire(source, witness(2)))), assert((record.retire(source, witness(3))))
			is(record.equal(source, Spec.rawPatch(source, { zoneId = "zone" })), false)
			is(record.equal(source, own(4, 281)), false)
			is(record.equal(source, { schemaVersion = 7 }), false, record.equal(a, b), false)
			is(record.equal(source, a), false)
		end)
		it("fences retirement ownership, receipt conflicts and restoration without touching the lease", function()
			local source = own()
			local retire, status = record.retire(source, witness(3))
			assert(retire ~= nil)
			local replay, rs = record.retire(retire, witness(3))
			is(status, "retired", retire.sessionId, S, source.retirement, false, rs, "replayed")
			is(record.equal(replay, retire), true)
			expect(replay).never:toBe(retire)
			is(r2(record.retire(retire, witness(2))), "stale_fence")
			is(r2(record.retire(retire, witness(3, "foreign"))), "stale_fence")
			is(r2(record.restore(retire, witness(4, "foreign"))), "retirement_not_owned")
			is(r2(record.retire(retire, witness(3, nil, "different"))), "receipt_conflict")
			is(r2(record.restore(retire, witness(3, nil, "different"))), "receipt_conflict")
			local unret = assert((record.copy(retire)))
			unret.retirement = false
			local take = assert((record.retire(retire, witness(4, "foreign"))))
			local result = assert((record.restore(take, witness(4, "foreign"))))
			is(record.equal(unret, source), true, r2(record.restore(take, witness(3, "foreign"))), "stale_fence")
			is(result.retirement, false, record.retired(take), true, record.retired(result), false)
		end)
		it("requires acquired revisions and consumes each arrival fence only for its exact holder", function()
			local arrival, status = record.arrive(own(), claim(3))
			assert(arrival ~= nil)
			is(status, "arrived", arrival.revision, 4, arrival.expiresAt, 280)
			equal(
				assert(record.arrivalOf(arrival)),
				{ sessionId = S, acquisitionId = A, fence = 3, arrivedAtUnix = 900 }
			)
			is(r2(record.arrive(arrival, claim(3))), "replayed", r2(record.arrive(arrival, claim(2))), "stale_fence")
			is(r2(record.arrive(own(), claim(4))), "fence_unacquired")
			is(r2(record.arrive(own(), claim(5))), "fence_unacquired")
			is(r2(record.arrive(arrival, claim(3, 4, "foreign"))), "lease_not_owned")
			is(r2(record.arrive(assert((record.retire(own(), witness(3)))), claim(3))), "character_retired")
		end)
		it("refuses every foreign holder and admits only a later acquired departure after handoff", function()
			is(r2(record.arrive(own(), claim(3, 4, "other"))), "lease_not_owned")
			is(r2(record.arrive(own(), claim(3, 4, S, "other"))), "lease_not_owned")
			is(r2(record.arrive(own(), claim(3, 5))), "lease_stale")
			is(r2(record.arrive(own(), Spec.rawPatch(claim(3), { characterId = "other" }))), "identity_mismatch")
			is(r2(record.arrive(own(), claim(3, 2))), "lease_stale")
			is(r2(record.arrive(own(), claim(3, 2, "other"))), "lease_not_owned")
			is(r2(record.arrive(nil, claim(3))), "lease_not_owned")
			local first = assert((record.arrive(own(), claim(3))))
			local following = assert((record.copy(first)))
			following.revision, following.sessionId, following.acquisitionId = 9, "next", "next-acquisition"
			is(r2(record.arrive(following, claim(3, 9, "next", "next-acquisition", 901))), "stale_fence")
			is(r2(record.arrive(following, claim(2, 9, "next", "next-acquisition", 901))), "stale_fence")
			local nextClaim = claim(7, 9, "next", "next-acquisition", 901)
			local advance = assert((record.arrive(following, nextClaim)))
			local replay, status = record.arrive(advance, nextClaim)
			is(assert(record.arrivalOf(advance)).fence, 7, assert(record.arrivalOf(first)).fence, 3, status, "replayed")
			is(record.equal(replay, advance), true, replay == advance, false)
		end)
	end)
	describe("character lease atomic store", function()
		it("replays an acquisition without a write and renews from its returned live revision", function()
			local scene, r, state = fresh()
			local source = own()
			scene.seed(keyFor(C), source)
			local w, replay = scene.writes(), valueOf(acquire(r, state, 120, 180))
			is(replay.revision, 4, replay.expiresAt, 280, scene.writes(), w)
			is(acquire(r, state, 120, 180, S, "different").reason, "lease_held")
			local renewed = valueOf(renew(r, state, replay.revision, 130, 180))
			is(renewed.revision, 5, renewed.expiresAt, 310)
			renewed.revision = 99
			is(assert((scene.record.copy(raw(state)))).revision, 5, source.revision, 4)
		end)
		it("refuses malformed acquisition and renewal requests before touching storage", function()
			local _, r = fresh()
			local bad = port(noRead, function()
				error("invalid request reached storage")
			end)
			for _, n in { math.huge, -math.huge, math.nan, -1, 10001, 10000 } do
				is(acquire(r, bad, n, 1).reason, "time_invalid", renew(r, bad, 4, n, 1).reason, "time_invalid")
			end
			for _, t in { 0, math.nan, math.huge } do
				is(acquire(r, bad, 1, t).reason, "time_invalid", renew(r, bad, 4, 1, t).reason, "time_invalid")
			end
			for _, id in { { "", S, A }, { C, "", A }, { C, S, "" } } do
				is(r.acquire(bad, keyFor, id[1], id[2], id[3], 1, 10).reason, "identity_invalid")
			end
			is(r.acquire(bad, keyFor, C, S, A, 1, 10, nil, nil, string.rep("z", 17)).reason, "zone_invalid")
			for _, rev in { -1, 1.5, 101 } do
				is(renew(r, bad, rev, 1, 10).reason, "revision_invalid")
				is(release(r, bad, rev).reason, "revision_invalid")
			end
			is(r.retire(bad, keyFor, { characterId = C }).reason, "witness_invalid")
			is(r.arrive(bad, keyFor, { characterId = C }).reason, "claim_invalid")
		end)
		it("cancels malformed records and preserves schema, identity and terminal-revision refusal", function()
			local maxFree = Spec.rawPatch(own(100), { sessionId = Spec.NIL, acquisitionId = Spec.NIL, expiresAt = 0 })
			local cases: { { v: unknown, why: string } } = {
				{ v = false, why = "record_invalid" },
				{ v = "corrupt", why = "record_invalid" },
				{ v = { schemaVersion = 7 }, why = "record_invalid" },
				{ v = Spec.rawPatch(own(), { schemaVersion = 8 }), why = "schema_unsupported" },
				{ v = own(4, 280, "other"), why = "identity_mismatch" },
				{ v = maxFree, why = "revision_max" },
			}
			for _, c in cases do
				local scene, r, state = fresh()
				scene.seed(keyFor(C), c.v)
				fail(acquire(r, state, 100, 180, "next", "next-acquisition"), c.why)
				equal(raw(state), c.v)
			end
			for _, v in { false, "corrupt", { schemaVersion = 6 } } do
				local _, r = fresh()
				local state = port(noRead, function(_k, tx)
					is(tx(v), nil)
					return Result.fail("callback_cancelled")
				end)
				is(acquire(r, state).ok, false)
			end
		end)
		it("reuses only an unowned foreign identity and never replaces a foreign tombstone", function()
			local scene, r, state = fresh()
			local source = assert((scene.record.create("other")))
			source.revision = 3
			scene.seed(keyFor(C), source)
			local got = valueOf(acquire(r, state))
			is(got.characterId, C, got.revision, 4)
			local retire = assert((scene.record.retire(source, witness(3, nil, nil, "other"))))
			scene.seed(keyFor(C), retire)
			is(acquire(r, state).reason, "character_retired")
			is(r.retire(state, keyFor, witness(4)).reason, "identity_mismatch")
			equal(raw(state), retire)
		end)
		it("keeps absent and corrupt renewal and release records distinct", function()
			local cases: { { v: unknown, why: string } } = {
				{ why = "lease_missing" },
				{ v = { schemaVersion = 7 }, why = "record_invalid" },
				{ v = Spec.rawPatch(own(), { schemaVersion = 8 }), why = "schema_unsupported" },
			}
			for _, c in cases do
				local scene, r, state = fresh()
				if c.v ~= nil then
					scene.seed(keyFor(C), c.v)
				end
				local w = scene.writes()
				is(renew(r, state).reason, c.why, release(r, state).reason, c.why, scene.writes(), w)
				equal(raw(state), c.v)
			end
		end)
		it("fences renewal identity, revision and expiry and reserves the final revision for release", function()
			local cases: { { f: string, v: unknown, rev: number, why: string } } = {
				{ f = "sessionId", v = "foreign", rev = 4, why = "lease_not_owned" },
				{ f = "acquisitionId", v = "foreign", rev = 4, why = "lease_not_owned" },
				{ f = "revision", v = 3, rev = 4, why = "lease_stale" },
				{ f = "characterId", v = "other", rev = 4, why = "identity_mismatch" },
				{ f = "expiresAt", v = 100, rev = 4, why = "lease_expired" },
				{ f = "revision", v = 100, rev = 100, why = "revision_max" },
			}
			for _, c in cases do
				local scene, r, state = fresh()
				local v = Spec.rawPatch(own(), { [c.f] = c.v })
				scene.seed(keyFor(C), v)
				is(renew(r, state, c.rev).reason, c.why)
				equal(raw(state), v)
			end
			local scene, r, state = fresh()
			scene.seed(keyFor(C), own(99))
			local w = scene.writes()
			is(renew(r, state, 99).reason, "revision_max", scene.writes(), w)
			local freed = valueOf(release(r, state, 99))
			is(freed.revision, 100, freed.expiresAt, 0, freed.sessionId, nil, freed.acquisitionId, nil)
		end)
		it("denies retired owners renewal and acquisition while retaining their exact drain path", function()
			local scene, r, state = fresh()
			scene.seed(keyFor(C), own())
			assert(r.retire(state, keyFor, witness(3)).ok)
			is(renew(r, state).reason, "character_retired", acquire(r, state).reason, "character_retired")
			local freed = valueOf(release(r, state))
			is(freed.sessionId, nil, assert(scene.record.retirementOf(freed)).fence, 3)
		end)
		it("settles and replays durable retirement receipts without accepting forged restoration", function()
			local scene, r, state = fresh()
			is(valueOf(r.retire(state, keyFor, witness(5))).revision, 0, acquire(r, state).reason, "character_retired")
			local w = scene.writes()
			assert(r.retire(state, keyFor, witness(5)).ok)
			is(scene.writes(), w, r.retire(state, keyFor, witness(5, nil, "forged")).reason, "receipt_conflict")
			is(r.retire(state, keyFor, witness(5, "other")).reason, "stale_fence")
			assert(r.retire(state, keyFor, witness(6, "other")).ok)
			is(r.restore(state, keyFor, witness(5)).reason, "retirement_not_owned")
			is(r.restore(state, keyFor, witness(6, "other", "forged")).reason, "receipt_conflict")
			is(r.restore(state, keyFor, witness(5, "other")).reason, "stale_fence")
			assert(r.restore(state, keyFor, witness(6, "other")).ok)
			w = scene.writes()
			assert(r.restore(state, keyFor, witness(6, "other")).ok)
			is(scene.writes(), w)
			assert(acquire(r, state).ok)
		end)
		it("consumes departures across durable handoff and replays only the exact current holder", function()
			local scene, r, state = fresh()
			scene.seed(keyFor(C), own())
			is(r.arrive(state, keyFor, claim(4)).reason, "fence_unacquired")
			is(r.arrive(state, keyFor, claim(9)).reason, "fence_unacquired")
			assert(r.arrive(state, keyFor, claim(3)).ok)
			local w = scene.writes()
			assert(r.arrive(state, keyFor, claim(3)).ok)
			is(scene.writes(), w)
			assert(release(r, state).ok)
			local rev = valueOf(acquire(r, state, 120, 180, "next", "next-acquisition")).revision
			is(r.arrive(state, keyFor, claim(3, rev, "next", "next-acquisition")).reason, "stale_fence")
			local arrival = valueOf(r.arrive(state, keyFor, claim(4, rev, "next", "next-acquisition")))
			is(assert(scene.record.arrivalOf(arrival)).fence, 4, arrival.sessionId, "next")
			is(r.arrive(state, keyFor, claim(3, rev, "next", "next-acquisition")).reason, "stale_fence")
			is(assert((scene.record.copy(raw(state)))).revision, rev)
		end)
		it("acquires once, renews exactly and refuses stale release after takeover", function()
			local _, r, state = fresh()
			is(valueOf(r.acquire(state, keyFor, C, "a", "one", 100, 10, nil, nil, "zone")).revision, 1)
			is(valueOf(acquire(r, state, 101, 10, "a", "one")).revision, 1)
			is(acquire(r, state, 109, 10, "b", "two").reason, "lease_held")
			is(valueOf(renew(r, state, 1, 109, 10, "a", "one")).revision, 2)
			is(renew(r, state, 2, 119, 10, "a", "one").reason, "lease_expired")
			is(valueOf(acquire(r, state, 119, 10, "b", "two")).revision, 3)
			is(release(r, state, 2, "a", "one").reason, "lease_not_owned")
			is(release(r, state, 2, "b", "two").reason, "lease_stale")
			local freed = valueOf(release(r, state, 3, "b", "two"))
			is(freed.sessionId, nil, freed.zoneId, "zone")
		end)
		it("honors live-session policy at and before expiry", function()
			local live, absent = Spec.always(true), Spec.always(false)
			for _, now in { 100, 280 } do
				local scene, r, state = fresh()
				scene.seed(keyFor(C), own())
				is(r.acquire(state, keyFor, C, "new", "new", now, 10, live, live).reason, "lease_held")
				local admitted = r.acquire(state, keyFor, C, "new", "new", now, 10, absent, absent)
				assert(admitted.ok)
				is(admitted.takeoverPrior ~= nil, true)
			end
		end)
		it("returns terminal transport failures after a committed retirement and reconciles by receipt", function()
			local down = true
			local scene, r, state = fresh({
				fault = function()
					return if down then "retry_exhausted" else nil
				end,
			})
			fail(r.retire(state, keyFor, witness(3)), "retry_exhausted")
			down = false
			local w = scene.writes()
			assert(r.retire(state, keyFor, witness(3)).ok)
			is(scene.writes(), w, acquire(r, state, 0, 10, "a", "b").reason, "character_retired")
			assert(r.restore(state, keyFor, witness(3)).ok)
			assert(acquire(r, state, 0, 10, "a", "b").ok)
		end)
		it("refuses malformed input before persistence and rejects forged readback", function()
			local _, r = fresh()
			local called = 0
			local state = port(noRead, function()
				called += 1
				return Result.ok(own())
			end)
			is(r.acquire(state, keyFor, "", "a", "b", 0, 10).reason, "identity_invalid", called, 0)
			is(r.retire(state, keyFor, witness(3)).reason, "retirement_conflict", called, 1)
		end)
		it("uses only the final retry outcome and preserves foreign retirement ownership", function()
			local scene, r = fresh()
			local first, foreign =
				assert((scene.record.retire(nil, witness(3)))), assert((scene.record.retire(nil, witness(4, "other"))))
			local state = port(noRead, function(_k, tx)
				tx(first)
				return Result.ok(tx(foreign))
			end)
			is(r.retire(state, keyFor, witness(3)).reason, "stale_fence")
			is(assert(scene.record.retirementOf(foreign)).operationId, "other")
		end)
	end)
end
