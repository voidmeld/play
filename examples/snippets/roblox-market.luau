--!strict

local Books = require("@play/src/core/market/book")
local Market = require("@play/src/roblox/market")
local Result = require("@play/src/kernel/result")
local Settlement = require("@play/src/roblox/market-settlement")
local Store = require("@play/src/kernel/store")
local Wallets = require("@play/src/core/market/wallet")

type Rarity = "plain" | "special"
type Host = {
	now: number,
	serial: number,
	permitted: boolean,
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
	permitted = true,
	values = {},
	accounts = {
		[1] = assert(wallet.emptyState(1, 100, { ore = 5, blade = 1 })),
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
local items: { [string]: Market.Item<Rarity> } = {
	blade = { id = "blade", name = "Blade", rarity = "special", slot = "hand", levelReq = 2, sellValue = 3 },
}
local config: Market.Config<Rarity> = {
	items = {
		get = function(id: string): Market.Item<Rarity>?
			return items[id]
		end,
	},
	goods = {
		bookIds = function(): { string }
			return { "category.equipment" }
		end,
		isCategoryBook = function(id: unknown): boolean
			return id == "category.equipment"
		end,
		bookFor = function(value: unknown): (string?, string?)
			return if value ~= nil then "category.equipment" else nil, nil
		end,
	},
	matchesItem = function(item: Market.Item<Rarity>, query: Market.ItemFilters): boolean
		return query.rarity == nil or item.rarity == query.rarity
	end,
	settlement = Settlement.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = 500 }),
	search = book.search,
	npcTrade = wallet.npcTrade,
	feeBps = 500,
	joinRetrySec = 5,
	maxActiveListings = 5,
	maxCatalogUnitPrice = 100,
	maxSearchLimit = 10,
	maxSearchPrice = 100,
}
local catalog: Market.Catalog = {
	materials = { { id = "ore", label = "Ore", npcFloor = 1, npcCeiling = 4 } },
	maxQuantity = 10,
	maxUnitPrice = 100,
	visibleListings = 5,
	searchLimit = 10,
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

local function realmFor(_userId: number): string?
	return "north"
end

local function tradingAllowed(_userId: number): boolean
	return host.permitted
end

local function walletFor(userId: number): Market.Wallet?
	if host.accounts[userId] == nil then
		return nil
	end
	return {
		read = function(): Wallets.State?
			return host.accounts[userId]
		end,
		write = function(updated: Wallets.State): boolean
			host.accounts[userId] = updated
			return true
		end,
		room = function(_item: string): number
			return 10
		end,
	}
end

local ledger = assert(Settlement.bookLedger(book, { store = store, keyFor = keyFor, clock = clock }))
local market = assert(Market.configure(config).mount({
	book = ledger,
	catalog = catalog,
	walletFor = walletFor,
	realmFor = realmFor,
	clock = clock,
	newOpId = newOpId,
	tradingAllowed = tradingAllowed,
}))
assert(market.list(1, "ore", 2, 5).ok)
assert(market.join(2).ok and market.buy(2, "ore", 2, 5).ok)
assert(market.projection(2).materials[1].held == 2)
assert(market.npcSell(1, "ore", 1).ok and host.accounts[1].coin == 101)

assert(host.accounts[2].coin == 90 and host.accounts[2].goods.ore == 2)
assert(market.listItem(1, "blade", 1, 5).ok)
local page = market.searchItems(2, { rarity = "special" })
assert(page.ok and page.total == 1 and page.rows[1].rarity == "special")
assert(not market.searchItems(2, { forged = true }).ok)
host.permitted = false
assert(not market.list(1, "ore", 1, 5).ok)
assert(market.npcBuy(1, "ore", 1).ok and host.accounts[1].coin == 97)
market.forget(2)
