--!strict

local Atomic = require("../../kernel/store")
local Journal = require("../../core/quest/journal")
local LeaseRecordTypes = require("../../core/identity/character-lease")
local LeaseStore = require("../../core/identity/character-lease-store")
local ProfileSessionTypes = require("../../core/persistence/profile-session")

type Lease = LeaseRecordTypes.Record
type SessionState = ProfileSessionTypes.State
type OutcomeStore = Atomic.Port
export type Quests = { [string]: Journal.QuestProgress }
export type SessionDependencies = {
	store: OutcomeStore,
	leaseKeyFor: (string) -> string,
	zoneKeyFor: (string, string) -> string,
	leaseZoneFamily: { string }?,
	clock: () -> number,
}
export type Deps = SessionDependencies & {
	schedule: (number, () -> ()) -> (),
	scheduleLeaseRenewal: ((number, () -> ()) -> ())?,
	saveDelaySeconds: number?,
}
export type Acquired<Z> = { ok: true, reason: string?, session: SessionState, lease: Lease, zoneSnapshot: Z }
export type Refused = { ok: false, reason: string?, session: nil, lease: nil, zoneSnapshot: nil }
export type Acquisition<Z> = Acquired<Z> | Refused
export type Saved<Z> = { ok: true, reason: string?, lease: Lease, zoneSnapshot: Z }
export type SaveRefused = { ok: false, reason: string?, lease: Lease?, zoneSnapshot: nil }
export type SaveOutcome<Z> = Saved<Z> | SaveRefused
export type SessionPort<Z> = {
	read acquireAndHydrate: (SessionDependencies, string, string, string, string) -> Acquisition<Z>,
	read saveZoneQuests: (SessionDependencies, SessionState, Lease, Z, Quests) -> SaveOutcome<Z>,
}
export type SnapshotView = { read found: boolean, read revision: number, read quests: unknown }
export type LapseRecovery = { read reasons: { [string]: boolean }, read maxAttempts: number }
export type RepairProgress = (string, string, string, Journal.QuestProgress) -> { [string]: number }?
export type Config<Z> = {
	read journal: Journal.API,
	read copyLease: index<LeaseRecordTypes.API, "copy">,
	read renew: index<LeaseStore.API, "renew">,
	read release: index<LeaseStore.API, "release">,
	read session: SessionPort<Z>,
	read snapshot: (Z) -> SnapshotView,
	read leaseSeconds: number,
	read renewSeconds: number,
	read retrySeconds: number,
	read defaultSaveDelay: number,
	read maxConsecutiveSaveFailures: number,
	read fenceLossReasons: { [string]: boolean },
	read lapseRecovery: LapseRecovery?,
	read repairProgress: RepairProgress?,
}
export type Entry<Z> = {
	zoneId: string,
	sessionId: string,
	acquisitionId: string,
	session: SessionState,
	lease: Lease,
	zoneSnapshot: Z,
	failures: number,
	phase: string,
	reason: string?,
	reacquiring: boolean?,
	reacquireFailures: number,
	reacquireAt: number?,
	flushing: boolean?,
	flushScheduled: boolean?,
	renewBackoff: number?,
	record: Journal.Record?,
	dirtyRecord: Journal.Record?,
	dirty: Quests?,
}

local function ownsLease<Z>(candidate: Lease, entry: Entry<Z>): boolean
	return candidate.characterId == entry.lease.characterId
		and candidate.sessionId == entry.sessionId
		and candidate.acquisitionId == entry.acquisitionId
end

local function newerOwnedLease<Z>(candidate: Lease?, entry: Entry<Z>): boolean
	return candidate ~= nil and ownsLease(candidate, entry) and candidate.revision > entry.lease.revision
end

