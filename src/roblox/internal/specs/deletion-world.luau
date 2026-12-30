--!strict

local Accounts = require("../../../../tools/fixtures/character-accounts")
local CharacterLease = require("../../../core/identity/character-lease")
local CharacterLeaseStore = require("../../../core/identity/character-lease-store")
local CreationHost = require("../../character-creation")
local Deletion = require("../../character-deletion")
local Result = require("../../../kernel/result")
local Retirement = require("../../../core/identity/retirement")
local Scene = require("../../../../tools/fixtures/persistence/store")
local Value = require("../../../kernel/value")

local family = Deletion.create({
	policy = Accounts.policy,
	account = Accounts.accounts,
	lease = Accounts.leaseRecord,
	leases = Accounts.leases,
	retirement = Retirement.create({
		maxFence = 1000,
		characterIdLimit = 64,
		operationIdLimit = 64,
		fingerprintLimit = 128,
		phaseLimit = 64,
		retiringPhases = { prepared = true, roster_removed = true, name_released = true, lease_released = true },
		restoringPhases = { rolling_back = true, aborted = true },
	}),
	ledgerLimit = 3,
	sealed = function(operationId: string): boolean
		return string.sub(operationId, 1, #Accounts.sealed) == Accounts.sealed
	end,
})

type Ledger = CreationHost.Ledger<Accounts.Extra>
type Intercept = (string, unknown) -> string?

local function phaseOf(desired: unknown): string
	local row = Value.raw(desired)
	if row == nil then
		return "false"
	end
	local deletion = Value.raw(row.activeDeletion)
	if deletion ~= nil and type(deletion.phase) == "string" then
		return deletion.phase
	end
	local creation = Value.raw(row.activeCreation)
	return if creation ~= nil and type(creation.phase) == "string" then creation.phase else "false"
end

local function accountFaults()
	local faults: { [string]: { reason: string, once: boolean } } = {}
	local calls: { string } = {}
	local control: { intercept: Intercept? } = { intercept = nil }
	local function refusal(step: string, desired: unknown): string?
		local fault = faults[step]
		if fault ~= nil then
			if fault.once then
				faults[step] = nil
			end
			return fault.reason
		end
		return if control.intercept ~= nil then control.intercept(step, desired) else nil
	end
	local function gate(step: string, desired: unknown): Result.Failure?
		table.insert(calls, step)
		local reason = refusal(step, desired)
		return if reason ~= nil then Result.fail(reason) else nil
	end
	local function guarded<T, A...>(step: string, run: (A...) -> Result.Result<T>): (A...) -> Result.Result<T>
		return function(...: A...): Result.Result<T>
			return gate(step, nil) or run(...)
		end
	end
	local function guard(source: Ledger): Ledger
		return {
			loadAccount = guarded("loadAccount:", source.loadAccount),
			compareAndSwapAccount = function(expected: unknown, desired: unknown)
				return gate("compareAndSwapAccount:" .. phaseOf(desired), desired)
					or source.compareAndSwapAccount(expected, desired)
			end,
			claimName = guarded("claimName:", source.claimName),
			releaseName = guarded("releaseName:", source.releaseName),
			acquireAccountLease = guarded("acquireAccountLease:", source.acquireAccountLease),
			releaseAccountLease = guarded("releaseAccountLease:", source.releaseAccountLease),
		}
	end
	local function once(target: string, effect: Intercept)
		local armed = true
		control.intercept = function(step: string, desired: unknown): string?
			if not armed or step ~= target then
				return nil
			end
			armed = false
			return effect(step, desired)
		end
	end
	return {
		calls = calls,
		control = control,
		refusal = refusal,
		guard = guard,
		fail = function(step: string, reason: string, once: boolean?)
			faults[step] = { reason = reason, once = once == true }
		end,
		once = once,
		loseReply = function(source: Ledger, phase: string)
			once("compareAndSwapAccount:" .. phase, function(_step: string, desired: unknown): string?
				Result.unwrap(source.compareAndSwapAccount(Result.unwrap(source.loadAccount(101)), desired))
				return "reply_lost"
			end)
		end,
		heal = function()
			table.clear(faults)
		end,
	}
end

local function leaseKeyFor(characterId: string): string
	return "lease/" .. characterId
end

local function tombstoneKeyFor(userId: number): string
	return "deleted/" .. tostring(userId)
end

local function persistenceOver(store: CharacterLeaseStore.Store, clock: () -> number): Deletion.Persistence
	return assert(family.persistence({
		store = store,
		leaseKeyFor = leaseKeyFor,
		tombstoneKeyFor = tombstoneKeyFor,
		clock = clock,
	}))
end

local function harness(prefix: string?)
	local clock = { now = 50 }
	local function now(): number
		return clock.now
	end
	local accounts = Accounts.new()
	local scene = Scene.new(now)
	local faults = accountFaults()
	local repository: Deletion.Repository<Accounts.Extra> = faults.guard(accounts.repository)
	local persistence = persistenceOver(scene.store, now)
	local function leaseRefusal(step: string): CharacterLeaseStore.Refused?
		local reason = faults.refusal(step, nil)
		return if reason ~= nil then { ok = false, value = nil, reason = reason } else nil
	end
	local keeper: Deletion.Persistence = {
		retireCharacter = function(witness: unknown)
			return leaseRefusal("retireCharacter:") or persistence.retireCharacter(witness)
		end,
		restoreCharacter = function(witness: unknown)
			return leaseRefusal("restoreCharacter:") or persistence.restoreCharacter(witness)
		end,
		reconcile = persistence.reconcile,
		entombCharacter = function(userId: unknown, row: unknown)
			local reason = faults.refusal("entombCharacter:", nil)
			local refusal: Deletion.LedgerResult = { ok = false, reason = reason or "", ledger = nil }
			return if reason then refusal else persistence.entombCharacter(userId, row)
		end,
		recentlyDeleted = persistence.recentlyDeleted,
		tombstoneFor = persistence.tombstoneFor,
		exhumeCharacter = persistence.exhumeCharacter,
	}
	local function account(): Accounts.State
		return Result.unwrap(accounts.repository.loadAccount(101))
	end
	local identities = { count = 0 }
	local authority = assert(family.authority({
		repository = repository,
		persistence = keeper,
		now = now,
		identity = function()
			identities.count += 1
			return (prefix or "delete.") .. tostring(identities.count)
		end,
	}))
	return {
		accounts = accounts,
		account = account,
		population = function(): number
			return #account().roster.characters
		end,
		retirement = function(characterId: string): (CharacterLease.Retirement | false)?
			local record = Accounts.leaseRecord.copy(scene.values[leaseKeyFor(characterId)])
			return if record == nil then nil else record.retirement
		end,
		delete = function()
			return authority.submit(101, { characterId = "a" })
		end,
		restore = function()
			return authority.restore(101, { characterId = "a" })
		end,
		listed = function(): { Deletion.Recent }
			return assert(authority.recentlyDeleted(101).entries)
		end,
		rivalClaims = function(): boolean
			return accounts.repository.claimName({
				displayName = "Example One",
				userId = 202,
				characterId = "other.202",
				claimedAtUnix = clock.now,
				schemaVersion = 1,
			}).ok
		end,
		persistence = persistence,
		authority = authority,
		faults = faults,
		calls = faults.calls,
		clock = clock,
		scene = scene,
		identities = identities,
	}
end

local function inhabited(prefix: string?)
	local world = harness(prefix)
	world.accounts.commit(101, "a", "Example One")
	return world
end

export type World = typeof(inhabited())

local STEPS: { [string]: string } = {
	load = "loadAccount:",
	acquire = "acquireAccountLease:",
	release = "releaseAccountLease:",
	claim = "claimName:",
	vacate = "releaseName:",
}

local function steps(names: string): { string }
	local out: { string } = {}
	for name in string.gmatch(names, "%S+") do
		table.insert(out, STEPS[name] or "compareAndSwapAccount:" .. name)
	end
	return out
end

return table.freeze({
	family = family,
	leaseKeyFor = leaseKeyFor,
	tombstoneKeyFor = tombstoneKeyFor,
	persistenceOver = persistenceOver,
	harness = harness,
	inhabited = inhabited,
	steps = steps,
})
