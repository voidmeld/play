--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Conservation = require("../core/market/conservation")
local Economy = require("../../tools/fixtures/economy")
local Lockers = require("../core/market/locker")
local Settlement = require("./market-settlement")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

local SELLERS, BUYER, UNITS, PRICE = { 11, 12, 13 }, 20, 2, 10
local WALLET_FAULTS: { "unsaved" | "refused" } = { "unsaved", "refused" }
local nextOp = Spec.serial("op-")

local bookConfig, walletConfig = table.clone(Economy.book), table.clone(Economy.wallet)
bookConfig.listingTtlSec, bookConfig.maxReceipts, bookConfig.operationRetentionSec, bookConfig.actorWindowSec =
	3600, 4, 50000, 5000
bookConfig.maxOperations, bookConfig.maxOperationsPerActor, bookConfig.maxParcels, bookConfig.maxListingsPerSeller =
	400, 200, 2, 20
bookConfig.maxCount, bookConfig.maxPrice, bookConfig.maxTime, bookConfig.maxCoin = 1000, 1000, 100000000, 100000000
walletConfig.claimedWindow, walletConfig.healRetentionSec, walletConfig.maxPending = 40, 40000, 16
walletConfig.maxCount, walletConfig.maxCoin, walletConfig.maxTime = 1000, 100000000, 100000000
local book, wallet = Books.book(bookConfig), Wallets.wallet(walletConfig)
local locker = Lockers.locker({
	projectReceipt = book.projectReceipt,
	maxRows = 100,
	maxBooks = 4,
	maxId = 64,
	maxTime = 100000000,
	realms = Economy.book.realms,
})
local audit = Conservation.conservation({
	projectBook = book.projectState,
	projectWallet = wallet.projectState,
	projectLocker = locker.projectState,
})

local function world(withLockers: boolean, threshold: number?, unclaimed: number?)
	local host = Settlement.configure({
		wallet = wallet,
		receiptsFor = book.receiptsFor,
		healRetentionSec = 40000,
		claimBatch = 2,
		relief = { receipts = threshold or 3, owners = 1, unclaimed = unclaimed or 50, listings = 5 },
	})
	local clock = Spec.always(1000)
	local fs = Spec.faultStore(nil, clock)
	local books = assert(Settlement.bookLedger(book, {
		store = fs.store,
		keyFor = function(r: string, id: string): string
			return "book/" .. r .. "/" .. id
		end,
		clock = clock,
	}))
	local lockers = assert(Settlement.lockerLedger(locker, {
		store = fs.store,
		keyFor = function(r: string, u: number): string
			return "locker/" .. r .. "/" .. u
		end,
		clock = clock,
	}))
	local ws: { [number]: Wallets.State }, dur: { [number]: Wallets.State } = {}, {}
	local ps: { [number]: Settlement.Service } = {}
	local fault: string?, before: ((string) -> ())?, wf: "unsaved" | "refused" = nil, nil, "unsaved"
	local w = {
		v = fs.values,
		w = ws,
		d = dur,
		p = ps,
		u = 0,
		fAt = 0,
		f = fault,
		ww = 0,
		wfAt = 0,
		wf = wf,
		slots = math.huge,
		before = before,
		down = false,
		book = books,
		lockers = lockers,
		restart = function() end,
	}
	fs.hooks.before = function(key: string): string?
		w.u += 1
		if w.before ~= nil then
			w.before(key)
		end
		if w.down and string.sub(key, 1, 7) == "locker/" then
			return "store_unavailable"
		end
		if w.u == w.fAt and w.f ~= nil then
			table.insert(fs.faults, w.f)
		end
		return nil
	end
	function w.restart()
		for u, state in dur do
			ws[u] = state
		end
		for u in ws do
			ps[u] = assert(host.create({
				book = books,
				lockers = if withLockers then lockers else nil,
				wallet = {
					read = function(): Wallets.State?
						return ws[u]
					end,
					write = function(state: Wallets.State): boolean
						w.ww += 1
						local hit = w.ww == w.wfAt
						if Spec.count(state.goods) > w.slots or (hit and w.wf == "refused") then
							return false
						end
						ws[u] = state
						if not hit then
							dur[u] = state
						end
						return not hit
					end,
				},
				clock = clock,
				newOpId = nextOp,
			}))
		end
	end
	for _, u in SELLERS do
		dur[u] = assert(wallet.emptyState(u, 0, { ore = UNITS }))
	end
	dur[BUYER] = assert(wallet.emptyState(BUYER, 100, {}))
	w.restart()
	return w
end

