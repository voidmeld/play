--!strict

local CharacterLease = require("../core/identity/character-lease")
local CharacterLeaseStore = require("../core/identity/character-lease-store")
local Fields = require("../core/internal/fields")
local Ledgers = require("./internal/deletion-ledger")
local NameRecord = require("../core/identity/name-record")
local Ops = require("./internal/account-ops")
local Persistence = require("./internal/deletion-persistence")
local Policy = require("../core/identity/policy")
local Restoration = require("./internal/deletion-restoration")
local Retirement = require("../core/identity/retirement")
local Submission = require("./internal/deletion-submission")
local Value = require("../kernel/value")

type Witness = CharacterLease.Witness
export type Tombstone = Ledgers.Tombstone
export type Ledger = Ledgers.Ledger
export type Recent = Ledgers.Recent
export type Reconciled = Persistence.Reconciled
export type LedgerResult = Persistence.LedgerResult
export type RecentResult = Persistence.RecentResult
export type TombstoneResult = Persistence.TombstoneResult
export type Persistence = Persistence.Persistence
export type PersistenceDependencies = Persistence.PersistenceDependencies
export type Repository<E> = Restoration.Repository<E>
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
export type AccountKernel<E> = Restoration.AccountKernel<E>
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

local DEPENDENCY_FIELDS = Fields.set("store", "leaseKeyFor", "tombstoneKeyFor", "clock")
local AUTHORITY_FIELDS = Fields.set("repository", "persistence", "now", "identity")
local REQUEST_FIELDS = Fields.set("characterId")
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

local function requested(payload: unknown): string?
	local raw = Value.record(payload, REQUEST_FIELDS, true)
	return if raw == nil then nil else Value.opaque(raw.characterId, 128)
end

local function create<E>(config: Config<E>): Family<E>
	local retention = config.retentionSeconds or 90 * Ledgers.DAY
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
	local plan = config.retirement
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
		if Ledgers.filled(characterId) == nil then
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

	local ledgers = Ledgers.create({ policy = config.policy, retention = retention, limit = limit, sealed = sealed })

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
		return Persistence.create({
			ledgers = ledgers,
			lease = leaseRecords,
			leases = config.leases,
			retirement = plan,
			witnessFor = witnessFor,
			viewFor = viewFor,
		}, raw),
			nil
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

		local function identify(): string?
			local operationId: unknown = identity()
			return if type(operationId) == "string" then operationId else nil
		end

		local host = {
			policy = config.policy,
			account = aggregate,
			accounts = accounts,
			repository = repo,
			validateName = names.validate,
			persistence = keeper,
			sealed = sealed,
			now = now,
			identify = identify,
		}
		local repayAll, restored = Restoration.create(host)
		local submitted = Submission(host, repayAll)

		local function subject(need: Ops.Need, userId: unknown, request: unknown): (number, string)
			return need(Ops.owner(userId), "identity_invalid"), need(requested(request), "invalid_request")
		end

		local function submit(userId: unknown, request: unknown): SubmitResult
			return Ops.attempt(refused, "authority_callback_failed", function(need, stop): SubmitResult
				local state = submitted(need, stop, subject(need, userId, request))
				local deletion: Deleted = { deleted = true, characterId = state.characterId, name = state.displayName }
				local value: SubmitAccepted = { ok = true, error = nil, deletion = table.freeze(deletion) }
				return table.freeze(value)
			end)
		end

		local function restore(userId: unknown, request: unknown): RestoreResult
			return Ops.attempt(restoreRefused, "authority_callback_failed", function(need, stop): RestoreResult
				local characterId, name = restored(need, stop, subject(need, userId, request))
				local restoration: Restored = { restored = true, characterId = characterId, name = name }
				local value: RestoreAccepted = { ok = true, error = nil, restoration = table.freeze(restoration) }
				return table.freeze(value)
			end)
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
		SCHEMA_VERSION = Ledgers.SCHEMA_VERSION,
		RETENTION_SECONDS = retention,
		LEDGER_LIMIT = limit,
		tombstone = ledgers.tombstone,
		emptyLedger = ledgers.emptyLedger,
		ledger = ledgers.ledger,
		restorable = ledgers.restorable,
		purged = ledgers.purged,
		entombed = ledgers.entombed,
		exhumed = ledgers.exhumed,
		recently = ledgers.recently,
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
