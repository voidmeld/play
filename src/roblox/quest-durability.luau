--!strict
local Admission = require("./internal/quest-admission")
local Atomic = require("../kernel/store")
local Journal = require("../core/quest/journal")
local LeaseHost = require("./internal/quest-lease")
local LeaseRecordTypes = require("../core/identity/character-lease")
local ProfileSessionTypes = require("../core/persistence/profile-session")
local Value = require("../kernel/value")

export type Lease = LeaseRecordTypes.Record
export type SessionState = ProfileSessionTypes.State
export type Quests = LeaseHost.Quests
export type QuestRecord = Journal.Record
export type OutcomeStore = Atomic.Port
export type SessionDependencies = LeaseHost.SessionDependencies
export type Deps = LeaseHost.Deps
export type Acquired<Z> = LeaseHost.Acquired<Z>
export type Refused = LeaseHost.Refused
export type Acquisition<Z> = LeaseHost.Acquisition<Z>
export type Saved<Z> = LeaseHost.Saved<Z>
export type SaveRefused = LeaseHost.SaveRefused
export type SaveOutcome<Z> = LeaseHost.SaveOutcome<Z>
export type SessionPort<Z> = LeaseHost.SessionPort<Z>
export type SnapshotView = LeaseHost.SnapshotView
export type LapseRecovery = LeaseHost.LapseRecovery
export type RepairProgress = LeaseHost.RepairProgress
export type Config<Z> = LeaseHost.Config<Z>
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
export type DirtyRefusal = Admission.DirtyRefusal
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
type Entry<Z> = LeaseHost.Entry<Z>

local function currentPhase<Z>(entry: Entry<Z>): string
	return entry.phase
end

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
	local recovery: LapseRecovery? = nil
	if config.lapseRecovery ~= nil then
		local maxAttempts, reasons = config.lapseRecovery.maxAttempts, config.lapseRecovery.reasons
		assert(Value.whole(maxAttempts, 1, 9007199254740991) ~= nil, "invalid quest lease recovery attempt limit")
		recovery = { reasons = table.clone(reasons), maxAttempts = maxAttempts }
	end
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

	local function new(deps: Deps): Handle
		local saveDelay = deps.saveDelaySeconds or config.defaultSaveDelay
		assert(Value.finite(saveDelay) and saveDelay >= 0, "invalid quest save delay")
		local entries: { [string]: Entry<Z> } = {}

		local handle = {}
		local custody = LeaseHost(config, recovery, deps, entries)
		local adoptOwnedLease, reacquire = custody.adopt, custody.reacquire
		local function scheduleFlush(characterId: string, entry: Entry<Z>)
			entry.flushScheduled = true
			deps.schedule(saveDelay, function()
				if entries[characterId] == entry then
					handle.flush(characterId)
				end
			end)
		end

		local function retryFlush(characterId: string, entry: Entry<Z>, quests: Quests?)
			entry.dirty = entry.dirty or quests
			if not entry.flushScheduled then
				scheduleFlush(characterId, entry)
			end
		end

		local function applyDirty(prepared: Admission.Prepared<Z>)
			local entry = prepared.entry
			entry.dirty = prepared.stored
			entry.dirtyRecord = prepared.record
			if not entry.flushScheduled and not pcall(scheduleFlush, prepared.characterId, entry) then
				entry.flushScheduled = false
			end
		end

		local admission = Admission(config.journal, entries, custody.lapsed, applyDirty)

		function handle.attach(
			zoneId: string,
			characterId: string,
			sessionId: string,
			acquisitionId: string
		): AttachOutcome
			if entries[characterId] ~= nil then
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
			local outcome = custody.acquire(zoneId, characterId, sessionId, acquisitionId)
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
			local record, recordReason = config.journal.fromStorageQuests(
				zoneId,
				characterId,
				config.snapshot(outcome.zoneSnapshot).quests,
				nil,
				if repairProgress ~= nil then repairWith(repairProgress, zoneId, characterId, repaired, failed) else nil
			)
			if entries[characterId] ~= attached then
				return { ok = false, reason = "not_attached" }
			elseif record == nil then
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
				local stored = config.journal.storageQuests(record)
				if stored ~= nil then
					applyDirty({ characterId = characterId, entry = attached, stored = stored, record = record })
				end
			end
			if deps.scheduleLeaseRenewal ~= nil then
				pcall(deps.scheduleLeaseRenewal, config.renewSeconds, function()
					custody.keepAlive(characterId, attached)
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
			elseif entry.phase == "release" or entry.phase == "fenced" then
				return { ok = false, reason = entry.reason or "writes_stopped" }
			elseif entry.flushing then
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
			elseif entry.reacquiring then
				retryFlush(characterId, entry, nil)
				return { ok = false, reason = "lease_reacquiring" }
			elseif recovery ~= nil and entry.lease.expiresAt <= deps.clock() then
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
				elseif entry.flushing then
					retryFlush(characterId, entry, quests)
					return { ok = false, reason = "save_in_progress" }
				end
				quests = entry.dirty or quests
			end
			entry.dirty = nil
			entry.flushing = true
			local saved =
				config.session.saveZoneQuests(custody.session, entry.session, entry.lease, entry.zoneSnapshot, quests)
			entry.flushing = false
			local adoptedLease = if custody.newer(saved.lease, entry) then saved.lease else nil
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
			elseif entry.reacquireFailures > 0 then
				retryFlush(characterId, entry, quests)
				return { ok = false, reason = entry.reason or saved.reason }
			elseif FENCE_LOSS_REASONS[saved.reason or ""] and not (saved.reason == "lease_stale" and adoptedLease) then
				entry.dirty = quests
				entry.phase = "fenced"
				entry.reason = saved.reason
				return { ok = false, reason = saved.reason }
			end
			entry.failures += 1
			if entry.failures >= config.maxConsecutiveSaveFailures then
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

		function handle.markDirtyBatch(updates: { unknown }): boolean
			return #admission.batch(updates) == 0
		end

		function handle.admitDirty(characterId: string, record: unknown): DirtyResult
			local prepared, reason = admission.prepare(characterId, record)
			if prepared == nil then
				return table.freeze({ ok = false, reason = reason or "record_invalid" })
			end
			applyDirty(prepared)
			return table.freeze({ ok = true })
		end

		function handle.markDirty(characterId: string, record: unknown): boolean
			return handle.admitDirty(characterId, record).ok
		end

		function handle.admitDirtyBatch(updates: { unknown }): DirtyBatchResult
			local refused = admission.batch(updates)
			return Value.freezeDeep({ ok = #refused == 0, refused = refused })
		end

		function handle.stopWrites(characterId: string): boolean
			local entry = entries[characterId]
			if entry == nil then
				return false
			elseif entry.phase == "active" then
				entry.phase = "stopping"
			end
			return entry.phase == "stopping" or entry.phase == "release"
		end

		function handle.overwriteRecord(characterId: string, record: unknown): Result
			local entry = entries[characterId]
			if entry == nil or entry.phase ~= "active" then
				return { ok = false, reason = "not_attached" }
			end
			local prepared, reason = admission.record(characterId, entry, record, false)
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
			elseif entry.phase == "fenced" then
				return { ok = false, reason = entry.reason }
			elseif entry.phase == "active" then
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
			local released = custody.release(characterId, entry, entry.lease)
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
