--!strict

local CharacterLease = require("../../core/identity/character-lease")
local CharacterLeaseStore = require("../../core/identity/character-lease-store")
local Ledgers = require("./deletion-ledger")
local Ops = require("./account-ops")
local Retirement = require("../../core/identity/retirement")
local Store = require("../../kernel/store")

type Tombstone = Ledgers.Tombstone
type Ledger = Ledgers.Ledger
type Recent = Ledgers.Recent
type Witness = CharacterLease.Witness
type Held = { read ledger: Ledger, read key: string }
export type Reconciled = { read ok: boolean, read action: string, read reason: string, read lease: unknown }
export type LedgerResult = { read ok: boolean, read reason: string, read ledger: Ledger? }
export type RecentResult = { read ok: boolean, read reason: string, read entries: { Recent }? }
export type TombstoneResult = { read ok: boolean, read reason: string, read tombstone: Tombstone? }
export type Persistence = {
	read retireCharacter: (unknown) -> CharacterLeaseStore.Outcome,
	read restoreCharacter: (unknown) -> CharacterLeaseStore.Outcome,
	read reconcile: (unknown, unknown) -> Reconciled,
	read entombCharacter: (unknown, unknown) -> LedgerResult,
	read recentlyDeleted: (unknown) -> RecentResult,
	read tombstoneFor: (unknown, unknown) -> TombstoneResult,
	read exhumeCharacter: (unknown, unknown) -> TombstoneResult,
}
export type PersistenceDependencies = {
	read store: Store.Port,
	read leaseKeyFor: (string) -> string,
	read tombstoneKeyFor: (number) -> string,
	read clock: () -> number,
}
export type Host = {
	read ledgers: typeof(Ledgers.create(...)),
	read lease: CharacterLease.API,
	read leases: CharacterLeaseStore.API,
	read retirement: Retirement.API,
	read witnessFor: (unknown, unknown, unknown) -> (Witness?, string?),
	read viewFor: (unknown, unknown, unknown) -> (Retirement.View?, string?),
}
local function create(host: Host, ports: PersistenceDependencies): Persistence
	local ledgers = host.ledgers
	local store, leaseKeyFor, tombstoneKeyFor, clock =
		ports.store, ports.leaseKeyFor, ports.tombstoneKeyFor, ports.clock

	local function heldLedger(need: Ops.Need, userId: unknown): Held
		local key = need(Ops.keyed(tombstoneKeyFor, Ops.owner(userId)), "identity_invalid")
		local outcome = store.read(key)
		if not outcome.ok then
			need(nil, outcome.reason)
		end
		local stored = if outcome.ok then outcome.value else nil
		local current = if stored == nil then ledgers.emptyLedger(userId) else ledgers.ledger(stored)
		return { ledger = need(current, "ledger_invalid"), key = key }
	end

	local function writeLedger(need: Ops.Need, held: Held, desired: Ledger, fallback: string): Ledger
		local expected = held.ledger
		local written = store.update(held.key, function(current: unknown): unknown
			local stored = if current == nil then ledgers.emptyLedger(expected.userId) else ledgers.ledger(current)
			return if stored == nil or stored.revision ~= expected.revision then nil else desired
		end)
		if not written.ok then
			local conflicted = written.reason == "callback_cancelled"
			need(nil, if conflicted then "ledger_conflict" else written.reason or fallback)
		end
		local readback = need(ledgers.ledger(if written.ok then written.value else nil), "ledger_readback_invalid")
		return need(if readback.revision == desired.revision then readback else nil, "ledger_readback_invalid")
	end

	local function settledLedger(need: Ops.Need, userId: unknown): Held
		local held = heldLedger(need, userId)
		local desired, changed = ledgers.purged(held.ledger, clock())
		local settled = need(desired, "ledger_invalid")
		return if changed then { ledger = writeLedger(need, held, settled, "ledger_invalid"), key = held.key } else held
	end

	local function ledgerRefused(reason: string?): LedgerResult
		return table.freeze({ ok = false, reason = reason or "ledger_invalid", ledger = nil })
	end

	local function entombCharacter(userId: unknown, rawTombstone: unknown): LedgerResult
		return Ops.attempt(ledgerRefused, nil, function(need: Ops.Need): LedgerResult
			local held = heldLedger(need, userId)
			local desired = need(ledgers.entombed(held.ledger, rawTombstone, clock()))
			if desired.revision == held.ledger.revision then
				return table.freeze({ ok = true, reason = "replayed", ledger = held.ledger })
			end
			local readback = writeLedger(need, held, desired, "ledger_write_failed")
			return table.freeze({ ok = true, reason = "entombed", ledger = readback })
		end)
	end

	local function recentRefused(reason: string?): RecentResult
		return table.freeze({ ok = false, reason = reason or "ledger_invalid", entries = nil })
	end

	local function recentlyDeleted(userId: unknown): RecentResult
		return Ops.attempt(recentRefused, nil, function(need: Ops.Need): RecentResult
			local held = settledLedger(need, userId)
			return table.freeze({ ok = true, reason = "listed", entries = ledgers.recently(held.ledger, clock()) })
		end)
	end

	local function tombstoneRefused(reason: string?): TombstoneResult
		return table.freeze({ ok = false, reason = reason or "ledger_invalid", tombstone = nil })
	end

	local function tombstoneFor(userId: unknown, characterId: unknown): TombstoneResult
		return Ops.attempt(tombstoneRefused, nil, function(need: Ops.Need, stop: Ops.Stop): TombstoneResult
			local held = heldLedger(need, userId)
			need(Ledgers.filled(characterId), "identity_invalid")
			local now = clock()
			local index = Ops.indexOf(held.ledger.tombstones, characterId)
			local desired, changed = ledgers.purged(held.ledger, now)
			local settled = need(desired, "ledger_invalid")
			if changed then
				writeLedger(need, held, settled, "ledger_write_failed")
			end
			local found = held.ledger.tombstones[need(index, "tombstone_absent")]
			stop(if ledgers.restorable(found, now) then nil else "tombstone_expired")
			return table.freeze({ ok = true, reason = "held", tombstone = found })
		end)
	end

	local function exhumeCharacter(userId: unknown, characterId: unknown): TombstoneResult
		return Ops.attempt(tombstoneRefused, nil, function(need: Ops.Need): TombstoneResult
			local held = settledLedger(need, userId)
			local found, desired, exhumeReason = ledgers.exhumed(held.ledger, characterId, clock())
			local lifted = need(found, exhumeReason)
			writeLedger(need, held, need(desired, exhumeReason), "ledger_write_failed")
			return table.freeze({ ok = true, reason = "exhumed", tombstone = lifted })
		end)
	end

	local function retireCharacter(witness: unknown): CharacterLeaseStore.Outcome
		return host.leases.retire(store, leaseKeyFor, witness)
	end

	local function restoreCharacter(witness: unknown): CharacterLeaseStore.Outcome
		return host.leases.restore(store, leaseKeyFor, witness)
	end

	local function unreconciled(reason: string?): Reconciled
		return table.freeze({ ok = false, action = "none", reason = reason or "persistence_refused", lease = nil })
	end

	local function reconcile(rawAccount: unknown, characterId: unknown): Reconciled
		return Ops.attempt(unreconciled, nil, function(need: Ops.Need, stop: Ops.Stop): Reconciled
			local id = need(if type(characterId) == "string" then characterId else nil, "identity_invalid")
			local keyed, key = pcall(leaseKeyFor, id)
			local read = store.read(need(if keyed and type(key) == "string" then key else nil, "identity_invalid"))
			if not read.ok then
				return unreconciled(read.reason)
			end
			local view = need(host.viewFor(rawAccount, id, read.value))
			local decided = host.retirement.decide(view)
			stop(if decided.action == "invalid" then decided.reason else nil)
			if decided.action == "settled" or decided.action == "orphan" then
				return table.freeze({ ok = true, action = decided.action, reason = decided.reason, lease = read.value })
			end
			local now = clock()
			local deletion, retirement = view.deletion, view.retirement
			local witness: Witness? = nil
			if deletion ~= false and deletion.characterId == id then
				witness = need(host.witnessFor(rawAccount, id, now))
			elseif retirement ~= false then
				witness = need(host.lease.witness({
					characterId = id,
					operationId = retirement.operationId,
					fingerprint = retirement.fingerprint,
					fence = retirement.fence,
					atUnix = now,
				}))
			end
			local proof = need(witness, "witness_invalid")
			local applied = if decided.action == "retire" then retireCharacter(proof) else restoreCharacter(proof)
			if not applied.ok then
				return unreconciled(applied.reason)
			end
			return table.freeze({ ok = true, action = decided.action, reason = decided.reason, lease = applied.value })
		end)
	end

	return table.freeze({
		retireCharacter = retireCharacter,
		restoreCharacter = restoreCharacter,
		reconcile = reconcile,
		entombCharacter = entombCharacter,
		recentlyDeleted = recentlyDeleted,
		tombstoneFor = tombstoneFor,
		exhumeCharacter = exhumeCharacter,
	})
end

return table.freeze({ create = create })
