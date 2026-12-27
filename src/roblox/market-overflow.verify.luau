--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Conservation = require("../core/market/conservation")
local Lockers = require("../core/market/locker")
local Records = require("./social-records")
local Result = require("../kernel/result")
local Scene = require("../../tools/fixtures/persistence/store")
local Settlement = require("./market-settlement")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

local SELLERS = { 11, 12, 13 }
local BUYER = 20
local UNITS = 2
local PRICE = 10
local MAX_RECEIPTS = 4
local WALLET_FAULTS: { "unsaved" | "refused" } = { "unsaved", "refused" }
local sequence = 0

local book = Books.book({
	listingTtlSec = 3600,
	minFeeBps = 0,
	maxFeeBps = 1000,
	defaultFeeBps = 500,
	maxListings = 20,
	maxReceipts = MAX_RECEIPTS,
	operationRetentionSec = 50000,
	actorWindowSec = 5000,
	maxReceiptsPerOwner = 20,
	maxOperations = 400,
	maxOperationsPerActor = 200,
	maxParcels = 2,
	maxListingsPerSeller = 20,
	maxCount = 1000,
	maxPrice = 1000,
	maxId = 64,
	maxTime = 100000000,
	maxCoin = 100000000,
	categoryPrefix = "category.",
	maxSearch = 10,
	realms = { north = true },
})
local wallet = Wallets.wallet({
	claimedWindow = 40,
	healRetentionSec = 40000,
	maxPending = 16,
	maxId = 64,
	maxCount = 1000,
	maxCoin = 100000000,
	maxTime = 100000000,
	realms = { north = true },
})
local locker = Lockers.locker({
	projectReceipt = book.projectReceipt,
	maxRows = 100,
	maxBooks = 4,
	maxId = 64,
	maxTime = 100000000,
	realms = { north = true },
})
local audit = Conservation.conservation({
	projectBook = book.projectState,
	projectWallet = wallet.projectState,
	projectLocker = locker.projectState,
})

local function coordinator(threshold: number, unclaimed: number): Settlement.Host
	return Settlement.configure({
		wallet = wallet,
		receiptsFor = book.receiptsFor,
		healRetentionSec = 40000,
		claimBatch = 2,
		relief = { receipts = threshold, owners = 1, unclaimed = unclaimed, listings = 5 },
	})
end

type World = {
	values: { [string]: unknown },
	wallets: { [number]: Wallets.State },
	durable: { [number]: Wallets.State },
	players: { [number]: Settlement.Service },
	updates: number,
	faultAt: number,
	fault: string?,
	walletWrites: number,
	walletFaultAt: number,
	walletFault: "unsaved" | "refused",
	slots: number,
	before: ((string) -> ())?,
	lockersDown: boolean,
	book: Settlement.BookService?,
	lockers: Settlement.LockerService?,
	restart: () -> (),
}

