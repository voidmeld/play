--!strict

local Account = require("../core/identity/account")
local AccountLease = require("../core/identity/account-lease")
local CharacterLease = require("../core/identity/character-lease")
local CharacterLeaseStore = require("../core/identity/character-lease-store")
local CreationRecord = require("../core/identity/creation-record")
local Deletion = require("../core/identity/deletion")
local Fields = require("../core/internal/fields")
local NameRecord = require("../core/identity/name-record")
local Ops = require("./internal/account-ops")
local Policy = require("../core/identity/policy")
local Read = require("../core/internal/read")
local Result = require("../kernel/result")
local Retirement = require("../core/identity/retirement")
local Roster = require("../core/identity/roster")
local Store = require("../kernel/store")
local Transition = require("../core/internal/transition")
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

type Held = { read ledger: Ledger, read key: string }

local SCHEMA_VERSION = 1
local DAY = 86400
local MAX_REVISION = 1000000000
local MAX_SAFE_INTEGER = 9007199254740991
local FENCE_ATTEMPTS = 3
local DEPENDENCY_FIELDS = Fields.set("store", "leaseKeyFor", "tombstoneKeyFor", "clock")
local AUTHORITY_FIELDS = Fields.set("repository", "persistence", "now", "identity")
local REQUEST_FIELDS = Fields.set("characterId")
local OPEN_PHASES = Fields.set("prepared")
local TOMBSTONE_FIELDS = Fields.set(
	"schemaVersion",
	"userId",
	"characterId",
	"deletedAtUnix",
	"operationId",
	"fingerprint",
	"fence",
	"character",
	"profile",
	"receipt"
)
local LEDGER_FIELDS = Fields.set("schemaVersion", "userId", "revision", "tombstones")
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

local need = Read.need

local function moment(value: unknown): number?
	return Value.whole(value, 0, MAX_SAFE_INTEGER)
end

local function filled(value: unknown): string?
	return Value.opaque(value, math.huge)
end

