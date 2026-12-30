--!strict

local Accounts = require("../../../../tools/fixtures/character-accounts")
local CreationHost = require("../../character-creation")
local Result = require("../../../kernel/result")
local Spec = require("../../../../tools/fixtures/spec")
local Value = require("../../../kernel/value")

type Ledger = CreationHost.Ledger<Accounts.Extra>
type Intercept = (string, unknown) -> string?

local function phaseOf(desired: unknown): string
	local row = Value.raw(desired)
	local creation = if row ~= nil then Value.raw(row.activeCreation) else nil
	return if creation ~= nil and type(creation.phase) == "string" then creation.phase else "false"
end

local function accountFaults()
	local faults: { [string]: { reason: string, once: boolean } } = {}
	local calls: { string } = {}
	local control: { intercept: Intercept? } = { intercept = nil }
	local function gate(step: string, desired: unknown): Result.Failure?
		table.insert(calls, step)
		local fault = faults[step]
		if fault ~= nil then
			if fault.once then
				faults[step] = nil
			end
			return Result.fail(fault.reason)
		end
		local reason = if control.intercept ~= nil then control.intercept(step, desired) else nil
		return if reason ~= nil then Result.fail(reason) else nil
	end
	local function gated<T, Args...>(step: string, run: (Args...) -> Result.Result<T>): (Args...) -> Result.Result<T>
		return function(...: Args...): Result.Result<T>
			return gate(step, nil) or run(...)
		end
	end
	local function guard(source: Ledger): Ledger
		return {
			loadAccount = gated("loadAccount:", source.loadAccount),
			compareAndSwapAccount = function(expected: unknown, desired: unknown)
				return gate("compareAndSwapAccount:" .. phaseOf(desired), desired)
					or source.compareAndSwapAccount(expected, desired)
			end,
			claimName = gated("claimName:", source.claimName),
			releaseName = gated("releaseName:", source.releaseName),
			acquireAccountLease = gated("acquireAccountLease:", source.acquireAccountLease),
			releaseAccountLease = gated("releaseAccountLease:", source.releaseAccountLease),
		}
	end
	return {
		calls = calls,
		control = control,
		guard = guard,
		fail = function(step: string, reason: string, once: boolean?)
			faults[step] = { reason = reason, once = once == true }
		end,
		onSecondLease = function(refuse: () -> string?)
			local acquires = 0
			control.intercept = function(step: string): string?
				acquires += if step == "acquireAccountLease:" then 1 else 0
				return if step == "acquireAccountLease:" and acquires == 2 then refuse() else nil
			end
		end,
		loseReply = function(source: Ledger, phase: string)
			local lost = false
			control.intercept = function(step: string, desired: unknown): string?
				if lost or step ~= "compareAndSwapAccount:" .. phase then
					return nil
				end
				lost = true
				Result.unwrap(source.compareAndSwapAccount(Result.unwrap(source.loadAccount(101)), desired))
				return "reply_lost"
			end
		end,
	}
end

local function request(name: string, realmId: string?, classId: string?)
	return {
		name = name,
		realmId = realmId or "red",
		peopleId = "first",
		classId = classId or "fighter",
		appearancePresetId = "preset.first",
	}
end

local function identify(): (string, string)
	return "character.1", "create.1"
end

local function approve(): (boolean, string?)
	return true, nil
end

local function harness()
	local clock = { now = 50 }
	local function now(): number
		return clock.now
	end
	local accounts = Accounts.new(nil, now)
	local faults = accountFaults()
	local repository = faults.guard(accounts.repository)
	local identities = { count = 0 }
	local approval: { verdict: boolean, reason: string? } = { verdict = true, reason = nil }
	local authority = assert(Accounts.family.authority({
		repository = repository,
		now = now,
		identity = function(): (string, string)
			identities.count += 1
			return "character." .. tostring(identities.count), "create." .. tostring(identities.count)
		end,
		approveName = function(_userId: number, _name: string): (boolean, string?)
			return approval.verdict, approval.reason
		end,
	}))
	return {
		accounts = accounts,
		authority = authority,
		repository = repository,
		account = function(): Accounts.State
			return Result.unwrap(accounts.repository.loadAccount(101))
		end,
		create = function()
			return authority.submit(101, request("Example One"))
		end,
		faults = faults,
		calls = faults.calls,
		clock = clock,
		identities = identities,
		approval = approval,
	}
end

local STEPS: { [string]: string } = {
	load = "loadAccount:",
	lease = "acquireAccountLease:",
	claim = "claimName:",
	vacate = "releaseName:",
	release = "releaseAccountLease:",
}

local function trace(steps: string): { string }
	local calls: { string } = {}
	for step in string.gmatch(steps, "%S+") do
		table.insert(calls, STEPS[step] or "compareAndSwapAccount:" .. step)
	end
	return calls
end

local function lease(revision: number, fence: number)
	return {
		schemaVersion = 1,
		userId = 101,
		revision = revision,
		fence = fence,
		sessionId = "create.1",
		acquisitionId = "create.1",
		expiresAtUnix = 230,
	}
end

local function claim(userId: number, characterId: string, displayName: string?, at: number?)
	return {
		displayName = displayName or "Example One",
		userId = userId,
		characterId = characterId,
		claimedAtUnix = at or 50,
		schemaVersion = 1,
	}
end

local function revisioned(account: Accounts.State, revision: number): { [unknown]: unknown }
	return Spec.rawPatch(account, { revision = revision })
end

return table.freeze({
	harness = harness,
	request = request,
	identify = identify,
	approve = approve,
	trace = trace,
	lease = lease,
	claim = claim,
	revisioned = revisioned,
})
