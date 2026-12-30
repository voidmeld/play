--!strict

local Pen = require("./panel-pen")
local TradeHub = require("../trade")
local Types = require("./panel-types")

local function traded(command: Types.TradeCommand): Types.TradeIntent
	return { kind = "direct_trade", command = command }
end

local function statusOf(pen: Pen.Pen, current: TradeHub.HubState, viewer: string): string
	local t = pen.t
	if current.phase == "settled" then
		return t("TradeSettled", "Exchange complete.")
	elseif current.phase == "cancelled" then
		return t("TradeStatusCancelled", "Trade cancelled.")
	elseif current.phase == "confirmed" then
		return t("TradeConfirmed", "Both confirmed. Finishing the exchange.")
	elseif current.phase == "locked" then
		return if current.confirms[viewer]
			then t("TradeWaiting", "You confirmed. Waiting for the other player.")
			else t("TradeLocked", "Both offers are locked. Review and confirm.")
	elseif current.locks[viewer] then
		return t("TradeOwnLocked", "Your offer is locked. Waiting for the other player.")
	end
	for key, locked in current.locks do
		if key ~= viewer and locked then
			return t("TradeOtherLocked", "The other offer is locked. Review yours, then lock it.")
		end
	end
	return if current.revision > 0
		then t("TradeChanged", "Offers changed. Review both and lock again.")
		else t("TradeChoose", "Choose your offer, then lock it.")
end

local function bargain(
	pen: Pen.Pen,
	trade: TradeHub.View,
	offer: TradeHub.HubOffer,
	command: (string, Types.TradeOffer?) -> ()
)
	local t, coinText = pen.t, pen.content.coin
	local function change(itemId: string?, delta: number, coin: number): () -> ()
		return function()
			local items: { { itemId: string, count: number } } = {}
			local found = false
			for _, stack in offer.items do
				local count = stack.count
				if stack.itemId == itemId then
					count += delta
					found = true
				end
				if count > 0 then
					table.insert(items, { itemId = stack.itemId, count = count })
				end
			end
			if itemId ~= nil and not found and delta > 0 then
				table.insert(items, { itemId = itemId, count = delta })
			end
			command("offer", { coin = coin, items = items })
		end
	end
	local coins: { Types.RowAction } = {}
	local function coinAction(key: string, value: string, coin: number)
		table.insert(coins, { key = key, text = value, selected = false, activated = change(nil, 0, coin) })
	end
	for _, amount in { 1, 10, 100 } do
		if offer.coin + amount <= trade.coin then
			coinAction("TradeCoinAdd_" .. amount, "+ " .. coinText(amount), offer.coin + amount)
		end
	end
	if offer.coin > 0 then
		coinAction("TradeCoinClear", t("TradeCoinClear", "Clear coin"), 0)
	end
	if #coins > 0 then
		pen.navigation("TradeCoinActions", coins)
	end
	local bags: { Types.Slot } = {}
	local item: TradeHub.HubItem? = nil
	local chosen = pen.state.selectedTrade
	for _, held in trade.items do
		if held.itemId == chosen then
			item = held
		end
		Pen.stack(bags, "TradeInventory_", held, held.count, chosen, pen.host.selectTrade)
	end
	pen.label("TradeBagsHeading", t("BagsHeading", "Your bags"))
	if #bags > 0 then
		pen.slots("TradeInventory", bags)
	else
		pen.note("TradeBagsEmpty", "No unworn, tradeable items in your bags.")
	end
	if item == nil then
		return
	end
	local itemId, label = item.itemId, item.label
	local offered = 0
	for _, stack in offer.items do
		if stack.itemId == itemId then
			offered = stack.count
		end
	end
	pen.noteFor("TradeBag", itemId, "%s · bags %d · offered %d", label, item.count, offered)
	for _, amount in { 1, 5 } do
		if offered + amount <= item.count then
			local value = t("TradeAdd", "Offer %d %s", amount, label)
			pen.button("TradeAdd_" .. itemId .. "_" .. amount, value, change(itemId, amount, offer.coin))
		end
	end
	if offered > 0 then
		local value = t("TradeRemove", "Remove %s from offer", label)
		pen.button("TradeRemove_" .. itemId, value, change(itemId, -offered, offer.coin))
	end
