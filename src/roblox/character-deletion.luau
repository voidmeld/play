--!strict

local Account = require("../core/identity/account")
local AccountLease = require("../core/identity/account-lease")
local CharacterLease = require("../core/identity/character-lease")
local CharacterLeaseStore = require("../core/identity/character-lease-store")
local CreationRecord = require("../core/identity/creation-record")
local Deletion = require("../core/identity/deletion")
local NameRecord = require("../core/identity/name-record")
local Policy = require("../core/identity/policy")
local Result = require("../kernel/result")
local Retirement = require("../core/identity/retirement")
local Roster = require("../core/identity/roster")
local Shape = require("../core/social/shape")
local Store = require("../kernel/store")
local Value = require("../kernel/value")

type Seed = CreationRecord.Seed
type Receipt = CreationRecord.Receipt
type Character = Roster.CharacterIdentity
type DeletionState = Deletion.State
type Witness = CharacterLease.Witness
type Lease = AccountLease.Lease
type Names = NameRecord.Record
type Debt = {
	read operationId: string,
	read characterId: string,
	read displayName: string,
	active: boolean,
	uncertain: boolean,
}

export type Tombstone = {
	read schemaVersion: number,
	read userId: number,
	read characterId: string,
	read deletedAtUnix: number,
	read operationId: string,
	read fingerprint: string,
	read fence: number,
	read character: Character,
	read profile: Seed,
	read receipt: Receipt,
}
export type Ledger = {
	read schemaVersion: number,
	read userId: number,
	read revision: number,
	read tombstones: { Tombstone },
}
export type Recent = {
	read characterId: string,
	read displayName: string,
	read realmId: string,
	read level: number,
	read deletedAtUnix: number,
	read restorableUntilUnix: number,
	read daysRemaining: number,
}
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
export type Repository<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read claimName: (unknown) -> Result.Result<Names>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
}
export type AuthorityDependencies<E> = {
	read repository: Repository<E>,
	read persistence: Persistence,
	read now: () -> number,
	read identity: () -> string,
}
export type Deleted = { read deleted: true, read characterId: string, read name: string }
export type Restored = { read restored: true, read characterId: string, read name: string }
export type SubmitAccepted = { read ok: true, read error: nil, read deletion: Deleted }
export type SubmitRefused = { read ok: false, read error: string, read deletion: nil }
export type SubmitResult = SubmitAccepted | SubmitRefused
export type RestoreAccepted = { read ok: true, read error: nil, read restoration: Restored }
export type RestoreRefused = { read ok: false, read error: string, read restoration: nil }
export type RestoreResult = RestoreAccepted | RestoreRefused
export type ListAccepted = { read ok: true, read error: nil, read entries: { Recent } }
export type ListRefused = { read ok: false, read error: string, read entries: nil }
export type ListResult = ListAccepted | ListRefused
export type Authority = {
	read submit: (unknown, unknown) -> SubmitResult,
	read restore: (unknown, unknown) -> RestoreResult,
	read recentlyDeleted: (unknown) -> ListResult,
}
export type AccountKernel<E> = {
	read SCHEMA_VERSION: number,
	read MAX_REVISION: number,
	read validate: (unknown) -> Account.Account<E>?,
	read validateStored: (unknown) -> Account.Account<E>?,
	read equalStored: (unknown, unknown) -> boolean,
	read transitionDeletion: (unknown, unknown) -> (Account.Account<E>?, string?),
	read clearDeletionTerminal: (unknown) -> (Account.Account<E>?, string?),
}
export type Config<E> = {
	read policy: Policy.Policy,
	read account: AccountKernel<E>,
	read lease: CharacterLease.API,
	read leases: CharacterLeaseStore.API,
	read retirement: Retirement.API,
	read retentionSeconds: number?,
	read ledgerLimit: number?,
	read accountLeaseSeconds: number?,
	read sealed: ((string) -> boolean)?,
}
export type Family<E> = {
	read SCHEMA_VERSION: number,
	read RETENTION_SECONDS: number,
	read LEDGER_LIMIT: number,
	read tombstone: (unknown) -> Tombstone?,
	read emptyLedger: (unknown) -> Ledger?,
	read ledger: (unknown) -> Ledger?,
	read restorable: (Tombstone, unknown) -> boolean,
	read purged: (unknown, unknown) -> (Ledger?, boolean),
	read entombed: (unknown, unknown, unknown) -> (Ledger?, string?),
	read exhumed: (unknown, unknown, unknown) -> (Tombstone?, Ledger?, string?),
	read recently: (unknown, unknown) -> { Recent },
	read witnessFor: (unknown, unknown, unknown) -> (Witness?, string?),
	read viewFor: (unknown, unknown, unknown) -> (Retirement.View?, string?),
	read persistence: (PersistenceDependencies) -> (Persistence?, string?),
	read authority: (AuthorityDependencies<E>) -> (Authority?, string?),
}

local SCHEMA_VERSION = 1
local DAY = 86400
local MAX_REVISION = 1000000000
local MAX_SAFE_INTEGER = 9007199254740991
local FENCE_ATTEMPTS = 3
local DEPENDENCY_FIELDS = { store = true, leaseKeyFor = true, tombstoneKeyFor = true, clock = true }
local AUTHORITY_FIELDS = { repository = true, persistence = true, now = true, identity = true }
local REQUEST_FIELDS = { characterId = true }
local TOMBSTONE_FIELDS = {
	schemaVersion = true,
	userId = true,
	characterId = true,
	deletedAtUnix = true,
	operationId = true,
	fingerprint = true,
	fence = true,
	character = true,
	profile = true,
	receipt = true,
}
local LEDGER_FIELDS = { schemaVersion = true, userId = true, revision = true, tombstones = true }
local PERSISTENCE_METHODS =
	{ "retireCharacter", "restoreCharacter", "entombCharacter", "recentlyDeleted", "tombstoneFor", "exhumeCharacter" }