local function world(withLockers: boolean, threshold: number?, unclaimed: number?): World
	local host = coordinator(threshold or 3, unclaimed or 50)
	local w: World = {
		values = {},
		wallets = {},
		durable = {},
		players = {},
		updates = 0,
		faultAt = 0,
		fault = nil,
		walletWrites = 0,
		walletFaultAt = 0,
		walletFault = "unsaved",
		slots = math.huge,
		before = nil,
		lockersDown = false,
		book = nil,
		lockers = nil,
		restart = function() end,
	}
	local function clock(): number
		return 1000
	end
	local scene = Scene.new(clock, nil, w.values)
	local store: Records.Store = {
		read = scene.store.read,
		update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
			w.updates += 1
			local fault = if w.updates == w.faultAt then w.fault else nil
			local hook = w.before
			if hook ~= nil then
				hook(key)
			end
			if fault == "fail_before" or (w.lockersDown and string.sub(key, 1, 7) == "locker/") then
				return Result.fail("store_unavailable")
			end
			local written = scene.store.update(key, function(raw: unknown): unknown
				local value = transform(raw)
				return if fault == "retry" and value ~= nil then transform(raw) else value
			end)
			return if written.ok and fault == "commit_then_fail" then Result.fail("reply_lost") else written
		end,
	}
	local books = assert(Settlement.bookLedger(book, {
		store = store,
		keyFor = function(realm: string, id: string): string
			return "book/" .. realm .. "/" .. id
		end,
		clock = clock,
	}))
	local lockers = assert(Settlement.lockerLedger(locker, {
		store = store,
		keyFor = function(realm: string, ownerId: number): string
			return "locker/" .. realm .. "/" .. ownerId
		end,
		clock = clock,
	}))
	w.book, w.lockers = books, lockers
	function w.restart()
		for userId, state in w.durable do
			w.wallets[userId] = state
		end
		for userId in w.wallets do
			w.players[userId] = assert(host.create({
				book = books,
				lockers = if withLockers then lockers else nil,
				wallet = {
					read = function(): Wallets.State?
						return w.wallets[userId]
					end,
					write = function(state: Wallets.State): boolean
						w.walletWrites += 1
						local faulted = w.walletWrites == w.walletFaultAt
						local held = 0
						for _ in state.goods do
							held += 1
						end
						if held > w.slots or (faulted and w.walletFault == "refused") then
							return false
						end
						w.wallets[userId] = state
						if not faulted then
							w.durable[userId] = state
						end
						return not faulted
					end,
				},
				clock = clock,
				newOpId = function(): string
					sequence += 1
					return "op-" .. sequence
				end,
			}))
		end
	end
	for _, userId in SELLERS do
		w.durable[userId] = assert(wallet.emptyState(userId, 0, { ore = UNITS }))
	end
	w.durable[BUYER] = assert(wallet.emptyState(BUYER, 100, {}))
	w.restart()
	return w
end

