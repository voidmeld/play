--!strict

local Bdd = require("@verify/src/bdd")
local Host = require("./quest-durability")
local Journal = require("../core/quest/journal")
local LeaseStores = require("../core/identity/character-lease-store")
local Leases = require("../core/identity/character-lease")
local Lobby = require("../../tools/fixtures/lobby")
local ProfileSessions = require("../core/persistence/profile-session")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

type Snap = { exists: boolean, generation: number, encoded: Host.Quests, private: string }
type Due = { at: number, run: () -> () }
local lease = Leases.create(Lobby.lease)
local leaseStore = LeaseStores.create({ record = lease, identityLimit = 64, zoneIdLimit = 64 })
local sessionConfig = table.clone(Lobby.session)
sessionConfig.immediateReasons = {}
local profiles = ProfileSessions.create(sessionConfig)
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
	eventIdAllowed = Spec.always(true),
})
local RECOVERY: Host.LapseRecovery = { reasons = { store_unavailable = true }, maxAttempts = 50 }
local FENCE_REASONS = { lease_stale = true, lease_lost = true, lease_expired = true, lease_not_owned = true }
local function noop() end
local function drainQueue(list: { () -> () })
	local items = table.clone(list)
	table.clear(list)
	for _, cb in items do
		cb()
	end
end
local function no(reason: string)
	return { ok = false, reason = reason }
end
local function update(id: string, record: unknown)
	return { characterId = id, record = record }
end
local function refusal(i: number, reason: string, id: string?)
	return { index = i, characterId = id, reason = reason }
end
local function progress(s: string, step: number, cnt: { [string]: number }?): Journal.QuestProgress
	return { status = s, step = step, counts = cnt }
end
local function record(ch: string, id: string): Journal.Record
	return assert(journal.create("zone", ch, { [id] = progress("active", 0) }))
end
local function acquire(d: Host.SessionDependencies, z: string, ch: string, s: string, a: string): LeaseStores.Outcome
	return leaseStore.acquire(d.store, d.leaseKeyFor, ch, s, a, d.clock(), 20, nil, nil, z)
