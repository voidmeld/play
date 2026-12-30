--!strict

local Books = require("../../../core/market/book")
local Conservation = require("../../../core/market/conservation")
local Economy = require("../../../../tools/fixtures/economy")
local Lockers = require("../../../core/market/locker")
local Records = require("../../social-records")
local Settlement = require("../../market-settlement")
local Wallets = require("../../../core/market/wallet")

local REALMS = { north = true, south = true }

local function market(patch: ((Books.Config) -> ())?)
	local books, wallets = table.clone(Economy.book), table.clone(Economy.wallet)
	books.listingTtlSec, books.operationRetentionSec, books.actorWindowSec = 3600, 50000, 5000
	books.maxListings, books.maxReceipts, books.maxReceiptsPerOwner, books.maxListingsPerSeller = 200, 400, 100, 20
	books.maxOperations, books.maxOperationsPerActor, books.realms = 400, 200, REALMS
	books.maxCount, books.maxPrice, books.maxTime, books.maxCoin = 1000, 100000, 100000000, 100000000
	wallets.claimedWindow, wallets.healRetentionSec, wallets.maxPending, wallets.realms = 100, 40000, 16, REALMS
	wallets.maxCount, wallets.maxCoin, wallets.maxTime = 1000, 100000000, 100000000
	if patch ~= nil then
		patch(books)
	end
	local book, wallet = Books.book(books), Wallets.wallet(wallets)
	local locker = Lockers.locker({
		projectReceipt = book.projectReceipt,
		maxRows = 100,
		maxBooks = 4,
		maxId = 64,
		maxTime = 100000000,
		realms = REALMS,
	})
	local audit = Conservation.conservation({
		projectBook = book.projectState,
		projectWallet = wallet.projectState,
		projectLocker = locker.projectState,
	})
	return book, wallet, locker, audit
end

local function books(core: Settlement.BookCore, store: Records.Store, clock: () -> number): Settlement.BookService
	return assert(Settlement.bookLedger(core, {
		store = store,
		keyFor = function(realmId: string, bookId: string): string
			return "book/" .. realmId .. "/" .. bookId
		end,
		clock = clock,
	}))
end

local function lockers(core: Settlement.LockerCore, store: Records.Store, clock: () -> number): Settlement.LockerService
	return assert(Settlement.lockerLedger(core, {
		store = store,
		keyFor = function(realmId: string, ownerId: number): string
			return "locker/" .. realmId .. "/" .. ownerId
		end,
		clock = clock,
	}))
end

return table.freeze({ market = market, books = books, lockers = lockers })
