--!strict

local Bdd = require("@verify/src/bdd")
local Module = require("./guildledger")
local Shape = require("./shape")
local Spec = require("../../../tools/fixtures/spec")
local Tuned = require("./internal/specs/tuned")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	type Inventory = { [string]: number }
	type Receipt = Module.Receipt
	type Profile = { gold: number, inventory: Inventory, guildBank: Module.Ledger }
	local settings = {
		maxUnacked = 64,
		withdrawRoom = 48,
		maxPending = 16,
		maxId = 128,
		maxCount = 9999,
		maxTime = 1000000000000,
		healRetentionSec = 40 * 24 * 60 * 60,
		readProfile = function(profile: Profile): Module.ProfileInput
			return { inventory = profile.inventory, guildBank = profile.guildBank }
		end,
		writeProfile = function(profile: Profile, inventory: Inventory?, ledger: Module.Ledger): Profile
			local updated = table.clone(profile)
			if inventory ~= nil then
				updated.inventory = inventory
			end
			updated.guildBank = ledger
			return updated
		end,
	}
	local Ledger = Module.guildledger(settings)

	local REEDS = "material.woodland_shore_reeds"
	local LIMITS = { maxItemCount = 50, maxInventoryEntries = 3 }

	local function profile(reeds: number): Profile
		return { gold = 1, inventory = { [REEDS] = reeds, sword = 1 }, guildBank = Ledger.emptyLedger() }
	end

	local function receipt(id: string, count: number, ownerId: number?): Receipt
		return {
			receiptId = id,
			ownerId = if ownerId ~= nil then ownerId else 7,
			materialId = REEDS,
			count = count,
			issuedAtSec = 1,
		}
	end

	describe("GuildBankLedgerCore deposits", function()
		it("moves deposited goods into a pending entry, then settles or refunds them exactly", function()
			local begun = assert(Ledger.beginDeposit(profile(5), "d1", "guild-1", REEDS, 3, 100, LIMITS))
			expect(begun.inventory[REEDS]):toBe(2)
			expect(begun.guildBank.pending.d1):toEqual({
				fellowshipId = "guild-1",
				materialId = REEDS,
				count = 3,
				startedAtSec = 100,
			})
			expect(begun.gold):toBe(1)
			local settled = assert(Ledger.settle(begun, "d1"))
			Spec.is(settled.inventory[REEDS], 2, settled.guildBank.pending.d1, nil)
			local refunded = assert(Ledger.refund(begun, "d1", LIMITS))
			Spec.is(refunded.inventory[REEDS], 5, refunded.guildBank.pending.d1, nil)
			Spec.is(Ledger.refund(refunded, "d1", LIMITS), refunded, Ledger.settle(refunded, "d1"), refunded)
		end)

		it("refuses a deposit it cannot cover, a reused op id and a seventeenth pending entry", function()
			expect((select(2, Ledger.beginDeposit(profile(2), "d1", "guild-1", REEDS, 3, 100, LIMITS)))):toBe(
				"goods_insufficient"
			)
			local begun = assert(Ledger.beginDeposit(profile(40), "d1", "guild-1", REEDS, 1, 100, LIMITS))
			expect((select(2, Ledger.beginDeposit(begun, "d1", "guild-1", REEDS, 1, 100, LIMITS)))):toBe(
				"operation_conflict"
			)
			local state = profile(40)
			for index = 1, Ledger.MAX_PENDING do
				state = assert(Ledger.beginDeposit(state, "p" .. tostring(index), "guild-1", REEDS, 1, 100, LIMITS))
			end
			expect((select(2, Ledger.beginDeposit(state, "p17", "guild-1", REEDS, 1, 100, LIMITS)))):toBe(
				"pending_full"
			)
		end)
	end)

	describe("GuildBankLedgerCore claims", function()
		it("credits a receipt once by id and refuses another owner's receipt", function()
			local claimed = assert(Ledger.claim(profile(1), receipt("w1", 4), 7, "guild-1", LIMITS))
			Spec.is(claimed.inventory[REEDS], 5, Ledger.claimed(claimed, "w1"), true)
			expect((select(2, Ledger.claim(claimed, receipt("w2", 1, 8), 7, "guild-1", LIMITS)))):toBe(
				"receipt_invalid"
			)
		end)

		it("refuses a credit past the stack or a new inventory slot past the limit", function()
			expect((select(2, Ledger.claim(profile(48), receipt("w1", 3), 7, "guild-1", LIMITS)))):toBe(
				"inventory_full"
			)
			local crowded = profile(1)
			crowded.inventory.cloak = 1
			crowded.inventory[REEDS] = nil
			crowded.inventory.band = 1
			expect((select(2, Ledger.claim(crowded, receipt("w1", 1), 7, "guild-1", LIMITS)))):toBe("inventory_full")
		end)

		it("keeps a claimed id until its bank acknowledges it, so no trim can let it credit twice", function()
			local state = profile(0)
			local big = { maxItemCount = 100000, maxInventoryEntries = 10 }
			for index = 1, Ledger.WITHDRAW_ROOM do
				state = assert(
					Ledger.claim(state, receipt("w" .. tostring(index), 1), 7, "guild-" .. tostring(index % 3), big)
				)
			end
			Spec.is(Ledger.canWithdraw(state), false, state.guildBank.unacked.w1, "guild-1")
			for index = Ledger.WITHDRAW_ROOM + 1, Ledger.MAX_UNACKED do
				state = assert(Ledger.claim(state, receipt("w" .. tostring(index), 1), 7, "guild-1", big))
			end
			expect((select(2, Ledger.claim(state, receipt("w999", 1), 7, "guild-1", big)))):toBe("receipts_unacked")
			expect((Ledger.claim(state, receipt("w1", 1), 7, "guild-1", big))):toBe(state)
			local acked = assert(Ledger.acked(state, { "w1", "w2" }))
			Spec.is(Ledger.claimed(acked, "w1"), false, Ledger.claimed(acked, "w3"), true)
			expect((Ledger.acked(acked, { "w1" }))):toBe(acked)
			local broken = table.clone(acked.guildBank)
			local malformed: Shape.Raw = assert(Shape.raw(broken))
			malformed.unacked = { w1 = 7 }
			expect((Ledger.projectLedger(malformed))):toBeNil()
			broken = table.clone(acked.guildBank)
			broken.pending = { d1 = { fellowshipId = "g", materialId = REEDS, count = 0, startedAtSec = 1 } }
			expect((Ledger.projectLedger(malformed))):toBeNil()
		end)
	end)

	it("uses configured pending, unacknowledged, identity, count and time bounds", function()
		local source = profile(3)
		local function tuned(patch: { [string]: unknown })
			return Module.guildledger(Tuned(settings, patch))
		end
		local refusals: { { patch: { [string]: unknown }, count: number, reason: string } } = {
			{ patch = { maxPending = 0 }, count = 1, reason = "pending_full" },
			{ patch = { maxCount = 2 }, count = 3, reason = "request_invalid" },
			{ patch = { maxTime = 0 }, count = 1, reason = "request_invalid" },
			{ patch = { maxId = 1 }, count = 1, reason = "request_invalid" },
		}
		for _, row in refusals do
			local _, reason = tuned(row.patch).beginDeposit(source, "d", "g", REEDS, row.count, 1, LIMITS)
			expect(reason):toBe(row.reason)
		end
		local _, reason = tuned({ maxUnacked = 0 }).claim(source, receipt("r", 1), 7, "g", LIMITS)
		expect(reason):toBe("receipts_unacked")
		expect(tuned({ withdrawRoom = 0 }).canWithdraw(source)):toBe(false)
		expect(tuned({ healRetentionSec = 1 }).HEAL_RETENTION_SEC):toBe(1)
	end)
end