end
local function rig(recovery: Host.LapseRecovery?, repair: Host.RepairProgress?, renewSec: number?)
	local raw: { [string]: unknown }, snapshots: { [string]: Snap } = {}, {}
	local pending: { () -> () }, renewals: { () -> () }, due: { Due }, attempts: { [string]: number } = {}, {}, {}, {}
	local state = {
		clock = 0,
		saves = 0,
		saveFailures = 0,
		failingSubject = "",
		releaseFailures = 0,
		acquireFailures = 0,
		leaseFailures = 0,
		diverge = false,
		reenter = false,
	}
	local faults = {
		acquireReason = "",
		acquires = 0,
		acquireCommits = false,
		refuseSchedule = false,
		onAcquire = noop,
		onSave = noop,
		onUpdate = noop,
	}
	local host: Host.Handle
	local store: Host.OutcomeStore = {
		read = function(k: string): LeaseStores.StoreOutcome
			return { ok = true, value = raw[k] }
		end,
		update = function(k: string, tx: (unknown) -> unknown): LeaseStores.StoreOutcome
			if string.sub(k, 1, 6) == "lease:" and state.leaseFailures > 0 then
				state.leaseFailures -= 1
				return { ok = false, reason = "lease_pending" }
			end
			faults.onUpdate()
			local v = tx(raw[k])
			if v == nil then
				return { ok = false, value = nil, reason = "callback_cancelled" }
			end
			raw[k] = v
			return { ok = true, value = v }
		end,
	}
	local function release(
		sp: Host.OutcomeStore,
		kf: (string) -> string,
		ch: string,
		s: string,
		a: string,
		rev: number
	): LeaseStores.Outcome
		if state.releaseFailures > 0 then
			state.releaseFailures -= 1
			return { ok = false, value = nil, reason = "release_pending" }
		end
		return leaseStore.release(sp, kf, ch, s, a, rev)
	end
	local function snapshotView(s: Snap): Host.SnapshotView
		return { found = s.exists, revision = s.generation, quests = s.encoded }
	end
	local function hydrate(
		d: Host.SessionDependencies,
		z: string,
		ch: string,
		s: string,
		a: string
	): Host.Acquisition<Snap>
		faults.acquires += 1
		faults.onAcquire()
		if faults.acquireReason ~= "" then
			if faults.acquireCommits then
				faults.acquireCommits = false
				acquire(d, z, ch, s, a)
			end
			return { ok = false, reason = faults.acquireReason }
		end
		if state.acquireFailures > 0 then
			state.acquireFailures -= 1
			return { ok = false, reason = "acquire_pending" }
		end
		local got = acquire(d, z, ch, s, a)
		if not got.ok then
			return { ok = false, reason = got.reason }
		end
		local st = assert(profiles.openAcquired(d.clock(), got.value.expiresAt))
		local sn = snapshots[d.zoneKeyFor(z, ch)]
			or { exists = false, generation = 0, encoded = {}, private = "opaque" }
		if state.diverge then
			sn = { exists = true, generation = sn.generation + 1, encoded = {}, private = "opaque" }
		end
		return { ok = true, session = st, lease = got.value, zoneSnapshot = sn }
	end
	local function saveQuests(
		d: Host.SessionDependencies,
		_st: Host.SessionState,
		held: Host.Lease,
		sn: Snap,
		qs: Host.Quests
	): Host.SaveOutcome<Snap>
		attempts[held.characterId] = (attempts[held.characterId] or 0) + 1
		faults.onSave()
		if state.saveFailures > 0 and (state.failingSubject == "" or state.failingSubject == held.characterId) then
			state.saveFailures -= 1
			return { ok = false, reason = "write_pending" }
		end
		local r = leaseStore.renew(
			d.store,
			d.leaseKeyFor,
			held.characterId,
			assert(held.sessionId),
			assert(held.acquisitionId),
			held.revision,
			d.clock(),
			20
		)
		if not r.ok then
			return { ok = false, reason = r.reason }
		end
		if state.reenter then
			state.reenter = false
			assert(host.markDirty(held.characterId, record(held.characterId, "later")))
		end
		local saved = { exists = true, generation = sn.generation + 1, encoded = qs, private = sn.private }
		snapshots[d.zoneKeyFor("zone", held.characterId)] = saved
		state.saves += 1
		return { ok = true, lease = r.value, zoneSnapshot = saved }
	end
	local service = Host.configure({
		journal = journal,
		copyLease = lease.copy,
		renew = leaseStore.renew,
		release = release,
		snapshot = snapshotView,
		leaseSeconds = 20,
		renewSeconds = renewSec or 5,
		retrySeconds = 1,
		defaultSaveDelay = 2,
		maxConsecutiveSaveFailures = if recovery ~= nil then 1000 else 2,
		fenceLossReasons = FENCE_REASONS,
		lapseRecovery = recovery,
		repairProgress = repair,
		session = { acquireAndHydrate = hydrate, saveZoneQuests = saveQuests },
	})
	local deps: Host.Deps = {
		store = store,
		leaseKeyFor = function(ch: string): string
			return "lease:" .. ch
		end,
		zoneKeyFor = function(z: string, ch: string): string
			return z .. ":" .. ch
		end,
		clock = function(): number
			return state.clock
		end,
		schedule = function(delay: number, cb: () -> ())
			assert(not faults.refuseSchedule, "scheduler_unavailable")
			table.insert(pending, cb)
			table.insert(due, { at = state.clock + delay, run = cb })
		end,
		scheduleLeaseRenewal = function(delay: number, cb: () -> ())
			table.insert(renewals, cb)
			table.insert(due, { at = state.clock + delay, run = cb })
		end,
	}
	host = service.new(deps)
	return {
		host = host,
		state = state,
		faults = faults,
		attempts = attempts,
		pending = pending,
		renewals = renewals,
		snapshots = snapshots,
		raw = raw,
		due = due,
		service = service,
		deps = deps,
	}
end
type Rig = typeof(rig())
local function attach(r: Rig, ch: string?, s: string?, a: string?)
	assert(r.host.attach("zone", ch or "c", s or "session", a or "acquisition").ok)
end
local function attachAll(r: Rig, ...: string)
	for _, id in { ... } do
		attach(r, id, "session", id)
	end
end
local function dirty(r: Rig, ch: string?, q: string?)
	assert(r.host.markDirty(ch or "c", record(ch or "c", q or "q")))
end
local function storedLease(r: Rig, ch: string?)
	return assert(lease.copy(r.raw["lease:" .. (ch or "c")]))
end
local function savedQuests(r: Rig, ch: string?)
	return r.snapshots["zone:" .. (ch or "c")].encoded
end
local function advanceTo(r: Rig, target: number)
	while true do
		table.sort(r.due, function(l: Due, x: Due): boolean
			return l.at < x.at
		end)
		local item = r.due[1]
		if item == nil or item.at > target then
			break
		end
		table.remove(r.due, 1)
		r.state.clock = math.max(r.state.clock, item.at)
		item.run()
	end
	r.state.clock = target
end
local function outage(r: Rig, reason: string)
	r.faults.acquireReason, r.state.leaseFailures = reason, if reason == "" then 0 else 1000
end
local function stepRenewals(r: Rig, n: number)
	for i = 1, n do
		r.state.clock = i * 5
		drainQueue(r.renewals)
	end
