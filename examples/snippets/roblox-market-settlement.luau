--!strict

local Books = require("@play/src/core/market/book")
local Result = require("@play/src/kernel/result")
local Settlement = require("@play/src/roblox/market-settlement")
local Store = require("@play/src/kernel/store")
local Wallets = require("@play/src/core/market/wallet")

type Host = {
	now: number,
	serial: number,
	values: { [string]: unknown },
	accounts: { [number]: Wallets.State },
}

local book = Books.book({
	listingTtlSec = 50,
	minFeeBps = 0,
	maxFeeBps = 1000,
	defaultFeeBps = 500,
	maxListings = 20,
	maxReceipts = 40,
	operationRetentionSec = 1000,
	actorWindowSec = 100,
	maxReceiptsPerOwner = 20,
	maxOperations = 100,
	maxOperationsPerActor = 50,
	maxListingsPerSeller = 5,
	maxCount = 100,
	maxPrice = 100,
	maxId = 64,
	maxTime = 100000,
	maxCoin = 10000,
	categoryPrefix = "category.",
	maxSearch = 10,
	realms = { north = true },
})
local wallet = Wallets.wallet({
	claimedWindow = 50,
	healRetentionSec = 500,
	maxPending = 8,
	maxId = 64,
	maxCount = 100,
	maxCoin = 10000,
	maxTime = 100000,
	realms = { north = true },
})
local host: Host = {
	now = 100,
	serial = 0,
	values = {},
	accounts = {
		[1] = assert(wallet.emptyState(1, 100, { ore = 5 })),
		[2] = assert(wallet.emptyState(2, 100, {})),
	},
}
local store: Store.Port = {
	read = function(key: string): Result.Result<unknown>
		return { ok = true, value = host.values[key] }
	end,
	update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
		local proposed = transform(host.values[key])
		if proposed == nil then
			return { ok = false, reason = "callback_cancelled" }
		end
		host.values[key] = proposed
		return { ok = true, value = proposed }
	end,
}

local function clock(): number
	return host.now
end

local function newOpId(): string
	host.serial += 1
	return "operation-" .. host.serial
end

local function keyFor(realm: string, material: string): string
	return "book/" .. realm .. "/" .. material
end

local function walletFor(userId: number): Settlement.WalletAccess
	return {
		read = function(): Wallets.State?
			return host.accounts[userId]
		end,
		write = function(updated: Wallets.State): boolean
			host.accounts[userId] = updated
			return true
		end,
		room = function(_item: string): number
			return 100
		end,
	}
end

local settlement = Settlement.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = 500 })
local ledger = assert(Settlement.bookLedger(book, { store = store, keyFor = keyFor, clock = clock }))
local seller = assert(settlement.create({ book = ledger, wallet = walletFor(1), clock = clock, newOpId = newOpId }))
local buyer = assert(settlement.create({ book = ledger, wallet = walletFor(2), clock = clock, newOpId = newOpId }))
local listed = seller.consign("north", "ore", 2, 5)
assert(listed.ok and not listed.pending and host.accounts[1].goods.ore == 3)
local bought = buyer.buy("north", "ore", 2, 5)
assert(bought.ok and host.accounts[2].coin == 90)
assert(buyer.claimAll("north", "ore").ok and host.accounts[2].goods.ore == 2)
assert(seller.claimAll("north", "ore").ok and host.accounts[1].coin > 100)

local state = assert(ledger.read("north", "ore").state)
assert(host.accounts[1].coin + host.accounts[2].coin + state.burnedCoin == 200)
assert(host.values["book/north/ore"] ~= nil and seller.heal().ok)
local poor = buyer.buy("north", "ore", 1, 5)
assert(not poor.ok and not poor.pending and host.accounts[2].coin == 90)
local unbound, reason = settlement.create(nil)
assert(unbound == nil and reason == "dependencies_invalid")
