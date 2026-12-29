--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Conservation = require("../core/market/conservation")
local Economy = require("../../tools/fixtures/economy")
local Host = require("./market")
local Lockers = require("../core/market/locker")
local Scene = require("../../tools/fixtures/persistence/store")
local Settlement = require("./market-settlement")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

local OWNER, BUYER = 11, 12
local FIRST, SECOND, PROCEEDS = "character:first", "character:second", "buy:proceeds:1"
local BOOK_KEY, LOCKER_KEY = "book/north/ore", "locker/north/11"

local bookConfig, walletConfig = table.clone(Economy.book), table.clone(Economy.wallet)
bookConfig.listingTtlSec, bookConfig.operationRetentionSec, bookConfig.actorWindowSec, bookConfig.settledRetentionSec =
	3600, 50000, 5000, 10
bookConfig.maxOperations, bookConfig.maxOperationsPerActor, bookConfig.maxParcels, bookConfig.maxListingsPerSeller =
	400, 200, 2, 20
bookConfig.maxCount, bookConfig.maxPrice, bookConfig.maxTime, bookConfig.maxCoin, bookConfig.maxReceipts =
	1000, 1000, 100000000, 100000000, 20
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
local coordinator = Settlement.configure({
	wallet = wallet,
	receiptsFor = book.receiptsFor,
	healRetentionSec = 40000,
	relief = { receipts = 20, owners = 1, unclaimed = 1, listings = 1 },
})

local function accept(st: unknown, cmd: { [string]: unknown }, now: number): Books.Result
	local r = book.apply(st, cmd, now)
	assert(r.ok, r.reason)
	return r
end
local function listed(cid: string?): Books.State
	local c: { [string]: unknown } = { kind = "list", opId = "sell", actorId = OWNER, characterId = cid }
	c.actorRealmId, c.count, c.unitPrice = "north", 2, 10
	return assert(accept(book.emptyState("north", "ore"), c, 100).state)
end
local function sold(cid: string?): Books.State
	local c: { [string]: unknown } = { kind = "fill", opId = "buy", actorId = BUYER, actorRealmId = "north" }
	c.quantity, c.ceilingUnitPrice, c.holdCoin = 2, 10, 20
	return assert(accept(listed(cid), c, 101).state)
end
local function returned(cid: string?): Books.State
	local c = { kind = "cancel", opId = "cancel", actorId = OWNER, characterId = cid, listingId = "sell" }
	return assert(accept(listed(cid), c, 101).state)
end

type Place = "book" | "locker"
type Purse = { state: Wallets.State, room: number, refusals: number, saves: number }
local PLACES: { Place }, FAULTS = { "book", "locker" }, { "fail_before", "commit_then_fail" }

