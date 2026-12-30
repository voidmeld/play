--!strict

local Account = require("../../core/identity/account")
local AccountLease = require("../../core/identity/account-lease")
local Codec = require("../../kernel/codec")
local Fields = require("../../core/internal/fields")
local NameRecord = require("../../core/identity/name-record")
local Ops = require("./account-ops")
local Result = require("../../kernel/result")
local Shape = require("../../core/internal/shape")
local Value = require("../../kernel/value")

type Lease = AccountLease.Lease
type Names = NameRecord.Record
type Claim = NameRecord.Claim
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
export type RepositoryDependencies = {
	read accounts: Store,
	read names: Store,
	read leases: Store,
	read accountKeyFor: (number) -> string?,
	read nameKeyFor: (string) -> string?,
	read leaseKeyFor: (number) -> string?,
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
type Transform = (unknown) -> unknown
type Revision = (unknown) -> ...unknown
export type Rules<E> = {
	read account: AccountKernel<E>,
	read revive: Transform?,
	read upgrade: ((Account.Account<E>) -> unknown)?,
	read preserve: ((Account.Account<E>, Account.Account<E>) -> unknown)?,
}
type NameRules = typeof(NameRecord.create(...))

local HOST_FIELDS = Fields.set("accounts", "names", "leases", "accountKeyFor", "nameKeyFor", "leaseKeyFor")

local function usable(raw: unknown): boolean
	local store = Value.raw(raw)
	return store ~= nil
		and type(store.updateOutcome) == "function"
		and (store.getUncachedOutcome == nil or type(store.getUncachedOutcome) == "function")
end

local function failure(reason: string?): Result.Failure
	return table.freeze(Result.fail(reason or "repository_failure"))
end

local function attempt<T>(run: (Ops.Need, Ops.Stop) -> T): Result.Result<T>
	return Ops.attempt(failure, nil, function(need: Ops.Need, stop: Ops.Stop): Result.Result<T>
		return table.freeze(Result.ok(run(need, stop)))
	end)
end

local function update(target: Store, key: string, transform: Transform): (unknown, string?)
	local outcome = target.updateOutcome(key, transform)
	if not outcome.ok then
		return nil, outcome.reason or "store_failure"
	end
	return outcome.value, nil
end

local function revise(target: Store, key: string, revision: Revision): (unknown, string?)
	return update(target, key, function(stored: unknown): unknown
		local nextRecord = revision(stored)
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

local function accountStore<E>(host: RepositoryDependencies, rules: Rules<E>)
	local accounts, accountKeyFor = host.accounts, host.accountKeyFor
	local account, upgrade, preserve = rules.account, rules.upgrade, rules.preserve
	local revive = rules.revive or function(raw: unknown): unknown
		return raw
	end

	local function same(left: unknown, right: unknown): boolean
		return Codec.equalData(left, right) or account.equalStored(left, right)
	end

	local function preserved(existing: Account.Account<E>, desired: Account.Account<E>): Account.Account<E>?
		return if preserve == nil then desired else account.validateStored(preserve(existing, desired))
	end

	local function settled(need: Ops.Need, value: unknown, userId: unknown): Account.Account<E>
		local readback = account.validateStored(value)
		local owned = readback ~= nil and readback.userId == userId
		return need(if owned then readback else nil, "account_readback_invalid")
	end

	local function load(userId: unknown): Result.Result<Account.Account<E>>
		return attempt(function(need, stop): Account.Account<E>
			local key = need(Ops.keyed(accountKeyFor, Ops.owner(userId)), "identity_invalid")
			local read = accounts.getUncachedOutcome
			if read ~= nil then
				local snapshot = read(key)
				stop(if snapshot.ok then nil else snapshot.reason or "repository_failure")
				local found = account.validateStored(snapshot.value)
				if found ~= nil and found.userId == userId and (upgrade == nil or upgrade(found) == nil) then
					return found
				end
			end
			local value, reason = update(accounts, key, function(stored: unknown): unknown
				if stored == nil then
					return account.empty(userId)
				end
				local existing = account.validateStored(revive(stored))
				if existing == nil or existing.userId ~= userId then
					return stored
				end
				local upgraded = if upgrade == nil then nil else upgrade(existing)
				return if upgraded == nil then existing else account.validateStored(upgraded)
			end)
			stop(reason)
			return settled(need, value, userId)
		end)
	end

	local function swap(expectedRaw: unknown, desiredRaw: unknown): Result.Result<Account.Account<E>>
		return attempt(function(need, stop): Account.Account<E>
			local expected = need(account.validateStored(expectedRaw), "account_transition_invalid")
			local desired = need(account.validateStored(desiredRaw), "account_transition_invalid")
			if
				expected.userId ~= desired.userId
				or expected.revision >= account.MAX_REVISION
				or desired.revision ~= expected.revision + 1
			then
				stop("account_transition_invalid")
			end
			local key = need(Ops.keyed(accountKeyFor, Ops.owner(expected.userId)), "identity_invalid")
			local value, reason = update(accounts, key, function(stored: unknown): unknown
				local existing = account.validateStored(revive(stored))
				if existing == nil then
					return stored
				end
				return if same(existing, expected) then preserved(existing, desired) else existing
			end)
			stop(if reason == "callback_cancelled" then "account_conflict" else reason)
			local readback = need(account.validateStored(value), "account_readback_invalid")
			local wanted = need(preserved(expected, desired), "account_conflict")
			stop(if same(readback, wanted) then nil else "account_conflict")
			return readback
		end)
	end

	local function amend(userId: unknown, change: Amend): Result.Result<Account.Account<E>>
		return attempt(function(need, stop): Account.Account<E>
			local key = need(Ops.keyed(accountKeyFor, Ops.owner(userId)), "identity_invalid")
			stop(if type(change) == "function" then nil else "amendment_invalid")
			local refusal: string? = nil
			local value, reason = update(accounts, key, function(stored: unknown): unknown
				local desired, rejected = change(revive(stored))
				refusal = rejected
				return desired
			end)
			stop(refusal or reason)
			return settled(need, value, userId)
		end)
	end

	return { load = load, swap = swap, amend = amend }
end

local function nameStore<E>(
	host: RepositoryDependencies,
	names: NameRules,
	load: (unknown) -> Result.Result<Account.Account<E>>
)
	local store = host.names

	local function keyOf(displayName: unknown): string?
		return Ops.keyed(host.nameKeyFor, Shape.string(displayName))
	end

	local function replaced(need: Ops.Need, stop: Ops.Stop, key: string, found: Names, requested: Claim): Names
		local previous = need(found.claim or nil, "name_taken")
		stop(if previous.userId == requested.userId then nil else "name_taken")
		local loaded, refusal = Ops.valueOf(load(requested.userId), false, "repository_failure")
		local account = need(loaded, refusal)
		local pending = account.activeCreation
		if
			pending == false
			or pending.phase ~= "prepared"
			or pending.characterId ~= requested.characterId
			or pending.displayName ~= requested.displayName
			or pending.createdAtUnix ~= requested.claimedAtUnix
		then
			stop("name_taken")
		end
		for _, character in account.roster.characters do
			if character.characterId == previous.characterId or keyOf(character.displayName) == key then
				stop("name_taken")
			end
		end
		local value, reason = update(store, key, function(stored: unknown): unknown
			if not names.equal(stored, found) then
				return stored
			end
			local released, status = names.release(stored, previous.displayName, previous.userId, previous.characterId)
			if status ~= "released" then
				return stored
			end
			local claimed, claimStatus = names.claim(released, requested)
			return if claimStatus == "claimed" then claimed else stored
		end)
		stop(reason)
		local record = need(names.validate(value), "name_taken")
		stop(if claimedBy(record, requested.userId, requested.characterId) then nil else "name_taken")
		return record
	end

	local function claim(requestedRaw: unknown): Result.Result<Names>
		return attempt(function(need, stop): Names
			local proposal, status = names.claim(nil, requestedRaw)
			local proposed = need(if status == "claimed" then proposal else nil, "name_claim_invalid")
			local requested = need(proposed.claim or nil, "name_claim_invalid")
			local key = need(keyOf(requested.displayName), "identity_invalid")
			local value, reason = revise(store, key, function(stored: unknown): unknown
				return (names.claim(stored, requested))
			end)
			if reason ~= nil then
				local read = store.getUncachedOutcome
				local snapshot = if read ~= nil then read(key) else nil
				value = if snapshot ~= nil and snapshot.ok then snapshot.value else nil
			end
			local record = names.validate(value)
			local matching = record ~= nil and record.registryKey == proposed.registryKey
			local readback = need(if matching then record else nil, reason or "name_readback_invalid")
			if claimedBy(readback, requested.userId, requested.characterId) then
				return readback
			end
			stop(reason)
			if readback.claim == false and readback.revision >= names.MAX_REVISION then
				stop("revision_exhausted")
			end
			return replaced(need, stop, key, readback, requested)
		end)
	end

	local function release(displayName: unknown, userId: unknown, characterId: unknown): Result.Result<Names>
		return attempt(function(need, stop): Names
			local empty = need(names.empty(displayName), "name_release_invalid")
			local _, preflight = names.release(empty, displayName, userId, characterId)
			stop(if preflight == "invalid" then "name_release_invalid" else nil)
			local key = need(keyOf(displayName), "identity_invalid")
			local value, reason = revise(store, key, function(stored: unknown): unknown
				return if stored == nil then empty else (names.release(stored, displayName, userId, characterId))
			end)
			stop(reason)
			local readback = need(names.validate(value), "name_readback_invalid")
			if readback.claim ~= false then
				local exhausted = claimedBy(readback, userId, characterId) and readback.revision >= names.MAX_REVISION
				stop(if exhausted then "revision_exhausted" else "name_not_owned")
			end
			return readback
		end)
	end

	return { claim = claim, release = release }
end

local function leaseStore(host: RepositoryDependencies)
	local function leased(userId: unknown, advance: Revision, refusal: (Lease) -> string?): Result.Result<Lease>
		return attempt(function(need, stop): Lease
			local key = need(Ops.keyed(host.leaseKeyFor, Ops.owner(userId)), "identity_invalid")
			local value, reason = revise(host.leases, key, advance)
			stop(reason)
			local readback = need(AccountLease.validate(value), "lease_readback_invalid")
			stop(if readback.userId == userId then refusal(readback) else "lease_readback_invalid")
			return readback
		end)
	end

	local function acquire(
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
		return leased(userId, function(stored: unknown): ...unknown
			return AccountLease.acquire(stored, userId, sessionId, acquisitionId, now, ttl)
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

	local function renew(
		userId: unknown,
		sessionId: unknown,
		acquisitionId: unknown,
		revision: unknown,
		fence: unknown,
		now: unknown,
		ttl: unknown
	): Result.Result<Lease>
		local function renewed(stored: unknown): (Lease?, string)
			return AccountLease.renew(stored, userId, sessionId, acquisitionId, revision, fence, now, ttl)
		end
		local _, requestStatus = renewed(nil)
		if
			requestStatus == "invalid"
			or type(revision) ~= "number"
			or type(now) ~= "number"
			or type(ttl) ~= "number"
		then
			return failure("lease_request_invalid")
		end
		return leased(userId, renewed, function(readback: Lease): string?
			if
				readback.sessionId == sessionId
				and readback.acquisitionId == acquisitionId
				and readback.fence == fence
				and readback.revision == revision + 1
				and readback.expiresAtUnix == now + ttl
			then
				return nil
			end
			return unheld(readback, sessionId, acquisitionId, fence)
				or if readback.expiresAtUnix <= now then "lease_expired" else "lease_stale"
		end)
	end

	local function release(
		userId: unknown,
		sessionId: unknown,
		acquisitionId: unknown,
		revision: unknown,
		fence: unknown
	): Result.Result<Lease>
		local function released(stored: unknown): (Lease?, string)
			return AccountLease.release(stored, userId, sessionId, acquisitionId, revision, fence)
		end
		local _, requestStatus = released(nil)
		if requestStatus == "invalid" or type(revision) ~= "number" then
			return failure("lease_request_invalid")
		end
		return leased(userId, released, function(readback: Lease): string?
			if readback.sessionId == false and readback.revision == revision + 1 and readback.fence == fence then
				return nil
			end
			return unheld(readback, sessionId, acquisitionId, fence) or "lease_stale"
		end)
	end

	return { acquire = acquire, renew = renew, release = release }
end

local function accepts(raw: RepositoryDependencies): boolean
	return Value.record(raw, HOST_FIELDS, true) ~= nil
		and usable(raw.accounts)
		and usable(raw.names)
		and usable(raw.leases)
		and type(raw.accountKeyFor) == "function"
		and type(raw.nameKeyFor) == "function"
		and type(raw.leaseKeyFor) == "function"
end

local function create<E>(raw: RepositoryDependencies, rules: Rules<E>, names: NameRules): Repository<E>
	local host = table.clone(raw)
	local accounts = accountStore(host, rules)
	local claims = nameStore(host, names, accounts.load)
	local leases = leaseStore(host)
	local repository: Repository<E> = {
		loadAccount = accounts.load,
		compareAndSwapAccount = accounts.swap,
		amendAccount = accounts.amend,
		claimName = claims.claim,
		releaseName = claims.release,
		acquireAccountLease = leases.acquire,
		renewAccountLease = leases.renew,
		releaseAccountLease = leases.release,
	}
	return table.freeze(repository)
end

return table.freeze({ accepts = accepts, create = create })
