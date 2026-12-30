--!strict

local Board = require("./internal/market-board")
local Books = require("../core/market/book")
local Economy = require("./internal/economy-host")
local Ranking = require("../core/market/internal/book-ranking")
local Sessions = require("./internal/market-sessions")
local SettlementHost = require("./market-settlement")
local Shape = require("../core/internal/shape")
local Types = require("./internal/market-types")
local Value = require("../kernel/value")
local Wallets = require("../core/market/wallet")

type Outcome = SettlementHost.Outcome
type Trade = (number, unknown, unknown, unknown, string?, boolean) -> Outcome
type TradeItem = (number, unknown, unknown, unknown, boolean) -> Outcome
export type Wallet = Types.Wallet
export type Item<R> = Types.Item<R>
export type Items<R> = Types.Items<R>
export type Material = Types.Material
export type Catalog = Types.Catalog
export type ItemRow<R> = Types.ItemRow<R>
export type ItemPage<R> = Types.ItemPage<R>
export type ListableItem<R> = Types.ListableItem<R>
export type Projection = Types.Projection
export type Dependencies<R> = Types.Dependencies<R>
export type Service<R> = Types.Service<R>
export type ItemFilters = Types.ItemFilters
export type GoodsOps = Types.GoodsOps
export type Config<R> = Types.Config<R>
export type Host<R> = Types.Host<R>

local whole = Value.whole
local refused, accepted = Sessions.refused, Sessions.accepted

local function itemFilters(raw: unknown): ItemFilters?
	local fields = Value.raw(raw)
	if fields == nil then
		return nil
	end
	local filters: ItemFilters = {
		page = Shape.number(fields.page),
		ceilingUnitPrice = Shape.number(fields.ceilingUnitPrice),
		minLevel = Shape.number(fields.minLevel),
		maxLevel = Shape.number(fields.maxLevel),
		bookId = Shape.string(fields.bookId),
		itemId = Shape.string(fields.itemId),
		own = Shape.boolean(fields.own),
		slot = Shape.string(fields.slot),
		rarity = Shape.string(fields.rarity),
		family = Shape.string(fields.family),
		classId = Shape.string(fields.classId),
	}
	local known = Value.raw(filters)
	for key in fields do
		if known == nil or known[key] == nil then
			return nil
		end
	end
	return filters
end

