--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Conservation = require("../core/market/conservation")
local Host = require("./market")
local Lockers = require("../core/market/locker")
local Records = require("./social-records")
local Result = require("../kernel/result")
local Scene = require("../../tools/fixtures/persistence/store")
local Settlement = require("./market-settlement")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

local OWNER = 11
local BUYER = 12
local FIRST = "character:first"
local SECOND = "character:second"
local PROCEEDS = "buy:proceeds:1"
local BOOK_KEY = "book/north/ore"
local LOCKER_KEY = "locker/north/11"

local book = Books.book({
	listingTtlSec = 3600,
	minFeeBps = 0,
	maxFeeBps = 1000,
	defaultFeeBps = 500,
	maxListings = 20,
	maxReceipts = 20,
	operationRetentionSec = 50000,
	actorWindowSec = 5000,
	maxReceiptsPerOwner = 20,
	maxOperations = 400,
	maxOperationsPerActor = 200,
	settledRetentionSec = 10,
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
local coordinator = Settlement.configure({
	wallet = wallet,
	receiptsFor = book.receiptsFor,
	healRetentionSec = 40000,
	relief = { receipts = 20, owners = 1, unclaimed = 1, listings = 1 },
})

local function accept(state: unknown, command: { [string]: unknown }, now: number): Books.Result
	local applied = book.apply(state, command, now)
	assert(applied.ok, applied.reason)
	return applied
end

local function listed(characterId: string?): Books.State
	return assert(accept(book.emptyState("north", "ore"), {
		kind = "list",
		opId = "sell",
		actorId = OWNER,
		characterId = characterId,
		actorRealmId = "north",
		count = 2,
		unitPrice = 10,
	}, 100).state)
end

local function sold(characterId: string?): Books.State
	return assert(accept(listed(characterId), {
		kind = "fill",
		opId = "buy",
		actorId = BUYER,
		actorRealmId = "north",
		quantity = 2,
		ceilingUnitPrice = 10,
		holdCoin = 20,
	}, 101).state)
end

local function returned(characterId: string?): Books.State
	return assert(accept(listed(characterId), {
		kind = "cancel",
		opId = "cancel",
		actorId = OWNER,
		characterId = characterId,
		listingId = "sell",
	}, 101).state)
end

type Place = "book" | "locker"
type Purse = { state: Wallets.State, room: number, refusals: number, saves: number }

local PLACES: { Place } = { "book", "locker" }
local FAULTS = { "fail_before", "commit_then_fail" }

local function world(place: Place, saved: Books.State)
	local values: { [string]: unknown } = { [BOOK_KEY] = saved }
	local faults: { string } = {}
	local hooks: { before: (() -> ())? } = {}
	local purses: { [string]: Purse } = {}
	local sequence = 0
	local function clock(): number
		return 1000
	end
	local function newOpId(): string
		sequence += 1
		return "op-" .. sequence
	end
	local scene = Scene.new(clock, nil, values)
	local store: Records.Store = {
		read = scene.store.read,
		update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
			local hook = hooks.before
			if hook ~= nil then
				hooks.before = nil
				hook()
			end
			local fault = table.remove(faults, 1)
			if fault == "fail_before" then
				return Result.fail("store_unavailable")
			end
			local written = scene.store.update(key, transform)
			return if fault == "commit_then_fail" and written.ok then Result.fail("reply_lost") else written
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
	if place == "locker" then
		local state = saved
		while #assert(book.receiptsFor(state, OWNER)) > 0 do
			state = assert(books.apply("north", "ore", { kind = "spill", opId = newOpId(), limit = 2 }).state)
			for _, parcel in assert(state.outbox) do
				assert(lockers.apply("north", parcel.ownerId, {
					kind = "deliver",
					bookId = "ore",
					serial = parcel.serial,
					receipts = parcel.receipts,
				}).ok)
				state = assert(
					books.apply("north", "ore", { kind = "clear", opId = newOpId(), serials = { parcel.serial } }).state
				)
			end
		end
	end
	for _, characterId in { FIRST, SECOND } do
		purses[characterId] = {
			state = assert(wallet.emptyState(OWNER, 0, { flax = 5 })),
			room = math.huge,
			refusals = 0,
			saves = 0,
		}
	end
	local function enter(characterId: string): Settlement.Service
		local purse = purses[characterId]
		return assert(coordinator.create({
			book = books,
			lockers = lockers,
			wallet = {
				read = function(): Wallets.State?
					return purse.state
				end,
				write = function(state: Wallets.State): boolean
					if purse.refusals > 0 then
						purse.refusals -= 1
						return false
					end
					purse.state = state
					purse.saves += 1
					return true
				end,
				room = function(_goodsId: string): number
					return purse.room
				end,
			},
			clock = clock,
			newOpId = newOpId,
			characterId = characterId,
		}))
	end
	local function rows(): { Books.Receipt }
		if place == "book" then
			return assert(book.receiptsFor(values[BOOK_KEY], OWNER))
		end
		local found: { Books.Receipt } = {}
		for _, row in assert(locker.projectState(values[LOCKER_KEY])).rows do
			table.insert(found, row.receipt)
		end
		return found
	end
	return {
		values = values,
		faults = faults,
		hooks = hooks,
		purses = purses,
		enter = enter,
		rows = rows,
		claim = function(characterId: string): boolean
			return enter(characterId).claimEvery("north", { "ore" }).ok
		end,
		coin = function(): number
			return purses[FIRST].state.coin + purses[SECOND].state.coin
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("market character binding in the book", function()
		it("reads back a listing that names its character and gives that name to its receipts", function()
			local state = assert(book.projectState(listed(FIRST)))
			expect(state.listings[1].sellerCharacterId):toBe(FIRST)
			expect(assert(book.receiptsFor(sold(FIRST), OWNER))[1].ownerCharacterId):toBe(FIRST)
			expect(assert(book.receiptsFor(returned(FIRST), OWNER))[1].ownerCharacterId):toBe(FIRST)
			local expired = accept(state, { kind = "sweep", opId = "sweep" }, 90000).state
			expect(assert(book.receiptsFor(expired, OWNER))[1].ownerCharacterId):toBe(FIRST)
			local forged = table.clone(state)
			local listing = table.clone(state.listings[1])
			listing.sellerCharacterId = ""
			forged.listings = { listing }
			expect(book.projectState(forged)):toBeNil()
		end)

		it("refuses another character's cancel and leaves an unnamed listing open to the account", function()
			local function cancel(state: Books.State, characterId: string?): Books.Result
				return book.apply(state, {
					kind = "cancel",
					opId = "cancel",
					actorId = OWNER,
					characterId = characterId,
					listingId = "sell",
				}, 102)
			end
			expect(cancel(listed(FIRST), SECOND).reason):toBe("listing_not_owned")
			expect(cancel(listed(FIRST), nil).reason):toBe("listing_not_owned")
			expect(cancel(listed(FIRST), FIRST).ok):toBe(true)
			local claimed = cancel(listed(nil), SECOND)
			expect(assert(claimed.receipts)[1].ownerCharacterId):toBe(SECOND)
		end)

		it("acknowledges and settles in one command for the named character only", function()
			local function acknowledge(characterId: string?): Books.Result
				return accept(sold(FIRST), {
					kind = "ack",
					opId = "ack",
					actorId = OWNER,
					characterId = characterId,
					receiptIds = { PROCEEDS },
					settledOpIds = { "sell" },
				}, 102)
			end
			expect(#assert(acknowledge(SECOND).receipts)):toBe(0)
			expect(#assert(acknowledge(nil).receipts)):toBe(0)
			local own = acknowledge(FIRST)
			expect(#assert(own.receipts)):toBe(1)
			expect(assert(own.state).operations.sell.awaiting):toBe(false)
		end)

		it("shows each character its own rows and the rows that name nobody", function()
			expect(#assert(book.receiptsFor(sold(FIRST), OWNER, FIRST))):toBe(1)
			expect(#assert(book.receiptsFor(sold(FIRST), OWNER, SECOND))):toBe(0)
			expect(#assert(book.receiptsFor(sold(nil), OWNER, SECOND))):toBe(1)
			local query: Books.Search = { sellerId = OWNER, sellerCharacterId = SECOND }
			expect(#assert(book.search(listed(FIRST), query, 102))):toBe(0)
			expect(#assert(book.search(listed(nil), query, 102))):toBe(1)
		end)

		it("carries every receipt's character unchanged into its parcel", function()
			local state = sold(FIRST)
			for _, characterId in { SECOND, FIRST } do
				state = assert(accept(state, {
					kind = "list",
					opId = "more-" .. characterId,
					actorId = OWNER,
					characterId = characterId,
					actorRealmId = "north",
					count = 1,
					unitPrice = 5,
				}, 102).state)
				state = assert(accept(state, {
					kind = "cancel",
					opId = "undo-" .. characterId,
					actorId = OWNER,
					characterId = characterId,
					listingId = "more-" .. characterId,
				}, 102).state)
			end
			local moved = assert(accept(state, { kind = "spill", opId = "spill", limit = 1 }, 104).state)
			local parcel = assert(assert(book.projectState(moved)).outbox)[1]
			local names: { string? } = {}
			for _, receipt in parcel.receipts do
				table.insert(names, receipt.ownerCharacterId)
			end
			expect(names):toEqual({ FIRST, SECOND, FIRST })
		end)

		it("binds an unnamed receipt to the first character, repeats safely and spends no operation", function()
			local function bind(state: Books.State, actorId: number, characterId: string?): Books.Result
				return book.apply(state, {
					kind = "bind",
					opId = "bind",
					actorId = actorId,
					characterId = characterId,
					receiptIds = { PROCEEDS },
				}, 102)
			end
			local first = bind(sold(nil), OWNER, FIRST)
			expect(assert(first.receipts)[1].ownerCharacterId):toBe(FIRST)
			local state = assert(first.state)
			expect(book.knowsOperation(state, "bind")):toBe(false)
			expect(#assert(bind(state, OWNER, FIRST).receipts)):toBe(1)
			local crossed = bind(state, OWNER, SECOND)
			expect(#assert(crossed.receipts)):toBe(0)
			expect(assert(book.receiptsFor(crossed.state, OWNER))[1].ownerCharacterId):toBe(FIRST)
			expect(#assert(bind(sold(nil), 99, SECOND).receipts)):toBe(0)
			expect(bind(sold(nil), OWNER, nil).reason):toBe("command_invalid")
			expect(bind(sold(nil), OWNER, "").reason):toBe("command_invalid")
		end)

		it("keeps an unnamed or foreign receipt out of a character's wallet", function()
			local account = assert(wallet.emptyState(OWNER, 0, {}))
			local unnamed = assert(book.receiptsFor(sold(nil), OWNER))[1]
			local named = assert(book.receiptsFor(sold(FIRST), OWNER))[1]
			expect(wallet.claim(account, unnamed, "ore", FIRST).reason):toBe("receipt_unbound")
			expect(wallet.claim(account, unnamed, "ore").ok):toBe(true)
			expect(wallet.claim(account, named, "ore", FIRST).ok):toBe(true)
			expect(wallet.claim(account, named, "ore", SECOND).reason):toBe("receipt_not_owned")
			expect(wallet.claim(account, named, "ore").reason):toBe("receipt_not_owned")
		end)
	end)

	describe("market character binding in the locker", function()
		it("lets only the named character remove a row and only the first character bind one", function()
			local function held(characterId: string?): Lockers.State
				return assert(locker.apply(locker.emptyState("north", OWNER), {
					kind = "deliver",
					bookId = "ore",
					serial = 1,
					receipts = assert(book.receiptsFor(sold(characterId), OWNER)),
				}).state)
			end
			local function send(state: Lockers.State?, kind: string, characterId: string?): Lockers.Result
				return locker.apply(state, { kind = kind, characterId = characterId, receiptIds = { PROCEEDS } })
			end
			expect(#assert(send(held(FIRST), "ack", SECOND).receipts)):toBe(0)
			expect(#assert(send(held(FIRST), "ack", nil).receipts)):toBe(0)
			expect(#assert(send(held(FIRST), "ack", FIRST).receipts)):toBe(1)
			local bound = send(held(nil), "bind", FIRST)
			expect(assert(bound.receipts)[1].ownerCharacterId):toBe(FIRST)
			expect(assert(bound.state).rows[1].receipt.ownerCharacterId):toBe(FIRST)
			expect(#assert(send(bound.state, "bind", FIRST).receipts)):toBe(1)
			expect(#assert(send(bound.state, "bind", SECOND).receipts)):toBe(0)
			expect(send(held(nil), "bind", nil).reason):toBe("command_invalid")
			expect(send(held(nil), "ack", "").reason):toBe("command_invalid")
		end)
	end)

	for _, place in PLACES do
		describe("collecting from the " .. place .. " with two characters on one account", function()
			it("pays a named receipt to its own character only", function()
				local w = world(place, sold(FIRST))
				expect(w.claim(SECOND)):toBe(true)
				expect(w.coin()):toBe(0)
				expect(#w.rows()):toBe(1)
				expect(w.claim(FIRST)):toBe(true)
				expect(w.purses[FIRST].state.coin):toBe(19)
				expect(#w.rows()):toBe(0)
			end)

			it("pays an unnamed receipt once and clears it", function()
				local w = world(place, sold(nil))
				expect(w.rows()[1].ownerCharacterId):toBeNil()
				expect(w.claim(FIRST)):toBe(true)
				expect(w.purses[FIRST].state.coin):toBe(19)
				expect(#w.rows()):toBe(0)
				expect(w.claim(SECOND)):toBe(true)
				expect(w.coin()):toBe(19)
			end)

			for _, fault in FAULTS do
				it("never pays a second character when the acknowledgement is lost by " .. fault, function()
					local w = world(place, sold(nil))
					table.insert(w.faults, "none")
					table.insert(w.faults, fault)
					expect(w.claim(FIRST)):toBe(false)
					expect(w.purses[FIRST].state.coin):toBe(19)
					expect(w.claim(SECOND)):toBe(true)
					expect(w.purses[SECOND].state.coin):toBe(0)
					expect(#w.rows()):toBe(if fault == "fail_before" then 1 else 0)
					expect(w.claim(FIRST)):toBe(true)
					expect(w.coin()):toBe(19)
					expect(#w.rows()):toBe(0)
				end)

				it("pays nobody until a stamp lost by " .. fault .. " is confirmed", function()
					local w = world(place, sold(nil))
					table.insert(w.faults, fault)
					expect(w.claim(FIRST)):toBe(false)
					expect(w.coin()):toBe(0)
					expect(w.purses[FIRST].saves):toBe(0)
					expect(w.rows()[1].ownerCharacterId):toBe(if fault == "commit_then_fail" then FIRST else nil)
					expect(w.claim(SECOND)):toBe(true)
					expect(w.claim(FIRST)):toBe(true)
					expect(w.coin()):toBe(19)
					expect(w.purses[if fault == "commit_then_fail" then FIRST else SECOND].state.coin):toBe(19)
					expect(#w.rows()):toBe(0)
				end)
			end

			it("pays only the winner when both characters read a receipt before either stamps it", function()
				local w = world(place, sold(nil))
				w.hooks.before = function()
					table.insert(w.faults, "none")
					table.insert(w.faults, "fail_before")
					expect(w.claim(SECOND)):toBe(false)
				end
				expect(w.claim(FIRST)):toBe(true)
				expect(w.purses[FIRST].state.coin):toBe(0)
				expect(w.purses[SECOND].state.coin):toBe(19)
				expect(w.rows()[1].ownerCharacterId):toBe(SECOND)
			end)

			it("keeps a stamped receipt for its character when the wallet save fails", function()
				local w = world(place, sold(nil))
				w.purses[FIRST].refusals = 1
				expect(w.claim(FIRST)):toBe(false)
				expect(w.claim(SECOND)):toBe(true)
				expect(w.coin()):toBe(0)
				expect(w.claim(FIRST)):toBe(true)
				expect(w.purses[FIRST].state.coin):toBe(19)
			end)

			it("leaves returned goods open to the account when the collecting character has no room", function()
				local w = world(place, returned(nil))
				w.purses[FIRST].room = 1
				expect(w.claim(FIRST)):toBe(true)
				expect(w.rows()[1].ownerCharacterId):toBeNil()
				expect(w.claim(SECOND)):toBe(true)
				expect(w.purses[FIRST].state.goods.ore):toBeNil()
				expect(w.purses[SECOND].state.goods.ore):toBe(2)
				expect(#w.rows()):toBe(0)
			end)
		end)
	end

	it("counts waiting locker receipts for the listing character only", function()
		local w = world("locker", sold(FIRST))
		expect(w.enter(FIRST).consign("north", "flax", 1, 5).reason):toBe("receipts_unclaimed")
		expect(w.enter(SECOND).consign("north", "flax", 1, 5).ok):toBe(true)
	end)

	it("audits two wallets of one account by everything either has claimed", function()
		local audit =
			Conservation.conservation({ projectBook = book.projectState, projectWallet = wallet.projectState })
		local state = sold(FIRST)
		local receipt = assert(book.receiptsFor(state, OWNER))[1]
		local first = assert(wallet.claim(wallet.emptyState(OWNER, 0, {}), receipt, "ore", FIRST).state)
		local second = assert(wallet.emptyState(OWNER, 0, {}))
		local expected = assert(audit.measure({ first }, { state }))
		expect(audit.audit({ first, second }, { state }, expected).ok):toBe(true)
		expect(audit.audit({ second, first }, { state }, expected).ok):toBe(true)
	end)

	it("keeps one character's listing and proceeds from the next character on the account", function()
		local characters: { [number]: string } = { [1] = FIRST, [2] = "character:buyer" }
		local wallets: { [string]: Wallets.State } = {
			[FIRST] = assert(wallet.emptyState(1, 0, { ore = 2 })),
			[SECOND] = assert(wallet.emptyState(1, 0, {})),
			["character:buyer"] = assert(wallet.emptyState(2, 100, {})),
		}
		local sequence = 0
		local values: { [string]: unknown } = {}
		local function clock(): number
			return 1000
		end
		local books = assert(Settlement.bookLedger(book, {
			store = Scene.new(clock, nil, values).store,
			keyFor = function(realm: string, id: string): string
				return realm .. "/" .. id
			end,
			clock = clock,
		}))
		local service = assert(Host.configure({
			items = {
				get = function(_id: string): Host.Item<string>?
					return nil
				end,
			},
			goods = {
				bookIds = function(): { string }
					return {}
				end,
				isCategoryBook = function(_id: unknown): boolean
					return false
				end,
				bookFor = function(_value: unknown): (string?, string?)
					return nil, nil
				end,
			},
			matchesItem = function(_item: Host.Item<string>, _query: Host.ItemFilters): boolean
				return true
			end,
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
			walletFor = function(userId: number): Host.Wallet?
				local characterId = characters[userId]
				return {
					read = function(): Wallets.State?
						return wallets[characterId]
					end,
					write = function(state: Wallets.State): boolean
						wallets[characterId] = state
						return true
					end,
					room = function(_goodsId: string): number
						return 10
					end,
				}
			end,
			realmFor = function(_userId: number): string?
				return "north"
			end,
			characterFor = function(userId: number): string?
				return characters[userId]
			end,
			clock = clock,
			newOpId = function(): string
				sequence += 1
				return "op-" .. sequence
			end,
			tradingAllowed = function(_userId: number): boolean
				return true
			end,
		}))
		expect(service.list(1, "ore", 2, 5).ok):toBe(true)
		local own = service.projection(1).materials[1].own
		expect(#own):toBe(1)
		characters[1] = SECOND
		expect(#service.projection(1).materials[1].own):toBe(0)
		expect(service.cancel(1, "ore", own[1].listingId).reason):toBe("listing_not_owned")
		expect(service.buy(2, "ore", 1, 5).ok):toBe(true)
		expect(service.refresh(1).ok):toBe(true)
		expect(wallets[SECOND].coin):toBe(0)
		characters[1] = FIRST
		expect(service.cancel(1, "ore", own[1].listingId).ok):toBe(true)
		expect(service.refresh(1).ok):toBe(true)
		expect(wallets[FIRST].coin):toBe(4)
		expect(wallets[FIRST].goods.ore):toBe(1)
	end)
end
