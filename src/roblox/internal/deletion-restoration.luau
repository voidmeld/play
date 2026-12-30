--!strict

local Account = require("../../core/identity/account")
local AccountLease = require("../../core/identity/account-lease")
local Ledgers = require("./deletion-ledger")
local NameRecord = require("../../core/identity/name-record")
local Ops = require("./account-ops")
local Persistence = require("./deletion-persistence")
local Policy = require("../../core/identity/policy")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")

type Lease = AccountLease.Lease
type Names = NameRecord.Record
type Debt = {
	read operationId: string,
	read characterId: string,
	read displayName: string,
	active: boolean,
	uncertain: boolean,
}
export type Repository<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read compareAndSwapAccount: (unknown, unknown) -> Result.Result<Account.Account<E>>,
	read claimName: (unknown) -> Result.Result<Names>,
	read releaseName: (unknown, unknown, unknown) -> Result.Result<Names>,
	read acquireAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
	read releaseAccountLease: (unknown, unknown, unknown, unknown, unknown) -> Result.Result<Lease>,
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
export type Host<E> = {
	read policy: Policy.Policy,
	read account: AccountKernel<E>,
	read accounts: Ops.Ledger<E>,
	read repository: Repository<E>,
	read validateName: (unknown) -> Names?,
	read persistence: Persistence.Persistence,
	read sealed: (string) -> boolean,
	read now: () -> number,
	read identify: () -> string?,
}

local FENCE_ATTEMPTS = 3

local function lifted(keeper: Persistence.Persistence, userId: number, characterId: string): string?
	local reason = Ops.refusal(keeper.exhumeCharacter(userId, characterId), "tombstone_write_failed")
	return if reason == "tombstone_absent" then nil else reason
end

local function create<E>(host: Host<E>)
	local aggregate, accounts, keeper, now = host.account, host.accounts, host.persistence, host.now
	local owed: { [number]: { [string]: Debt } } = {}

	local function appended(current: Account.Account<E>, tomb: Ledgers.Tombstone): (Account.Account<E>?, string?)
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
		fields.roster =
			{ schemaVersion = current.roster.schemaVersion, userId = current.userId, characters = characters }
		fields.profiles = profiles
		fields.receipts = receipts
		fields.pendingProfile = false
		fields.activeCreation = false
		fields.activeDeletion = false
		local value = aggregate.validate(fields)
		return value, if value == nil then "roster_conflict" else nil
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

	local function restore(need: Ops.Need, stop: Ops.Stop, userId: number, characterId: string): (string, string)
		stop(if not repayAll(userId) then "name_release_pending" else nil)
		local account = need(accounts.load(userId))
		stop(if account.activeCreation ~= false then "creation_in_progress" else nil)
		stop(if account.activeDeletion ~= false then "deletion_in_progress" else nil)
		local held = keeper.tombstoneFor(userId, characterId)
		local tomb = need(if Ops.accepted(held) then held.tombstone else nil, Ops.reasonOf(held, "tombstone_absent"))
		stop(if host.sealed(tomb.operationId) then "tombstone_sealed" else nil)
		local displayName = tomb.character.displayName
		local rostered = Ops.indexOf(account.roster.characters, tomb.characterId) ~= nil
		local desired: Account.Account<E>? = if rostered then nil else need(appended(account, tomb))
		local operationId = need(host.identify(), "identity_generation_failed")
		local leased = need(accounts.acquire(userId, operationId))
		local debt: Debt = {
			operationId = operationId,
			characterId = tomb.characterId,
			displayName = displayName,
			active = true,
			uncertain = false,
		}
		local debts = owed[userId] or {}
		debts[operationId], owed[userId] = debt, debts
		local function reclaim(): string?
			local claimed, claimReason = Ops.valueOf(
				host.repository.claimName({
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
			local named = host.validateName(claimed)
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
			stop(if ran then reason else "authority_callback_failed")
		end
		forgive(userId, debt)
		if reason == nil then
			reason = lifted(keeper, userId, tomb.characterId)
		end
		local released, releaseReason = accounts.release(userId, operationId, leased.revision, leased.fence)
		stop(reason)
		need(if released then true else nil, releaseReason)
		return tomb.characterId, displayName
	end

	return repayAll, restore
end

return table.freeze({ create = create, lifted = lifted })
