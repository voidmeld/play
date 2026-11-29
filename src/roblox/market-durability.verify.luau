--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Conservation = require("../core/market/conservation")
local Goods = require("../core/market/goods")
local Host = require("./market")
local ProfileWallet = require("./market-profile-wallet")
local Records = require("./social-records")
local Result = require("../kernel/result")
local Scene = require("../../tools/fixtures/persistence/store")
local Settlement = require("./market-settlement")
local Stacks = require("../core/inventory/stacks")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

type Rarity = "common" | "uncommon" | "rare"
type Inventory = { [string]: number }
type Def = {
	id: string,
	name: string,
	rarity: Rarity,
	slot: string?,
	levelReq: number?,
	weaponFamily: string?,
	armorFamily: string?,
	classReq: { string }?,
	bindRule: string?,
	stackable: boolean?,
	sellValue: number?,
}
type Items = { get: (string) -> Def? }
type Profile = {
	coin: number,
	inventory: Inventory,
	equipment: { [string]: string },
	bank: unknown,
	boundItems: Inventory,
	ledger: Wallets.Ledger,
}

local LIMIT = 4
local STACK = 99
local book = Books.book({
	listingTtlSec = 3600,
	minFeeBps = 0,
	maxFeeBps = 1000,
	defaultFeeBps = 500,
	maxListings = 200,
	maxReceipts = 400,
	operationRetentionSec = 50000,
	actorWindowSec = 5000,
	maxReceiptsPerOwner = 100,
	maxOperations = 400,
	maxOperationsPerActor = 100,
	maxListingsPerSeller = LIMIT,
	maxCount = 1000,
	maxPrice = 100000,
	maxId = 64,
	maxTime = 100000000,
	maxCoin = 100000000,
	categoryPrefix = "category.",
	maxSearch = 10,
	realms = { north = true, south = true },
})
local wallet = Wallets.wallet({
	claimedWindow = 100,
	healRetentionSec = 40000,
	maxPending = 16,
	maxId = 64,
	maxCount = 1000,
	maxCoin = 100000000,
	maxTime = 100000000,
	realms = { north = true, south = true },
})
local audit = Conservation.conservation({ projectBook = book.projectState, projectWallet = wallet.projectState })
local stacks = Stacks.stacks({ maxStack = STACK, baseCapacity = 6, permanentItems = {}, bagBonus = {} })
local CLASSES: { [string]: Goods.Class } = {
	warden = { id = "warden", displayName = "Warden", weaponFamilies = { "sword" }, armorCeiling = "cloth" },
	scholar = { id = "scholar", displayName = "Scholar", weaponFamilies = { "staff" }, armorCeiling = "cloth" },
}
local goods = Goods.catalog({
	books = {
		weapon = "category.weapon",
		armor = "category.armor",
		consumable = "category.consumable",
		recipe = "category.recipe",
		goods = "category.goods",
	},
	order = { "weapon", "armor", "consumable", "recipe", "goods" },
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
	blade = {
		id = "blade",
		name = "Iron Blade",
		rarity = "common",
		slot = "hand",
		levelReq = 3,
		weaponFamily = "sword",
	},
	fine_blade = {
		id = "fine_blade",
		name = "Fine Iron Blade",
		rarity = "rare",
		slot = "hand",
		levelReq = 3,
		weaponFamily = "sword",
	},
	hood = { id = "hood", name = "Linen Hood", rarity = "common", slot = "head", levelReq = 1, armorFamily = "cloth" },
	tonic_minor = { id = "tonic_minor", name = "Minor Tonic", rarity = "common", stackable = true },
	plan_mace = { id = "plan_mace", name = "Mace Plan", rarity = "uncommon" },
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

local function goodsOf(profile: Profile, materials: { string }, items: Items): Inventory
	local held: Inventory = {}
	for _, id in materials do
		local count = profile.inventory[id]
		if count ~= nil and count >= 1 then
			held[id] = count
		end
	end
	for id, count in profile.inventory do
		if held[id] == nil and count >= 1 then
			local tradeable = goods.tradeableCount(items.get(id), profile)
			if tradeable > 0 then
				held[id] = tradeable
			end
		end
	end
	return held
end

local profileWallet = ProfileWallet.configure({
	wallet = wallet,
	items = ITEMS,
	goods = goodsOf,
	coin = function(profile: Profile): number
		return profile.coin
	end,
	inventory = function(profile: Profile): Inventory
		return profile.inventory
	end,
	ledger = function(profile: Profile): unknown
		return profile.ledger
	end,
	withAccount = function(profile: Profile, coin: number, inventory: Inventory, ledger: Wallets.Ledger): Profile
		local updated = table.clone(profile)
		updated.coin, updated.inventory, updated.ledger = coin, inventory, ledger
		return updated
	end,
	capacity = function(_profile: Profile): number
		return 6
	end,
	entries = stacks.entries,
	fits = stacks.fits,
	unboundCount = stacks.unboundCount,
})
local settlement = Settlement.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = 40000 })
local host = Host.configure({
	items = ITEMS,
	goods = goods,
	matchesItem = function(def: Host.Item<Rarity>, query: Host.ItemFilters): boolean
		return goods.matches({
			id = def.id,
			slot = def.slot,
			levelReq = def.levelReq,
			rarity = def.rarity,
			weaponFamily = def.weaponFamily,
			armorFamily = def.armorFamily,
			classReq = def.classReq,
		}, {
			slot = query.slot,
			minLevel = query.minLevel,
			maxLevel = query.maxLevel,
			rarity = query.rarity,
			family = query.family,
			classId = query.classId,
		})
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

type Base = {
	values: { [string]: unknown },
	faults: { string },
	profiles: { [number]: Profile },
	realms: { [number]: string },
	denied: { [number]: boolean },
	clock: number,
	sequence: number,
	minted: Conservation.Totals,
	items: Items?,
	market: Host.Service<Rarity>?,
}
type World = Base

local function market(w: World): Host.Service<Rarity>
	return assert(w.market)
end

local function storeFor(w: Base): Records.Store
	local scene = Scene.new(function(): number
		return w.clock
	end, nil, w.values)
	return {
		read = scene.store.read,
		update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
			local fault = table.remove(w.faults, 1)
			if fault == "fail_before" then
				return Result.fail("store_unavailable")
			end
			local written = scene.store.update(key, transform)
			if written.ok and fault == "commit_then_fail" then
				return Result.fail("reply_lost")
			end
			return written
		end,
	}
end

local function mount(w: Base): Host.Service<Rarity>
	local port = assert(Settlement.bookLedger(book, {
		store = storeFor(w),
		keyFor = function(realm: string, id: string): string
			return realm .. "/" .. id
		end,
		clock = function(): number
			return w.clock
		end,
	}))
	return assert(host.mount({
		book = port,
		catalog = CATALOG,
		walletFor = function(userId: number): Host.Wallet?
			if w.profiles[userId] == nil then
				return nil
			end
			local port = profileWallet.create({
				userId = userId,
				materials = MATERIALS,
				readProfile = function(): Profile?
					return w.profiles[userId]
				end,
				updateProfile = function(apply: (Profile) -> Profile)
					w.profiles[userId] = apply(w.profiles[userId])
				end,
				saveProfile = function(): boolean
					return true
				end,
				maxItemCount = STACK,
				maxInventoryEntries = 6,
				items = w.items,
			})
			return port
		end,
		realmFor = function(userId: number): string?
			return w.realms[userId]
		end,
		clock = function(): number
			return w.clock
		end,
		newOpId = function(): string
			w.sequence += 1
			return "op-" .. w.sequence
		end,
		tradingAllowed = function(userId: number): boolean
			return w.denied[userId] ~= true
		end,
		items = w.items,
	}))
end

local function world(items: Items?): World
	local w: World = {
		values = {},
		faults = {},
		profiles = {},
		realms = {},
		denied = {},
		clock = 1000,
		sequence = 0,
		minted = { coin = 0, goods = {} },
		items = items,
		market = nil,
	}
	w.market = mount(w)
	return w
end

local function add(w: World, userId: number, realm: string, coin: number, bag: Inventory)
	w.profiles[userId] = {
		coin = coin,
		inventory = table.clone(bag),
		equipment = {},
		bank = nil,
		boundItems = {},
		ledger = wallet.emptyLedger(),
	}
	w.realms[userId] = realm
	w.minted.coin += coin
	for id, count in bag do
		w.minted.goods[id] = (w.minted.goods[id] or 0) + count
	end
end

local function restart(w: World)
	for userId, profile in w.profiles do
		w.profiles[userId] = table.clone(profile)
	end
	w.faults = {}
	w.market = mount(w)
	for userId in w.profiles do
		market(w).join(userId)
	end
end

local function balanced(w: World): Conservation.Audit
	local accounts = {}
	for userId, profile in w.profiles do
		table.insert(accounts, assert(wallet.compose(userId, profile.coin, profile.inventory, profile.ledger)))
	end
	local states = {}
	for _, value in w.values do
		table.insert(states, value)
	end
	return audit.audit(accounts, states, w.minted)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("market durability: material books on live profiles", function()
		it("lists from the seller's bags, sells to a buyer and pays the seller net of the burned fee", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			add(w, 20, "north", 200, {})
			expect(market(w).list(11, "ore", 4, 10).ok):toBe(true)
			expect(w.profiles[11].inventory.ore):toBe(2)
			expect(market(w).buy(20, "ore", 3, 10).ok):toBe(true)
			expect(w.profiles[20].inventory.ore):toBe(3)
			expect(w.profiles[20].coin):toBe(170)
			market(w).refresh(11)
			expect(w.profiles[11].coin):toBe(28)
			expect(balanced(w).ok):toBe(true)
		end)

		it("holds a seller to the active listing cap across every book of the realm", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 10, timber = 10, flax = 10 })
			for index = 1, LIMIT do
				expect(market(w).list(11, MATERIALS[index % 3 + 1], 1, 10 + index).ok):toBe(true)
			end
			local over = market(w).list(11, "ore", 1, 5)
			expect(over.reason):toBe("seller_listing_cap")
			local own = market(w).projection(11).materials[1].own[1]
			expect(market(w).cancel(11, "ore", own.listingId).ok):toBe(true)
			expect(market(w).list(11, "ore", 1, 5).ok):toBe(true)
			expect(balanced(w).ok):toBe(true)
		end)

		it("lets the second of two buyers find the book empty and keeps every coin and unit", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 3 })
			add(w, 20, "north", 100, {})
			add(w, 21, "north", 100, {})
			expect(market(w).list(11, "ore", 3, 10).ok):toBe(true)
			expect(market(w).buy(20, "ore", 3, 10).ok):toBe(true)
			local late = market(w).buy(21, "ore", 3, 10)
			expect(late.reason):toBe("no_supply")
			expect(w.profiles[21].coin):toBe(100)
			expect(w.profiles[21].inventory.ore):toBeNil()
			for _, userId in { 11, 20, 21 } do
				market(w).refresh(userId)
			end
			expect(balanced(w).ok):toBe(true)
		end)

		it("keeps each realm's books separate", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			add(w, 21, "south", 200, {})
			expect(market(w).list(11, "ore", 4, 10).ok):toBe(true)
			expect(market(w).buy(21, "ore", 1, 10).reason):toBe("no_supply")
			expect(w.profiles[21].coin):toBe(200)
			expect(balanced(w).ok):toBe(true)
		end)

		it("lists, sells and pays across server restarts with every coin and unit conserved", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			add(w, 20, "north", 200, {})
			market(w).join(11)
			market(w).join(20)
			expect(market(w).list(11, "ore", 4, 10).ok):toBe(true)
			restart(w)
			expect(balanced(w).ok):toBe(true)
			expect(market(w).buy(20, "ore", 3, 10).ok):toBe(true)
			restart(w)
			expect(w.profiles[20].inventory.ore):toBe(3)
			expect(w.profiles[20].coin):toBe(170)
			market(w).refresh(11)
			restart(w)
			expect(w.profiles[11].coin):toBe(28)
			expect(market(w).buy(20, "ore", 1, 10).ok):toBe(true)
			expect(w.profiles[20].inventory.ore):toBe(4)
			expect(balanced(w).ok):toBe(true)
		end)

		it("heals a listing left pending by a lost reply when the seller next joins", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			market(w).join(11)
			table.insert(w.faults, "commit_then_fail")
			expect(market(w).list(11, "ore", 4, 10).pending):toBe(true)
			expect(balanced(w).ok):toBe(true)
			market(w).forget(11)
			market(w).join(11)
			expect(next(w.profiles[11].ledger.pending)):toBeNil()
			expect(w.profiles[11].inventory.ore):toBe(2)
			expect(balanced(w).ok):toBe(true)
		end)

		it("reconciles a lost listing reply on refresh without a reconnect", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			add(w, 20, "north", 100, {})
			market(w).join(11)
			table.insert(w.faults, "commit_then_fail")
			expect(market(w).list(11, "ore", 4, 10).pending):toBe(true)
			expect(market(w).refresh(11).ok):toBe(true)
			expect(next(w.profiles[11].ledger.pending)):toBeNil()
			expect(market(w).buy(20, "ore", 4, 10).ok):toBe(true)
			expect(market(w).refresh(11).ok):toBe(true)
			expect(w.profiles[11].coin):toBe(38)
			expect(market(w).refresh(11).ok):toBe(true)
			expect(w.profiles[11].coin):toBe(38)
			expect(balanced(w).ok):toBe(true)
		end)

		it("refuses unknown materials, out-of-bounds amounts and players without a loaded profile", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			expect(market(w).list(11, "gold_bar", 1, 10).reason):toBe("material_unknown")
			expect(market(w).list(11, "ore", 0, 10).reason):toBe("market_request_invalid")
			expect(market(w).list(11, "ore", 1, CATALOG.maxUnitPrice + 1).reason):toBe("market_request_invalid")
			expect(market(w).buy(11, "ore", CATALOG.maxQuantity + 1, 1).reason):toBe("market_request_invalid")
			expect(market(w).list(99, "ore", 1, 10).reason):toBe("market_unavailable")
			expect(w.profiles[11].inventory.ore):toBe(6)
		end)

		it("projects coin, holdings, the cheapest other listings and the player's own listings", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			add(w, 12, "north", 0, { ore = 6 })
			add(w, 20, "north", 50, {})
			market(w).list(11, "ore", 2, 12)
			market(w).list(12, "ore", 3, 9)
			market(w).refresh(20)
			local view = market(w).projection(20)
			expect(view.available):toBe(true)
			expect(view.coin):toBe(50)
			local ore = view.materials[1]
			expect(ore.materialId):toBe("ore")
			expect(ore.listings[1].unitPrice):toBe(9)
			expect(ore.listings[2].unitPrice):toBe(12)
			local seller = market(w).projection(11).materials[1]
			expect(#seller.own):toBe(1)
			expect(#seller.listings):toBe(1)
			expect(seller.held):toBe(4)
		end)
	end)

	describe("market durability: platform policy, bag room and join recovery", function()
		it("refuses listing and buying when paid item trading is not allowed for the player", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			add(w, 12, "north", 0, { ore = 6 })
			add(w, 20, "north", 200, {})
			market(w).list(11, "ore", 2, 10)
			w.denied[20], w.denied[12] = true, true
			expect(market(w).buy(20, "ore", 1, 10).reason):toBe("trading_not_allowed")
			expect(market(w).list(12, "ore", 1, 10).reason):toBe("trading_not_allowed")
			expect(w.profiles[20].coin):toBe(200)
			expect(w.profiles[12].inventory.ore):toBe(6)
		end)

		it("refuses a buy that could overflow the stack before holding any coin", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			add(w, 20, "north", 200, { ore = STACK - 1 })
			market(w).list(11, "ore", 5, 10)
			expect(market(w).buy(20, "ore", 2, 10).reason):toBe("inventory_full")
			expect(w.profiles[20].coin):toBe(200)
			expect(next(w.profiles[20].ledger.pending)):toBeNil()
		end)

		it("refuses actions until join has healed, and retries join after its interval", function()
			local w = world()
			add(w, 11, "north", 0, { ore = 6 })
			market(w).join(11)
			table.insert(w.faults, "fail_before")
			market(w).list(11, "ore", 2, 10)
			market(w).forget(11)
			table.insert(w.faults, "fail_before")
			expect(market(w).join(11).ok):toBe(false)
			expect(market(w).list(11, "ore", 1, 10).reason):toBe("market_settling")
			w.clock += 30
			expect(market(w).join(11).ok):toBe(true)
			expect(w.profiles[11].inventory.ore):toBe(6)
			expect(market(w).list(11, "ore", 1, 10).ok):toBe(true)
		end)
	end)

	describe("market durability: merchant floor and ceiling", function()
		it("buys at the floor and sells at the ceiling in one durable write, without the trading policy", function()
			local w = world()
			add(w, 11, "north", 30, { ore = 5, blade = 1 })
			w.denied[11] = true
			expect(market(w).npcSell(11, "ore", 2)):toEqual({ ok = true, pending = false })
			expect(w.profiles[11].coin):toBe(36)
			expect(w.profiles[11].inventory.ore):toBe(3)
			expect(market(w).npcBuy(11, "ore", 1)):toEqual({ ok = true, pending = false })
			expect(w.profiles[11].coin):toBe(12)
			expect(w.profiles[11].inventory.ore):toBe(4)
			expect(w.profiles[11].inventory.blade):toBe(1)
			expect(next(w.profiles[11].ledger.pending)):toBeNil()
			local view = market(w).projection(11).materials[1]
			expect(view.npcFloor):toBe(3)
			expect(view.npcCeiling):toBe(24)
		end)

		it("refuses a merchant trade the bags or purse cannot cover and writes nothing", function()
			local w = world()
			add(w, 11, "north", 23, { ore = 1 })
			add(w, 12, "north", 500, { ore = STACK })
			expect(market(w).npcSell(11, "ore", 2).reason):toBe("goods_insufficient")
			expect(market(w).npcBuy(11, "ore", 1).reason):toBe("coin_insufficient")
			expect(market(w).npcBuy(11, "unknown", 1).reason):toBe("material_unknown")
			expect(market(w).npcBuy(11, "category.consumable", 1).reason):toBe("material_unknown")
			expect(market(w).npcSell(11, "ore", 0).reason):toBe("market_request_invalid")
			expect(market(w).npcSell(11, "ore", CATALOG.maxQuantity + 1).reason):toBe("market_request_invalid")
			expect(market(w).npcBuy(12, "ore", 1).reason):toBe("inventory_full")
			expect(w.profiles[11].coin):toBe(23)
			expect(w.profiles[11].inventory.ore):toBe(1)
			expect(w.profiles[12].coin):toBe(500)
		end)

		it("refuses to mount a catalog whose ceiling does not exceed its floor", function()
			local catalog = table.clone(CATALOG)
			catalog.materials = { { id = "ore", label = "Ore", npcFloor = 5, npcCeiling = 5 } }
			local mounted, reason = host.mount({
				book = assert(Settlement.bookLedger(book, {
					store = Scene.new(function(): number
						return 0
					end).store,
					keyFor = function(realm: string, id: string): string
						return realm .. id
					end,
					clock = function(): number
						return 0
					end,
				})),
				catalog = catalog,
				walletFor = function(_userId: number): Host.Wallet?
					return nil
				end,
				realmFor = function(_userId: number): string?
					return nil
				end,
				clock = function(): number
					return 0
				end,
				newOpId = function(): string
					return "x"
				end,
				tradingAllowed = function(_userId: number): boolean
					return true
				end,
			})
			expect(mounted):toBeNil()
			expect(reason):toBe("catalog_invalid")
		end)
	end)

	describe("market durability: material search", function()
		local function seeded(): World
			local w = world()
			add(w, 11, "north", 0, { ore = 20, timber = 20 })
			add(w, 20, "north", 50, {})
			market(w).list(11, "ore", 2, 12)
			w.clock += 1
			market(w).list(11, "timber", 3, 9)
			w.clock += 1
			market(w).list(11, "ore", 1, 9)
			market(w).refresh(20)
			return w
		end

		it("orders every material's listings by price, then time, across books", function()
			local w = seeded()
			local search = assert(market(w).projection(20).search)
			expect(search.materialId):toBe("")
			expect(search.ceilingUnitPrice):toBe(0)
			expect(#search.rows):toBe(3)
			expect(search.rows[1].materialId):toBe("timber")
			expect(search.rows[2].materialId):toBe("ore")
			expect(search.rows[2].unitPrice):toBe(9)
			expect(search.rows[3].unitPrice):toBe(12)
			expect(search.rows[1].own):toBe(false)
			expect(assert(market(w).projection(11).search).rows[1].own):toBe(true)
		end)

		it("filters by material and price ceiling per player and forgets the filter on leave", function()
			local w = seeded()
			expect(market(w).search(20, "ore", 10).ok):toBe(true)
			local rows = assert(market(w).projection(20).search).rows
			expect(#rows):toBe(1)
			expect(rows[1].materialId):toBe("ore")
			expect(rows[1].unitPrice):toBe(9)
			expect(#assert(market(w).projection(11).search).rows):toBe(3)
			expect(market(w).search(20, "unknown", 0).reason):toBe("market_request_invalid")
			expect(market(w).search(20, "", CATALOG.maxUnitPrice + 1).reason):toBe("market_request_invalid")
			market(w).forget(20)
			expect(#assert(market(w).projection(20).search).rows):toBe(3)
		end)
	end)

	describe("market durability: equipment, consumables and recipes", function()
		it("sells a rare item as exactly that item and pays the seller net of the fee", function()
			local w = world()
			add(w, 11, "north", 0, { fine_blade = 1, blade = 1 })
			add(w, 20, "north", 500, {})
			expect(market(w).listItem(11, "fine_blade", 1, 200).ok):toBe(true)
			expect(w.profiles[11].inventory.fine_blade):toBeNil()
			expect(w.profiles[11].inventory.blade):toBe(1)
			expect(market(w).buyItem(20, "fine_blade", 1, 200).ok):toBe(true)
			expect(w.profiles[20].inventory.fine_blade):toBe(1)
			expect(w.profiles[20].inventory.blade):toBeNil()
			expect(w.profiles[20].coin):toBe(300)
			market(w).refresh(11)
			expect(w.profiles[11].coin):toBe(190)
			expect(balanced(w).ok):toBe(true)
		end)

		it("lets only one of two buyers take a single item and returns the other's hold", function()
			local w = world()
			add(w, 11, "north", 0, { blade = 1 })
			add(w, 20, "north", 100, {})
			add(w, 21, "north", 100, {})
			expect(market(w).listItem(11, "blade", 1, 50).ok):toBe(true)
			expect(market(w).buyItem(20, "blade", 1, 50).ok):toBe(true)
			expect(market(w).buyItem(21, "blade", 1, 50).reason):toBe("no_supply")
			expect(w.profiles[21].coin):toBe(100)
			expect(w.profiles[21].inventory.blade):toBeNil()
			expect(w.profiles[20].inventory.blade):toBe(1)
			expect(balanced(w).ok):toBe(true)
		end)

		it("lets a cancel and a buy race with the item going to exactly one side", function()
			for _, cancelFirst in { true, false } do
				local w = world()
				add(w, 11, "north", 0, { blade = 1 })
				add(w, 20, "north", 100, {})
				expect(market(w).listItem(11, "blade", 1, 50).ok):toBe(true)
				local own = market(w).searchItems(11, { own = true }).rows[1]
				local function cancel()
					return market(w).cancel(11, own.bookId, own.listingId)
				end
				local function buy()
					return market(w).buyItem(20, "blade", 1, 50)
				end
				if cancelFirst then
					expect(cancel().ok):toBe(true)
					expect(buy().reason):toBe("no_supply")
					expect(w.profiles[11].inventory.blade):toBe(1)
					expect(w.profiles[20].coin):toBe(100)
				else
					expect(buy().ok):toBe(true)
					expect(cancel().reason):toBe("listing_closed")
					expect(w.profiles[20].inventory.blade):toBe(1)
				end
				market(w).refresh(11)
				expect(balanced(w).ok):toBe(true)
			end
		end)

		it("returns an unsold item once when its listing window passes", function()
			local w = world()
			add(w, 11, "north", 0, { tonic_minor = 5 })
			expect(market(w).listItem(11, "tonic_minor", 3, 10).ok):toBe(true)
			expect(w.profiles[11].inventory.tonic_minor):toBe(2)
			w.clock += 3601
			market(w).refresh(11)
			expect(w.profiles[11].inventory.tonic_minor):toBe(5)
			market(w).refresh(11)
			expect(w.profiles[11].inventory.tonic_minor):toBe(5)
			expect(#market(w).searchItems(11, { own = true }).rows):toBe(0)
			expect(balanced(w).ok):toBe(true)
		end)

		it("counts a pending listing toward the active listing cap", function()
			local w = world()
			add(w, 11, "north", 0, { hood = 10 })
			for index = 1, LIMIT - 1 do
				expect(market(w).listItem(11, "hood", 1, 10 + index).ok):toBe(true)
			end
			table.insert(w.faults, "commit_then_fail")
			local ambiguous = market(w).listItem(11, "hood", 1, 5)
			expect(ambiguous.ok):toBe(false)
			expect(ambiguous.pending):toBe(true)
			expect(market(w).listItem(11, "hood", 1, 4).reason):toBe("seller_listing_cap")
			expect(w.profiles[11].inventory.hood):toBe(10 - LIMIT)
		end)

		it("refuses bound, unknown, worn and base-material items with readable reasons", function()
			local defs: { [string]: Def } = {
				sealed = { id = "sealed", name = "Sealed", rarity = "rare", slot = "head", bindRule = "account" },
				relic = { id = "relic", name = "Relic", rarity = "rare", slot = "relic" },
			}
			local w = world({
				get = function(id: string): Def?
					return defs[id] or DEFS[id]
				end,
			})
			add(w, 11, "north", 0, { blade = 1, sealed = 1, relic = 1, ore = 1 })
			w.profiles[11].boundItems = { blade = 1 }
			expect(market(w).listItem(11, "sealed", 1, 10).reason):toBe("item_bound")
			expect(market(w).listItem(11, "relic", 1, 10).reason):toBe("item_bound")
			expect(market(w).listItem(11, "ghost", 1, 10).reason):toBe("item_unknown")
			expect(market(w).listItem(11, "ore", 1, 10).reason):toBe("material_unknown")
			expect(market(w).listItem(11, "blade", 1, 10).reason):toBe("goods_insufficient")
			expect(w.profiles[11].inventory.blade):toBe(1)
		end)

		it("filters by slot, level, family, rarity, class, price and book and refuses forged filters", function()
			local w = world()
			add(w, 11, "north", 0, { blade = 3, hood = 3, tonic_minor = 3, plan_mace = 1 })
			add(w, 20, "north", 0, {})
			expect(market(w).listItem(11, "blade", 1, 90).ok):toBe(true)
			expect(market(w).listItem(11, "hood", 1, 40).ok):toBe(true)
			expect(market(w).listItem(11, "tonic_minor", 2, 8).ok):toBe(true)
			expect(market(w).listItem(11, "plan_mace", 1, 300).ok):toBe(true)
			local function names(filters: unknown): { string }
				local out = {}
				for _, row in market(w).searchItems(20, filters).rows do
					table.insert(out, row.itemId)
				end
				return out
			end
			expect(#names({})):toBe(4)
			expect(names({ slot = "hand" })):toEqual({ "blade" })
			expect(names({ slot = "head" })):toEqual({ "hood" })
			expect(names({ family = "sword" })):toEqual({ "blade" })
			expect(names({ ceilingUnitPrice = 50 })):toEqual({ "tonic_minor", "hood" })
			expect(names({ bookId = "category.consumable" })):toEqual({ "tonic_minor" })
			expect(names({ bookId = "category.recipe" })):toEqual({ "plan_mace" })
			expect(names({ minLevel = 99 })):toEqual({})
			expect(names({ minLevel = 3, maxLevel = 3, slot = "hand" })):toEqual({ "blade" })
			expect(names({ rarity = "common", slot = "hand" })):toEqual({ "blade" })
			expect(names({ rarity = "rare", slot = "hand" })):toEqual({})
			expect(names({ slot = "hand", classId = "warden" })):toEqual({ "blade" })
			expect(names({ slot = "hand", classId = "scholar" })):toEqual({})
			expect(names({ classId = "nobody" })):toEqual({})
			expect(market(w).searchItems(20, { slot = "hand" }).total):toBe(1)
			expect(market(w).searchItems(20, { page = 0 }).reason):toBe("market_request_invalid")
			expect(market(w).searchItems(20, { minLevel = "one" }).reason):toBe("market_request_invalid")
			expect(market(w).searchItems(20, { slot = 5 }).reason):toBe("market_request_invalid")
			expect(market(w).searchItems(20, { extra = true }).reason):toBe("market_request_invalid")
			expect(market(w).searchItems(20, { bookId = "ore" }).reason):toBe("market_request_invalid")
		end)
	end)

	describe("market durability: profile wallet writes", function()
		local function rig(maxItemCount: number?, maxEntries: number?)
			local profile: Profile = {
				coin = 100,
				inventory = { ore = 6, blade = 1 },
				equipment = {},
				bank = nil,
				boundItems = {},
				ledger = wallet.emptyLedger(),
			}
			local scene = { profile = profile, saves = 0, durable = true }
			local deps: ProfileWallet.Dependencies<Profile, Items> = {
				userId = 7,
				materials = { "ore" },
				readProfile = function(): Profile?
					return scene.profile
				end,
				updateProfile = function(apply: (Profile) -> Profile)
					scene.profile = apply(scene.profile)
				end,
				saveProfile = function(): boolean
					scene.saves += 1
					return scene.durable
				end,
				maxItemCount = maxItemCount or STACK,
				maxInventoryEntries = maxEntries or 6,
			}
			return assert(profileWallet.create(deps)), scene, deps
		end

		it("does not save or report a write when the updater skips the transform", function()
			local port, scene, deps = rig()
			local begun = wallet.beginBuy(port.read(), "skipped", "north", "ore", 30, 10)
			deps.updateProfile = function(_apply: (Profile) -> Profile) end
			expect(port.write(begun.state)):toBe(false)
			expect(scene.saves):toBe(0)
			expect(scene.profile.coin):toBe(100)
		end)

		it("uses the final transform result when the profile updater retries", function()
			for _, acceptedLast in { false, true } do
				local port, scene, deps = rig()
				local begun = wallet.beginConsign(port.read(), "retry", "north", "ore", 4, 10)
				local valid = scene.profile
				local emptied = table.clone(valid)
				emptied.inventory = { blade = 1 }
				deps.updateProfile = function(apply: (Profile) -> Profile)
					apply(if acceptedLast then emptied else valid)
					scene.profile = apply(if acceptedLast then valid else emptied)
				end
				expect(port.write(begun.state)):toBe(acceptedLast)
				expect(scene.saves):toBe(if acceptedLast then 1 else 0)
				expect(scene.profile.ledger.pending.retry ~= nil):toBe(acceptedLast)
			end
		end)

		it("applies only its own delta, so a reward granted between the read and the write survives", function()
			local port, scene = rig()
			local begun = wallet.beginBuy(port.read(), "op1", "north", "ore", 30, 10)
			scene.profile = table.clone(scene.profile)
			scene.profile.coin += 50
			expect(port.write(begun.state)):toBe(true)
			expect(scene.profile.coin):toBe(120)
			expect(scene.profile.ledger.pending.op1.hold):toBe(30)
		end)

		it("refuses a write that would go negative, overflow a stack or add past the inventory cap", function()
			local port, scene = rig()
			local begun = wallet.beginConsign(port.read(), "op1", "north", "ore", 6, 10)
			scene.profile = table.clone(scene.profile)
			scene.profile.inventory = { blade = 1 }
			expect(port.write(begun.state)):toBe(false)
			expect(scene.profile.ledger.pending.op1):toBeNil()
			local receipt =
				{ receiptId = "r1", ownerId = 7, kind = "return", opId = "l1", coin = 0, goods = 2, issuedAtSec = 10 }
			local full, fullScene = rig(7)
			expect(full.write(wallet.claim(full.read(), receipt, "ore").state)):toBe(false)
			expect(fullScene.profile.inventory.ore):toBe(6)
			local crowded, crowdedScene = rig(nil, 1)
			crowdedScene.profile.inventory = { blade = 1 }
			expect(crowded.write(wallet.claim(crowded.read(), receipt, "ore").state)):toBe(false)
			expect(crowdedScene.profile.inventory.ore):toBeNil()
		end)

		it("reports a write not durable when the session save fails and refuses a write with no paired read", function()
			local port, scene = rig()
			scene.durable = false
			local begun = wallet.beginConsign(port.read(), "op1", "north", "ore", 1, 10)
			expect(port.write(begun.state)):toBe(false)
			expect(port.write(begun.state)):toBe(false)
			expect(scene.saves):toBe(1)
		end)

		it("counts stack headroom and refuses a new material when every slot is taken", function()
			expect((rig(10)).room("ore")):toBe(4)
			local crowded, crowdedScene = rig(nil, 2)
			crowdedScene.profile.inventory = { blade = 1, hood = 1 }
			expect(crowded.room("ore")):toBe(0)
			crowdedScene.profile.inventory = { blade = 1, ore = 1 }
			expect(crowded.room("ore")):toBe(STACK - 1)
		end)

		it("rechecks binding when items become bound after the paired read", function()
			local port, scene = rig()
			local begun = wallet.beginConsign(port.read(), "bound-race", "north", "ore", 6, 10)
			scene.profile.boundItems = { ore = 1 }
			expect(port.write(begun.state)):toBe(false)
			expect(scene.profile.inventory.ore):toBe(6)
			expect(scene.profile.ledger.pending["bound-race"]):toBeNil()
		end)
	end)
end
