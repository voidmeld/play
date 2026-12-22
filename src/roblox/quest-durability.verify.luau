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
local function rig(recovery: Host.LapseRecovery?, repair: Host.RepairProgress?, renewSeconds: number?)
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
		interrupt = function() end,
		saving = function() end,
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
		renewSeconds = renewSeconds or 5,
		retrySeconds = 1,
		defaultSaveDelay = 2,
		maxConsecutiveSaveFailures = if recovery ~= nil then 1000 else 2,
		fenceLossReasons = { lease_stale = true, lease_lost = true, lease_expired = true, lease_not_owned = true },
		lapseRecovery = recovery,
		repairProgress = repair,
		session = {
			acquireAndHydrate = function(
				deps: Host.SessionDependencies,
				zone: string,
				character: string,
				session: string,
				acquisition: string
			): Host.Acquisition<Snapshot>
				control.acquireCalls += 1
				control.interrupt()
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
				control.saving()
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
			expect(r.handle.admitDirty("c", r.record("c", "q"))):toEqual({ ok = false, reason = "lease_pending" })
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
			expect(r.handle.admitDirty("a", wrapped)):toEqual({ ok = false, reason = "record_invalid" })
			expect(r.handle.overwriteRecord("a", setmetatable(r.record("a", "q"), {}))):toEqual({
				ok = false,
				reason = "record_invalid",
			})
			expect(r.handle.flush("a").skipped):toBe(true)
		end)
		it("names every refused entry of a batch and installs none of it", function()
			local r = rig()
			for _, id in { "a", "b", "c" } do
				assert(r.handle.attach("zone", id, "session", id).ok)
			end
			assert(r.handle.stopWrites("c"))
			local stuck = assert(journal.create("zone", "b", { q = { status = "active", step = 2 } }))
			local updates: { unknown } = {
				{ characterId = "a", record = r.record("a", "q") },
				{ characterId = "b", record = stuck },
				{ characterId = "ghost", record = r.record("ghost", "q") },
				{ characterId = "a", record = r.record("a", "later") },
				7,
				{ record = r.record("a", "q") },
				setmetatable({ characterId = "a", record = r.record("a", "q") }, {}),
				{ characterId = "c", record = r.record("c", "q") },
			}
			local outcome = r.handle.admitDirtyBatch(updates)
			expect(outcome):toEqual({
				ok = false,
				refused = {
					{ index = 2, characterId = "b", reason = "quest_progress_counts_missing:q" },
					{ index = 3, characterId = "ghost", reason = "not_attached" },
					{ index = 4, characterId = "a", reason = "character_duplicate" },
					{ index = 5, reason = "update_invalid" },
					{ index = 6, reason = "update_invalid" },
					{ index = 7, reason = "update_invalid" },
					{ index = 8, characterId = "c", reason = "writes_stopped" },
				},
			})
			expect(table.isfrozen(outcome) and table.isfrozen(outcome.refused) and table.isfrozen(outcome.refused[1])):toBe(
				true
			)
			expect(r.handle.markDirtyBatch(updates)):toBe(false)
			for _, id in { "a", "b" } do
				expect(r.handle.flush(id).skipped):toBe(true)
			end
			expect(#r.pending):toBe(0)
			expect(r.control.saves):toBe(0)

			local kept: { unknown } = { updates[1] }
			local admitted = r.handle.admitDirtyBatch(kept)
			expect(admitted):toEqual({ ok = true, refused = {} })
			expect(table.isfrozen(admitted) and table.isfrozen(admitted.refused)):toBe(true)
			expect(#r.pending):toBe(1)
			assert(r.handle.flush("a").ok)
			expect(r.snapshots["zone:a"].encoded.q.status):toBe("active")
			expect(r.snapshots["zone:b"]):toBe(nil)
			expect(r.handle.admitDirtyBatch({})):toEqual({ ok = true, refused = {} })
		end)
		it("refuses a journal it could not hydrate before it is saved", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			local stuck = assert(journal.create("zone", "c", { q = { status = "active", step = 1 } }))
			expect(r.handle.markDirty("c", stuck)):toBe(false)
			expect(r.handle.admitDirty("c", stuck)):toEqual({ ok = false, reason = "quest_progress_counts_missing:q" })
			expect(r.handle.admitDirty("c", { quests = { q = { status = "active", step = 3, counts = {} } } })):toEqual({
				ok = false,
				reason = "quest_progress_counts_missing:q",
			})
			expect(r.handle.admitDirty("c", { quests = { ["receipt:e"] = { status = "active", step = 0 } } })):toEqual({
				ok = false,
				reason = "reserved_quest_id:receipt:e",
			})
			expect(r.handle.markDirtyBatch({ { characterId = "c", record = stuck } })):toBe(false)
			expect(r.handle.overwriteRecord("c", stuck)):toEqual({
				ok = false,
				reason = "quest_progress_counts_missing:q",
			})
			expect(r.handle.flush("c").skipped):toBe(true)
			expect(#r.pending):toBe(0)
			expect(r.control.saves):toBe(0)
			assert(r.handle.detach("c").ok)
			expect(r.snapshots["zone:c"]):toBe(nil)
			local rejoined = r.handle.attach("zone", "c", "next", "next-acquisition")
			assert(rejoined.ok)
			expect(rejoined.found):toBe(false)

			local sound = { quests = { q = { status = "active", step = 1, counts = { found = 0 } } } }
			expect(r.handle.admitDirty("c", sound)):toEqual({ ok = true })
			expect(r.handle.admitDirty("c", { quests = { q = { status = "claimed", step = 4 } } }).ok):toBe(true)
			assert(r.handle.detach("c").ok)
			local returned = r.handle.attach("zone", "c", "last", "last-acquisition")
			assert(returned.ok)
			expect(returned.quests):toEqual({ q = { status = "claimed", step = 4 } })
			expect(returned.repaired):toBe(nil)
		end)
		it("stores progress marked while a failing overwrite was saving on the next flush or detach", function()
			for _, finish in { "flush", "detach" } do
				for _, earlier in { true, false } do
					local r = rig()
					assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
					if earlier then
						assert(r.handle.markDirty("c", r.record("c", "older")))
					end
					local marked = false
					r.control.failures = 1
					r.control.saving = function()
						r.control.saving = function() end
						marked = r.handle.markDirty("c", r.record("c", "newer"))
					end
					expect(r.handle.overwriteRecord("c", r.record("c", "replacement"))):toEqual({
						ok = false,
						reason = "write_pending",
					})
					expect(marked):toBe(true)
					expect(r.snapshots["zone:c"]):toBe(nil)
					if finish == "flush" then
						expect(r.handle.flush("c")):toEqual({ ok = true })
					else
						expect(r.handle.detach("c")):toEqual({ ok = true })
					end
					local stored: { string } = {}
					for questId in r.snapshots["zone:c"].encoded do
						table.insert(stored, questId)
					end
					expect(stored):toEqual({ "newer" })
				end
			end
		end)
		it("restores the earlier unsaved progress when a failing overwrite saw nothing newer marked", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "older")))
			r.control.failures = 1
			expect(r.handle.overwriteRecord("c", r.record("c", "replacement")).reason):toBe("write_pending")
			expect(r.handle.detach("c")):toEqual({ ok = true })
			local stored: { string } = {}
			for questId in r.snapshots["zone:c"].encoded do
				table.insert(stored, questId)
			end
			expect(stored):toEqual({ "older" })
			local bare = rig()
			assert(bare.handle.attach("zone", "c", "session", "acquisition").ok)
			bare.control.failures = 1
			expect(bare.handle.overwriteRecord("c", bare.record("c", "replacement")).reason):toBe("write_pending")
			expect(bare.handle.flush("c").skipped):toBe(true)
			expect(bare.handle.detach("c")):toEqual({ ok = true })
			expect(bare.snapshots["zone:c"]):toBe(nil)
		end)
		it("says why it refuses a single journal", function()
			local r = rig()
			expect(r.handle.admitDirty("c", r.record("c", "q"))):toEqual({ ok = false, reason = "not_attached" })
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			local function reason(record: unknown): string?
				local outcome = r.handle.admitDirty("c", record)
				expect(outcome.ok):toBe(false)
				expect(table.isfrozen(outcome)):toBe(true)
				expect(r.handle.markDirty("c", record)):toBe(false)
				return outcome.reason
			end
			expect(reason(nil)):toBe("record_invalid")
			expect(reason(7)):toBe("record_invalid")
			expect(reason(r.record("other", "q"))):toBe("identity_mismatch")
			expect(reason(assert(journal.create("elsewhere", "c", {})))):toBe("identity_mismatch")
			expect(reason({ version = 8, zoneId = "zone", characterId = "c", quests = {} })):toBe(
				"unsupported_version:8"
			)
			expect(reason({ quests = { q = { status = "lost", step = 0 } } })):toBe("invalid_quest_progress:q")
			expect(reason({ quests = 7 })):toBe("quests_not_a_table")
			expect(r.handle.flush("c").skipped):toBe(true)
			local admitted = r.handle.admitDirty("c", r.record("c", "q"))
			expect(admitted):toEqual({ ok = true })
			expect(table.isfrozen(admitted)):toBe(true)
			expect(r.handle.overwriteRecord("c", r.record("other", "q")).reason):toBe("identity_mismatch")
			expect(r.handle.overwriteRecord("c", { quests = {} }).reason):toBe("unsupported_version:nil")
			assert(r.handle.stopWrites("c"))
			r.control.clock = 21
			expect(reason(r.record("c", "later"))):toBe("writes_stopped")
			expect(r.control.acquireCalls):toBe(1)
			r.control.clock = 0
			assert(r.handle.detach("c").ok)
			expect(r.snapshots["zone:c"].encoded.q.status):toBe("active")
			expect(r.snapshots["zone:c"].encoded.later):toBe(nil)

			local failing = rig()
			assert(failing.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(failing.handle.markDirty("c", failing.record("c", "q")))
			failing.control.failures = 2
			expect(failing.handle.flush("c").ok):toBe(false)
			expect(failing.handle.flush("c").ok):toBe(false)
			expect(failing.handle.admitDirty("c", failing.record("c", "later"))):toEqual({
				ok = false,
				reason = "write_pending",
			})

			local waiting = rig(RECOVERY)
			assert(waiting.handle.attach("zone", "c", "session", "acquisition").ok)
			waiting.outage("store_unavailable")
			waiting.advance(40)
			expect(waiting.handle.phase("c")):toBe("active")
			expect(waiting.handle.admitDirty("c", waiting.record("c", "q"))):toEqual({
				ok = false,
				reason = "store_unavailable",
			})

			local saving = rig()
			assert(saving.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(saving.handle.markDirty("c", saving.record("c", "q")))
			saving.control.clock = 21
			local during: { Host.DirtyResult } = {}
			saving.control.saving = function()
				table.insert(during, saving.handle.admitDirty("c", saving.record("c", "later")))
			end
			saving.handle.flush("c")
			expect(during):toEqual({ { ok = false, reason = "lease_lost" } })
		end)
		it("checks the attachment again after a lease recovery that let other work run", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			r.control.clock = 21
			local during: { Host.DirtyResult } = {}
			r.control.interrupt = function()
				table.insert(during, r.handle.admitDirty("c", r.record("c", "nested")))
				r.handle.stopWrites("c")
			end
			expect(r.handle.admitDirty("c", r.record("c", "q"))):toEqual({ ok = false, reason = "writes_stopped" })
			expect(during):toEqual({ { ok = false, reason = "lease_reacquiring" } })
			expect(r.control.acquireCalls):toBe(2)
			expect(r.handle.phase("c")):toBe("stopping")
			assert(r.handle.detach("c").ok)
			expect(r.snapshots["zone:c"]):toBe(nil)

			local batch = rig()
			for _, id in { "a", "b" } do
				assert(batch.handle.attach("zone", id, "session", id).ok)
			end
			batch.control.clock = 5
			batch.renewals[1]()
			batch.control.clock = 21
			batch.control.interrupt = function()
				batch.handle.stopWrites("a")
			end
			local updates: { unknown } = {
				{ characterId = "ghost", record = batch.record("ghost", "q") },
				{ characterId = "a", record = batch.record("a", "q") },
				{ characterId = "shade", record = batch.record("shade", "q") },
				{ characterId = "b", record = batch.record("b", "q") },
			}
			expect(batch.handle.admitDirtyBatch(updates)):toEqual({
				ok = false,
				refused = {
					{ index = 1, characterId = "ghost", reason = "not_attached" },
					{ index = 2, characterId = "a", reason = "writes_stopped" },
					{ index = 3, characterId = "shade", reason = "not_attached" },
				},
			})
			expect(batch.control.acquireCalls):toBe(3)
			expect(batch.handle.phase("b")):toBe("active")
			expect(batch.handle.flush("b").skipped):toBe(true)
			expect(#batch.pending):toBe(0)
			batch.control.interrupt = function() end
			expect(batch.handle.admitDirtyBatch({ updates[4] })):toEqual({ ok = true, refused = {} })

			local departed = rig()
			for _, id in { "a", "b" } do
				assert(departed.handle.attach("zone", id, "session", id).ok)
			end
			departed.control.clock = 5
			departed.renewals[1]()
			departed.control.clock = 21
			departed.control.interrupt = function()
				assert(departed.handle.detach("a").ok)
			end
			expect(departed.handle.admitDirtyBatch({
				{ characterId = "a", record = departed.record("a", "q") },
				{ characterId = "b", record = departed.record("b", "q") },
			})):toEqual({ ok = false, refused = { { index = 1, characterId = "a", reason = "not_attached" } } })
			expect(departed.control.acquireCalls):toBe(3)
			expect(departed.handle.flush("b").skipped):toBe(true)
			expect(departed.snapshots["zone:a"]):toBe(nil)
		end)
		it("repairs a stored step without counts only from counts the game supplies", function()
			local asked: { { unknown } } = {}
			local answer: { [string]: number }? = { found = 2 }
			local r = rig(nil, function(zone, character, quest, progress): { [string]: number }?
				table.insert(asked, { zone, character, quest, progress })
				return answer
			end)
			local function strand(generation: number)
				r.snapshots["zone:c"] = {
					exists = true,
					generation = generation,
					encoded = {
						q = { status = "active", step = 2 },
						sound = { status = "active", step = 1, counts = { seen = 1 } },
						done = { status = "claimed", step = 3 },
						["receipt:e"] = { status = "claimed", step = 0 },
					},
					private = "opaque",
				}
			end
			strand(3)
			local attached = r.handle.attach("zone", "c", "session", "acquisition")
			assert(attached.ok)
			expect(attached.repaired):toEqual({ "q" })
			expect(table.isfrozen(assert(attached.repaired))):toBe(true)
			expect(asked):toEqual({ { "zone", "c", "q", { status = "active", step = 2 } } })
			expect(attached.quests):toEqual({
				q = { status = "active", step = 2, counts = { found = 2 } },
				sound = { status = "active", step = 1, counts = { seen = 1 } },
				done = { status = "claimed", step = 3 },
			})
			expect(attached.semanticEventIds):toEqual({ e = true })
			expect(r.snapshots["zone:c"].encoded.q.counts):toBe(nil)
			expect(#r.pending):toBe(1)
			r.pending[1]()
			expect(r.control.saves):toBe(1)
			expect(r.snapshots["zone:c"].generation):toBe(4)
			expect(r.snapshots["zone:c"].encoded.q):toEqual({ status = "active", step = 2, counts = { found = 2 } })
			expect(r.snapshots["zone:c"].encoded["receipt:e"]):toEqual({ status = "claimed", step = 0 })
			assert(r.handle.detach("c").ok)
			expect(r.control.saves):toBe(1)

			answer = nil
			local returned = r.handle.attach("zone", "c", "next", "next-acquisition")
			assert(returned.ok)
			expect(returned.repaired):toBe(nil)
			expect(#asked):toBe(1)
			expect(returned.quests.q.counts):toEqual({ found = 2 })
			expect(#r.pending):toBe(1)
			assert(r.handle.detach("c").ok)
			expect(r.control.saves):toBe(1)

			answer = { found = 5 }
			strand(9)
			r.control.scheduleUnavailable = true
			local again = r.handle.attach("zone", "c", "third", "third-acquisition")
			assert(again.ok)
			expect(again.repaired):toEqual({ "q" })
			expect(#r.pending):toBe(1)
			assert(r.handle.detach("c").ok)
			expect(r.control.saves):toBe(2)
			expect(r.snapshots["zone:c"].generation):toBe(10)
			expect(r.snapshots["zone:c"].encoded.q.counts):toEqual({ found = 5 })
		end)
		it("keeps refusing a stored step without counts when the game supplies none", function()
			local stranded: Host.Quests = { q = { status = "active", step = 2 }, p = { status = "active", step = 1 } }
			local function attempt(
				repair: Host.RepairProgress?,
				holder: { handle: Host.Handle? }?
			): (string?, Host.Handle)
				local r = rig(nil, repair)
				if holder ~= nil then
					holder.handle = r.handle
				end
				r.snapshots["zone:c"] = { exists = true, generation = 3, encoded = stranded, private = "opaque" }
				local outcome = r.handle.attach("zone", "c", "session", "acquisition")
				expect(outcome.ok):toBe(false)
				expect(outcome.repaired):toBe(nil)
				expect(r.handle.phase("c")):toBe(nil)
				expect(assert(lease.copy(r.raw["lease:c"])).sessionId):toBe(nil)
				expect(r.handle.admitDirty("c", r.record("c", "q")).reason):toBe("not_attached")
				expect(r.control.saves):toBe(0)
				expect(#r.pending):toBe(0)
				expect(r.snapshots["zone:c"].encoded):toEqual(stranded)
				expect(r.snapshots["zone:c"].generation):toBe(3)
				return outcome.reason, r.handle
			end
			expect((attempt(nil))):toBe("quest_progress_counts_missing:p")
			expect((attempt(function(): { [string]: number }?
				return nil
			end))):toBe("quest_progress_counts_missing:p")
			expect((attempt(function(_zone, _character, quest): { [string]: number }?
				return if quest == "p" then { found = 1 } else nil
			end))):toBe("quest_progress_counts_missing:q")
			expect((attempt(function(): { [string]: number }?
				return {}
			end))):toBe("quest_progress_counts_missing:p")
			expect((attempt(function(): { [string]: number }?
				return { found = 101 }
			end))):toBe("invalid_objective_count:p")
			expect((attempt(function(_zone, _character, quest): { [string]: number }?
				if quest == "q" then
					error("catalog unavailable")
				end
				return { found = 1 }
			end))):toBe("quest_progress_repair_failed:q")
			local reason, handle = attempt(function(): { [string]: number }?
				error("catalog unavailable")
			end)
			expect(reason):toBe("quest_progress_repair_failed:p")
			expect(handle.attach("zone", "c", "session", "acquisition").reason):toBe("quest_progress_repair_failed:p")

			local holder: { handle: Host.Handle? } = {}
			expect((attempt(function(): { [string]: number }?
				assert(holder.handle).detach("c")
				return { found = 1 }
			end, holder))):toBe("not_attached")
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
		it("keeps saving after a save that outlasted the save delay", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(r.handle.markDirty("c", r.record("c", "first")))
			expect(#r.pending):toBe(1)
			local overlapped: Host.Result? = nil
			r.control.saving = function()
				r.control.saving = function() end
				assert(r.handle.markDirty("c", r.record("c", "second")))
				expect(#r.pending):toBe(2)
				overlapped = r.handle.flush("c")
			end
			r.pending[1]()
			expect(assert(overlapped).reason):toBe("save_in_progress")
			expect(r.snapshots["zone:c"].encoded.first ~= nil):toBe(true)
			expect(#r.pending):toBe(3)
			assert(r.handle.markDirty("c", r.record("c", "third")))
			expect(#r.pending):toBe(3)
			r.pending[3]()
			expect(r.snapshots["zone:c"].encoded.third ~= nil):toBe(true)
			assert(r.handle.markDirty("c", r.record("c", "fourth")))
			expect(#r.pending):toBe(4)
			r.pending[2]()
			expect(r.snapshots["zone:c"].encoded.fourth ~= nil):toBe(true)
			expect(r.control.saves):toBe(3)

			local idle = rig()
			assert(idle.handle.attach("zone", "c", "session", "acquisition").ok)
			assert(idle.handle.markDirty("c", idle.record("c", "only")))
			local again: Host.Result? = nil
			idle.control.saving = function()
				idle.control.saving = function() end
				again = idle.handle.flush("c")
			end
			idle.pending[1]()
			expect(assert(again).reason):toBe("save_in_progress")
			expect(#idle.pending):toBe(1)
		end)
		it("tries a failing renewal again before the lease ends, however long it has backed off", function()
			local r = rig()
			assert(r.handle.attach("zone", "c", "session", "acquisition").ok)
			expect(assert(lease.copy(r.raw["lease:c"])).expiresAt):toBe(20)
			r.control.leaseFailures = 1000
			r.advance(17.5)
			r.control.leaseFailures = 0
			expect(assert(lease.copy(r.raw["lease:c"])).expiresAt):toBe(20)
			r.advance(18.5)
			expect(assert(lease.copy(r.raw["lease:c"])).expiresAt):toBe(20)
			r.advance(19.5)
			expect(assert(lease.copy(r.raw["lease:c"])).expiresAt):toBe(39)
			expect(r.handle.canWrite("c")):toBe(true)
			r.advance(21)
			expect(r.handle.markDirty("c", r.record("c", "kept"))):toBe(true)
			r.advance(30)
			expect(r.snapshots["zone:c"].encoded.kept ~= nil):toBe(true)
			expect(r.handle.phase("c")):toBe("active")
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
				expect(pcall(rig, { reasons = {}, maxAttempts = maxAttempts }, nil, nil)):toBe(false)
			end
		end)
		it("refuses a renewal cadence that leaves no room for one retry inside the lease", function()
			for _, renewSeconds in { 19, 20 } do
				expect(function()
					rig(nil, nil, renewSeconds)
				end):toThrow("invalid quest renewal cadence")
			end
			rig(nil, nil, 18)
		end)
	end)
end
