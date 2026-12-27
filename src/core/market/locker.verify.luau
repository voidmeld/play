--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("./book")
local Lockers = require("./locker")
local Verify = require("@verify/src/core")

local book = Books.book({
	listingTtlSec = 50,
	minFeeBps = 0,
	maxFeeBps = 1000,
	defaultFeeBps = 500,
	maxListings = 10,
	maxReceipts = 10,
	operationRetentionSec = 1000,
	actorWindowSec = 100,
	maxReceiptsPerOwner = 10,
	maxOperations = 50,
	maxOperationsPerActor = 50,
	maxListingsPerSeller = 10,
	maxCount = 100,
	maxPrice = 100,
	maxId = 64,
	maxTime = 100000,
	maxCoin = 10000,
	categoryPrefix = "category.",
	maxSearch = 10,
	realms = { north = true },
})
local Locker = Lockers.locker({
	projectReceipt = book.projectReceipt,
	maxRows = 4,
	maxBooks = 2,
	maxId = 64,
	maxTime = 100000,
	realms = { north = true },
})

local function proceeds(id: string, ownerId: number): Books.Receipt
	return { receiptId = id, ownerId = ownerId, kind = "proceeds", opId = id, coin = 9, goods = 0, issuedAtSec = 5 }
end

local function deliver(state: unknown, bookId: string, serial: number, receipts: { Books.Receipt }): Lockers.Result
	return Locker.apply(state, { kind = "deliver", bookId = bookId, serial = serial, receipts = receipts })
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("market locker", function()
		it("lands a parcel once however often and however late it is sent", function()
			local empty = assert(Locker.emptyState("north", 7))
			local first = deliver(empty, "ore", 3, { proceeds("a", 7) })
			expect(first.ok and not first.replayed):toBe(true)
			local again = deliver(first.state, "ore", 3, { proceeds("a", 7) })
			expect(again.ok and again.replayed):toBe(true)
			expect(#assert(again.state).rows):toBe(1)
			local claimed = Locker.apply(first.state, { kind = "ack", receiptIds = { "a" } })
			expect(#assert(claimed.state).rows):toBe(0)
			expect(#assert(claimed.receipts)):toBe(1)
			local late = deliver(claimed.state, "ore", 3, { proceeds("a", 7) })
			expect(late.ok and late.replayed):toBe(true)
			expect(#assert(late.state).rows):toBe(0)
			local older =
				deliver(deliver(claimed.state, "ore", 9, { proceeds("b", 7) }).state, "ore", 8, { proceeds("c", 7) })
			expect(older.replayed):toBe(true)
			expect(#assert(older.state).rows):toBe(1)
			expect(deliver(claimed.state, "flax", 1, { proceeds("d", 7) }).replayed):toBe(false)
		end)

		it("refuses a parcel it cannot hold whole and keeps what it had", function()
			local state = deliver(Locker.emptyState("north", 7), "ore", 1, { proceeds("a", 7), proceeds("b", 7) }).state
			local tooMany = { proceeds("c", 7), proceeds("d", 7), proceeds("e", 7) }
			expect(deliver(state, "ore", 2, tooMany).reason):toBe("locker_full")
			expect(deliver(state, "ore", 2, { proceeds("a", 7) }).reason):toBe("receipt_conflict")
			expect(deliver(state, "ore", 2, { proceeds("c", 8) }).reason):toBe("receipt_not_owned")
			expect(deliver(state, "ore", 2, {}).reason):toBe("command_invalid")
			local second = deliver(state, "flax", 1, { proceeds("c", 7) })
			expect(second.ok):toBe(true)
			expect(deliver(second.state, "salt", 1, { proceeds("d", 7) }).reason):toBe("locker_full")
			expect(#assert(state).rows):toBe(2)
		end)

		it("reports an acknowledgement that removes nothing as a replay", function()
			local state = deliver(Locker.emptyState("north", 7), "ore", 1, { proceeds("a", 7) }).state
			local missed = Locker.apply(state, { kind = "ack", receiptIds = { "other" } })
			expect(missed.ok and missed.replayed):toBe(true)
			expect(#assert(missed.state).rows):toBe(1)
			expect(Locker.apply(state, { kind = "ack", receiptIds = { 4 } }).reason):toBe("command_invalid")
			expect(Locker.apply(state, { kind = "empty" }).reason):toBe("command_invalid")
		end)

		it("rejects a stored locker with a foreign, repeated or unnumbered receipt", function()
			local state =
				table.clone(assert(deliver(Locker.emptyState("north", 7), "ore", 1, { proceeds("a", 7) }).state))
			expect(Locker.projectState(state)).never:toBeNil()
			local row = { bookId = "ore", receipt = proceeds("a", 7) }
			state.rows = { row, row }
			expect(Locker.projectState(state)):toBeNil()
			state.rows = { { bookId = "ore", receipt = proceeds("a", 8) } }
			expect(Locker.projectState(state)):toBeNil()
			state.rows = { { bookId = "flax", receipt = proceeds("a", 7) } }
			expect(Locker.projectState(state)):toBeNil()
			expect(Locker.emptyState("south", 7)):toBeNil()
			expect(Locker.emptyState("north", 0)):toBeNil()
		end)
	end)
end
