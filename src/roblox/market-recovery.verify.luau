--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Conservation = require("../core/market/conservation")
local Economy = require("../../tools/fixtures/economy")
local Records = require("./social-records")
local Result = require("../kernel/result")
local Scene = require("../../tools/fixtures/persistence/store")
local Settlement = require("./market-settlement")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

local RETENTION, TTL, REALMS = 40000, 3600, { north = true, south = true }
local bookConfig, walletConfig = table.clone(Economy.book), table.clone(Economy.wallet)
bookConfig.listingTtlSec, bookConfig.maxListings, bookConfig.maxReceipts, bookConfig.operationRetentionSec =
	TTL, 200, 400, 50000
bookConfig.actorWindowSec, bookConfig.maxReceiptsPerOwner, bookConfig.maxOperations, bookConfig.maxOperationsPerActor =
	5000, 100, 400, 100
bookConfig.maxListingsPerSeller, bookConfig.maxCount, bookConfig.maxPrice, bookConfig.maxTime, bookConfig.maxCoin, bookConfig.realms =
	20, 1000, 100000, 100000000, 100000000, REALMS
walletConfig.claimedWindow, walletConfig.healRetentionSec, walletConfig.maxPending = 100, RETENTION, 16
walletConfig.maxCount, walletConfig.maxCoin, walletConfig.maxTime, walletConfig.realms =
	1000, 100000000, 100000000, REALMS
local book, wallet = Books.book(bookConfig), Wallets.wallet(walletConfig)
local audit = Conservation.conservation({ projectBook = book.projectState, projectWallet = wallet.projectState })
local settlement =
	Settlement.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = RETENTION })

local function makeLedger(store: Records.Store, clock: () -> number): Settlement.BookService
	return assert(Settlement.bookLedger(book, {
		store = store,
		keyFor = function(r: string, id: string): string
			return "book/" .. r .. "/" .. id
		end,
		clock = clock,
	}))
end

local function world()
	local now = 1000
	local function clock(): number
		return now
	end
	local fs = Spec.faultStore(nil, clock)
	local ws: { [number]: Wallets.State }, down: { [number]: boolean }, wf: { string } = {}, {}, {}
	local room: { [number]: number }, ps: { [number]: Settlement.Service } = {}, {}
	local minted: Conservation.Totals, onBook: ((string) -> ())? = { coin = 0, goods = {} }, nil
	local w = {
		v = fs.values,
		f = fs.faults,
		w = ws,
		down = down,
		wf = wf,
		ww = 0,
		room = room,
		onBook = onBook,
		writes = fs.writes,
		book = makeLedger(fs.store, clock),
		minted = minted,
		p = ps,
		adv = function(dt: number)
			now += dt
		end,
		now = clock,
	}
	fs.hooks.before = function(k: string): string?
		if w.onBook ~= nil then
			w.onBook(k)
		end
		return nil
	end
	local nextOp = Spec.serial("op-")
	local function add(u: number, coin: number, goods: { [string]: number })
		ws[u] = assert(wallet.emptyState(u, coin, goods))
		minted.coin += coin
		for id, n in goods do
			minted.goods[id] = (minted.goods[id] or 0) + n
		end
		ps[u] = assert(settlement.create({
			book = w.book,
			wallet = {
				read = function(): Wallets.State?
					return if down[u] then nil else ws[u]
				end,
				room = function(): number
					return room[u] or math.huge
				end,
				write = function(state: Wallets.State): boolean
					if table.remove(w.wf, 1) == "fail" then
						return false
					end
					ws[u], w.ww = state, w.ww + 1
					return true
				end,
			},
			clock = clock,
			newOpId = nextOp,
		}))
	end
	add(11, 0, { ore = 10 })
	add(12, 0, { ore = 10 })
	add(20, 1000, {})
	add(21, 100, {})
	return w
end

type World = typeof(world())
local function balanced(w: World): Conservation.Audit
	local account, states = {}, {}
	for _, state in w.w do
		table.insert(account, state)
	end
	for _, v in w.v do
		table.insert(states, v)
	end
	return audit.audit(account, states, w.minted)
end
local function settleAll(w: World)
	for _, u in { 11, 12, 20, 21 } do
		w.p[u].heal()
		w.p[u].claimAll("north", "ore")
	end
