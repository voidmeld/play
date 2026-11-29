--!strict

local Account = require("../core/identity/account")
local AccountLease = require("../core/identity/account-lease")
local Creation = require("../core/identity/creation")
local NameRecord = require("../core/identity/name-record")
local Policy = require("../core/identity/policy")
local Result = require("../kernel/result")
local Roster = require("../core/identity/roster")
local Shape = require("../core/social/shape")
local Value = require("../kernel/value")

type Lease = AccountLease.Lease
type Names = NameRecord.Record
type Claim = NameRecord.Claim
type CreationState = Creation.State

export type StoreOutcome = { read ok: boolean, read value: unknown, read reason: string? }
export type Store = {
	read getUncachedOutcome: ((string) -> StoreOutcome)?,
	read updateOutcome: (string, (unknown) -> unknown) -> StoreOutcome,
}
export type Amend = (unknown) -> (unknown, string?)
export type Repository<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read amendAccount: (unknown, Amend) -> Result.Result<Account.Account<E>>,
	read claimName: (unknown) -> Result.Result<Names>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read renewAccountLease: (unknown, unknown, unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
}
export type Ledger<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read claimName: (unknown) -> Result.Result<Names>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
}
export type RepositoryDependencies = {
	read accounts: Store,
	read names: Store,
	read leases: Store,
	read accountKeyFor: (number) -> string?,
	read nameKeyFor: (string) -> string?,
	read leaseKeyFor: (number) -> string?,
}
export type Choice = {
	read displayName: string,
	read realmId: string,
	read peopleId: string,
	read classId: string,
	read appearancePresetId: string,
}
export type Created = Choice & { read characterId: string }
export type Catalog<S> = {
	read name: ((string) -> string?)?,
	read offered: (Choice) -> boolean,
	read present: (Created) -> S?,
}
export type Refused = { read ok: false, read error: string, read selection: nil? }
export type Accepted<S> = { read ok: true, read error: nil?, read selection: S }
export type Outcome<S> = Refused | Accepted<S>
export type Authority<S> = {
	read submit: (unknown, unknown) -> Outcome<S>,
	read lookup: (unknown, unknown) -> Outcome<S>,
}
export type AuthorityDependencies<E> = {
	read repository: Ledger<E>,
	read now: () -> number,
	read identity: () -> (string, string),
	read approveName: (number, string) -> (boolean, string?),
}
export type AccountKernel<E> = {
	read MAX_REVISION: number,
	read validate: (unknown) -> Account.Account<E>?,
	read validateStored: (unknown) -> Account.Account<E>?,
	read equal: (unknown, unknown) -> boolean,
	read equalStored: (unknown, unknown) -> boolean,
	read empty: (unknown) -> Account.Account<E>?,
	read transition: (unknown, unknown) -> (Account.Account<E>?, string?),
	read clearTerminal: (unknown) -> (Account.Account<E>?, string?),
	read receiptFor: (unknown, unknown) -> Account.CreationReceipt?,
}
export type Config<E, S> = {
	read policy: Policy.Policy,
	read account: AccountKernel<E>,
	read catalog: Catalog<S>?,
	read accountLeaseSeconds: number?,
	read revive: ((unknown) -> unknown)?,
	read upgrade: ((Account.Account<E>) -> unknown)?,
	read preserve: ((Account.Account<E>, Account.Account<E>) -> unknown)?,
}
export type Family<E, S> = {
	read ACCOUNT_LEASE_SECONDS: number,
	read repository: (RepositoryDependencies) -> (Repository<E>?, string?),
	read authority: (AuthorityDependencies<E>) -> (Authority<S>?, string?),
}

