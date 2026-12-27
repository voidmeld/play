--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local CharacterLease = require("../core/identity/character-lease")
local CharacterLeaseStore = require("../core/identity/character-lease-store")
local Deletion = require("./character-deletion")
local Result = require("../kernel/result")
local Retirement = require("../core/identity/retirement")
local Scene = require("../../tools/fixtures/persistence/store")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Fault = (string, unknown) -> string?

local DAY = 86400
local SEALED = "sealed:"
local leaseRecords = CharacterLease.create({
	schemaVersion = 1,
	maxRevision = 1000000000,
	maxTime = 1000000000000,
	maxFence = 1000000000,
	characterIdLimit = 128,
	zoneIdLimit = 64,
	sessionIdLimit = 128,
	acquisitionIdLimit = 128,
	operationIdLimit = 128,
	fingerprintLimit = 2048,
	migrate = function(raw: unknown): unknown
		return raw
	end,
})
local leases = CharacterLeaseStore.create({ record = leaseRecords, identityLimit = 128, zoneIdLimit = 64 })
local family = Deletion.create({
	policy = Accounts.policy,
	account = Accounts.accounts,
	lease = leaseRecords,
	leases = leases,
	retirement = Retirement.create({
		maxFence = 1000000000,
		characterIdLimit = 128,
		operationIdLimit = 128,
		fingerprintLimit = 2048,
		phaseLimit = 64,
		retiringPhases = { prepared = true, roster_removed = true, name_released = true, lease_released = true },
		restoringPhases = { rolling_back = true, aborted = true },
	}),
	ledgerLimit = 3,
	sealed = function(operationId: string): boolean
		return string.sub(operationId, 1, #SEALED) == SEALED
	end,
})
local RETENTION = family.RETENTION_SECONDS

local function leaseKeyFor(characterId: string): string
	return "lease/" .. characterId
end

local function tombstoneKeyFor(userId: number): string
	return "deleted/" .. tostring(userId)
end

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
	if creation ~= nil and type(creation.phase) == "string" then
		return "creation." .. creation.phase
	end
	return "false"
end

local function harness(fault: Fault?, prefix: string?)
	local clock = { now = 50 }
	local accounts = Accounts.new()
	local scene = Scene.new(function()
		return clock.now
	end)
	local calls: { string } = {}
	local source = accounts.repository
	local function gate(name: string, desired: unknown): string?
		table.insert(calls, name .. ":" .. (if name == "compareAndSwapAccount" then phaseOf(desired) else ""))
		return if fault then fault(name, desired) else nil
	end
	local repository: Deletion.Repository<Accounts.Extra> = {
		loadAccount = function(userId: unknown)
			local reason = gate("loadAccount", nil)
			return if reason then Result.fail(reason) else source.loadAccount(userId)
		end,
		compareAndSwapAccount = function(expected: unknown, desired: unknown)
			local reason = gate("compareAndSwapAccount", desired)
			return if reason then Result.fail(reason) else source.compareAndSwapAccount(expected, desired)
		end,
		claimName = function(requested: unknown)
			local reason = gate("claimName", nil)
			return if reason then Result.fail(reason) else source.claimName(requested)
		end,
		releaseName = function(displayName: unknown, userId: unknown, characterId: unknown)
			local reason = gate("releaseName", nil)
			return if reason then Result.fail(reason) else source.releaseName(displayName, userId, characterId)
		end,
		acquireAccountLease = function(
			userId: unknown,
			session: unknown,
			acquisition: unknown,
			at: unknown,
			ttl: unknown
		)
			local reason = gate("acquireAccountLease", nil)
			return if reason
				then Result.fail(reason)
				else source.acquireAccountLease(userId, session, acquisition, at, ttl)
		end,
		releaseAccountLease = function(
			userId: unknown,
			session: unknown,
			acquisition: unknown,
			revision: unknown,
			fence: unknown
		)
			local reason = gate("releaseAccountLease", nil)
			return if reason
				then Result.fail(reason)
				else source.releaseAccountLease(userId, session, acquisition, revision, fence)
		end,
	}
	local persistenceSource = assert(family.persistence({
		store = scene.store,
		leaseKeyFor = leaseKeyFor,
		tombstoneKeyFor = tombstoneKeyFor,
		clock = function()
			return clock.now
		end,
	}))
	local function blocked(name: string): string?
		return if fault then fault(name, nil) else nil
	end
	local function leaseRefusal(reason: string): CharacterLeaseStore.Outcome
		local out: CharacterLeaseStore.Refused = { ok = false, value = nil, reason = reason }
		return out
	end
	local function tombRefusal(reason: string): Deletion.TombstoneResult
		return { ok = false, reason = reason, tombstone = nil }
	end
	local keeper: Deletion.Persistence = {
		retireCharacter = function(witness: unknown)
			local reason = blocked("retireCharacter")
			return if reason then leaseRefusal(reason) else persistenceSource.retireCharacter(witness)
		end,
		restoreCharacter = function(witness: unknown)
			local reason = blocked("restoreCharacter")
			return if reason then leaseRefusal(reason) else persistenceSource.restoreCharacter(witness)
		end,
		reconcile = persistenceSource.reconcile,
		entombCharacter = function(userId: unknown, row: unknown)
			local reason = blocked("entombCharacter")
			local refusal: Deletion.LedgerResult = { ok = false, reason = reason or "", ledger = nil }
			return if reason then refusal else persistenceSource.entombCharacter(userId, row)
		end,
		recentlyDeleted = persistenceSource.recentlyDeleted,
		tombstoneFor = function(userId: unknown, characterId: unknown)
			local reason = blocked("tombstoneFor")
			return if reason then tombRefusal(reason) else persistenceSource.tombstoneFor(userId, characterId)
		end,
		exhumeCharacter = function(userId: unknown, characterId: unknown)
			local reason = blocked("exhumeCharacter")
			return if reason then tombRefusal(reason) else persistenceSource.exhumeCharacter(userId, characterId)
		end,
	}
	local identities = { count = 0 }
	local authority = assert(family.authority({
		repository = repository,
		persistence = keeper,
		now = function()
			return clock.now
		end,
		identity = function()
			identities.count += 1
			return (prefix or "delete.") .. tostring(identities.count)
		end,
	}))
	local function account(userId: number?): Accounts.State
		return Result.unwrap(accounts.repository.loadAccount(userId or 101))
	end
	local function retirement(characterId: string): (CharacterLease.Retirement | false)?
		local stored = scene.values[leaseKeyFor(characterId)]
		if stored == nil then
			return nil
		end
		local record = leaseRecords.copy(stored)
		return if record == nil then nil else record.retirement
	end
	return {
		accounts = accounts,
		account = account,
		retirement = retirement,
		repository = repository,
		keeper = keeper,
		persistence = persistenceSource,
		authority = authority,
		calls = calls,
		clock = clock,
		scene = scene,
		identities = identities,
	}
end

local function failing(reason: string): string
	return reason
end

local function claim(world: typeof(harness()), displayName: string, userId: number): boolean
	return world.accounts.repository.claimName({
		displayName = displayName,
		userId = userId,
		characterId = "other." .. tostring(userId),
		claimedAtUnix = world.clock.now,
		schemaVersion = 1,
	}).ok
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roblox character-deletion authority", function()
		it("deletes a committed character end to end, freeing the slot, the name and the account lease", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			local response = world.authority.submit(101, { characterId = "a" })
			expect(response):toEqual({
				ok = true,
				error = nil,
				deletion = { deleted = true, characterId = "a", name = "Example One" },
			})
			expect(world.identities.count):toBe(1)
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"compareAndSwapAccount:prepared",
				"acquireAccountLease:",
				"compareAndSwapAccount:roster_removed",
				"acquireAccountLease:",
				"releaseName:",
				"acquireAccountLease:",
				"compareAndSwapAccount:name_released",
				"acquireAccountLease:",
				"releaseAccountLease:",
				"compareAndSwapAccount:lease_released",
				"compareAndSwapAccount:false",
			})
			local account = world.account()
			expect(account.activeDeletion):toBe(false)
			expect(#account.roster.characters):toBe(0)
			expect(#account.profiles):toBe(0)
			expect(#account.receipts):toBe(0)
			expect(account.note):toBe("kept")
			expect(claim(world, "Example One", 202)):toBe(true)
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("character_absent")
		end)

		it("refuses deletion while a creation transaction is live before any consequence", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			world.accounts.begin(101, "b", "Example Two")
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("creation_in_progress")
			expect(world.calls):toEqual({ "loadAccount:" })
		end)

		it("resumes a stranded name release without a new identity or a second roster removal", function()
			local releaseFault = true
			local world = harness(function(name)
				return if name == "releaseName" and releaseFault then failing("name_release_fault") else nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("name_release_fault")
			expect(#world.account().roster.characters):toBe(0)
			releaseFault = false
			table.clear(world.calls)
			local recovered = world.authority.submit(101, { characterId = "a" })
			expect(recovered.ok):toBe(true)
			expect(world.identities.count):toBe(1)
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"releaseName:",
				"acquireAccountLease:",
				"compareAndSwapAccount:name_released",
				"acquireAccountLease:",
				"releaseAccountLease:",
				"compareAndSwapAccount:lease_released",
				"compareAndSwapAccount:false",
			})
		end)

		it("persists an expired-lease fence takeover before the next deletion consequence", function()
			local releaseFault = true
			local world = harness(function(name)
				return if name == "releaseName" and releaseFault then failing("name_release_fault") else nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("name_release_fault")
			releaseFault = false
			world.clock.now = 231
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			expect(world.identities.count):toBe(1)
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"compareAndSwapAccount:roster_removed",
				"releaseName:",
				"acquireAccountLease:",
				"compareAndSwapAccount:name_released",
				"acquireAccountLease:",
				"releaseAccountLease:",
				"compareAndSwapAccount:lease_released",
				"compareAndSwapAccount:false",
			})
		end)

		it("rolls back a refused roster removal and leaves the character, its name and its row intact", function()
			local world = harness(function(name, desired)
				return if name == "compareAndSwapAccount" and phaseOf(desired) == "roster_removed"
					then failing("removal_fault")
					else nil
			end)
			world.accounts.commit(101, "a", "Example One")
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("removal_fault")
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"compareAndSwapAccount:prepared",
				"acquireAccountLease:",
				"compareAndSwapAccount:roster_removed",
				"acquireAccountLease:",
				"compareAndSwapAccount:rolling_back",
				"acquireAccountLease:",
				"compareAndSwapAccount:aborted",
				"acquireAccountLease:",
				"releaseAccountLease:",
				"compareAndSwapAccount:false",
			})
			local account = world.account()
			expect(account.activeDeletion):toBe(false)
			expect(#account.roster.characters):toBe(1)
			expect(claim(world, "Example One", 202)):toBe(false)
			expect(world.retirement("a")):toBe(false)
			expect(#Result.unwrap(world.accounts.repository.loadAccount(101)).profiles):toBe(1)
			local readmitted = leases.acquire(world.scene.store, leaseKeyFor, "a", "session", "acquisition", 400, 180)
			expect(readmitted.ok):toBe(true)
		end)

		it("never compensates once the removal is visible and finishes on the next request", function()
			local observeFault = true
			local world = harness(function(name, desired)
				if name == "compareAndSwapAccount" and phaseOf(desired) == "name_released" and observeFault then
					observeFault = false
					return failing("observe_fault")
				end
				return nil
			end)
			world.accounts.commit(101, "a", "Example One")
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("observe_fault")
			expect(table.find(world.calls, "compareAndSwapAccount:rolling_back")):toBeNil()
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
		end)

		it("recovers a lost terminal write without releasing the name twice", function()
			local terminalFault = true
			local world = harness(function(name, desired)
				if name == "compareAndSwapAccount" and phaseOf(desired) == "lease_released" and terminalFault then
					terminalFault = false
					return failing("release_observe_fault")
				end
				return nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("release_observe_fault")
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			expect(world.identities.count):toBe(1)
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"compareAndSwapAccount:name_released",
				"releaseAccountLease:",
				"compareAndSwapAccount:lease_released",
				"compareAndSwapAccount:false",
			})
		end)

		it("refuses a second deletion for another character while one is live", function()
			local world = harness(function(name)
				return if name == "releaseName" then failing("name_release_fault") else nil
			end)
			world.accounts.commit(101, "a", "Example One")
			world.accounts.commit(101, "b", "Example Two")
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("name_release_fault")
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "b" }).error):toBe("deletion_in_progress")
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("deletion_in_progress")
			expect(world.calls):toEqual({ "loadAccount:", "loadAccount:" })
		end)

		it("fails closed on malformed requests before reading the account", function()
			local world = harness()
			expect(world.authority.submit(0, { characterId = "a" }).error):toBe("identity_invalid")
			expect(world.authority.submit(101, nil).error):toBe("invalid_request")
			expect(world.authority.submit(101, { characterId = 5 }).error):toBe("invalid_request")
			expect(world.authority.submit(101, { characterId = "a", extra = true }).error):toBe("invalid_request")
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("character_absent")
			expect(world.authority.recentlyDeleted(1.5).error):toBe("identity_invalid")
		end)

		it("reports a throwing collaborator as a refusal instead of raising", function()
			local world = harness(function(name)
				if name == "loadAccount" then
					error("boom")
				end
				return nil
			end)
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("authority_callback_failed")
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("authority_callback_failed")
		end)

		it("leaves the deleted character permanently unleasable", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			local held = leases.acquire(world.scene.store, leaseKeyFor, "a", "session-a", "acquisition-a", 40, 180)
			expect(held.ok):toBe(true)
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			local mark = world.retirement("a")
			expect(type(mark)):toBe("table")
			local renewed = leases.renew(world.scene.store, leaseKeyFor, "a", "session-a", "acquisition-a", 1, 60, 180)
			expect(renewed.reason):toBe("character_retired")
			local again = leases.acquire(world.scene.store, leaseKeyFor, "a", "session-b", "acquisition-b", 400, 180)
			expect(again.reason):toBe("character_retired")
		end)

		it("rolls the deletion back when the durable row cannot be retired", function()
			local world = harness(function(name)
				return if name == "retireCharacter" then failing("retry_exhausted") else nil
			end)
			world.accounts.commit(101, "a", "Example One")
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("retry_exhausted")
			local account = world.account()
			expect(account.activeDeletion):toBe(false)
			expect(#account.roster.characters):toBe(1)
			expect(world.retirement("a")):toBeNil()
			expect(table.find(world.calls, "compareAndSwapAccount:roster_removed")):toBeNil()
			expect(table.find(world.calls, "releaseName:")):toBeNil()
			expect(#assert(world.authority.recentlyDeleted(101).entries)):toBe(0)
		end)

		it("rolls the deletion back when the tombstone ledger cannot be written", function()
			local world = harness(function(name)
				return if name == "entombCharacter" then failing("ledger_conflict") else nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("ledger_conflict")
			expect(#world.account().roster.characters):toBe(1)
			expect(world.retirement("a")):toBeNil()
		end)

		it("replays the retirement on resume with the original operation and fence", function()
			local releaseFault = true
			local world = harness(function(name)
				return if name == "releaseName" and releaseFault then failing("name_release_fault") else nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("name_release_fault")
			local first = world.retirement("a")
			releaseFault = false
			world.clock.now = 70
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			expect(world.retirement("a")):toEqual(first)
			local listed = assert(world.authority.recentlyDeleted(101).entries)
			expect(#listed):toBe(1)
			expect(listed[1].deletedAtUnix):toBe(50)
		end)

		it("reconciles a stranded deletion and an orphaned retirement from durable truth alone", function()
			local releaseFault = true
			local world = harness(function(name)
				return if name == "releaseName" and releaseFault then failing("name_release_fault") else nil
			end)
			world.accounts.commit(101, "a", "Example One")
			world.accounts.commit(101, "b", "Example Two")
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("name_release_fault")
			local stranded = world.account()
			local resumed = world.persistence.reconcile(stranded, "a")
			expect(resumed.action):toBe("retire")
			local live = world.persistence.reconcile(stranded, "b")
			expect({ live.action, live.reason }):toEqual({ "settled", "character_live" })
			local untracked = world.persistence.reconcile(stranded, "absent")
			expect({ untracked.action, untracked.reason }):toEqual({ "orphan", "roster_absent" })
			releaseFault = false
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			local settled = world.account()
			expect(world.persistence.reconcile(settled, "a").action):toBe("settled")
			expect(world.persistence.retireCharacter({
				characterId = "b",
				operationId = "delete.stranded",
				fingerprint = "stranded",
				fence = 7,
				atUnix = 60,
			}).ok):toBe(true)
			local lifted = world.persistence.reconcile(settled, "b")
			expect({ lifted.action, lifted.reason }):toEqual({ "restore", "retirement_orphaned" })
			expect(world.retirement("b")):toBe(false)
			expect(world.persistence.reconcile(settled, 5).reason):toBe("identity_invalid")
			expect(world.persistence.reconcile({ schemaVersion = 1 }, "a").reason):toBe("account_invalid")
		end)

		it("lists a deleted character with its card and whole days left in the restore window", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One", "blue")
			world.clock.now = 1000
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			local listed = assert(world.authority.recentlyDeleted(101).entries)
			expect(listed):toEqual({
				{
					characterId = "a",
					displayName = "Example One",
					realmId = "blue",
					level = 1,
					deletedAtUnix = 1000,
					restorableUntilUnix = 1000 + RETENTION,
					daysRemaining = 90,
				},
			})
			world.clock.now = 1000 + RETENTION - 1
			expect(assert(world.authority.recentlyDeleted(101).entries)[1].daysRemaining):toBe(1)
		end)

		it("restores a character inside the window with its exact card, profile, receipt and name", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			local before = world.account()
			world.clock.now = 1000
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			world.clock.now = 1000 + RETENTION - 1
			expect(world.authority.restore(101, { characterId = "a" })):toEqual({
				ok = true,
				error = nil,
				restoration = { restored = true, characterId = "a", name = "Example One" },
			})
			local after = world.account()
			expect(after.roster.characters[1]):toEqual(before.roster.characters[1])
			expect(after.profiles[1]):toEqual(before.profiles[1])
			expect(after.receipts[1]):toEqual(before.receipts[1])
			expect(after.note):toBe("kept")
			expect(world.retirement("a")):toBe(false)
			expect(#assert(world.authority.recentlyDeleted(101).entries)):toBe(0)
			expect(claim(world, "Example One", 202)):toBe(false)
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("tombstone_absent")
		end)

		it("refuses a restore whose name was claimed meanwhile and keeps the tombstone", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			expect(claim(world, "Example One", 202)):toBe(true)
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("name_taken")
			expect(#world.account().roster.characters):toBe(0)
			expect(#assert(world.authority.recentlyDeleted(101).entries)):toBe(1)
			expect(world.accounts.repository.acquireAccountLease(101, "next", "next", 60, 180).ok):toBe(true)
		end)

		it("gives the name and the account lease back when a restore is refused after the claim", function()
			for _, step in { "claimName", "restoreCharacter", "compareAndSwapAccount" } do
				for _, reason in { "account_conflict", "retry_exhausted" } do
					local armed = false
					local world: typeof(harness()) = harness()
					world = harness(function(name)
						if not armed or name ~= step then
							return nil
						end
						armed = false
						if name == "claimName" then
							Result.unwrap(world.accounts.repository.claimName({
								displayName = "Example One",
								userId = 101,
								characterId = "a",
								claimedAtUnix = 50,
								schemaVersion = 1,
							}))
						end
						return failing(reason)
					end)
					world.accounts.commit(101, "a", "Example One")
					expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
					armed = true
					expect(world.authority.restore(101, { characterId = "a" }).error):toBe(reason)
					expect(#world.account().roster.characters):toBe(0)
					expect(#assert(world.authority.recentlyDeleted(101).entries)):toBe(1)
					expect(world.accounts.repository.acquireAccountLease(101, "next", "next", 60, 180).ok):toBe(true)
					expect(claim(world, "Example One", 202)):toBe(true)
				end
			end
		end)

		it("gives the name back when a collaborator throws after the claim, then restores on retry", function()
			local armed = false
			local world = harness(function(name)
				if armed and name == "restoreCharacter" then
					armed = false
					error("boom")
				end
				return nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			armed = true
			table.clear(world.calls)
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("authority_callback_failed")
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"claimName:",
				"acquireAccountLease:",
				"loadAccount:",
				"releaseName:",
				"releaseAccountLease:",
			})
			expect(world.authority.restore(101, { characterId = "a" }).ok):toBe(true)
			expect(claim(world, "Example One", 202)):toBe(false)
		end)

		it("refuses a restore into a full realm before it claims the name", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			for index = 1, Accounts.policy.realmLimit do
				world.accounts.commit(101, "full." .. index, "Example Full " .. index)
			end
			table.clear(world.calls)
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("roster_conflict")
			expect(world.calls):toEqual({ "loadAccount:" })
			expect(claim(world, "Example One", 202)):toBe(true)
		end)

		it("keeps the name when the refused roster write had committed", function()
			local armed = false
			local world: typeof(harness()) = harness()
			world = harness(function(name, desired)
				if armed and name == "compareAndSwapAccount" then
					armed = false
					Result.unwrap(world.accounts.repository.compareAndSwapAccount(world.account(), desired))
					return failing("reply_lost")
				end
				return nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			armed = true
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("reply_lost")
			expect(#world.account().roster.characters):toBe(1)
			expect(claim(world, "Example One", 202)):toBe(false)
			expect(world.authority.restore(101, { characterId = "a" }).ok):toBe(true)
			expect(claim(world, "Example One", 202)):toBe(false)
		end)

		it("keeps the name when another restore of the same character finished first", function()
			local armed, rival = false, false
			local world: typeof(harness()) = harness()
			world = harness(function(name)
				if armed and name == "acquireAccountLease" then
					armed = false
					rival = world.authority.restore(101, { characterId = "a" }).ok
					world.accounts.commit(101, "b", "Example Two")
				end
				return nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			armed = true
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("account_conflict")
			expect(rival):toBe(true)
			expect(#world.account().roster.characters):toBe(2)
			expect(claim(world, "Example One", 202)):toBe(false)
		end)

		it("fences an uncertain roster write so it cannot land after the name is given back", function()
			local armed = false
			local held: { unknown } = {}
			local world: typeof(harness()) = harness()
			world = harness(function(name, desired)
				if armed and name == "compareAndSwapAccount" then
					armed = false
					held = { world.account(), desired }
					return failing("write_pending")
				end
				return nil
			end)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			armed = true
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("write_pending")
			expect(claim(world, "Example One", 202)):toBe(true)
			expect(Result.reason(world.accounts.repository.compareAndSwapAccount(held[1], held[2]))):toBe(
				"account_conflict"
			)
			expect(#world.account().roster.characters):toBe(0)
		end)

		it("gives the name back on the next call when storage was down for the release", function()
			for _, follow in { "recentlyDeleted", "submit", "restore" } do
				local down = false
				local world = harness(function(name)
					return if down and (name == "restoreCharacter" or name == "releaseName")
						then failing("circuit_open")
						else nil
				end)
				world.accounts.commit(101, "a", "Example One")
				expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
				down = true
				expect(world.authority.restore(101, { characterId = "a" }).error):toBe("circuit_open")
				expect(claim(world, "Example One", 202)):toBe(false)
				expect(world.authority.restore(101, { characterId = "a" }).error):toBe("name_release_pending")
				down = false
				if follow == "recentlyDeleted" then
					expect(world.authority.recentlyDeleted(101).ok):toBe(true)
				elseif follow == "submit" then
					expect(world.authority.submit(101, { characterId = "a" }).error):toBe("character_absent")
				else
					expect(world.authority.restore(101, { characterId = "a" }).ok):toBe(true)
				end
				expect(claim(world, "Example One", 202)):toBe(follow ~= "restore")
				table.clear(world.calls)
				world.authority.recentlyDeleted(101)
				expect(world.calls):toEqual({})
			end
		end)

		it("purges a tombstone past the window on the next read and refuses to restore it", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			world.clock.now = 1000
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			world.clock.now = 1000 + RETENTION + DAY
			expect(world.authority.restore(101, { characterId = "a" })):toEqual({
				ok = false,
				error = "tombstone_expired",
				restoration = nil,
			})
			expect(#assert(world.authority.recentlyDeleted(101).entries)):toBe(0)
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("tombstone_absent")
			local stored = assert(family.ledger(world.scene.values[tombstoneKeyFor(101)]))
			expect(#stored.tombstones):toBe(0)
		end)

		it("refuses another owner's delete and restore without any mutation", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			local ledger = world.scene.values[tombstoneKeyFor(101)]
			table.clear(world.calls)
			expect(world.authority.restore(nil, { characterId = "a" }).error):toBe("identity_invalid")
			expect(world.authority.restore(101, { characterId = "" }).error):toBe("invalid_request")
			expect(world.authority.restore(202, { characterId = "a" }).error):toBe("tombstone_absent")
			expect(world.authority.submit(202, { characterId = "a" }).error):toBe("character_absent")
			expect(world.calls):toEqual({ "loadAccount:", "loadAccount:" })
			expect(world.scene.values[tombstoneKeyFor(101)]):toBe(ledger)
		end)

		it("hides sealed deletions from the list and refuses to restore them", function()
			local world = harness(nil, SEALED)
			world.accounts.commit(101, "a", "Example One")
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			expect(#assert(world.authority.recentlyDeleted(101).entries)):toBe(0)
			expect(world.persistence.tombstoneFor(101, "a").ok):toBe(true)
			expect(world.authority.restore(101, { characterId = "a" }).error):toBe("tombstone_sealed")
			expect(#world.account().roster.characters):toBe(0)
		end)
	end)

	describe("roblox character-deletion recovery", function()
		for _, retireFails in { false, true } do
			for allowed = 0, 6 do
				local label = ("finishes or unwinds a deletion stranded after %d account writes%s"):format(
					allowed,
					if retireFails then " with a refused retirement" else ""
				)
				it(label, function()
					local armed, healed, writes = false, false, 0
					local world = harness(function(name)
						if not armed or healed then
							return nil
						end
						if name == "retireCharacter" and retireFails then
							return failing("retire_fault")
						end
						if name == "compareAndSwapAccount" then
							writes += 1
							if writes > allowed then
								return failing("account_conflict")
							end
						end
						return nil
					end)
					world.accounts.commit(101, "a", "Example One")
					armed = true
					world.authority.submit(101, { characterId = "a" })
					healed = true
					world.clock.now += 1000
					local pending = world.account().activeDeletion
					if pending ~= false then
						expect(world.authority.submit(101, { characterId = pending.characterId }).error).never:toBe(
							"phase_order"
						)
					end
					local settled = world.account()
					expect(settled.activeDeletion):toBe(false)
					local kept = #settled.roster.characters == 1
					expect(world.retirement("a") == nil or world.retirement("a") == false):toBe(kept)
					expect(claim(world, "Example One", 202)):toBe(not kept)
				end)
			end
		end

		for _, phase in { "prepared", "roster_removed", "name_released", "lease_released", "false" } do
			it("finishes the deletion forward after the " .. phase .. " write commits but its reply is lost", function()
				local lost = true
				local world: typeof(harness()) = harness()
				world = harness(function(name, desired)
					if name == "compareAndSwapAccount" and lost and phaseOf(desired) == phase then
						lost = false
						world.accounts.repository.compareAndSwapAccount(world.account(), desired)
						return failing("reply_lost")
					end
					return nil
				end)
				world.accounts.commit(101, "a", "Example One")
				local first = world.authority.submit(101, { characterId = "a" })
				expect(first.ok):toBe(false)
				world.clock.now += 1000
				local settled = world.authority.submit(101, { characterId = "a" })
				local account = world.account()
				expect(account.activeDeletion):toBe(false)
				expect(#account.roster.characters):toBe(0)
				expect(settled.error):toBe(if phase == "false" then "character_absent" else nil)
				expect(world.identities.count):toBe(1)
			end)
		end

		it("lets only one of two racing sessions advance the same deletion", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One")
			local stale = world.account()
			expect(world.authority.submit(101, { characterId = "a" }).ok):toBe(true)
			local raced = world.accounts.repository.compareAndSwapAccount(stale, stale)
			expect(raced.ok):toBe(false)
			expect(world.authority.submit(101, { characterId = "a" }).error):toBe("character_absent")
		end)
	end)

	describe("roblox character-deletion ledger", function()
		local function committed(characterId: string?): (Accounts.State, string)
			local accounts = Accounts.new()
			local id = characterId or "a"
			accounts.commit(1, id, "Example " .. id)
			return Result.unwrap(accounts.repository.loadAccount(1)), id
		end

		local function row(account: Accounts.State, deletedAtUnix: number, operationId: string?): { [string]: unknown }
			return {
				schemaVersion = 1,
				userId = account.userId,
				characterId = account.roster.characters[1].characterId,
				deletedAtUnix = deletedAtUnix,
				operationId = operationId or "delete.1",
				fingerprint = "fingerprint.1",
				fence = 5,
				character = account.roster.characters[1],
				profile = account.profiles[1],
				receipt = account.receipts[1],
			}
		end

		it("accepts a tombstone only as the exact card, profile and receipt of one owned character", function()
			local account = committed()
			expect(family.tombstone(row(account, 1000))).never:toBeNil()
			local foreign = row(account, 1000)
			foreign.characterId = "other"
			expect(family.tombstone(foreign)):toBeNil()
			local unreceipted = row(account, 1000)
			unreceipted.receipt = nil
			expect(family.tombstone(unreceipted)):toBeNil()
			local widened = row(account, 1000)
			widened.note = "extra"
			expect(family.tombstone(widened)):toBeNil()
			local unfenced = row(account, 1000)
			unfenced.fence = 0
			expect(family.tombstone(unfenced)):toBeNil()
			local undated = row(account, 1000)
			undated.deletedAtUnix = -1
			expect(family.tombstone(undated)):toBeNil()
		end)

		it("refuses a ledger that is not one ordered, deduplicated array of owned tombstones", function()
			local account = committed()
			local tomb = row(account, 1000)
			expect(family.ledger(family.emptyLedger(1))).never:toBeNil()
			expect(family.emptyLedger(0)):toBeNil()
			expect(family.ledger({ schemaVersion = 1, userId = 1, revision = 0 })):toBeNil()
			expect(family.ledger({ schemaVersion = 1, userId = 1, revision = 0, tombstones = { tomb, tomb } })):toBeNil()
			expect(family.ledger({ schemaVersion = 2, userId = 1, revision = 0, tombstones = {} })):toBeNil()
			expect(family.ledger({ schemaVersion = 1, userId = 2, revision = 0, tombstones = { tomb } })):toBeNil()
		end)

		it("records one tombstone, replays the same deletion and refuses a conflicting one", function()
			local account = committed()
			local ledger = assert(family.entombed(family.emptyLedger(1), row(account, 1000), 1000))
			expect(ledger.revision):toBe(1)
			expect(ledger.tombstones[1].profile):toEqual(account.profiles[1])
			local replayed = assert(family.entombed(ledger, row(account, 1200), 1200))
			expect(replayed.revision):toBe(1)
			expect(select(2, family.entombed(ledger, row(account, 1200, "delete.2"), 1200))):toBe("tombstone_conflict")
		end)

		it("evicts the oldest tombstone once the configured ledger limit is reached", function()
			local ledger = family.emptyLedger(1)
			for index, id in { "a", "b", "c", "d" } do
				local account = committed(id)
				ledger = assert(family.entombed(ledger, row(account, 1000 + index), 1000 + index))
			end
			local held = assert(ledger)
			expect(#held.tombstones):toBe(family.LEDGER_LIMIT)
			expect(held.tombstones[1].characterId):toBe("b")
			expect(held.tombstones[3].characterId):toBe("d")
		end)

		it("keeps a tombstone for exactly the retention window and purges it idempotently after", function()
			local account = committed()
			local ledger = assert(family.entombed(family.emptyLedger(1), row(account, 1000), 1000))
			local kept, keptChanged = family.purged(ledger, 1000 + RETENTION - 1)
			expect(keptChanged):toBe(false)
			expect(#assert(kept).tombstones):toBe(1)
			local dropped, droppedChanged = family.purged(ledger, 1000 + RETENTION)
			expect(droppedChanged):toBe(true)
			expect(assert(dropped).revision):toBe(2)
			local again, againChanged = family.purged(dropped, 1000 + RETENTION + DAY)
			expect(againChanged):toBe(false)
			expect(assert(again).revision):toBe(2)
		end)

		it("lifts a tombstone inside the window and refuses one past it", function()
			local account, id = committed()
			local ledger = assert(family.entombed(family.emptyLedger(1), row(account, 1000), 1000))
			local found, remaining = family.exhumed(ledger, id, 1000 + RETENTION - 1)
			expect(assert(found).characterId):toBe(id)
			expect(#assert(remaining).tombstones):toBe(0)
			local expired, purged, reason = family.exhumed(ledger, id, 1000 + RETENTION + DAY)
			expect(expired):toBeNil()
			expect(reason):toBe("tombstone_expired")
			expect(#assert(purged).tombstones):toBe(0)
			expect(select(3, family.exhumed(ledger, "other", 1000))):toBe("tombstone_absent")
		end)

		it("reports ledger reads and conflicting writes as refusals without inventing a list", function()
			local clock = 100
			local reads = assert(family.persistence({
				store = {
					read = function()
						return Result.fail("retry_exhausted")
					end,
					update = function()
						return Result.fail("store_failure")
					end,
				},
				leaseKeyFor = leaseKeyFor,
				tombstoneKeyFor = tombstoneKeyFor,
				clock = function()
					return clock
				end,
			}))
			expect(reads.recentlyDeleted(1).reason):toBe("retry_exhausted")
			expect(reads.tombstoneFor(1, "a").reason):toBe("retry_exhausted")
			local account = committed()
			local writes = assert(family.persistence({
				store = {
					read = function()
						return Result.ok(nil)
					end,
					update = function()
						return Result.fail("callback_cancelled")
					end,
				},
				leaseKeyFor = leaseKeyFor,
				tombstoneKeyFor = tombstoneKeyFor,
				clock = function()
					return clock
				end,
			}))
			expect(writes.entombCharacter(1, row(account, 100)).reason):toBe("ledger_conflict")
			expect(writes.entombCharacter(0, row(account, 100)).reason):toBe("identity_invalid")
		end)
	end)
end
