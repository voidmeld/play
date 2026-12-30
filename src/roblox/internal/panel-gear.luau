--!strict

local Market = require("../market")
local Pen = require("./panel-pen")
local Types = require("./panel-types")

type Draft = { count: number, price: number }
type Step = Draft & { text: string }
type Held = { read count: number?, read price: number? }
export type Good = { read materialId: string, read label: string }

local LEVELS: { [string]: { number } } = { ["1-3"] = { 1, 3 }, ["4-6"] = { 4, 6 }, ["7-10"] = { 7, 10 } }
local AXES = { "bookId", "slot", "level", "rarity", "family", "classId", "price" }
local ADJUSTMENTS = { "Fewer", "More", "Lower", "Higher" }
local MAX_LISTABLE = 8

local View = {}

function View.desk(pen: Pen.Pen, coin: number, burned: string)
	local t, coinText = pen.t, pen.content.coin
	local feeLine = t("MarketFee", "The seller receives the price minus the market fee.")
	local function buy(key: string, value: string, what: string, from: string, price: string, intent: Types.Intent)
		local lines = Pen.summary(what, from, price, feeLine)
		pen.propose(key, value, t("MarketBuyTitle", "Buy from the market"), lines, t("Buy", "Buy"), intent)
	end
	return {
		coin = coin,
		buy = buy,
		purchase = function(key: string, value: string, from: string, good: Good, quantity: number, ceiling: number)
			local what = t("MarketBuying", "Buying · %d %s", quantity, good.label)
			local price = t("MarketPayUpTo", "You pay up to %s", coinText(quantity * ceiling))
			local id = good.materialId
			local intent: Types.Intent =
				{ kind = "market_buy", materialId = id, quantity = quantity, ceilingUnitPrice = ceiling }
			buy(key, value, what, from, price, intent)
		end,
		list = function(key: string, value: string, itemName: string, draft: Draft, intent: Types.Intent)
			local count, price, title = draft.count, draft.price, t("MarketListTitle", "List for sale")
			local what = t("MarketListing", "Listing · %d %s", count, itemName)
			local sum = t("MarketListPrice", "Price · %s each, %s in all", coinText(price), coinText(count * price))
			local fee = t("MarketListNote", "%s. You can take an unsold listing back.", burned)
			pen.propose(key, value, title, Pen.summary(what, sum, nil, fee), title, intent)
		end,
		adjust = function(prefix: string, id: string, itemId: string, steps: { Step })
			for index, step in steps do
				pen.button(prefix .. ADJUSTMENTS[index] .. "_" .. id, step.text, function()
					pen.host.marketDraft(itemId, step.count, step.price)
				end)
			end
		end,
	}
end

export type Desk = typeof(View.desk(...))

local function textFilters(filters: Types.ItemFilters): { [string]: string? }
	return {
		bookId = filters.bookId,
		slot = filters.slot,
		rarity = filters.rarity,
		family = filters.family,
		classId = filters.classId,
	}
end

local function filterValue(filters: Types.ItemFilters, field: string): string | number
	if field == "level" then
		return if filters.minLevel == nil
			then ""
			else ("%d-%d"):format(filters.minLevel, filters.maxLevel or filters.minLevel)
	elseif field == "price" then
		return filters.ceilingUnitPrice or 0
	end
	return textFilters(filters)[field] or ""
end

local function copied(filters: Types.ItemFilters?): Types.ItemFilters
	local empty: Types.ItemFilters = {}
	return table.clone(filters or empty)
end

function View.filterLabel(content: Types.Content, filters: Types.ItemFilters, field: string): string
	local text = content.text
	if field == "level" then
		if filters.minLevel == nil then
			return Pen.say(text, "filter.anyLevel", "Any level")
		end
		return Pen.say(text, "filter.level", "Level %d-%d", filters.minLevel, filters.maxLevel or filters.minLevel)
	elseif field == "price" then
		return if filters.ceilingUnitPrice == nil
			then Pen.say(text, "filter.anyPrice", "Any price")
			else Pen.say(text, "filter.price", "At most %s", content.coin(filters.ceilingUnitPrice))
	elseif field == "classId" then
		if filters.classId == nil or filters.classId == "" then
			return Pen.say(text, "filter.anyClass", "Any class")
		end
		return text["class." .. filters.classId] or Pen.say(text, "filter.unknownClass", "Unknown class")
	end
	local value = filterValue(filters, field)
	if value == "" then
		return Pen.say(text, "filter.any", "Any %s", if field == "bookId" then "category" else field)
	end
	return (string.gsub(string.gsub(tostring(value), "^category%.", ""), "_", " "))
end

function View.filterNext(content: Types.Content, filters: Types.ItemFilters?, field: string): Types.ItemFilters
	local out = copied(filters)
	out.page = nil
	local order = content.itemFilters[field]
	if order == nil then
		return out
	end
	local chosen = Pen.cycle(order, filterValue(out, field))
	if field == "level" and type(chosen) == "string" then
		local band = LEVELS[chosen]
		out.minLevel, out.maxLevel = if band ~= nil then band[1] else nil, if band ~= nil then band[2] else nil
	elseif field == "price" and type(chosen) == "number" then
		out.ceilingUnitPrice = if chosen == 0 then nil else chosen
	elseif type(chosen) == "string" then
		local values = textFilters(out)
		values[field] = if chosen == "" then nil else chosen
		out.bookId, out.slot, out.rarity = values.bookId, values.slot, values.rarity
		out.family, out.classId = values.family, values.classId
	end
	return out
