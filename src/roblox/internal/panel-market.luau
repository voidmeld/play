--!strict

local Gear = require("./panel-gear")
local Market = require("../market")
local Pen = require("./panel-pen")
local Types = require("./panel-types")

type Listings = { read [number]: { read count: number, read unitPrice: number } }
type Material = index<index<Market.Projection, "materials">, number>

local DEFAULT_PRICE = 10
local SEARCH_CEILINGS = { 0, 5, 10, 20, 50, 100 }

local View = {}

function View.draft(
	material: { read held: number, read listings: Listings },
	draft: { read count: number?, read price: number? }?,
	market: { read maxQuantity: number?, read maxUnitPrice: number? }
): { count: number, price: number, canList: boolean }
	local cheapest = if material.listings[1] ~= nil then material.listings[1].unitPrice else DEFAULT_PRICE
	local count, price = (draft and draft.count) or 1, (draft and draft.price) or cheapest
	local countCap = math.min(material.held, market.maxQuantity or 1)
	return {
		count = math.clamp(count, 1, math.max(countCap, 1)),
		price = math.clamp(price, 1, market.maxUnitPrice or 1),
		canList = countCap >= 1,
	}
end

function View.ceiling(listings: Listings, quantity: number): number?
	local remaining = quantity
	local ceiling = 0
	for _, listing in listings do
		if remaining <= 0 then
			break
		end
		remaining -= listing.count
		ceiling = listing.unitPrice
	end
	return if remaining > 0 or ceiling == 0 then nil else ceiling
end

