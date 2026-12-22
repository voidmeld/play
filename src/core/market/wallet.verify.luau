--!strict

local Wallets = require("./wallet")
local settings: Wallets.Config = {
	claimedWindow = 512,
	healRetentionSec = 40 * 24 * 60 * 60,
	maxPending = 32,
	maxId = 128,
	maxCount = 1000000000,
	maxCoin = 1000000000000,
	maxTime = 1000000000000,
	realms = { north = true, south = true, east = true },
}
local Wallet = Wallets.wallet(settings)
local Bdd = require("@verify/src/bdd")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type State = Wallets.State
type Result = Wallets.Result
type Ledger = Wallets.Ledger

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("wallet", function()
		do
			it("projects an empty wallet state", function(own)
				local state = Wallet.emptyState(7, 100, { ore = 5 })
				expect((state ~= nil)):toBe(true)
				expect(assert(state).userId):toBe(7)
				expect(assert(state).coin):toBe(100)
				expect(assert(state).goods.ore):toBe(5)
			end)

			it("refuses a zero or negative goods count and a bad userId", function(own)
				expect((Wallet.emptyState(7, 100, { ore = 0 }))):toBeNil()
				expect((Wallet.emptyState(7, 100, { ore = -1 }))):toBeNil()
				expect((Wallet.emptyState(0, 100, { ore = 5 }))):toBeNil()
				expect((Wallet.emptyState(-1, 100, { ore = 5 }))):toBeNil()
			end)
		end

		do
			local base = Wallet.emptyState(7, 100, { ore = 5 })

			it("debits goods and records a pending consign", function(own)
				local result = Wallet.beginConsign(base, "op1", "north", "ore", 3, 10)
				expect(result.ok):toBe(true)
				expect(result.replayed):toBe(false)
				expect(assert(result.state).goods.ore):toBe(2)
				expect(assert(result.state).pending.op1.kind):toBe("consign")
				expect(assert(result.state).pending.op1.count):toBe(3)
			end)

			it("replays an exact repeat of the same opId and body", function(own)
				local first = Wallet.beginConsign(base, "op1", "north", "ore", 3, 10)
				local again = Wallet.beginConsign(first.state, "op1", "north", "ore", 3, 10)
				expect(again.ok):toBe(true)
				expect(again.replayed):toBe(true)
				expect(assert(again.state).goods.ore):toBe(2)
			end)

			it("refuses the same opId with a different count as operation_conflict", function(own)
				local first = Wallet.beginConsign(base, "op1", "north", "ore", 3, 10)
				local conflict = Wallet.beginConsign(first.state, "op1", "north", "ore", 2, 10)
				expect(conflict.ok):toBe(false)
				expect(conflict.reason):toBe("operation_conflict")
			end)

			it("refuses insufficient goods", function(own)
				local short = Wallet.beginConsign(base, "op2", "north", "ore", 6, 10)
				expect(short.ok):toBe(false)
				expect(short.reason):toBe("goods_insufficient")
			end)

			it("refuses a foreign realm id", function(own)
				local foreign = Wallet.beginConsign(base, "op3", "contested", "ore", 1, 10)
				expect(foreign.ok):toBe(false)
				expect(foreign.reason):toBe("request_invalid")
			end)
		end

		do
			local base = Wallet.emptyState(7, 100, { ore = 5 })

			it("debits coin into a hold", function(own)
				local buy = Wallet.beginBuy(base, "b1", "south", "ore", 40, 10)
				expect(buy.ok):toBe(true)
				expect(assert(buy.state).coin):toBe(60)
				expect(assert(buy.state).pending.b1.kind):toBe("buy")
				expect(assert(buy.state).pending.b1.hold):toBe(40)
			end)

			it("refuses insufficient coin", function(own)
				local poor = Wallet.beginBuy(base, "b2", "south", "ore", 1000, 10)
				expect(poor.ok):toBe(false)
				expect(poor.reason):toBe("coin_insufficient")
			end)
		end

		do
			it("keeps both operation kinds bound to a book and refunds without mutating their snapshots", function(own)
				for _, begin in { Wallet.beginConsign, Wallet.beginBuy } do
					local base = Wallet.emptyState(7, 100, { ore = 5 })
					local begun = begin(base, "op", "north", "ore", 2, 10, "book-a")
					local state = assert(begun.state)
					local replay = begin(state, "op", "north", "ore", 2, 20, "book-a")
					expect(replay.replayed):toBe(true)
					expect(assert(replay.state).pending.op.startedAtSec):toBe(10)
					expect(begin(state, "op", "north", "ore", 2, 20, "book-b").reason):toBe("operation_conflict")
					local healed = assert(Wallet.heal(state, "op", false, 20).state)
					local refunded = assert(Wallet.refund(state, "op").state)
					expect(healed):toEqual(refunded)
					expect(healed.coin):toBe(100)
					expect(healed.goods.ore):toBe(5)
					expect(healed.pending.op):toBeNil()
					expect(state.pending.op.bookId):toBe("book-a")
					expect((healed.pending == state.pending)):toBe(false)
					expect((healed.goods == state.goods)):toBe(false)
					expect((table.isfrozen(healed))):toBe(true)
					expect((table.isfrozen(healed.pending))):toBe(true)
				end
			end)

			it("returns consign goods exactly once", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local consigned = Wallet.beginConsign(base, "op1", "north", "ore", 3, 10)
				local refunded = Wallet.refund(consigned.state, "op1")
				expect(refunded.ok):toBe(true)
				expect(refunded.replayed):toBe(false)
				expect(assert(refunded.state).goods.ore):toBe(5)
				expect(assert(refunded.state).pending.op1):toBeNil()
				local again = Wallet.refund(refunded.state, "op1")
				expect(again.replayed):toBe(true)
				expect(assert(again.state).goods.ore):toBe(5)
			end)

			it("returns a buy hold exactly once", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local buy = Wallet.beginBuy(base, "b1", "south", "ore", 40, 10)
				local refunded = Wallet.refund(buy.state, "b1")
				expect(refunded.ok):toBe(true)
				expect(assert(refunded.state).coin):toBe(100)
				local again = Wallet.refund(refunded.state, "b1")
				expect(again.replayed):toBe(true)
				expect(assert(again.state).coin):toBe(100)
			end)
		end

		do
			it("removes the pending consign without returning goods", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local consigned = Wallet.beginConsign(base, "op1", "north", "ore", 3, 10)
				local settled = Wallet.settleConsign(consigned.state, "op1")
				expect(settled.ok):toBe(true)
				expect(assert(settled.state).pending.op1):toBeNil()
				expect(assert(settled.state).goods.ore):toBe(2)
			end)

			it("refuses to settle a buy op as operation_conflict", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local buy = Wallet.beginBuy(base, "b1", "south", "ore", 40, 10)
				local conflict = Wallet.settleConsign(buy.state, "b1")
				expect(conflict.ok):toBe(false)
				expect(conflict.reason):toBe("operation_conflict")
			end)
		end

		do
			it("credits proceeds coin once and replays a second claim of the same receipt", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local receipt = {
					receiptId = "r1",
					ownerId = 7,
					kind = "proceeds",
					opId = "op1",
					coin = 50,
					goods = 0,
					issuedAtSec = 20,
				}
				local claimed = Wallet.claim(base, receipt, "ore")
				expect(claimed.ok):toBe(true)
				expect(claimed.replayed):toBe(false)
				expect(assert(claimed.state).coin):toBe(150)
				local again = Wallet.claim(claimed.state, receipt, "ore")
				expect(again.replayed):toBe(true)
				expect(assert(again.state).coin):toBe(150)
			end)

			it("adds goods on a return receipt", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local receipt = {
					receiptId = "r2",
					ownerId = 7,
					kind = "return",
					opId = "op1",
					coin = 0,
					goods = 4,
					issuedAtSec = 21,
				}
				local returned = Wallet.claim(base, receipt, "ore")
				expect(returned.ok):toBe(true)
				expect(assert(returned.state).goods.ore):toBe(9)
			end)

			it("credits a purchase from the matching pending buy and removes it", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local buy = Wallet.beginBuy(base, "b1", "south", "ore", 40, 10)
				local receipt = {
					receiptId = "r3",
					ownerId = 7,
					kind = "purchase",
					opId = "b1",
					coin = 10,
					goods = 3,
					issuedAtSec = 22,
				}
				local purchased = Wallet.claim(buy.state, receipt, "ore")
				expect(purchased.ok):toBe(true)
				expect(assert(purchased.state).coin):toBe(90)
				expect(assert(purchased.state).goods.ore):toBe(8)
				expect(assert(purchased.state).pending.b1):toBeNil()
			end)

			it("refuses a purchase receipt whose coin exceeds the hold", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local buy = Wallet.beginBuy(base, "b1", "south", "ore", 40, 10)
				local receipt = {
					receiptId = "r4",
					ownerId = 7,
					kind = "purchase",
					opId = "b1",
					coin = 50,
					goods = 3,
					issuedAtSec = 22,
				}
				local badCoin = Wallet.claim(buy.state, receipt, "ore")
				expect(badCoin.ok):toBe(false)
				expect(badCoin.reason):toBe("receipt_invalid")
			end)

			it("refuses a purchase with no matching pending buy", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local receipt = {
					receiptId = "r5",
					ownerId = 7,
					kind = "purchase",
					opId = "nope",
					coin = 0,
					goods = 1,
					issuedAtSec = 22,
				}
				local noPending = Wallet.claim(base, receipt, "ore")
				expect(noPending.ok):toBe(false)
				expect(noPending.reason):toBe("purchase_unmatched")
			end)

			it("refuses a receipt whose ownerId is another user", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local receipt = {
					receiptId = "r6",
					ownerId = 99,
					kind = "proceeds",
					opId = "op1",
					coin = 1,
					goods = 0,
					issuedAtSec = 1,
				}
				local notOwned = Wallet.claim(base, receipt, "ore")
				expect(notOwned.ok):toBe(false)
				expect(notOwned.reason):toBe("receipt_not_owned")
			end)
		end

		do
			it("settles a pending consign the book knows about, keeping goods debited", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local consigned = Wallet.beginConsign(base, "h1", "north", "ore", 2, 10)
				local healed = Wallet.heal(consigned.state, "h1", true, 20)
				expect(healed.ok):toBe(true)
				expect(healed.replayed):toBe(false)
				expect(assert(healed.state).pending.h1):toBeNil()
				expect(assert(healed.state).goods.ore):toBe(3)
			end)

			it("leaves a pending buy the book knows about pending, as a replay", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local bought = Wallet.beginBuy(base, "h2", "south", "ore", 40, 10)
				local healed = Wallet.heal(bought.state, "h2", true, 20)
				expect(healed.ok):toBe(true)
				expect(healed.replayed):toBe(true)
				expect((assert(healed.state).pending.h2 ~= nil)):toBe(true)
			end)

			it("refunds a pending op the book does not know about while it is still young", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local consigned = Wallet.beginConsign(base, "h1", "north", "ore", 2, 10)
				local healed = Wallet.heal(consigned.state, "h1", false, 15)
				expect(healed.ok):toBe(true)
				expect(assert(healed.state).pending.h1):toBeNil()
				expect(assert(healed.state).goods.ore):toBe(5)
			end)

			it("refuses heal_ambiguous once the op passes retention and leaves the state unchanged", function(own)
				local base = Wallet.emptyState(7, 100, { ore = 5 })
				local consigned = Wallet.beginConsign(base, "h1", "north", "ore", 2, 10)
				local healed = Wallet.heal(consigned.state, "h1", false, 10 + settings.healRetentionSec)
				expect(healed.ok):toBe(false)
				expect(healed.reason):toBe("heal_ambiguous")
				expect(healed.state):toBeNil()
				expect((assert(consigned.state).pending.h1 ~= nil)):toBe(true)
			end)
		end

		do
			it("refuses more than 32 pending ops with pending_full", function(own)
				local state: State? = Wallet.emptyState(1, 1000, {})
				for index = 1, 32 do
					local result = Wallet.beginBuy(state, "op" .. tostring(index), "north", "ore", 1, 10)
					expect(result.ok):toBe(true)
					state = result.state
				end
				local full = Wallet.beginBuy(state, "op33", "north", "ore", 1, 10)
				expect(full.ok):toBe(false)
				expect(full.reason):toBe("pending_full")
			end)
		end

		do
			it("projects a fresh deeply frozen ledger while leaving the stored input mutable", function(own)
				local raw = {
					schemaVersion = 1,
					pending = {
						op = {
							kind = "buy",
							realmId = "north",
							materialId = "ore",
							count = 0,
							hold = 40,
							startedAtSec = 10,
						},
					},
					claimedOrder = { "receipt" },
				}
				local projected = assert(Wallet.projectLedger(7, raw))
				expect((projected.pending == raw.pending)):toBe(false)
				expect((projected.pending.op == raw.pending.op)):toBe(false)
				expect((projected.claimedOrder == raw.claimedOrder)):toBe(false)
				expect((table.isfrozen(projected))):toBe(true)
				expect((table.isfrozen(projected.pending))):toBe(true)
				expect((table.isfrozen(projected.pending.op))):toBe(true)
				expect((table.isfrozen(projected.claimedOrder))):toBe(true)
				expect((table.isfrozen(raw.pending.op))):toBe(false)
				raw.pending.op.hold = 1
				raw.claimedOrder[1] = "changed"
				expect(projected.pending.op.hold):toBe(40)
				expect(projected.claimedOrder[1]):toBe("receipt")
			end)

			it("splits a wallet into the ledger the profile stores and composes it back", function(own)
				local begun: Result =
					Wallet.beginConsign(Wallet.emptyState(7, 50, { ore = 5 }), "op1", "north", "ore", 2, 10)
				local ledger: Ledger? = Wallet.ledgerOf(begun.state)
				expect(assert(ledger).pending.op1.count):toBe(2)
				expect(assert(Value.raw(ledger)).coin):toBeNil()
				local again: State? = Wallet.compose(7, 50, { ore = 3 }, ledger)
				expect(assert(again).pending.op1.count):toBe(2)
				expect(assert(again).coin):toBe(50)
			end)

			it("accepts the empty ledger and refuses a malformed stored ledger", function(own)
				expect((Wallet.projectLedger(7, Wallet.emptyLedger()) ~= nil)):toBe(true)
				expect((Wallet.projectLedger(7, { schemaVersion = 2, pending = {}, claimedOrder = {} }))):toBeNil()
				expect((Wallet.projectLedger(7, { schemaVersion = 1, pending = { op = {} }, claimedOrder = {} }))):toBeNil()
				expect((Wallet.projectLedger(7, nil))):toBeNil()
				expect((Wallet.projectLedger(7, { schemaVersion = 1, pending = {}, claimedOrder = {}, coin = 5 }))):toBeNil()
			end)
		end

		do
			it("sells goods for floor coin and buys goods for ceiling coin in one step", function(own)
				local state = Wallet.emptyState(7, 10, { ore = 3 })
				local sold: Result = Wallet.npcTrade(state, "sell", "ore", 3, 4)
				expect(sold.ok):toBe(true)
				expect(assert(sold.state).coin):toBe(22)
				expect(assert(sold.state).goods.ore):toBeNil()
				local bought: Result = Wallet.npcTrade(sold.state, "buy", "ore", 2, 11)
				expect(bought.ok):toBe(true)
				expect(assert(bought.state).coin):toBe(0)
				expect(assert(bought.state).goods.ore):toBe(2)
				expect((next(assert(bought.state).pending))):toBeNil()
			end)

			it("refuses missing goods, missing coin, and an unknown side without a state", function(own)
				local state = Wallet.emptyState(7, 10, { ore = 1 })
				expect(Wallet.npcTrade(state, "sell", "ore", 2, 4).reason):toBe("goods_insufficient")
				expect(Wallet.npcTrade(state, "buy", "ore", 1, 11).reason):toBe("coin_insufficient")
				expect(Wallet.npcTrade(state, "gift", "ore", 1, 1).reason):toBe("request_invalid")
				expect(Wallet.npcTrade(state, "buy", "ore", 1, 0).reason):toBe("request_invalid")
				expect(Wallet.npcTrade(state, "buy", "ore", 1, 10).ok):toBe(true)
			end)
		end

		it("uses configured realms, identity, currency, goods, time and pending limits", function(own)
			local cfg: Wallets.Config = {
				claimedWindow = 1,
				healRetentionSec = 3,
				maxPending = 1,
				maxId = 2,
				maxCount = 3,
				maxCoin = 10,
				maxTime = 10,
				realms = { zone = true },
			}
			local wallet = Wallets.wallet(cfg)
			local state = assert(wallet.emptyState(10, 10, { ab = 3 }))
			expect(wallet.emptyState(11, 10, {})):toBeNil()
			expect(wallet.emptyState(10, 11, {})):toBeNil()
			expect(wallet.emptyState(10, 10, { ab = 4 })):toBeNil()
			expect(wallet.emptyState(10, 10, { abc = 1 })):toBeNil()
			expect(wallet.beginBuy(state, "abc", "zone", "ab", 1, 7).reason):toBe("request_invalid")
			expect(wallet.beginBuy(state, "a", "north", "ab", 1, 7).reason):toBe("request_invalid")
			expect(wallet.beginBuy(state, "a", "zone", "abc", 1, 7).reason):toBe("request_invalid")
			expect(wallet.beginBuy(state, "a", "zone", "ab", 1, 7, "abc").reason):toBe("request_invalid")
			expect(wallet.beginBuy(state, "a", "zone", "ab", 11, 7).reason):toBe("request_invalid")
			expect(wallet.beginConsign(state, "a", "zone", "ab", 4, 7).reason):toBe("request_invalid")
			expect(wallet.beginBuy(state, "a", "zone", "ab", 1, 11).reason):toBe("request_invalid")
			local begun = wallet.beginBuy(state, "a", "zone", "ab", 1, 7, "bk")
			expect(begun.ok):toBe(true)
			expect(wallet.beginBuy(begun.state, "b", "zone", "ab", 1, 7).reason):toBe("pending_full")
			expect(wallet.heal(begun.state, "a", false, 9).ok):toBe(true)
			expect(wallet.heal(begun.state, "a", false, 10).reason):toBe("heal_ambiguous")
			local function claim(previous: unknown, id: string): Wallets.Result
				return wallet.claim(previous, {
					receiptId = id,
					ownerId = 10,
					kind = "proceeds",
					opId = "a",
					coin = 0,
					goods = 0,
					issuedAtSec = 0,
				}, "ab")
			end
			local first = claim(state, "r1")
			expect(claim(first.state, "r1").replayed):toBe(true)
			local second = claim(first.state, "r2")
			expect(assert(second.state).claimedOrder):toEqual({ "r2" })
			expect(claim(second.state, "r1").replayed):toBe(false)
			expect(wallet.npcTrade(state, "sell", "ab", 4, 1).reason):toBe("request_invalid")
			expect(wallet.npcTrade(state, "sell", "ab", 1, 1).reason):toBe("coin_overflow")
		end)
	end)

	it("returns a frozen wallet without freezing its configuration", function()
		expect(table.isfrozen(Wallet)):toBe(true)
		expect(table.isfrozen(settings)):toBe(false)
	end)
end