return function<Z>(config: Config<Z>, recovery: LapseRecovery?, deps: Deps, entries: { [string]: Entry<Z> })
	local sessionDeps = {
		store = deps.store,
		leaseKeyFor = deps.leaseKeyFor,
		zoneKeyFor = deps.zoneKeyFor,
		leaseZoneFamily = deps.leaseZoneFamily,
		clock = deps.clock,
	}

	local function acquire(
		zoneId: string,
		characterId: string,
		sessionId: string,
		acquisitionId: string
	): Acquisition<Z>
		return config.session.acquireAndHydrate(sessionDeps, zoneId, characterId, sessionId, acquisitionId)
	end

	local function currentPhase(entry: Entry<Z>): string
		return entry.phase
	end

	local function release(characterId: string, entry: Entry<Z>, lease: Lease)
		local sessionId, acquisitionId = entry.sessionId, entry.acquisitionId
		return config.release(deps.store, deps.leaseKeyFor, characterId, sessionId, acquisitionId, lease.revision)
	end

	local function holdLease(entry: Entry<Z>, lease: Lease)
		entry.lease = lease
		if lease.expiresAt > deps.clock() then
			entry.session.leaseExpiresAt = lease.expiresAt
			entry.session.leaseLost = false
		end
	end

	local function adoptOwnedLease(characterId: string, entry: Entry<Z>): (boolean, boolean)
		local captured: unknown = nil
		local read = pcall(deps.store.update, deps.leaseKeyFor(characterId), function(current): unknown
			captured = current
			return nil
		end)
		local current = if read then config.copyLease(captured) else nil
		local owned = current ~= nil and ownsLease(current, entry)
		if current == nil or not newerOwnedLease(current, entry) or current.expiresAt <= deps.clock() then
			return false, owned
		end
		holdLease(entry, current)
		return true, owned
	end

	local function reacquire(characterId: string, entry: Entry<Z>): boolean
		if entry.reacquiring then
			return false
		end
		entry.reacquiring = true
		local outcome = acquire(entry.zoneId, characterId, entry.sessionId, entry.acquisitionId)
		entry.reacquiring = false
		if not outcome.ok then
			local reason = outcome.reason or "lease_lost"
			entry.reason = reason
			entry.reacquireFailures += 1
			if recovery ~= nil and recovery.reasons[reason] and entry.reacquireFailures < recovery.maxAttempts then
				entry.reacquireAt = deps.clock()
					+ math.min(config.retrySeconds * 2 ^ (entry.reacquireFailures - 1), config.renewSeconds)
			else
				entry.phase = "fenced"
			end
			return false
		end
		local previous = config.snapshot(entry.zoneSnapshot)
		local current = config.snapshot(outcome.zoneSnapshot)
		if previous.found ~= current.found or previous.revision ~= current.revision then
			release(characterId, entry, outcome.lease)
			entry.phase = "fenced"
			entry.reason = "quest_record_diverged"
			return false
		end
		entry.session = outcome.session
		entry.lease = outcome.lease
		entry.zoneSnapshot = outcome.zoneSnapshot
		entry.failures = 0
		entry.reacquireFailures = 0
		entry.reacquireAt = nil
		entry.reason = nil
		return true
	end

	local function leaseLapsed(characterId: string, entry: Entry<Z>): boolean
		if entry.lease.expiresAt > deps.clock() then
			return false
		elseif entry.flushing or entry.reacquiring then
			return true
		elseif entry.reacquireFailures == 0 and adoptOwnedLease(characterId, entry) then
			return false
		elseif entry.reacquireAt ~= nil and deps.clock() < entry.reacquireAt then
			return true
		end
		return not reacquire(characterId, entry)
	end

	local function keepLeaseAlive(characterId: string, entry: Entry<Z>)
		if entries[characterId] ~= entry or entry.phase ~= "active" then
			return
		end
		local delay = config.renewSeconds
		if entry.reacquiring then
			delay = config.retrySeconds
		elseif entry.reacquireAt ~= nil then
			if leaseLapsed(characterId, entry) then
				if currentPhase(entry) ~= "active" then
					return
				end
				delay = math.max((entry.reacquireAt or 0) - deps.clock(), config.retrySeconds)
			end
		elseif not entry.flushing then
			local renewed = config.renew(
				deps.store,
				deps.leaseKeyFor,
				characterId,
				entry.sessionId,
				entry.acquisitionId,
				entry.lease.revision,
				deps.clock(),
				config.leaseSeconds
			)
			if renewed.ok then
				holdLease(entry, renewed.value)
				entry.renewBackoff = nil
			elseif entry.reacquireFailures == 0 and adoptOwnedLease(characterId, entry) then
				entry.renewBackoff = nil
			elseif entry.lease.expiresAt <= deps.clock() then
				if reacquire(characterId, entry) then
					entry.renewBackoff = nil
				elseif currentPhase(entry) == "active" then
					delay = config.retrySeconds
				else
					return
				end
			else
				local backoff = if entry.renewBackoff == nil
					then config.retrySeconds
					else math.min(entry.renewBackoff * 2, config.renewSeconds)
				entry.renewBackoff = backoff
				local remaining = entry.lease.expiresAt - deps.clock() - config.retrySeconds
				delay = math.max(config.retrySeconds, math.min(backoff, remaining))
			end
		end
		if deps.scheduleLeaseRenewal ~= nil then
			pcall(deps.scheduleLeaseRenewal, delay, function()
				keepLeaseAlive(characterId, entry)
			end)
		end
	end

	return {
		acquire = acquire,
		adopt = adoptOwnedLease,
		keepAlive = keepLeaseAlive,
		lapsed = leaseLapsed,
		newer = newerOwnedLease,
		reacquire = reacquire,
		release = release,
		session = sessionDeps,
	}
end
