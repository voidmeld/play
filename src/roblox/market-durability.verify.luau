--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Conservation = require("../core/market/conservation")
local Economy = require("../../tools/fixtures/economy")
local Goods = require("../core/market/goods")
local Host = require("./market")
local ProfileWallet = require("./market-profile-wallet")
local Scene = require("../../tools/fixtures/persistence/store")
local Settlement = require("./market-settlement")
local Spec = require("../../tools/fixtures/spec")
local Stacks = require("../core/inventory/stacks")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

type Rarity = "common" | "uncommon" | "rare"
type Bag = { [string]: number }
type Def = Host.Item<Rarity> & { bindRule: string?, stackable: boolean? }
type Items = { get: (string) -> Def? }
type Profile = {
	coin: number,
	inventory: Bag,
	equipment: { [string]: string },
	bank: unknown,
	boundItems: Bag,
	ledger: Wallets.Ledger,
}

local LIMIT, STACK, REALMS = 4, 99, { north = true, south = true }
local bookConfig, walletConfig = table.clone(Economy.book), table.clone(Economy.wallet)
bookConfig.listingTtlSec, bookConfig.maxListings, bookConfig.maxReceipts, bookConfig.operationRetentionSec =
	3600, 200, 400, 50000
bookConfig.actorWindowSec, bookConfig.maxReceiptsPerOwner, bookConfig.maxOperations, bookConfig.maxOperationsPerActor =
	5000, 100, 400, 100
bookConfig.maxListingsPerSeller, bookConfig.maxCount, bookConfig.maxPrice, bookConfig.maxTime, bookConfig.maxCoin, bookConfig.realms =
	LIMIT, 1000, 100000, 100000000, 100000000, REALMS
walletConfig.claimedWindow, walletConfig.healRetentionSec, walletConfig.maxPending = 100, 40000, 16
walletConfig.maxCount, walletConfig.maxCoin, walletConfig.maxTime, walletConfig.realms =
	1000, 100000000, 100000000, REALMS
local book, wallet = Books.book(bookConfig), Wallets.wallet(walletConfig)
local audit = Conservation.conservation({ projectBook = book.projectState, projectWallet = wallet.projectState })
local stacks = Stacks.stacks({ maxStack = STACK, baseCapacity = 6, permanentItems = {}, bagBonus = {} })
local CLASSES: { [string]: Goods.Class } = {
	warden = { id = "warden", displayName = "Warden", weaponFamilies = { "sword" }, armorCeiling = "cloth" },
	scholar = { id = "scholar", displayName = "Scholar", weaponFamilies = { "staff" }, armorCeiling = "cloth" },
}
local ORD, BK: { [string]: string } = { "weapon", "armor", "consumable", "recipe", "goods" }, {}
for _, k in ORD do
	BK[k] = "category." .. k
end
local goods = Goods.catalog({
	books = BK,
	order = ORD,
	slots = { hand = "weapon", head = "armor" },
	bindRules = { none = true, equip = true },
	boundSlots = { relic = true },
	recipePrefixes = { "plan_" },
	consumablePrefix = "tonic_",
	recipeCategory = "recipe",
	consumableCategory = "consumable",
	defaultCategory = "goods",
	armorRanks = { cloth = 1 },
	classOf = function(id: string): Goods.Class?
		return CLASSES[id]
	end,
	unboundCount = stacks.unboundCount,
})
local DEFS: { [string]: Def } = {
	blade = { id = "blade", name = "Blade", rarity = "common", slot = "hand", levelReq = 3, weaponFamily = "sword" },
	fine_blade = {
		id = "fine_blade",
		name = "Fine",
		rarity = "rare",
		slot = "hand",
		levelReq = 3,
		weaponFamily = "sword",
	},
	hood = { id = "hood", name = "Hood", rarity = "common", slot = "head", levelReq = 1, armorFamily = "cloth" },
	tonic_minor = { id = "tonic_minor", name = "Tonic", rarity = "common", stackable = true },
	plan_mace = { id = "plan_mace", name = "Mace", rarity = "uncommon" },
}
local ITEMS: Items = {
	get = function(id: string): Def?
		return DEFS[id]
	end,
}
local MATERIALS = { "ore", "timber", "flax" }
local CATALOG: Host.Catalog = {
	materials = {
		{ id = "ore", label = "Ore", npcFloor = 3, npcCeiling = 24 },
		{ id = "timber", label = "Timber", npcFloor = 2, npcCeiling = 16 },
		{ id = "flax", label = "Flax", npcFloor = 1, npcCeiling = 8 },
	},
	maxQuantity = 50,
	maxUnitPrice = 1000,
	visibleListings = 5,
	searchLimit = 10,
}

