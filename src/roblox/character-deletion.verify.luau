--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local CharacterLease = require("../core/identity/character-lease")
local CharacterLeaseStore = require("../core/identity/character-lease-store")
local CreationHost = require("./character-creation")
local Deletion = require("./character-deletion")
local Result = require("../kernel/result")
local Retirement = require("../core/identity/retirement")
local Scene = require("../../tools/fixtures/persistence/store")
local Spec = require("../../tools/fixtures/spec")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

local DAY = 86400
local leases = Accounts.leases
local family = Deletion.create({
	policy = Accounts.policy,
	account = Accounts.accounts,
	lease = Accounts.leaseRecord,
	leases = leases,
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
local RETENTION = family.RETENTION_SECONDS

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
	local function guard(source: Ledger): Ledger
		return {
			loadAccount = function(userId: unknown)
				return gate("loadAccount:", nil) or source.loadAccount(userId)
			end,
			compareAndSwapAccount = function(expected: unknown, desired: unknown)
				return gate("compareAndSwapAccount:" .. phaseOf(desired), desired)
					or source.compareAndSwapAccount(expected, desired)
			end,
			claimName = function(requested: unknown)
				return gate("claimName:", nil) or source.claimName(requested)
			end,
			releaseName = function(displayName: unknown, userId: unknown, characterId: unknown)
				return gate("releaseName:", nil) or source.releaseName(displayName, userId, characterId)
			end,
			acquireAccountLease = function(
				userId: unknown,
				session: unknown,
				acquisition: unknown,
				at: unknown,
				ttl: unknown
			)
				return gate("acquireAccountLease:", nil)
					or source.acquireAccountLease(userId, session, acquisition, at, ttl)
			end,
			releaseAccountLease = function(
				userId: unknown,
				session: unknown,
				acquisition: unknown,
				revision: unknown,
				fence: unknown
			)
				return gate("releaseAccountLease:", nil)
					or source.releaseAccountLease(userId, session, acquisition, revision, fence)
			end,
		}
	end
	return {
		calls = calls,
		control = control,
		refusal = refusal,
		guard = guard,
		fail = function(step: string, reason: string, once: boolean?)
			faults[step] = { reason = reason, once = once == true }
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
		account = function(): Accounts.State
			return Result.unwrap(accounts.repository.loadAccount(101))
		end,
		population = function(): number
			return #Result.unwrap(accounts.repository.loadAccount(101)).roster.characters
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

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roblox character-deletion authority", function()
		it("deletes a committed character end to end, freeing the slot, the name and the account lease", function()
			local world = inhabited()
			local response = world.delete()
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
			Spec.is(account.activeDeletion, false, account.note, "kept")
			Spec.is(#account.roster.characters, 0, #account.profiles, 0, #account.receipts, 0)
			Spec.is(world.rivalClaims(), true, world.delete().error, "character_absent")
		end)

		it("refuses deletion while a creation transaction is live before any consequence", function()
			local world = inhabited()
			world.accounts.begin(101, "b", "Example Two")
			table.clear(world.calls)
			expect(world.delete().error):toBe("creation_in_progress")
			expect(world.calls):toEqual({ "loadAccount:" })
		end)

		it("resumes a stranded name release without a new identity or a second roster removal", function()
			local world = inhabited()
			world.faults.fail("releaseName:", "name_release_fault")
			Spec.is(world.delete().error, "name_release_fault", world.population(), 0)
			world.faults.heal()
			table.clear(world.calls)
			Spec.is(world.delete().ok, true, world.identities.count, 1)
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
			local world = inhabited()
			world.faults.fail("releaseName:", "name_release_fault")
			expect(world.delete().error):toBe("name_release_fault")
			world.faults.heal()
			world.clock.now = 231
			table.clear(world.calls)
			Spec.is(world.delete().ok, true, world.identities.count, 1)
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
			local world = inhabited()
			world.faults.fail("compareAndSwapAccount:roster_removed", "removal_fault")
			table.clear(world.calls)
			expect(world.delete().error):toBe("removal_fault")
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
			Spec.is(world.account().activeDeletion, false, world.population(), 1)
			Spec.is(world.rivalClaims(), false, world.retirement("a"), false, #world.account().profiles, 1)
			local readmitted = leases.acquire(world.scene.store, leaseKeyFor, "a", "session", "acquisition", 400, 180)
			expect(readmitted.ok):toBe(true)
		end)

		it("never compensates once the removal is visible and finishes on the next request", function()
			local world = inhabited()
			world.faults.fail("compareAndSwapAccount:name_released", "observe_fault", true)
			table.clear(world.calls)
			expect(world.delete().error):toBe("observe_fault")
			expect(table.find(world.calls, "compareAndSwapAccount:rolling_back")):toBeNil()
			expect(world.delete().ok):toBe(true)
		end)

		it("recovers a lost terminal write without releasing the name twice", function()
			local world = inhabited()
			world.faults.fail("compareAndSwapAccount:lease_released", "release_observe_fault", true)
			expect(world.delete().error):toBe("release_observe_fault")
			table.clear(world.calls)
			Spec.is(world.delete().ok, true, world.identities.count, 1)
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
			local world = inhabited()
			world.faults.fail("releaseName:", "name_release_fault")
			world.accounts.commit(101, "b", "Example Two")
			expect(world.delete().error):toBe("name_release_fault")
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "b" }).error):toBe("deletion_in_progress")
			expect(world.restore().error):toBe("deletion_in_progress")
			expect(world.calls):toEqual({ "loadAccount:", "loadAccount:" })
		end)

		it("fails closed on malformed requests before reading the account", function()
			local world = harness()
			expect(world.authority.submit(0, { characterId = "a" }).error):toBe("identity_invalid")
			expect(world.authority.submit(101, nil).error):toBe("invalid_request")
			expect(world.authority.submit(101, { characterId = 5 }).error):toBe("invalid_request")
			expect(world.authority.submit(101, { characterId = "a", extra = true }).error):toBe("invalid_request")
			expect(world.delete().error):toBe("character_absent")
			expect(world.authority.recentlyDeleted(1.5).error):toBe("identity_invalid")
		end)

		it("reports a throwing collaborator as a refusal instead of raising", function()
			local world = harness()
			world.faults.control.intercept = function(step: string): string?
				assert(step ~= "loadAccount:", "boom")
				return nil
			end
			expect(world.delete().error):toBe("authority_callback_failed")
			expect(world.restore().error):toBe("authority_callback_failed")
		end)

		it("leaves the deleted character permanently unleasable", function()
			local world = inhabited()
			local held = leases.acquire(world.scene.store, leaseKeyFor, "a", "session-a", "acquisition-a", 40, 180)
			Spec.is(held.ok, true, world.delete().ok, true, type(world.retirement("a")), "table")
			local renewed = leases.renew(world.scene.store, leaseKeyFor, "a", "session-a", "acquisition-a", 1, 60, 180)
			expect(renewed.reason):toBe("character_retired")
			local again = leases.acquire(world.scene.store, leaseKeyFor, "a", "session-b", "acquisition-b", 400, 180)
			expect(again.reason):toBe("character_retired")
		end)

		it("rolls the deletion back when the durable row cannot be retired", function()
			local world = inhabited()
			world.faults.fail("retireCharacter:", "retry_exhausted")
			table.clear(world.calls)
			expect(world.delete().error):toBe("retry_exhausted")
			Spec.is(world.account().activeDeletion, false, world.population(), 1)
			expect(world.retirement("a")):toBeNil()
			expect(table.find(world.calls, "compareAndSwapAccount:roster_removed")):toBeNil()
			Spec.is(table.find(world.calls, "releaseName:"), nil, #world.listed(), 0)
		end)

		it("rolls the deletion back when the tombstone ledger cannot be written", function()
			local world = inhabited()
			world.faults.fail("entombCharacter:", "ledger_conflict")
			Spec.is(world.delete().error, "ledger_conflict", world.population(), 1)
			expect(world.retirement("a")):toBeNil()
		end)

		it("replays the retirement on resume with the original operation and fence", function()
			local world = inhabited()
			world.faults.fail("releaseName:", "name_release_fault")
			expect(world.delete().error):toBe("name_release_fault")
			local first = world.retirement("a")
			world.faults.heal()
			world.clock.now = 70
			expect(world.delete().ok):toBe(true)
			expect(world.retirement("a")):toEqual(first)
			local listed = world.listed()
			Spec.is(#listed, 1, listed[1].deletedAtUnix, 50)
		end)

		it("reconciles a stranded deletion and an orphaned retirement from durable truth alone", function()
			local world = inhabited()
			world.faults.fail("releaseName:", "name_release_fault")
			world.accounts.commit(101, "b", "Example Two")
			expect(world.delete().error):toBe("name_release_fault")
			local stranded = world.account()
			expect(world.persistence.reconcile(stranded, "a").action):toBe("retire")
			local live = world.persistence.reconcile(stranded, "b")
			Spec.is(live.action, "settled", live.reason, "character_live")
			local untracked = world.persistence.reconcile(stranded, "absent")
			Spec.is(untracked.action, "orphan", untracked.reason, "roster_absent")
			world.faults.heal()
			expect(world.delete().ok):toBe(true)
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
			Spec.is(lifted.action, "restore", lifted.reason, "retirement_orphaned")
			expect(world.retirement("b")):toBe(false)
			expect(world.persistence.reconcile(settled, 5).reason):toBe("identity_invalid")
			expect(world.persistence.reconcile({ schemaVersion = 1 }, "a").reason):toBe("account_invalid")
		end)

		it("lists a deleted character with its card and whole days left in the restore window", function()
			local world = harness()
			world.accounts.commit(101, "a", "Example One", "blue")
			world.clock.now = 1000
			expect(world.delete().ok):toBe(true)
			local listed = world.listed()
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
			expect(world.listed()[1].daysRemaining):toBe(1)
		end)

		it("restores a character inside the window with its exact card, profile, receipt and name", function()
			local world = inhabited()
			local before = world.account()
			world.clock.now = 1000
			expect(world.delete().ok):toBe(true)
			world.clock.now = 1000 + RETENTION - 1
			expect(world.restore()):toEqual({
				ok = true,
				error = nil,
				restoration = { restored = true, characterId = "a", name = "Example One" },
			})
			local after = world.account()
			Spec.equal(after.roster.characters[1], before.roster.characters[1], after.profiles[1], before.profiles[1])
			expect(after.receipts[1]):toEqual(before.receipts[1])
			Spec.is(after.note, "kept", world.retirement("a"), false, #world.listed(), 0)
			Spec.is(world.rivalClaims(), false, world.restore().error, "tombstone_absent")
		end)

		it("refuses a restore whose name was claimed meanwhile and keeps the tombstone", function()
			local world = inhabited()
			Spec.is(world.delete().ok, true, world.rivalClaims(), true, world.restore().error, "name_taken")
			Spec.is(world.population(), 0, #world.listed(), 1)
			expect(world.accounts.repository.acquireAccountLease(101, "next", "next", 60, 180).ok):toBe(true)
		end)

		it("gives the name and the account lease back when a restore is refused after the claim", function()
			for _, step in { "claimName:", "restoreCharacter:", "compareAndSwapAccount:false" } do
				for _, reason in { "account_conflict", "retry_exhausted" } do
					local world = inhabited()
					expect(world.delete().ok):toBe(true)
					local armed = true
					world.faults.control.intercept = function(name: string): string?
						if not armed or name ~= step then
							return nil
						end
						armed = false
						if name == "claimName:" then
							Result.unwrap(world.accounts.repository.claimName({
								displayName = "Example One",
								userId = 101,
								characterId = "a",
								claimedAtUnix = 50,
								schemaVersion = 1,
							}))
						end
						return reason
					end
					expect(world.restore().error):toBe(reason)
					Spec.is(world.population(), 0, #world.listed(), 1)
					expect(world.accounts.repository.acquireAccountLease(101, "next", "next", 60, 180).ok):toBe(true)
					expect(world.rivalClaims()):toBe(true)
				end
			end
		end)

		it("gives the name back when a collaborator throws after the claim, then restores on retry", function()
			local world = inhabited()
			expect(world.delete().ok):toBe(true)
			local armed = true
			world.faults.control.intercept = function(step: string): string?
				if armed and step == "restoreCharacter:" then
					armed = false
					error("boom")
				end
				return nil
			end
			table.clear(world.calls)
			expect(world.restore().error):toBe("authority_callback_failed")
			expect(world.calls):toEqual({
				"loadAccount:",
				"acquireAccountLease:",
				"claimName:",
				"acquireAccountLease:",
				"loadAccount:",
				"releaseName:",
				"releaseAccountLease:",
			})
			Spec.is(world.restore().ok, true, world.rivalClaims(), false)
		end)

		it("refuses a restore into a full realm before it claims the name", function()
			local world = inhabited()
			expect(world.delete().ok):toBe(true)
			for index = 1, Accounts.policy.realmLimit do
				world.accounts.commit(101, "full." .. index, "Example Full " .. index)
			end
			table.clear(world.calls)
			expect(world.restore().error):toBe("roster_conflict")
			expect(world.calls):toEqual({ "loadAccount:" })
			expect(world.rivalClaims()):toBe(true)
		end)

		it("keeps the name when the refused roster write had committed", function()
			local world = inhabited()
			expect(world.delete().ok):toBe(true)
			world.faults.loseReply(world.accounts.repository, "false")
			Spec.is(world.restore().error, "reply_lost", world.population(), 1, world.rivalClaims(), false)
			Spec.is(world.restore().ok, true, world.rivalClaims(), false)
		end)

		it("keeps the name when another restore of the same character finished first", function()
			local world = inhabited()
			expect(world.delete().ok):toBe(true)
			local armed, rival = true, false
			world.faults.control.intercept = function(step: string): string?
				if armed and step == "acquireAccountLease:" then
					armed = false
					rival = world.restore().ok
					world.accounts.commit(101, "b", "Example Two")
				end
				return nil
			end
			Spec.is(world.restore().error, "account_conflict", rival, true, world.population(), 2)
			expect(world.rivalClaims()):toBe(false)
		end)

		it("fences an uncertain roster write so it cannot land after the name is given back", function()
			local world = inhabited()
			expect(world.delete().ok):toBe(true)
			local held: { expected: unknown, desired: unknown }? = nil
			world.faults.control.intercept = function(step: string, desired: unknown): string?
				if held ~= nil or step ~= "compareAndSwapAccount:false" then
					return nil
				end
				held = { expected = world.account(), desired = desired }
				return "write_pending"
			end
			Spec.is(world.restore().error, "write_pending", world.rivalClaims(), true)
			local write = assert(held)
			local late = world.accounts.repository.compareAndSwapAccount(write.expected, write.desired)
			Spec.is(Result.reason(late), "account_conflict", world.population(), 0)
		end)

		it("gives the name back on the next call when storage was down for the release", function()
			for _, follow in { "recentlyDeleted", "submit", "restore" } do
				local world = inhabited()
				expect(world.delete().ok):toBe(true)
				world.faults.fail("restoreCharacter:", "circuit_open")
				world.faults.fail("releaseName:", "circuit_open")
				Spec.is(world.restore().error, "circuit_open", world.rivalClaims(), false)
				expect(world.restore().error):toBe("name_release_pending")
				world.faults.heal()
				if follow == "recentlyDeleted" then
					expect(world.authority.recentlyDeleted(101).ok):toBe(true)
				elseif follow == "submit" then
					expect(world.delete().error):toBe("character_absent")
				else
					expect(world.restore().ok):toBe(true)
				end
				expect(world.rivalClaims()):toBe(follow ~= "restore")
				table.clear(world.calls)
				world.authority.recentlyDeleted(101)
				expect(world.calls):toEqual({})
			end
		end)

		it("purges a tombstone past the window on the next read and refuses to restore it", function()
			local world = inhabited()
			world.clock.now = 1000
			expect(world.delete().ok):toBe(true)
			world.clock.now = 1000 + RETENTION + DAY
			expect(world.restore()):toEqual({
				ok = false,
				error = "tombstone_expired",
				restoration = nil,
			})
			Spec.is(#world.listed(), 0, world.restore().error, "tombstone_absent")
			local stored = assert(family.ledger(world.scene.values[tombstoneKeyFor(101)]))
			expect(#stored.tombstones):toBe(0)
		end)

		it("refuses another owner's delete and restore without any mutation", function()
			local world = inhabited()
			expect(world.delete().ok):toBe(true)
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
			local world = inhabited(Accounts.sealed)
			Spec.is(world.delete().ok, true, #world.listed(), 0)
			expect(world.persistence.tombstoneFor(101, "a").ok):toBe(true)
			Spec.is(world.restore().error, "tombstone_sealed", world.population(), 0)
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
					local writes = 0
					local world = inhabited()
					world.faults.control.intercept = function(step: string): string?
						if step == "retireCharacter:" and retireFails then
							return "retire_fault"
						end
						if string.find(step, "^compareAndSwapAccount:") ~= nil then
							writes += 1
							return if writes > allowed then "account_conflict" else nil
						end
						return nil
					end
					world.delete()
					world.faults.control.intercept = nil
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
					expect(world.rivalClaims()):toBe(not kept)
				end)
			end
		end

		for _, phase in { "prepared", "roster_removed", "name_released", "lease_released", "false" } do
			it("finishes the deletion forward after the " .. phase .. " write commits but its reply is lost", function()
				local world = inhabited()
				world.faults.loseReply(world.accounts.repository, phase)
				expect(world.delete().ok):toBe(false)
				world.clock.now += 1000
				local settled = world.delete()
				Spec.is(world.account().activeDeletion, false, world.population(), 0)
				expect(settled.error):toBe(if phase == "false" then "character_absent" else nil)
				expect(world.identities.count):toBe(1)
			end)
		end

		it("lets only one of two racing sessions advance the same deletion", function()
			local world = inhabited()
			local stale = world.account()
			expect(world.delete().ok):toBe(true)
			local raced = world.accounts.repository.compareAndSwapAccount(stale, stale)
			Spec.is(raced.ok, false, world.delete().error, "character_absent")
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

		local function entombed(account: Accounts.State): Deletion.Ledger
			return assert(family.entombed(family.emptyLedger(1), row(account, 1000), 1000))
		end

		it("accepts a tombstone only as the exact card, profile and receipt of one owned character", function()
			local account = committed()
			expect(family.tombstone(row(account, 1000))).never:toBeNil()
			local patches: { { [string]: unknown } } = {
				{ characterId = "other" },
				{ receipt = Spec.NIL },
				{ note = "extra" },
				{ fence = 0 },
				{ deletedAtUnix = -1 },
			}
			for _, patch in patches do
				expect(family.tombstone(Spec.rawPatch(row(account, 1000), patch))):toBeNil()
			end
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
			local ledger = entombed(account)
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
			Spec.is(#held.tombstones, family.LEDGER_LIMIT, held.tombstones[1].characterId, "b")
			expect(held.tombstones[3].characterId):toBe("d")
		end)

		it("keeps a tombstone for exactly the retention window and purges it idempotently after", function()
			local account = committed()
			local ledger = entombed(account)
			local kept, keptChanged = family.purged(ledger, 1000 + RETENTION - 1)
			Spec.is(keptChanged, false, #assert(kept).tombstones, 1)
			local dropped, droppedChanged = family.purged(ledger, 1000 + RETENTION)
			Spec.is(droppedChanged, true, assert(dropped).revision, 2)
			local again, againChanged = family.purged(dropped, 1000 + RETENTION + DAY)
			Spec.is(againChanged, false, assert(again).revision, 2)
		end)

		it("lifts a tombstone inside the window and refuses one past it", function()
			local account, id = committed()
			local ledger = entombed(account)
			local found, remaining = family.exhumed(ledger, id, 1000 + RETENTION - 1)
			Spec.is(assert(found).characterId, id, #assert(remaining).tombstones, 0)
			local expired, purged, reason = family.exhumed(ledger, id, 1000 + RETENTION + DAY)
			Spec.is(expired, nil, reason, "tombstone_expired", #assert(purged).tombstones, 0)
			expect(select(3, family.exhumed(ledger, "other", 1000))):toBe("tombstone_absent")
		end)

		it("reports ledger reads and conflicting writes as refusals without inventing a list", function()
			local reads = persistenceOver({
				read = Spec.always(Result.fail("retry_exhausted")),
				update = Spec.always(Result.fail("store_failure")),
			}, Spec.always(100))
			expect(reads.recentlyDeleted(1).reason):toBe("retry_exhausted")
			expect(reads.tombstoneFor(1, "a").reason):toBe("retry_exhausted")
			local account = committed()
			local writes = persistenceOver({
				read = Spec.always(Result.ok(nil)),
				update = Spec.always(Result.fail("callback_cancelled")),
			}, Spec.always(100))
			expect(writes.entombCharacter(1, row(account, 100)).reason):toBe("ledger_conflict")
			expect(writes.entombCharacter(0, row(account, 100)).reason):toBe("identity_invalid")
		end)
	end)
end
