--!strict

local Accounts = require("../../../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local Deletion = require("../../character-deletion")
local Result = require("../../../kernel/result")
local Spec = require("../../../../tools/fixtures/spec")
local World = require("./deletion-world")

local DAY = 86400
local family, persistenceOver = World.family, World.persistenceOver
local RETENTION = family.RETENTION_SECONDS

return function(test: typeof(Bdd.create(...)))
	local describe, it, expect = test.describe, test.it, test.expect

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
