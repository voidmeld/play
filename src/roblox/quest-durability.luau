--!strict
local Atomic = require("../kernel/store")
local Journal = require("../core/quest/journal")
local LeaseRecordTypes = require("../core/identity/character-lease")
local LeaseStore = require("../core/identity/character-lease-store")
local ProfileSessionTypes = require("../core/persistence/profile-session")
local Value = require("../kernel/value")

export type Lease = LeaseRecordTypes.Record
export type SessionState = ProfileSessionTypes.State
export type Quests = { [string]: Journal.QuestProgress }
export type QuestRecord = Journal.Record
export type OutcomeStore = Atomic.Port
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
export type AttachAccepted = {
	ok: true,
	reason: string?,
	found: boolean?,
	quests: Quests,
	semanticEventIds: { [string]: boolean },
	record: QuestRecord,
	repaired: { string }?,
}
export type AttachRefused = {
	ok: false,
	reason: string?,
	found: nil?,
	quests: nil?,
	semanticEventIds: nil?,
	record: nil?,
	repaired: nil?,
}
export type AttachOutcome = AttachAccepted | AttachRefused
export type Result = { ok: boolean, reason: string?, skipped: boolean? }
export type DirtyResult = { read ok: boolean, read reason: string? }
export type DirtyRefusal = { read index: number, read characterId: string?, read reason: string }
export type DirtyBatchResult = { read ok: boolean, read refused: { DirtyRefusal } }
export type Handle = {
	read attach: (string, string, string, string) -> AttachOutcome,
	read flush: (string) -> Result,
	read markDirty: (string, unknown) -> boolean,
	read markDirtyBatch: ({ unknown }) -> boolean,
	read admitDirty: (string, unknown) -> DirtyResult,
	read admitDirtyBatch: ({ unknown }) -> DirtyBatchResult,
	read stopWrites: (string) -> boolean,
	read overwriteRecord: (string, unknown) -> Result,
	read detach: (string) -> { ok: boolean, reason: string? },
	read drain: () -> { [string]: { ok: boolean, reason: string? } },
	read isAttached: (string) -> boolean,
	read canWrite: (string) -> boolean,
	read phase: (string) -> string?,
}
export type API = { read new: (Deps) -> Handle }
type Entry<Z> = {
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
	record: QuestRecord?,
	dirtyRecord: QuestRecord?,
	dirty: Quests?,
}
type PreparedDirty<Z> = { characterId: string, entry: Entry<Z>, stored: Quests, record: QuestRecord }