end

function View.filterPage(
	filters: Types.ItemFilters?,
	delta: number,
	total: number,
	pageSize: number
): Types.ItemFilters?
	local target = ((filters and filters.page) or 1) + delta
	if target < 1 or target > math.max(1, math.ceil(total / pageSize)) then
		return nil
	end
	local out = copied(filters)
	out.page = if target == 1 then nil else target
	return out
end

function View.draft(row: { read count: number, read suggestedPrice: number }, held: Held?): Draft
	local count, price = (held and held.count) or 1, (held and held.price) or row.suggestedPrice
	return { count = math.clamp(count, 1, row.count), price = math.clamp(price, 1, 1000000) }
end

local function results(pen: Pen.Pen, desk: Desk, rows: { read [number]: Market.ItemRow<string> })
	local t, coinText = pen.t, pen.content.coin
	for index, row in rows do
		local price, listingId = coinText(row.unitPrice), row.listingId
		local form, level, rarity = row.slot or row.family or "goods", row.levelReq or 0, row.rarity or "common"
		local own, pattern =
			if row.own then t("Yours", " · yours") else "", "%s · %s · level %d · %s · %d at %s each%s"
		pen.noteFor("GearRow", index, pattern, row.name, form, level, rarity, row.count, price, own)
		if row.own then
			if listingId then
				local cancel: Types.Intent = { kind = "market_cancel", materialId = row.bookId, listingId = listingId }
				pen.actFor("GearCancel", index, cancel, "Cancel this listing")
			end
		elseif desk.coin >= row.unitPrice then
			local value = t("GearBuy", "Buy 1 %s · %s", row.name, price)
			local what, from =
				t("MarketBuyingOne", "Buying · 1 %s", row.name), t("GearBuyFrom", "From · a market listing")
			local intent: Types.Intent =
				{ kind = "market_item_buy", itemId = row.itemId, quantity = 1, ceilingUnitPrice = row.unitPrice }
			desk.buy("GearBuy_" .. index, value, what, from, t("MarketPay", "You pay · %s", price), intent)
		end
	end
end

local function sales(pen: Pen.Pen, desk: Desk, inventory: { read [number]: Market.ListableItem<string> })
	local t, coinText = pen.t, pen.content.coin
	pen.note("GearSellHeading", "List an item from your bags")
	if #inventory == 0 then
		pen.note("GearSellEmpty", "You carry nothing the market accepts.")
	end
	for index, row in inventory do
		if index > MAX_LISTABLE then
			break
		end
		local id, itemId, name = tostring(index), row.itemId, row.name
		local draft = View.draft(row, pen.state.marketDrafts[itemId])
		local count, price = draft.count, draft.price
		local each = coinText(price)
		pen.noteFor("GearSell", id, "%s · you hold %d · listing %d at %s each", name, row.count, count, each)
		local step = math.max(1, price // 10)
		desk.adjust("Gear", id, itemId, {
			{ text = t("GearFewer", "Sell fewer %s", name), count = count - 1, price = price },
			{ text = t("GearMore", "Sell more %s", name), count = count + 1, price = price },
			{ text = t("GearLower", "Lower price"), count = count, price = math.max(1, price - step) },
			{ text = t("GearHigher", "Raise price"), count = count, price = price + step },
		})
		local value = t("GearList", "List %d %s for %s each", count, name, each)
		local intent: Types.Intent = { kind = "market_item_list", itemId = itemId, count = count, unitPrice = price }
		desk.list("GearList_" .. id, value, name, draft, intent)
	end
end

function View.browse(pen: Pen.Pen, desk: Desk, gear: Types.MarketItems)
	local note, content, filters = pen.note, pen.content, gear.filters
	note("GearHeading", "Equipment, goods and recipes")
	note("GearGuidance", "Bound or equipped items cannot be sold.")
	for _, axis in AXES do
		local search: Types.Intent = { kind = "market_item_search", filters = View.filterNext(content, filters, axis) }
		pen.actFor("GearFilter", axis, search, "Filter · %s", View.filterLabel(content, filters, axis))
	end
	if gear.total == 0 then
		note("GearEmpty", "No listings match these filters.")
	end
	results(pen, desk, gear.rows)
	local previous = View.filterPage(filters, -1, gear.total, gear.pageSize)
	local following = View.filterPage(filters, 1, gear.total, gear.pageSize)
	if previous ~= nil then
		pen.act("GearPrevious", "Previous page", { kind = "market_item_search", filters = previous })
	end
	if following ~= nil then
		pen.act("GearNext", "Next page", { kind = "market_item_search", filters = following })
	end
	for index, row in gear.own do
		local price, listingId = content.coin(row.unitPrice), row.listingId
		pen.noteFor("GearOwn", index, "Your listing · %s · %d at %s each", row.name, row.count, price)
		if listingId then
			local cancel: Types.Intent = { kind = "market_cancel", materialId = row.bookId, listingId = listingId }
			pen.actFor("GearOwnCancel", index, cancel, "Cancel your %s", row.name)
		end
	end
	sales(pen, desk, gear.inventory)
end

return table.freeze(View)
