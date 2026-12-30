--!strict

local Host = require("../../quest-durability")
local Journal = require("../../../core/quest/journal")
local LeaseStores = require("../../../core/identity/character-lease-store")
local Leases = require("../../../core/identity/character-lease")
local Lobby = require("../../../../tools/fixtures/lobby")
local ProfileSessions = require("../../../core/persistence/profile-session")
local Spec = require("../../../../tools/fixtures/spec")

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
export type Rig = typeof(rig())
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

return table.freeze({
	RECOVERY = RECOVERY,
	attach = attach,
	attachAll = attachAll,
	advanceTo = advanceTo,
	dirty = dirty,
	drainQueue = drainQueue,
	journal = journal,
	no = no,
	noop = noop,
	outage = outage,
	progress = progress,
	record = record,
	refusal = refusal,
	rig = rig,
	savedQuests = savedQuests,
	stepRenewals = stepRenewals,
	storedLease = storedLease,
	takeOver = takeOver,
	update = update,
})