local function configure<R>(config: Config<R>): Host<R>
	config = table.freeze(table.clone(config))
	Economy.bounds(
		"invalid market bound",
		config.maxActiveListings,
		config.maxCatalogUnitPrice,
		config.maxSearchLimit,
		config.maxSearchPrice
	)
	assert(Value.finite(config.joinRetrySec) and config.joinRetrySec >= 0, "invalid market join retry")
	assert(whole(config.feeBps, 0, 10000) ~= nil, "invalid market fee")
	local MarketGoods = config.goods

	local function noPage(reason: string): ItemPage<R>
		return { ok = false, reason = reason, rows = {}, total = 0, page = 1 }
	end

	local MarketService = {}

	function MarketService.mount(raw: Dependencies<R>): (Service<R>?, string?)
		local deps = raw
		if
			type(raw) ~= "table"
			or type(deps.book) ~= "table"
			or type(deps.walletFor) ~= "function"
			or type(deps.realmFor) ~= "function"
			or type(deps.clock) ~= "function"
			or type(deps.newOpId) ~= "function"
			or type(deps.tradingAllowed) ~= "function"
			or (deps.characterFor ~= nil and type(deps.characterFor) ~= "function")
			or (deps.lockers ~= nil and type(deps.lockers) ~= "table")
		then
			return nil, "dependencies_invalid"
		end
		local materials = Board.materialsById(deps.catalog, config.maxCatalogUnitPrice, config.maxSearchLimit)
		if materials == nil then
			return nil, "catalog_invalid"
		end
		local items: Items<R> = if deps.items ~= nil then deps.items else config.items
		local bookIds: { string } = {}
		for _, material in deps.catalog.materials do
			table.insert(bookIds, material.id)
		end
		for _, bookId in MarketGoods.bookIds() do
			table.insert(bookIds, bookId)
		end
		local sessions = Sessions.open(config.settlement, deps, bookIds, config.joinRetrySec)
		local board = Board.open(deps.catalog, materials, config.search, sessions.bookAt)

		local function context(userId: number, materialId: unknown): (SettlementHost.Service?, string?, string?)
			local realmId = deps.realmFor(userId)
			if realmId == nil then
				return nil, nil, "market_unavailable"
			end
			if
				type(materialId) ~= "string"
				or (materials[materialId] == nil and not MarketGoods.isCategoryBook(materialId))
			then
				return nil, nil, "material_unknown"
			end
			local settlement = sessions.settlementFor(userId)
			if settlement == nil then
				return nil, nil, "market_unavailable"
			end
			if not sessions.ready(userId) then
				return nil, nil, "market_settling"
			end
			return settlement, realmId, nil
		end

		local function walletState(userId: number): Wallets.State?
			local wallet = deps.walletFor(userId)
			return if wallet ~= nil then wallet.read() else nil
		end

		local function activeListings(userId: number, realmId: string): number
			local active = 0
			local listedAt = deps.clock()
			for _, bookId in bookIds do
				local book = sessions.bookAt(realmId, bookId)
				if book ~= nil then
					active += #(config.search(book, { sellerId = userId }, listedAt) or {})
				end
			end
			local state = walletState(userId)
			if state ~= nil then
				for _, pending in state.pending do
					if pending.kind == "consign" then
						active += 1
					end
				end
			end
			return active
		end

		local function itemCaps(): (number, number)
			local catalog = deps.catalog
			return catalog.maxItemQuantity or catalog.maxQuantity, catalog.maxItemUnitPrice or catalog.maxUnitPrice
		end

		local trade: Trade = function(userId, bookId, count, unitPrice, itemId, selling): Outcome
			local settlement, realmId, refusal = context(userId, bookId)
			if settlement == nil or realmId == nil then
				return refused(refusal)
			end
			local maxCount, maxPrice = deps.catalog.maxQuantity, deps.catalog.maxUnitPrice
			if itemId ~= nil then
				maxCount, maxPrice = itemCaps()
			end
			local amount, price = whole(count, 1, maxCount), whole(unitPrice, 1, maxPrice)
			if type(bookId) ~= "string" or amount == nil or price == nil then
				return refused("market_request_invalid")
			end
			if not deps.tradingAllowed(userId) then
				return refused("trading_not_allowed")
			end
			if selling then
				if activeListings(userId, realmId) >= config.maxActiveListings then
					return refused("seller_listing_cap")
				end
				return sessions.settled(settlement.consign(realmId, bookId, amount, price, itemId), realmId, bookId)
			end
			local wallet = deps.walletFor(userId)
			if wallet == nil or wallet.room(itemId or bookId) < amount then
				return refused("inventory_full")
			end
			return sessions.settled(settlement.buy(realmId, bookId, amount, price, itemId), realmId, bookId)
		end

		local tradeItem: TradeItem = function(userId, itemId, count, unitPrice, selling): Outcome
			if type(itemId) ~= "string" then
				return refused("market_request_invalid")
			end
			if materials[itemId] ~= nil then
				return refused("material_unknown")
			end
			local bookId, reason = MarketGoods.bookFor(items.get(itemId))
			if bookId == nil then
				return refused(reason)
			end
			return trade(userId, bookId, count, unitPrice, itemId, selling)
		end

		local function cancel(userId: number, materialId: unknown, listingId: unknown): Outcome
			local settlement, realmId, refusal = context(userId, materialId)
			if settlement == nil or realmId == nil then
				return refused(refusal)
			end
			if type(materialId) ~= "string" or type(listingId) ~= "string" or #listingId == 0 or #listingId > 128 then
				return refused("market_request_invalid")
			end
			return sessions.settled(settlement.cancel(realmId, materialId, listingId), realmId, materialId)
		end

		local function merchant(userId: number, side: string, materialId: unknown, count: unknown): Outcome
			local settlement, _, refusal = context(userId, materialId)
			if settlement == nil then
				return refused(refusal)
			end
			local amount = whole(count, 1, deps.catalog.maxQuantity)
			if type(materialId) ~= "string" or amount == nil then
				return refused("market_request_invalid")
			end
			local material = materials[materialId]
			if material == nil then
				return refused("material_unknown")
			end
			local wallet = deps.walletFor(userId)
			if wallet == nil then
				return refused("market_unavailable")
			end
			if side == "buy" and wallet.room(materialId) < amount then
				return refused("inventory_full")
			end
			local state = wallet.read()
			if state == nil then
				return refused("market_unavailable")
			end
			local traded = config.npcTrade(
				state,
				side,
				materialId,
				amount,
				if side == "sell" then material.npcFloor else material.npcCeiling
			)
			if not traded.ok then
				return refused(traded.reason)
			end
			if not wallet.write(traded.state) then
				return refused("wallet_not_durable")
			end
			return accepted()
		end

		local function searchItems(userId: number, filters: unknown): ItemPage<R>
			local realmId = deps.realmFor(userId)
			if realmId == nil then
				return noPage("market_unavailable")
			end
			local query = itemFilters(filters)
			if query == nil then
				return noPage("market_request_invalid")
			end
			local page = if query.page == nil then 1 else query.page
			if
				whole(page, 1, 1000) == nil
				or (query.ceilingUnitPrice ~= nil and whole(query.ceilingUnitPrice, 1, config.maxSearchPrice) == nil)
				or (query.minLevel ~= nil and whole(query.minLevel, 0, 100) == nil)
				or (query.maxLevel ~= nil and whole(query.maxLevel, 0, 100) == nil)
				or (query.bookId ~= nil and not MarketGoods.isCategoryBook(query.bookId))
			then
				return noPage("market_request_invalid")
			end
			local nowSec = deps.clock()
			local _, characterId = sessions.characterOf(userId)
			local found: { { bookId: string, def: Item<R>, listing: Books.Listing } } = {}
			for _, bookId in MarketGoods.bookIds() do
				local book = sessions.bookAt(realmId, bookId)
				if book ~= nil and (query.bookId == nil or query.bookId == bookId) then
					for _, listing in book.listings do
						local def = if listing.itemId ~= nil then items.get(listing.itemId) else nil
						local seller = listing.sellerCharacterId
						if
							def ~= nil
							and listing.expiresAtSec > nowSec
							and (query.itemId == nil or listing.itemId == query.itemId)
							and (query.own ~= true or listing.sellerId == userId)
							and (listing.sellerId ~= userId or seller == nil or seller == characterId)
							and (query.ceilingUnitPrice == nil or listing.unitPrice <= query.ceilingUnitPrice)
							and config.matchesItem(def, query)
						then
							table.insert(found, { bookId = bookId, def = def, listing = listing })
						end
					end
				end
			end
			table.sort(found, function(left, right): boolean
				return Ranking.before(left.listing, right.listing)
			end)
			local size = deps.catalog.searchLimit
			local rows: { ItemRow<R> } = {}
			for index = (page - 1) * size + 1, math.min(#found, page * size) do
				local def, listing = found[index].def, found[index].listing
				local own = listing.sellerId == userId
				rows[#rows + 1] = table.freeze({
					listingId = if own then listing.listingId else nil,
					bookId = found[index].bookId,
					itemId = def.id,
					name = def.name,
					slot = def.slot,
					levelReq = def.levelReq,
					rarity = def.rarity,
					family = def.weaponFamily or def.armorFamily,
					count = listing.count,
					unitPrice = listing.unitPrice,
					own = own,
					expiresAtSec = listing.expiresAtSec,
				})
			end
			return { ok = true, reason = nil, rows = table.freeze(rows), total = #found, page = page }
		end

		local function listable(userId: number): { ListableItem<R> }
			local state = walletState(userId)
			local rows: { ListableItem<R> } = {}
			if state == nil then
				return rows
			end
			local maxCount = itemCaps()
			for itemId, count in state.goods do
				local def = items.get(itemId)
				if materials[itemId] == nil and def ~= nil and MarketGoods.bookFor(def) ~= nil then
					rows[#rows + 1] = table.freeze({
						itemId = itemId,
						name = def.name,
						slot = def.slot,
						levelReq = def.levelReq,
						rarity = def.rarity,
						count = math.min(count, maxCount),
						suggestedPrice = math.max(1, (def.sellValue or 5) * 2),
					})
				end
			end
			table.sort(rows, function(left: ListableItem<R>, right: ListableItem<R>): boolean
				return left.itemId < right.itemId
			end)
			return rows
		end

		local function projection(userId: number): Projection
			local realmId = deps.realmFor(userId)
			local state = walletState(userId)
			if realmId == nil or state == nil then
				local empty: Projection = { available = false, realmId = false, feeBps = 0, materials = {} }
				return table.freeze(empty)
			end
			local nowSec = deps.clock()
			local _, characterId = sessions.characterOf(userId)
			return table.freeze({
				available = true,
				realmId = realmId,
				coin = state.coin,
				feeBps = config.feeBps,
				maxQuantity = deps.catalog.maxQuantity,
				maxUnitPrice = deps.catalog.maxUnitPrice,
				materials = board.materials(userId, characterId, realmId, state.goods, nowSec),
				search = board.searched(userId, realmId, nowSec),
			})
		end

		return table.freeze({
			join = sessions.join,
			list = function(userId: number, materialId: unknown, count: unknown, unitPrice: unknown): Outcome
				return trade(userId, materialId, count, unitPrice, nil, true)
			end,
			buy = function(userId: number, materialId: unknown, quantity: unknown, ceiling: unknown): Outcome
				return trade(userId, materialId, quantity, ceiling, nil, false)
			end,
			cancel = cancel,
			refresh = sessions.refresh,
			npcSell = function(userId: number, materialId: unknown, count: unknown): Outcome
				return merchant(userId, "sell", materialId, count)
			end,
			npcBuy = function(userId: number, materialId: unknown, count: unknown): Outcome
				return merchant(userId, "buy", materialId, count)
			end,
			listItem = function(userId: number, itemId: unknown, count: unknown, unitPrice: unknown): Outcome
				return tradeItem(userId, itemId, count, unitPrice, true)
			end,
			buyItem = function(userId: number, itemId: unknown, quantity: unknown, ceiling: unknown): Outcome
				return tradeItem(userId, itemId, quantity, ceiling, false)
			end,
			searchItems = searchItems,
			listable = listable,
			search = board.filter,
			projection = projection,
			forget = function(userId: number)
				sessions.forget(userId)
				board.forget(userId)
			end,
		}),
			nil
	end

	MarketService.MAX_ACTIVE_LISTINGS = config.maxActiveListings

	return table.freeze(MarketService)
end

return table.freeze({ configure = configure })
