--!strict

local Account = require("../core/identity/account")
local AccountLease = require("../core/identity/account-lease")
local Creation = require("../core/identity/creation")
local Fields = require("../core/internal/fields")
local NameRecord = require("../core/identity/name-record")
local Ops = require("./internal/account-ops")
local Policy = require("../core/identity/policy")
local Read = require("../core/internal/read")
local Result = require("../kernel/result")
local Roster = require("../core/identity/roster")
local Shape = require("../core/internal/shape")
local Transition = require("../core/internal/transition")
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

local REPOSITORY_FIELDS = Fields.set("accounts", "names", "leases", "accountKeyFor", "nameKeyFor", "leaseKeyFor")
local AUTHORITY_FIELDS = Fields.set("repository", "now", "identity", "approveName")
local CATALOG_FIELDS = Fields.set("name", "offered", "present")
local REQUEST_FIELDS = Fields.set("name", "realmId", "peopleId", "classId", "appearancePresetId")
local OPEN_PHASES = Fields.set("prepared", "name_owned", "profile_prepared")
local LEDGER_METHODS = {
	"loadAccount",
	"compareAndSwapAccount",
	"claimName",
	"releaseName",
	"acquireAccountLease",
	"releaseAccountLease",
}

local function store(raw: unknown): boolean
	local row = Value.raw(raw)
	return row ~= nil
		and type(row.updateOutcome) == "function"
		and (row.getUncachedOutcome == nil or type(row.getUncachedOutcome) == "function")
end

local function success<T>(value: T): Result.Success<T>
	return table.freeze(Result.ok(value))
end

local function failure(reason: string?): Result.Failure
	return table.freeze(Result.fail(reason or "repository_failure"))
end

local function update(target: Store, key: string, transform: (unknown) -> unknown): (unknown, string?)
	local outcome = target.updateOutcome(key, transform)
	if not outcome.ok then
		return nil, outcome.reason or "store_failure"
	end
	return outcome.value, nil
end

local function revise(target: Store, key: string, transform: (unknown) -> unknown): (unknown, string?)
	return update(target, key, function(stored: unknown): unknown
		local nextRecord = transform(stored)
		return if nextRecord == nil then stored else nextRecord
	end)
end

local function claimedBy(record: Names, userId: unknown, characterId: unknown): boolean
	local claim = record.claim
	return claim ~= false and claim.userId == userId and claim.characterId == characterId
end

local function unheld(lease: Lease, sessionId: unknown, acquisitionId: unknown, fence: unknown): string?
	if lease.sessionId == false then
		return "lease_absent"
	end
	if lease.sessionId ~= sessionId or lease.acquisitionId ~= acquisitionId or lease.fence ~= fence then
		return "lease_not_owned"
	end
	return if lease.revision >= AccountLease.MAX_REVISION then "revision_exhausted" else nil
end