local function requested(payload: unknown): string?
	local raw = Value.record(payload, REQUEST_FIELDS, true)
	return if raw == nil then nil else Value.opaque(raw.characterId, 128)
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
	assert(Ops.owner(retention) ~= nil, "character-deletion retentionSeconds must be a positive whole number")
	assert(Value.whole(limit, 1, 1024) ~= nil, "character-deletion ledgerLimit must be a whole number from 1 to 1024")
	assert(Ops.owner(leaseSeconds) ~= nil, "character-deletion accountLeaseSeconds must be positive")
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
		if filled(characterId) == nil then
			return nil, "identity_invalid"
		end
		local active = account.activeDeletion
		local retirement: Retirement.Retirement | false = false
		if rawLease ~= nil then
			local record = leaseRecords.copy(rawLease)
			if record == nil then
				return nil, "lease_invalid"
			end
			local held = record.retirement
			if held ~= false then
				retirement = { operationId = held.operationId, fingerprint = held.fingerprint, fence = held.fence }
			end
		end
		return plan.view({
			characterId = characterId,
			rosterHolds = Ops.indexOf(account.roster.characters, characterId) ~= nil,
			deletion = if active == false
				then false
				else { characterId = active.characterId, phase = active.phase, fence = active.fence },
			retirement = retirement,
		})
	end

	local function tombstone(raw: unknown): Tombstone?
		return Read.from(Value.record(raw, TOMBSTONE_FIELDS, true), function(row): Tombstone
			Read.check(
				row.schemaVersion == SCHEMA_VERSION
					and type(row.character) == "table"
					and not Value.hasMetatable(row.character)
			)
			local userId, characterId = need(Ops.owner(row.userId)), need(filled(row.characterId))
			local deletedAtUnix, fence = need(moment(row.deletedAtUnix)), need(Ops.owner(row.fence))
			local operationId, fingerprint = need(filled(row.operationId)), need(filled(row.fingerprint))
			local rostered, held = pcall(
				roster.validateStored,
				{ schemaVersion = roster.SCHEMA_VERSION, userId = userId, characters = { row.character } }
			)
			Read.check(rostered)
			local character: Character = need(held.characters[1])
			local profile = need(records.validateStored(row.profile))
			local receipt = need(records.validateReceipt(row.receipt))
			Read.check(
				character.characterId == characterId
					and profile.userId == userId
					and profile.characterId == characterId
					and records.receiptMatchesSeed(receipt, profile, true)
			)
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
		end)
	end

	local function sealedLedger(userId: number, revision: number, rows: { Tombstone }): Ledger
		local value: Ledger =
			{ schemaVersion = SCHEMA_VERSION, userId = userId, revision = revision, tombstones = table.freeze(rows) }
		return table.freeze(value)
	end

	local function emptyLedger(userId: unknown): Ledger?
		local owner = Ops.owner(userId)
		return if owner == nil then nil else sealedLedger(owner, 0, {})
	end

	local function ledger(raw: unknown): Ledger?
		return Read.from(Value.record(raw, LEDGER_FIELDS, true), function(held): Ledger
			Read.check(held.schemaVersion == SCHEMA_VERSION)
			local userId, revision = need(Ops.owner(held.userId)), need(Value.whole(held.revision, 0, MAX_REVISION))
			local rows = need(Read.uniqueArrayOf(held.tombstones, limit, tombstone, function(row: Tombstone): unknown
				return row.characterId
			end))
			for index, row in rows do
				Read.check(row.userId == userId and (index == 1 or not ordered(row, rows[index - 1])))
			end
			return sealedLedger(userId, revision, rows)
		end)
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
		local now = moment(nowUnix)
		return now ~= nil and now < row.deletedAtUnix + retention
	end

	local function purged(rawLedger: unknown, nowUnix: unknown): (Ledger?, boolean)
		local current = ledger(rawLedger)
		if current == nil or moment(nowUnix) == nil then
			return nil, false
		end
		local rows: { Tombstone } = {}
		for _, row in current.tombstones do
			if restorable(row, nowUnix) then
				table.insert(rows, row)
			end
		end
		if #rows == #current.tombstones then
			return current, false
		end
		local nextLedger = rebuilt(current, rows)
		return nextLedger, nextLedger ~= nil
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
		local index = Ops.indexOf(current.tombstones, row.characterId)
		if index ~= nil then
			local held = current.tombstones[index]
			if held.operationId == row.operationId and held.fence == row.fence then
				return current, nil
			end
			return nil, "tombstone_conflict"
		end
		local rows = table.clone(current.tombstones)
		while #rows >= limit do
			table.remove(rows, 1)
		end
		table.insert(rows, row)
		local nextLedger = rebuilt(current, rows)
		return nextLedger, if nextLedger == nil then "revision_exhausted" else nil
	end

	local function exhumed(rawLedger: unknown, characterId: unknown, nowUnix: unknown): (Tombstone?, Ledger?, string?)
		local current = ledger(rawLedger)
		if current == nil or moment(nowUnix) == nil then
			return nil, nil, "ledger_invalid"
		end
		if filled(characterId) == nil then
			return nil, nil, "identity_invalid"
		end
		local index = Ops.indexOf(current.tombstones, characterId)
		local found = if index == nil then nil else current.tombstones[index]
		if index == nil or found == nil or not restorable(found, nowUnix) then
			return nil, (purged(current, nowUnix)), if found == nil then "tombstone_absent" else "tombstone_expired"
		end
		local rows = table.clone(current.tombstones)
		table.remove(rows, index)
		local nextLedger = rebuilt(current, rows)
		if nextLedger == nil then
			return nil, nil, "revision_exhausted"
		end
		return found, nextLedger, nil
	end

	local function recently(rawLedger: unknown, nowUnix: unknown): { Recent }
		local current, now = ledger(rawLedger), moment(nowUnix)
		local rows: { Recent } = {}
		if current == nil or now == nil then
			return table.freeze(rows)
		end
		for _, row in current.tombstones do
			if restorable(row, now) and not sealed(row.operationId) then
				local untilUnix = row.deletedAtUnix + retention
				local entry: Recent = {
					characterId = row.characterId,
					displayName = row.character.displayName,
					realmId = row.character.realmId,
					level = row.character.level,
					deletedAtUnix = row.deletedAtUnix,
					restorableUntilUnix = untilUnix,
					daysRemaining = math.max(1, math.ceil((untilUnix - now) / DAY)),
				}
				table.insert(rows, table.freeze(entry))
			end
		end
		return table.freeze(rows)
	end

	local function persistence(raw: PersistenceDependencies): (Persistence?, string?)
		if
			Value.record(raw, DEPENDENCY_FIELDS, true) == nil
			or not Ops.methods(raw.store, { "read", "update" })
			or type(raw.leaseKeyFor) ~= "function"
			or type(raw.tombstoneKeyFor) ~= "function"
			or type(raw.clock) ~= "function"
		then
			return nil, "dependencies_invalid"
		end
		local store, leaseKeyFor, tombstoneKeyFor, clock = raw.store, raw.leaseKeyFor, raw.tombstoneKeyFor, raw.clock

		local function heldLedger(userId: unknown): (Held?, string?)
			local key = Ops.keyed(tombstoneKeyFor, Ops.owner(userId))
			if key == nil then
				return nil, "identity_invalid"
			end
			local outcome = store.read(key)
			if not outcome.ok then
				return nil, outcome.reason
			end
			local current = if outcome.value == nil then emptyLedger(userId) else ledger(outcome.value)
			if current == nil then
				return nil, "ledger_invalid"
			end
			return { ledger = current, key = key }, nil
		end

		local function writeLedger(held: Held, desired: Ledger, fallback: string): (Ledger?, string?)
			local expected = held.ledger
			local written = store.update(held.key, function(current: unknown): unknown
				local stored = if current == nil then emptyLedger(expected.userId) else ledger(current)
				return if stored == nil or stored.revision ~= expected.revision then nil else desired
			end)
			if not written.ok then
				return nil,
					if written.reason == "callback_cancelled" then "ledger_conflict" else written.reason or fallback
			end
			local readback = ledger(written.value)
			if readback == nil or readback.revision ~= desired.revision then
				return nil, "ledger_readback_invalid"
			end
			return readback, nil
		end

		local function settledLedger(userId: unknown): (Held?, string?)
			local held, readReason = heldLedger(userId)
			if held == nil then
				return nil, readReason
			end
			local desired, changed = purged(held.ledger, clock())
			if desired == nil then
				return nil, "ledger_invalid"
			end
			if not changed then
				return held, nil
			end
			local readback, writeReason = writeLedger(held, desired, "ledger_invalid")
			if readback == nil then
				return nil, writeReason
			end
			return { ledger = readback, key = held.key }, nil
		end

		local function entombCharacter(userId: unknown, rawTombstone: unknown): LedgerResult
			return Ops.attempt(
				function(reason: string?): LedgerResult
					return table.freeze({ ok = false, reason = reason or "ledger_invalid", ledger = nil })
				end,
				nil,
				function(need: Ops.Need): LedgerResult
					local held = need(heldLedger(userId))
					local desired = need(entombed(held.ledger, rawTombstone, clock()))
					if desired.revision == held.ledger.revision then
						return table.freeze({ ok = true, reason = "replayed", ledger = held.ledger })
					end
					local readback = need(writeLedger(held, desired, "ledger_write_failed"))
					return table.freeze({ ok = true, reason = "entombed", ledger = readback })
				end
			)
		end

		local function recentlyDeleted(userId: unknown): RecentResult
			local held, reason = settledLedger(userId)
			if held == nil then
				return table.freeze({ ok = false, reason = reason or "ledger_invalid", entries = nil })
			end
			return table.freeze({ ok = true, reason = "listed", entries = recently(held.ledger, clock()) })
		end

		local function tombstoneRefused(reason: string?): TombstoneResult
			return table.freeze({ ok = false, reason = reason or "ledger_invalid", tombstone = nil })
		end

		local function tombstoneFor(userId: unknown, characterId: unknown): TombstoneResult
			return Ops.attempt(tombstoneRefused, nil, function(need: Ops.Need): TombstoneResult
				local held = need(heldLedger(userId))
				need(filled(characterId), "identity_invalid")
				local now = clock()
				local index = Ops.indexOf(held.ledger.tombstones, characterId)
				local desired, changed = purged(held.ledger, now)
				local settled = need(desired, "ledger_invalid")
				if changed then
					need(writeLedger(held, settled, "ledger_write_failed"))
				end
				local found = held.ledger.tombstones[need(index, "tombstone_absent")]
				if not restorable(found, now) then
					return tombstoneRefused("tombstone_expired")
				end
				return table.freeze({ ok = true, reason = "held", tombstone = found })
			end)
		end

		local function exhumeCharacter(userId: unknown, characterId: unknown): TombstoneResult
			return Ops.attempt(tombstoneRefused, nil, function(need: Ops.Need): TombstoneResult
				local held = need(settledLedger(userId))
				local found, desired, exhumeReason = exhumed(held.ledger, characterId, clock())
				local lifted = need(found, exhumeReason)
				need(writeLedger(held, need(desired, exhumeReason), "ledger_write_failed"))
				return table.freeze({ ok = true, reason = "exhumed", tombstone = lifted })
			end)
		end

		local function retireCharacter(witness: unknown): CharacterLeaseStore.Outcome
			return leases.retire(store, leaseKeyFor, witness)
		end

		local function restoreCharacter(witness: unknown): CharacterLeaseStore.Outcome
			return leases.restore(store, leaseKeyFor, witness)
		end

		local function reconcile(rawAccount: unknown, characterId: unknown): Reconciled
			local function unreconciled(reason: string): Reconciled
				return table.freeze({ ok = false, action = "none", reason = reason, lease = nil })
			end
			if type(characterId) ~= "string" then
				return unreconciled("identity_invalid")
			end
			local keyed, key = pcall(leaseKeyFor, characterId)
			if not keyed or type(key) ~= "string" then
				return unreconciled("identity_invalid")
			end
			local read = store.read(key)
			if not read.ok then
				return unreconciled(read.reason)
			end
			local stored = read.value
			local view, viewReason = viewFor(rawAccount, characterId, stored)
			if view == nil then
				return unreconciled(viewReason or "persistence_refused")
			end
			local decided = plan.decide(view)
			if decided.action == "invalid" then
				return unreconciled(decided.reason)
			end
			if decided.action == "settled" or decided.action == "orphan" then
				return table.freeze({ ok = true, action = decided.action, reason = decided.reason, lease = stored })
			end
			local now = clock()
			local witness: Witness? = nil
			local witnessReason: string? = nil
			local deletion, retirement = view.deletion, view.retirement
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
				return unreconciled(witnessReason or "witness_invalid")
			end
			local applied = if decided.action == "retire" then retireCharacter(witness) else restoreCharacter(witness)
			if not applied.ok then
				return unreconciled(applied.reason)
			end
			return table.freeze({ ok = true, action = decided.action, reason = decided.reason, lease = applied.value })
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

	local function appended(current: Account.Account<E>, tomb: Tombstone): (Account.Account<E>?, string?)
		if current.revision >= aggregate.MAX_REVISION then
			return nil, "revision_exhausted"
		end
		local characters = table.clone(current.roster.characters)
		local profiles, receipts = table.clone(current.profiles), table.clone(current.receipts)
		table.insert(characters, tomb.character)
		table.insert(profiles, tomb.profile)
		table.insert(receipts, tomb.receipt)
		local fields = assert(Value.raw(current))
		fields.schemaVersion = aggregate.SCHEMA_VERSION
		fields.revision = current.revision + 1
		fields.roster = { schemaVersion = roster.SCHEMA_VERSION, userId = current.userId, characters = characters }
		fields.profiles = profiles
		fields.receipts = receipts
		fields.pendingProfile = false
		fields.activeCreation = false
		fields.activeDeletion = false
		local value = aggregate.validate(fields)
		return value, if value == nil then "roster_conflict" else nil
	end

	local function authority(raw: AuthorityDependencies<E>): (Authority?, string?)
		if
			Value.record(raw, AUTHORITY_FIELDS, true) == nil
			or not Ops.methods(raw.repository, REPOSITORY_METHODS)
			or not Ops.methods(raw.persistence, PERSISTENCE_METHODS)
			or type(raw.now) ~= "function"
			or type(raw.identity) ~= "function"
		then
			return nil, "dependencies_invalid"
		end
		local repo, keeper, now, identity = raw.repository, raw.persistence, raw.now, raw.identity
		local owed: { [number]: { [string]: Debt } } = {}
		local accounts = Ops.ledger({
			repository = repo,
			validate = aggregate.validateStored,
			equal = aggregate.equalStored,
			validateName = names.validate,
			strict = false,
			now = now,
			leaseSeconds = leaseSeconds,
		})

		local function refused(reason: string?): SubmitResult
			local value: SubmitRefused = { ok = false, error = reason or "authority_refused", deletion = nil }
			return table.freeze(value)
		end

		local function restoreRefused(reason: string?): RestoreResult
			local value: RestoreRefused = { ok = false, error = reason or "authority_refused", restoration = nil }
			return table.freeze(value)
		end

		local function listRefused(reason: string?): ListResult
			local value: ListRefused = { ok = false, error = reason or "authority_refused", entries = nil }
			return table.freeze(value)
		end

		local function fenced(current: Account.Account<E>): (boolean, string?)
			if current.revision >= aggregate.MAX_REVISION then
				return false, "revision_exhausted"
			end
			local fields = assert(Value.raw(current))
			fields.revision = current.revision + 1
			local desired = aggregate.validateStored(fields)
			if desired == nil then
				return false, "account_readback_invalid"
			end
			local readback, saveReason = accounts.swap(current, desired)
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
				local account = accounts.load(userId)
				if account == nil then
					return false
				end
				if Ops.indexOf(account.roster.characters, debt.characterId) ~= nil then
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
					local reason = accounts.vacate(debt.displayName, userId, debt.characterId, "name_readback_invalid")
					return reason == nil or reason == "name_not_owned"
				end
			end
			return false
		end

		local function repay(userId: number, debt: Debt): boolean
			local live = accounts.acquire(userId, debt.operationId)
			if live == nil then
				return false
			end
			local ran, settled = pcall(withdrawn, userId, debt)
			local repaid = ran and settled
			if repaid then
				forgive(userId, debt)
			end
			accounts.release(userId, debt.operationId, live.revision, live.fence)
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

		local function submitted(need: Ops.Need, stop: Ops.Stop, rawUserId: unknown, request: unknown): SubmitResult
			local userId = need(Ops.owner(rawUserId), "identity_invalid")
			local characterId = need(requested(request), "invalid_request")
			repayAll(userId)
			local account = need(accounts.load(userId))
			local pending = account.activeDeletion
			local live: Ops.Live<E, DeletionState>
			if pending == false then
				if account.activeCreation ~= false then
					return refused("creation_in_progress")
				end
				local characters = account.roster.characters
				local row = characters[need(Ops.indexOf(characters, characterId), "character_absent")]
				local operationId = identity()
				if type(operationId) ~= "string" then
					return refused("identity_generation_failed")
				end
				local lease = need(accounts.acquire(userId, operationId))
				local prepared = transaction.prepare(nil, {
					userId = userId,
					operationId = operationId,
					characterId = row.characterId,
					displayName = row.displayName,
					requestedAtUnix = now(),
					fence = lease.fence,
					leaseRevision = lease.revision,
				})
				if not prepared.ok then
					return refused(prepared.reason)
				end
				local desired = need(aggregate.transitionDeletion(account, prepared.state))
				live = { account = need(accounts.swap(account, desired)), state = prepared.state }
			else
				local state = need(transaction.validate(pending), "account_readback_invalid")
				if state.characterId ~= characterId then
					return refused("deletion_in_progress")
				end
				live = { account = account, state = state }
			end

			local saga = Ops.saga({
				userId = userId,
				ledger = accounts,
				live = live,
				held = function(state: DeletionState): Transition.Phased
					return state
				end,
				open = OPEN_PHASES,
				transition = aggregate.transitionDeletion,
				clear = aggregate.clearDeletionTerminal,
				takeover = transaction.takeover,
				requestRollback = transaction.requestRollback,
				need = need,
				stop = stop,
			})

			local function witness(): unknown
				local state = live.state
				return {
					characterId = state.characterId,
					operationId = state.operationId,
					fingerprint = state.fingerprint,
					fence = state.fence,
					atUnix = now(),
				}
			end

			local function entomb(): string?
				local held, state = live.account, live.state
				local index = Ops.indexOf(held.roster.characters, state.characterId)
				if index == nil then
					return "character_absent"
				end
				local written = keeper.entombCharacter(userId, {
					schemaVersion = SCHEMA_VERSION,
					userId = userId,
					characterId = state.characterId,
					deletedAtUnix = now(),
					operationId = state.operationId,
					fingerprint = state.fingerprint,
					fence = state.fence,
					character = held.roster.characters[index],
					profile = held.profiles[index],
					receipt = held.receipts[index],
				})
				return Ops.refusal(written, "tombstone_write_failed")
			end

			local function unwind(reason: string)
				saga.unwind(reason, function()
					stop(Ops.refusal(keeper.restoreCharacter(witness()), "persistence_restore_failed"))
					local lifted = keeper.exhumeCharacter(userId, live.state.characterId)
					local liftReason = Ops.refusal(lifted, "tombstone_write_failed")
					if liftReason ~= "tombstone_absent" then
						stop(liftReason)
					end
				end)
			end

			local function rollback(reason: string?)
				if reason == nil then
					return
				end
				saga.rollback(reason, nil, function(): Deletion.Result
					return transaction.observeRollback(live.state, saga.receipt("aborted"))
				end)
				unwind(reason)
			end

			if live.state.phase == "prepared" then
				saga.lease()
				rollback(entomb())
				rollback(Ops.refusal(keeper.retireCharacter(witness()), "persistence_retire_failed"))
				local base = live.account.roster
				local removedOk, removed = pcall(roster.removeStored, base, live.state.characterId)
				if not removedOk then
					rollback("character_absent")
				end
				local event = saga.event({ base = base, readback = removed })
				rollback(saga.apply(transaction.observeRoster(live.state, event)))
			end
			if live.state.phase == "rolling_back" then
				rollback("deletion_aborted")
			end
			if live.state.phase == "aborted" then
				unwind("deletion_aborted")
			end
			if live.state.phase == "roster_removed" then
				saga.lease()
				local state = live.state
				stop(accounts.vacate(state.displayName, userId, state.characterId, "name_readback_invalid"))
				saga.lease()
				stop(saga.apply(transaction.observeNameRelease(live.state, saga.event({ readbackReceived = true }))))
			end
			if live.state.phase == "name_released" then
				saga.lease()
				saga.release()
				stop(saga.apply(transaction.observeLeaseRelease(live.state, saga.receipt("released"))))
			end
			if live.state.phase == "lease_released" then
				saga.clear()
				local deleted: Deleted =
					{ deleted = true, characterId = live.state.characterId, name = live.state.displayName }
				local value: SubmitAccepted = { ok = true, error = nil, deletion = table.freeze(deleted) }
				return table.freeze(value)
			end
			return refused("deletion_incomplete")
		end

		local function restoring(need: Ops.Need, stop: Ops.Stop, rawUserId: unknown, request: unknown): RestoreResult
			local userId = need(Ops.owner(rawUserId), "identity_invalid")
			local characterId = need(requested(request), "invalid_request")
			if not repayAll(userId) then
				return restoreRefused("name_release_pending")
			end
			local account = need(accounts.load(userId))
			if account.activeCreation ~= false then
				return restoreRefused("creation_in_progress")
			end
			if account.activeDeletion ~= false then
				return restoreRefused("deletion_in_progress")
			end
			local held = keeper.tombstoneFor(userId, characterId)
			local tomb =
				need(if Ops.accepted(held) then held.tombstone else nil, Ops.reasonOf(held, "tombstone_absent"))
			if sealed(tomb.operationId) then
				return restoreRefused("tombstone_sealed")
			end
			local displayName = tomb.character.displayName
			local rostered = Ops.indexOf(account.roster.characters, tomb.characterId) ~= nil
			local desired: Account.Account<E>? = if rostered then nil else need(appended(account, tomb))
			local operationId = identity()
			if type(operationId) ~= "string" then
				return restoreRefused("identity_generation_failed")
			end
			local leased = need(accounts.acquire(userId, operationId))
			local debt: Debt = {
				operationId = operationId,
				characterId = tomb.characterId,
				displayName = displayName,
				active = true,
				uncertain = false,
			}
			incur(userId, debt)
			local function reclaim(): string?
				local claimed, claimReason = Ops.valueOf(
					repo.claimName({
						displayName = displayName,
						userId = userId,
						characterId = tomb.characterId,
						claimedAtUnix = now(),
						schemaVersion = 1,
					}),
					false,
					"name_readback_invalid"
				)
				if claimReason ~= nil then
					return claimReason
				end
				local named = names.validate(claimed)
				local claim = if named == nil then false else named.claim
				if type(claim) ~= "table" or claim.userId ~= userId or claim.characterId ~= tomb.characterId then
					return "name_readback_invalid"
				end
				local leaseReason = Ops.refusal(
					keeper.restoreCharacter({
						characterId = tomb.characterId,
						operationId = tomb.operationId,
						fingerprint = tomb.fingerprint,
						fence = tomb.fence,
						atUnix = now(),
					}),
					"persistence_restore_failed"
				)
				if leaseReason ~= nil then
					return leaseReason
				end
				if desired == nil then
					return nil
				end
				debt.uncertain = true
				local readback, saveReason = accounts.swap(account, desired)
				if readback == nil then
					debt.uncertain = saveReason ~= "account_conflict"
				end
				return saveReason
			end
			local ran, reason = pcall(reclaim)
			debt.active = false
			if not ran or (reason ~= nil and reason ~= "name_taken") then
				repayAll(userId)
				return restoreRefused(if ran then reason else "authority_callback_failed")
			end
			forgive(userId, debt)
			if reason == nil then
				local lifted = keeper.exhumeCharacter(userId, tomb.characterId)
				reason = Ops.refusal(lifted, "tombstone_write_failed")
				if reason == "tombstone_absent" then
					reason = nil
				end
			end
			local released, releaseReason = accounts.release(userId, operationId, leased.revision, leased.fence)
			stop(reason)
			need(if released then true else nil, releaseReason)
			local restored: Restored = { restored = true, characterId = tomb.characterId, name = displayName }
			local value: RestoreAccepted = { ok = true, error = nil, restoration = table.freeze(restored) }
			return table.freeze(value)
		end

		local function submit(userId: unknown, request: unknown): SubmitResult
			return Ops.attempt(
				refused,
				"authority_callback_failed",
				function(need: Ops.Need, stop: Ops.Stop): SubmitResult
					return submitted(need, stop, userId, request)
				end
			)
		end

		local function restore(userId: unknown, request: unknown): RestoreResult
			return Ops.attempt(
				restoreRefused,
				"authority_callback_failed",
				function(need: Ops.Need, stop: Ops.Stop): RestoreResult
					return restoring(need, stop, userId, request)
				end
			)
		end

		local function recentlyDeleted(rawUserId: unknown): ListResult
			return Ops.attempt(listRefused, "authority_callback_failed", function(need: Ops.Need): ListResult
				local userId = need(Ops.owner(rawUserId), "identity_invalid")
				repayAll(userId)
				local listed = keeper.recentlyDeleted(userId)
				local entries = need(
					if Ops.accepted(listed) then listed.entries else nil,
					Ops.reasonOf(listed, "ledger_read_failed")
				)
				local value: ListAccepted = { ok = true, error = nil, entries = entries }
				return table.freeze(value)
			end)
		end

		local service: Authority = { submit = submit, restore = restore, recentlyDeleted = recentlyDeleted }
		return table.freeze(service), nil
	end

	local family: Family<E> = {
		SCHEMA_VERSION = SCHEMA_VERSION,
		RETENTION_SECONDS = retention,
		LEDGER_LIMIT = limit,
		tombstone = tombstone,
		emptyLedger = emptyLedger,
		ledger = ledger,
		restorable = restorable,
		purged = purged,
		entombed = entombed,
		exhumed = exhumed,
		recently = recently,
		witnessFor = witnessFor,
		viewFor = viewFor,
		persistence = persistence,
		authority = authority,
	}
	return table.freeze(family)
end

export type API = { read create: typeof(create) }
local api: API = { create = create }
return table.freeze(api)