local function world(place: Place, saved: Books.State)
	local clock, newOpId = Spec.always(1000), Spec.serial("op-")
	local fs = Spec.faultStore({ [BOOK_KEY] = saved }, clock)
	local hooks: { before: (() -> ())? } = {}
	fs.hooks.before = function(): string?
		if hooks.before ~= nil then
			local fn = hooks.before
			hooks.before = nil
			fn()
		end
		return nil
	end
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
	if place == "locker" then
		local st = saved
		while #assert(book.receiptsFor(st, OWNER)) > 0 do
			st = assert(books.apply("north", "ore", { kind = "spill", opId = newOpId(), limit = 2 }).state)
			for _, p in assert(st.outbox) do
				local dlv = { kind = "deliver", bookId = "ore", serial = p.serial, receipts = p.receipts }
				assert(lockers.apply("north", p.ownerId, dlv).ok)
				local clr = { kind = "clear", opId = newOpId(), serials = { p.serial } }
				st = assert(books.apply("north", "ore", clr).state)
			end
		end
	end
	local purses: { [string]: Purse } = {}
	for _, cid in { FIRST, SECOND } do
		local ws = assert(wallet.emptyState(OWNER, 0, { flax = 5 }))
		purses[cid] = { state = ws, room = math.huge, refusals = 0, saves = 0 }
	end
	local function enter(cid: string): Settlement.Service
		local p = purses[cid]
		return assert(coordinator.create({
			book = books,
			lockers = lockers,
			wallet = {
				read = function(): Wallets.State?
					return p.state
				end,
				write = function(st: Wallets.State): boolean
					if p.refusals > 0 then
						p.refusals -= 1
						return false
					end
					p.state, p.saves = st, p.saves + 1
					return true
				end,
				room = function(): number
					return p.room
				end,
			},
			clock = clock,
			newOpId = newOpId,
			characterId = cid,
		}))
	end
	local function rows(): { Books.Receipt }
		if place == "book" then
			return assert(book.receiptsFor(fs.values[BOOK_KEY], OWNER))
		end
		local out: { Books.Receipt } = {}
		for _, row in assert(locker.projectState(fs.values[LOCKER_KEY])).rows do
			table.insert(out, row.receipt)
		end
		return out
	end
	return {
		f = fs.faults,
		hooks = hooks,
		p = purses,
		enter = enter,
		rows = rows,
		claim = function(cid: string): boolean
			return enter(cid).claimEvery("north", { "ore" }).ok
		end,
		coin = function(): number
			return purses[FIRST].state.coin + purses[SECOND].state.coin
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local equal = Spec.equal
	local is = Spec.is
	describe("market character binding in the book", function()
		it("reads back a listing that names its character and gives that name to its receipts", function()
			local st = assert(book.projectState(listed(FIRST)))
			local exp = accept(st, { kind = "sweep", opId = "sweep" }, 90000).state
			local r1, r2 =
				assert(book.receiptsFor(sold(FIRST), OWNER))[1], assert(book.receiptsFor(returned(FIRST), OWNER))[1]
			local r3 = assert(book.receiptsFor(exp, OWNER))[1]
			equal(
				{ st.listings[1].sellerCharacterId, r1.ownerCharacterId, r2.ownerCharacterId, r3.ownerCharacterId },
				{ FIRST, FIRST, FIRST, FIRST }
			)
			local forged, listing = table.clone(st), table.clone(st.listings[1])
			listing.sellerCharacterId = ""
			forged.listings = { listing }
			expect(book.projectState(forged)):toBeNil()
		end)
		it("refuses another character's cancel and leaves an unnamed listing open to the account", function()
			local function cxl(st: Books.State, cid: string?): Books.Result
				local c = { kind = "cancel", opId = "cancel", actorId = OWNER, characterId = cid, listingId = "sell" }
				return book.apply(st, c, 102)
			end
			equal(
				{ cxl(listed(FIRST), SECOND).reason, cxl(listed(FIRST), nil).reason },
				{ "listing_not_owned", "listing_not_owned" }
			)
			equal(
				{ cxl(listed(FIRST), FIRST).ok, assert(cxl(listed(nil), SECOND).receipts)[1].ownerCharacterId },
				{ true, SECOND }
			)
		end)
		it("acknowledges and settles in one command for the named character only", function()
			local function ack(cid: string?): Books.Result
				local c: { [string]: unknown } = { kind = "ack", opId = "ack", actorId = OWNER, characterId = cid }
				c.receiptIds, c.settledOpIds = { PROCEEDS }, { "sell" }
				return accept(sold(FIRST), c, 102)
			end
			local own = ack(FIRST)
			equal({ #assert(ack(SECOND).receipts), #assert(ack(nil).receipts), #assert(own.receipts) }, { 0, 0, 1 })
			is(assert(own.state).operations.sell.awaiting, false)
		end)
		it("shows each character its own rows and the rows that name nobody", function()
			local q: Books.Search = { sellerId = OWNER, sellerCharacterId = SECOND }
			equal({
				#assert(book.receiptsFor(sold(FIRST), OWNER, FIRST)),
				#assert(book.receiptsFor(sold(FIRST), OWNER, SECOND)),
			}, { 1, 0 })
			equal({
				#assert(book.receiptsFor(sold(nil), OWNER, SECOND)),
				#assert(book.search(listed(FIRST), q, 102)),
				#assert(book.search(listed(nil), q, 102)),
			}, { 1, 0, 1 })
		end)
		it("carries every receipt's character unchanged into its parcel", function()
			local st = sold(FIRST)
			for _, cid in { SECOND, FIRST } do
				local lc: { [string]: unknown } =
					{ kind = "list", opId = "m-" .. cid, actorId = OWNER, characterId = cid }
				lc.actorRealmId, lc.count, lc.unitPrice = "north", 1, 5
				st = assert(accept(st, lc, 102).state)
				local cc =
					{ kind = "cancel", opId = "u-" .. cid, actorId = OWNER, characterId = cid, listingId = "m-" .. cid }
				st = assert(accept(st, cc, 102).state)
			end
			local moved = assert(accept(st, { kind = "spill", opId = "spill", limit = 1 }, 104).state)
			local names: { string? } = {}
			for _, r in assert(assert(book.projectState(moved)).outbox)[1].receipts do
				table.insert(names, r.ownerCharacterId)
			end
			equal(names, { FIRST, SECOND, FIRST })
		end)
		it("binds an unnamed receipt to the first character, repeats safely and spends no operation", function()
			local function bind(st: Books.State, u: number, cid: string?): Books.Result
				local c = { kind = "bind", opId = "bind", actorId = u, characterId = cid, receiptIds = { PROCEEDS } }
				return book.apply(st, c, 102)
			end
			local first = bind(sold(nil), OWNER, FIRST)
			local st = assert(first.state)
			local crossed = bind(st, OWNER, SECOND)
			equal({ assert(first.receipts)[1].ownerCharacterId, book.knowsOperation(st, "bind") }, { FIRST, false })
			equal({ #assert(bind(st, OWNER, FIRST).receipts), #assert(crossed.receipts) }, { 1, 0 })
			equal({
				assert(book.receiptsFor(crossed.state, OWNER))[1].ownerCharacterId,
				#assert(bind(sold(nil), 99, SECOND).receipts),
			}, { FIRST, 0 })
			equal(
				{ bind(sold(nil), OWNER, nil).reason, bind(sold(nil), OWNER, "").reason },
				{ "command_invalid", "command_invalid" }
			)
		end)
		it("keeps an unnamed or foreign receipt out of a character's wallet", function()
			local account = assert(wallet.emptyState(OWNER, 0, {}))
			local u, n = assert(book.receiptsFor(sold(nil), OWNER))[1], assert(book.receiptsFor(sold(FIRST), OWNER))[1]
			equal(
				{ wallet.claim(account, u, "ore", FIRST).reason, wallet.claim(account, u, "ore").ok },
				{ "receipt_unbound", true }
			)
			equal(
				{ wallet.claim(account, n, "ore", FIRST).ok, wallet.claim(account, n, "ore", SECOND).reason },
				{ true, "receipt_not_owned" }
			)
			is(wallet.claim(account, n, "ore").reason, "receipt_not_owned")
		end)
	end)
	describe("market character binding in the locker", function()
		it("lets only the named character remove a row and only the first character bind one", function()
			local function held(cid: string?): Lockers.State
				local dlv = {
					kind = "deliver",
					bookId = "ore",
					serial = 1,
					receipts = assert(book.receiptsFor(sold(cid), OWNER)),
				}
				return assert(locker.apply(locker.emptyState("north", OWNER), dlv).state)
			end
			local function send(st: Lockers.State?, kind: string, cid: string?): Lockers.Result
				return locker.apply(st, { kind = kind, characterId = cid, receiptIds = { PROCEEDS } })
			end
			local b = send(held(nil), "bind", FIRST)
			equal({
				#assert(send(held(FIRST), "ack", SECOND).receipts),
				#assert(send(held(FIRST), "ack", nil).receipts),
				#assert(send(held(FIRST), "ack", FIRST).receipts),
			}, { 0, 0, 1 })
			equal(
				{ assert(b.receipts)[1].ownerCharacterId, assert(b.state).rows[1].receipt.ownerCharacterId },
				{ FIRST, FIRST }
			)
			equal(
				{ #assert(send(b.state, "bind", FIRST).receipts), #assert(send(b.state, "bind", SECOND).receipts) },
				{ 1, 0 }
			)
			equal(
				{ send(held(nil), "bind", nil).reason, send(held(nil), "ack", "").reason },
				{ "command_invalid", "command_invalid" }
			)
		end)
	end)
	for _, place in PLACES do
		describe("collecting from the " .. place .. " with two characters on one account", function()
			it("pays a named receipt to its own character only", function()
				local w = world(place, sold(FIRST))
				equal({ w.claim(SECOND), w.coin(), #w.rows() }, { true, 0, 1 })
				equal({ w.claim(FIRST), w.p[FIRST].state.coin, #w.rows() }, { true, 19, 0 })
			end)
			it("pays an unnamed receipt once and clears it", function()
				local w = world(place, sold(nil))
				expect(w.rows()[1].ownerCharacterId):toBeNil()
				equal(
					{ w.claim(FIRST), w.p[FIRST].state.coin, #w.rows(), w.claim(SECOND), w.coin() },
					{ true, 19, 0, true, 19 }
				)
			end)
			for _, fault in FAULTS do
				it("never pays a second character when the acknowledgement is lost by " .. fault, function()
					local w = world(place, sold(nil))
					table.insert(w.f, "none")
					table.insert(w.f, fault)
					equal(
						{ w.claim(FIRST), w.p[FIRST].state.coin, w.claim(SECOND), w.p[SECOND].state.coin },
						{ false, 19, true, 0 }
					)
					equal(
						{ #w.rows(), w.claim(FIRST), w.coin(), #w.rows() },
						{ if fault == "fail_before" then 1 else 0, true, 19, 0 }
					)
				end)
				it("pays nobody until a stamp lost by " .. fault .. " is confirmed", function()
					local w = world(place, sold(nil))
					table.insert(w.f, fault)
					equal({ w.claim(FIRST), w.coin(), w.p[FIRST].saves }, { false, 0, 0 })
					is(w.rows()[1].ownerCharacterId, if fault == "commit_then_fail" then FIRST else nil)
					local win = if fault == "commit_then_fail" then FIRST else SECOND
					equal(
						{ w.claim(SECOND), w.claim(FIRST), w.coin(), w.p[win].state.coin, #w.rows() },
						{ true, true, 19, 19, 0 }
					)
				end)
			end
			it("pays only the winner when both characters read a receipt before either stamps it", function()
				local w = world(place, sold(nil))
				w.hooks.before = function()
					table.insert(w.f, "none")
					table.insert(w.f, "fail_before")
					is(w.claim(SECOND), false)
				end
				equal(
					{ w.claim(FIRST), w.p[FIRST].state.coin, w.p[SECOND].state.coin, w.rows()[1].ownerCharacterId },
					{ true, 0, 19, SECOND }
				)
			end)
			it("keeps a stamped receipt for its character when the wallet save fails", function()
				local w = world(place, sold(nil))
				w.p[FIRST].refusals = 1
				equal(
					{ w.claim(FIRST), w.claim(SECOND), w.coin(), w.claim(FIRST), w.p[FIRST].state.coin },
					{ false, true, 0, true, 19 }
				)
			end)
			it("leaves returned goods open to the account when the collecting character has no room", function()
				local w = world(place, returned(nil))
				w.p[FIRST].room = 1
				is(w.claim(FIRST), true)
				expect(w.rows()[1].ownerCharacterId):toBeNil()
				equal({ w.claim(SECOND), w.p[SECOND].state.goods.ore, #w.rows() }, { true, 2, 0 })
				expect(w.p[FIRST].state.goods.ore):toBeNil()
			end)
		end)
	end
	it("counts waiting locker receipts for the listing character only", function()
		local w = world("locker", sold(FIRST))
		equal(
			{ w.enter(FIRST).consign("north", "flax", 1, 5).reason, w.enter(SECOND).consign("north", "flax", 1, 5).ok },
			{ "receipts_unclaimed", true }
		)
	end)
	it("audits two wallets of one account by everything either has claimed", function()
		local audit =
			Conservation.conservation({ projectBook = book.projectState, projectWallet = wallet.projectState })
		local st = sold(FIRST)
		local r = assert(book.receiptsFor(st, OWNER))[1]
		local a = assert(wallet.claim(wallet.emptyState(OWNER, 0, {}), r, "ore", FIRST).state)
		local b = assert(wallet.emptyState(OWNER, 0, {}))
		local exp = assert(audit.measure({ a }, { st }))
		equal({ audit.audit({ a, b }, { st }, exp).ok, audit.audit({ b, a }, { st }, exp).ok }, { true, true })
	end)
	it("keeps one character's listing and proceeds from the next character on the account", function()
		local chars: { [number]: string } = { [1] = FIRST, [2] = "character:buyer" }
		local ws: { [string]: Wallets.State } = {
			[FIRST] = assert(wallet.emptyState(1, 0, { ore = 2 })),
			[SECOND] = assert(wallet.emptyState(1, 0, {})),
			["character:buyer"] = assert(wallet.emptyState(2, 100, {})),
		}
		local clock = Spec.always(1000)
		local books = assert(Settlement.bookLedger(book, {
			store = Scene.new(clock).store,
			keyFor = function(r: string, id: string): string
				return r .. "/" .. id
			end,
			clock = clock,
		}))
		local service = assert(Host.configure({
			items = { get = Spec.none },
			goods = {
				bookIds = Spec.always({}),
				isCategoryBook = Spec.always(false),
				bookFor = function(): (string?, string?)
					return nil, nil
				end,
			},
			matchesItem = Spec.always(true),
			settlement = coordinator,
			search = book.search,
			npcTrade = wallet.npcTrade,
			feeBps = 500,
			joinRetrySec = 5,
			maxActiveListings = 5,
			maxCatalogUnitPrice = 100,
			maxSearchLimit = 10,
			maxSearchPrice = 100,
		}).mount({
			book = books,
			catalog = {
				materials = { { id = "ore", label = "Ore", npcFloor = 1, npcCeiling = 4 } },
				maxQuantity = 10,
				maxUnitPrice = 100,
				visibleListings = 5,
				searchLimit = 10,
			},
			walletFor = function(u: number): Host.Wallet?
				local cid = chars[u]
				return {
					read = function(): Wallets.State?
						return ws[cid]
					end,
					write = function(st: Wallets.State): boolean
						ws[cid] = st
						return true
					end,
					room = Spec.always(10),
				}
			end,
			realmFor = Spec.always("north"),
			characterFor = function(u: number): string?
				return chars[u]
			end,
			clock = clock,
			newOpId = Spec.serial("op-"),
			tradingAllowed = Spec.always(true),
		}))
		is(service.list(1, "ore", 2, 5).ok, true)
		local own = service.projection(1).materials[1].own
		is(#own, 1)
		chars[1] = SECOND
		equal(
			{ #service.projection(1).materials[1].own, service.cancel(1, "ore", own[1].listingId).reason },
			{ 0, "listing_not_owned" }
		)
		equal({ service.buy(2, "ore", 1, 5).ok, service.refresh(1).ok, ws[SECOND].coin }, { true, true, 0 })
		chars[1] = FIRST
		equal({
			service.cancel(1, "ore", own[1].listingId).ok,
			service.refresh(1).ok,
			ws[FIRST].coin,
			ws[FIRST].goods.ore,
		}, { true, true, 4, 1 })
	end)
end
