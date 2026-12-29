--!strict
local Bdd = require("@verify/src/bdd")
local Books = require("./book")
local Economy = require("../../../tools/fixtures/economy")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local config = table.clone(Economy.book)
config.listingTtlSec, config.minFeeBps, config.maxFeeBps = 48 * 3600, 300, 500
config.maxListings, config.maxReceipts, config.maxReceiptsPerOwner = 600, 2000, 160
config.operationRetentionSec, config.actorWindowSec = 45 * 86400, 86400
config.maxOperations, config.maxOperationsPerActor, config.maxListingsPerSeller = 4096, 256, 20
config.maxCount, config.maxPrice, config.maxId, config.maxTime, config.maxCoin = 1e6, 1e9, 128, 1e12, 1e12
config.maxSearch, config.realms = 20, { north = true, south = true, east = true }

local Book, T0 = Books.book(config), 1000
type State = Books.State
type Receipt = Books.Receipt
type BookApi = typeof(Book)

local function empty(): State
	return assert(Book.emptyState("north", "ore"))
end
local function listCommand(op: string, u: number, n: number, p: number, r: string?, item: string?)
	return {
		kind = "list",
		opId = op,
		actorId = u,
		actorRealmId = r or "north",
		count = n,
		unitPrice = p,
		itemId = item,
	}
end
local function fillCommand(op: string, u: number, q: number, ceil: number, h: number, r: string?, item: string?)
	local c: { [string]: unknown } = { kind = "fill", opId = op, actorId = u, actorRealmId = r or "north" }
	c.quantity, c.ceilingUnitPrice, c.holdCoin, c.itemId = q, ceil, h, item
	return c
end
local function cancelCommand(op: string, u: number, id: string)
	return { kind = "cancel", opId = op, actorId = u, listingId = id }
end
local function acknowledgeCommand(op: string, u: number, ids: { string }, done: { unknown }?)
	return { kind = "ack", opId = op, actorId = u, receiptIds = ids, settledOpIds = done }
end
local function sweepCommand(op: string)
	return { kind = "sweep", opId = op }
end
local function voidCommand(op: string)
	return { kind = "void", opId = op }
end
local function list(s: unknown, op: string, u: number, n: number, p: number, at: number, r: string?)
	return Book.apply(s, listCommand(op, u, n, p, r), at)
end
local function fill(s: State?, op: string, u: number, q: number, c: number, h: number, at: number, r: string?)
	return Book.apply(s, fillCommand(op, u, q, c, h, r), at)
end
local function ok(r: Books.Result): State
	assert(r.ok, r.reason or "expected ok")
	return assert(r.state)
end
local function seeded(): State
	return ok(
		list(list(list(empty(), "l1", 11, 3, 10, T0).state, "l2", 12, 5, 8, T0 + 1).state, "l3", 13, 4, 8, T0 + 2)
	)
end
local function mkBook(patch: (Books.Config) -> ()): BookApi
	local c = table.clone(config)
	patch(c)
	return Books.book(c)
