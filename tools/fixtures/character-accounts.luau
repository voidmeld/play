--!strict

local Account = require("../../src/core/identity/account")
local AccountLease = require("../../src/core/identity/account-lease")
local Creation = require("../../src/core/identity/creation")
local NameRecord = require("../../src/core/identity/name-record")
local Policy = require("./identity")
local Result = require("../../src/kernel/result")
local Roster = require("../../src/core/identity/roster")
local Value = require("../../src/kernel/value")

export type Extra = { note: string }
export type State = Account.Account<Extra>

local creation = Creation.create(Policy)
local names = NameRecord.create(Policy)
local roster = Roster.create(Policy)
local accounts = Account.create(Policy, {
	fields = { note = true },
	project = function(base: Account.Base, raw: unknown): State?
		local fields = Value.raw(raw)
		local note = if fields == nil then nil else fields.note
		if note ~= nil and type(note) ~= "string" then
			return nil
		end
		return {
			schemaVersion = base.schemaVersion,
			userId = base.userId,
			revision = base.revision,
			roster = base.roster,
			profiles = base.profiles,
			pendingProfile = base.pendingProfile,
			activeCreation = base.activeCreation,
			activeDeletion = base.activeDeletion,
			receipts = base.receipts,
			note = note or "kept",
		}
	end,
})

local function stepped(result: Creation.Result): Creation.State
	assert(result.ok, result.reason)
	return result.state
end