local function configure<Z>(config: Config<Z>): API
	config = table.freeze(table.clone(config))
	for _, seconds in { config.leaseSeconds, config.renewSeconds, config.retrySeconds } do
		assert(seconds > 0 and seconds < math.huge, "invalid quest durability interval")
	end
	assert(
		config.retrySeconds <= config.renewSeconds and config.renewSeconds + config.retrySeconds < config.leaseSeconds,
		"invalid quest renewal cadence"
	)
	assert(config.defaultSaveDelay >= 0 and config.defaultSaveDelay < math.huge, "invalid quest save delay")
	assert(
		config.maxConsecutiveSaveFailures >= 1 and config.maxConsecutiveSaveFailures % 1 == 0,
		"invalid quest failure limit"
	)
	local recovery = config.lapseRecovery
	local recoverable: { [string]: boolean } = {}
	local maxReacquireAttempts = 1
	if recovery ~= nil then
		assert(
			Value.whole(recovery.maxAttempts, 1, 9007199254740991) ~= nil,
			"invalid quest lease recovery attempt limit"
		)
		recoverable = table.freeze(table.clone(recovery.reasons))
		maxReacquireAttempts = recovery.maxAttempts
	end
	local LeaseRecord = { copy = config.copyLease }
	local LeaseRepository = { renew = config.renew, release = config.release }
	local ProfileSession = { LEASE_SECONDS = config.leaseSeconds }
	local Session = config.session
	local ZoneQuestRecord = config.journal
	local MAX_CONSECUTIVE_SAVE_FAILURES = config.maxConsecutiveSaveFailures
	local LEASE_RENEW_SECONDS = config.renewSeconds
	local LEASE_RETRY_SECONDS = config.retrySeconds
	local FENCE_LOSS_REASONS = table.freeze(table.clone(config.fenceLossReasons))
	local repairProgress = config.repairProgress
	local function repairWith(
		hook: RepairProgress,
		zoneId: string,
		characterId: string,
		repaired: { string },
		failed: { string }
	): (string, Journal.QuestProgress) -> { [string]: number }?
		return function(questId: string, progress: Journal.QuestProgress): { [string]: number }?
			local called, counts = pcall(hook, zoneId, characterId, questId, progress)
			if not called then
				table.insert(failed, questId)
				return nil
			end
			table.insert(repaired, questId)
			return counts
		end
	end

	local function newerOwnedLease(candidate: Lease?, entry: Entry<Z>): boolean
		return candidate ~= nil
			and candidate.characterId == entry.lease.characterId
			and candidate.sessionId == entry.sessionId
			and candidate.acquisitionId == entry.acquisitionId
			and candidate.revision > entry.lease.revision
	end

	local function new(deps: Deps): Handle
		local sessionDeps = {
			store = deps.store,
			leaseKeyFor = deps.leaseKeyFor,
			zoneKeyFor = deps.zoneKeyFor,
			leaseZoneFamily = deps.leaseZoneFamily,
			clock = deps.clock,
		}
		local saveDelay = deps.saveDelaySeconds or config.defaultSaveDelay
		assert(Value.finite(saveDelay) and saveDelay >= 0, "invalid quest save delay")
		local entries: { [string]: Entry<Z> } = {}

		local handle = {}
		local function currentPhase(entry: Entry<Z>): string
			return entry.phase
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
			local current = if read then LeaseRecord.copy(captured) else nil
			local owned = current ~= nil
				and current.characterId == entry.lease.characterId
				and current.sessionId == entry.sessionId
				and current.acquisitionId == entry.acquisitionId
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
			local outcome =
				Session.acquireAndHydrate(sessionDeps, entry.zoneId, characterId, entry.sessionId, entry.acquisitionId)
			entry.reacquiring = false
			if not outcome.ok then
				local reason = outcome.reason or "lease_lost"
				entry.reason = reason
				entry.reacquireFailures += 1
				if recoverable[reason] and entry.reacquireFailures < maxReacquireAttempts then
					entry.reacquireAt = deps.clock()
						+ math.min(LEASE_RETRY_SECONDS * 2 ^ (entry.reacquireFailures - 1), LEASE_RENEW_SECONDS)
				else
					entry.phase = "fenced"
				end
				return false
			end
			local previous = config.snapshot(entry.zoneSnapshot)
			local current = config.snapshot(outcome.zoneSnapshot)
			if previous.found ~= current.found or previous.revision ~= current.revision then
				LeaseRepository.release(
					deps.store,
					deps.leaseKeyFor,
					characterId,
					entry.sessionId,
					entry.acquisitionId,
					outcome.lease.revision
				)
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
			end
			if entry.flushing or entry.reacquiring then
				return true
			end
			if entry.reacquireFailures == 0 and adoptOwnedLease(characterId, entry) then
				return false
			end
			if entry.reacquireAt ~= nil and deps.clock() < entry.reacquireAt then
				return true
			end
			return not reacquire(characterId, entry)
		end

		local function retryFlush(characterId: string, entry: Entry<Z>, quests: Quests?)
			entry.dirty = entry.dirty or quests
			if not entry.flushScheduled then
				entry.flushScheduled = true
				deps.schedule(saveDelay, function()
					if entries[characterId] == entry then
						handle.flush(characterId)
					end
				end)
			end
		end

		local function keepLeaseAlive(characterId: string, entry: Entry<Z>)
			if entries[characterId] ~= entry or entry.phase ~= "active" then
				return
			end
			local delay = LEASE_RENEW_SECONDS
			if entry.reacquiring then
				delay = LEASE_RETRY_SECONDS
			elseif entry.reacquireAt ~= nil then
				if leaseLapsed(characterId, entry) then
					if currentPhase(entry) ~= "active" then
						return
					end
					delay = math.max((entry.reacquireAt or 0) - deps.clock(), LEASE_RETRY_SECONDS)
				end
			elseif not entry.flushing then
				local renewed = LeaseRepository.renew(
					deps.store,
					deps.leaseKeyFor,
					characterId,
					entry.sessionId,
					entry.acquisitionId,
					entry.lease.revision,
					deps.clock(),
					ProfileSession.LEASE_SECONDS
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
						delay = LEASE_RETRY_SECONDS
					else
						return
					end
				else
					local backoff = if entry.renewBackoff == nil
						then LEASE_RETRY_SECONDS
						else math.min(entry.renewBackoff * 2, LEASE_RENEW_SECONDS)
					entry.renewBackoff = backoff
					local remaining = entry.lease.expiresAt - deps.clock() - LEASE_RETRY_SECONDS
					delay = math.max(LEASE_RETRY_SECONDS, math.min(backoff, remaining))
				end
			end
			if deps.scheduleLeaseRenewal ~= nil then
				pcall(deps.scheduleLeaseRenewal, delay, function()
					keepLeaseAlive(characterId, entry)
				end)
			end
		end

		local function unwritable(characterId: string, entry: Entry<Z>): string?
			if entries[characterId] ~= entry then
				return "not_attached"
			end
			if entry.phase ~= "active" then
				return entry.reason or "writes_stopped"
			end
			return nil
		end

		local function admitRecord(
			characterId: string,
			entry: Entry<Z>,
			rawRecord: unknown,
			draft: boolean
		): (PreparedDirty<Z>?, string?)
			local fields = if type(rawRecord) == "table" and getmetatable(rawRecord) == nil
				then Value.raw(rawRecord)
				else nil
			if fields == nil then
				return nil, "record_invalid"
			end
			local decoded: QuestRecord?, reason: string? = nil, nil
			if draft and fields.version == nil then
				decoded, reason =
					ZoneQuestRecord.create(entry.zoneId, characterId, fields.quests, fields.semanticEventIds)
			else
				decoded, reason = ZoneQuestRecord.decode(rawRecord)
			end
			if decoded == nil then
				return nil, reason or "record_invalid"
			end
			if decoded.characterId ~= characterId or decoded.zoneId ~= entry.zoneId then
				return nil, "identity_mismatch"
			end
			local stored, storedReason = ZoneQuestRecord.storageQuests(decoded)
			if stored == nil then
				return nil, storedReason or "record_invalid"
			end
			return { characterId = characterId, entry = entry, stored = stored, record = decoded }, nil
		end

		local function prepareDirty(characterId: string, rawRecord: unknown): (PreparedDirty<Z>?, string?)
			local entry = entries[characterId]
			if entry == nil then
				return nil, "not_attached"
			end
			if entry.phase ~= "active" then
				return nil, entry.reason or "writes_stopped"
			end
			if leaseLapsed(characterId, entry) then
				return nil, if entry.reacquiring then "lease_reacquiring" else entry.reason or "lease_lost"
			end
			local stopped = unwritable(characterId, entry)
			if stopped ~= nil then
				return nil, stopped
			end
			return admitRecord(characterId, entry, rawRecord, true)
		end

		local function applyDirty(prepared: PreparedDirty<Z>)
			prepared.entry.dirty = prepared.stored
			prepared.entry.dirtyRecord = prepared.record
			if not prepared.entry.flushScheduled then
				prepared.entry.flushScheduled = true
				local characterId = prepared.characterId
				local scheduled = pcall(deps.schedule, saveDelay, function()
					if entries[characterId] == prepared.entry then
						handle.flush(characterId)
					end
				end)
				if not scheduled then
					prepared.entry.flushScheduled = false
				end
			end
		end

		function handle.attach(
			zoneId: string,
			characterId: string,
			sessionId: string,
			acquisitionId: string
		): AttachOutcome
			local existing = entries[characterId]
			if existing ~= nil then
				return { ok = false, reason = "already_attached" }
			end
			local leaseKey = deps.leaseKeyFor(characterId)
			local staleIds: { string } = {}
			for otherId in entries do
				if otherId ~= characterId and deps.leaseKeyFor(otherId) == leaseKey then
					table.insert(staleIds, otherId)
				end
			end
			for _, staleId in staleIds do
				handle.detach(staleId)
			end
			local outcome = Session.acquireAndHydrate(sessionDeps, zoneId, characterId, sessionId, acquisitionId)
			if not outcome.ok then
				return { ok = false, reason = outcome.reason }
			end
			local attached: Entry<Z> = {
				zoneId = zoneId,
				sessionId = sessionId,
				acquisitionId = acquisitionId,
				session = outcome.session,
				lease = outcome.lease,
				zoneSnapshot = outcome.zoneSnapshot,
				failures = 0,
				reacquireFailures = 0,
				phase = "active",
			}
			entries[characterId] = attached
			local repaired: { string } = {}
			local failed: { string } = {}
			local record, recordReason = ZoneQuestRecord.fromStorageQuests(
				zoneId,
				characterId,
				config.snapshot(outcome.zoneSnapshot).quests,
				nil,
				if repairProgress ~= nil then repairWith(repairProgress, zoneId, characterId, repaired, failed) else nil
			)
			if entries[characterId] ~= attached then
				return { ok = false, reason = "not_attached" }
			end
			if record == nil then
				handle.detach(characterId)
				return {
					ok = false,
					reason = if failed[1] ~= nil
						then "quest_progress_repair_failed:" .. failed[1]
						else recordReason or "quest_record_invalid",
				}
			end
			attached.record = record
			if #repaired > 0 then
				local stored = ZoneQuestRecord.storageQuests(record)
				if stored ~= nil then
					applyDirty({ characterId = characterId, entry = attached, stored = stored, record = record })
				end
			end
			if deps.scheduleLeaseRenewal ~= nil then
				pcall(deps.scheduleLeaseRenewal, LEASE_RENEW_SECONDS, function()
					keepLeaseAlive(characterId, attached)
				end)
			end
			return {
				ok = true,
				found = config.snapshot(outcome.zoneSnapshot).found,
				quests = record.quests,
				semanticEventIds = record.semanticEventIds,
				record = record,
				repaired = if #repaired > 0 then table.freeze(repaired) else nil,
			}
		end

		local function flush(characterId: string, direct: boolean): Result
			local entry = entries[characterId]
			if entry == nil then
				return { ok = false, reason = "not_attached" }
			end
			if entry.phase == "release" or entry.phase == "fenced" then
				return { ok = false, reason = entry.reason or "writes_stopped" }
			end
			if entry.flushing then
				entry.flushScheduled = false
				if entry.dirty ~= nil then
					retryFlush(characterId, entry, nil)
				end
				return { ok = false, reason = "save_in_progress" }
			end
			local quests = entry.dirty
			entry.flushScheduled = false
			if quests == nil then
				return { ok = true, skipped = true }
			end
			if entry.reacquiring then
				retryFlush(characterId, entry, nil)
				return { ok = false, reason = "lease_reacquiring" }
			end
			if recovery ~= nil and entry.lease.expiresAt <= deps.clock() then
				if entry.reacquireFailures > 0 or not adoptOwnedLease(characterId, entry) then
					local waiting = not direct and entry.reacquireAt ~= nil and deps.clock() < entry.reacquireAt
					if waiting or not reacquire(characterId, entry) then
						if currentPhase(entry) ~= "fenced" then
							retryFlush(characterId, entry, quests)
						end
						return { ok = false, reason = entry.reason or "lease_lost" }
					end
				end
				if entries[characterId] ~= entry then
					return { ok = false, reason = "save_in_progress" }
				end
				if entry.flushing then
					retryFlush(characterId, entry, quests)
					return { ok = false, reason = "save_in_progress" }
				end
				quests = entry.dirty or quests
			end
			entry.dirty = nil
			entry.flushing = true
			local saved = Session.saveZoneQuests(sessionDeps, entry.session, entry.lease, entry.zoneSnapshot, quests)
			entry.flushing = false
			local adoptedLease = if newerOwnedLease(saved.lease, entry) then saved.lease else nil
			if adoptedLease then
				entry.lease = adoptedLease
			end
			if saved.ok then
				if not adoptedLease then
					entry.lease = saved.lease
				end
				entry.zoneSnapshot = saved.zoneSnapshot
				entry.failures = 0
				entry.record = entry.dirtyRecord or entry.record
				entry.dirtyRecord = nil
				return { ok = true }
			end
			local leaseLoss = FENCE_LOSS_REASONS[saved.reason or ""] or saved.reason == "readback_mismatch"
			if not adoptedLease and entry.phase == "active" and leaseLoss then
				local adopted, owned = false, false
				if entry.reacquireFailures == 0 then
					adopted, owned = adoptOwnedLease(characterId, entry)
				end
				if
					adopted
					or (owned and saved.reason == "lease_stale")
					or (entry.lease.expiresAt <= deps.clock() and reacquire(characterId, entry))
				then
					retryFlush(characterId, entry, quests)
					return { ok = false, reason = saved.reason }
				end
			end
			if currentPhase(entry) == "fenced" then
				return { ok = false, reason = entry.reason or saved.reason }
			end
			if entry.reacquireFailures > 0 then
				retryFlush(characterId, entry, quests)
				return { ok = false, reason = entry.reason or saved.reason }
			end
			if FENCE_LOSS_REASONS[saved.reason or ""] and not (saved.reason == "lease_stale" and adoptedLease) then
				entry.dirty = quests
				entry.phase = "fenced"
				entry.reason = saved.reason
				return { ok = false, reason = saved.reason }
			end
			entry.failures += 1
			if entry.failures >= MAX_CONSECUTIVE_SAVE_FAILURES then
				entry.dirty = entry.dirty or quests
				entry.phase = "stopping"
				entry.reason = saved.reason
				return { ok = false, reason = saved.reason }
			end
			retryFlush(characterId, entry, quests)
			return { ok = false, reason = saved.reason }
		end

		function handle.flush(characterId: string): Result
			return flush(characterId, false)
		end

		local function admitDirty(characterId: string, record: unknown): string?
			local prepared, reason = prepareDirty(characterId, record)
			if prepared == nil then
				return reason or "record_invalid"
			end
			applyDirty(prepared)
			return nil
		end

		local function admitDirtyBatch(updates: { unknown }): { DirtyRefusal }
			local prepared: { PreparedDirty<Z> } = {}
			local indexes: { number } = {}
			local refused: { DirtyRefusal } = {}
			local seen: { [string]: boolean } = {}
			for index, rawUpdate in updates do
				local update = if type(rawUpdate) == "table" and getmetatable(rawUpdate) == nil
					then Value.raw(rawUpdate)
					else nil
				local characterId = if update ~= nil then update.characterId else nil
				if update == nil or type(characterId) ~= "string" then
					table.insert(refused, { index = index, reason = "update_invalid" })
				elseif seen[characterId] then
					table.insert(refused, { index = index, characterId = characterId, reason = "character_duplicate" })
				else
					seen[characterId] = true
					local nextDirty, reason = prepareDirty(characterId, update.record)
					if nextDirty == nil then
						table.insert(
							refused,
							{ index = index, characterId = characterId, reason = reason or "record_invalid" }
						)
					else
						table.insert(prepared, nextDirty)
						table.insert(indexes, index)
					end
				end
			end
			for position, nextDirty in prepared do
				local reason = unwritable(nextDirty.characterId, nextDirty.entry)
				if reason ~= nil then
					table.insert(
						refused,
						{ index = indexes[position], characterId = nextDirty.characterId, reason = reason }
					)
				end
			end
			if #refused > 0 then
				table.sort(refused, function(left: DirtyRefusal, right: DirtyRefusal): boolean
					return left.index < right.index
				end)
				return refused
			end
			for _, nextDirty in prepared do
				applyDirty(nextDirty)
			end
			return refused
		end

		function handle.markDirty(characterId: string, record: unknown): boolean
			return admitDirty(characterId, record) == nil
		end

		function handle.markDirtyBatch(updates: { unknown }): boolean
			return #admitDirtyBatch(updates) == 0
		end

		function handle.admitDirty(characterId: string, record: unknown): DirtyResult
			local reason = admitDirty(characterId, record)
			return table.freeze({ ok = reason == nil, reason = reason })
		end

		function handle.admitDirtyBatch(updates: { unknown }): DirtyBatchResult
			local refused = admitDirtyBatch(updates)
			return Value.freezeDeep({ ok = #refused == 0, refused = refused })
		end

		function handle.stopWrites(characterId: string): boolean
			local entry = entries[characterId]
			if entry == nil then
				return false
			end
			if entry.phase == "active" then
				entry.phase = "stopping"
			end
			return entry.phase == "stopping" or entry.phase == "release"
		end

		function handle.overwriteRecord(
			characterId: string,
			record: unknown
		): { ok: boolean, reason: string?, skipped: boolean? }
			local entry = entries[characterId]
			if entry == nil or entry.phase ~= "active" then
				return { ok = false, reason = "not_attached" }
			end
			local prepared, reason = admitRecord(characterId, entry, record, false)
			if prepared == nil then
				return { ok = false, reason = reason or "record_invalid" }
			end
			local priorDirty = entry.dirty
			local priorDirtyRecord = entry.dirtyRecord
			local priorScheduled = entry.flushScheduled
			entry.dirty = prepared.stored
			entry.dirtyRecord = prepared.record
			entry.flushScheduled = false
			local result = handle.flush(characterId)
			if not result.ok and entry.dirty == prepared.stored then
				entry.dirty = priorDirty
				entry.dirtyRecord = priorDirtyRecord
				entry.flushScheduled = priorScheduled
			end
			return result
		end

		function handle.detach(characterId: string): { ok: boolean, reason: string? }
			local entry = entries[characterId]
			if entry == nil then
				return { ok = false, reason = "not_attached" }
			end
			if entry.phase == "fenced" then
				return { ok = false, reason = entry.reason }
			end
			if entry.phase == "active" then
				entry.phase = "stopping"
			end
			if entry.reacquiring then
				return { ok = false, reason = "lease_reacquiring" }
			end
			local flushed: Result = if entry.phase == "release"
				then { ok = true, skipped = true }
				else flush(characterId, true)
			if not flushed.ok and flushed.skipped ~= true then
				return { ok = false, reason = flushed.reason }
			end
			entry.phase = "release"
			local released = LeaseRepository.release(
				deps.store,
				deps.leaseKeyFor,
				characterId,
				entry.sessionId,
				entry.acquisitionId,
				entry.lease.revision
			)
			if not released.ok then
				entry.reason = released.reason
				return { ok = false, reason = released.reason }
			end
			entries[characterId] = nil
			return { ok = true }
		end

		function handle.drain(): { [string]: { ok: boolean, reason: string? } }
			local outcomes: { [string]: { ok: boolean, reason: string? } } = {}
			for characterId in entries do
				outcomes[characterId] = handle.detach(characterId)
			end
			return outcomes
		end

		function handle.isAttached(characterId: string): boolean
			local entry = entries[characterId]
			return entry ~= nil and entry.phase == "active"
		end

		function handle.canWrite(characterId: string): boolean
			local entry = entries[characterId]
			return entry ~= nil and entry.phase == "active" and entry.lease.expiresAt > deps.clock()
		end

		function handle.phase(characterId: string): string?
			local entry = entries[characterId]
			return if entry ~= nil then entry.phase else nil
		end

		return table.freeze(handle)
	end

	return table.freeze({ new = new })
end

return table.freeze({ configure = configure })