local REPOSITORY_METHODS = {
	"loadAccount",
	"compareAndSwapAccount",
	"claimName",
	"releaseName",
	"acquireAccountLease",
	"releaseAccountLease",
}

local whole = Shape.whole

local function exact(raw: unknown, fields: { [string]: boolean }): boolean
	return Value.record(raw, fields, true) ~= nil
end

local function plainTable(value: unknown): boolean
	return type(value) == "table" and getmetatable(value) == nil
end

local function moment(value: unknown): boolean
	return type(value) == "number" and whole(value, 0, MAX_SAFE_INTEGER)
end

local function owner(value: unknown): boolean
	return type(value) == "number" and whole(value, 1, MAX_SAFE_INTEGER)
end

local function reasonOf(outcome: unknown, fallback: string): string
	local row = Value.raw(outcome)
	return if row ~= nil and type(row.reason) == "string" then row.reason else fallback
end

local function accepted(outcome: unknown): boolean
	local row = Value.raw(outcome)
	return row ~= nil and row.ok == true
end

local function methods(raw: unknown, names: { string }): boolean
	local row = Value.raw(raw)
	if row == nil then
		return false
	end
	for _, name in names do
		if type(row[name]) ~= "function" then
			return false
		end
	end
	return true
end

local function validRequest(payload: unknown): boolean
	local raw = Value.record(payload, REQUEST_FIELDS, true, true)
	return raw ~= nil and type(raw.characterId) == "string" and #raw.characterId > 0 and #raw.characterId <= 128
end

local function ordered(left: Tombstone, right: Tombstone): boolean
	if left.deletedAtUnix ~= right.deletedAtUnix then
		return left.deletedAtUnix < right.deletedAtUnix
	end
	return left.characterId < right.characterId
end

