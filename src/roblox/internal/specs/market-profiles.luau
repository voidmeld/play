--!strict

local Conservation = require("../../../core/market/conservation")
local Goods = require("../../../core/market/goods")
local Host = require("../../market")
local ProfileWallet = require("../../market-profile-wallet")
local Scene = require("./market-scene")
local Settlement = require("../../market-settlement")
local Spec = require("../../../../tools/fixtures/spec")
local Stacks = require("../../../core/inventory/stacks")
local Wallets = require("../../../core/market/wallet")

type Rarity = "common" | "uncommon" | "rare"
export type Bag = { [string]: number }
export type Def = Host.Item<Rarity> & { bindRule: string?, stackable: boolean? }
export type Items = { get: (string) -> Def? }
export type Profile = {
	coin: number,
	inventory: Bag,
	equipment: { [string]: string },
	bank: unknown,
	boundItems: Bag,
	ledger: Wallets.Ledger,
}

local LIMIT, STACK = 4, 99
local book, wallet, _, audit = Scene.market(function(config)
	config.maxListingsPerSeller = LIMIT
end)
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
		local port = Scene.books(book, fs.store, clock)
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

return table.freeze({
	LIMIT = LIMIT,
	STACK = STACK,
	CATALOG = CATALOG,
	DEFS = DEFS,
	MATERIALS = MATERIALS,
	book = book,
	wallet = wallet,
	host = host,
	profileWallet = profileWallet,
	setup = setup,
})