local function stored(w: World, prefix: string): { unknown }
	local found: { unknown } = {}
	for key, value in w.values do
		if string.sub(key, 1, #prefix) == prefix then
			table.insert(found, value)
		end
	end
	return found
end

local function balance(w: World): Conservation.Audit
	local accounts: { Wallets.State } = {}
	for _, state in w.wallets do
		table.insert(accounts, state)
	end
	local expected = { coin = 100, goods = { ore = #SELLERS * UNITS } }
	return audit.audit(accounts, stored(w, "book/"), expected, stored(w, "locker/"))
end

local function sellOut(w: World)
	for _, userId in SELLERS do
		w.players[userId].consign("north", "ore", UNITS, PRICE)
	end
	for _ = 1, #SELLERS * UNITS do
		w.players[BUYER].buy("north", "ore", 1, PRICE)
	end
end

local function collectAll(w: World)
	for _ = 1, 3 do
		for userId in w.wallets do
			w.players[userId].heal()
			w.players[userId].claimEvery("north", { "ore" })
		end
	end
end

local function nothingWaits(w: World): boolean
	local state = assert(assert(w.book).read("north", "ore").state)
	if #state.receipts > 0 or state.outbox ~= nil then
		return false
	end
	for _, value in stored(w, "locker/") do
		if #assert(locker.projectState(value)).rows > 0 then
			return false
		end
	end
	for _, walletState in w.wallets do
		if next(walletState.pending) ~= nil then
			return false
		end
	end
	return true
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("market overflow", function()
		it("closes the book to every trade when absent sellers leave their receipts and no locker exists", function()
			local w = world(false)
			sellOut(w)
			local blocked = w.players[BUYER].buy("north", "ore", 1, PRICE)
			expect(blocked.reason):toBe("book_saturated")
			expect(blocked.pending):toBe(false)
			expect(w.wallets[BUYER].goods.ore < #SELLERS * UNITS):toBe(true)
			expect(balance(w).ok):toBe(true)
		end)

		it("keeps trading past the receipt cap and pays every absent seller once", function()
			local w = world(true)
			sellOut(w)
			expect(w.wallets[BUYER].goods.ore):toBe(#SELLERS * UNITS)
			expect(w.wallets[BUYER].coin):toBe(100 - #SELLERS * UNITS * PRICE)
			expect(#stored(w, "locker/") > 0):toBe(true)
			expect(balance(w).ok):toBe(true)
			collectAll(w)
			for _, userId in SELLERS do
				expect(w.wallets[userId].coin):toBe(UNITS * PRICE - book.feeFor(UNITS * PRICE, 500))
			end
			expect(nothingWaits(w)):toBe(true)
			expect(balance(w).ok):toBe(true)
			local before = w.wallets[11]
			collectAll(w)
			expect(w.wallets[11]):toBe(before)
		end)

		it("reopens a book that filled before lockers existed by retrying the refused trade once", function()
			local w = world(false)
			sellOut(w)
			local full = w.values["book/north/ore"]
			local opened = world(true)
			opened.values["book/north/ore"] = full
			for userId, state in w.wallets do
				opened.wallets[userId], opened.durable[userId] = state, state
			end
			opened.restart()
			expect(opened.players[BUYER].buy("north", "ore", 1, PRICE).ok):toBe(true)
			collectAll(opened)
			expect(nothingWaits(opened)):toBe(true)
			expect(balance(opened).ok):toBe(true)
		end)

		for _, fault in { "fail_before", "commit_then_fail", "retry" } do
			it("conserves every coin and unit when any one store write suffers " .. fault, function()
				local clean = world(true)
				sellOut(clean)
				collectAll(clean)
				local steps = clean.updates
				expect(steps > 20):toBe(true)
				for step = 1, steps do
					local w = world(true)
					w.fault, w.faultAt = fault, step
					sellOut(w)
					expect(balance(w).reason):toBeNil()
					w.restart()
					collectAll(w)
					expect(balance(w).reason):toBeNil()
					expect(nothingWaits(w)):toBe(true)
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
					for step = 1, clean.walletWrites do
						local w = world(true)
						w.walletFault, w.walletFaultAt = fault, step
						sellOut(w)
						collectAll(w)
						w.restart()
						collectAll(w)
						expect(balance(w).reason):toBeNil()
						expect(nothingWaits(w)):toBe(true)
					end
				end
			)
		end

		it("keeps a sale on the book until its credit is saved, not only held in memory", function()
			local w = world(true, 50)
			w.players[11].consign("north", "ore", UNITS, PRICE)
			w.players[BUYER].buy("north", "ore", 1, PRICE)
			w.walletFaultAt = w.walletWrites + 1
			expect(w.players[11].claimEvery("north", { "ore" }).reason):toBe("wallet_not_durable")
			expect(w.wallets[11].coin):toBe(PRICE - 1)
			w.walletFaultAt = w.walletWrites + 1
			expect(w.players[11].claimEvery("north", { "ore" }).reason):toBe("wallet_not_durable")
			w.restart()
			expect(w.wallets[11].coin):toBe(0)
			expect(w.players[11].claimEvery("north", { "ore" }).ok):toBe(true)
			expect(w.wallets[11].coin):toBe(PRICE - 1)
			expect(balance(w).ok):toBe(true)
			expect(nothingWaits(w)):toBe(true)
		end)

		it("claims what fits when two returned goods meet one free slot", function()
			local w = world(true, 50)
			local seller: Wallets.State = assert(wallet.emptyState(11, 0, { ore = 1, flax = 1, salt = 1 }))
			w.wallets[11], w.durable[11] = seller, seller
			local books = assert(w.book)
			for _, id in { "ore", "flax" } do
				w.players[11].consign("north", id, 1, PRICE)
			end
			for _, id in { "ore", "flax" } do
				local listing = assert(books.read("north", id).state).listings[1]
				expect(books.apply("north", id, {
					kind = "cancel",
					opId = "cancel-" .. id,
					actorId = 11,
					listingId = listing.listingId,
				}).ok):toBe(true)
				books.apply("north", id, { kind = "spill", opId = "spill-" .. id, limit = 1 })
			end
			w.slots = 2
			w.players[11].claimEvery("north", { "ore", "flax" })
			local held = w.wallets[11].goods
			expect((held.ore or 0) + (held.flax or 0)):toBe(1)
			w.slots = 3
			expect(w.players[11].claimEvery("north", { "ore", "flax" }).ok):toBe(true)
			expect(w.wallets[11].goods):toEqual({ ore = 1, flax = 1, salt = 1 })
		end)

		it("pays once when another server moves a receipt between its credit and its acknowledgement", function()
			local w = world(true, 50)
			w.players[11].consign("north", "ore", UNITS, PRICE)
			w.players[BUYER].buy("north", "ore", 1, PRICE)
			local books, lockers = assert(w.book), assert(w.lockers)
			w.before = function(key: string)
				if key == "book/north/ore" and w.wallets[11].coin > 0 then
					w.before = nil
					local spilled = books.apply("north", "ore", { kind = "spill", opId = "other-spill", limit = 1 })
					local parcel = assert(assert(spilled.state).outbox)[1]
					expect(lockers.apply("north", 11, {
						kind = "deliver",
						bookId = "ore",
						serial = parcel.serial,
						receipts = parcel.receipts,
					}).ok):toBe(true)
				end
			end
			expect(w.players[11].claimEvery("north", { "ore" }).ok):toBe(true)
			local paid = w.wallets[11].coin
			expect(paid):toBe(PRICE - 1)
			expect(nothingWaits(w)):toBe(true)
			w.restart()
			collectAll(w)
			expect(w.wallets[11].coin):toBe(paid)
			expect(balance(w).ok):toBe(true)
		end)

		it("holds the next purchase until a failed acknowledgement lands", function()
			local w = world(true, 50)
			w.players[11].consign("north", "ore", UNITS, PRICE)
			w.fault, w.faultAt = "fail_before", w.updates + 2
			local first = w.players[BUYER].buy("north", "ore", 1, PRICE)
			expect(first.pending):toBe(true)
			expect(w.wallets[BUYER].goods.ore):toBe(1)
			w.fault, w.faultAt = "fail_before", w.updates + 1
			local held = w.wallets[BUYER]
			expect(w.players[BUYER].buy("north", "ore", 1, PRICE).reason):toBe("market_settling")
			expect(w.wallets[BUYER]):toBe(held)
			expect(w.players[BUYER].buy("north", "ore", 1, PRICE).ok):toBe(true)
			expect(balance(w).ok):toBe(true)
		end)

		it("keeps receipts in the outbox while the lockers are down and still lets trades through", function()
			local w = world(true)
			for _, userId in SELLERS do
				w.players[userId].consign("north", "ore", UNITS, PRICE)
			end
			w.lockersDown = true
			for _ = 1, 4 do
				expect(w.players[BUYER].buy("north", "ore", 1, PRICE).ok):toBe(true)
			end
			expect(assert(assert(w.book).read("north", "ore").state).outbox).never:toBeNil()
			expect(balance(w).ok):toBe(true)
			w.lockersDown = false
			collectAll(w)
			expect(nothingWaits(w)):toBe(true)
			expect(balance(w).ok):toBe(true)
		end)

		it("stops an account listing while too many receipts wait in its locker", function()
			local w = world(true, 1, 1)
			expect(w.players[11].consign("north", "ore", 1, PRICE).ok):toBe(true)
			w.players[BUYER].buy("north", "ore", 1, PRICE)
			w.restart()
			local refused = w.players[11].consign("north", "ore", 1, PRICE)
			expect(refused.reason):toBe("receipts_unclaimed")
			expect(w.wallets[11].goods.ore):toBe(UNITS - 1)
			expect(w.players[11].claimEvery("north", { "ore" }).ok):toBe(true)
			expect(w.players[11].consign("north", "ore", 1, PRICE).ok):toBe(true)
		end)
	end)
end
