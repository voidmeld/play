--!strict
local Bdd = require("@verify/src/bdd")
local Economy = require("../../../tools/fixtures/economy")
local Spec = require("../../../tools/fixtures/spec")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")
local Wallets = require("./wallet")

local config = table.clone(Economy.wallet)
config.claimedWindow, config.healRetentionSec, config.maxPending, config.maxId = 512, 40 * 86400, 32, 128
config.maxCount, config.maxCoin, config.maxTime, config.realms =
	1e9, 1e12, 1e12, { north = true, south = true, east = true }
local W = Wallets.wallet(config)

type State = Wallets.State

local function ok(r: Wallets.Result): State
	assert(r.ok, r.reason or "expected ok")
	return assert(r.state)
end
local function receiptOf(id: string, u: number, kind: string, op: string, coin: number, goods: number, at: number)
	return { receiptId = id, ownerId = u, kind = kind, opId = op, coin = coin, goods = goods, issuedAtSec = at }
end
local function consign(s: unknown, op: string, n: number, r: string?)
	return W.beginConsign(s, op, r or "north", "ore", n, 10)
end
local function buy(s: unknown, op: string, h: number)
	return W.beginBuy(s, op, "south", "ore", h, 10)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local base = W.emptyState(7, 100, { ore = 5 })
	local c1, b1 = consign(base, "op1", 3).state, buy(base, "b1", 40).state
	local is = Spec.is
	local function ref(name: string, r: Wallets.Result, why: string)
		it(name, function()
			is(r.ok, false, r.reason, why)
		end)
	end

	describe("wallet", function()
		it("projects an empty wallet state", function()
			local s = assert(base)
			is(s.userId, 7, s.coin, 100, s.goods.ore, 5)
		end)
		it("refuses a zero or negative goods count and a bad userId", function()
			is(W.emptyState(7, 100, { ore = 0 }), nil, W.emptyState(7, 100, { ore = -1 }), nil)
			is(W.emptyState(0, 100, { ore = 5 }), nil, W.emptyState(-1, 100, { ore = 5 }), nil)
		end)
		it("debits goods and records a pending consign", function()
			local r = consign(base, "op1", 3)
			local s = ok(r)
			is(r.replayed, false, s.goods.ore, 2, s.pending.op1.kind, "consign", s.pending.op1.count, 3)
		end)
		it("replays an exact repeat of the same opId and body", function()
			local a = consign(c1, "op1", 3)
			is(a.ok, true, a.replayed, true, assert(a.state).goods.ore, 2)
		end)
		ref(
			"refuses the same opId with a different count as operation_conflict",
			consign(c1, "op1", 2),
			"operation_conflict"
		)
		ref("refuses insufficient goods", consign(base, "op2", 6), "goods_insufficient")
		ref("refuses a foreign realm id", consign(base, "op3", 1, "contested"), "request_invalid")
		it("debits coin into a hold", function()
			local s = ok(buy(base, "b1", 40))
			is(s.coin, 60, s.pending.b1.kind, "buy", s.pending.b1.hold, 40)
		end)
		ref("refuses insufficient coin", buy(base, "b2", 1000), "coin_insufficient")
		it("keeps both operation kinds bound to a book and refunds without mutating their snapshots", function()
			local ops: { typeof(W.beginConsign) } = { W.beginConsign, W.beginBuy }
			for _, begin in ops do
				local s = ok(begin(base, "op", "north", "ore", 2, 10, "book-a"))
				local replay = begin(s, "op", "north", "ore", 2, 20, "book-a")
				is(replay.replayed, true, assert(replay.state).pending.op.startedAtSec, 10)
				is(begin(s, "op", "north", "ore", 2, 20, "book-b").reason, "operation_conflict")
				local healed = ok(W.heal(s, "op", false, 20))
				expect(healed):toEqual(ok(W.refund(s, "op")))
				is(healed.coin, 100, healed.goods.ore, 5, healed.pending.op, nil, s.pending.op.bookId, "book-a")
				is(healed.pending == s.pending, false, healed.goods == s.goods, false, Spec.deepFrozen(healed), true)
			end
		end)
		it("returns consign goods exactly once", function()
			local r = W.refund(c1, "op1")
			local s = ok(r)
			local a = W.refund(s, "op1")
			is(r.replayed, false, s.goods.ore, 5, s.pending.op1, nil, a.replayed, true, assert(a.state).goods.ore, 5)
		end)
		it("returns a buy hold exactly once", function()
			local s = ok(W.refund(b1, "b1"))
			local a = W.refund(s, "b1")
			is(s.coin, 100, a.replayed, true, assert(a.state).coin, 100)
		end)
		it("removes the pending consign without returning goods", function()
			local s = ok(W.settleConsign(c1, "op1"))
			is(s.pending.op1, nil, s.goods.ore, 2)
		end)
		ref("refuses to settle a buy op as operation_conflict", W.settleConsign(b1, "b1"), "operation_conflict")
		it("credits proceeds coin once and replays a second claim of the same receipt", function()
			local r = receiptOf("r1", 7, "proceeds", "op1", 50, 0, 20)
			local f = W.claim(base, r, "ore")
			local a = W.claim(f.state, r, "ore")
			is(f.ok, true, f.replayed, false, assert(f.state).coin, 150, a.replayed, true, assert(a.state).coin, 150)
		end)
		it("adds goods on a return receipt", function()
			is(ok(W.claim(base, receiptOf("r2", 7, "return", "op1", 0, 4, 21), "ore")).goods.ore, 9)
		end)
		it("credits a purchase from the matching pending buy and removes it", function()
			local s = ok(W.claim(b1, receiptOf("r3", 7, "purchase", "b1", 10, 3, 22), "ore"))
			is(s.coin, 90, s.goods.ore, 8, s.pending.b1, nil)
		end)
		ref(
			"refuses a purchase receipt whose coin exceeds the hold",
			W.claim(b1, receiptOf("r4", 7, "purchase", "b1", 50, 3, 22), "ore"),
			"receipt_invalid"
		)
		ref(
			"refuses a purchase with no matching pending buy",
			W.claim(base, receiptOf("r5", 7, "purchase", "nope", 0, 1, 22), "ore"),
			"purchase_unmatched"
		)
		ref(
			"refuses a receipt whose ownerId is another user",
			W.claim(base, receiptOf("r6", 99, "proceeds", "op1", 1, 0, 1), "ore"),
			"receipt_not_owned"
		)
		it("settles a pending consign the book knows about, keeping goods debited", function()
			local h = W.heal(consign(base, "h1", 2).state, "h1", true, 20)
			local s = ok(h)
			is(h.replayed, false, s.pending.h1, nil, s.goods.ore, 3)
		end)
		it("leaves a pending buy the book knows about pending, as a replay", function()
			local h = W.heal(buy(base, "h2", 40).state, "h2", true, 20)
			is(h.ok, true, h.replayed, true, assert(h.state).pending.h2 ~= nil, true)
		end)
		it("refunds a pending op the book does not know about while it is still young", function()
			local s = ok(W.heal(consign(base, "h1", 2).state, "h1", false, 15))
			is(s.pending.h1, nil, s.goods.ore, 5)
		end)
		it("refuses heal_ambiguous once the op passes retention and leaves the state unchanged", function()
			local c = consign(base, "h1", 2)
			local h = W.heal(c.state, "h1", false, 10 + config.healRetentionSec)
			is(h.ok, false, h.reason, "heal_ambiguous", h.state, nil, assert(c.state).pending.h1 ~= nil, true)
		end)
		it("refuses more than 32 pending ops with pending_full", function()
			local s: State? = W.emptyState(1, 1000, {})
			for i = 1, 32 do
				s = ok(W.beginBuy(s, "op" .. i, "north", "ore", 1, 10))
			end
			local full = W.beginBuy(s, "op33", "north", "ore", 1, 10)
			is(full.ok, false, full.reason, "pending_full")
		end)
		it("projects a fresh deeply frozen ledger while leaving the stored input mutable", function()
			local op = { kind = "buy", realmId = "north", materialId = "ore", count = 0, hold = 40, startedAtSec = 10 }
			local raw = { schemaVersion = 1, pending = { op = op }, claimedOrder = { "receipt" } }
			local p = assert(W.projectLedger(7, raw))
			is(p.pending == raw.pending, false, p.pending.op == raw.pending.op, false)
			is(p.claimedOrder == raw.claimedOrder, false)
			is(Spec.deepFrozen(p), true, table.isfrozen(raw.pending.op), false)
			raw.pending.op.hold, raw.claimedOrder[1] = 1, "changed"
			is(p.pending.op.hold, 40, p.claimedOrder[1], "receipt")
		end)
		it("splits a wallet into the ledger the profile stores and composes it back", function()
			local l = W.ledgerOf(consign(W.emptyState(7, 50, { ore = 5 }), "op1", 2).state)
			local a = assert(W.compose(7, 50, { ore = 3 }, l))
			is(assert(l).pending.op1.count, 2, assert(Value.raw(l)).coin, nil, a.pending.op1.count, 2, a.coin, 50)
		end)
		it("accepts the empty ledger and refuses a malformed stored ledger", function()
			is(W.projectLedger(7, W.emptyLedger()) ~= nil, true, W.projectLedger(7, nil), nil)
			is(W.projectLedger(7, { schemaVersion = 2, pending = {}, claimedOrder = {} }), nil)
			is(W.projectLedger(7, { schemaVersion = 1, pending = { op = {} }, claimedOrder = {} }), nil)
			is(W.projectLedger(7, { schemaVersion = 1, pending = {}, claimedOrder = {}, coin = 5 }), nil)
		end)
		it("sells goods for floor coin and buys goods for ceiling coin in one step", function()
			local sold = ok(W.npcTrade(W.emptyState(7, 10, { ore = 3 }), "sell", "ore", 3, 4))
			local bought = ok(W.npcTrade(sold, "buy", "ore", 2, 11))
			is(sold.coin, 22, sold.goods.ore, nil, bought.coin, 0, bought.goods.ore, 2, next(bought.pending), nil)
		end)
		it("refuses missing goods, missing coin, and an unknown side without a state", function()
			local s = W.emptyState(7, 10, { ore = 1 })
			is(W.npcTrade(s, "sell", "ore", 2, 4).reason, "goods_insufficient")
			is(W.npcTrade(s, "buy", "ore", 1, 11).reason, "coin_insufficient")
			is(W.npcTrade(s, "gift", "ore", 1, 1).reason, "request_invalid")
			is(W.npcTrade(s, "buy", "ore", 1, 0).reason, "request_invalid")
			is(W.npcTrade(s, "buy", "ore", 1, 10).ok, true)
		end)
		it("uses configured realms, identity, currency, goods, time and pending limits", function()
			local c = table.clone(Economy.wallet)
			c.claimedWindow, c.healRetentionSec, c.maxPending = 1, 3, 1
			c.maxId, c.maxCount, c.maxCoin, c.maxTime, c.realms = 2, 3, 10, 10, { zone = true }
			local w = Wallets.wallet(c)
			local s = assert(w.emptyState(10, 10, { ab = 3 }))
			is(w.emptyState(11, 10, {}), nil, w.emptyState(10, 11, {}), nil, w.emptyState(10, 10, { ab = 4 }), nil)
			is(w.emptyState(10, 10, { abc = 1 }), nil)
			is(w.beginBuy(s, "abc", "zone", "ab", 1, 7).reason, "request_invalid")
			is(w.beginBuy(s, "a", "north", "ab", 1, 7).reason, "request_invalid")
			is(w.beginBuy(s, "a", "zone", "abc", 1, 7).reason, "request_invalid")
			is(w.beginBuy(s, "a", "zone", "ab", 1, 7, "abc").reason, "request_invalid")
			is(w.beginBuy(s, "a", "zone", "ab", 11, 7).reason, "request_invalid")
			is(w.beginConsign(s, "a", "zone", "ab", 4, 7).reason, "request_invalid")
			local b = w.beginBuy(s, "a", "zone", "ab", 1, 7, "bk")
			is(w.beginBuy(s, "a", "zone", "ab", 1, 11).reason, "request_invalid", b.ok, true)
			is(w.beginBuy(b.state, "b", "zone", "ab", 1, 7).reason, "pending_full")
			is(w.heal(b.state, "a", false, 9).ok, true, w.heal(b.state, "a", false, 10).reason, "heal_ambiguous")
			local f = w.claim(s, receiptOf("r1", 10, "proceeds", "a", 0, 0, 0), "ab")
			local g = w.claim(f.state, receiptOf("r2", 10, "proceeds", "a", 0, 0, 0), "ab")
			expect(assert(g.state).claimedOrder):toEqual({ "r2" })
			is(w.claim(f.state, receiptOf("r1", 10, "proceeds", "a", 0, 0, 0), "ab").replayed, true)
			is(w.claim(g.state, receiptOf("r1", 10, "proceeds", "a", 0, 0, 0), "ab").replayed, false)
			is(w.npcTrade(s, "sell", "ab", 4, 1).reason, "request_invalid")
			is(w.npcTrade(s, "sell", "ab", 1, 1).reason, "coin_overflow")
		end)
	end)
	it("returns a frozen wallet without freezing its configuration", function()
		is(table.isfrozen(W), true, table.isfrozen(config), false)
	end)
end