end
local function takeOver(r: Rig, det: boolean)
	local su = r.service.new(r.deps)
	assert(su.attach("zone", "c", "successor", "successor-acquisition").ok)
	assert(su.markDirty("c", record("c", "kept")))
	assert(if det then su.detach("c").ok else su.flush("c").ok)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function ok(v: boolean)
		expect(v):toBe(true)
	end
	local is, eq = Spec.is, Spec.equal
	local function spec(title: string, fn: (Rig) -> (), recovery: Host.LapseRecovery?)
		it(title, function()
			local r = rig(recovery)
			attach(r)
			fn(r)
		end)
	end
	describe("leased quest durability host", function()
		spec("keeps a lone attachment writable through repeated renewal intervals", function(r)
			stepRenewals(r, 5)
			is(#r.renewals, 1, storedLease(r).revision, 6)
			r.state.clock += 10
			ok(r.host.canWrite("c"))
			dirty(r)
			r.pending[1]()
			is(savedQuests(r).q.status, "active", r.host.detach("c").ok, true)
		end)
		spec("retains accepted progress through transient renewal and flush refusals", function(r)
			dirty(r)
			r.state.clock, r.state.leaseFailures = 5, 3
			r.renewals[1]()
			is(r.host.phase("c"), "active")
			drainQueue(r.pending)
			is(r.snapshots["zone:c"], nil, r.host.phase("c"), "active", #r.pending, 1)
			r.pending[1]()
			is(savedQuests(r).q.status, "active", r.host.detach("c").ok, true)
		end)
		spec("refuses new progress with the reacquisition reason after renewal stays unavailable", function(r)
			r.state.leaseFailures = 100
			stepRenewals(r, 4)
			is(not r.host.canWrite("c"), true, not r.host.markDirty("c", record("c", "q")), true)
			is(not r.host.flush("c").ok, true)
			eq(r.host.admitDirty("c", record("c", "q")), no("lease_pending"))
			is(r.host.detach("c").reason, "lease_pending", r.snapshots["zone:c"], nil)
		end)
		spec("coalesces repeated dirty journals and persists only the newest detached projection", function(r)
			dirty(r, "c", "first")
			dirty(r, "c", "latest")
			is(#r.pending, 1)
			r.pending[1]()
			is(r.state.saves, 1, savedQuests(r).first, nil, savedQuests(r).latest.status, "active")
			is(r.host.detach("c").ok, true)
			local j = r.host.attach("zone", "c", "next", "next-acquisition")
			assert(j.ok)
			is(j.quests.latest.status, "active")
		end)
		it("retries only the failed subject of an accepted batch", function()
			local r = rig()
			attachAll(r, "a", "b")
			assert(r.host.markDirtyBatch({ update("a", record("a", "q")), update("b", record("b", "q")) }))
			r.state.failingSubject, r.state.saveFailures = "b", 1
			drainQueue(r.pending)
			is(r.attempts.a, 1, r.attempts.b, 1, savedQuests(r, "a").q.status, "active")
			is(r.snapshots["zone:b"], nil, #r.pending, 1)
			r.pending[1]()
			is(r.attempts.a, 1, r.attempts.b, 2, savedQuests(r, "b").q.status, "active")
		end)
		it("retains every accepted batch journal when the scheduler refuses the callback", function()
			local r = rig()
			attachAll(r, "a", "b")
			r.faults.refuseSchedule = true
			assert(r.host.markDirtyBatch({ update("a", record("a", "q")), update("b", record("b", "q")) }))
			is(#r.pending, 0)
			local out = r.host.drain()
			is(out.a.ok, true, savedQuests(r, "a").q.status, "active", out.b.ok, true)
			is(savedQuests(r, "b").q.status, "active")
		end)
		it("retries a failed admission without letting a second holder displace the live owner", function()
			local r = rig()
			r.state.acquireFailures = 1
			is(r.host.attach("zone", "c", "session", "acquisition").reason, "acquire_pending")
			attach(r)
			local o = r.service.new(r.deps)
			is(o.attach("zone", "c", "other", "other-acquisition").reason, "lease_held")
			is(not o.markDirty("c", record("c", "q")), true, r.host.markDirty("c", record("c", "q")), true)
		end)
		it("adopts only a newer live lease from the exact same session and acquisition", function()
			for _, stg in { "before", "after-expiry", "between-mark-and-flush", "other-acquisition" } do
				local r = rig()
				attach(r)
				local b = storedLease(r)
				b.revision, b.expiresAt = b.revision + 1, 80
				if stg == "other-acquisition" then
					b.acquisitionId = "other"
				end
				r.raw["lease:c"] = b
				r.state.clock = if stg == "after-expiry" then 21 elseif stg == "between-mark-and-flush" then 19 else 1
				dirty(r)
				if stg == "between-mark-and-flush" then
					r.state.clock = 21
				end
				drainQueue(r.pending)
				drainQueue(r.pending)
				if stg == "other-acquisition" then
					is(r.host.phase("c"), "fenced", r.snapshots["zone:c"], nil)
					is(r.host.detach("c").reason, "lease_not_owned", storedLease(r).acquisitionId, "other")
				else
					is(r.host.phase("c"), "active", savedQuests(r).q.status, "active")
					is(r.host.detach("c").ok, true)
				end
			end
		end)
		it("keeps failed detach phases retryable without repeating a committed save", function()
			for _, b in { "save", "release" } do
				local r = rig()
				attach(r)
				dirty(r)
				if b == "save" then
					r.state.saveFailures = 1
				else
					r.state.releaseFailures = 1
				end
				is(not r.host.detach("c").ok, true)
				is(r.host.phase("c"), (if b == "save" then "stopping" else "release"))
				is(r.host.attach("zone", "c", "other", "other-acquisition").reason, "already_attached")
				is(r.host.detach("c").ok, true, r.state.saves, 1, r.attempts.c, (if b == "save" then 2 else 1))
				is(r.host.phase("c"), nil, storedLease(r).sessionId, nil)
				local j = r.host.attach("zone", "c", "other", "other-acquisition")
				assert(j.ok)
				is(j.quests.q.status, "active")
			end
		end)
		it("drains all dirty and clean attachments and releases each exact lease", function()
			local r = rig()
			attachAll(r, "a", "b")
			dirty(r, "a", "q")
			local out = r.host.drain()
			for _, id in { "a", "b" } do
				is(out[id].ok, true, not r.host.isAttached(id), true, storedLease(r, id).sessionId, nil)
			end
			is(savedQuests(r, "a").q.status, "active", r.snapshots["zone:b"], nil)
		end)
		spec("flushes a copied journal and releases only after pending work drains", function(r)
			dirty(r)
			is(r.host.detach("c").ok, true, savedQuests(r).q.status, "active")
			is(r.snapshots["zone:c"].private, "opaque")
			is(not r.host.isAttached("c"), true, storedLease(r).sessionId, nil)
		end)
		it("prepares a dirty batch atomically and rejects metatable payloads", function()
			local r = rig()
			attach(r, "a")
			ok(not r.host.markDirtyBatch({ update("a", record("a", "q")), update("b", record("b", "q")) }))
			is(r.host.flush("a").skipped, true, r.state.saves, 0)
			local wrap = setmetatable({ quests = {} }, {})
			ok(not r.host.markDirty("a", wrap))
			eq(r.host.admitDirty("a", wrap), no("record_invalid"))
			eq(r.host.overwriteRecord("a", setmetatable(record("a", "q"), {})), no("record_invalid"))
			ok(r.host.flush("a").skipped == true)
		end)
		it("names every refused entry of a batch and installs none of it", function()
			local r = rig()
			attachAll(r, "a", "b", "c")
			assert(r.host.stopWrites("c"))
			local stuck = assert(journal.create("zone", "b", { q = progress("active", 2) }))
			local ups: { unknown } = {
				update("a", record("a", "q")),
				update("b", stuck),
				update("ghost", record("ghost", "q")),
				update("a", record("a", "later")),
				7,
				{ record = record("a", "q") },
				setmetatable(update("a", record("a", "q")), {}),
				update("c", record("c", "q")),
			}
			local out = r.host.admitDirtyBatch(ups)
			eq(out, {
				ok = false,
				refused = {
					refusal(2, "quest_progress_counts_missing:q", "b"),
					refusal(3, "not_attached", "ghost"),
					refusal(4, "character_duplicate", "a"),
					refusal(5, "update_invalid"),
					refusal(6, "update_invalid"),
					refusal(7, "update_invalid"),
					refusal(8, "writes_stopped", "c"),
				},
			})
			is(Spec.deepFrozen(out), true, not r.host.markDirtyBatch(ups), true, #r.pending, 0)
			is(r.state.saves, 0)
			is(r.host.flush("a").skipped, true, r.host.flush("b").skipped, true)
			local kept: { unknown } = { ups[1] }
			local adm = r.host.admitDirtyBatch(kept)
			eq(adm, { ok = true, refused = {} })
			is(Spec.deepFrozen(adm), true, #r.pending, 1, r.host.flush("a").ok, true)
			is(savedQuests(r, "a").q.status, "active", r.snapshots["zone:b"], nil)
			eq(r.host.admitDirtyBatch({}), { ok = true, refused = {} })
		end)
		spec("refuses a journal it could not hydrate before it is saved", function(r)
			local stuck = assert(journal.create("zone", "c", { q = progress("active", 1) }))
			local miss = no("quest_progress_counts_missing:q")
			is(not r.host.markDirty("c", stuck), true, not r.host.markDirtyBatch({ update("c", stuck) }), true)
			eq(r.host.admitDirty("c", stuck), miss)
			eq(r.host.admitDirty("c", { quests = { q = progress("active", 3, {}) } }), miss)
			eq(
				r.host.admitDirty("c", { quests = { ["receipt:e"] = progress("active", 0) } }),
				no("reserved_quest_id:receipt:e")
			)
			eq(r.host.overwriteRecord("c", stuck), miss)
			is(r.host.flush("c").skipped, true, #r.pending, 0, r.state.saves, 0)
			is(r.host.detach("c").ok, true)
			is(r.snapshots["zone:c"], nil)
			local j = r.host.attach("zone", "c", "next", "next-acquisition")
			assert(j.ok)
			ok(not j.found)
			eq(r.host.admitDirty("c", { quests = { q = progress("active", 1, { found = 0 }) } }), { ok = true })
			is(r.host.admitDirty("c", { quests = { q = progress("claimed", 4) } }).ok, true)
			is(r.host.detach("c").ok, true)
			local ret = r.host.attach("zone", "c", "last", "last-acquisition")
			assert(ret.ok)
			eq(ret.quests, { q = progress("claimed", 4) })
			is(ret.repaired, nil)
		end)
		it("stores progress marked while a failing overwrite was saving on the next flush or detach", function()
			for _, fin in { "flush", "detach" } do
				for _, earlier in { true, false } do
					local r = rig()
					attach(r)
					if earlier then
						dirty(r, "c", "older")
					end
					local marked = false
					r.state.saveFailures, r.faults.onSave =
						1, function()
							r.faults.onSave = noop
							marked = r.host.markDirty("c", record("c", "newer"))
						end
					eq(r.host.overwriteRecord("c", record("c", "replacement")), no("write_pending"))
					is(marked, true, r.snapshots["zone:c"], nil)
					eq(if fin == "flush" then r.host.flush("c") else r.host.detach("c"), { ok = true })
					eq(Spec.keys(savedQuests(r)), { "newer" })
				end
			end
		end)
		spec("restores the earlier unsaved progress when a failing overwrite saw nothing newer marked", function(r)
			dirty(r, "c", "older")
			r.state.saveFailures = 1
			is(r.host.overwriteRecord("c", record("c", "replacement")).reason, "write_pending")
			eq(r.host.detach("c"), { ok = true })
			eq(Spec.keys(savedQuests(r)), { "older" })
			local b = rig()
			attach(b)
			b.state.saveFailures = 1
			is(b.host.overwriteRecord("c", record("c", "replacement")).reason, "write_pending")
			is(b.host.flush("c").skipped, true, b.host.detach("c").ok, true, b.snapshots["zone:c"], nil)
		end)
		it("says why it refuses a single journal", function()
			local r = rig()
			eq(r.host.admitDirty("c", record("c", "q")), no("not_attached"))
			attach(r)
			local function refuse(x: unknown): string?
				local out = r.host.admitDirty("c", x)
				is(not out.ok, true, table.isfrozen(out), true, not r.host.markDirty("c", x), true)
				return out.reason
			end
			local bads: { { unknown } } = {
				{ nil, "record_invalid" },
				{ 7, "record_invalid" },
				{ record("other", "q"), "identity_mismatch" },
				{ assert(journal.create("elsewhere", "c", {})), "identity_mismatch" },
				{ { version = 8, zoneId = "zone", characterId = "c", quests = {} }, "unsupported_version:8" },
				{ { quests = { q = progress("lost", 0) } }, "invalid_quest_progress:q" },
				{ { quests = 7 }, "quests_not_a_table" },
			}
			for _, row in bads do
				is(refuse(row[1]), row[2])
			end
			ok(r.host.flush("c").skipped == true)
			local adm = r.host.admitDirty("c", record("c", "q"))
			eq(adm, { ok = true })
			is(table.isfrozen(adm), true)
			is(r.host.overwriteRecord("c", record("other", "q")).reason, "identity_mismatch")
			is(r.host.overwriteRecord("c", { quests = {} }).reason, "unsupported_version:nil")
			is(r.host.stopWrites("c"), true)
			r.state.clock = 21
			is(refuse(record("c", "later")), "writes_stopped", r.faults.acquires, 1)
			r.state.clock = 0
			is(r.host.detach("c").ok, true, savedQuests(r).q.status, "active", savedQuests(r).later, nil)
			local fl, w, s = rig(), rig(RECOVERY), rig()
			attach(fl)
			dirty(fl)
			fl.state.saveFailures = 2
			is(not fl.host.flush("c").ok, true, not fl.host.flush("c").ok, true)
			eq(fl.host.admitDirty("c", record("c", "later")), no("write_pending"))
			attach(w)
			outage(w, "store_unavailable")
			advanceTo(w, 40)
			is(w.host.phase("c"), "active")
			eq(w.host.admitDirty("c", record("c", "q")), no("store_unavailable"))
			attach(s)
			dirty(s)
			s.state.clock = 21
			local during: { Host.DirtyResult } = {}
			s.faults.onSave = function()
				table.insert(during, s.host.admitDirty("c", record("c", "later")))
			end
			s.host.flush("c")
			eq(during, { no("lease_lost") })
		end)
		spec("checks the attachment again after a lease recovery that let other work run", function(r)
			r.state.clock = 21
			local during: { Host.DirtyResult } = {}
			r.faults.onAcquire = function()
				table.insert(during, r.host.admitDirty("c", record("c", "nested")))
				r.host.stopWrites("c")
			end
			eq(r.host.admitDirty("c", record("c", "q")), no("writes_stopped"))
			eq(during, { no("lease_reacquiring") })
			is(r.faults.acquires, 2, r.host.phase("c"), "stopping", r.host.detach("c").ok, true)
			is(r.snapshots["zone:c"], nil)
			local b, d = rig(), rig()
			attachAll(b, "a", "b")
			b.state.clock = 5
			b.renewals[1]()
			b.state.clock, b.faults.onAcquire = 21, function()
				b.host.stopWrites("a")
			end
			local ups: { unknown } = {
				update("ghost", record("ghost", "q")),
				update("a", record("a", "q")),
				update("shade", record("shade", "q")),
				update("b", record("b", "q")),
			}
			eq(b.host.admitDirtyBatch(ups), {
				ok = false,
				refused = {
					refusal(1, "not_attached", "ghost"),
					refusal(2, "writes_stopped", "a"),
					refusal(3, "not_attached", "shade"),
				},
			})
			is(b.faults.acquires, 3, b.host.phase("b"), "active", b.host.flush("b").skipped, true)
			is(#b.pending, 0)
			b.faults.onAcquire = noop
			eq(b.host.admitDirtyBatch({ ups[4] }), { ok = true, refused = {} })
			attachAll(d, "a", "b")
			d.state.clock = 5
			d.renewals[1]()
			d.state.clock, d.faults.onAcquire = 21, function()
				assert(d.host.detach("a").ok)
			end
			eq(d.host.admitDirtyBatch({ update("a", record("a", "q")), update("b", record("b", "q")) }), {
				ok = false,
				refused = { refusal(1, "not_attached", "a") },
			})
			is(d.faults.acquires, 3, d.host.flush("b").skipped, true, d.snapshots["zone:a"], nil)
		end)
		it("repairs a stored step without counts only from counts the game supplies", function()
			local asked: { { unknown } }, ans: { [string]: number }? = {}, { found = 2 }
			local r = rig(nil, function(z, ch, q, p): { [string]: number }?
				table.insert(asked, { z, ch, q, p })
				return ans
			end)
			local function strand(gen: number)
				r.snapshots["zone:c"] = {
					exists = true,
					generation = gen,
					private = "opaque",
					encoded = {
						q = progress("active", 2),
						sound = progress("active", 1, { seen = 1 }),
						done = progress("claimed", 3),
						["receipt:e"] = progress("claimed", 0),
					},
				}
			end
			strand(3)
			local a = r.host.attach("zone", "c", "session", "acquisition")
			assert(a.ok)
			eq(a.repaired, { "q" })
			eq(asked, { { "zone", "c", "q", progress("active", 2) } })
			eq(a.quests, {
				q = progress("active", 2, { found = 2 }),
				sound = progress("active", 1, { seen = 1 }),
				done = progress("claimed", 3),
			})
			eq(a.semanticEventIds, { e = true })
			is(table.isfrozen(assert(a.repaired)), true, savedQuests(r).q.counts, nil, #r.pending, 1)
			r.pending[1]()
			is(r.state.saves, 1, r.snapshots["zone:c"].generation, 4)
			eq(savedQuests(r).q, progress("active", 2, { found = 2 }))
			eq(savedQuests(r)["receipt:e"], progress("claimed", 0))
			is(r.host.detach("c").ok, true, r.state.saves, 1)
			ans = nil
			local ret = r.host.attach("zone", "c", "next", "next-acquisition")
			assert(ret.ok)
			is(ret.repaired, nil, #asked, 1, #r.pending, 1)
			eq(ret.quests.q.counts, { found = 2 })
			is(r.host.detach("c").ok, true, r.state.saves, 1)
			ans, r.faults.refuseSchedule = { found = 5 }, true
			strand(9)
			local ag = r.host.attach("zone", "c", "third", "third-acquisition")
			assert(ag.ok)
			eq(ag.repaired, { "q" })
			is(#r.pending, 1, r.host.detach("c").ok, true, r.state.saves, 2)
			is(r.snapshots["zone:c"].generation, 10)
			eq(savedQuests(r).q.counts, { found = 5 })
		end)
		spec("stops admitting writes after repeated failures while retaining a drainable record", function(r)
			dirty(r)
			r.state.saveFailures = 2
			is(not r.host.flush("c").ok, true, not r.host.flush("c").ok, true, r.host.phase("c"), "stopping")
			is(not r.host.markDirty("c", record("c", "later")), true, r.host.detach("c").ok, true)
			is(savedQuests(r).q.status, "active")
		end)
		spec("does not let old save or retry callbacks flush a replacement attachment", function(r)
			dirty(r, "c", "first")
			local stale = assert(r.pending[1])
			r.state.saveFailures = 1
			ok(not r.host.flush("c").ok)
			local retry = assert(r.pending[2])
			assert(r.host.detach("c").ok)
			attach(r, "c", "other", "other-acquisition")
			dirty(r, "c", "second")
			local saves = r.state.saves
			stale()
			retry()
			is(r.state.saves, saves, r.host.flush("c").ok, true)
		end)
		spec("retains updates accepted during an in-flight save", function(r)
			dirty(r, "c", "first")
			r.state.reenter = true
			is(r.host.flush("c").ok, true, savedQuests(r).first ~= nil, true, r.host.flush("c").ok, true)
			is(savedQuests(r).later ~= nil, true)
		end)
		spec("keeps saving when its own renewal finishes while a save is running", function(r)
			dirty(r, "c", "first")
			r.state.clock = 5
			local co = coroutine.create(r.renewals[1])
			r.faults.onUpdate = function()
				r.faults.onUpdate = noop
				coroutine.yield()
			end
			assert(coroutine.resume(co))
			r.faults.onSave = function()
				r.faults.onSave = noop
				assert(coroutine.resume(co))
				r.state.clock = 6
			end
			r.pending[1]()
			is(coroutine.status(co), "dead", r.snapshots["zone:c"], nil, r.host.phase("c"), "active")
			is(#r.pending, 2)
			r.pending[2]()
			is(savedQuests(r).first ~= nil, true, r.host.detach("c").ok, true)
		end)
		spec(
			"keeps unsaved progress when the store holds its own lease at a later revision that has expired",
			function(r)
				dirty(r, "c", "first")
				local m = table.clone(storedLease(r))
				m.revision, m.expiresAt = m.revision + 1, 1
				r.raw["lease:c"], r.state.clock = m, 2
				r.pending[1]()
				is(r.host.phase("c"), "active")
				r.state.clock = 21
				r.pending[2]()
				is(savedQuests(r).first ~= nil, true, r.host.detach("c").ok, true)
			end,
			RECOVERY
		)
		spec("keeps saving after a save that outlasted the save delay", function(r)
			dirty(r, "c", "first")
			is(#r.pending, 1)
			local ov: Host.Result? = nil
			r.faults.onSave = function()
				r.faults.onSave = noop
				dirty(r, "c", "second")
				is(#r.pending, 2)
				ov = r.host.flush("c")
			end
			r.pending[1]()
			is(assert(ov).reason, "save_in_progress", savedQuests(r).first ~= nil, true, #r.pending, 3)
			dirty(r, "c", "third")
			is(#r.pending, 3)
			r.pending[3]()
			ok(savedQuests(r).third ~= nil)
			dirty(r, "c", "fourth")
			is(#r.pending, 4)
			r.pending[2]()
			is(savedQuests(r).fourth ~= nil, true, r.state.saves, 3)
			local idle, ag: Host.Result? = rig(), nil
			attach(idle)
			dirty(idle, "c", "only")
			idle.faults.onSave = function()
				idle.faults.onSave = noop
				ag = idle.host.flush("c")
			end
			idle.pending[1]()
			is(assert(ag).reason, "save_in_progress", #idle.pending, 1)
		end)
		spec("tries a failing renewal again before the lease ends, however long it has backed off", function(r)
			is(storedLease(r).expiresAt, 20)
			r.state.leaseFailures = 1000
			advanceTo(r, 17.5)
			r.state.leaseFailures = 0
			is(storedLease(r).expiresAt, 20)
			advanceTo(r, 18.5)
			is(storedLease(r).expiresAt, 20)
			advanceTo(r, 19.5)
			is(storedLease(r).expiresAt, 39, r.host.canWrite("c"), true)
			advanceTo(r, 21)
			ok(r.host.markDirty("c", record("c", "kept")))
			advanceTo(r, 30)
			is(savedQuests(r).kept ~= nil, true, r.host.phase("c"), "active")
		end)
		spec("renews ownership and fences reacquisition against a divergent snapshot", function(r)
			r.state.clock = 5
			assert(r.renewals[1])()
			is(storedLease(r).expiresAt, 25)
			r.state.clock, r.state.diverge = 26, true
			is(not r.host.markDirty("c", record("c", "q")), true, r.host.phase("c"), "fenced")
		end)
		spec("resumes saving after an outage longer than the lease and stays writable", function(r)
			dirty(r)
			outage(r, "store_unavailable")
			advanceTo(r, 40)
			is(r.host.phase("c"), "active", not r.host.canWrite("c"), true, r.snapshots["zone:c"], nil)
			ok(not r.host.markDirty("c", record("c", "refused")))
			outage(r, "")
			advanceTo(r, 60)
			is(savedQuests(r).q.status, "active", savedQuests(r).refused, nil)
			is(r.host.markDirty("c", record("c", "later")), true)
			advanceTo(r, 200)
			is(savedQuests(r).later.status, "active", r.host.canWrite("c"), true, r.host.detach("c").ok, true)
			ok(r.host.attach("zone", "c", "session", "next").ok)
		end, RECOVERY)
		spec("settles a detach started in the outage without the retry wait", function(r)
			outage(r, "store_unavailable")
			dirty(r)
			advanceTo(r, 22)
			is(not r.host.detach("c").ok, true, r.host.phase("c"), "stopping")
			outage(r, "")
			is(r.host.detach("c").ok, true, savedQuests(r).q.status, "active")
			is(r.host.attach("zone", "c", "session", "next").ok, true)
		end, RECOVERY)
		it("fences without writing when a successor took the lease in the outage", function()
			for _, dep in { false, true } do
				local r = rig(RECOVERY)
				attach(r)
				dirty(r, "c", "stale")
				outage(r, "store_unavailable")
				advanceTo(r, 30)
				is(r.host.phase("c"), "active")
				outage(r, "")
				takeOver(r, dep)
				local saves = r.state.saves
				advanceTo(r, 60)
				is(r.host.phase("c"), "fenced", not r.host.markDirty("c", record("c", "stale")), true)
				is(not r.host.flush("c").ok, true, not r.host.detach("c").ok, true, r.state.saves, saves)
				is(savedQuests(r).kept.status, "active", savedQuests(r).stale, nil)
			end
		end)
		spec("checks the snapshot again when an uncertain reacquisition committed after a successor left", function(r)
			dirty(r, "c", "stale")
			outage(r, "store_unavailable")
			advanceTo(r, 30)
			r.state.leaseFailures, r.faults.acquireReason = 0, ""
			takeOver(r, true)
			r.faults.acquireReason, r.faults.acquireCommits = "store_unavailable", true
			advanceTo(r, 36)
			is(not r.faults.acquireCommits, true, storedLease(r).sessionId, "session")
			r.faults.acquireReason = ""
			advanceTo(r, 60)
			is(r.host.phase("c"), "fenced", savedQuests(r).kept.status, "active", savedQuests(r).stale, nil)
		end, RECOVERY)
		it("fences at once on a refusal outside the recovery reasons and by default", function()
			for _, opt in { true, false } do
				local r = rig(if opt then RECOVERY else nil)
				attach(r)
				outage(r, if opt then "character_retired" else "store_unavailable")
				advanceTo(r, 40)
				is(r.host.phase("c"), "fenced", r.faults.acquires, 2)
				outage(r, "")
				advanceTo(r, 200)
				is(r.host.phase("c"), "fenced", r.faults.acquires, 2)
			end
		end)
		spec("spaces reacquisition by the backoff however often writes arrive and stops at the limit", function(r)
			dirty(r)
			outage(r, "store_unavailable")
			advanceTo(r, 20.5)
			for _ = 1, 50 do
				r.host.markDirty("c", record("c", "q"))
				r.host.flush("c")
			end
			is(r.faults.acquires, 2)
			advanceTo(r, 400)
			is(r.host.phase("c"), "fenced", r.faults.acquires, 5, #r.due, 0)
			outage(r, "")
			advanceTo(r, 500)
			is(r.faults.acquires, 5)
		end, { reasons = { store_unavailable = true }, maxAttempts = 4 })
		it("rejects an invalid attempt limit", function()
			for _, n in { 0, 1.5, -1 } do
				ok(not pcall(rig, { reasons = {}, maxAttempts = n }, nil, nil))
			end
		end)
		it("refuses a renewal cadence that leaves no room for one retry inside the lease", function()
			for _, sec in { 19, 20 } do
				expect(function()
					rig(nil, nil, sec)
				end):toThrow("invalid quest renewal cadence")
			end
			rig(nil, nil, 18)
		end)
	end)
end