local MAX_SAFE_INTEGER = 9007199254740991
local REPOSITORY_FIELDS = {
	accounts = true,
	names = true,
	leases = true,
	accountKeyFor = true,
	nameKeyFor = true,
	leaseKeyFor = true,
}
local AUTHORITY_FIELDS = { repository = true, now = true, identity = true, approveName = true }
local CATALOG_FIELDS = { name = true, offered = true, present = true }
local REQUEST_FIELDS = { name = true, realmId = true, peopleId = true, classId = true, appearancePresetId = true }
local LEDGER_METHODS = {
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

local function methods(raw: unknown, names: { string }): boolean
	local row = Value.raw(raw)
	if row == nil or Value.hasMetatable(raw) then
		return false
	end
	for _, name in names do
		if type(row[name]) ~= "function" then
			return false
		end
	end
	return true
end

local function store(raw: unknown): boolean
	local row = Value.raw(raw)
	return row ~= nil
		and type(row.updateOutcome) == "function"
		and (row.getUncachedOutcome == nil or type(row.getUncachedOutcome) == "function")
end

local function reasonOf(outcome: unknown, fallback: string): string
	local row = Value.raw(outcome)
	return if row ~= nil and type(row.reason) == "string" then row.reason else fallback
end

local function accepted(outcome: unknown): boolean
	local row = Value.raw(outcome)
	return row ~= nil and row.ok == true
end

local function success<T>(value: T): Result.Success<T>
	return table.freeze(Result.ok(value))
end

local function failure(reason: string?): Result.Failure
	return table.freeze(Result.fail(reason or "repository_failure"))
end

local function create<E, S>(config: Config<E, S>): Family<E, S>
	local leaseSeconds = config.accountLeaseSeconds or 180
	assert(whole(leaseSeconds, 1, MAX_SAFE_INTEGER), "character-creation accountLeaseSeconds must be positive")
	local aggregate = config.account
	local transaction = Creation.create(config.policy)
	local names = NameRecord.create(config.policy)
	local roster = Roster.create(config.policy)
	local revive = config.revive or function(raw: unknown): unknown
		return raw
	end
	local upgrade = config.upgrade
	local preserve = config.preserve

	local function preserved(existing: Account.Account<E>, desired: Account.Account<E>): Account.Account<E>?
		if preserve == nil then
			return desired
		end
		return aggregate.validateStored(preserve(existing, desired))
	end

	local function repository(raw: RepositoryDependencies): (Repository<E>?, string?)
		if
			not exact(raw, REPOSITORY_FIELDS)
			or not store(raw.accounts)
			or not store(raw.names)
			or not store(raw.leases)
			or type(raw.accountKeyFor) ~= "function"
			or type(raw.nameKeyFor) ~= "function"
			or type(raw.leaseKeyFor) ~= "function"
		then
			return nil, "dependencies_invalid"
		end
		local accounts, nameStore, leases = raw.accounts, raw.names, raw.leases
		local accountKeyFor, nameKeyFor, leaseKeyFor = raw.accountKeyFor, raw.nameKeyFor, raw.leaseKeyFor

		local function keyed<T>(keyFor: (T) -> string?, value: T): string?
			local ok, key = pcall(keyFor, value)
			return if ok and type(key) == "string" and #key > 0 then key else nil
		end

		local function accountKey(userId: unknown): string?
			return if type(userId) == "number" and whole(userId, 1, MAX_SAFE_INTEGER)
				then keyed(accountKeyFor, userId)
				else nil
		end

		local function leaseKey(userId: unknown): string?
			return if type(userId) == "number" and whole(userId, 1, MAX_SAFE_INTEGER)
				then keyed(leaseKeyFor, userId)
				else nil
		end

		local function nameKey(displayName: unknown): string?
			return if type(displayName) == "string" then keyed(nameKeyFor, displayName) else nil
		end

		local function update(target: Store, key: string, transform: (unknown) -> unknown): (unknown, string?)
			local outcome = target.updateOutcome(key, transform)
			if not outcome.ok then
				return nil, outcome.reason or "store_failure"
			end
			return outcome.value, nil
		end

		local function claimIdentity(record: Names, userId: unknown, characterId: unknown): boolean
			local claim = record.claim
			return claim ~= false and claim.userId == userId and claim.characterId == characterId
		end

		local function loadAccount(userId: unknown): Result.Result<Account.Account<E>>
			local key = accountKey(userId)
			if key == nil then
				return failure("identity_invalid")
			end
			local read = accounts.getUncachedOutcome
			if read ~= nil then
				local snapshot = read(key)
				if not snapshot.ok then
					return failure(snapshot.reason)
				end
				local account = aggregate.validateStored(snapshot.value)
				if account ~= nil and account.userId == userId and (upgrade == nil or upgrade(account) == nil) then
					return success(account)
				end
			end
			local value, reason = update(accounts, key, function(stored: unknown): unknown
				if stored == nil then
					return aggregate.empty(userId)
				end
				local existing = aggregate.validateStored(revive(stored))
				if existing == nil or existing.userId ~= userId then
					return stored
				end
				local upgraded = if upgrade == nil then nil else upgrade(existing)
				return aggregate.validateStored(if upgraded == nil then existing else upgraded)
			end)
			if reason ~= nil then
				return failure(reason)
			end
			local readback = aggregate.validateStored(value)
			if readback == nil or readback.userId ~= userId then
				return failure("account_readback_invalid")
			end
			return success(readback)
		end

		local function compareAndSwapAccount(
			expectedRaw: unknown,
			desiredRaw: unknown
		): Result.Result<Account.Account<E>>
			local expected = aggregate.validateStored(expectedRaw)
			local desired = aggregate.validateStored(desiredRaw)
			if
				expected == nil
				or desired == nil
				or expected.userId ~= desired.userId
				or expected.revision >= aggregate.MAX_REVISION
				or desired.revision ~= expected.revision + 1
			then
				return failure("account_transition_invalid")
			end
			local key = accountKey(expected.userId)
			if key == nil then
				return failure("identity_invalid")
			end
			local value, reason = update(accounts, key, function(stored: unknown): unknown
				local existing = aggregate.validateStored(revive(stored))
				if existing == nil then
					return stored
				end
				if aggregate.equalStored(existing, expected) then
					return preserved(existing, desired)
				end
				return existing
			end)
			if reason ~= nil then
				return failure(if reason == "callback_cancelled" then "account_conflict" else reason)
			end
			local readback = aggregate.validateStored(value)
			if readback == nil then
				return failure("account_readback_invalid")
			end
			local wanted = preserved(expected, desired)
			if wanted == nil or not aggregate.equalStored(readback, wanted) then
				return failure("account_conflict")
			end
			return success(readback)
		end

		local function amendAccount(userId: unknown, amend: Amend): Result.Result<Account.Account<E>>
			local key = accountKey(userId)
			if key == nil then
				return failure("identity_invalid")
			end
			if type(amend) ~= "function" then
				return failure("amendment_invalid")
			end
			local refusal: string? = nil
			local value, reason = update(accounts, key, function(stored: unknown): unknown
				local desired, rejected = amend(revive(stored))
				refusal = rejected
				return desired
			end)
			if refusal ~= nil then
				return failure(refusal)
			end
			if reason ~= nil then
				return failure(reason)
			end
			local readback = aggregate.validateStored(value)
			if readback == nil or readback.userId ~= userId then
				return failure("account_readback_invalid")
			end
			return success(readback)
		end

		local function replaceOrphanedClaim(key: string, found: Names, requested: Claim): Result.Result<Names>
			local previous = found.claim
			if previous == false or previous.userId ~= requested.userId then
				return failure("name_taken")
			end
			local loaded = loadAccount(requested.userId)
			if not loaded.ok then
				return failure(loaded.reason)
			end
			local account = loaded.value
			local pending = account.activeCreation
			if
				pending == false
				or pending.phase ~= "prepared"
				or pending.characterId ~= requested.characterId
				or pending.displayName ~= requested.displayName
				or pending.createdAtUnix ~= requested.claimedAtUnix
			then
				return failure("name_taken")
			end
			for _, character in account.roster.characters do
				if character.characterId == previous.characterId or nameKey(character.displayName) == key then
					return failure("name_taken")
				end
			end
			local value, reason = update(nameStore, key, function(stored: unknown): unknown
				if not names.equal(stored, found) then
					return stored
				end
				local released, status =
					names.release(stored, previous.displayName, previous.userId, previous.characterId)
				if status ~= "released" then
					return stored
				end
				local claimed, claimStatus = names.claim(released, requested)
				return if claimStatus == "claimed" then claimed else stored
			end)
			if reason ~= nil then
				return failure(reason)
			end
			local replaced = names.validate(value)
			if replaced ~= nil and claimIdentity(replaced, requested.userId, requested.characterId) then
				return success(replaced)
			end
			return failure("name_taken")
		end

		local function claimName(requestedRaw: unknown): Result.Result<Names>
			local requestedRecord, requestedStatus = names.claim(nil, requestedRaw)
			if requestedRecord == nil or requestedStatus ~= "claimed" then
				return failure("name_claim_invalid")
			end
			local requested = requestedRecord.claim
			if requested == false then
				return failure("name_claim_invalid")
			end
			local key = nameKey(requested.displayName)
			if key == nil then
				return failure("identity_invalid")
			end
			local value, reason = update(nameStore, key, function(stored: unknown): unknown
				local nextRecord = names.claim(stored, requested)
				return if nextRecord == nil then stored else nextRecord
			end)
			if reason ~= nil then
				local read = nameStore.getUncachedOutcome
				local snapshot = if read ~= nil then read(key) else nil
				value = if snapshot ~= nil and snapshot.ok then snapshot.value else nil
			end
			local readback = names.validate(value)
			if readback == nil or readback.registryKey ~= requestedRecord.registryKey then
				return failure(reason or "name_readback_invalid")
			end
			if claimIdentity(readback, requested.userId, requested.characterId) then
				return success(readback)
			end
			if reason ~= nil then
				return failure(reason)
			end
			if readback.claim == false and readback.revision >= names.MAX_REVISION then
				return failure("revision_exhausted")
			end
			return replaceOrphanedClaim(key, readback, requested)
		end

		local function releaseName(displayName: unknown, userId: unknown, characterId: unknown): Result.Result<Names>
			local empty = names.empty(displayName)
			local _, preflightStatus = names.release(empty, displayName, userId, characterId)
			if empty == nil or preflightStatus == "invalid" then
				return failure("name_release_invalid")
			end
			local key = nameKey(displayName)
			if key == nil then
				return failure("identity_invalid")
			end
			local value, reason = update(nameStore, key, function(stored: unknown): unknown
				if stored == nil then
					return empty
				end
				local nextRecord = names.release(stored, displayName, userId, characterId)
				return if nextRecord == nil then stored else nextRecord
			end)
			if reason ~= nil then
				return failure(reason)
			end
			local readback = names.validate(value)
			if readback == nil then
				return failure("name_readback_invalid")
			end
			if readback.claim == false then
				return success(readback)
			end
			if claimIdentity(readback, userId, characterId) and readback.revision >= names.MAX_REVISION then
				return failure("revision_exhausted")
			end
			return failure("name_not_owned")
		end

		local function leaseUpdate(userId: unknown, transform: (unknown) -> unknown): (Lease?, string?)
			local key = leaseKey(userId)
			if key == nil then
				return nil, "identity_invalid"
			end
			local value, reason = update(leases, key, function(stored: unknown): unknown
				local nextRecord = transform(stored)
				return if nextRecord == nil then stored else nextRecord
			end)
			if reason ~= nil then
				return nil, reason
			end
			local readback = AccountLease.validate(value)
			if readback == nil or readback.userId ~= userId then
				return nil, "lease_readback_invalid"
			end
			return readback, nil
		end

		local function acquireAccountLease(
			userId: unknown,
			sessionId: unknown,
			acquisitionId: unknown,
			now: unknown,
			ttl: unknown
		): Result.Result<Lease>
			local candidate, candidateStatus = AccountLease.acquire(nil, userId, sessionId, acquisitionId, now, ttl)
			if candidate == nil or candidateStatus ~= "acquired" or type(now) ~= "number" then
				return failure("lease_request_invalid")
			end
			local readback, reason = leaseUpdate(userId, function(stored: unknown): unknown
				return (AccountLease.acquire(stored, userId, sessionId, acquisitionId, now, ttl))
			end)
			if readback == nil then
				return failure(reason)
			end
			if
				readback.sessionId == sessionId
				and readback.acquisitionId == acquisitionId
				and readback.expiresAtUnix > now
			then
				return success(readback)
			end
			if readback.sessionId ~= false and readback.expiresAtUnix > now then
				return failure("lease_held")
			end
			if readback.revision >= AccountLease.MAX_REVISION or readback.fence >= AccountLease.MAX_FENCE then
				return failure("revision_exhausted")
			end
			return failure("lease_conflict")
		end

		local function renewAccountLease(
			userId: unknown,
			sessionId: unknown,
			acquisitionId: unknown,
			expectedRevision: unknown,
			expectedFence: unknown,
			now: unknown,
			ttl: unknown
		): Result.Result<Lease>
			local _, requestStatus =
				AccountLease.renew(nil, userId, sessionId, acquisitionId, expectedRevision, expectedFence, now, ttl)
			if
				requestStatus == "invalid"
				or type(expectedRevision) ~= "number"
				or type(now) ~= "number"
				or type(ttl) ~= "number"
			then
				return failure("lease_request_invalid")
			end
			local readback, reason = leaseUpdate(userId, function(stored: unknown): unknown
				return (
					AccountLease.renew(
						stored,
						userId,
						sessionId,
						acquisitionId,
						expectedRevision,
						expectedFence,
						now,
						ttl
					)
				)
			end)
			if readback == nil then
				return failure(reason)
			end
			if
				readback.sessionId == sessionId
				and readback.acquisitionId == acquisitionId
				and readback.fence == expectedFence
				and readback.revision == expectedRevision + 1
				and readback.expiresAtUnix == now + ttl
			then
				return success(readback)
			end
			if readback.sessionId == false then
				return failure("lease_absent")
			end
			if
				readback.sessionId ~= sessionId
				or readback.acquisitionId ~= acquisitionId
				or readback.fence ~= expectedFence
			then
				return failure("lease_not_owned")
			end
			if readback.revision >= AccountLease.MAX_REVISION then
				return failure("revision_exhausted")
			end
			if readback.expiresAtUnix <= now then
				return failure("lease_expired")
			end
			return failure("lease_stale")
		end

		local function releaseAccountLease(
			userId: unknown,
			sessionId: unknown,
			acquisitionId: unknown,
			expectedRevision: unknown,
			expectedFence: unknown
		): Result.Result<Lease>
			local _, requestStatus =
				AccountLease.release(nil, userId, sessionId, acquisitionId, expectedRevision, expectedFence)
			if requestStatus == "invalid" or type(expectedRevision) ~= "number" then
				return failure("lease_request_invalid")
			end
			local readback, reason = leaseUpdate(userId, function(stored: unknown): unknown
				return (AccountLease.release(stored, userId, sessionId, acquisitionId, expectedRevision, expectedFence))
			end)
			if readback == nil then
				return failure(reason)
			end
			if
				readback.sessionId == false
				and readback.revision == expectedRevision + 1
				and readback.fence == expectedFence
			then
				return success(readback)
			end
			if readback.sessionId == false then
				return failure("lease_absent")
			end
			if
				readback.sessionId ~= sessionId
				or readback.acquisitionId ~= acquisitionId
				or readback.fence ~= expectedFence
			then
				return failure("lease_not_owned")
			end
			if readback.revision >= AccountLease.MAX_REVISION then
				return failure("revision_exhausted")
			end
			return failure("lease_stale")
		end

		local service: Repository<E> = {
			loadAccount = loadAccount,
			compareAndSwapAccount = compareAndSwapAccount,
			amendAccount = amendAccount,
			claimName = claimName,
			releaseName = releaseName,
			acquireAccountLease = acquireAccountLease,
			renewAccountLease = renewAccountLease,
			releaseAccountLease = releaseAccountLease,
		}
		return table.freeze(service), nil
	end

	local function authority(raw: AuthorityDependencies<E>): (Authority<S>?, string?)
		if
			not exact(raw, AUTHORITY_FIELDS)
			or not methods(raw.repository, LEDGER_METHODS)
			or type(raw.now) ~= "function"
			or type(raw.identity) ~= "function"
			or type(raw.approveName) ~= "function"
		then
			return nil, "dependencies_invalid"
		end
		local catalog = config.catalog
		if
			catalog == nil
			or Value.record(catalog, CATALOG_FIELDS) == nil
			or type(catalog.offered) ~= "function"
			or type(catalog.present) ~= "function"
			or (catalog.name ~= nil and type(catalog.name) ~= "function")
		then
			return nil, "catalog_invalid"
		end
		local repo = raw.repository
		local now = raw.now
		local identity = raw.identity
		local approveName = raw.approveName
		local normalize = catalog.name
			or function(name: string): string?
				local ok, normalized = config.policy.validateName(name)
				return if ok then normalized else nil
			end

		local function refused(reason: string?): Outcome<S>
			local out: Refused = { ok = false, error = reason or "authority_refused", selection = nil }
			return table.freeze(out)
		end

		local function presented(state: Created): Outcome<S>
			local selection = catalog.present({
				characterId = state.characterId,
				displayName = state.displayName,
				realmId = state.realmId,
				peopleId = state.peopleId,
				classId = state.classId,
				appearancePresetId = state.appearancePresetId,
			})
			if selection == nil then
				return refused("invalid_authorship")
			end
			local out: Accepted<S> = { ok = true, error = nil, selection = selection }
			return table.freeze(out)
		end

		local function chosen(requestValue: unknown): Choice?
			local request = Value.record(requestValue, REQUEST_FIELDS, true)
			if
				request == nil
				or type(request.name) ~= "string"
				or type(request.realmId) ~= "string"
				or type(request.peopleId) ~= "string"
				or type(request.classId) ~= "string"
				or type(request.appearancePresetId) ~= "string"
			then
				return nil
			end
			local displayName = normalize(request.name)
			if type(displayName) ~= "string" then
				return nil
			end
			return table.freeze({
				displayName = displayName,
				realmId = request.realmId,
				peopleId = request.peopleId,
				classId = request.classId,
				appearancePresetId = request.appearancePresetId,
			})
		end

		local function heldLease(userId: number, operationId: string): (Lease?, string?)
			local at = now()
			return AccountLease.held(
				repo.acquireAccountLease(userId, operationId, operationId, at, leaseSeconds),
				userId,
				operationId,
				at
			)
		end

		local function submitUnsafe(userId: unknown, requestValue: unknown): Outcome<S>
			if type(userId) ~= "number" or not whole(userId, 1, MAX_SAFE_INTEGER) then
				return refused("identity_invalid")
			end
			local choice = chosen(requestValue)
			if choice == nil or catalog.offered(choice) ~= true then
				return refused("invalid_authorship")
			end
			local displayName = choice.displayName
			local approved, moderationReason = approveName(userId, displayName)
			if approved ~= true then
				return refused(moderationReason or "name_filter_unavailable")
			end
			local loaded = repo.loadAccount(userId)
			if not accepted(loaded) or not loaded.ok then
				return refused(reasonOf(loaded, "account_readback_invalid"))
			end
			local loadedAccount = aggregate.validate(loaded.value)
			if loadedAccount == nil or loadedAccount.userId ~= userId then
				return refused("account_readback_invalid")
			end
			local account: Account.Account<E> = loadedAccount
			local pending: CreationState? = nil
			local active = account.activeCreation
			if active == false then
				local replay = aggregate.receiptFor(account, choice)
				if replay ~= nil then
					return presented(replay)
				end
				local characterId, operationId = identity()
				if type(characterId) ~= "string" or type(operationId) ~= "string" then
					return refused("identity_generation_failed")
				end
				local leased, leaseReason = heldLease(userId, operationId)
				if leased == nil then
					return refused(leaseReason)
				end
				local prepared = transaction.prepare(nil, {
					userId = userId,
					operationId = operationId,
					characterId = characterId,
					displayName = displayName,
					realmId = choice.realmId,
					peopleId = choice.peopleId,
					classId = choice.classId,
					appearancePresetId = choice.appearancePresetId,
					createdAtUnix = now(),
					fence = leased.fence,
					leaseRevision = leased.revision,
				})
				if not prepared.ok then
					return refused(prepared.reason)
				end
				local desired, reason = aggregate.transition(account, prepared.state)
				if desired == nil then
					return refused(reason)
				end
				local saved = repo.compareAndSwapAccount(account, desired)
				if not accepted(saved) or not saved.ok then
					return refused(reasonOf(saved, "account_conflict"))
				end
				local readback = aggregate.validate(saved.value)
				if readback == nil or not aggregate.equal(readback, desired) then
					return refused("account_readback_invalid")
				end
				account, pending = readback, prepared.state
			else
				pending = transaction.validate(active)
				if pending == nil then
					return refused("account_readback_invalid")
				end
				if
					pending.displayName ~= displayName
					or pending.realmId ~= choice.realmId
					or pending.peopleId ~= choice.peopleId
					or pending.classId ~= choice.classId
					or pending.appearancePresetId ~= choice.appearancePresetId
				then
					return refused("receipt_conflict")
				end
			end
			if pending == nil then
				return refused("account_readback_invalid")
			end
			local state: CreationState = pending

			local function persist(nextState: CreationState): (boolean, string?)
				local desired, transitionReason = aggregate.transition(account, nextState)
				if desired == nil then
					return false, transitionReason or "account_transition_invalid"
				end
				local saved = repo.compareAndSwapAccount(account, desired)
				if not accepted(saved) or not saved.ok then
					return false, reasonOf(saved, "account_conflict")
				end
				local readback = aggregate.validate(saved.value)
				if readback == nil or not aggregate.equal(readback, desired) then
					return false, "account_readback_invalid"
				end
				account, state = readback, nextState
				return true, nil
			end

			local function clearTerminal(): boolean
				local desired = aggregate.clearTerminal(account)
				if desired == nil then
					return false
				end
				local saved = repo.compareAndSwapAccount(account, desired)
				if not accepted(saved) or not saved.ok then
					return false
				end
				local readback = aggregate.validate(saved.value)
				if readback == nil or not aggregate.equal(readback, desired) then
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
				local live, leaseReason = heldLease(userId, state.operationId)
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

			local function stamp(): { [string]: unknown }
				return {
					operationId = state.operationId,
					fingerprint = state.fingerprint,
					characterId = state.characterId,
					revision = state.revision,
					fence = state.fence,
				}
			end

			local function stamped(field: string): { [string]: unknown }
				local row = stamp()
				row[field] = true
				return row
			end

			local function rollback(reason: string): Outcome<S>
				local phase = state.phase
				if
					phase ~= "prepared"
					and phase ~= "name_owned"
					and phase ~= "profile_prepared"
					and phase ~= "rolling_back"
				then
					return refused(reason)
				end
				if phase ~= "rolling_back" then
					local leaseReason = ensureLease()
					if leaseReason ~= nil then
						return refused(leaseReason)
					end
					local requested = transaction.requestRollback(state, {
						expectedRevision = state.revision,
						expectedFence = state.fence,
						readback = stamped("acknowledged"),
					})
					if not requested.ok or not persist(requested.state) then
						return refused(reason)
					end
				end
				if state.rollbackNeedsNameRelease then
					local leaseReason = ensureLease()
					if leaseReason ~= nil then
						return refused(leaseReason)
					end
					local released = repo.releaseName(state.displayName, state.userId, state.characterId)
					if not accepted(released) or not released.ok then
						return refused(reasonOf(released, reason))
					end
					local releaseReadback = names.validate(released.value)
					if releaseReadback == nil or releaseReadback.claim ~= false then
						return refused("name_readback_invalid")
					end
				end
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local observed = transaction.observeRollback(state, {
					expectedRevision = state.revision,
					expectedFence = state.fence,
					profileReadback = stamped("aborted"),
					nameReadbackReceived = state.rollbackNeedsNameRelease,
					nameReadback = nil,
				})
				if not observed.ok or not persist(observed.state) then
					return refused(reason)
				end
				leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local releasedLease, releaseReason = releaseLease()
				if not releasedLease then
					return refused(releaseReason)
				end
				if not clearTerminal() then
					return refused("account_conflict")
				end
				return refused(reason)
			end

			if state.phase == "prepared" then
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local plan = transaction.plan(state)
				if plan == nil then
					return refused("authority_callback_failed")
				end
				local claimed = repo.claimName(plan.claim)
				if not accepted(claimed) or not claimed.ok then
					local reason = reasonOf(claimed, "name_readback_invalid")
					return if reason == "name_taken" or reason == "revision_exhausted"
						then rollback(reason)
						else refused(reason)
				end
				local claimReadback = names.validate(claimed.value)
				if claimReadback == nil or claimReadback.claim == false then
					return refused("name_readback_invalid")
				end
				leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local observed = transaction.observeName(
					state,
					{ expectedRevision = state.revision, expectedFence = state.fence, readback = claimReadback.claim }
				)
				if not observed.ok then
					return rollback(observed.reason or "account_conflict")
				end
				local persisted, persistReason = persist(observed.state)
				if not persisted then
					return refused(persistReason or "account_conflict")
				end
			end
			if state.phase == "rolling_back" then
				return rollback("creation_aborted")
			end
			if state.phase == "aborted" then
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local released, releaseReason = releaseLease()
				if not released then
					return refused(releaseReason)
				end
				if not clearTerminal() then
					return refused("account_conflict")
				end
				return refused("creation_aborted")
			end
			if state.phase == "name_owned" then
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local observed = transaction.observeProfile(state, {
					expectedRevision = state.revision,
					expectedFence = state.fence,
					readback = stamped("prepared"),
				})
				if not observed.ok then
					return rollback(observed.reason or "account_conflict")
				end
				local persisted, persistReason = persist(observed.state)
				if not persisted then
					return rollback(persistReason or "account_conflict")
				end
			end
			if state.phase == "profile_prepared" then
				local leaseReason = ensureLease()
				if leaseReason ~= nil then
					return refused(leaseReason)
				end
				local plan = transaction.plan(state)
				if plan == nil then
					return refused("authority_callback_failed")
				end
				local rosterOk, nextRoster = pcall(roster.add, account.roster, plan.character)
				if not rosterOk then
					return rollback("roster_conflict")
				end
				local predicted = transaction.observeRoster(state, {
					expectedRevision = state.revision,
					expectedFence = state.fence,
					base = account.roster,
					readback = nextRoster,
				})
				if not predicted.ok then
					return rollback(predicted.reason or "roster_conflict")
				end
				local persisted, persistReason = persist(predicted.state)
				if not persisted then
					return rollback(persistReason or "roster_conflict")
				end
			end
			if state.phase == "committed" then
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
					readback = stamped("released"),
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
				return presented(completed)
			end
			return refused("creation_incomplete")
		end

		local function submit(userId: unknown, request: unknown): Outcome<S>
			local ok, value = pcall(submitUnsafe, userId, request)
			return if ok then value else refused("authority_callback_failed")
		end

		local function lookupUnsafe(userId: unknown, requestValue: unknown): Outcome<S>
			if type(userId) ~= "number" or not whole(userId, 1, MAX_SAFE_INTEGER) then
				return refused("identity_invalid")
			end
			local choice = chosen(requestValue)
			if choice == nil then
				return refused("invalid_authorship")
			end
			local loaded = repo.loadAccount(userId)
			if not accepted(loaded) or not loaded.ok then
				return refused(reasonOf(loaded, "account_readback_invalid"))
			end
			local receipt = aggregate.receiptFor(loaded.value, choice)
			return if receipt == nil then refused("receipt_absent") else presented(receipt)
		end

		local function lookup(userId: unknown, request: unknown): Outcome<S>
			local ok, value = pcall(lookupUnsafe, userId, request)
			return if ok then value else refused("authority_callback_failed")
		end

		local service: Authority<S> = { submit = submit, lookup = lookup }
		return table.freeze(service), nil
	end

	local family: Family<E, S> = {
		ACCOUNT_LEASE_SECONDS = leaseSeconds,
		repository = repository,
		authority = authority,
	}
	return table.freeze(family)
end

export type API = { read create: typeof(create) }
local api: API = { create = create }
return table.freeze(api)
