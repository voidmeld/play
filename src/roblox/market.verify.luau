--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Economy = require("../../tools/fixtures/economy")
local Host = require("./market")
local Settlement = require("./market-settlement")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

type Rarity = "plain" | "special"
local book, wallet = Books.book(Economy.book), Wallets.wallet(Economy.wallet)
local settlement = Settlement.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = 500 })
local DEFS: { [string]: Host.Item<Rarity> } = {
	blade = { id = "blade", name = "Blade", rarity = "special", slot = "hand", levelReq = 2, sellValue = 3 },
}
local host = Host.configure({
	items = {
		get = function(id: string): Host.Item<Rarity>?
			return DEFS[id]
		end,
	},
	goods = {
		bookIds = Spec.always({ "category.equipment" }),
		isCategoryBook = function(id: unknown): boolean
			return id == "category.equipment"
		end,
		bookFor = function(value: unknown): (string?, string?)
			return if value ~= nil then "category.equipment" else nil, nil
		end,
	},
	matchesItem = function(item: Host.Item<Rarity>, q: Host.ItemFilters): boolean
		return (q.rarity == nil or item.rarity == q.rarity)
			and (q.minLevel == nil or (item.levelReq or 0) >= q.minLevel)
	end,
	settlement = settlement,
	search = book.search,
	npcTrade = wallet.npcTrade,
	feeBps = 500,
	joinRetrySec = 5,
	maxActiveListings = 5,
	maxCatalogUnitPrice = 100,
	maxSearchLimit = 10,
	maxSearchPrice = 100,
})
local CATALOG: Host.Catalog = {
	materials = { { id = "ore", label = "Ore", npcFloor = 1, npcCeiling = 4 } },
	maxQuantity = 10,
	maxUnitPrice = 100,
	visibleListings = 5,
	searchLimit = 10,
}

local function rig(permitted: boolean?)
	local account: { [number]: Wallets.State } = {
		[1] = assert(wallet.emptyState(1, 100, { ore = 5, blade = 1 })),
		[2] = assert(wallet.emptyState(2, 100, {})),
	}
	local m = Economy.market(account, 10)
	local service = assert(host.mount({
		book = assert(Settlement.bookLedger(book, m)),
		catalog = CATALOG,
		walletFor = m.walletFor,
		realmFor = Spec.always("north"),
		clock = m.clock,
		newOpId = m.newOpId,
		tradingAllowed = Spec.always(permitted ~= false),
	}))
	return service, account
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("market host", function()
		it("lists and buys configured item facts with the consumer's rarity type", function()
			local service, account = rig()
			expect({ service.listItem(1, "blade", 1, 5).ok, service.join(2).ok }):toEqual({ true, true })
			local page = service.searchItems(2, { rarity = "special" })
			expect({ page.ok, page.total, page.rows[1].rarity }):toEqual({ true, 1, "special" })
			expect({ service.buyItem(2, "blade", 1, 5).ok, account[2].goods.blade }):toEqual({ true, 1 })
			expect({ service.refresh(1).ok, account[1].coin }):toEqual({ true, 104 })
		end)
		it("admits material merchant trades independently from shared-book trading policy", function()
			local service, account = rig(false)
			expect({ service.list(1, "ore", 1, 5).ok, service.npcSell(1, "ore", 1).ok, account[1].coin }):toEqual({
				false,
				true,
				101,
			})
			expect({ service.npcBuy(1, "ore", 1).ok, account[1].coin }):toEqual({ true, 97 })
		end)
		it("rejects forged filters and detaches item projections from profile authority", function()
			local service, account = rig()
			local listable = service.listable(1)
			expect({ service.searchItems(1, { forged = true }).ok, #listable, listable[1].count }):toEqual({
				false,
				1,
				1,
			})
			expect({ service.searchItems(1, { page = -1 }).ok, account[1].goods.blade }):toEqual({ false, 1 })
		end)
		it("claims and projects material books across forgetting and readmission", function()
			local service = rig()
			expect({ service.list(1, "ore", 2, 5).ok, service.join(2).ok, service.buy(2, "ore", 2, 5).ok }):toEqual({
				true,
				true,
				true,
			})
			service.forget(2)
			expect({ service.join(2).ok, service.projection(2).materials[1].held }):toEqual({ true, 2 })
		end)
	end)
end
