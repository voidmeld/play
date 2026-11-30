--!strict

local Bdd = require("@verify/src/bdd")
local Host = require("./quest-durability")
local Journal = require("../core/quest/journal")
local LeaseStores = require("../core/identity/character-lease-store")
local Leases = require("../core/identity/character-lease")
local ProfileSessions = require("../core/persistence/profile-session")
local Verify = require("@verify/src/core")

type Snapshot = { exists: boolean, generation: number, encoded: Host.Quests, private: string }
local lease = Leases.create({
	schemaVersion = 7,
	maxRevision = 10000,
	maxTime = 10000,
	maxFence = 10000,
	characterIdLimit = 64,
	zoneIdLimit = 64,
	sessionIdLimit = 64,
	acquisitionIdLimit = 64,
	operationIdLimit = 64,
	fingerprintLimit = 128,
	migrate = function(value: unknown): unknown
		return value
	end,
})
local leaseStore = LeaseStores.create({ record = lease, identityLimit = 64, zoneIdLimit = 64 })
local profiles = ProfileSessions.create({
	leaseSeconds = 20,
	renewBeforeSeconds = 5,
	coalesceSeconds = 2,
	shutdownSeconds = 5,
	ordinaryReason = "ordinary",
	immediateReasons = {},
})
local journal = Journal.journal({
	version = 7,
	maxIdLength = 32,
	maxCharacterIdLength = 64,
	maxEventIdLength = 32,
	maxEvents = 8,
	maxQuests = 16,
	maxCounts = 8,
	maxStep = 16,
	maxCount = 100,
	eventPrefix = "receipt:",
	statuses = { active = true, claimed = true },
	claimableStatuses = { active = true },
	receiptStatus = "claimed",
	eventIdAllowed = function(_id: string): boolean
		return true
	end,
})
local RECOVERY: Host.LapseRecovery = { reasons = { store_unavailable = true }, maxAttempts = 50 }
local function rig(recovery: Host.LapseRecovery?)
	local raw: { [string]: unknown } = {}
	local snapshots: { [string]: Snapshot } = {}
	local pending: { () -> () } = {}
	local renewals: { () -> () } = {}
	type Due = { at: number, run: () -> () }
	local due: { Due } = {}
	local attempts: { [string]: number } = {}
	local control = {
		clock = 0,
		failures = 0,
		saves = 0,
		diverge = false,
		reenter = false,
		failedSubject = "",
		releaseFailures = 0,
		acquireFailures = 0,
		leaseFailures = 0,
		acquireReason = "",
		acquireCalls = 0,
		acquireCommits = false,
		scheduleUnavailable = false,
	}
	local handle: Host.Handle? = nil
	local store: Host.OutcomeStore = {
		read = function(key: string): LeaseStores.StoreOutcome
			return { ok = true, value = raw[key] }
		end,
		update = function(key: string, transform: (unknown) -> unknown): LeaseStores.StoreOutcome
			if string.sub(key, 1, 6) == "lease:" and control.leaseFailures > 0 then
				control.leaseFailures -= 1
				return { ok = false, reason = "lease_pending" }
			end
			local value = transform(raw[key])
			if value == nil then
				return { ok = false, value = nil, reason = "callback_cancelled" }
			end
			raw[key] = value
			return { ok = true, value = value }
		end,
	}
	local configured = Host.configure({
		journal = journal,
		copyLease = lease.copy,
		renew = leaseStore.renew,
		release = function(storePort, keyFor, character, session, acquisition, revision): LeaseStores.Outcome
			if control.releaseFailures > 0 then
				control.releaseFailures -= 1
				return { ok = false, value = nil, reason = "release_pending" }
			end
			return leaseStore.release(storePort, keyFor, character, session, acquisition, revision)
		end,
		snapshot = function(snapshot: Snapshot): Host.SnapshotView
			return { found = snapshot.exists, revision = snapshot.generation, quests = snapshot.encoded }
		end,
		leaseSeconds = 20,
		renewSeconds = 5,
		retrySeconds = 1,
		defaultSaveDelay = 2,
		maxConsecutiveSaveFailures = if recovery ~= nil then 1000 else 2,
		fenceLossReasons = { lease_stale = true, lease_lost = true, lease_expired = true, lease_not_owned = true },
		lapseRecovery = recovery,
		session = {
			acquireAndHydrate = function(
				deps: Host.SessionDependencies,
				zone: string,
				character: string,
				session: string,
				acquisition: string
			): Host.Acquisition<Snapshot>
				control.acquireCalls += 1
				if control.acquireReason ~= "" then
					if control.acquireCommits then
						control.acquireCommits = false
						leaseStore.acquire(
							deps.store,
							deps.leaseKeyFor,
							character,
							session,
							acquisition,
							deps.clock(),
							20,
							nil,
							nil,
							zone
						)
					end
					return { ok = false, reason = control.acquireReason }
				end
				if control.acquireFailures > 0 then
					control.acquireFailures -= 1
					return { ok = false, reason = "acquire_pending" }
				end
				local acquired = leaseStore.acquire(
					deps.store,
					deps.leaseKeyFor,
					character,
					session,
					acquisition,
					deps.clock(),
					20,
					nil,
					nil,
					zone
				)
				if not acquired.ok then
					return { ok = false, reason = acquired.reason }
				end
				local state = assert(profiles.openAcquired(deps.clock(), acquired.value.expiresAt))
				local key = deps.zoneKeyFor(zone, character)
				local snapshot = snapshots[key] or { exists = false, generation = 0, encoded = {}, private = "opaque" }
				if control.diverge then
					snapshot = { exists = true, generation = snapshot.generation + 1, encoded = {}, private = "opaque" }
				end
				return { ok = true, session = state, lease = acquired.value, zoneSnapshot = snapshot }
			end,
			saveZoneQuests = function(
				deps: Host.SessionDependencies,
				_state: Host.SessionState,
				held: Host.Lease,
				snapshot: Snapshot,
				quests: Host.Quests
			): Host.SaveOutcome<Snapshot>
				attempts[held.characterId] = (attempts[held.characterId] or 0) + 1
				if
					control.failures > 0 and (control.failedSubject == "" or control.failedSubject == held.characterId)
				then
					control.failures -= 1
					return { ok = false, reason = "write_pending" }
				end
				local renewed = leaseStore.renew(
					deps.store,
					deps.leaseKeyFor,
					held.characterId,
					assert(held.sessionId),
					assert(held.acquisitionId),
					held.revision,
					deps.clock(),
					20
				)
				if not renewed.ok then
					return { ok = false, reason = renewed.reason }
				end
				if control.reenter then
					control.reenter = false
					assert(
						assert(handle).markDirty(
							held.characterId,
							assert(
								journal.create("zone", held.characterId, { later = { status = "active", step = 0 } })
							)
						)
					)
				end
				local nextSnapshot = {
					exists = true,
					generation = snapshot.generation + 1,
					encoded = quests,
					private = snapshot.private,
				}
				snapshots[deps.zoneKeyFor("zone", held.characterId)] = nextSnapshot
				control.saves += 1
				return { ok = true, lease = renewed.value, zoneSnapshot = nextSnapshot }
			end,
		},
	})
	local deps: Host.Deps = {
		store = store,
		leaseKeyFor = function(character: string): string
			return "lease:" .. character
		end,
		zoneKeyFor = function(zone: string, character: string): string
			return zone .. ":" .. character
		end,
		clock = function(): number
			return control.clock
		end,
		schedule = function(delay: number, callback: () -> ())
			assert(not control.scheduleUnavailable, "scheduler_unavailable")
			table.insert(pending, callback)
			table.insert(due, { at = control.clock + delay, run = callback })
		end,
		scheduleLeaseRenewal = function(delay: number, callback: () -> ())
			table.insert(renewals, callback)
			table.insert(due, { at = control.clock + delay, run = callback })
		end,
	}
	handle = configured.new(deps)
	local function record(character: string, id: string): Journal.Record
		return assert(journal.create("zone", character, { [id] = { status = "active", step = 0 } }))
	end
	local function advance(target: number)
		while true do
			table.sort(due, function(left: Due, right: Due): boolean
				return left.at < right.at
			end)
			local item = due[1]
			if item == nil or item.at > target then
				break
			end
			table.remove(due, 1)
			control.clock = math.max(control.clock, item.at)
			item.run()
		end
		control.clock = target
	end
	local function outage(reason: string)
		control.acquireReason = reason
		control.leaseFailures = if reason == "" then 0 else 1000
	end
	return {
		advance = advance,
		outage = outage,
		waiting = function(): number
			return #due
		end,
		handle = assert(handle),
		control = control,
		attempts = attempts,
		newHandle = function(): Host.Handle
			return configured.new(deps)
		end,
		pending = pending,
		renewals = renewals,
		snapshots = snapshots,
		raw = raw,
		record = record,
	}
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("leased quest durability host", function()
		it("keeps a lone attachment writable through repeated renewal intervals", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			for index = 1, 5 do
				r.control.clock = index * 5
				local due = table.clone(r.renewals)
				table.clear(r.renewals)
				for _, callback in due do
					callback()
				end
			end
			expect(#r.renewals):toBe(1)
			expect(assert(lease.copy(r.raw["lease:c"])).revision):toBe(6)
			r.control.clock += 10
			expect(r.handle.canWrite("c")):toBe(true)
			assert(r.handle.markDirty("c", r.record("c", "q")))
			r.pending[1]()
			expect(r.snapshots["zone:c"].encoded.q.status):toBe("active")
			assert(r.handle.detach("c").ok)
		end)
		it("retains accepted progress through transient renewal and flush refusals", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "q")))
			r.control.clock, r.control.leaseFailures = 5, 3
			r.renewals[1]()
			expect(r.handle.phase("c")):toBe("active")
			local callbacks = table.clone(r.pending)
			table.clear(r.pending)
			for _, callback in callbacks do
				callback()
			end
			expect(r.snapshots["zone:c"]):toBe(nil)
			expect(r.handle.phase("c")):toBe("active")
			expect(#r.pending):toBe(1)
			r.pending[1]()
			expect(r.snapshots["zone:c"].encoded.q.status):toBe("active")
			assert(r.handle.detach("c").ok)
		end)
		it("refuses new progress with the reacquisition reason after renewal stays unavailable", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			r.control.leaseFailures = 100
			for index = 1, 4 do
				r.control.clock = index * 5
				local due = table.clone(r.renewals)
				table.clear(r.renewals)
				for _, callback in due do
					callback()
				end
			end
			expect(r.handle.canWrite("c")):toBe(false)
			expect(r.handle.markDirty("c", r.record("c", "q"))):toBe(false)
			expect(r.handle.flush("c").ok):toBe(false)
			expect(r.handle.detach("c").reason):toBe("lease_pending")
			expect(r.snapshots["zone:c"]):toBe(nil)
		end)
		it("coalesces repeated dirty journals and persists only the newest detached projection", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "first")))
			assert(r.handle.markDirty("c", r.record("c", "latest")))
			expect(#r.pending):toBe(1)
			r.pending[1]()
			expect(r.control.saves):toBe(1)
			expect(r.snapshots["zone:c"].encoded.first):toBe(nil)
			expect(r.snapshots["zone:c"].encoded.latest.status):toBe("active")
			assert(r.handle.detach("c").ok)
			local rejoined = r.handle.attach("zone", "c", "next", "next-acquisition")
			assert(rejoined.ok)
			expect(rejoined.quests.latest.status):toBe("active")
		end)
		it("retries only the failed subject of an accepted batch", function()
			local r = rig()
			for _, id in { "a", "b" } do
				assert(r.handle.attach("zone", id, "session", id).ok)
			end
			assert(r.handle.markDirtyBatch({
				{ characterId = "a", record = r.record("a", "q") },
				{ characterId = "b", record = r.record("b", "q") },
			}))
			r.control.failedSubject, r.control.failures = "b", 1
			local pending = table.clone(r.pending)
			table.clear(r.pending)
			for _, callback in pending do
				callback()
			end
			expect(r.attempts.a):toBe(1)
			expect(r.attempts.b):toBe(1)
			expect(r.snapshots["zone:a"].encoded.q.status):toBe("active")
			expect(r.snapshots["zone:b"]):toBe(nil)
			expect(#r.pending):toBe(1)
			r.pending[1]()
			expect(r.attempts.a):toBe(1)
			expect(r.attempts.b):toBe(2)
			expect(r.snapshots["zone:b"].encoded.q.status):toBe("active")
		end)
		it("retains every accepted batch journal when the scheduler refuses the callback", function()
			local r = rig()
			for _, id in { "a", "b" } do
				assert(r.handle.attach("zone", id, "session", id).ok)
			end
			r.control.scheduleUnavailable = true
			assert(r.handle.markDirtyBatch({
				{ characterId = "a", record = r.record("a", "q") },
				{ characterId = "b", record = r.record("b", "q") },
			}))
			expect(#r.pending):toBe(0)
			local outcomes = r.handle.drain()
			for _, id in { "a", "b" } do
				expect(outcomes[id].ok):toBe(true)
				expect(r.snapshots["zone:" .. id].encoded.q.status):toBe("active")
			end
		end)
		it("retries a failed admission without letting a second holder displace the live owner", function()
			local r = rig()
			r.control.acquireFailures = 1
			expect(r.handle.attach("zone", "c", "session", "acquisition").reason):toBe("acquire_pending")
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			local other = r.newHandle()
			expect(other.attach("zone", "c", "other", "other-acquisition").reason):toBe("lease_held")
			expect(other.markDirty("c", r.record("c", "q"))):toBe(false)
			expect(r.handle.markDirty("c", r.record("c", "q"))):toBe(true)
		end)
		it("adopts only a newer live lease from the exact same session and acquisition", function()
			for _, stage in { "before", "after-expiry", "between-mark-and-flush", "other-acquisition" } do
				local r = rig()
				assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
				local bumped = assert(lease.copy(r.raw["lease:c"]))
				bumped.revision += 1
				bumped.expiresAt = 80
				if stage == "other-acquisition" then
					bumped.acquisitionId = "other"
				end
				r.raw["lease:c"] = bumped
				r.control.clock = if stage == "after-expiry"
					then 21
					elseif stage == "between-mark-and-flush" then 19
					else 1
				assert(r.handle.markDirty("c", r.record("c", "q")))
				if stage == "between-mark-and-flush" then
					r.control.clock = 21
				end
				local callbacks = table.clone(r.pending)
				table.clear(r.pending)
				for _, callback in callbacks do
					callback()
				end
				callbacks = table.clone(r.pending)
				for _, callback in callbacks do
					callback()
				end
				if stage == "other-acquisition" then
					expect(r.handle.phase("c")):toBe("fenced")
					expect(r.snapshots["zone:c"]):toBe(nil)
					expect(r.handle.detach("c").reason):toBe("lease_not_owned")
					expect(assert(lease.copy(r.raw["lease:c"])).acquisitionId):toBe("other")
				else
					expect(r.handle.phase("c")):toBe("active")
					expect(r.snapshots["zone:c"].encoded.q.status):toBe("active")
					assert(r.handle.detach("c").ok)
				end
			end
		end)
		it("keeps failed detach phases retryable without repeating a committed save", function()
			for _, boundary in { "save", "release" } do
				local r = rig()
				assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
				assert(r.handle.markDirty("c", r.record("c", "q")))
				if boundary == "save" then
					r.control.failures = 1
				else
					r.control.releaseFailures = 1
				end
				expect(r.handle.detach("c").ok):toBe(false)
				expect(r.handle.phase("c")):toBe(if boundary == "save" then "stopping" else "release")
				expect(r.handle.attach("zone", "c", "other", "other-acquisition").reason):toBe("already_attached")
				assert(r.handle.detach("c").ok)
				expect(r.control.saves):toBe(1)
				expect(r.attempts.c):toBe(if boundary == "save" then 2 else 1)
				expect(r.handle.phase("c")):toBe(nil)
				expect(assert(lease.copy(r.raw["lease:c"])).sessionId):toBe(nil)
				local joined = r.handle.attach("zone", "c", "other", "other-acquisition")
				assert(joined.ok)
				expect(joined.quests.q.status):toBe("active")
			end
		end)
		it("drains all dirty and clean attachments and releases each exact lease", function()
			local r = rig()
			for _, id in { "a", "b" } do
				assert(r.handle.attach("zone", id, "session", id).ok)
			end
			assert(r.handle.markDirty("a", r.record("a", "q")))
			local outcomes = r.handle.drain()
			for _, id in { "a", "b" } do
				expect(outcomes[id].ok):toBe(true)
				expect(r.handle.isAttached(id)):toBe(false)
				expect(assert(lease.copy(r.raw["lease:" .. id])).sessionId):toBe(nil)
			end
			expect(r.snapshots["zone:a"].encoded.q.status):toBe("active")
			expect(r.snapshots["zone:b"]):toBe(nil)
		end)
		it("flushes a copied journal and releases only after pending work drains", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "q")))
			expect(r.handle.detach("c").ok):toBe(true)
			expect(r.snapshots["zone:c"].encoded.q.status):toBe("active")
			expect(r.snapshots["zone:c"].private):toBe("opaque")
			expect(r.handle.isAttached("c")):toBe(false)
			expect(assert(lease.copy(r.raw["lease:c"])).sessionId):toBeNil()
		end)
		it("prepares a dirty batch atomically and rejects metatable payloads", function()
			local r = rig()
			assert(r.handle.attach("zone", "a", "session", "acquisition").ok)
			expect(r.handle.markDirtyBatch({
				{ characterId = "a", record = r.record("a", "q") },
				{ characterId = "b", record = r.record("b", "q") },
			})):toBe(false)
			expect(r.handle.flush("a").skipped):toBe(true)
			expect(r.control.saves):toBe(0)
			local wrapped = setmetatable({ quests = {} }, {})
			expect(r.handle.markDirty("a", wrapped)):toBe(false)
		end)
		it("stops admitting writes after repeated failures while retaining a drainable record", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "q")))
			r.control.failures = 2
			expect(r.handle.flush("c").ok):toBe(false)
			expect(r.handle.flush("c").ok):toBe(false)
			expect(r.handle.phase("c")):toBe("stopping")
			expect(r.handle.markDirty("c", r.record("c", "later"))):toBe(false)
			expect(r.handle.detach("c").ok):toBe(true)
			expect(r.snapshots["zone:c"].encoded.q.status):toBe("active")
		end)
		it("does not let old save or retry callbacks flush a replacement attachment", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "first")))
			local stale = assert(r.pending[1])
			r.control.failures = 1
			expect(r.handle.flush("c").ok):toBe(false)
			local staleRetry = assert(r.pending[2])
			assert(r.handle.detach("c").ok)
			assert(r.handle.attach("zone", "c", "other", "other-acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "second")))
			local saves = r.control.saves
			stale()
			staleRetry()
			expect(r.control.saves):toBe(saves)
			expect(r.handle.flush("c").ok):toBe(true)
		end)
		it("retains updates accepted during an in-flight save", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "first")))
			r.control.reenter = true
			assert(r.handle.flush("c").ok)
			expect(r.snapshots["zone:c"].encoded.first ~= nil):toBe(true)
			assert(r.handle.flush("c").ok)
			expect(r.snapshots["zone:c"].encoded.later ~= nil):toBe(true)
		end)
		it("renews ownership and fences reacquisition against a divergent snapshot", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			r.control.clock = 5
			assert(r.renewals[1])()
			expect(assert(lease.copy(r.raw["lease:c"])).expiresAt):toBe(25)
			r.control.clock = 26
			r.control.diverge = true
			expect(r.handle.markDirty("c", r.record("c", "q"))):toBe(false)
			expect(r.handle.phase("c")):toBe("fenced")
		end)
		it("resumes saving after an outage longer than the lease and stays writable", function()
			local r = rig(RECOVERY)
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "q")))
			r.outage("store_unavailable")
			r.advance(40)
			expect(r.handle.phase("c")):toBe("active")
			expect(r.handle.canWrite("c")):toBe(false)
			expect(r.snapshots["zone:c"]):toBe(nil)
			expect(r.handle.markDirty("c", r.record("c", "refused"))):toBe(false)
			r.outage("")
			r.advance(60)
			expect(r.snapshots["zone:c"].encoded.q.status):toBe("active")
			expect(r.snapshots["zone:c"].encoded.refused):toBe(nil)
			expect(r.handle.markDirty("c", r.record("c", "later"))):toBe(true)
			r.advance(200)
			expect(r.snapshots["zone:c"].encoded.later.status):toBe("active")
			expect(r.handle.canWrite("c")):toBe(true)
			expect(r.handle.detach("c").ok):toBe(true)
			expect(r.handle.attach("zone", "c", "session", "next").ok):toBe(true)
		end)
		it("settles a detach started in the outage without the retry wait", function()
			local r = rig(RECOVERY)
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			r.outage("store_unavailable")
			assert(r.handle.markDirty("c", r.record("c", "q")))
			r.advance(22)
			expect(r.handle.detach("c").ok):toBe(false)
			expect(r.handle.phase("c")):toBe("stopping")
			r.outage("")
			expect(r.handle.detach("c").ok):toBe(true)
			expect(r.snapshots["zone:c"].encoded.q.status):toBe("active")
			expect(r.handle.attach("zone", "c", "session", "next").ok):toBe(true)
		end)
		it("fences without writing when a successor took the lease in the outage", function()
			for _, departed in { false, true } do
				local r = rig(RECOVERY)
				assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
				assert(r.handle.markDirty("c", r.record("c", "stale")))
				r.outage("store_unavailable")
				r.advance(30)
				expect(r.handle.phase("c")):toBe("active")
				r.outage("")
				local successor = r.newHandle()
				assert(successor.attach("zone", "c", "successor", "successor-acquisition").ok)
				assert(successor.markDirty("c", r.record("c", "kept")))
				assert(successor.flush("c").ok)
				if departed then
					assert(successor.detach("c").ok)
				end
				local saves = r.control.saves
				r.advance(60)
				expect(r.handle.phase("c")):toBe("fenced")
				expect(r.handle.markDirty("c", r.record("c", "stale"))):toBe(false)
				expect(r.handle.flush("c").ok):toBe(false)
				expect(r.handle.detach("c").ok):toBe(false)
				expect(r.control.saves):toBe(saves)
				expect(r.snapshots["zone:c"].encoded.kept.status):toBe("active")
				expect(r.snapshots["zone:c"].encoded.stale):toBe(nil)
			end
		end)
		it("checks the snapshot again when an uncertain reacquisition committed after a successor left", function()
			local r = rig(RECOVERY)
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "stale")))
			r.outage("store_unavailable")
			r.advance(30)
			r.control.leaseFailures = 0
			r.control.acquireReason = ""
			local successor = r.newHandle()
			assert(successor.attach("zone", "c", "successor", "successor-acquisition").ok)
			assert(successor.markDirty("c", r.record("c", "kept")))
			assert(successor.detach("c").ok)
			r.control.acquireReason, r.control.acquireCommits = "store_unavailable", true
			r.advance(36)
			expect(r.control.acquireCommits):toBe(false)
			expect(assert(lease.copy(r.raw["lease:c"])).sessionId):toBe("session")
			r.control.acquireReason = ""
			r.advance(60)
			expect(r.handle.phase("c")):toBe("fenced")
			expect(r.snapshots["zone:c"].encoded.kept.status):toBe("active")
			expect(r.snapshots["zone:c"].encoded.stale):toBe(nil)
		end)
		it("fences at once on a refusal outside the recovery reasons and by default", function()
			for _, optedIn in { true, false } do
				local r = rig(if optedIn then RECOVERY else nil)
				assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
				r.outage(if optedIn then "character_retired" else "store_unavailable")
				r.advance(40)
				expect(r.handle.phase("c")):toBe("fenced")
				expect(r.control.acquireCalls):toBe(2)
				r.outage("")
				r.advance(200)
				expect(r.handle.phase("c")):toBe("fenced")
				expect(r.control.acquireCalls):toBe(2)
			end
		end)
		it("spaces reacquisition by the backoff however often writes arrive and stops at the limit", function()
			local r = rig({ reasons = { store_unavailable = true }, maxAttempts = 4 })
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "q")))
			r.outage("store_unavailable")
			r.advance(20.5)
			for _ = 1, 50 do
				r.handle.markDirty("c", r.record("c", "q"))
				r.handle.flush("c")
			end
			expect(r.control.acquireCalls):toBe(2)
			r.advance(400)
			expect(r.handle.phase("c")):toBe("fenced")
			expect(r.control.acquireCalls):toBe(5)
			expect(r.waiting()):toBe(0)
			r.outage("")
			r.advance(500)
			expect(r.control.acquireCalls):toBe(5)
		end)
		it("rejects an invalid attempt limit", function()
			for _, maxAttempts in { 0, 1.5, -1 } do
				expect(pcall(rig, { reasons = {}, maxAttempts = maxAttempts })):toBe(false)
			end
		end)
	end)
end