local function goodsOf(p: Profile, mats: { string }, items: Items): Bag
	local held: Bag = {}
	for id, n in p.inventory do
		local t = if table.find(mats, id) then n else goods.tradeableCount(items.get(id), p)
		if n >= 1 and t > 0 then
			held[id] = t
		end
	end
	return held
end
local function keyFor(r: string, id: string): string
	return r .. "/" .. id
end

local profileWallet = ProfileWallet.configure({
	wallet = wallet,
	items = ITEMS,
	goods = goodsOf,
	coin = function(p: Profile): number
		return p.coin
	end,
	inventory = function(p: Profile): Bag
		return p.inventory
	end,
	ledger = function(p: Profile): unknown
		return p.ledger
	end,
	withAccount = function(p: Profile, coin: number, inv: Bag, ledger: Wallets.Ledger): Profile
		local out = table.clone(p)
		out.coin, out.inventory, out.ledger = coin, inv, ledger
		return out
	end,
	capacity = Spec.always(6),
	entries = stacks.entries,
	fits = stacks.fits,
	unboundCount = stacks.unboundCount,
})
local settlement = Settlement.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = 40000 })
local host = Host.configure({
	items = ITEMS,
	goods = goods,
	matchesItem = function(d: Host.Item<Rarity>, q: Host.ItemFilters): boolean
		local f: Goods.ItemFacts = { id = d.id, slot = d.slot, levelReq = d.levelReq, rarity = d.rarity }
		f.weaponFamily, f.armorFamily, f.classReq = d.weaponFamily, d.armorFamily, d.classReq
		local fl: Goods.Filters = { slot = q.slot, minLevel = q.minLevel, maxLevel = q.maxLevel, rarity = q.rarity }
		fl.family, fl.classId = q.family, q.classId
		return goods.matches(f, fl)
	end,
	settlement = settlement,
	search = book.search,
	npcTrade = wallet.npcTrade,
	feeBps = 500,
	joinRetrySec = 30,
	maxActiveListings = LIMIT,
	maxCatalogUnitPrice = 1000,
	maxSearchLimit = 10,
	maxSearchPrice = 100000,
})

local function world(items: Items?)
	local now = 1000
	local function clock(): number
		return now
	end
	local fs = Spec.faultStore(nil, clock)
	local p: { [number]: Profile }, realms: { [number]: string }, denied: { [number]: boolean } = {}, {}, {}
	local minted: Conservation.Totals, nextOp = { coin = 0, goods = {} }, Spec.serial("op-")
	local function mount(): Host.Service<Rarity>
		local port = assert(Settlement.bookLedger(book, { store = fs.store, keyFor = keyFor, clock = clock }))
		return assert(host.mount({
			book = port,
			catalog = CATALOG,
			walletFor = function(u: number): Host.Wallet?
				if p[u] == nil then
					return nil
				end
				return (
					profileWallet.create({
						userId = u,
						materials = MATERIALS,
						readProfile = function(): Profile?
							return p[u]
						end,
						updateProfile = function(apply: (Profile) -> Profile)
							p[u] = apply(p[u])
						end,
						saveProfile = Spec.always(true),
						maxItemCount = STACK,
						maxInventoryEntries = 6,
						items = items,
					})
				)
			end,
			realmFor = function(u: number): string?
				return realms[u]
			end,
			clock = clock,
			newOpId = nextOp,
			tradingAllowed = function(u: number): boolean
				return denied[u] ~= true
			end,
			items = items,
		}))
	end
	local w = {
		f = fs.faults,
		p = p,
		denied = denied,
		m = mount(),
		adv = function(dt: number)
			now += dt
		end,
		add = function(u: number, coin: number, bag: Bag, realm: string?)
			local profile: Profile = {
				coin = coin,
				inventory = table.clone(bag),
				equipment = {},
				boundItems = {},
				ledger = wallet.emptyLedger(),
			}
			p[u], realms[u], minted.coin = profile, realm or "north", minted.coin + coin
			for id, n in bag do
				minted.goods[id] = (minted.goods[id] or 0) + n
			end
		end,
		balanced = function(): Conservation.Audit
			local account, states = {}, {}
			for u, profile in p do
				table.insert(account, assert(wallet.compose(u, profile.coin, profile.inventory, profile.ledger)))
			end
			for _, v in fs.values do
				table.insert(states, v)
			end
			return audit.audit(account, states, minted)
		end,
		restart = function() end,
	}
	function w.restart()
		for u, profile in p do
			p[u] = table.clone(profile)
		end
		table.clear(fs.faults)
		w.m = mount()
		for u in p do
			w.m.join(u)
		end
	end
	return w