local function create<E>(config: Config<E>): Family<E>
	local retention = config.retentionSeconds or 90 * DAY
	local limit = config.ledgerLimit or 24
	local leaseSeconds = config.accountLeaseSeconds or 180
	assert(whole(retention, 1, MAX_SAFE_INTEGER), "character-deletion retentionSeconds must be a positive whole number")
	assert(whole(limit, 1, 1024), "character-deletion ledgerLimit must be a whole number from 1 to 1024")
	assert(whole(leaseSeconds, 1, MAX_SAFE_INTEGER), "character-deletion accountLeaseSeconds must be positive")
	local sealed = config.sealed or function(_operationId: string): boolean
		return false
	end
	local aggregate = config.account
	local leaseRecords = config.lease
	local leases = config.leases
	local plan = config.retirement
	local roster = Roster.create(config.policy)
	local records = CreationRecord.create(config.policy)
	local transaction = Deletion.create(config.policy)
	local names = NameRecord.create(config.policy)

	local family = {}

	local function witnessFor(rawAccount: unknown, characterId: unknown, atUnix: unknown): (Witness?, string?)
		local account = aggregate.validateStored(rawAccount)
		if account == nil then
			return nil, "account_invalid"
		end
		local deletion = account.activeDeletion
		if deletion == false or deletion.characterId ~= characterId then
			return nil, "deletion_absent"
		end
		return leaseRecords.witness({
			characterId = deletion.characterId,
			operationId = deletion.operationId,
			fingerprint = deletion.fingerprint,
			fence = deletion.fence,
			atUnix = atUnix,
		})
	end

	local function viewFor(rawAccount: unknown, characterId: unknown, rawLease: unknown): (Retirement.View?, string?)
		local account = aggregate.validateStored(rawAccount)
		if account == nil then
			return nil, "account_invalid"
		end
		if type(characterId) ~= "string" or #characterId == 0 then
			return nil, "identity_invalid"
		end
		local rosterHolds = false
		for _, character in account.roster.characters do
			if character.characterId == characterId then
				rosterHolds = true
				break
			end
		end
		local deletion: Retirement.Deletion | false = false
		local active = account.activeDeletion
		if active ~= false then
			deletion = { characterId = active.characterId, phase = active.phase, fence = active.fence }
		end
		local retirement: Retirement.Retirement | false = false
		if rawLease ~= nil then
			local record = leaseRecords.copy(rawLease)
			if record == nil then
				return nil, "lease_invalid"
			end
			if record.retirement ~= false then
				retirement = {
					operationId = record.retirement.operationId,
					fingerprint = record.retirement.fingerprint,
					fence = record.retirement.fence,
				}
			end
		end
		return plan.view({
			characterId = characterId,
			rosterHolds = rosterHolds,
			deletion = deletion,
			retirement = retirement,
		})
	end

	local function tombstone(raw: unknown): Tombstone?
		local row = Value.record(raw, TOMBSTONE_FIELDS, true)
		if
			row == nil
			or row.schemaVersion ~= SCHEMA_VERSION
			or not owner(row.userId)
			or type(row.characterId) ~= "string"
			or #row.characterId == 0
			or not moment(row.deletedAtUnix)
			or type(row.operationId) ~= "string"
			or #row.operationId == 0
			or type(row.fingerprint) ~= "string"
			or #row.fingerprint == 0
			or not owner(row.fence)
			or not plainTable(row.character)
		then
			return nil
		end
		local userId = row.userId
		local characterId = row.characterId
		local deletedAtUnix = row.deletedAtUnix
		local operationId = row.operationId
		local fingerprint = row.fingerprint
		local fence = row.fence
		if
			type(userId) ~= "number"
			or type(characterId) ~= "string"
			or type(deletedAtUnix) ~= "number"
			or type(operationId) ~= "string"
			or type(fingerprint) ~= "string"
			or type(fence) ~= "number"
		then
			return nil
		end
		local rostered, held = pcall(
			roster.validateStored,
			{ schemaVersion = roster.SCHEMA_VERSION, userId = userId, characters = { row.character } }
		)
		if not rostered then
			return nil
		end
		local character = held.characters[1]
		local profile = records.validateStored(row.profile)
		local receipt = records.validateReceipt(row.receipt)
		if
			character == nil
			or character.characterId ~= characterId
			or profile == nil
			or receipt == nil
			or profile.userId ~= userId
			or profile.characterId ~= characterId
			or not records.receiptMatchesSeed(receipt, profile, true)
		then
			return nil
		end
		local value: Tombstone = {
			schemaVersion = SCHEMA_VERSION,
			userId = userId,
			characterId = characterId,
			deletedAtUnix = deletedAtUnix,
			operationId = operationId,
			fingerprint = fingerprint,
			fence = fence,
			character = Value.freezeDeep(character),
			profile = profile,
			receipt = receipt,
		}
		return table.freeze(value)
	end

	local function emptyLedger(userId: unknown): Ledger?
		if type(userId) ~= "number" or not owner(userId) then
			return nil
		end
		local rows: { Tombstone } = {}
		local value: Ledger =
			{ schemaVersion = SCHEMA_VERSION, userId = userId, revision = 0, tombstones = table.freeze(rows) }
		return table.freeze(value)
	end

	local function ledger(raw: unknown): Ledger?
		local held = Value.record(raw, LEDGER_FIELDS, true)
		if
			held == nil
			or held.schemaVersion ~= SCHEMA_VERSION
			or not owner(held.userId)
			or not whole(held.revision, 0, MAX_REVISION)
			or not plainTable(held.tombstones)
		then
			return nil
		end
		local userId = held.userId
		local revision = held.revision
		local tombstones = Value.raw(held.tombstones)
		if type(userId) ~= "number" or type(revision) ~= "number" or tombstones == nil then
			return nil
		end
		local count = 0
		for key in tombstones do
			if not whole(key, 1, limit) then
				return nil
			end
			count += 1
		end
		local rows: { Tombstone } = {}
		local seen: { [string]: boolean } = {}
		for index = 1, count do
			local row = tombstone(tombstones[index])
			if row == nil or row.userId ~= userId or seen[row.characterId] then
				return nil
			end
			if index > 1 and ordered(row, rows[index - 1]) then
				return nil
			end
			seen[row.characterId] = true
			rows[index] = row
		end
		local value: Ledger =
			{ schemaVersion = SCHEMA_VERSION, userId = userId, revision = revision, tombstones = table.freeze(rows) }
		return table.freeze(value)
	end

	local function rebuilt(current: Ledger, rows: { Tombstone }): Ledger?
		if current.revision >= MAX_REVISION then
			return nil
		end
		table.sort(rows, ordered)
		return ledger({
			schemaVersion = SCHEMA_VERSION,
			userId = current.userId,
			revision = current.revision + 1,
			tombstones = rows,
		})
	end

	local function restorable(row: Tombstone, nowUnix: unknown): boolean
		return type(nowUnix) == "number" and moment(nowUnix) and nowUnix < row.deletedAtUnix + retention
	end

	local function purged(rawLedger: unknown, nowUnix: unknown): (Ledger?, boolean)
		local current = ledger(rawLedger)
		if current == nil or not moment(nowUnix) then
			return nil, false
		end
		local rows = {}
		for _, row in current.tombstones do
			if restorable(row, nowUnix) then
				rows[#rows + 1] = row
			end
		end
		if #rows == #current.tombstones then
			return current, false
		end
		local nextLedger = rebuilt(current, rows)
		if nextLedger == nil then
			return nil, false
		end
		return nextLedger, true
	end

	local function entombed(rawLedger: unknown, rawTombstone: unknown, nowUnix: unknown): (Ledger?, string?)
		local current = purged(rawLedger, nowUnix)
		local row = tombstone(rawTombstone)
		if current == nil then
			return nil, "ledger_invalid"
		end
		if row == nil or row.userId ~= current.userId then
			return nil, "tombstone_invalid"
		end
		local rows = {}
		for _, held in current.tombstones do
			if held.characterId == row.characterId then
				if held.operationId == row.operationId and held.fence == row.fence then
					return current, nil
				end
				return nil, "tombstone_conflict"
			end
			rows[#rows + 1] = held
		end
		table.sort(rows, ordered)
		while #rows >= limit do
			table.remove(rows, 1)
		end
		rows[#rows + 1] = row
		local nextLedger = rebuilt(current, rows)
		if nextLedger == nil then
			return nil, "revision_exhausted"
		end
		return nextLedger, nil
	end

	local function exhumed(rawLedger: unknown, characterId: unknown, nowUnix: unknown): (Tombstone?, Ledger?, string?)
		local current = ledger(rawLedger)
		if current == nil or not moment(nowUnix) then
			return nil, nil, "ledger_invalid"
		end
		if type(characterId) ~= "string" or #characterId == 0 then
			return nil, nil, "identity_invalid"
		end
		local found: Tombstone? = nil
		local rows = {}
		for _, held in current.tombstones do
			if held.characterId == characterId then
				found = held
			else
				rows[#rows + 1] = held
			end
		end
		local settled = purged(current, nowUnix)
		if found == nil then
			return nil, settled, "tombstone_absent"
		end
		if not restorable(found, nowUnix) then
			return nil, settled, "tombstone_expired"
		end
		local nextLedger = rebuilt(current, rows)
		if nextLedger == nil then
			return nil, nil, "revision_exhausted"
		end
		return found, nextLedger, nil
	end

	local function recently(rawLedger: unknown, nowUnix: unknown): { Recent }
		local current = ledger(rawLedger)
		local rows: { Recent } = {}
		if current == nil or type(nowUnix) ~= "number" or not moment(nowUnix) then
			return table.freeze(rows)
		end
		for _, row in current.tombstones do
			if restorable(row, nowUnix) and not sealed(row.operationId) then
				local entry: Recent = {
					characterId = row.characterId,
					displayName = row.character.displayName,
					realmId = row.character.realmId,
					level = row.character.level,
					deletedAtUnix = row.deletedAtUnix,
					restorableUntilUnix = row.deletedAtUnix + retention,
					daysRemaining = math.max(1, math.ceil((row.deletedAtUnix + retention - nowUnix) / DAY)),
				}
				rows[#rows + 1] = table.freeze(entry)
			end
		end
		return table.freeze(rows)
	end

	local function persistence(raw: PersistenceDependencies): (Persistence?, string?)
		if
			not exact(raw, DEPENDENCY_FIELDS)
			or not methods(raw.store, { "read", "update" })
			or type(raw.leaseKeyFor) ~= "function"
			or type(raw.tombstoneKeyFor) ~= "function"
			or type(raw.clock) ~= "function"
		then
			return nil, "dependencies_invalid"
		end
		local store = raw.store
		local leaseKeyFor = raw.leaseKeyFor
		local tombstoneKeyFor = raw.tombstoneKeyFor
		local clock = raw.clock

		local function heldLedger(userId: unknown): (Ledger?, string?, string?)
			if type(userId) ~= "number" or not owner(userId) then
				return nil, nil, "identity_invalid"
			end
			local keyed, key = pcall(tombstoneKeyFor, userId)
			if not keyed or type(key) ~= "string" or #key == 0 then
				return nil, nil, "identity_invalid"
			end
			local outcome = store.read(key)
			if not outcome.ok then
				return nil, nil, outcome.reason
			end
			local current = if outcome.value == nil then emptyLedger(userId) else ledger(outcome.value)
			if current == nil then
				return nil, nil, "ledger_invalid"
			end
			return current, key, nil
		end

		local function writeLedger(key: string, expected: Ledger, desired: Ledger): (Ledger?, string?)
			local written = store.update(key, function(current: unknown): unknown
				local held = if current == nil then emptyLedger(expected.userId) else ledger(current)
				if held == nil or held.revision ~= expected.revision then
					return nil
				end
				return desired
			end)
			if not written.ok then
				return nil, if written.reason == "callback_cancelled" then "ledger_conflict" else written.reason
			end
			local readback = ledger(written.value)
			if readback == nil or readback.revision ~= desired.revision then
				return nil, "ledger_readback_invalid"
			end
			return readback, nil
		end

		local function settledLedger(userId: unknown): (Ledger?, string?, string?)
			local current, key, readReason = heldLedger(userId)
			if current == nil or key == nil then
				return nil, nil, readReason
			end
			local desired, changed = purged(current, clock())
			if desired == nil then
				return nil, nil, "ledger_invalid"
			end
			if not changed then
				return current, key, nil
			end
			local readback, writeReason = writeLedger(key, current, desired)
			if readback == nil then
				return nil, nil, writeReason
			end
			return readback, key, nil
		end

		local function ledgerResult(ok: boolean, reason: string, value: Ledger?): LedgerResult
			return table.freeze({ ok = ok, reason = reason, ledger = value })
		end

		local function tombstoneResult(ok: boolean, reason: string, value: Tombstone?): TombstoneResult
			return table.freeze({ ok = ok, reason = reason, tombstone = value })
		end

		local function entombCharacter(userId: unknown, rawTombstone: unknown): LedgerResult
			local current, key, readReason = heldLedger(userId)
			if current == nil or key == nil then
				return ledgerResult(false, readReason or "ledger_invalid", nil)
			end
			local desired, reason = entombed(current, rawTombstone, clock())
			if desired == nil then
				return ledgerResult(false, reason or "tombstone_invalid", nil)
			end
			if desired.revision == current.revision then
				return ledgerResult(true, "replayed", current)
			end
			local readback, writeReason = writeLedger(key, current, desired)
			if readback == nil then
				return ledgerResult(false, writeReason or "ledger_write_failed", nil)
			end
			return ledgerResult(true, "entombed", readback)
		end

		local function recentlyDeleted(userId: unknown): RecentResult
			local current, _key, reason = settledLedger(userId)
			if current == nil then
				return table.freeze({ ok = false, reason = reason or "ledger_invalid", entries = nil })
			end
			return table.freeze({ ok = true, reason = "listed", entries = recently(current, clock()) })
		end

		local function tombstoneFor(userId: unknown, characterId: unknown): TombstoneResult
			local current, key, readReason = heldLedger(userId)
			if current == nil or key == nil then
				return tombstoneResult(false, readReason or "ledger_invalid", nil)
			end
			if type(characterId) ~= "string" or #characterId == 0 then
				return tombstoneResult(false, "identity_invalid", nil)
			end
			local now = clock()
			local found: Tombstone? = nil
			for _, held in current.tombstones do
				if held.characterId == characterId then
					found = held
					break
				end
			end
			local desired, changed = purged(current, now)
			if desired == nil then
				return tombstoneResult(false, "ledger_invalid", nil)
			end
			if changed then
				local readback, writeReason = writeLedger(key, current, desired)
				if readback == nil then
					return tombstoneResult(false, writeReason or "ledger_write_failed", nil)
				end
			end
			if found == nil then
				return tombstoneResult(false, "tombstone_absent", nil)
			end
			if not restorable(found, now) then
				return tombstoneResult(false, "tombstone_expired", nil)
			end
			return tombstoneResult(true, "held", found)
		end

		local function exhumeCharacter(userId: unknown, characterId: unknown): TombstoneResult
			local current, key, reason = settledLedger(userId)
			if current == nil or key == nil then
				return tombstoneResult(false, reason or "ledger_invalid", nil)
			end
			local found, desired, exhumeReason = exhumed(current, characterId, clock())
			if found == nil or desired == nil then
				return tombstoneResult(false, exhumeReason or "tombstone_invalid", nil)
			end
			local readback, writeReason = writeLedger(key, current, desired)
			if readback == nil then
				return tombstoneResult(false, writeReason or "ledger_write_failed", nil)
			end
			return tombstoneResult(true, "exhumed", found)
		end

		local function retireCharacter(witness: unknown): CharacterLeaseStore.Outcome
			return leases.retire(store, leaseKeyFor, witness)
		end

		local function restoreCharacter(witness: unknown): CharacterLeaseStore.Outcome
			return leases.restore(store, leaseKeyFor, witness)
		end

		local function reconciled(ok: boolean, action: string, reason: string, lease: unknown): Reconciled
			return table.freeze({ ok = ok, action = action, reason = reason, lease = lease })
		end

		local function reconcile(rawAccount: unknown, characterId: unknown): Reconciled
			if type(characterId) ~= "string" then
				return reconciled(false, "none", "identity_invalid", nil)
			end
			local keyed, key = pcall(leaseKeyFor, characterId)
			if not keyed or type(key) ~= "string" then
				return reconciled(false, "none", "identity_invalid", nil)
			end
			local read = store.read(key)
			if not read.ok then
				return reconciled(false, "none", read.reason, nil)
			end
			local stored = read.value
			local view, viewReason = viewFor(rawAccount, characterId, stored)
			if view == nil then
				return reconciled(false, "none", viewReason or "persistence_refused", nil)
			end
			local decided = plan.decide(view)
			if decided.action == "invalid" then
				return reconciled(false, "none", decided.reason, nil)
			end
			if decided.action == "settled" or decided.action == "orphan" then
				return reconciled(true, decided.action, decided.reason, stored)
			end
			local now = clock()
			local witness: Witness? = nil
			local witnessReason: string? = nil
			local deletion = view.deletion
			local retirement = view.retirement
			if deletion ~= false and deletion.characterId == characterId then
				witness, witnessReason = witnessFor(rawAccount, characterId, now)
			elseif retirement ~= false then
				witness, witnessReason = leaseRecords.witness({
					characterId = characterId,
					operationId = retirement.operationId,
					fingerprint = retirement.fingerprint,
					fence = retirement.fence,
					atUnix = now,
				})
			end
			if witness == nil then
				return reconciled(false, "none", witnessReason or "witness_invalid", nil)
			end
			local applied = if decided.action == "retire" then retireCharacter(witness) else restoreCharacter(witness)
			if not applied.ok then
				return reconciled(false, "none", applied.reason, nil)
			end
			return reconciled(true, decided.action, decided.reason, applied.value)
		end

		local service: Persistence = {
			retireCharacter = retireCharacter,
			restoreCharacter = restoreCharacter,
			reconcile = reconcile,
			entombCharacter = entombCharacter,
			recentlyDeleted = recentlyDeleted,
			tombstoneFor = tombstoneFor,
			exhumeCharacter = exhumeCharacter,
		}
		return table.freeze(service), nil
	end

	local function authority(raw: AuthorityDependencies<E>): (Authority?, string?)
		if
			not exact(raw, AUTHORITY_FIELDS)
			or not methods(raw.repository, REPOSITORY_METHODS)
			or not methods(raw.persistence, PERSISTENCE_METHODS)
			or type(raw.now) ~= "function"
			or type(raw.identity) ~= "function"
		then
			return nil, "dependencies_invalid"
		end
		local repo = raw.repository
		local keeper = raw.persistence
		local now = raw.now
		local identity = raw.identity
		local owed: { [number]: { [string]: Debt } } = {}

		local function refused(reason: string?): SubmitResult
			local value: SubmitRefused = { ok = false, error = reason or "authority_refused", deletion = nil }
			return table.freeze(value)
		end

		local function restoreRefused(reason: string?): RestoreResult
			local value: RestoreRefused = { ok = false, error = reason or "authority_refused", restoration = nil }
			return table.freeze(value)
		end

		local function listRefused(reason: string): ListResult
			local value: ListRefused = { ok = false, error = reason, entries = nil }
			return table.freeze(value)
		end

		local function loadedAccount(userId: number): (Account.Account<E>?, string?)
			local loaded = repo.loadAccount(userId)
			if type(loaded) ~= "table" or not loaded.ok then
				return nil, reasonOf(loaded, "account_readback_invalid")
			end
			local account = aggregate.validateStored(loaded.value)
			if account == nil or account.userId ~= userId then
				return nil, "account_readback_invalid"
			end
			return account, nil
		end

		local function swapped(current: Account.Account<E>, desired: Account.Account<E>): (Account.Account<E>?, string?)
			local saved = repo.compareAndSwapAccount(current, desired)
			if type(saved) ~= "table" or not saved.ok then
				return nil, reasonOf(saved, "account_conflict")
			end
			local readback = aggregate.validateStored(saved.value)
			if readback == nil or not aggregate.equalStored(readback, desired) then
				return nil, "account_readback_invalid"
			end
			return readback, nil
		end

		local function acquired(userId: number, operationId: string): (Lease?, string?)
			local at = now()
			return AccountLease.held(
				repo.acquireAccountLease(userId, operationId, operationId, at, leaseSeconds),
				userId,
				operationId,
				at
			)
		end

		local function appended(current: Account.Account<E>, tomb: Tombstone): (Account.Account<E>?, string?)
			if current.revision >= aggregate.MAX_REVISION then
				return nil, "revision_exhausted"
			end
			local candidate = Value.raw(current)
			if candidate == nil then
				return nil, "roster_conflict"
			end
			local fields = table.clone(candidate)
			local characters = table.clone(current.roster.characters)
			local profiles = table.clone(current.profiles)
			local receipts = table.clone(current.receipts)
			characters[#characters + 1] = tomb.character
			profiles[#profiles + 1] = tomb.profile
			receipts[#receipts + 1] = tomb.receipt
			fields.schemaVersion = aggregate.SCHEMA_VERSION
			fields.revision = current.revision + 1
			fields.roster = { schemaVersion = roster.SCHEMA_VERSION, userId = current.userId, characters = characters }
			fields.profiles = profiles
			fields.receipts = receipts
			fields.pendingProfile = false
			fields.activeCreation = false
			fields.activeDeletion = false
			local value = aggregate.validate(fields)
			if value == nil then
				return nil, "roster_conflict"
			end
			return value, nil
		end

		local function rostered(account: Account.Account<E>, characterId: string): boolean
			for _, character in account.roster.characters do
				if character.characterId == characterId then
					return true
				end
			end
			return false
		end

		local function fenced(current: Account.Account<E>): (boolean, string?)
			local candidate = Value.raw(current)
			if candidate == nil or current.revision >= aggregate.MAX_REVISION then
				return false, "revision_exhausted"
			end
			local fields = table.clone(candidate)
			fields.revision = current.revision + 1
			local desired = aggregate.validateStored(fields)
			if desired == nil then
				return false, "account_readback_invalid"
			end
			local readback, saveReason = swapped(current, desired)
			return readback ~= nil, saveReason
		end

		local function incur(userId: number, debt: Debt)
			local debts = owed[userId] or {}
			debts[debt.operationId] = debt
			owed[userId] = debts
		end

		local function forgive(userId: number, debt: Debt)
			local debts = owed[userId]
			if debts == nil then
				return
			end
			debts[debt.operationId] = nil
			if next(debts) == nil then
				owed[userId] = nil
			end
		end

		local function withdrawn(userId: number, debt: Debt): boolean
			for _ = 1, FENCE_ATTEMPTS do
				local account = loadedAccount(userId)
				if account == nil then
					return false
				end
				if rostered(account, debt.characterId) then
					return true
				end
				if debt.uncertain then
					local landed, fenceReason = fenced(account)
					if not landed and fenceReason ~= "account_conflict" then
						return false
					end
					debt.uncertain = not landed
				end
				if not debt.uncertain then
					local released = repo.releaseName(debt.displayName, userId, debt.characterId)
					if type(released) ~= "table" or not released.ok then
						return reasonOf(released, "name_readback_invalid") == "name_not_owned"
					end
					local readback = names.validate(released.value)
					return readback ~= nil and readback.claim == false
				end
			end
			return false
		end

		local function repay(userId: number, debt: Debt): boolean
			local live = acquired(userId, debt.operationId)
			if live == nil then
				return false
			end
			local ran, settled = pcall(withdrawn, userId, debt)
			local repaid = ran and settled
			if repaid then
				forgive(userId, debt)
			end
			repo.releaseAccountLease(userId, debt.operationId, debt.operationId, live.revision, live.fence)
			return repaid
		end

		local function repayAll(userId: number): boolean
			local clear = true
			for _, debt in table.clone(owed[userId] or {}) do
				if not debt.active then
					debt.active = true
					local ran, repaid = pcall(repay, userId, debt)
					debt.active = false
					clear = clear and ran and repaid
				end
			end
			return clear
		end

		local function submitUnsafe(userId: unknown, request: unknown): SubmitResult
			if type(userId) ~= "number" or not owner(userId) then
				return refused("identity_invalid")
			end
			local fields = Value.raw(request)
			if fields == nil or not validRequest(request) then
				return refused("invalid_request")
			end
			repayAll(userId)
			local loadedState, loadReason = loadedAccount(userId)
			if loadedState == nil then
				return refused(loadReason)
			end
			local account: Account.Account<E> = loadedState
			local pending = account.activeDeletion
			local state: DeletionState
			if pending == false then
				if account.activeCreation ~= false then
					return refused("creation_in_progress")
				end
				local row: Character? = nil
				for _, character in account.roster.characters do
					if character.characterId == fields.characterId then
						row = character
						break
					end
				end
				if row == nil then
					return refused("character_absent")
				end
				local operationId = identity()
				if type(operationId) ~= "string" then
					return refused("identity_generation_failed")
				end
				local leased, leaseReason = acquired(userId, operationId)
				if leased == nil then
					return refused(leaseReason)
				end
				local prepared = transaction.prepare(nil, {
					userId = userId,
					operationId = operationId,
					characterId = row.characterId,
					displayName = row.displayName,
					requestedAtUnix = now(),
					fence = leased.fence,
					leaseRevision = leased.revision,
				})
				if not prepared.ok then
					return refused(prepared.reason)
				end
				local desired, reason = aggregate.transitionDeletion(account, prepared.state)
				if desired == nil then
					return refused(reason)
				end
				local readback, saveReason = swapped(account, desired)
				if readback == nil then
					return refused(saveReason)
				end
				account, state = readback, prepared.state
			else
				local validated = transaction.validate(pending)
				if validated == nil then
					return refused("account_readback_invalid")
				end
				if validated.characterId ~= fields.characterId then
					return refused("deletion_in_progress")
				end
				state = validated
			end

			local function persist(nextState: DeletionState): (boolean, string?)
				local desired, transitionReason = aggregate.transitionDeletion(account, nextState)
				if desired == nil then
					return false, transitionReason or "account_transition_invalid"
				end
				local readback, saveReason = swapped(account, desired)
				if readback == nil then
					return false, saveReason
				end
				account, state = readback, nextState
				return true, nil
			end

			local function clearTerminal(): boolean
				local desired = aggregate.clearDeletionTerminal(account)
				if desired == nil then
					return false
				end
				local readback = swapped(account, desired)
				if readback == nil then
					return false
				end
				account = readback
				return true
			end

			local function releaseLease(): (boolean, string?)
				return AccountLease.cleared(
					repo.releaseAccountLease(
						userId,
						state.operationId,
						state.operationId,
						state.leaseRevision,
						state.fence
					),
					userId,
					state.leaseRevision,
					state.fence
				)
			end

			local function ensureLease(): string?
				local live, leaseReason = acquired(userId, state.operationId)
				if live == nil then
					return leaseReason
				end
				if live.fence == state.fence and live.revision == state.leaseRevision then
					return nil
				end
				if live.fence <= state.fence or live.revision <= state.leaseRevision then
					return "lease_readback_invalid"
				end
				local taken = transaction.takeover(state, {
					expectedRevision = state.revision,
					expectedFence = state.fence,
					fence = live.fence,
					leaseRevision = live.revision,
					readback = {
						operationId = state.operationId,
						fingerprint = state.fingerprint,
						characterId = state.characterId,
						revision = state.revision + 1,
						fence = live.fence,
						leaseRevision = live.revision,
						acquired = true,
					},
				})
				if not taken.ok then
					return taken.reason or "lease_takeover_failed"
				end
				if not persist(taken.state) then
					return "lease_takeover_failed"
				end
				return nil
			end

			local function witness(): unknown
				return {
					characterId = state.characterId,
					operationId = state.operationId,
					fingerprint = state.fingerprint,
					fence = state.fence,
					atUnix = now(),
				}
			end

			local function entomb(): (boolean, string?)
				local index: number? = nil
				for position, character in account.roster.characters do
					if character.characterId == state.characterId then
						index = position
						break
					end
				end
				if index == nil then
					return false, "character_absent"
				end
				local written = keeper.entombCharacter(userId, {
					schemaVersion = SCHEMA_VERSION,
					userId = userId,
					characterId = state.characterId,
					deletedAtUnix = now(),
					operationId = state.operationId,
					fingerprint = state.fingerprint,
					fence = state.fence,
					character = account.roster.characters[index],
					profile = account.profiles[index],
					receipt = account.receipts[index],
				})
				if not accepted(written) then
					return false, reasonOf(written, "tombstone_write_failed")
				end
				return true, nil
			end

			local function disinter(): (boolean, string?)
				local lifted = keeper.exhumeCharacter(userId, state.characterId)
				if accepted(lifted) then
					return true, nil
				end
				local reason = reasonOf(lifted, "tombstone_write_failed")
				return reason == "tombstone_absent", reason
			end

			local function retireRow(): (boolean, string?)
				local applied = keeper.retireCharacter(witness())
				if not accepted(applied) then
					return false, reasonOf(applied, "persistence_retire_failed")
				end
				return true, nil
			end

			local function restoreRow(): (boolean, string?)
				local applied = keeper.restoreCharacter(witness())
				if not accepted(applied) then
					return false, reasonOf(applied, "persistence_restore_failed")
				end
				return true, nil
			end

			local function unwind(reason: string?): SubmitResult
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local restored, restoreReason = restoreRow()
				if not restored then
					return refused(restoreReason)
				end
				local lifted, liftReason = disinter()
				if not lifted then
					return refused(liftReason)
				end
				local released, releaseReason = releaseLease()
				if not released then
					return refused(releaseReason)
				end
				if not clearTerminal() then
					return refused("account_conflict")
				end
				return refused(reason)
			end

			local function rollback(reason: string?): SubmitResult
				if state.phase ~= "prepared" and state.phase ~= "rolling_back" then
					return refused(reason)
				end
				if state.phase ~= "rolling_back" then
					local leaseReason = ensureLease()
					if leaseReason ~= nil then
						return refused(leaseReason)
					end
					local requested = transaction.requestRollback(state, {
						expectedRevision = state.revision,
						expectedFence = state.fence,
						readback = {
							operationId = state.operationId,
							fingerprint = state.fingerprint,
							characterId = state.characterId,
							revision = state.revision,
							fence = state.fence,
							acknowledged = true,
						},
					})
					if not requested.ok or not persist(requested.state) then
						return refused(reason)
					end
				end
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local observed = transaction.observeRollback(state, {
					expectedRevision = state.revision,
					expectedFence = state.fence,
					readback = {
						operationId = state.operationId,
						fingerprint = state.fingerprint,
						characterId = state.characterId,
						revision = state.revision,
						fence = state.fence,
						aborted = true,
					},
				})
				if not observed.ok or not persist(observed.state) then
					return refused(reason)
				end
				return unwind(reason)
			end

			if state.phase == "prepared" then
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local entombedOk, entombReason = entomb()
				if not entombedOk then
					return rollback(entombReason)
				end
				local retired, retireReason = retireRow()
				if not retired then
					return rollback(retireReason)
				end
				local removedOk, removedRoster = pcall(roster.removeStored, account.roster, state.characterId)
				if not removedOk then
					return rollback("character_absent")
				end
				local observed = transaction.observeRoster(state, {
					expectedRevision = state.revision,
					expectedFence = state.fence,
					base = account.roster,
					readback = removedRoster,
				})
				if not observed.ok then
					return rollback(observed.reason or "account_conflict")
				end
				local persisted, persistReason = persist(observed.state)
				if not persisted then
					return rollback(persistReason or "account_conflict")
				end
			end
			if state.phase == "rolling_back" then
				return rollback("deletion_aborted")
			end
			if state.phase == "aborted" then
				return unwind("deletion_aborted")
			end
			if state.phase == "roster_removed" then
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local released = repo.releaseName(state.displayName, userId, state.characterId)
				if type(released) ~= "table" or not released.ok then
					return refused(reasonOf(released, "name_readback_invalid"))
				end
				local readback = names.validate(released.value)
				if readback == nil or readback.claim ~= false then
					return refused("name_readback_invalid")
				end
				leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local observed = transaction.observeNameRelease(state, {
					expectedRevision = state.revision,
					expectedFence = state.fence,
					readbackReceived = true,
					readback = nil,
				})
				if not observed.ok then
					return refused(observed.reason or "account_conflict")
				end
				local persisted, persistReason = persist(observed.state)
				if not persisted then
					return refused(persistReason or "account_conflict")
				end
			end
			if state.phase == "name_released" then
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local released, releaseReason = releaseLease()
				if not released then
					return refused(releaseReason)
				end
				local observed = transaction.observeLeaseRelease(state, {
					expectedRevision = state.revision,
					expectedFence = state.fence,
					readback = {
						operationId = state.operationId,
						fingerprint = state.fingerprint,
						characterId = state.characterId,
						revision = state.revision,
						fence = state.fence,
						released = true,
					},
				})
				if not observed.ok then
					return refused(observed.reason or "account_conflict")
				end
				local persisted, persistReason = persist(observed.state)
				if not persisted then
					return refused(persistReason or "account_conflict")
				end
			end
			if state.phase == "lease_released" then
				local completed = state
				if not clearTerminal() then
					return refused("account_conflict")
				end
				local deleted: Deleted =
					{ deleted = true, characterId = completed.characterId, name = completed.displayName }
				local value: SubmitAccepted = { ok = true, error = nil, deletion = table.freeze(deleted) }
				return table.freeze(value)
			end
			return refused("deletion_incomplete")
		end

		local function restoreUnsafe(userId: unknown, request: unknown): RestoreResult
			if type(userId) ~= "number" or not owner(userId) then
				return restoreRefused("identity_invalid")
			end
			local fields = Value.raw(request)
			if fields == nil or not validRequest(request) then
				return restoreRefused("invalid_request")
			end
			if not repayAll(userId) then
				return restoreRefused("name_release_pending")
			end
			local account, loadReason = loadedAccount(userId)
			if account == nil then
				return restoreRefused(loadReason)
			end
			if account.activeCreation ~= false then
				return restoreRefused("creation_in_progress")
			end
			if account.activeDeletion ~= false then
				return restoreRefused("deletion_in_progress")
			end
			local held = keeper.tombstoneFor(userId, fields.characterId)
			local tomb = if accepted(held) then held.tombstone else nil
			if tomb == nil then
				return restoreRefused(reasonOf(held, "tombstone_absent"))
			end
			if sealed(tomb.operationId) then
				return restoreRefused("tombstone_sealed")
			end
			local desired: Account.Account<E>? = nil
			if not rostered(account, tomb.characterId) then
				local candidate, appendReason = appended(account, tomb)
				if candidate == nil then
					return restoreRefused(appendReason)
				end
				desired = candidate
			end
			local operationId = identity()
			if type(operationId) ~= "string" then
				return restoreRefused("identity_generation_failed")
			end
			local leased, leaseReason = acquired(userId, operationId)
			if leased == nil then
				return restoreRefused(leaseReason)
			end
			local function settle(reason: string?): RestoreResult
				local released, releaseReason = AccountLease.cleared(
					repo.releaseAccountLease(userId, operationId, operationId, leased.revision, leased.fence),
					userId,
					leased.revision,
					leased.fence
				)
				if reason ~= nil then
					return restoreRefused(reason)
				end
				if not released then
					return restoreRefused(releaseReason)
				end
				local restored: Restored =
					{ restored = true, characterId = tomb.characterId, name = tomb.character.displayName }
				local value: RestoreAccepted = { ok = true, error = nil, restoration = table.freeze(restored) }
				return table.freeze(value)
			end
			local debt: Debt = {
				operationId = operationId,
				characterId = tomb.characterId,
				displayName = tomb.character.displayName,
				active = true,
				uncertain = false,
			}
			incur(userId, debt)
			local function reclaim(): string?
				local claimed = repo.claimName({
					displayName = tomb.character.displayName,
					userId = userId,
					characterId = tomb.characterId,
					claimedAtUnix = now(),
					schemaVersion = 1,
				})
				if type(claimed) ~= "table" or not claimed.ok then
					return reasonOf(claimed, "name_readback_invalid")
				end
				local named = names.validate(claimed.value)
				local claim = if named == nil then false else named.claim
				if type(claim) ~= "table" or claim.userId ~= userId or claim.characterId ~= tomb.characterId then
					return "name_readback_invalid"
				end
				local lease = keeper.restoreCharacter({
					characterId = tomb.characterId,
					operationId = tomb.operationId,
					fingerprint = tomb.fingerprint,
					fence = tomb.fence,
					atUnix = now(),
				})
				if not accepted(lease) then
					return reasonOf(lease, "persistence_restore_failed")
				end
				if desired ~= nil then
					debt.uncertain = true
					local readback, saveReason = swapped(account, desired)
					if readback == nil then
						debt.uncertain = saveReason ~= "account_conflict"
						return saveReason or "account_conflict"
					end
				end
				return nil
			end
			local ran, reason = pcall(reclaim)
			debt.active = false
			if not ran or (reason ~= nil and reason ~= "name_taken") then
				repayAll(userId)
				return restoreRefused(if ran then reason else "authority_callback_failed")
			end
			forgive(userId, debt)
			if reason ~= nil then
				return settle(reason)
			end
			local lifted = keeper.exhumeCharacter(userId, tomb.characterId)
			if not accepted(lifted) then
				local liftReason = reasonOf(lifted, "tombstone_write_failed")
				if liftReason ~= "tombstone_absent" then
					return settle(liftReason)
				end
			end
			return settle(nil)
		end

		local function listUnsafe(userId: unknown): ListResult
			if type(userId) ~= "number" or not owner(userId) then
				return listRefused("identity_invalid")
			end
			repayAll(userId)
			local listed = keeper.recentlyDeleted(userId)
			local entries = if accepted(listed) then listed.entries else nil
			if entries == nil then
				return listRefused(reasonOf(listed, "ledger_read_failed"))
			end
			local value: ListAccepted = { ok = true, error = nil, entries = entries }
			return table.freeze(value)
		end

		local function submit(userId: unknown, request: unknown): SubmitResult
			local ok, value = pcall(submitUnsafe, userId, request)
			return if ok then value else refused("authority_callback_failed")
		end

		local function restore(userId: unknown, request: unknown): RestoreResult
			local ok, value = pcall(restoreUnsafe, userId, request)
			return if ok then value else restoreRefused("authority_callback_failed")
		end

		local function recentlyDeleted(userId: unknown): ListResult
			local ok, value = pcall(listUnsafe, userId)
			return if ok then value else listRefused("authority_callback_failed")
		end

		local service: Authority = { submit = submit, restore = restore, recentlyDeleted = recentlyDeleted }
		return table.freeze(service), nil
	end

	family.SCHEMA_VERSION = SCHEMA_VERSION
	family.RETENTION_SECONDS = retention
	family.LEDGER_LIMIT = limit
	family.tombstone = tombstone
	family.emptyLedger = emptyLedger
	family.ledger = ledger
	family.restorable = restorable
	family.purged = purged
	family.entombed = entombed
	family.exhumed = exhumed
	family.recently = recently
	family.witnessFor = witnessFor
	family.viewFor = viewFor
	family.persistence = persistence
	family.authority = authority
	local api: Family<E> = family
	return table.freeze(api)
end

export type API = { read create: typeof(create) }
local api: API = { create = create }
return table.freeze(api)
