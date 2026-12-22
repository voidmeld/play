--!strict

local Bdd = require("@verify/src/bdd")
local Lease = require("./character-lease")
local LeaseStore = require("./character-lease-store")
local Result = require("../../kernel/result")
local Scene = require("../../../tools/fixtures/character-leases")
local Verify = require("@verify/src/core")

type Limits = { character: number?, zone: number?, session: number? }

local function config(limits: Limits?): Lease.Config
	local narrowed: Limits = limits or {}
	return {
		schemaVersion = 7,
		maxRevision = 100,
		maxTime = 10000,
		maxFence = 100,
		characterIdLimit = narrowed.character or 32,
		zoneIdLimit = narrowed.zone or 16,
		sessionIdLimit = narrowed.session or 32,
		acquisitionIdLimit = 32,
		operationIdLimit = 32,
		fingerprintLimit = 64,
		migrate = function(value)
			return value
		end,
	}
end

local function owned(): Lease.Record
	return {
		schemaVersion = 7,
		revision = 4,
		characterId = "actor-a",
		sessionId = "session-a",
		acquisitionId = "acquire-a",
		expiresAt = 280,
		retirement = false,
		arrival = false,
	}
end

local function free(revision: number): Lease.Record
	return {
		schemaVersion = 7,
		revision = revision,
		characterId = "actor-a",
		expiresAt = 0,
		retirement = false,
		arrival = false,
	}
end

local function witness(fence: number, operationId: string?): Lease.Witness
	return {
		characterId = "actor-a",
		operationId = operationId or "retire-a",
		fingerprint = "identity",
		fence = fence,
		atUnix = 900,
	}
end

local function claim(fence: number): Lease.Claim
	return {
		characterId = "actor-a",
		sessionId = "session-a",
		acquisitionId = "acquire-a",
		revision = 4,
		fence = fence,
		atUnix = 900,
	}
end

local function keyFor(id: string): string
	return "lease/" .. id
end

local function unexpectedRead(): Result.Result<unknown>
	error("unexpected readback")
end

local function answering(outcome: Result.Result<unknown>): LeaseStore.Store
	return {
		read = unexpectedRead,
		update = function(): Result.Result<unknown>
			return outcome
		end,
	}
end

local function unexplained(): Result.Result<unknown>
	local reasons: { string } = {}
	return Result.fail(reasons[1])
end

type Counted = { store: LeaseStore.Store, reads: () -> number, updates: () -> number }

local function counted(inner: LeaseStore.Store): Counted
	local reads, updates = 0, 0
	return {
		store = {
			read = function(key: string): Result.Result<unknown>
				reads += 1
				return inner.read(key)
			end,
			update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
				updates += 1
				return inner.update(key, transform)
			end,
		},
		reads = function(): number
			return reads
		end,
		updates = function(): number
			return updates
		end,
	}
end

local function settle(
	seed: (string, unknown) -> (),
	repo: LeaseStore.API,
	store: LeaseStore.Store,
	first: number,
	last: number
)
	for index = first, last do
		local id = "other-" .. index
		local lease = owned()
		lease.characterId = id
		seed(keyFor(id), lease)
		assert(repo.release(store, keyFor, id, "session-a", "acquire-a", 4).ok)
	end
end