end
local function makeReceipts(n: number, each: number, coin: number, u0: number?, pfx: string?): { Receipt }
	local out: { Receipt }, p, s0 = {}, pfx or "sale-", u0 or 1
	for o = s0, s0 + n - 1 do
		for i = 1, each do
			local tag = ("%s%d-%d"):format(p, o, i)
			local r: Receipt = {
				receiptId = tag .. ":proceeds:1",
				ownerId = o,
				kind = "proceeds",
				opId = tag,
				coin = coin,
				goods = 0,
				issuedAtSec = T0,
			}
			table.insert(out, r)
		end
	end
	return out
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local is = Spec.is

	describe("book", function()
		it("lists into a 48-hour realm-local book at the default 5% burning cut", function()
			local s = ok(list(empty(), "l1", 11, 3, 10, T0))
			local l = s.listings[1]
			is(l.listingId, "l1", l.expiresAtSec - l.listedAtSec, 48 * 3600, s.feeBps, 500)
			is(Book.emptyState("north", "ore", 200), nil, Book.emptyState("north", "ore", 600), nil)
			is(Book.emptyState("north", "ore", 300) ~= nil, true)
		end)
		it("fills a bundle cheapest first, then by listing time, burning the cut per seller", function()
			local result = fill(seeded(), "b1", 20, 7, 10, 70, T0 + 10)
			local s, pr: { [number]: number }, buy: Receipt? = ok(result), {}, nil
			for _, r in assert(result.receipts) do
				if r.kind == "proceeds" then
					pr[r.ownerId] = r.coin
				elseif r.kind == "purchase" then
					buy = r
				end
			end
			local p = assert(buy)
			is(pr[12], 38, pr[13], 15, pr[11], nil, p.goods, 7)
			is(p.coin, 56, s.burnedCoin, 3, #s.listings, 2, s.listings[2].count, 2)
		end)
		it("fills partially when supply under the ceiling is short and refuses when none is left", function()
			local result = fill(seeded(), "b1", 20, 50, 8, 400, T0 + 10)
			local rs = assert(result.receipts)
			is(result.ok, true, rs[#rs].goods, 9, fill(seeded(), "b2", 20, 1, 7, 7, T0 + 10).reason, "no_supply")
		end)
		it("never fills from the buyer's own listings and refuses a foreign realm or a short hold", function()
			local own = list(empty(), "l1", 20, 3, 5, T0).state
			is(fill(own, "b1", 20, 1, 5, 5, T0 + 1).reason, "no_supply")
			is(fill(seeded(), "b1", 20, 1, 10, 10, T0 + 10, "south").reason, "realm_foreign")
			is(fill(seeded(), "b1", 20, 7, 10, 55, T0 + 10).reason, "hold_insufficient")
			is(list(empty(), "l1", 11, 1, 1, T0, "east").reason, "realm_foreign")
		end)
		it("returns an expired listing's goods once as a return receipt", function()
			local ttl = T0 + config.listingTtlSec
			local later = ok(Book.apply(list(empty(), "l1", 11, 3, 10, T0).state, sweepCommand("s1"), ttl))
			local rs = assert(Book.receiptsFor(later, 11))
			local again = ok(Book.apply(later, sweepCommand("s2"), ttl + 5))
			is(#later.listings, 0, #rs, 1, rs[1].kind, "return", rs[1].goods, 3)
			is(#assert(Book.receiptsFor(again, 11)), 1, fill(later, "b1", 20, 1, 10, 10, ttl).reason, "no_supply")
		end)
		it("preserves admitted stored fees and expiries independently of new listing policy", function()
			local s = table.clone(ok(list(empty(), "l1", 11, 3, 100, T0)))
			s.feeBps, s.listings = config.minFeeBps, { table.clone(s.listings[1]) }
			s.listings[1].expiresAtSec = T0 + 123
			local read = assert(Book.projectState(s))
			is(read.feeBps, config.minFeeBps, read.listings[1].expiresAtSec, T0 + 123)
			is(ok(fill(s, "b1", 20, 3, 100, 300, T0 + 10)).burnedCoin, 9)
			s.listings[1].expiresAtSec = T0 - 1
			is(Book.projectState(s), nil)
		end)
		it("keeps each item in a category book apart and returns exactly that item", function()
			local cat = Book.emptyState("north", "category.gear_weapon")
			is(Book.apply(cat, listCommand("n1", 11, 1, 10), T0).reason, "command_invalid")
			is(Book.apply(empty(), listCommand("n2", 11, 1, 10, nil, "sword"), T0).reason, "command_invalid")
			local s = Book.apply(
				Book.apply(cat, listCommand("a", 11, 1, 30, nil, "sword_fine"), T0).state,
				listCommand("b", 11, 1, 10, nil, "sword"),
				T0
			).state
			local b = Book.apply(s, fillCommand("buy-fine", 20, 1, 50, 50, nil, "sword_fine"), T0 + 1)
			local bs, br = ok(b), assert(b.receipts)[2]
			is(Book.apply(s, fillCommand("buy-nil", 20, 1, 50, 50), T0 + 1).reason, "command_invalid")
			is(Book.apply(s, fillCommand("buy-axe", 20, 1, 50, 50, nil, "axe"), T0 + 1).reason, "no_supply")
			is(br.itemId, "sword_fine", br.coin, 30, #bs.listings, 1, bs.listings[1].itemId, "sword")
			is(assert(Book.apply(s, cancelCommand("c", 11, "a"), T0 + 1).receipts)[1].itemId, "sword_fine")
			local er = assert(Book.receiptsFor(Book.apply(s, sweepCommand("s"), T0 + config.listingTtlSec).state, 11))
			is(#er, 2, er[1].itemId ~= nil, true, #assert(Book.search(s, { itemId = "sword" }, T0 + 1)), 1)
			is(Book.projectState(s) ~= nil, true)
		end)
		it("cancels only the seller's own open listing", function()
			local s = seeded()
			local c = Book.apply(s, cancelCommand("c2", 11, "l1"), T0 + 5)
			is(Book.apply(s, cancelCommand("c1", 12, "l1"), T0 + 5).reason, "listing_not_owned", c.ok, true)
			is(assert(c.receipts)[1].goods, 3)
			is(Book.apply(c.state, cancelCommand("c3", 11, "l1"), T0 + 6).reason, "listing_closed")
		end)
		it("drops a receipt only when its owner acknowledges it", function()
			local sold = fill(seeded(), "b1", 20, 2, 10, 20, T0 + 10).state
			local o = Book.apply(sold, acknowledgeCommand("a1", 99, { "b1:purchase" }), T0 + 11).state
			local w = Book.apply(sold, acknowledgeCommand("a2", 20, { "b1:purchase" }), T0 + 11).state
			is(#assert(Book.receiptsFor(o, 20)), 1, #assert(Book.receiptsFor(w, 20)), 0)
		end)
		it("replays an exact operation without change and refuses a changed reuse", function()
			local f = fill(seeded(), "b1", 20, 2, 10, 20, T0 + 10)
			local r = fill(f.state, "b1", 20, 2, 10, 20, T0 + 11)
			is(r.ok, true, r.replayed, true, assert(r.state).burnedCoin, assert(f.state).burnedCoin)
			is(fill(f.state, "b1", 20, 3, 10, 30, T0 + 11).reason, "operation_conflict")
			is(Book.knowsOperation(f.state, "b1"), true, Book.knowsOperation(f.state, "b9"), false)
		end)
		it("does not record a refused operation", function()
			local r = fill(seeded(), "b1", 20, 1, 7, 7, T0 + 10)
			is(r.ok, false, r.state, nil, Book.knowsOperation(seeded(), "b1"), false)
		end)
		it("refuses a backward clock, a malformed state, and an unknown command", function()
			is(list(seeded(), "l9", 14, 1, 1, T0).reason, "clock_regressed")
			is(list({ schemaVersion = 1 }, "l9", 14, 1, 1, T0).reason, "state_invalid")
			is(Book.apply(seeded(), { kind = "gift", opId = "g1" }, T0 + 5).reason, "command_invalid")
		end)
		it(
			"reads unit price, then listing time, then id, hiding expired rows, with seller, ceiling and limit",
			function()
				local s, ttl = seeded(), T0 + config.listingTtlSec
				local rows = assert(Book.search(s, {}, T0 + 10))
				is(rows[1].listingId, "l2", rows[2].listingId, "l3", rows[3].listingId, "l1")
				is(#assert(Book.search(s, { sellerId = 11 }, T0 + 10)), 1)
				is(#assert(Book.search(s, { ceilingUnitPrice = 8 }, T0 + 10)), 2)
				is(#assert(Book.search(s, { limit = 1 }, T0 + 10)), 1, Book.search(s, { limit = 21 }, T0 + 10), nil)
				is(#assert(Book.search(s, {}, ttl + 1)), 1, #assert(Book.search(s, {}, ttl + 2)), 0)
			end
		)
		it("answers an exact replay even after a later write moved the book clock", function()
			local f = fill(seeded(), "b1", 20, 2, 10, 20, T0 + 10)
			local r = fill(list(f.state, "l9", 14, 1, 5, T0 + 100).state, "b1", 20, 2, 10, 20, T0 + 10)
			is(r.ok, true, r.replayed, true)
		end)
		it(
			"voids an unknown operation so a late write with that id refuses, and reports a landed one as known",
			function()
				local v = Book.apply(seeded(), voidCommand("late"), T0 + 10)
				local a, k =
					Book.apply(v.state, voidCommand("late"), T0 + 12), Book.apply(seeded(), voidCommand("l1"), T0 + 10)
				is(v.ok, true, v.fence, "voided", list(v.state, "late", 14, 1, 5, T0 + 11).reason, "operation_void")
				is(a.fence, "voided", a.replayed, true, k.fence, "known", k.replayed, true)
			end
		)
		it("keeps hashed list, cancel, and fill operations but never acks or sweeps", function()
			local sold = ok(fill(seeded(), "b1", 20, 2, 10, 20, T0 + 10))
			local sw = ok(
				Book.apply(
					Book.apply(sold, acknowledgeCommand("a1", 20, { "b1:purchase" }), T0 + 11).state,
					sweepCommand("s1"),
					T0 + 12
				)
			)
			is(#sold.operations.b1.fingerprint, 16, #sw.operationOrder, #sold.operationOrder)
			is(Book.knowsOperation(sw, "a1"), false)
		end)
		it("caps open listings per seller and kept operations per actor", function()
			local s: State?, loop: State?, at, why: string? = empty(), empty(), T0, nil
			for i = 1, config.maxListingsPerSeller do
				s = list(s, "l" .. i, 11, 1, 5, T0 + i).state
			end
			for i = 1, config.maxOperationsPerActor do
				at += 1
				local l = list(loop, "x" .. i, 12, 1, 5, at)
				if not l.ok then
					why = l.reason
					break
				end
				at += 1
				local c = Book.apply(l.state, cancelCommand("c" .. i, 12, "x" .. i), at)
				if not c.ok then
					why = c.reason
					break
				end
				loop = Book.apply(c.state, acknowledgeCommand("a" .. i, 12, { "return:x" .. i }), at).state
			end
			is(list(s, "l99", 11, 1, 5, T0 + 50).reason, "seller_listing_cap", why, "actor_saturated")
			is(list(loop, "other", 13, 1, 5, at + 1).ok, true)
		end)
		it("still acknowledges receipts when the book holds its maximum receipts", function()
			local s = table.clone(seeded())
			s.receipts = makeReceipts(1, 2000, 1, 30, "r")
			local full = Book.projectState(s)
			local sw = ok(Book.apply(full, sweepCommand("s1"), T0 + config.listingTtlSec + 5))
			local ak = ok(
				Book.apply(
					sw,
					acknowledgeCommand("a1", 30, { sw.receipts[1].receiptId }),
					T0 + config.listingTtlSec + 6
				)
			)
			is(full ~= nil, true, fill(full, "b1", 20, 1, 10, 10, T0 + 10).reason, "book_saturated")
			is(#sw.receipts, 2003, Book.projectState(sw) ~= nil, true, #ak.receipts, 2002)
		end)
		it("forgets an operation once it is older than the retention, however few ops the book holds", function()
			local s = list(empty(), "l1", 11, 1, 5, T0).state
			local later = list(s, "l2", 12, 1, 5, T0 + config.operationRetentionSec).state
			local young = list(s, "l3", 12, 1, 5, T0 + config.operationRetentionSec - 1).state
			is(Book.knowsOperation(later, "l1"), false, Book.knowsOperation(later, "l2"), true)
			is(Book.knowsOperation(young, "l1"), true)
		end)
		it("counts only the last day's operations toward an actor's cap", function()
			local s: State?, at = empty(), T0
			for i = 1, config.maxOperationsPerActor / 2 do
				at += 1
				s = list(s, "x" .. i, 12, 1, 5, at).state
				s = Book.apply(
					Book.apply(s, cancelCommand("c" .. i, 12, "x" .. i), at).state,
					acknowledgeCommand("a" .. i, 12, { "return:x" .. i }),
					at
				).state
			end
			is(list(s, "blocked", 12, 1, 5, at + 1).reason, "actor_saturated")
			is(list(s, "fresh", 12, 1, 5, at + 86400).ok, true)
		end)
		it("neither lists for, sells to, nor fills from an owner holding the maximum unclaimed receipts", function()
			local raw = table.clone(seeded())
			raw.receipts = makeReceipts(1, config.maxReceiptsPerOwner, 1, 12, "p")
			local cr, buyer = Book.projectState(raw), table.clone(raw)
			buyer.receipts = makeReceipts(1, config.maxReceiptsPerOwner, 1, 20, "p")
			local bought = fill(cr, "b1", 20, 1, 10, 10, T0 + 5)
			is(list(cr, "l9", 12, 1, 5, T0 + 5).reason, "receipts_unclaimed", bought.ok, true)
			is(assert(bought.receipts)[1].ownerId, 13)
			is(fill(Book.projectState(buyer), "b2", 20, 1, 10, 10, T0 + 5).reason, "receipts_unclaimed")
		end)
		it("uses configured realm, identity, numeric and search bounds", function()
			local c = table.clone(config)
			c.realms, c.listingTtlSec, c.maxSearch = { zone = true }, 2, 1
			c.maxId, c.maxCount, c.maxPrice, c.maxCoin, c.maxTime = 2, 3, 4, 10, 10
			local b = Books.book(c)
			local s = assert(b.emptyState("zone", "ab", nil))
			local ls = b.apply(s, listCommand("ab", 10, 3, 4, "zone"), 1)
			is(b.emptyState("north", "ab", nil), nil, b.emptyState("zone", "abc", nil), nil, ls.ok, true)
			is(b.apply(s, listCommand("abc", 10, 1, 1, "zone"), 1).reason, "command_invalid")
			is(b.apply(s, listCommand("ab", 10, 4, 1, "zone"), 1).reason, "command_invalid")
			is(b.apply(s, listCommand("ab", 10, 1, 5, "zone"), 1).reason, "command_invalid")
			is(b.apply(s, listCommand("ab", 10, 1, 1, "zone"), 11).reason, "clock_invalid")
			is(b.apply(ls.state, fillCommand("b", 2, 1, 4, 11, "zone"), 2).reason, "command_invalid")
			is(b.apply(s, listCommand("b", 11, 1, 1, "zone"), 1).reason, "command_invalid")
			is(#assert(b.search(ls.state, {}, 1)), 1, b.search(ls.state, { limit = 2 }, 1), nil)
			local cat = assert(b.emptyState("zone", "ab", nil))
			c.categoryPrefix = "a"
			local cb = Books.book(c)
			is(cb.apply(cat, listCommand("l", 1, 1, 1, "zone"), 0).reason, "command_invalid")
			is(cb.apply(cat, listCommand("l", 1, 1, 1, "zone", "xy"), 0).ok, true)
		end)
		it("uses configured fees, listing lifetime, retention and actor windows", function()
			local b = mkBook(function(c)
				c.minFeeBps, c.maxFeeBps, c.defaultFeeBps, c.listingTtlSec = 10, 30, 30, 2
				c.operationRetentionSec, c.actorWindowSec, c.maxOperationsPerActor = 10, 3, 1
			end)
			is(b.emptyState("north", "ore", 9), nil, b.emptyState("north", "ore", 31), nil)
			is(assert(b.emptyState("north", "ore", 10)).feeBps, 10)
			local s = assert(b.emptyState("north", "ore", nil))
			local ls = ok(b.apply(s, listCommand("l", 1, 1, 1000), 0))
			is(s.feeBps, 30, ls.listings[1].expiresAtSec, 2)
			is(b.apply(ls, cancelCommand("c", 1, "l"), 1).reason, "actor_saturated")
			local leg = table.clone(ls)
			leg.feeBps, leg.listings = 20, { table.clone(ls.listings[1]) }
			leg.listings[1].expiresAtSec = 3
			is(assert(b.projectState(leg)).feeBps, 20)
			is(ok(b.apply(leg, fillCommand("b", 2, 1, 1000, 1000), 1)).burnedCoin, 2)
			local later = b.apply(ls, listCommand("l2", 1, 1, 1), 3)
			local ret = b.apply(later.state, voidCommand("v"), 10)
			is(later.ok, true, b.knowsOperation(later.state, "l"), true, b.knowsOperation(ret.state, "l"), false)
			is(b.knowsOperation(ret.state, "l2"), true)
		end)
		it("uses configured listing, receipt and operation capacities", function()
			local c = table.clone(config)
			c.maxListings, c.maxListingsPerSeller, c.maxReceiptsPerOwner = 2, 1, 1
			local b = Books.book(c)
			local f = b.apply(b.emptyState("north", "ore", nil), listCommand("a", 1, 1, 1), 0)
			local sec = b.apply(f.state, listCommand("b", 2, 1, 1), 0)
			is(b.apply(f.state, listCommand("b", 1, 1, 1), 0).reason, "seller_listing_cap")
			is(b.apply(sec.state, listCommand("c", 3, 1, 1), 0).reason, "book_full")
			is(
				b.apply(b.apply(f.state, cancelCommand("c", 1, "a"), 0).state, listCommand("d", 1, 1, 1), 0).reason,
				"receipts_unclaimed"
			)
			c.maxReceipts = 1
			is(Books.book(c).apply(f.state, fillCommand("buy", 2, 1, 1, 1), 0).reason, "book_saturated")
			c.maxOperations = 1
			is(Books.book(c).apply(f.state, voidCommand("v"), 0).reason, "book_saturated")
		end)
	end)

	describe("book operation settlement", function()
		local function short(maxOps: number, reserve: number): BookApi
			return mkBook(function(c)
				c.maxOperations, c.fenceReserve, c.settledRetentionSec, c.actorWindowSec = maxOps, reserve, 10, 100
			end)
		end
		it("reopens a full book by dropping the oldest settled operation after its short window", function()
			local b = short(4, 1)
			local s = assert(b.emptyState("north", "ore", nil))
			for u = 1, 4 do
				local id = "l" .. u
				s = ok(
					b.apply(ok(b.apply(s, listCommand(id, u, 1, 5), 0)), acknowledgeCommand("settle", u, {}, { id }), 0)
				)
			end
			local o = ok(b.apply(s, listCommand("open", 9, 1, 5), 10))
			is(b.apply(s, listCommand("early", 9, 1, 5), 9).reason, "book_saturated")
			is(b.knowsOperation(o, "l1"), false, b.knowsOperation(o, "l2"), true, #o.operationOrder, 4)
		end)
		it("never drops an operation its wallet may still hold and keeps room for fences and cancels", function()
			local b = short(4, 1)
			local s = assert(b.emptyState("north", "ore", nil))
			for u = 1, 4 do
				s = ok(b.apply(s, listCommand("l" .. u, u, 1, 5), 0))
			end
			local f = b.apply(s, voidCommand("late"), 5000)
			local c = b.apply(f.state, cancelCommand("c", 1, "l1"), 5010)
			is(b.apply(s, listCommand("full", 9, 1, 5), 5000).reason, "book_saturated", f.fence, "voided")
			is(b.apply(f.state, voidCommand("later"), 5009).reason, "book_saturated", c.ok, true)
			for u = 1, 4 do
				is(b.apply(c.state, voidCommand("l" .. u), 5011).fence, "known")
			end
		end)
		it("settles only the named operations of the acknowledging actor", function()
			local b = short(2, 0)
			local s = ok(b.apply(b.emptyState("north", "ore", nil), listCommand("l1", 1, 1, 5), 0))
			s = ok(
				b.apply(
					ok(b.apply(s, listCommand("l2", 1, 1, 5), 0)),
					acknowledgeCommand("settle", 2, {}, { "l1", "l2" }),
					1
				)
			)
			is(b.apply(s, listCommand("foreign", 9, 1, 5), 50).reason, "book_saturated")
			s = ok(b.apply(s, acknowledgeCommand("settle", 1, {}, { "l2", "unknown" }), 2))
			local o = ok(b.apply(s, listCommand("open", 9, 1, 5), 50))
			is(b.knowsOperation(o, "l1"), true, b.knowsOperation(o, "l2"), false)
			is(b.apply(s, acknowledgeCommand("bad", 1, {}, { 5 }), 50).reason, "command_invalid")
		end)
		it("keeps an operation stored without a settlement mark for the whole retention", function()
			local b = short(1, 0)
			local s = table.clone(assert(b.emptyState("north", "ore", nil)))
			s.operations, s.operationOrder =
				{ old = { fingerprint = "0123456789abcdef", atSec = 0, actorId = 1 } }, { "old" }
			is(b.apply(s, listCommand("l", 9, 1, 5), config.operationRetentionSec - 1).reason, "book_saturated")
			is(b.apply(s, listCommand("l", 9, 1, 5), config.operationRetentionSec).ok, true)
			s.operations = { old = { fingerprint = "0123456789abcdef", atSec = 0, actorId = 1, awaiting = true } }
			is(b.projectState(s) ~= nil, true)
		end)
	end)

	describe("book commission", function()
		it("burns the same commission however a listing is split between purchases", function()
			for _, price in { 1, 3, 7, 10, 333 } do
				local base = list(empty(), "l", 11, 20, price, T0).state
				local whole, want =
					ok(fill(base, "b", 20, 20, price, 20 * price, T0 + 1)),
					Book.feeFor(20 * price, config.defaultFeeBps)
				local s, paid = assert(base), 0
				for i = 1, 20 do
					local sold = fill(s, "b" .. i, 20 + i, 1, price, price, T0 + i)
					s, paid = ok(sold), paid + assert(sold.receipts)[1].coin
				end
				is(whole.burnedCoin, want, s.burnedCoin, want, paid, 20 * price - want)
			end
		end)
		it("reads a listing stored before sales were counted as unsold", function()
			local s = table.clone(ok(list(empty(), "l", 11, 5, 10, T0)))
			local sold = ok(fill(s, "b", 20, 2, 10, 20, T0 + 1))
			is(s.listings[1].sold, nil, sold.listings[1].sold, 2, sold.burnedCoin, 1)
			local row = table.clone(s.listings[1])
			row.sold, s.listings = 0, { row }
			is(Book.projectState(s), nil)
		end)
	end)

	describe("book overflow", function()
		local b = mkBook(function(c)
			c.maxParcels = 8
		end)
		local function crowded(n: number, each: number): State
			local s = table.clone(assert(b.emptyState("north", "ore")))
			s.receipts, s.lastClockSec = makeReceipts(n, each, 9), T0
			return s
		end
		local function spill(s: unknown, lim: number)
			return b.apply(s, { kind = "spill", opId = "spill", limit = lim }, T0 + 1)
		end
		it("reopens a book thirteen absent sellers closed, without losing or changing one receipt", function()
			local full, cmd = crowded(13, config.maxReceiptsPerOwner), listCommand("fresh", 99, 1, 5)
			local eased = ok(spill(full, 4))
			is(#full.receipts > config.maxReceipts, true, b.apply(full, cmd, T0 + 1).reason, "book_saturated")
			is(b.apply(eased, cmd, T0 + 2).ok, true)
			local seen: { [string]: Receipt } = {}
			for _, r in eased.receipts do
				seen[r.receiptId] = r
			end
			for _, p in assert(eased.outbox) do
				for _, m in p.receipts do
					is(m.ownerId, p.ownerId, seen[m.receiptId], nil)
					seen[m.receiptId] = m
				end
			end
			for _, orig in full.receipts do
				expect(seen[orig.receiptId]):toEqual(orig)
			end
		end)
		it("moves the owners with the most receipts, one numbered parcel each, never past its outbox", function()
			local s = crowded(12, 2)
			s.receipts = table.clone(s.receipts)
			for i = 1, 300 do
				local ex = table.clone(s.receipts[1])
				ex.receiptId, ex.ownerId = "extra-" .. i, 12
				table.insert(s.receipts, ex)
			end
			local f = ok(spill(s, 1))
			local p1, sec = assert(f.outbox)[1], ok(spill(f, 8))
			local clr = ok(b.apply(sec, { kind = "clear", opId = "clear", serials = { 1, 3, 77 } }, T0 + 1))
			local ps = assert(ok(spill(clr, 1)).outbox)
			is(p1.ownerId, 12, #p1.receipts, 256, p1.serial, 1, #assert(sec.outbox), 8, sec.spillSerial, 8)
			is(#sec.receipts, #f.receipts - 14, #assert(ok(spill(sec, 8)).outbox), 8, #assert(clr.outbox), 6)
			is(ps[#ps].serial, 9, ps[#ps].ownerId, 12)
		end)
		it("keeps outbox receipts out of an owner's view and names the receipts an acknowledgement removed", function()
			local ak = b.apply(
				crowded(1, 3),
				acknowledgeCommand("a", 1, { "sale-1-1:proceeds:1", "sale-1-2:proceeds:1", "other" }),
				T0 + 1
			)
			local moved = ok(spill(ak.state, 1))
			local lt = b.apply(moved, acknowledgeCommand("b", 1, { "sale-1-3:proceeds:1" }), T0 + 2)
			is(#assert(ak.receipts), 2, #assert(b.receiptsFor(moved, 1)), 0, #assert(lt.receipts), 0)
			is(#assert(ok(lt).outbox), 1)
		end)
		it("refuses overflow it is not configured for and a stored outbox that breaks its rules", function()
			local s = crowded(2, 1)
			local moved = ok(spill(s, 2))
			local p = assert(moved.outbox)[1]
			local b1, b2, b3 = table.clone(moved), table.clone(moved), table.clone(moved)
			b1.spillSerial, b2.outbox, b3.receipts = 1, { p, p }, p.receipts
			is(Book.apply(s, { kind = "spill", opId = "s", limit = 1 }, T0 + 1).reason, "command_invalid")
			is(spill(s, 9).reason, "command_invalid")
			is(Book.projectState(moved), nil, b.projectState(moved) ~= nil, true)
			is(b.projectState(b1), nil, b.projectState(b2), nil, b.projectState(b3), nil)
			is(b.apply(moved, { kind = "clear", opId = "c", serials = { 0 } }, T0 + 2).reason, "command_invalid")
		end)
	end)

	it("returns a frozen book without freezing its configuration", function()
		is(table.isfrozen(Book), true, table.isfrozen(config), false)
	end)
end
