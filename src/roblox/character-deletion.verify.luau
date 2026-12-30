--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local Ledger = require("./internal/specs/deletion-ledger")
local Result = require("../kernel/result")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local World = require("./internal/specs/deletion-world")

local DAY = 86400
local leases = Accounts.leases
local family, harness, inhabited = World.family, World.harness, World.inhabited
local leaseKeyFor, tombstoneKeyFor = World.leaseKeyFor, World.tombstoneKeyFor
local RETENTION = family.RETENTION_SECONDS

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function called(world: World.World, names: string)
		expect(world.calls):toEqual(World.steps(names))
	end

	local function deleted(): World.World
		local world = inhabited()
		expect(world.delete().ok):toBe(true)
		return world
	end

	local function stranded(): World.World
		local world = inhabited()
		world.faults.fail("releaseName:", "name_release_fault")
		expect(world.delete().error):toBe("name_release_fault")
		return world
	end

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
			called(
				world,
				"load acquire prepared acquire roster_removed acquire vacate acquire name_released acquire release lease_released false"
			)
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
			called(world, "load")
		end)

		it("resumes a stranded name release without a new identity or a second roster removal", function()
			local world = inhabited()
			world.faults.fail("releaseName:", "name_release_fault")
			Spec.is(world.delete().error, "name_release_fault", world.population(), 0)
			world.faults.heal()
			table.clear(world.calls)
			Spec.is(world.delete().ok, true, world.identities.count, 1)
			called(world, "load acquire vacate acquire name_released acquire release lease_released false")
		end)

		it("persists an expired-lease fence takeover before the next deletion consequence", function()
			local world = stranded()
			world.faults.heal()
			world.clock.now = 231
			table.clear(world.calls)
			Spec.is(world.delete().ok, true, world.identities.count, 1)
			called(
				world,
				"load acquire roster_removed vacate acquire name_released acquire release lease_released false"
			)
		end)

		it("rolls back a refused roster removal and leaves the character, its name and its row intact", function()
			local world = inhabited()
			world.faults.fail("compareAndSwapAccount:roster_removed", "removal_fault")
			table.clear(world.calls)
			expect(world.delete().error):toBe("removal_fault")
			called(
				world,
				"load acquire prepared acquire roster_removed acquire rolling_back acquire aborted acquire release false"
			)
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
			called(world, "load acquire name_released release lease_released false")
		end)

		it("refuses a second deletion for another character while one is live", function()
			local world = inhabited()
			world.faults.fail("releaseName:", "name_release_fault")
			world.accounts.commit(101, "b", "Example Two")
			expect(world.delete().error):toBe("name_release_fault")
			table.clear(world.calls)
			expect(world.authority.submit(101, { characterId = "b" }).error):toBe("deletion_in_progress")
			expect(world.restore().error):toBe("deletion_in_progress")
			called(world, "load load")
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
			local world = stranded()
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
					local world = deleted()
					world.faults.once(step, function(name: string): string?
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
					end)
					expect(world.restore().error):toBe(reason)
					Spec.is(world.population(), 0, #world.listed(), 1)
					expect(world.accounts.repository.acquireAccountLease(101, "next", "next", 60, 180).ok):toBe(true)
					expect(world.rivalClaims()):toBe(true)
				end
			end
		end)

		it("gives the name back when a collaborator throws after the claim, then restores on retry", function()
			local world = deleted()
			world.faults.once("restoreCharacter:", function()
				error("boom")
			end)
			table.clear(world.calls)
			expect(world.restore().error):toBe("authority_callback_failed")
			called(world, "load acquire claim acquire load vacate release")
			Spec.is(world.restore().ok, true, world.rivalClaims(), false)
		end)

		it("refuses a restore into a full realm before it claims the name", function()
			local world = deleted()
			for index = 1, Accounts.policy.realmLimit do
				world.accounts.commit(101, "full." .. index, "Example Full " .. index)
			end
			table.clear(world.calls)
			expect(world.restore().error):toBe("roster_conflict")
			called(world, "load")
			expect(world.rivalClaims()):toBe(true)
		end)

		it("keeps the name when the refused roster write had committed", function()
			local world = deleted()
			world.faults.loseReply(world.accounts.repository, "false")
			Spec.is(world.restore().error, "reply_lost", world.population(), 1, world.rivalClaims(), false)
			Spec.is(world.restore().ok, true, world.rivalClaims(), false)
		end)

		it("keeps the name when another restore of the same character finished first", function()
			local world = deleted()
			local rival = false
			world.faults.once("acquireAccountLease:", function()
				rival = world.restore().ok
				world.accounts.commit(101, "b", "Example Two")
				return nil
			end)
			Spec.is(world.restore().error, "account_conflict", rival, true, world.population(), 2)
			expect(world.rivalClaims()):toBe(false)
		end)

		it("fences an uncertain roster write so it cannot land after the name is given back", function()
			local world = deleted()
			local held: { expected: unknown, desired: unknown }? = nil
			world.faults.once("compareAndSwapAccount:false", function(_step: string, desired: unknown): string?
				held = { expected = world.account(), desired = desired }
				return "write_pending"
			end)
			Spec.is(world.restore().error, "write_pending", world.rivalClaims(), true)
			local write = assert(held)
			local late = world.accounts.repository.compareAndSwapAccount(write.expected, write.desired)
			Spec.is(Result.reason(late), "account_conflict", world.population(), 0)
		end)

		it("gives the name back on the next call when storage was down for the release", function()
			for _, follow in { "recentlyDeleted", "submit", "restore" } do
				local world = deleted()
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
			local world = deleted()
			local ledger = world.scene.values[tombstoneKeyFor(101)]
			table.clear(world.calls)
			expect(world.authority.restore(nil, { characterId = "a" }).error):toBe("identity_invalid")
			expect(world.authority.restore(101, { characterId = "" }).error):toBe("invalid_request")
			expect(world.authority.restore(202, { characterId = "a" }).error):toBe("tombstone_absent")
			expect(world.authority.submit(202, { characterId = "a" }).error):toBe("character_absent")
			called(world, "load load")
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

	Ledger(test)
end