local function silent(record: Lease.API, create: ((string) -> (Lease.Record?, string?))?): Lease.API
	return {
		SCHEMA_VERSION = record.SCHEMA_VERSION,
		MAX_REVISION = record.MAX_REVISION,
		MAX_TIME = record.MAX_TIME,
		MAX_FENCE = record.MAX_FENCE,
		retirementOf = record.retirementOf,
		arrivalOf = record.arrivalOf,
		copy = function(stored: unknown): (Lease.Record?, string?)
			return (record.copy(stored)), nil
		end,
		create = create or record.create,
		equal = record.equal,
		witness = record.witness,
		claim = record.claim,
		retire = record.retire,
		restore = record.restore,
		arrive = record.arrive,
		retired = record.retired,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("character lease store", function()
		it("validates its limits and detaches from the supplied configuration", function()
			local record = Lease.create(config())
			for _, limit in { 0, -1, 1.5, math.huge } do
				expect(function()
					LeaseStore.create({ record = record, identityLimit = limit, zoneIdLimit = 16 })
				end):toThrowMatching("invalid lease identity limit")
				expect(function()
					LeaseStore.create({ record = record, identityLimit = 32, zoneIdLimit = limit })
				end):toThrowMatching("invalid lease zone limit")
			end
			local supplied: LeaseStore.Config = { record = record, identityLimit = 1, zoneIdLimit = 1 }
			local leases = LeaseStore.create(supplied)
			expect(table.isfrozen(leases)):toBe(true)
			expect(table.isfrozen(LeaseStore)):toBe(true)
			expect(table.isfrozen(supplied)):toBe(false)
			expect(supplied.record):toBe(record)
			local scene = Scene.new(config())
			expect(leases.acquire(scene.store, keyFor, "a", "s", "q", 0, 10, nil, nil, "z").ok):toBe(true)
			expect(leases.acquire(scene.store, keyFor, "ab", "s", "q", 0, 10).reason):toBe("identity_invalid")
			expect(leases.acquire(scene.store, keyFor, "a", "s", "q", 0, 10, nil, nil, "zz").reason):toBe(
				"zone_invalid"
			)
		end)
		it("acquires an absent lease at revision one under the supplied key", function()
			local scene = Scene.new(config())
			local keys: { string } = {}
			local acquired = scene.repository.acquire(scene.store, function(id: string): string
				table.insert(keys, id)
				return keyFor(id)
			end, "actor-a", "session-a", "acquire-a", 100, 180, nil, nil, "hall")
			assert(acquired.ok)
			expect(acquired.reason):toBeNil()
			expect(acquired.takeoverPrior):toBeNil()
			expect(acquired.value):toEqual({
				schemaVersion = 7,
				revision = 1,
				characterId = "actor-a",
				zoneId = "hall",
				sessionId = "session-a",
				acquisitionId = "acquire-a",
				expiresAt = 280,
				retirement = false,
				arrival = false,
			})
			expect(keys):toEqual({ "actor-a" })
			expect(scene.writes()):toBe(1)
			expect(Result.unwrap(scene.store.read("lease/actor-a"))):toEqual(acquired.value)
		end)
		it("accepts identities, zones and times at their limits and refuses one past them", function()
			local scene = Scene.new(config())
			local repo, store = scene.repository, scene.store
			local widest = string.rep("i", 32)
			local edge = repo.acquire(store, keyFor, widest, widest, widest, 9990, 10, nil, nil, string.rep("z", 16))
			assert(edge.ok)
			expect(edge.value.expiresAt):toBe(10000)
			local writes = scene.writes()
			local wider = widest .. "i"
			expect(repo.acquire(store, keyFor, wider, widest, widest, 0, 10).reason):toBe("identity_invalid")
			expect(repo.acquire(store, keyFor, widest, wider, widest, 0, 10).reason):toBe("identity_invalid")
			expect(repo.acquire(store, keyFor, widest, widest, wider, 0, 10).reason):toBe("identity_invalid")
			expect(repo.renew(store, keyFor, wider, widest, widest, 1, 0, 10).reason):toBe("identity_invalid")
			expect(repo.release(store, keyFor, widest, wider, widest, 1).reason):toBe("identity_invalid")
			expect(repo.release(store, keyFor, widest, widest, "", 1).reason):toBe("identity_invalid")
			for _, zone in { "", string.rep("z", 17) } do
				expect(repo.acquire(store, keyFor, widest, widest, widest, 0, 10, nil, nil, zone).reason):toBe(
					"zone_invalid"
				)
			end
			expect(repo.acquire(store, keyFor, "actor-a", "session-a", "acquire-a", 9990, 10.5).reason):toBe(
				"time_invalid"
			)
			expect(repo.renew(store, keyFor, widest, widest, widest, 1, 9990, 10.5).reason):toBe("time_invalid")
			expect(repo.renew(store, keyFor, widest, widest, widest, 1, 9990, -1).reason):toBe("time_invalid")
			expect(scene.writes()):toBe(writes)
		end)
		it("reports the displaced holder of a takeover and no holder otherwise", function()
			local scene = Scene.new(config())
			local repo, store = scene.repository, scene.store
			local source = owned()
			scene.seed(keyFor("actor-a"), source)
			local held = repo.acquire(store, keyFor, "actor-a", "session-b", "acquire-b", 279, 10)
			expect(held.ok):toBe(false)
			expect(held.reason):toBe("lease_held")
			expect(held.takeoverPrior):toBeNil()
			local taken = repo.acquire(store, keyFor, "actor-a", "session-b", "acquire-b", 280, 10)
			assert(taken.ok)
			expect(taken.value.revision):toBe(5)
			expect(taken.value.sessionId):toBe("session-b")
			expect(taken.takeoverPrior):toEqual(owned())
			expect(source):toEqual(owned())
			local resumed = repo.acquire(store, keyFor, "actor-a", "session-b", "acquire-c", 290, 10)
			assert(resumed.ok)
			expect(assert(resumed.takeoverPrior).acquisitionId):toBe("acquire-b")
			assert(repo.release(store, keyFor, "actor-a", "session-b", "acquire-c", resumed.value.revision).ok)
			local fresh = repo.acquire(store, keyFor, "actor-a", "session-a", "acquire-d", 300, 10)
			assert(fresh.ok)
			expect(fresh.takeoverPrior):toBeNil()
			local lapsed = repo.acquire(store, keyFor, "actor-a", "session-a", "acquire-d", 310, 10)
			assert(lapsed.ok)
			expect(lapsed.takeoverPrior):toBeNil()
			expect(lapsed.value.expiresAt):toBe(320)
		end)
		it("asks the liveness probes only about the current holder", function()
			local asked: { string } = {}
			local function probe(answer: boolean): (string) -> boolean
				return function(sessionId: string): boolean
					table.insert(asked, sessionId)
					return answer
				end
			end
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), owned())
			local repo, store = scene.repository, scene.store
			expect(repo.acquire(store, keyFor, "actor-a", "session-b", "acquire-b", 100, 10).reason):toBe("lease_held")
			expect(repo.acquire(store, keyFor, "actor-a", "session-b", "acquire-b", 100, 10, probe(true)).reason):toBe(
				"lease_held"
			)
			expect(repo.acquire(store, keyFor, "actor-a", "session-b", "acquire-b", 280, 10, nil, probe(true)).reason):toBe(
				"lease_held"
			)
			expect(#asked > 0):toBe(true)
			for _, sessionId in asked do
				expect(sessionId):toBe("session-a")
			end
			local admitted = repo.acquire(store, keyFor, "actor-a", "session-b", "acquire-b", 100, 10, probe(false))
			assert(admitted.ok)
			expect(assert(admitted.takeoverPrior).sessionId):toBe("session-a")
		end)
		it("maps every refused acquisition readback to its reason", function()
			local scene = Scene.new(config())
			local foreign, retired, spent = owned(), owned(), free(100)
			foreign.characterId = "actor-b"
			retired.retirement = { operationId = "retire-a", fingerprint = "identity", fence = 3, retiredAtUnix = 900 }
			local future = owned()
			future.schemaVersion = 8
			local cases: { { outcome: Result.Result<unknown>, reason: string } } = {
				{ outcome = Result.fail("offline"), reason = "offline" },
				{ outcome = Result.fail("callback_cancelled"), reason = "store_failure" },
				{ outcome = Result.ok(nil), reason = "record_invalid" },
				{ outcome = Result.ok("corrupt"), reason = "record_invalid" },
				{ outcome = Result.ok(future), reason = "schema_unsupported" },
				{ outcome = Result.ok(retired), reason = "character_retired" },
				{ outcome = Result.ok(foreign), reason = "identity_mismatch" },
				{ outcome = Result.ok(spent), reason = "revision_max" },
				{ outcome = Result.ok(owned()), reason = "lease_held" },
				{ outcome = Result.ok(free(4)), reason = "readback_mismatch" },
			}
			for _, case in cases do
				local refused = scene.repository.acquire(
					answering(case.outcome),
					keyFor,
					"actor-a",
					"session-b",
					"acquire-b",
					100,
					10
				)
				expect(refused.ok):toBe(false)
				expect(refused.value):toBeNil()
				expect(refused.reason):toBe(case.reason)
			end
		end)
		it("refuses a rival from the stored lease without an update or a write", function()
			local retired, spent, foreign = owned(), free(100), owned()
			retired.retirement = { operationId = "retire-a", fingerprint = "identity", fence = 3, retiredAtUnix = 900 }
			foreign.characterId = "actor-b"
			local cases: { { stored: Lease.Record, reason: string } } = {
				{ stored = owned(), reason = "lease_held" },
				{ stored = retired, reason = "character_retired" },
				{ stored = spent, reason = "revision_max" },
				{ stored = foreign, reason = "identity_mismatch" },
			}
			for _, case in cases do
				local scene = Scene.new(config())
				scene.seed(keyFor("actor-a"), case.stored)
				local port = counted(scene.store)
				local writes = scene.writes()
				local refused =
					scene.repository.acquire(port.store, keyFor, "actor-a", "session-b", "acquire-b", 100, 10)
				expect(refused.ok):toBe(false)
				expect(refused.value):toBeNil()
				expect(refused.reason):toBe(case.reason)
				expect(refused.takeoverPrior):toBeNil()
				expect(port.reads()):toBe(1)
				expect(port.updates()):toBe(0)
				expect(scene.writes()):toBe(writes)
				expect(Result.unwrap(scene.store.read(keyFor("actor-a")))):toEqual(case.stored)
			end
		end)
		it("leaves the decision to the update when the read fails, throws or would grant", function()
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), owned())
			local undecided: { (string) -> Result.Result<unknown> } = {
				function(): Result.Result<unknown>
					return Result.fail("read_unavailable")
				end,
				unexpectedRead,
				function(): Result.Result<unknown>
					local missing: { Result.Result<unknown> } = {}
					return missing[1]
				end,
				function(): Result.Result<unknown>
					return Result.ok(nil)
				end,
				function(): Result.Result<unknown>
					return Result.ok("corrupt")
				end,
				function(): Result.Result<unknown>
					return Result.ok(free(4))
				end,
			}
			for _, read in undecided do
				local port = counted({ read = read, update = scene.store.update })
				local refused =
					scene.repository.acquire(port.store, keyFor, "actor-a", "session-b", "acquire-b", 100, 10)
				expect(refused.ok):toBe(false)
				expect(refused.reason):toBe("lease_held")
				expect(port.reads()):toBe(1)
				expect(port.updates()):toBe(1)
			end
			expect(Result.unwrap(scene.store.read(keyFor("actor-a")))):toEqual(owned())
			local port = counted(scene.store)
			local taken = scene.repository.acquire(port.store, keyFor, "actor-a", "session-b", "acquire-b", 280, 10)
			assert(taken.ok)
			expect(taken.value.revision):toBe(5)
			expect(assert(taken.takeoverPrior).sessionId):toBe("session-a")
			expect(port.reads()):toBe(1)
			expect(port.updates()):toBe(1)
			local stale = counted({
				read = function(): Result.Result<unknown>
					return Result.ok(owned())
				end,
				update = scene.store.update,
			})
			local believed = scene.repository.acquire(stale.store, keyFor, "actor-a", "session-c", "acquire-c", 100, 10)
			expect(believed.reason):toBe("lease_held")
			expect(stale.updates()):toBe(0)
		end)
		it("keeps the refusal its update decided when the holder's liveness changes before readback", function()
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), owned())
			local asked = 0
			local function live(): boolean
				asked += 1
				return asked == 1
			end
			local blind: LeaseStore.Store = { read = unexpectedRead, update = scene.store.update }
			local refused = scene.repository.acquire(blind, keyFor, "actor-a", "session-b", "acquire-b", 100, 10, live)
			expect(refused.ok):toBe(false)
			expect(refused.reason):toBe("lease_held")
			expect(asked):toBe(2)
			expect(Result.unwrap(scene.store.read(keyFor("actor-a")))):toEqual(owned())
		end)
		it("reports a lease its record policy refuses as an invalid record, not a store failure", function()
			local mismatched: { { limits: Limits, zone: string? } } = {
				{ limits = { character = 4 } },
				{ limits = { session = 4 } },
				{ limits = { zone = 2 }, zone = "hall" },
			}
			for _, case in mismatched do
				local scene = Scene.new(config())
				local leases = LeaseStore.create({
					record = Lease.create(config(case.limits)),
					identityLimit = 32,
					zoneIdLimit = 16,
				})
				local refused = leases.acquire(
					scene.store,
					keyFor,
					"actor-a",
					"session-a",
					"acquire-a",
					100,
					10,
					nil,
					nil,
					case.zone
				)
				expect(refused.ok):toBe(false)
				expect(refused.reason):toBe("record_invalid")
				expect(scene.writes()):toBe(0)
			end
		end)
		it("names an undecodable record and an unexplained store failure the same way in every operation", function()
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), "corrupt")
			local quiet = LeaseStore.create({ record = silent(scene.record), identityLimit = 32, zoneIdLimit = 16 })
			expect(quiet.acquire(scene.store, keyFor, "actor-a", "session-a", "acquire-a", 100, 10).reason):toBe(
				"record_invalid"
			)
			expect(quiet.renew(scene.store, keyFor, "actor-a", "session-a", "acquire-a", 4, 100, 10).reason):toBe(
				"record_invalid"
			)
			expect(quiet.release(scene.store, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe(
				"record_invalid"
			)
			local closed = silent(scene.record, function(): (Lease.Record?, string?)
				return nil, "create_refused"
			end)
			local shut = LeaseStore.create({ record = closed, identityLimit = 32, zoneIdLimit = 16 })
			expect(shut.acquire(scene.store, keyFor, "actor-b", "session-a", "acquire-a", 100, 10).reason):toBe(
				"create_refused"
			)
			local repo = scene.repository
			local mute = answering(unexplained())
			expect(repo.acquire(mute, keyFor, "actor-a", "session-a", "acquire-a", 100, 10).reason):toBe(
				"store_failure"
			)
			expect(repo.renew(mute, keyFor, "actor-a", "session-a", "acquire-a", 4, 100, 10).reason):toBe(
				"store_failure"
			)
			expect(repo.release(mute, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe("store_failure")
			expect(repo.retire(mute, keyFor, witness(3)).reason):toBe("store_failure")
			expect(repo.restore(mute, keyFor, witness(3)).reason):toBe("store_failure")
			expect(repo.arrive(mute, keyFor, claim(3)).reason):toBe("store_failure")
			scene.seed(keyFor("actor-a"), owned())
			local blind: LeaseStore.Store = { read = unexplained, update = scene.store.update }
			expect(repo.acquire(blind, keyFor, "actor-a", "session-a", "acquire-a", 100, 10).reason):toBe(
				"store_failure"
			)
			expect(repo.retire(blind, keyFor, witness(3)).ok):toBe(true)
			expect(repo.retire(blind, keyFor, witness(3)).reason):toBe("store_failure")
		end)
		it("renews the exact holder to the requested expiry one revision later", function()
			local scene = Scene.new(config())
			local source = owned()
			scene.seed(keyFor("actor-a"), source)
			local renewed =
				scene.repository.renew(scene.store, keyFor, "actor-a", "session-a", "acquire-a", 4, 279, 9721)
			assert(renewed.ok)
			expect(renewed.reason):toBeNil()
			expect(renewed.takeoverPrior):toBeNil()
			local expected = owned()
			expected.revision, expected.expiresAt = 5, 10000
			expect(renewed.value):toEqual(expected)
			expect(Result.unwrap(scene.store.read(keyFor("actor-a")))):toEqual(expected)
			expect(source):toEqual(owned())
			expect(
				scene.repository.renew(scene.store, keyFor, "actor-a", "session-a", "acquire-a", 5, 279, 9722).reason
			):toBe("time_invalid")
			local replay =
				scene.repository.renew(scene.store, keyFor, "actor-a", "session-a", "acquire-a", 4, 279, 9721)
			assert(replay.ok)
			expect(replay.value):toEqual(expected)
			expect(
				scene.repository.renew(scene.store, keyFor, "actor-a", "session-a", "acquire-a", 4, 279, 9720).reason
			):toBe("lease_stale")
			expect(Result.unwrap(scene.store.read(keyFor("actor-a")))):toEqual(expected)
		end)
		it("answers a late duplicate renewal as stale and keeps a storage fault for its own write", function()
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), owned())
			local repo, store = scene.repository, scene.store
			local first = repo.renew(store, keyFor, "actor-a", "session-a", "acquire-a", 4, 100, 200)
			assert(first.ok)
			expect(first.value.revision):toBe(5)
			expect(first.value.expiresAt):toBe(300)
			local same = repo.renew(store, keyFor, "actor-a", "session-a", "acquire-a", 4, 100, 200)
			assert(same.ok)
			expect(same.value):toEqual(first.value)
			local shifted = repo.renew(store, keyFor, "actor-a", "session-a", "acquire-a", 4, 150, 150)
			assert(shifted.ok)
			expect(shifted.value):toEqual(first.value)
			for _, late in { { now = 150, ttl = 200 }, { now = 100, ttl = 100 }, { now = 400, ttl = 200 } } do
				local refused = repo.renew(store, keyFor, "actor-a", "session-a", "acquire-a", 4, late.now, late.ttl)
				expect(refused.ok):toBe(false)
				expect(refused.value):toBeNil()
				expect(refused.reason):toBe("lease_stale")
			end
			expect(Result.unwrap(store.read(keyFor("actor-a")))):toEqual(first.value)
			local forging: LeaseStore.Store = {
				read = store.read,
				update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
					local forged = assert((scene.record.copy(Result.unwrap(store.update(key, transform)))))
					forged.expiresAt += 1
					return Result.ok(forged)
				end,
			}
			expect(repo.renew(forging, keyFor, "actor-a", "session-a", "acquire-a", 5, 100, 250).reason):toBe(
				"readback_mismatch"
			)
			expect(assert((scene.record.copy(Result.unwrap(store.read(keyFor("actor-a")))))).expiresAt):toBe(350)
		end)
		it("maps every refused renewal to its reason without changing the record", function()
			local foreign, lapsed, retired = owned(), owned(), owned()
			foreign.characterId = "actor-b"
			lapsed.expiresAt = 100
			retired.retirement = { operationId = "retire-a", fingerprint = "identity", fence = 3, retiredAtUnix = 900 }
			local cases: { { stored: unknown, session: string, acquisition: string, revision: number, reason: string } } =
				{
					{ session = "session-a", acquisition = "acquire-a", revision = 4, reason = "lease_missing" },
					{
						stored = "corrupt",
						session = "session-a",
						acquisition = "acquire-a",
						revision = 4,
						reason = "record_invalid",
					},
					{
						stored = retired,
						session = "session-a",
						acquisition = "acquire-a",
						revision = 4,
						reason = "character_retired",
					},
					{
						stored = foreign,
						session = "session-a",
						acquisition = "acquire-a",
						revision = 4,
						reason = "identity_mismatch",
					},
					{
						stored = owned(),
						session = "session-b",
						acquisition = "acquire-a",
						revision = 4,
						reason = "lease_not_owned",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-b",
						revision = 4,
						reason = "lease_not_owned",
					},
					{
						stored = free(4),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 4,
						reason = "lease_not_owned",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 3,
						reason = "lease_stale",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 2,
						reason = "lease_stale",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 5,
						reason = "lease_stale",
					},
					{
						stored = lapsed,
						session = "session-a",
						acquisition = "acquire-a",
						revision = 4,
						reason = "lease_expired",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 99,
						reason = "revision_max",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 100,
						reason = "revision_max",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 101,
						reason = "revision_invalid",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = -1,
						reason = "revision_invalid",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 0.5,
						reason = "revision_invalid",
					},
				}
			for _, case in cases do
				local scene = Scene.new(config())
				if case.stored ~= nil then
					scene.seed(keyFor("actor-a"), case.stored)
				end
				local refused = scene.repository.renew(
					scene.store,
					keyFor,
					"actor-a",
					case.session,
					case.acquisition,
					case.revision,
					110,
					180
				)
				expect(refused.ok):toBe(false)
				expect(refused.value):toBeNil()
				expect(refused.reason):toBe(case.reason)
				expect(Result.unwrap(scene.store.read(keyFor("actor-a")))):toEqual(case.stored)
			end
			local scene = Scene.new(config())
			for _, case in
				{
					{ outcome = Result.fail("offline"), reason = "offline" },
					{ outcome = Result.fail("callback_cancelled"), reason = "store_failure" },
					{ outcome = Result.ok(nil), reason = "record_invalid" },
				}
			do
				local store = answering(case.outcome)
				expect(scene.repository.renew(store, keyFor, "actor-a", "session-a", "acquire-a", 4, 100, 180).reason):toBe(
					case.reason
				)
			end
			local moved = owned()
			moved.revision, moved.expiresAt = 5, 999
			expect(
				scene.repository.renew(
					answering(Result.ok(moved)),
					keyFor,
					"actor-a",
					"session-a",
					"acquire-a",
					4,
					100,
					180
				).reason
			):toBe("lease_stale")
			expect(
				scene.repository.renew(
					answering(Result.ok(owned())),
					keyFor,
					"actor-a",
					"session-a",
					"acquire-a",
					4,
					100,
					180
				).reason
			):toBe("readback_mismatch")
		end)
		it("releases the exact holder into a free lease that keeps its zone and receipts", function()
			local scene = Scene.new(config())
			local source = owned()
			source.zoneId = "hall"
			source.arrival = { sessionId = "session-a", acquisitionId = "acquire-a", fence = 3, arrivedAtUnix = 900 }
			scene.seed(keyFor("actor-a"), source)
			local released = scene.repository.release(scene.store, keyFor, "actor-a", "session-a", "acquire-a", 4)
			assert(released.ok)
			expect(released.reason):toBeNil()
			local expected = free(5)
			expected.zoneId = "hall"
			expected.arrival = { sessionId = "session-a", acquisitionId = "acquire-a", fence = 3, arrivedAtUnix = 900 }
			expect(released.value):toEqual(expected)
			expect(Result.unwrap(scene.store.read(keyFor("actor-a")))):toEqual(expected)
			expect(source.sessionId):toBe("session-a")
			expect(source.revision):toBe(4)
		end)
		it("settles a replayed release for the holder that freed the lease and refuses a bystander", function()
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), owned())
			local repo, store = scene.repository, scene.store
			assert(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).ok)
			local replay = repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4)
			assert(replay.ok)
			expect(replay.reason):toBeNil()
			expect(replay.value):toEqual(free(5))
			for _, bystander in
				{
					{ session = "session-b", acquisition = "acquire-b" },
					{ session = "session-b", acquisition = "acquire-a" },
					{ session = "session-a", acquisition = "acquire-b" },
				}
			do
				local refused = repo.release(store, keyFor, "actor-a", bystander.session, bystander.acquisition, 4)
				expect(refused.ok):toBe(false)
				expect(refused.value):toBeNil()
				expect(refused.reason):toBe("lease_not_owned")
			end
			expect(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 3).reason):toBe("lease_not_owned")
			expect(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 5).reason):toBe("lease_not_owned")
			expect(Result.unwrap(store.read(keyFor("actor-a")))):toEqual(free(5))
			assert(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).ok)
		end)
		it("settles the holder's retry of a release whose commit was reported as a failure", function()
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), owned())
			local repo = scene.repository
			local lost = true
			local store: LeaseStore.Store = {
				read = scene.store.read,
				update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
					local committed = scene.store.update(key, transform)
					if lost then
						lost = false
						return Result.fail("offline")
					end
					return committed
				end,
			}
			expect(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe("offline")
			expect(Result.unwrap(store.read(keyFor("actor-a")))):toEqual(free(5))
			expect(repo.release(store, keyFor, "actor-a", "session-b", "acquire-b", 4).reason):toBe("lease_not_owned")
			local retried = repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4)
			assert(retried.ok)
			expect(retried.value):toEqual(free(5))
		end)
		it("keeps the proof of a release to the repository, store port and key that saw the holder", function()
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), owned())
			local other = owned()
			other.characterId = "actor-b"
			scene.seed(keyFor("actor-b"), other)
			local repo, store = scene.repository, scene.store
			assert(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).ok)
			local elsewhere = LeaseStore.create({ record = scene.record, identityLimit = 32, zoneIdLimit = 16 })
			expect(elsewhere.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe(
				"lease_not_owned"
			)
			local alias: LeaseStore.Store = { read = store.read, update = store.update }
			expect(repo.release(alias, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe("lease_not_owned")
			assert(elsewhere.release(store, keyFor, "actor-b", "session-a", "acquire-a", 4).ok)
			expect(repo.release(store, keyFor, "actor-b", "session-a", "acquire-a", 4).reason):toBe("lease_not_owned")
			assert(elsewhere.release(store, keyFor, "actor-b", "session-a", "acquire-a", 4).ok)
			assert(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).ok)
		end)
		it("refuses a release it saw proposed only at an earlier revision", function()
			local scene = Scene.new(config())
			scene.seed(keyFor("actor-a"), owned())
			local repo = scene.repository
			local dropped = false
			local store: LeaseStore.Store = {
				read = scene.store.read,
				update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
					if not dropped then
						dropped = true
						transform(Result.unwrap(scene.store.read(key)))
						return Result.fail("offline")
					end
					return scene.store.update(key, transform)
				end,
			}
			expect(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe("offline")
			expect(Result.unwrap(store.read(keyFor("actor-a")))):toEqual(owned())
			assert(repo.renew(store, keyFor, "actor-a", "session-a", "acquire-a", 4, 100, 180).ok)
			local elsewhere = LeaseStore.create({ record = scene.record, identityLimit = 32, zoneIdLimit = 16 })
			assert(elsewhere.release(store, keyFor, "actor-a", "session-a", "acquire-a", 5).ok)
			expect(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 5).reason):toBe("lease_not_owned")
			expect(Result.unwrap(store.read(keyFor("actor-a")))):toEqual(free(6))
		end)
		it("judges a retried callback by its last run and by every holder it saw", function()
			local scene = Scene.new(config())
			local repo = scene.repository
			local function retrying(first: Lease.Record, last: Lease.Record): LeaseStore.Store
				return {
					read = unexpectedRead,
					update = function(_key: string, transform: (unknown) -> unknown): Result.Result<unknown>
						transform(first)
						return Result.ok(transform(last))
					end,
				}
			end
			local moved = owned()
			moved.revision, moved.expiresAt = 5, 999
			expect(
				repo.renew(retrying(owned(), moved), keyFor, "actor-a", "session-a", "acquire-a", 4, 100, 180).reason
			):toBe("lease_stale")
			local raced = repo.release(retrying(owned(), free(5)), keyFor, "actor-a", "session-a", "acquire-a", 4)
			assert(raced.ok)
			expect(raced.value):toEqual(free(5))
			local rival = owned()
			rival.sessionId, rival.acquisitionId = "session-b", "acquire-b"
			expect(repo.release(retrying(rival, free(5)), keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe(
				"lease_not_owned"
			)
			local won = repo.acquire(retrying(owned(), free(4)), keyFor, "actor-a", "session-b", "acquire-b", 100, 10)
			assert(won.ok)
			expect(won.value.revision):toBe(5)
			expect(won.takeoverPrior):toBeNil()
			local lastRuns: { unknown } = { free(4), "corrupt" }
			for _, last in lastRuns do
				local forged: LeaseStore.Store = {
					read = unexpectedRead,
					update = function(_key: string, transform: (unknown) -> unknown): Result.Result<unknown>
						transform(owned())
						transform(last)
						return Result.ok(free(4))
					end,
				}
				expect(repo.acquire(forged, keyFor, "actor-a", "session-b", "acquire-b", 100, 10).reason):toBe(
					"readback_mismatch"
				)
			end
		end)
		it("remembers a holder's release through at least 1024 later releases and at most 2047", function()
			local scene = Scene.new(config())
			local repo, store = scene.repository, scene.store
			scene.seed(keyFor("actor-a"), owned())
			assert(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).ok)
			settle(scene.seed, repo, store, 1, 2047)
			assert(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).ok)
			settle(scene.seed, repo, store, 2048, 2048)
			expect(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe("lease_not_owned")
			expect(Result.unwrap(store.read(keyFor("actor-a")))):toEqual(free(5))
			local later = Scene.new(config())
			repo, store = later.repository, later.store
			settle(later.seed, repo, store, 1, 1023)
			later.seed(keyFor("actor-a"), owned())
			assert(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).ok)
			settle(later.seed, repo, store, 1024, 2047)
			assert(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).ok)
			settle(later.seed, repo, store, 2048, 2048)
			expect(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe("lease_not_owned")
		end)
		it("settles the release it applied itself however many other releases finish first", function()
			local scene = Scene.new(config())
			local repo = scene.repository
			scene.seed(keyFor("actor-a"), owned())
			local crowded = false
			local store: LeaseStore.Store
			store = {
				read = scene.store.read,
				update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
					local committed = scene.store.update(key, transform)
					if not crowded then
						crowded = true
						settle(scene.seed, repo, store, 1, 2048)
					end
					return committed
				end,
			}
			local released = repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4)
			assert(released.ok)
			expect(released.value):toEqual(free(5))
			expect(repo.release(store, keyFor, "actor-a", "session-a", "acquire-a", 4).reason):toBe("lease_not_owned")
		end)
		it("maps every refused release to its reason without changing the record", function()
			local foreign = owned()
			foreign.characterId = "actor-b"
			local cases: { { stored: unknown, session: string, acquisition: string, revision: number, reason: string } } =
				{
					{ session = "session-a", acquisition = "acquire-a", revision = 4, reason = "lease_missing" },
					{
						stored = "corrupt",
						session = "session-a",
						acquisition = "acquire-a",
						revision = 4,
						reason = "record_invalid",
					},
					{
						stored = foreign,
						session = "session-a",
						acquisition = "acquire-a",
						revision = 4,
						reason = "identity_mismatch",
					},
					{
						stored = owned(),
						session = "session-b",
						acquisition = "acquire-a",
						revision = 4,
						reason = "lease_not_owned",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-b",
						revision = 4,
						reason = "lease_not_owned",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 3,
						reason = "lease_stale",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 5,
						reason = "lease_stale",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 101,
						reason = "revision_invalid",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = -1,
						reason = "revision_invalid",
					},
					{
						stored = owned(),
						session = "session-a",
						acquisition = "acquire-a",
						revision = 0.5,
						reason = "revision_invalid",
					},
				}
			for _, case in cases do
				local scene = Scene.new(config())
				if case.stored ~= nil then
					scene.seed(keyFor("actor-a"), case.stored)
				end
				local refused = scene.repository.release(
					scene.store,
					keyFor,
					"actor-a",
					case.session,
					case.acquisition,
					case.revision
				)
				expect(refused.ok):toBe(false)
				expect(refused.value):toBeNil()
				expect(refused.reason):toBe(case.reason)
				expect(Result.unwrap(scene.store.read(keyFor("actor-a")))):toEqual(case.stored)
			end
			local scene = Scene.new(config())
			local terminal = owned()
			terminal.revision = 100
			for _, case in
				{
					{ outcome = Result.fail("offline"), reason = "offline" },
					{ outcome = Result.fail("callback_cancelled"), reason = "store_failure" },
					{ outcome = Result.ok(nil), reason = "readback_mismatch" },
					{ outcome = Result.ok("corrupt"), reason = "readback_mismatch" },
					{ outcome = Result.ok(terminal), reason = "revision_max" },
				}
			do
				local store = answering(case.outcome)
				expect(
					scene.repository.release(store, keyFor, "actor-a", "session-a", "acquire-a", terminal.revision).reason
				):toBe(case.reason)
			end
			expect(
				scene.repository.release(answering(Result.ok(free(5))), keyFor, "actor-a", "session-a", "acquire-a", 4).reason
			):toBe("lease_not_owned")
		end)
		it("retires and restores by witness and replays both without a write", function()
			local scene = Scene.new(config())
			local repo, store = scene.repository, scene.store
			scene.seed(keyFor("actor-a"), owned())
			local proof = witness(3)
			local retired = repo.retire(store, keyFor, proof)
			assert(retired.ok)
			expect(retired.reason):toBeNil()
			expect(retired.value.retirement):toEqual({
				operationId = "retire-a",
				fingerprint = "identity",
				fence = 3,
				retiredAtUnix = 900,
			})
			expect(retired.value.sessionId):toBe("session-a")
			expect(retired.value.revision):toBe(4)
			expect(proof):toEqual(witness(3))
			local writes = scene.writes()
			expect(repo.retire(store, keyFor, witness(3)).value):toEqual(retired.value)
			expect(scene.writes()):toBe(writes)
			local restored = repo.restore(store, keyFor, witness(3))
			assert(restored.ok)
			expect(restored.value):toEqual(owned())
			writes = scene.writes()
			expect(repo.restore(store, keyFor, witness(3)).value):toEqual(owned())
			expect(scene.writes()):toBe(writes)
		end)
		it("refuses invalid, stale, foreign and conflicting retirement transitions", function()
			local scene = Scene.new(config())
			local repo, store = scene.repository, scene.store
			local malformed: { unknown } = { false, "witness", {}, claim(3), witness(0), witness(101), witness(1.5) }
			for _, raw in malformed do
				expect(repo.retire(answering(Result.fail("unreachable")), keyFor, raw).reason):toBe("witness_invalid")
				expect(repo.restore(answering(Result.fail("unreachable")), keyFor, raw).reason):toBe("witness_invalid")
			end
			expect(repo.retire(answering(Result.fail("unreachable")), keyFor, nil).reason):toBe("witness_invalid")
			assert(repo.retire(store, keyFor, witness(5)).ok)
			local writes = scene.writes()
			local forged = witness(5)
			forged.fingerprint = "forged"
			expect(repo.retire(store, keyFor, forged).reason):toBe("receipt_conflict")
			expect(repo.retire(store, keyFor, witness(4)).reason):toBe("stale_fence")
			expect(repo.retire(store, keyFor, witness(5, "retire-b")).reason):toBe("stale_fence")
			expect(repo.restore(store, keyFor, witness(5, "retire-b")).reason):toBe("retirement_not_owned")
			expect(repo.restore(store, keyFor, forged).reason):toBe("receipt_conflict")
			expect(repo.restore(store, keyFor, witness(4)).reason):toBe("stale_fence")
			local stranger = witness(6)
			stranger.characterId = "actor-b"
			expect(repo.retire(store, function(): string
				return keyFor("actor-a")
			end, stranger).reason):toBe("identity_mismatch")
			expect(scene.record.retired(Result.unwrap(store.read(keyFor("actor-a"))))):toBe(true)
			expect(scene.writes()):toBe(writes)
			local settled = assert((scene.record.retire(nil, witness(5))))
			local foreign = assert((scene.record.retire(nil, stranger)))
			for _, case in
				{
					{ outcome = Result.fail("offline"), reason = "offline" },
					{ outcome = Result.fail("callback_cancelled"), reason = "store_failure" },
					{ outcome = Result.ok(nil), reason = "record_invalid" },
					{ outcome = Result.ok(foreign), reason = "identity_mismatch" },
				}
			do
				expect(repo.retire(answering(case.outcome), keyFor, witness(5)).reason):toBe(case.reason)
				expect(repo.restore(answering(case.outcome), keyFor, witness(5)).reason):toBe(case.reason)
			end
			expect(repo.retire(answering(Result.ok(free(0))), keyFor, witness(5)).reason):toBe("retirement_conflict")
			expect(repo.restore(answering(Result.ok(settled)), keyFor, witness(5)).reason):toBe("retirement_conflict")
		end)
		it("records an arrival only for the exact holder below its acquired revision", function()
			local scene = Scene.new(config())
			local repo, store = scene.repository, scene.store
			scene.seed(keyFor("actor-a"), owned())
			local proof = claim(3)
			local arrived = repo.arrive(store, keyFor, proof)
			assert(arrived.ok)
			expect(arrived.value.arrival):toEqual({
				sessionId = "session-a",
				acquisitionId = "acquire-a",
				fence = 3,
				arrivedAtUnix = 900,
			})
			expect(arrived.value.revision):toBe(4)
			expect(proof):toEqual(claim(3))
			local writes = scene.writes()
			expect(repo.arrive(store, keyFor, claim(3)).value):toEqual(arrived.value)
			expect(scene.writes()):toBe(writes)
			expect(repo.arrive(store, keyFor, claim(2)).reason):toBe("stale_fence")
			expect(repo.arrive(store, keyFor, claim(4)).reason):toBe("fence_unacquired")
			for _, change in
				{
					{ key = "sessionId", value = "session-b" },
					{ key = "acquisitionId", value = "acquire-b" },
				}
			do
				local foreign = claim(3)
				if change.key == "sessionId" then
					foreign.sessionId = change.value
				else
					foreign.acquisitionId = change.value
				end
				expect(repo.arrive(store, keyFor, foreign).reason):toBe("lease_not_owned")
			end
			local stale = claim(3)
			stale.revision = 3
			expect(repo.arrive(store, keyFor, stale).reason):toBe("lease_stale")
			expect(scene.writes()):toBe(writes)
			expect(Result.unwrap(store.read(keyFor("actor-a")))):toEqual(arrived.value)
		end)
		it("refuses invalid claims, absent or retired leases and conflicting arrival readback", function()
			local scene = Scene.new(config())
			local repo = scene.repository
			local malformed: { unknown } = { false, "claim", {}, witness(3), claim(0), claim(101), claim(1.5) }
			for _, raw in malformed do
				expect(repo.arrive(answering(Result.fail("unreachable")), keyFor, raw).reason):toBe("claim_invalid")
			end
			expect(repo.arrive(scene.store, keyFor, claim(3)).reason):toBe("lease_not_owned")
			expect(scene.writes()):toBe(0)
			scene.seed(keyFor("actor-a"), owned())
			assert(repo.retire(scene.store, keyFor, witness(3)).ok)
			expect(repo.arrive(scene.store, keyFor, claim(3)).reason):toBe("character_retired")
			for _, case in
				{
					{ outcome = Result.fail("offline"), reason = "offline" },
					{ outcome = Result.fail("callback_cancelled"), reason = "store_failure" },
					{ outcome = Result.ok("corrupt"), reason = "record_invalid" },
					{ outcome = Result.ok(owned()), reason = "arrival_conflict" },
				}
			do
				expect(repo.arrive(answering(case.outcome), keyFor, claim(3)).reason):toBe(case.reason)
			end
		end)
	end)
end
