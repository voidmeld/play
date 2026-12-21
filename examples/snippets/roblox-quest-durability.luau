--!strict

local Journal = require("@play/src/core/quest/journal")
local LeaseStores = require("@play/src/core/identity/character-lease-store")
local Leases = require("@play/src/core/identity/character-lease")
local ProfileSessions = require("@play/src/core/persistence/profile-session")
local QuestDurability = require("@play/src/roblox/quest-durability")

type Snapshot = { exists: boolean, generation: number, encoded: QuestDurability.Quests }
type Host = {
	now: number,
	raw: { [string]: unknown },
	snapshots: { [string]: Snapshot },
	saves: { () -> () },
	renewals: { () -> () },
}

local host: Host = { now = 0, raw = {}, snapshots = {}, saves = {}, renewals = {} }
local lease = Leases.create({
	schemaVersion = 1,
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
	version = 1,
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
local store: QuestDurability.OutcomeStore = {
	read = function(key: string): LeaseStores.StoreOutcome
		return { ok = true, value = host.raw[key] }
	end,
	update = function(key: string, transform: (unknown) -> unknown): LeaseStores.StoreOutcome
		local value = transform(host.raw[key])
		if value == nil then
			return { ok = false, value = nil, reason = "callback_cancelled" }
		end
		host.raw[key] = value
		return { ok = true, value = value }
	end,
}
local session: QuestDurability.SessionPort<Snapshot> = {
	acquireAndHydrate = function(
		deps: QuestDurability.SessionDependencies,
		zone: string,
		character: string,
		sessionId: string,
		acquisition: string
	): QuestDurability.Acquisition<Snapshot>
		local acquired = leaseStore.acquire(
			deps.store,
			deps.leaseKeyFor,
			character,
			sessionId,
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
		local opened = assert(profiles.openAcquired(deps.clock(), acquired.value.expiresAt))
		local snapshot = host.snapshots[deps.zoneKeyFor(zone, character)]
			or { exists = false, generation = 0, encoded = {} }
		return { ok = true, session = opened, lease = acquired.value, zoneSnapshot = snapshot }
	end,
	saveZoneQuests = function(
		deps: QuestDurability.SessionDependencies,
		_state: QuestDurability.SessionState,
		held: QuestDurability.Lease,
		snapshot: Snapshot,
		quests: QuestDurability.Quests
	): QuestDurability.SaveOutcome<Snapshot>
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
		local saved = { exists = true, generation = snapshot.generation + 1, encoded = quests }
		host.snapshots[deps.zoneKeyFor("hall", held.characterId)] = saved
		return { ok = true, lease = renewed.value, zoneSnapshot = saved }
	end,
}
local function view(snapshot: Snapshot): QuestDurability.SnapshotView
	return { found = snapshot.exists, revision = snapshot.generation, quests = snapshot.encoded }
end
local ports: QuestDurability.Deps = {
	store = store,
	leaseKeyFor = function(character: string): string
		return "lease:" .. character
	end,
	zoneKeyFor = function(zone: string, character: string): string
		return zone .. ":" .. character
	end,
	clock = function(): number
		return host.now
	end,
	schedule = function(_delay: number, callback: () -> ())
		table.insert(host.saves, callback)
	end,
	scheduleLeaseRenewal = function(_delay: number, callback: () -> ())
		table.insert(host.renewals, callback)
	end,
}

local durability = QuestDurability.configure({
	journal = journal,
	copyLease = lease.copy,
	renew = leaseStore.renew,
	release = leaseStore.release,
	session = session,
	snapshot = view,
	leaseSeconds = 20,
	renewSeconds = 5,
	retrySeconds = 1,
	defaultSaveDelay = 2,
	maxConsecutiveSaveFailures = 2,
	fenceLossReasons = { lease_stale = true, lease_lost = true, lease_expired = true, lease_not_owned = true },
}).new(ports)
local attached = durability.attach("hall", "character-1", "session-1", "acquisition-1")
local progress =
	journal.create("hall", "character-1", { errand = { status = "active", step = 1, counts = { found = 1 } } })
local accepted = durability.markDirty("character-1", progress)

assert(attached.ok and attached.found == false and next(attached.quests) == nil)
assert(accepted and durability.canWrite("character-1") and durability.phase("character-1") == "active")
assert(not durability.markDirty("character-2", progress) and #host.saves == 1 and #host.renewals == 1)
assert(host.snapshots["hall:character-1"] == nil)
local flushed = durability.flush("character-1")
assert(flushed.ok and host.snapshots["hall:character-1"].encoded.errand.step == 1)
assert(durability.detach("character-1").ok and not durability.isAttached("character-1"))
assert(not durability.markDirty("character-1", progress))
local returned = durability.attach("hall", "character-1", "session-2", "acquisition-2")
assert(returned.ok and returned.found == true and returned.quests.errand.status == "active")
assert(durability.drain()["character-1"].ok)