function View.nextMaterial(materialId: string, materialIds: { string }): string
	return Pen.cycle(table.move(materialIds, 1, #materialIds, 2, { "" }), materialId)
end

function View.ceilings(maxUnitPrice: number): { number }
	local steps: { number } = {}
	for _, step in SEARCH_CEILINGS do
		if step <= maxUnitPrice then
			table.insert(steps, step)
		end
	end
	return steps
end

local function merchant(pen: Pen.Pen, coin: number, material: Material)
	local t, id, itemName = pen.t, material.materialId, material.label
	local floor, ceiling = pen.content.coin(material.npcFloor), pen.content.coin(material.npcCeiling)
	pen.noteFor("MarketMerchant", id, "Merchant buys at %s, sells at %s", floor, ceiling)
	if material.held >= 1 then
		local what, whom = t("MarketSelling", "Selling · 1 %s", itemName), t("MarketToMerchant", "To · the merchant")
		local lines = Pen.summary(what, whom, t("MarketReceive", "You receive · %s", floor))
		local value = t("MarketNpcSell", "Sell 1 %s to the merchant for %s", itemName, floor)
		local title = t("MarketNpcSellTitle", "Sell to the merchant")
		local intent: Types.Intent = { kind = "market_npc_sell", materialId = id, count = 1 }
		pen.propose("MarketNpcSell_" .. id, value, title, lines, t("Sell", "Sell"), intent)
	end
	if coin >= material.npcCeiling then
		local what, whom =
			t("MarketBuyingOne", "Buying · 1 %s", itemName), t("MarketFromMerchant", "From · the merchant")
		local lines = Pen.summary(what, whom, t("MarketPay", "You pay · %s", ceiling))
		local value = t("MarketNpcBuy", "Buy 1 %s from the merchant for %s", itemName, ceiling)
		local title = t("MarketNpcBuyTitle", "Buy from the merchant")
		local intent: Types.Intent = { kind = "market_npc_buy", materialId = id, count = 1 }
		pen.propose("MarketNpcBuy_" .. id, value, title, lines, t("Buy", "Buy"), intent)
	end
end

local function stall(pen: Pen.Pen, desk: Gear.Desk, market: Market.Projection, material: Material)
	local t, noteFor, coinText = pen.t, pen.noteFor, pen.content.coin
	local id, itemName, listings = material.materialId, material.label, material.listings
	pen.label("Market_" .. id, t("MarketHeld", "%s · you hold %d", itemName, material.held))
	if #listings == 0 then
		noteFor("MarketEmpty", id, "No one is selling %s right now.", itemName)
	end
	for index, offer in listings do
		noteFor("MarketOffer", id .. "_" .. index, "%d at %s each", offer.count, coinText(offer.unitPrice))
	end
	for _, quantity in { 1, 5 } do
		local ceiling = View.ceiling(listings, quantity)
		if ceiling ~= nil and quantity * ceiling <= desk.coin then
			local key = ("MarketBuy%d_%s"):format(quantity, id)
			local value = t("MarketBuy", "Buy %d %s for up to %s", quantity, itemName, coinText(quantity * ceiling))
			local from = t("MarketBuyFrom", "From · the cheapest sellers at or under %s each", coinText(ceiling))
			desk.purchase(key, value, from, material, quantity, ceiling)
		end
	end
	merchant(pen, desk.coin, material)
	for _, own in material.own do
		local cancel: Types.Intent = { kind = "market_cancel", materialId = id, listingId = own.listingId }
		local count, price, pattern = own.count, coinText(own.unitPrice), "Take back your %d %s listed at %s"
		pen.actFor("MarketCancel", own.listingId, cancel, pattern, count, itemName, price)
	end
	local draft = View.draft(material, pen.state.marketDrafts[id], market)
	if draft.canList then
		local count, price = draft.count, draft.price
		local each = coinText(price)
		noteFor("MarketDraft", id, "Sell %d %s at %s each", count, itemName, each)
		desk.adjust("Market", id, id, {
			{ text = t("MarketFewer", "Sell Fewer"), count = count - 1, price = price },
			{ text = t("MarketMore", "Sell More"), count = count + 1, price = price },
			{ text = t("MarketLower", "Lower Price"), count = count, price = price - 1 },
			{ text = t("MarketHigher", "Raise Price"), count = count, price = price + 1 },
		})
		local value = t("MarketList", "List %d %s at %s each", count, itemName, each)
		local intent: Types.Intent = { kind = "market_list", materialId = id, count = count, unitPrice = price }
		desk.list("MarketList_" .. id, value, itemName, { count = count, price = price }, intent)
	end
end

local function searchable(pen: Pen.Pen, desk: Gear.Desk, market: Market.Projection)
	local t, coinText, search = pen.t, pen.content.coin, market.search
	if type(search) ~= "table" then
		return
	end
	local ceiling = search.ceilingUnitPrice
	local searchLabel = t("MarketSearchAll", "All materials")
	local materialIds: { string } = {}
	for _, material in market.materials do
		table.insert(materialIds, material.materialId)
		if material.materialId == search.materialId then
			searchLabel = material.label
		end
	end
	local function seek(key: string, value: string, materialId: string, ceilingUnitPrice: number)
		pen.push(key, value, { kind = "market_search", materialId = materialId, ceilingUnitPrice = ceilingUnitPrice })
	end
	local material = View.nextMaterial(search.materialId, materialIds)
	seek("MarketSearchMaterial", t("MarketSearchMaterial", "Search · %s", searchLabel), material, ceiling)
	local limit = if ceiling == 0
		then t("filter.anyPrice", "Any price")
		else t("MarketSearchCeiling", "At most %s each", coinText(ceiling))
	local nextCeiling = Pen.cycle(View.ceilings(market.maxUnitPrice or 1), ceiling)
	seek("MarketSearchCeiling", limit, search.materialId, nextCeiling)
	if #search.rows == 0 then
		pen.note("MarketSearchEmpty", "No listings match this search.")
	end
	for index, row in search.rows do
		local label, price, own = row.label, row.unitPrice, if row.own then t("Yours", " · yours") else ""
		pen.noteFor("MarketSearchRow", index, "%d %s at %s each%s", row.count, label, coinText(price), own)
		for _, quantity in { 1, 5 } do
			if row.own or row.count < quantity or quantity * price > desk.coin then
				continue
			end
			local key = ("MarketSearchBuy%d_%d"):format(quantity, index)
			local value = t("MarketSearchBuy", "Buy %d %s · up to %s", quantity, label, coinText(quantity * price))
			local from = t("MarketSearchFrom", "From · listings at or under %s each", coinText(price))
			desk.purchase(key, value, from, row, quantity, price)
		end
	end
end

function View.browse(pen: Pen.Pen)
	local market, gear = pen.projection.market, pen.projection.marketItems
	if type(market) ~= "table" then
		return
	end
	local t = pen.t
	if market.available then
		local coin = market.coin or 0
		local realm: string? = if market.realmId ~= false then pen.name("realm.", market.realmId) else nil
		local burned = t("MarketBurned", "%s%% of each sale is burned", tostring(market.feeBps / 100))
		local heading = if realm ~= nil
			then t("MarketHeadingRealm", "Market · %s realm · %s", realm, burned)
			else t("MarketHeading", "Market · %s", burned)
		pen.label("MarketHeading", heading)
		pen.label("MarketCoin", pen.content.purse(coin))
		local desk = Gear.desk(pen, coin, burned)
		for _, material in market.materials do
			stall(pen, desk, market, material)
		end
		searchable(pen, desk, market)
		if type(gear) == "table" then
			Gear.browse(pen, desk, gear)
		end
	else
		pen.note("MarketUnavailable", "The market is unavailable right now. Refresh to try again.")
	end
	pen.act("MarketRefresh", "Refresh market", { kind = "market_refresh" })
end

return table.freeze(View)