end
local LIST = { kind = "list", opId = "l1", actorId = 11, actorRealmId = "north", count = 2, unitPrice = 5 }
local function fill(opId: string, actorId: number)
	local c: { [string]: unknown } = { kind = "fill", opId = opId, actorId = actorId, actorRealmId = "north" }
	c.quantity, c.ceilingUnitPrice, c.holdCoin = 2, 5, 10
	return c
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local equal = Spec.equal
	local is = Spec.is
	describe("market recovery: settlement conserves value", function()
		it("consigns, fills a bundle across sellers, claims every receipt and balances the burned fee", function()
			local w = world()
			equal(
				{ w.p[11].consign("north", "ore", 5, 10).ok, w.p[12].consign("north", "ore", 5, 8).ok },
				{ true, true }
			)
			w.adv(5)
			equal({ w.p[20].buy("north", "ore", 7, 10).ok, balanced(w).ok }, { true, true })
			settleAll(w)
			equal(
				{ balanced(w).ok, w.w[20].goods.ore, w.w[20].coin, w.w[12].coin, w.w[11].coin },
				{ true, 7, 940, 38, 19 }
			)
			expect(next(w.w[20].pending)):toBeNil()
		end)
		it("returns unsold goods once after the listing window and on cancel", function()
			local w = world()
			local l = w.p[11].consign("north", "ore", 4, 10)
			w.p[12].consign("north", "ore", 3, 10)
			equal({ w.p[11].cancel("north", "ore", assert(l.opId)).ok, w.w[11].goods.ore }, { true, 10 })
			w.adv(TTL + 1)
			w.p[12].claimAll("north", "ore")
			w.p[12].claimAll("north", "ore")
			equal({ w.w[12].goods.ore, balanced(w).ok }, { 10, true })
		end)
		it("lets the second of two racing buyers find no supply and refunds its hold", function()
			local w = world()
			w.p[11].consign("north", "ore", 2, 10)
			local second: Settlement.Outcome? = nil
			w.onBook = function()
				if second == nil then
					w.onBook = nil
					second = w.p[21].buy("north", "ore", 2, 10)
				end
			end
			local first = w.p[20].buy("north", "ore", 2, 10)
			equal({ assert(second).ok, first.reason, first.pending }, { true, "no_supply", false })
			equal({ w.w[20].coin, w.w[21].coin, balanced(w).ok }, { 1000, 80, true })
		end)
		it("detects a coin or a unit of goods that appears from nowhere", function()
			local w = world()
			w.p[11].consign("north", "ore", 5, 10)
			w.w[20] = assert(wallet.emptyState(20, 1001, {}))
			is(balanced(w).reason, "coin_unbalanced")
			w.w[20] = assert(wallet.emptyState(20, 1000, { ore = 1 }))
			is(balanced(w).reason, "goods_unbalanced:ore")
		end)
	end)
	describe("market recovery: every single-point interruption heals exactly once", function()
		it("holds a committed listing when its wallet disappears and heals when it returns", function()
			local w = world()
			w.onBook = function()
				w.down[11] = true
			end
			local r = w.p[11].consign("north", "ore", 4, 10)
			equal({ r.ok, r.pending, r.reason, w.w[11].goods.ore }, { false, true, "wallet_unavailable", 6 })
			is(w.p[11].heal().reason, "wallet_unavailable")
			w.onBook, w.down[11] = nil, false
			equal({ w.p[11].heal().ok, w.p[11].heal().ok, w.w[11].goods.ore, balanced(w).ok }, { true, true, 6, true })
			expect(next(w.w[11].pending)):toBeNil()
		end)
		type BuyRow = { n: string, f: string?, wf: string?, ok: boolean?, p: boolean?, ore: number?, coin: number }
		local buyCases: { BuyRow } = {
			{
				n = "keeps a buy pending when the book write committed but its reply was lost, then settles it",
				f = "commit_then_fail",
				ok = false,
				p = true,
				ore = 3,
				coin = 970,
			},
			{ n = "refunds a buy whose book write never landed", f = "fail_before", p = true, coin = 1000 },
			{
				n = "settles a fill whose transform ran twice under a write conflict",
				f = "retry",
				ok = true,
				ore = 3,
				coin = 970,
			},
			{
				n = "recovers a purchase whose wallet claim failed after the book committed",
				wf = "fail",
				ok = false,
				ore = 3,
				coin = 970,
			},
		}
		for _, c in buyCases do
			it(c.n, function()
				local w = world()
				w.p[11].consign("north", "ore", 5, 10)
				if c.f ~= nil then
					table.insert(w.f, c.f)
				end
				if c.wf ~= nil then
					table.insert(w.wf, "ok")
					table.insert(w.wf, c.wf)
				end
				local result = w.p[20].buy("north", "ore", 3, 10)
				is(balanced(w).ok, true)
				table.clear(w.f)
				table.clear(w.wf)
				settleAll(w)
				equal({ balanced(w).ok, w.w[20].coin }, { true, c.coin })
				if c.ok ~= nil then
					is(result.ok, c.ok)
				end
				if c.p ~= nil then
					is(result.pending, c.p)
				end
				is(w.w[20].goods.ore, c.ore)
				expect(next(w.w[20].pending)):toBeNil()
			end)
		end
		it("claims once and re-acknowledges when the acknowledgement failed", function()
			local w = world()
			w.p[11].consign("north", "ore", 5, 10)
			w.p[20].buy("north", "ore", 2, 10)
			table.insert(w.f, "fail_before")
			w.p[11].claimAll("north", "ore")
			is(w.w[11].coin, 19)
			w.p[11].claimAll("north", "ore")
			equal({ w.w[11].coin, balanced(w).ok }, { 19, true })
		end)
		it("settles a consign whose listing committed but whose reply was lost", function()
			local w = world()
			table.insert(w.f, "commit_then_fail")
			equal({ w.p[11].consign("north", "ore", 5, 10).pending, balanced(w).ok }, { true, true })
			w.p[11].heal()
			expect(next(w.w[11].pending)):toBeNil()
			equal({ w.w[11].goods.ore, balanced(w).ok }, { 5, true })
		end)
		it("never credits a pending operation past the fence window and never lets it block the heal", function()
			local w = world()
			table.insert(w.f, "fail_before")
			w.p[11].consign("north", "ore", 5, 10)
			w.adv(RETENTION)
			local wr = w.writes()
			equal({ w.p[11].heal().ok, w.writes(), w.w[11].goods.ore, balanced(w).ok }, { true, wr, 5, true })
			expect(next(w.w[11].pending)).never:toBeNil()
		end)
		it("leaves a receipt whose goods exceed the free room unclaimed and claims the rest", function()
			local w = world()
			w.p[11].consign("north", "ore", 3, 10)
			local second = w.p[11].consign("north", "ore", 4, 12)
			w.p[20].buy("north", "ore", 1, 10)
			w.room[11] = 2
			w.p[11].cancel("north", "ore", assert(second.opId))
			equal({ w.p[11].claimAll("north", "ore").ok, w.w[11].coin, w.w[11].goods.ore }, { true, 9, 3 })
			w.room[11] = nil
			w.p[11].claimAll("north", "ore")
			equal({ w.w[11].goods.ore, balanced(w).ok }, { 7, true })
		end)
		it("refuses a market call that arrives while the same player's call is in flight", function()
			local w = world()
			local nested: Settlement.Outcome? = nil
			w.onBook = function()
				nested = nested or w.p[11].consign("north", "ore", 1, 10)
			end
			equal(
				{ w.p[11].consign("north", "ore", 5, 10).ok, assert(nested).reason, balanced(w).ok },
				{ true, "market_busy", true }
			)
		end)
	end)
	describe("market recovery: heal only through a committed void fence", function()
		it("refunds a consign whose write never landed and refuses that write if it lands later", function()
			local w = world()
			table.insert(w.f, "fail_before")
			local l = w.p[11].consign("north", "ore", 5, 10)
			equal({ l.pending, w.p[11].heal().ok, w.w[11].goods.ore }, { true, true, 10 })
			local cmd: { [string]: unknown } = { kind = "list", opId = l.opId, actorId = 11, actorRealmId = "north" }
			cmd.count, cmd.unitPrice = 5, 10
			equal({ w.book.apply("north", "ore", cmd).reason, balanced(w).ok }, { "operation_void", true })
		end)
		it("keeps an operation pending when the fence itself cannot be written", function()
			local w = world()
			table.insert(w.f, "fail_before")
			w.p[11].consign("north", "ore", 5, 10)
			table.insert(w.f, "fail_before")
			equal({ w.p[11].heal().ok, w.w[11].goods.ore, balanced(w).ok }, { false, 5, true })
			expect(next(w.w[11].pending)).never:toBeNil()
		end)
	end)
	describe("market recovery: receipts claim in one saved batch", function()
		it("credits every claimable receipt in one wallet write, then acknowledges them", function()
			local w = world()
			w.p[11].consign("north", "ore", 5, 10)
			w.p[20].buy("north", "ore", 1, 10)
			w.adv(1)
			w.p[21].buy("north", "ore", 1, 10)
			local wr = w.ww
			equal(
				{ w.p[11].claimAll("north", "ore").ok, w.ww, w.w[11].coin, balanced(w).ok },
				{ true, wr + 1, 19, true }
			)
		end)
		it("skips a receipt it cannot claim and still claims the rest", function()
			local w = world()
			w.p[11].consign("north", "ore", 5, 10)
			w.p[20].buy("north", "ore", 1, 10)
			local state = assert(book.projectState(w.v["book/north/ore"]))
			local rs = table.clone(state.receipts)
			local stray: Books.Receipt = {
				receiptId = "stray:purchase",
				ownerId = 11,
				kind = "purchase",
				opId = "stray",
				coin = 0,
				goods = 1,
				issuedAtSec = w.now(),
			}
			table.insert(rs, stray)
			local forged = table.clone(state)
			forged.receipts = rs
			w.v["book/north/ore"] = forged
			w.p[11].claimAll("north", "ore")
			is(w.w[11].coin, 9)
		end)
		it("claims what the book shows even when the expiry sweep fails", function()
			local w = world()
			w.p[11].consign("north", "ore", 5, 10)
			w.p[12].consign("north", "ore", 5, 10)
			w.p[20].buy("north", "ore", 1, 10)
			w.adv(TTL + 1)
			table.insert(w.f, "fail_before")
			w.p[11].claimAll("north", "ore")
			equal({ w.w[11].coin, balanced(w).ok }, { 9, true })
		end)
	end)
	describe("market recovery: the book ledger commits each command once", function()
		it("writes a new command and answers its exact replay without writing", function()
			local w = world()
			local before = w.writes()
			is(w.book.apply("north", "ore", LIST).ok, true)
			local replay = w.book.apply("north", "ore", LIST)
			equal({ replay.ok, replay.replayed, w.writes() }, { true, true, before + 1 })
		end)
		it("reports a book refusal as definitive and writes nothing", function()
			local w = world()
			local before = w.writes()
			local r = w.book.apply("north", "ore", fill("b1", 20))
			equal({ r.ok, r.reason, r.ambiguous, w.writes() }, { false, "no_supply", false, before })
		end)
		it("reports a storage failure as ambiguous whether or not the write landed", function()
			for _, fault in { "fail_before", "commit_then_fail" } do
				local w = world()
				table.insert(w.f, fault)
				local r = w.book.apply("north", "ore", LIST)
				equal({ r.ok, r.ambiguous }, { false, true })
			end
		end)
		it("reads an empty book for a realm and material never written", function()
			local w = world()
			local r = w.book.read("south", "hide")
			equal({ r.ok, assert(r.state).realmId, #assert(r.state).listings }, { true, "south", 0 })
		end)
		it("reports ambiguous when a retried transform refuses after an earlier attempt produced a state", function()
			local values: { [string]: unknown } = {}
			local scene = Scene.new(Spec.always(0), nil, values)
			makeLedger(scene.store, Spec.always(999)).apply("north", "ore", LIST)
			local rival = makeLedger(scene.store, Spec.always(1001))
			local racing = makeLedger({
				read = scene.store.read,
				update = function(key: string, fn: (unknown) -> unknown): Result.Result<unknown>
					is(fn(values[key]) ~= nil, true)
					rival.apply("north", "ore", fill("rival", 30))
					local second = fn(values[key])
					if second == nil then
						return Result.fail("callback_cancelled")
					end
					values[key] = second
					return Result.ok(second)
				end,
			}, Spec.always(1000))
			local r = racing.apply("north", "ore", fill("b1", 20))
			equal({ r.ok, r.reason, r.ambiguous }, { false, "clock_regressed", true })
		end)
	end)
end