type World = typeof(world(true))
local function stored(w: World, pre: string): { unknown }
	local out: { unknown } = {}
	for k, v in w.v do
		if string.sub(k, 1, #pre) == pre then
			table.insert(out, v)
		end
	end
	return out
end
local function balanced(w: World): Conservation.Audit
	local account: { Wallets.State } = {}
	for _, state in w.w do
		table.insert(account, state)
	end
	return audit.audit(
		account,
		stored(w, "book/"),
		{ coin = 100, goods = { ore = #SELLERS * UNITS } },
		stored(w, "locker/")
	)
end
local function sellOut(w: World)
	for _, u in SELLERS do
		w.p[u].consign("north", "ore", UNITS, PRICE)
	end
	for _ = 1, #SELLERS * UNITS do
		w.p[BUYER].buy("north", "ore", 1, PRICE)
	end
end
local function collectAll(w: World)
	for _ = 1, 3 do
		for u in w.w do
			w.p[u].heal()
			w.p[u].claimEvery("north", { "ore" })
		end
	end
end
local function clear(w: World): boolean
	local state = assert(w.book.read("north", "ore").state)
	if #state.receipts > 0 or state.outbox ~= nil then
		return false
	end
	for _, v in stored(w, "locker/") do
		if #assert(locker.projectState(v)).rows > 0 then
			return false
		end
	end
	for _, ws in w.w do
		if next(ws.pending) ~= nil then
			return false
		end
	end
	return true
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local equal = Spec.equal
	local is = Spec.is
	describe("market overflow", function()
		it("closes the book to every trade when absent sellers leave their receipts and no locker exists", function()
			local w = world(false)
			sellOut(w)
			local r = w.p[BUYER].buy("north", "ore", 1, PRICE)
			equal(
				{ r.reason, r.pending, w.w[BUYER].goods.ore < #SELLERS * UNITS, balanced(w).ok },
				{ "book_saturated", false, true, true }
			)
		end)
		it("keeps trading past the receipt cap and pays every absent seller once", function()
			local w = world(true)
			sellOut(w)
			equal({ w.w[BUYER].goods.ore, w.w[BUYER].coin }, { #SELLERS * UNITS, 100 - #SELLERS * UNITS * PRICE })
			equal({ #stored(w, "locker/") > 0, balanced(w).ok }, { true, true })
			collectAll(w)
			for _, u in SELLERS do
				is(w.w[u].coin, UNITS * PRICE - book.feeFor(UNITS * PRICE, 500))
			end
			local before = w.w[11]
			equal({ clear(w), balanced(w).ok }, { true, true })
			collectAll(w)
			is(w.w[11], before)
		end)
		it("reopens a book that filled before lockers existed by retrying the refused trade once", function()
			local w, opened = world(false), world(true)
			sellOut(w)
			opened.v["book/north/ore"] = w.v["book/north/ore"]
			for u, state in w.w do
				opened.w[u], opened.d[u] = state, state
			end
			opened.restart()
			is(opened.p[BUYER].buy("north", "ore", 1, PRICE).ok, true)
			collectAll(opened)
			equal({ clear(opened), balanced(opened).ok }, { true, true })
		end)
		for _, fault in { "fail_before", "commit_then_fail", "retry" } do
			it("conserves every coin and unit when any one store write suffers " .. fault, function()
				local clean = world(true)
				sellOut(clean)
				collectAll(clean)
				is(clean.u > 20, true)
				for step = 1, clean.u do
					local w = world(true)
					w.f, w.fAt = fault, step
					sellOut(w)
					expect(balanced(w).reason):toBeNil()
					w.restart()
					collectAll(w)
					expect(balanced(w).reason):toBeNil()
					is(clear(w), true)
				end
			end)
		end
		for _, fault in WALLET_FAULTS do
			it(
				"conserves every coin and unit when any one wallet save is " .. fault .. " and the server stops",
				function()
					local clean = world(true)
					sellOut(clean)
					collectAll(clean)
					for step = 1, clean.ww do
						local w = world(true)
						w.wf, w.wfAt = fault, step
						sellOut(w)
						collectAll(w)
						w.restart()
						collectAll(w)
						expect(balanced(w).reason):toBeNil()
						is(clear(w), true)
					end
				end
			)
		end
		it("keeps a sale on the book until its credit is saved, not only held in memory", function()
			local w = world(true, 50)
			w.p[11].consign("north", "ore", UNITS, PRICE)
			w.p[BUYER].buy("north", "ore", 1, PRICE)
			w.wfAt = w.ww + 1
			equal({ w.p[11].claimEvery("north", { "ore" }).reason, w.w[11].coin }, { "wallet_not_durable", PRICE - 1 })
			w.wfAt = w.ww + 1
			is(w.p[11].claimEvery("north", { "ore" }).reason, "wallet_not_durable")
			w.restart()
			equal({ w.w[11].coin, w.p[11].claimEvery("north", { "ore" }).ok }, { 0, true })
			equal({ w.w[11].coin, balanced(w).ok, clear(w) }, { PRICE - 1, true, true })
		end)
		it("claims what fits when two returned goods meet one free slot", function()
			local w = world(true, 50)
			local s = assert(wallet.emptyState(11, 0, { ore = 1, flax = 1, salt = 1 }))
			w.w[11], w.d[11] = s, s
			for _, id in { "ore", "flax" } do
				w.p[11].consign("north", id, 1, PRICE)
			end
			for _, id in { "ore", "flax" } do
				local lid = assert(w.book.read("north", id).state).listings[1].listingId
				is(
					w.book.apply("north", id, { kind = "cancel", opId = "c-" .. id, actorId = 11, listingId = lid }).ok,
					true
				)
				w.book.apply("north", id, { kind = "spill", opId = "s-" .. id, limit = 1 })
			end
			w.slots = 2
			w.p[11].claimEvery("north", { "ore", "flax" })
			local g = w.w[11].goods
			is((g.ore or 0) + (g.flax or 0), 1)
			w.slots = 3
			is(w.p[11].claimEvery("north", { "ore", "flax" }).ok, true)
			equal(w.w[11].goods, { ore = 1, flax = 1, salt = 1 })
		end)
		it("pays once when another server moves a receipt between its credit and its acknowledgement", function()
			local w = world(true, 50)
			w.p[11].consign("north", "ore", UNITS, PRICE)
			w.p[BUYER].buy("north", "ore", 1, PRICE)
			w.before = function(key: string)
				if key == "book/north/ore" and w.w[11].coin > 0 then
					w.before = nil
					local sp = w.book.apply("north", "ore", { kind = "spill", opId = "sp", limit = 1 })
					local p = assert(assert(sp.state).outbox)[1]
					local dlv = { kind = "deliver", bookId = "ore", serial = p.serial, receipts = p.receipts }
					is(w.lockers.apply("north", 11, dlv).ok, true)
				end
			end
			equal({ w.p[11].claimEvery("north", { "ore" }).ok, w.w[11].coin, clear(w) }, { true, PRICE - 1, true })
			w.restart()
			collectAll(w)
			equal({ w.w[11].coin, balanced(w).ok }, { PRICE - 1, true })
		end)
		it("holds the next purchase until a failed acknowledgement lands", function()
			local w = world(true, 50)
			w.p[11].consign("north", "ore", UNITS, PRICE)
			w.f, w.fAt = "fail_before", w.u + 2
			equal({ w.p[BUYER].buy("north", "ore", 1, PRICE).pending, w.w[BUYER].goods.ore }, { true, 1 })
			w.f, w.fAt = "fail_before", w.u + 1
			local held = w.w[BUYER]
			equal({ w.p[BUYER].buy("north", "ore", 1, PRICE).reason, w.w[BUYER] == held }, { "market_settling", true })
			equal({ w.p[BUYER].buy("north", "ore", 1, PRICE).ok, balanced(w).ok }, { true, true })
		end)
		it("keeps receipts in the outbox while the lockers are down and still lets trades through", function()
			local w = world(true)
			for _, u in SELLERS do
				w.p[u].consign("north", "ore", UNITS, PRICE)
			end
			w.down = true
			for _ = 1, 4 do
				is(w.p[BUYER].buy("north", "ore", 1, PRICE).ok, true)
			end
			expect(assert(w.book.read("north", "ore").state).outbox).never:toBeNil()
			is(balanced(w).ok, true)
			w.down = false
			collectAll(w)
			equal({ clear(w), balanced(w).ok }, { true, true })
		end)
		it("stops an account listing while too many receipts wait in its locker", function()
			local w = world(true, 1, 1)
			is(w.p[11].consign("north", "ore", 1, PRICE).ok, true)
			w.p[BUYER].buy("north", "ore", 1, PRICE)
			w.restart()
			equal(
				{ w.p[11].consign("north", "ore", 1, PRICE).reason, w.w[11].goods.ore },
				{ "receipts_unclaimed", UNITS - 1 }
			)
			equal(
				{ w.p[11].claimEvery("north", { "ore" }).ok, w.p[11].consign("north", "ore", 1, PRICE).ok },
				{ true, true }
			)
		end)
	end)
end
