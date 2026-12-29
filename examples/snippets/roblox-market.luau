--!strict

local Books = require("@play/src/core/market/book")
local Market = require("@play/src/roblox/market")
local Result = require("@play/src/kernel/result")
local Settlement = require("@play/src/roblox/market-settlement")
local Store = require("@play/src/kernel/store")
local Wallets = require("@play/src/core/market/wallet")

local Economy = require("../../tools/fixtures/economy")

type Rarity = "plain" | "special"

local book = Books.book(Economy.book)
local wallet = Wallets.wallet(Economy.wallet)
local host = Economy.market({
	assert(wallet.emptyState(1, 100, { ore = 5, blade = 1 })),
	assert(wallet.emptyState(2, 100, {})),
}, 10)
local store: Store.Port = host.store
local keyFor, clock, newOpId = host.keyFor, host.clock, host.newOpId
local permitted = true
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

local function realmFor(_userId: number): string?
	return "north"
end

local function tradingAllowed(_userId: number): boolean
	return permitted
end

local function walletFor(userId: number): Market.Wallet?
	return if host.accounts[userId] ~= nil then host.walletFor(userId) else nil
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

assert(Result.unwrap(store.read("book/north/ore")) ~= nil)
assert(host.accounts[2].coin == 90 and host.accounts[2].goods.ore == 2)
assert(market.listItem(1, "blade", 1, 5).ok)
local page = market.searchItems(2, { rarity = "special" })
assert(page.ok and page.total == 1 and page.rows[1].rarity == "special")
assert(not market.searchItems(2, { forged = true }).ok)
permitted = false
assert(not market.list(1, "ore", 1, 5).ok)
assert(market.npcBuy(1, "ore", 1).ok and host.accounts[1].coin == 97)
market.forget(2)