end

local function setup(b11: Bag, c20: number?, b20: Bag?, c11: number?, items: Items?)
	local w = world(items)
	w.add(11, c11 or 0, b11)
	if c20 ~= nil then
		w.add(20, c20, b20 or {})
	end
	return w, w.m, w.p
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local equal = Spec.equal
	local is = Spec.is
	local function ok(...: { ok: boolean })
		for _, r in { ... } do
			expect(r.ok):toBe(true)
		end
	end
	local function refusals(want: string, ...: { reason: string? })
		for _, r in { ... } do
			expect(r.reason):toBe(want)
		end
	end
	describe("market durability: material books on live profiles", function()
		it("lists from the seller's bags, sells to a buyer and pays the seller net of the burned fee", function()
			local w, m, p = setup({ ore = 6 }, 200)
			ok(m.list(11, "ore", 4, 10), m.buy(20, "ore", 3, 10))
			equal({ p[11].inventory.ore, p[20].inventory.ore, p[20].coin }, { 2, 3, 170 })
			m.refresh(11)
			equal({ p[11].coin, w.balanced().ok }, { 28, true })
		end)
		it("holds a seller to the active listing cap across every book of the realm", function()
			local w, m = setup({ ore = 10, timber = 10, flax = 10 })
			for i = 1, LIMIT do
				ok(m.list(11, MATERIALS[i % 3 + 1], 1, 10 + i))
			end
			refusals("seller_listing_cap", m.list(11, "ore", 1, 5))
			local lid = m.projection(11).materials[1].own[1].listingId
			ok(m.cancel(11, "ore", lid), m.list(11, "ore", 1, 5), w.balanced())
		end)
		it("lets the second of two buyers find the book empty and keeps every coin and unit", function()
			local w, m, p = setup({ ore = 3 }, 100)
			w.add(21, 100, {})
			ok(m.list(11, "ore", 3, 10), m.buy(20, "ore", 3, 10))
			refusals("no_supply", m.buy(21, "ore", 3, 10))
			is(p[21].coin, 100)
			expect(p[21].inventory.ore):toBeNil()
			for _, u in { 11, 20, 21 } do
				m.refresh(u)
			end
			ok(w.balanced())
		end)
		it("keeps each realm's books separate", function()
			local w, m, p = setup({ ore = 6 })
			w.add(21, 200, {}, "south")
			ok(m.list(11, "ore", 4, 10), w.balanced())
			refusals("no_supply", m.buy(21, "ore", 1, 10))
			is(p[21].coin, 200)
		end)
		it("lists, sells and pays across server restarts with every coin and unit conserved", function()
			local w, _, p = setup({ ore = 6 }, 200)
			w.m.join(11)
			w.m.join(20)
			ok(w.m.list(11, "ore", 4, 10))
			w.restart()
			ok(w.balanced(), w.m.buy(20, "ore", 3, 10))
			w.restart()
			equal({ p[20].inventory.ore, p[20].coin }, { 3, 170 })
			w.m.refresh(11)
			w.restart()
			ok(w.m.buy(20, "ore", 1, 10), w.balanced())
			equal({ p[11].coin, p[20].inventory.ore }, { 28, 4 })
		end)
		it("heals a listing left pending by a lost reply when the seller next joins", function()
			local w, m, p = setup({ ore = 6 })
			m.join(11)
			table.insert(w.f, "commit_then_fail")
			equal({ m.list(11, "ore", 4, 10).pending, w.balanced().ok }, { true, true })
			m.forget(11)
			m.join(11)
			expect(next(p[11].ledger.pending)):toBeNil()
			equal({ p[11].inventory.ore, w.balanced().ok }, { 2, true })
		end)
		it("reconciles a lost listing reply on refresh without a reconnect", function()
			local w, m, p = setup({ ore = 6 }, 100)
			m.join(11)
			table.insert(w.f, "commit_then_fail")
			equal({ m.list(11, "ore", 4, 10).pending, m.refresh(11).ok }, { true, true })
			expect(next(p[11].ledger.pending)):toBeNil()
			ok(m.buy(20, "ore", 4, 10), m.refresh(11), m.refresh(11), w.balanced())
			is(p[11].coin, 38)
		end)
		it("refuses unknown materials, out-of-bounds amounts and players without a loaded profile", function()
			local _, m, p = setup({ ore = 6 })
			refusals("material_unknown", m.list(11, "gold_bar", 1, 10))
			refusals(
				"market_request_invalid",
				m.list(11, "ore", 0, 10),
				m.list(11, "ore", 1, 1001),
				m.buy(11, "ore", 51, 1)
			)
			refusals("market_unavailable", m.list(99, "ore", 1, 10))
			is(p[11].inventory.ore, 6)
		end)
		it("projects coin, holdings, the cheapest other listings and the player's own listings", function()
			local w, m = setup({ ore = 6 }, 50)
			w.add(12, 0, { ore = 6 })
			m.list(11, "ore", 2, 12)
			m.list(12, "ore", 3, 9)
			m.refresh(20)
			local v, s = m.projection(20), m.projection(11).materials[1]
			local ore = v.materials[1]
			equal(
				{ v.available, v.coin, ore.materialId, ore.listings[1].unitPrice, ore.listings[2].unitPrice },
				{ true, 50, "ore", 9, 12 }
			)
			equal({ #s.own, #s.listings, s.held }, { 1, 1, 4 })
		end)
	end)
	describe("market durability: platform policy, bag room and join recovery", function()
		it("refuses listing and buying when paid item trading is not allowed for the player", function()
			local w, m, p = setup({ ore = 6 }, 200)
			w.add(12, 0, { ore = 6 })
			m.list(11, "ore", 2, 10)
			w.denied[20], w.denied[12] = true, true
			refusals("trading_not_allowed", m.buy(20, "ore", 1, 10), m.list(12, "ore", 1, 10))
			equal({ p[20].coin, p[12].inventory.ore }, { 200, 6 })
		end)
		it("refuses a buy that could overflow the stack before holding any coin", function()
			local _, m, p = setup({ ore = 6 }, 200, { ore = STACK - 1 })
			m.list(11, "ore", 5, 10)
			refusals("inventory_full", m.buy(20, "ore", 2, 10))
			is(p[20].coin, 200)
			expect(next(p[20].ledger.pending)):toBeNil()
		end)
		it("refuses actions until join has healed, and retries join after its interval", function()
			local w, m, p = setup({ ore = 6 })
			m.join(11)
			table.insert(w.f, "fail_before")
			m.list(11, "ore", 2, 10)
			m.forget(11)
			table.insert(w.f, "fail_before")
			equal({ m.join(11).ok, m.list(11, "ore", 1, 10).reason }, { false, "market_settling" })
			w.adv(30)
			ok(m.join(11))
			is(p[11].inventory.ore, 6)
			ok(m.list(11, "ore", 1, 10))
		end)
	end)
	describe("market durability: merchant floor and ceiling", function()
		it("buys at the floor and sells at the ceiling in one durable write, without the trading policy", function()
			local w, m, p = setup({ ore = 5, blade = 1 }, nil, nil, 30)
			w.denied[11] = true
			equal(m.npcSell(11, "ore", 2), { ok = true, pending = false })
			equal({ p[11].coin, p[11].inventory.ore }, { 36, 3 })
			equal(m.npcBuy(11, "ore", 1), { ok = true, pending = false })
			local v = m.projection(11).materials[1]
			equal(
				{ p[11].coin, p[11].inventory.ore, p[11].inventory.blade, v.npcFloor, v.npcCeiling },
				{ 12, 4, 1, 3, 24 }
			)
			expect(next(p[11].ledger.pending)):toBeNil()
		end)
		it("refuses a merchant trade the bags or purse cannot cover and writes nothing", function()
			local w, m, p = setup({ ore = 1 }, nil, nil, 23)
			w.add(12, 500, { ore = STACK })
			refusals("goods_insufficient", m.npcSell(11, "ore", 2))
			refusals("coin_insufficient", m.npcBuy(11, "ore", 1))
			refusals("material_unknown", m.npcBuy(11, "unknown", 1), m.npcBuy(11, "category.consumable", 1))
			refusals("market_request_invalid", m.npcSell(11, "ore", 0), m.npcSell(11, "ore", CATALOG.maxQuantity + 1))
			refusals("inventory_full", m.npcBuy(12, "ore", 1))
			equal({ p[11].coin, p[11].inventory.ore, p[12].coin }, { 23, 1, 500 })
		end)
		it("refuses to mount a catalog whose ceiling does not exceed its floor", function()
			local cat = table.clone(CATALOG)
			cat.materials = { { id = "ore", label = "Ore", npcFloor = 5, npcCeiling = 5 } }
			local clk = Spec.always(0)
			local port =
				assert(Settlement.bookLedger(book, { store = Scene.new(clk).store, keyFor = keyFor, clock = clk }))
			local mounted, reason = host.mount({
				book = port,
				catalog = cat,
				walletFor = Spec.none,
				realmFor = Spec.none,
				clock = clk,
				newOpId = Spec.always("x"),
				tradingAllowed = Spec.always(true),
			})
			expect(mounted):toBeNil()
			is(reason, "catalog_invalid")
		end)
	end)
	describe("market durability: material search", function()
		local function seeded()
			local w, m = setup({ ore = 20, timber = 20 }, 50)
			m.list(11, "ore", 2, 12)
			w.adv(1)
			m.list(11, "timber", 3, 9)
			w.adv(1)
			m.list(11, "ore", 1, 9)
			m.refresh(20)
			return m
		end
		it("orders every material's listings by price, then time, across books", function()
			local m = seeded()
			local s = assert(m.projection(20).search)
			equal({ s.materialId, s.ceilingUnitPrice, #s.rows }, { "", 0, 3 })
			equal(
				{ s.rows[1].materialId, s.rows[2].materialId, s.rows[2].unitPrice, s.rows[3].unitPrice },
				{ "timber", "ore", 9, 12 }
			)
			equal({ s.rows[1].own, assert(m.projection(11).search).rows[1].own }, { false, true })
		end)
		it("filters by material and price ceiling per player and forgets the filter on leave", function()
			local m = seeded()
			ok(m.search(20, "ore", 10))
			local rows = assert(m.projection(20).search).rows
			equal(
				{ #rows, rows[1].materialId, rows[1].unitPrice, #assert(m.projection(11).search).rows },
				{ 1, "ore", 9, 3 }
			)
			refusals("market_request_invalid", m.search(20, "unknown", 0), m.search(20, "", CATALOG.maxUnitPrice + 1))
			m.forget(20)
			is(#assert(m.projection(20).search).rows, 3)
		end)
	end)
	describe("market durability: equipment, consumables and recipes", function()
		it("sells a rare item as exactly that item and pays the seller net of the fee", function()
			local w, m, p = setup({ fine_blade = 1, blade = 1 }, 500)
			ok(m.listItem(11, "fine_blade", 1, 200))
			expect(p[11].inventory.fine_blade):toBeNil()
			is(p[11].inventory.blade, 1)
			ok(m.buyItem(20, "fine_blade", 1, 200))
			equal({ p[20].inventory.fine_blade, p[20].coin }, { 1, 300 })
			expect(p[20].inventory.blade):toBeNil()
			m.refresh(11)
			equal({ p[11].coin, w.balanced().ok }, { 190, true })
		end)
		it("lets only one of two buyers take a single item and returns the other's hold", function()
			local w, m, p = setup({ blade = 1 }, 100)
			w.add(21, 100, {})
			ok(m.listItem(11, "blade", 1, 50), m.buyItem(20, "blade", 1, 50))
			refusals("no_supply", m.buyItem(21, "blade", 1, 50))
			equal({ p[21].coin, p[20].inventory.blade, w.balanced().ok }, { 100, 1, true })
			expect(p[21].inventory.blade):toBeNil()
		end)
		it("lets a cancel and a buy race with the item going to exactly one side", function()
			for _, cancelFirst in { true, false } do
				local w, m, p = setup({ blade = 1 }, 100)
				ok(m.listItem(11, "blade", 1, 50))
				local own = m.searchItems(11, { own = true }).rows[1]
				if cancelFirst then
					ok(m.cancel(11, own.bookId, own.listingId))
					refusals("no_supply", m.buyItem(20, "blade", 1, 50))
					equal({ p[11].inventory.blade, p[20].coin }, { 1, 100 })
				else
					ok(m.buyItem(20, "blade", 1, 50))
					refusals("listing_closed", m.cancel(11, own.bookId, own.listingId))
					is(p[20].inventory.blade, 1)
				end
				m.refresh(11)
				ok(w.balanced())
			end
		end)
		it("returns an unsold item once when its listing window passes", function()
			local w, m, p = setup({ tonic_minor = 5 })
			ok(m.listItem(11, "tonic_minor", 3, 10))
			is(p[11].inventory.tonic_minor, 2)
			w.adv(3601)
			m.refresh(11)
			is(p[11].inventory.tonic_minor, 5)
			m.refresh(11)
			equal(
				{ p[11].inventory.tonic_minor, #m.searchItems(11, { own = true }).rows, w.balanced().ok },
				{ 5, 0, true }
			)
		end)
		it("counts a pending listing toward the active listing cap", function()
			local w, m, p = setup({ hood = 10 })
			for i = 1, LIMIT - 1 do
				ok(m.listItem(11, "hood", 1, 10 + i))
			end
			table.insert(w.f, "commit_then_fail")
			local amb = m.listItem(11, "hood", 1, 5)
			equal({ amb.ok, amb.pending, p[11].inventory.hood }, { false, true, 10 - LIMIT })
			refusals("seller_listing_cap", m.listItem(11, "hood", 1, 4))
		end)
		it("refuses bound, unknown, worn and base-material items with readable reasons", function()
			local extra: { [string]: Def } = {
				sealed = { id = "sealed", name = "Sealed", rarity = "rare", slot = "head", bindRule = "account" },
				relic = { id = "relic", name = "Relic", rarity = "rare", slot = "relic" },
			}
			local _, m, p = setup({ blade = 1, sealed = 1, relic = 1, ore = 1 }, nil, nil, 0, {
				get = function(id: string): Def?
					return extra[id] or DEFS[id]
				end,
			})
			p[11].boundItems = { blade = 1 }
			refusals("item_bound", m.listItem(11, "sealed", 1, 10), m.listItem(11, "relic", 1, 10))
			refusals("item_unknown", m.listItem(11, "ghost", 1, 10))
			refusals("material_unknown", m.listItem(11, "ore", 1, 10))
			refusals("goods_insufficient", m.listItem(11, "blade", 1, 10))
			is(p[11].inventory.blade, 1)
		end)
		it("filters by slot, level, family, rarity, class, price and book and refuses forged filters", function()
			local _, m = setup({ blade = 3, hood = 3, tonic_minor = 3, plan_mace = 1 }, 0)
			ok(m.listItem(11, "blade", 1, 90), m.listItem(11, "hood", 1, 40))
			ok(m.listItem(11, "tonic_minor", 2, 8), m.listItem(11, "plan_mace", 1, 300))
			local function q(f: unknown, out: { string })
				local got = {}
				for _, row in m.searchItems(20, f).rows do
					table.insert(got, row.itemId)
				end
				equal(got, out)
			end
			is(#m.searchItems(20, {}).rows, 4)
			q({ slot = "hand" }, { "blade" })
			q({ slot = "head" }, { "hood" })
			q({ family = "sword" }, { "blade" })
			q({ ceilingUnitPrice = 50 }, { "tonic_minor", "hood" })
			q({ bookId = "category.consumable" }, { "tonic_minor" })
			q({ bookId = "category.recipe" }, { "plan_mace" })
			q({ minLevel = 99 }, {})
			q({ minLevel = 3, maxLevel = 3, slot = "hand" }, { "blade" })
			q({ rarity = "common", slot = "hand" }, { "blade" })
			q({ rarity = "rare", slot = "hand" }, {})
			q({ slot = "hand", classId = "warden" }, { "blade" })
			q({ slot = "hand", classId = "scholar" }, {})
			q({ classId = "nobody" }, {})
			is(m.searchItems(20, { slot = "hand" }).total, 1)
			local bad: { unknown } =
				{ { page = 0 }, { minLevel = "one" }, { slot = 5 }, { extra = true }, { bookId = "ore" } }
			for _, f in bad do
				is(m.searchItems(20, f).reason, "market_request_invalid")
			end
		end)
	end)
	describe("market durability: profile wallet writes", function()
		local function rig(maxItemCount: number?, maxEntries: number?)
			local p: Profile = {
				coin = 100,
				inventory = { ore = 6, blade = 1 },
				equipment = {},
				boundItems = {},
				ledger = wallet.emptyLedger(),
			}
			local s = { p = p, saves = 0, durable = true }
			local deps: ProfileWallet.Dependencies<Profile, Items> = {
				userId = 7,
				materials = { "ore" },
				readProfile = function(): Profile?
					return s.p
				end,
				updateProfile = function(apply: (Profile) -> Profile)
					s.p = apply(s.p)
				end,
				saveProfile = function(): boolean
					s.saves += 1
					return s.durable
				end,
				maxItemCount = maxItemCount or STACK,
				maxInventoryEntries = maxEntries or 6,
			}
			return assert(profileWallet.create(deps)), s, deps
		end
		it("does not save or report a write when the updater skips the transform", function()
			local port, s, deps = rig()
			local begun = wallet.beginBuy(port.read(), "skipped", "north", "ore", 30, 10)
			deps.updateProfile = function() end
			equal({ port.write(begun.state), s.saves, s.p.coin }, { false, 0, 100 })
		end)
		it("uses the final transform result when the profile updater retries", function()
			for _, acceptedLast in { false, true } do
				local port, s, deps = rig()
				local begun = wallet.beginConsign(port.read(), "retry", "north", "ore", 4, 10)
				local valid, emptied = s.p, table.clone(s.p)
				emptied.inventory = { blade = 1 }
				deps.updateProfile = function(apply: (Profile) -> Profile)
					apply(if acceptedLast then emptied else valid)
					s.p = apply(if acceptedLast then valid else emptied)
				end
				equal(
					{ port.write(begun.state), s.saves, s.p.ledger.pending.retry ~= nil },
					{ acceptedLast, if acceptedLast then 1 else 0, acceptedLast }
				)
			end
		end)
		it("applies only its own delta, so a reward granted between the read and the write survives", function()
			local port, s = rig()
			local begun = wallet.beginBuy(port.read(), "op1", "north", "ore", 30, 10)
			s.p = table.clone(s.p)
			s.p.coin += 50
			equal({ port.write(begun.state), s.p.coin, s.p.ledger.pending.op1.hold }, { true, 120, 30 })
		end)
		it("refuses a write that would go negative, overflow a stack or add past the inventory cap", function()
			local port, s = rig()
			local begun = wallet.beginConsign(port.read(), "op1", "north", "ore", 6, 10)
			s.p = table.clone(s.p)
			s.p.inventory = { blade = 1 }
			is(port.write(begun.state), false)
			expect(s.p.ledger.pending.op1):toBeNil()
			local r =
				{ receiptId = "r1", ownerId = 7, kind = "return", opId = "l1", coin = 0, goods = 2, issuedAtSec = 10 }
			local full, fullS = rig(7)
			equal({ full.write(wallet.claim(full.read(), r, "ore").state), fullS.p.inventory.ore }, { false, 6 })
			local crowd, crowdS = rig(nil, 1)
			crowdS.p.inventory = { blade = 1 }
			is(crowd.write(wallet.claim(crowd.read(), r, "ore").state), false)
			expect(crowdS.p.inventory.ore):toBeNil()
		end)
		it("reports a write not durable when the session save fails and refuses a write with no paired read", function()
			local port, s = rig()
			s.durable = false
			local begun = wallet.beginConsign(port.read(), "op1", "north", "ore", 1, 10)
			equal({ port.write(begun.state), port.write(begun.state), s.saves }, { false, false, 1 })
		end)
		it("counts stack headroom and refuses a new material when every slot is taken", function()
			is((rig(10)).room("ore"), 4)
			local crowd, crowdS = rig(nil, 2)
			crowdS.p.inventory = { blade = 1, hood = 1 }
			is(crowd.room("ore"), 0)
			crowdS.p.inventory = { blade = 1, ore = 1 }
			is(crowd.room("ore"), STACK - 1)
		end)
		it("rechecks binding when items become bound after the paired read", function()
			local port, s = rig()
			local begun = wallet.beginConsign(port.read(), "bound-race", "north", "ore", 6, 10)
			s.p.boundItems = { ore = 1 }
			equal({ port.write(begun.state), s.p.inventory.ore }, { false, 6 })
			expect(s.p.ledger.pending["bound-race"]):toBeNil()
		end)
	end)
end