end

local function exchange(pen: Pen.Pen, trade: TradeHub.View, current: TradeHub.HubState)
	local t, phase, viewer = pen.t, current.phase, tostring(trade.viewerUserId)
	pen.label("TradeStatus", statusOf(pen, current, viewer))
	local ownOffer: TradeHub.HubOffer? = nil
	local sides: { Types.TradeSide } = {}
	for _, participant in current.players do
		local key = tostring(participant.userId)
		local offer = current.offers[key]
		local own = participant.userId == trade.viewerUserId
		if own then
			ownOffer = offer
		end
		local offered: { Types.Slot } = {}
		for _, stack in offer.items do
			table.insert(offered, Pen.slot("TradeStack_" .. key .. "_" .. stack.itemId, stack, stack.count))
		end
		if #offered == 0 then
			local none = { itemId = "", label = t("TradeNoItems", "No items offered") }
			table.insert(offered, Pen.slot("Empty", none, 0))
		end
		table.insert(sides, if own then 1 else #sides + 1, {
			key = key,
			label = participant.displayName,
			coin = offer.coin,
			locked = current.locks[key] == true,
			confirmed = current.confirms[key] == true,
			slots = offered,
		})
	end
	pen.append({ key = "TradeOffers", kind = "exchange", text = "", sides = sides })
	local tradeId, revision = current.tradeId, current.revision
	local function command(kind: string, offer: Types.TradeOffer?)
		pen.host.send(traded({ kind = kind, tradeId = tradeId, revision = revision, offer = offer }))
	end
	local function commands(key: string, default: string, kind: string)
		pen.button(key, t(key, default), function()
			command(kind)
		end)
	end
	if phase == "confirmed" then
		pen.act("TradeRetry", "Finish recording this exchange", traded({ kind = "retry", tradeId = tradeId }))
	end
	if phase ~= "open" and phase ~= "locked" then
		return
	end
	if phase == "locked" and not current.confirms[viewer] then
		commands("TradeConfirm", "Confirm the full exchange", "confirm")
	end
	commands("TradeCancel", "Cancel this trade", "cancel")
	if ownOffer ~= nil then
		bargain(pen, trade, ownOffer, command)
	end
	if phase == "open" and not current.locks[viewer] then
		commands("TradeLock", "Lock this offer", "lock")
	end
end

return function(pen: Pen.Pen)
	local trade = pen.projection.directTrade
	if type(trade) ~= "table" then
		return
	end
	local t, current, response = pen.t, trade.state, trade.reply
	pen.label("TradeHeading", pen.content.purse(trade.coin))
	if type(current) ~= "table" then
		pen.act("TradeRefresh", "Refresh trade and bags", { kind = "refresh" })
		local guidance = "Both offers must be reviewed and confirmed. Changing an offer resets both confirmations."
		pen.note("TradeGuidance", guidance)
	end
	if type(response) == "table" and (not response.ok or response.pending or type(current) ~= "table") then
		local reason = response.reason
		local known = if reason ~= nil then pen.name("trade.", reason) else nil
		local unexplained = "The trade could not explain this refusal. Refresh and review before trying again."
		pen.label(
			"TradeResult",
			if response.pending
				then t("TradePending", "Exchange unconfirmed. Retry to finish recording it.")
				elseif response.phase == "settled" then t("TradeSettled", "Exchange complete.")
				elseif response.phase == "cancelled" then t("TradeCancelled", "Exchange cancelled.")
				elseif response.ok then t("TradeRecorded", "Trade request recorded. Review both offers.")
				else known or pen.refusal(reason, "TradeUnexplained", unexplained)
		)
	end
	if type(current) == "table" then
		exchange(pen, trade, current)
	elseif trade.pendingId ~= false then
		local retry = traded({ kind = "retry", tradeId = trade.pendingId })
		pen.act("TradeRecover", "Finish your pending exchange", retry)
	else
		for _, candidate in pen.projection.candidates or {} do
			local userId = candidate.userId
			if candidate.source == "nearby" then
				local open = traded({ kind = "open", targetUserId = userId })
				pen.actFor("TradeOpen", userId, open, "Trade with %s", candidate.displayName)
			end
		end
	end
end