local function new()
	local accountRows: { [number]: unknown } = {}
	local nameRows: { [string]: unknown } = {}
	local leaseRows: { [number]: unknown } = {}

	local function loadAccount(userId: unknown): Result.Result<State>
		if type(userId) ~= "number" then
			return Result.fail("identity_invalid")
		end
		local stored = accountRows[userId]
		local account = if stored == nil then accounts.empty(userId) else accounts.validateStored(stored)
		if account == nil then
			return Result.fail("account_readback_invalid")
		end
		accountRows[userId] = account
		return Result.ok(account)
	end

	local function compareAndSwapAccount(expectedRaw: unknown, desiredRaw: unknown): Result.Result<State>
		local expected = accounts.validateStored(expectedRaw)
		local desired = accounts.validateStored(desiredRaw)
		if expected == nil or desired == nil or desired.revision ~= expected.revision + 1 then
			return Result.fail("account_transition_invalid")
		end
		local existing = accounts.validateStored(accountRows[expected.userId])
		if existing == nil or not accounts.equalStored(existing, expected) then
			return Result.fail("account_conflict")
		end
		accountRows[expected.userId] = desired
		return Result.ok(desired)
	end

	local function nameKey(displayName: unknown): string?
		local key = Policy.registryKey(displayName)
		return key
	end

	local function claimName(requested: unknown): Result.Result<NameRecord.Record>
		local row = Value.raw(requested)
		local key = if row == nil then nil else nameKey(row.displayName)
		if type(key) ~= "string" then
			return Result.fail("name_claim_invalid")
		end
		local claimed = names.claim(nameRows[key], requested)
		if claimed == nil then
			return Result.fail("name_claim_invalid")
		end
		nameRows[key] = claimed
		local claim = claimed.claim
		if
			type(claim) ~= "table"
			or row == nil
			or claim.userId ~= row.userId
			or claim.characterId ~= row.characterId
		then
			return Result.fail("name_taken")
		end
		return Result.ok(claimed)
	end

	local function releaseName(
		displayName: unknown,
		userId: unknown,
		characterId: unknown
	): Result.Result<NameRecord.Record>
		local key = nameKey(displayName)
		if key == nil then
			return Result.fail("name_release_invalid")
		end
		local current = nameRows[key] or names.empty(displayName)
		local released = names.release(current, displayName, userId, characterId)
		local record = names.validate(released or current)
		if record == nil then
			return Result.fail("name_readback_invalid")
		end
		nameRows[key] = record
		if record.claim ~= false then
			return Result.fail("name_not_owned")
		end
		return Result.ok(record)
	end

	local function acquireAccountLease(
		userId: unknown,
		sessionId: unknown,
		acquisitionId: unknown,
		now: unknown,
		ttl: unknown
	): Result.Result<AccountLease.Lease>
		if type(userId) ~= "number" or type(now) ~= "number" then
			return Result.fail("lease_request_invalid")
		end
		local nextRecord = AccountLease.acquire(leaseRows[userId], userId, sessionId, acquisitionId, now, ttl)
		local readback = AccountLease.validate(nextRecord or leaseRows[userId])
		if readback == nil then
			return Result.fail("lease_request_invalid")
		end
		leaseRows[userId] = readback
		if
			readback.sessionId == sessionId
			and readback.acquisitionId == acquisitionId
			and readback.expiresAtUnix > now
		then
			return Result.ok(readback)
		end
		return Result.fail(if readback.sessionId ~= false then "lease_held" else "lease_conflict")
	end

	local function releaseAccountLease(
		userId: unknown,
		sessionId: unknown,
		acquisitionId: unknown,
		expectedRevision: unknown,
		expectedFence: unknown
	): Result.Result<AccountLease.Lease>
		if type(userId) ~= "number" or type(expectedRevision) ~= "number" then
			return Result.fail("lease_request_invalid")
		end
		local nextRecord =
			AccountLease.release(leaseRows[userId], userId, sessionId, acquisitionId, expectedRevision, expectedFence)
		local readback = AccountLease.validate(nextRecord or leaseRows[userId])
		if readback == nil then
			return Result.fail("lease_readback_invalid")
		end
		leaseRows[userId] = readback
		if readback.sessionId == false and readback.revision == expectedRevision + 1 then
			return Result.ok(readback)
		end
		return Result.fail(if readback.sessionId == false then "lease_absent" else "lease_not_owned")
	end

	local commits = 0
	local function begin(userId: number, characterId: string, displayName: string, realmId: string?)
		commits += 1
		local current = Result.unwrap(loadAccount(userId))
		local state = stepped(creation.prepare(nil, {
			userId = userId,
			operationId = "create." .. tostring(commits),
			characterId = characterId,
			displayName = displayName,
			realmId = realmId or "red",
			peopleId = "first",
			classId = "fighter",
			appearancePresetId = "preset.first",
			createdAtUnix = 10,
			fence = commits,
			leaseRevision = commits,
		}))
		local value = assert(accounts.transition(current, state))
		accountRows[userId] = value
		return value, state
	end

	local function commit(userId: number, characterId: string, displayName: string, realmId: string?)
		local value, state = begin(userId, characterId, displayName, realmId)
		local claim = assert(creation.plan(state)).claim
		assert(claimName(claim).ok, "name claim refused")
		state = stepped(creation.observeName(state, {
			expectedRevision = state.revision,
			expectedFence = state.fence,
			readback = claim,
		}))
		value = assert(accounts.transition(value, state))
		state = stepped(creation.observeProfile(state, {
			expectedRevision = state.revision,
			expectedFence = state.fence,
			readback = {
				operationId = state.operationId,
				fingerprint = state.fingerprint,
				characterId = state.characterId,
				revision = state.revision,
				fence = state.fence,
				prepared = true,
			},
		}))
		value = assert(accounts.transition(value, state))
		local base = value.roster
		state = stepped(creation.observeRoster(state, {
			expectedRevision = state.revision,
			expectedFence = state.fence,
			base = base,
			readback = roster.add(base, assert(creation.plan(state)).character),
		}))
		value = assert(accounts.transition(value, state))
		state = stepped(creation.observeLeaseRelease(state, {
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
		}))
		value = assert(accounts.transition(value, state))
		accountRows[userId] = assert(accounts.clearTerminal(value))
	end

	return {
		repository = {
			loadAccount = loadAccount,
			compareAndSwapAccount = compareAndSwapAccount,
			claimName = claimName,
			releaseName = releaseName,
			acquireAccountLease = acquireAccountLease,
			releaseAccountLease = releaseAccountLease,
		},
		commit = commit,
		begin = begin,
		accountRows = accountRows,
		nameRows = nameRows,
		leaseRows = leaseRows,
	}
end

return table.freeze({ accounts = accounts, policy = Policy, new = new })