local function create<E, S>(config: Config<E, S>): Family<E, S>
	local leaseSeconds = config.accountLeaseSeconds or 180
	assert(Ops.owner(leaseSeconds) ~= nil, "character-creation accountLeaseSeconds must be positive")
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
			Value.record(raw, REPOSITORY_FIELDS, true) == nil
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

		local function nameKey(displayName: unknown): string?
			return Ops.keyed(nameKeyFor, Shape.string(displayName))
		end

		local function settled(value: unknown, reason: string?, userId: unknown): Result.Result<Account.Account<E>>
			if reason ~= nil then
				return failure(reason)
			end
			local readback = aggregate.validateStored(value)
			if readback == nil or readback.userId ~= userId then
				return failure("account_readback_invalid")
			end
			return success(readback)
		end

		local function loadAccount(userId: unknown): Result.Result<Account.Account<E>>
			local key = Ops.keyed(accountKeyFor, Ops.owner(userId))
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
			return settled(value, reason, userId)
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
			local key = Ops.keyed(accountKeyFor, Ops.owner(expected.userId))
			if key == nil then
				return failure("identity_invalid")
			end
			local value, reason = update(accounts, key, function(stored: unknown): unknown
				local existing = aggregate.validateStored(revive(stored))
				if existing == nil then
					return stored
				end
				return if aggregate.equalStored(existing, expected) then preserved(existing, desired) else existing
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
			local key = Ops.keyed(accountKeyFor, Ops.owner(userId))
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
			return settled(value, refusal or reason, userId)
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
			return if replaced ~= nil and claimedBy(replaced, requested.userId, requested.characterId)
				then success(replaced)
				else failure("name_taken")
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
			local value, reason = revise(nameStore, key, function(stored: unknown): unknown
				return (names.claim(stored, requested))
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
			if claimedBy(readback, requested.userId, requested.characterId) then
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
			local value, reason = revise(nameStore, key, function(stored: unknown): unknown
				return if stored == nil then empty else (names.release(stored, displayName, userId, characterId))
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
			if claimedBy(readback, userId, characterId) and readback.revision >= names.MAX_REVISION then
				return failure("revision_exhausted")
			end
			return failure("name_not_owned")
		end

		local function leased(
			userId: unknown,
			transform: (unknown) -> unknown,
			refusal: (Lease) -> string?
		): Result.Result<Lease>
			local key = Ops.keyed(leaseKeyFor, Ops.owner(userId))
			if key == nil then
				return failure("identity_invalid")
			end
			local value, reason = revise(leases, key, transform)
			if reason ~= nil then
				return failure(reason)
			end
			local readback = AccountLease.validate(value)
			if readback == nil or readback.userId ~= userId then
				return failure("lease_readback_invalid")
			end
			local refused = refusal(readback)
			return if refused ~= nil then failure(refused) else success(readback)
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
			return leased(userId, function(stored: unknown): unknown
				return (AccountLease.acquire(stored, userId, sessionId, acquisitionId, now, ttl))
			end, function(readback: Lease): string?
				if readback.expiresAtUnix > now then
					if readback.sessionId == sessionId and readback.acquisitionId == acquisitionId then
						return nil
					end
					if readback.sessionId ~= false then
						return "lease_held"
					end
				end
				return if readback.revision >= AccountLease.MAX_REVISION
						or readback.fence >= AccountLease.MAX_FENCE
					then "revision_exhausted"
					else "lease_conflict"
			end)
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
			local function renewed(stored: unknown): (Lease?, string)
				return AccountLease.renew(
					stored,
					userId,
					sessionId,
					acquisitionId,
					expectedRevision,
					expectedFence,
					now,
					ttl
				)
			end
			local _, requestStatus = renewed(nil)
			if
				requestStatus == "invalid"
				or type(expectedRevision) ~= "number"
				or type(now) ~= "number"
				or type(ttl) ~= "number"
			then
				return failure("lease_request_invalid")
			end
			return leased(userId, function(stored: unknown): unknown
				return (renewed(stored))
			end, function(readback: Lease): string?
				if
					readback.sessionId == sessionId
					and readback.acquisitionId == acquisitionId
					and readback.fence == expectedFence
					and readback.revision == expectedRevision + 1
					and readback.expiresAtUnix == now + ttl
				then
					return nil
				end
				return unheld(readback, sessionId, acquisitionId, expectedFence)
					or if readback.expiresAtUnix <= now then "lease_expired" else "lease_stale"
			end)
		end

		local function releaseAccountLease(
			userId: unknown,
			sessionId: unknown,
			acquisitionId: unknown,
			expectedRevision: unknown,
			expectedFence: unknown
		): Result.Result<Lease>
			local function released(stored: unknown): (Lease?, string)
				return AccountLease.release(stored, userId, sessionId, acquisitionId, expectedRevision, expectedFence)
			end
			local _, requestStatus = released(nil)
			if requestStatus == "invalid" or type(expectedRevision) ~= "number" then
				return failure("lease_request_invalid")
			end
			return leased(userId, function(stored: unknown): unknown
				return (released(stored))
			end, function(readback: Lease): string?
				if
					readback.sessionId == false
					and readback.revision == expectedRevision + 1
					and readback.fence == expectedFence
				then
					return nil
				end
				return unheld(readback, sessionId, acquisitionId, expectedFence) or "lease_stale"
			end)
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
			Value.record(raw, AUTHORITY_FIELDS, true) == nil
			or Value.hasMetatable(raw.repository)
			or not Ops.methods(raw.repository, LEDGER_METHODS)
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
		local repo, now, identity, approveName = raw.repository, raw.now, raw.identity, raw.approveName
		local normalize = catalog.name
			or function(name: string): string?
				local ok, normalized = config.policy.validateName(name)
				return if ok then normalized else nil
			end
		local ledger = Ops.ledger({
			repository = repo,
			validate = aggregate.validate,
			equal = aggregate.equal,
			validateName = names.validate,
			strict = true,
			now = now,
			leaseSeconds = leaseSeconds,
		})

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
			return Read.from(Value.record(requestValue, REQUEST_FIELDS, true), function(request): Choice
				local need = Read.need
				local name = need(Shape.string(request.name))
				local choice = {
					realmId = need(Shape.string(request.realmId)),
					peopleId = need(Shape.string(request.peopleId)),
					classId = need(Shape.string(request.classId)),
					appearancePresetId = need(Shape.string(request.appearancePresetId)),
					displayName = need(Shape.string(normalize(name))),
				}
				return table.freeze(choice)
			end)
		end

		local function submitted(need: Ops.Need, stop: Ops.Stop, rawUserId: unknown, requestValue: unknown): Outcome<S>
			local userId = need(Ops.owner(rawUserId), "identity_invalid")
			local choice = need(chosen(requestValue), "invalid_authorship")
			if catalog.offered(choice) ~= true then
				return refused("invalid_authorship")
			end
			local approved, moderationReason = approveName(userId, choice.displayName)
			if approved ~= true then
				return refused(moderationReason or "name_filter_unavailable")
			end
			local account = need(ledger.load(userId))
			local active = account.activeCreation
			local live: Ops.Live<E, CreationState>
			if active == false then
				local replay = aggregate.receiptFor(account, choice)
				if replay ~= nil then
					return presented(replay)
				end
				local characterId, operationId = identity()
				if type(characterId) ~= "string" or type(operationId) ~= "string" then
					return refused("identity_generation_failed")
				end
				local lease = need(ledger.acquire(userId, operationId))
				local prepared = transaction.prepare(nil, {
					userId = userId,
					operationId = operationId,
					characterId = characterId,
					displayName = choice.displayName,
					realmId = choice.realmId,
					peopleId = choice.peopleId,
					classId = choice.classId,
					appearancePresetId = choice.appearancePresetId,
					createdAtUnix = now(),
					fence = lease.fence,
					leaseRevision = lease.revision,
				})
				if not prepared.ok then
					return refused(prepared.reason)
				end
				local desired = need(aggregate.transition(account, prepared.state))
				live = { account = need(ledger.swap(account, desired)), state = prepared.state }
			else
				local pending = need(transaction.validate(active), "account_readback_invalid")
				if
					pending.displayName ~= choice.displayName
					or pending.realmId ~= choice.realmId
					or pending.peopleId ~= choice.peopleId
					or pending.classId ~= choice.classId
					or pending.appearancePresetId ~= choice.appearancePresetId
				then
					return refused("receipt_conflict")
				end
				live = { account = account, state = pending }
			end

			local saga = Ops.saga({
				userId = userId,
				ledger = ledger,
				live = live,
				held = function(state: CreationState): Transition.Phased
					return state
				end,
				open = OPEN_PHASES,
				transition = aggregate.transition,
				clear = aggregate.clearTerminal,
				takeover = transaction.takeover,
				requestRollback = transaction.requestRollback,
				need = need,
				stop = stop,
			})

			local function rollback(reason: string?)
				if reason == nil then
					return
				end
				saga.rollback(reason, function()
					local state = live.state
					if state.rollbackNeedsNameRelease then
						saga.lease()
						stop(ledger.vacate(state.displayName, state.userId, state.characterId, reason))
					end
				end, function(): Creation.Result
					return transaction.observeRollback(
						live.state,
						saga.event({
							profileReadback = saga.stamped("aborted"),
							nameReadbackReceived = live.state.rollbackNeedsNameRelease,
						})
					)
				end)
				saga.unwind(reason)
			end

			if live.state.phase == "prepared" then
				saga.lease()
				local plan = need(transaction.plan(live.state), "authority_callback_failed")
				local claimed, claimReason = Ops.valueOf(repo.claimName(plan.claim), true, "name_readback_invalid")
				if claimReason == "name_taken" or claimReason == "revision_exhausted" then
					rollback(claimReason)
				end
				stop(claimReason)
				local claim = need(names.validate(claimed), "name_readback_invalid").claim
				if claim == false then
					return refused("name_readback_invalid")
				end
				saga.lease()
				local observed = transaction.observeName(live.state, saga.event({ readback = claim }))
				rollback(observed.reason)
				stop(saga.apply(observed))
			end
			if live.state.phase == "rolling_back" then
				rollback("creation_aborted")
			end
			if live.state.phase == "aborted" then
				saga.unwind("creation_aborted")
			end
			if live.state.phase == "name_owned" then
				saga.lease()
				rollback(saga.apply(transaction.observeProfile(live.state, saga.receipt("prepared"))))
			end
			if live.state.phase == "profile_prepared" then
				saga.lease()
				local plan = need(transaction.plan(live.state), "authority_callback_failed")
				local base = live.account.roster
				local rosterOk, nextRoster = pcall(roster.add, base, plan.character)
				if not rosterOk then
					rollback("roster_conflict")
				end
				local event = saga.event({ base = base, readback = nextRoster })
				rollback(saga.apply(transaction.observeRoster(live.state, event)))
			end
			if live.state.phase == "committed" then
				saga.lease()
				saga.release()
				stop(saga.apply(transaction.observeLeaseRelease(live.state, saga.receipt("released"))))
			end
			if live.state.phase == "lease_released" then
				saga.clear()
				return presented(live.state)
			end
			return refused("creation_incomplete")
		end

		local function submit(userId: unknown, request: unknown): Outcome<S>
			return Ops.attempt(
				refused,
				"authority_callback_failed",
				function(need: Ops.Need, stop: Ops.Stop): Outcome<S>
					return submitted(need, stop, userId, request)
				end
			)
		end

		local function lookup(userId: unknown, request: unknown): Outcome<S>
			return Ops.attempt(
				refused,
				"authority_callback_failed",
				function(need: Ops.Need, stop: Ops.Stop): Outcome<S>
					local owner = need(Ops.owner(userId), "identity_invalid")
					local choice = need(chosen(request), "invalid_authorship")
					local loaded, reason = Ops.valueOf(repo.loadAccount(owner), true, "account_readback_invalid")
					stop(reason)
					return presented(need(aggregate.receiptFor(loaded, choice), "receipt_absent"))
				end
			)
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
