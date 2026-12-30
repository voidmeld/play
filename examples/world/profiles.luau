--!strict

local Content = require("./content")
local Objectives = require("../../src/core/quest/objectives")
local Protocol = require("./protocol")
local State = require("./state")
local Trade = require("../../src/core/trade/exchange")

type Live = (State.Profile?, number) -> boolean
export type Seat = { userId: number, clock: () -> number, newId: () -> string, live: Live }

local function credit(profile: State.Profile, event: Objectives.Event)
	local progress = profile.journal.quests[Content.quest.id]
	if progress.status ~= "active" then
		return
	end
	local counts = assert(progress.counts)
	for _, binding in Content.objectives.bindingsFor({ Content.quest }, event) do
		counts[binding.objectiveId] = 1
	end
	progress.step = (counts.defeat or 0) + (counts.collect or 0)
end

local function xp(profile: State.Profile, amount: number)
	profile.xp += amount
	profile.roster =
		Content.roster.markLevel(profile.roster, profile.characterId, Content.levels.levelForXp(profile.xp))
end

local function view(profile: State.Profile): Protocol.View
	local progress = profile.journal.quests[Content.quest.id]
	local loot: { string } = {}
	for id in profile.loot do
		table.insert(loot, id)
	end
	table.sort(loot)
	return {
		characterId = profile.characterId,
		displayName = profile.roster.characters[1].displayName,
		level = Content.levels.levelForXp(profile.xp),
		xp = profile.xp,
		coin = profile.coin,
		inventory = table.clone(profile.inventory),
		equipment = table.clone(profile.equipment),
		questStatus = progress.status,
		counts = table.clone(progress.counts or {}),
		loot = loot,
	}
end

local function accept(profile: State.Profile): (boolean, string?)
	local progress = profile.journal.quests[Content.quest.id]
	if progress.status ~= "offered" then
		return false, "already_accepted"
	end
	progress.status = "active"
	return true, nil
end

local function equip(profile: State.Profile, itemId: string): (boolean, string?)
	local plan = Content.equipment.planEquip(
		profile.inventory,
		profile.equipment,
		itemId,
		Content.levels.levelForXp(profile.xp),
		"warden",
		Content.item,
		nil,
		nil
	)
	if not plan.ok then
		return false, plan.reason
	end
	profile.inventory, profile.equipment = plan.bag, plan.slots
	return true, nil
end

local function loot(profile: State.Profile, defeatId: string): (boolean, string?)
	local drop = profile.loot[defeatId]
	if drop == nil then
		return false, "loot_missing"
	end
	if (profile.inventory[drop.itemId] or 0) + drop.count > 99 then
		return false, "inventory_full"
	end
	local nextBag = Content.stacks.addToBag(profile.inventory, drop.itemId, drop.count)
	if not Content.stacks.fits(profile.inventory, nextBag, Content.stacks.capacity(nil)) then
		return false, "inventory_full"
	end
	profile.inventory = nextBag
	profile.loot[defeatId] = nil
	credit(profile, { kind = "item_collected", targets = { itemId = drop.itemId } })
	return true, nil
end

local function craft(profile: State.Profile): (boolean, string?)
	local recipe = Content.recipe
	local bag = table.clone(profile.inventory)
	for _, input in recipe.inputs do
		local removed
		bag, removed = Content.stacks.removeFromBag(bag, input.materialId, input.quantity)
		if not removed then
			return false, "materials_missing"
		end
	end
	if (bag[recipe.outputItemId] or 0) >= 99 then
		return false, "stack_full"
	end
	bag = Content.stacks.addToBag(bag, recipe.outputItemId, 1)
	if not Content.stacks.fits(profile.inventory, bag, Content.stacks.capacity(nil)) then
		return false, "inventory_full"
	end
	profile.inventory = bag
	return true, nil
end

local function market(seat: Seat, candidate: State.World, profile: State.Profile, selling: boolean): (boolean, string?)
	local book = candidate.market or assert(Content.market.emptyState("Harbor", "shield"))
	local outcome
	if selling then
		local removed
		profile.inventory, removed = Content.stacks.removeFromBag(profile.inventory, "shield", 1)
		if not removed then
			return false, "item_missing"
		end
		outcome = Content.market.apply(book, {
			kind = "list",
			opId = seat.newId(),
			actorId = seat.userId,
			actorRealmId = "Harbor",
			count = 1,
			unitPrice = 5,
		}, seat.clock())
	else
		if profile.coin < 5 then
			return false, "insufficient_coin"
		end
		if (profile.inventory.shield or 0) >= 99 then
			return false, "stack_full"
		end
		outcome = Content.market.apply(book, {
			kind = "fill",
			opId = seat.newId(),
			actorId = seat.userId,
			actorRealmId = "Harbor",
			quantity = 1,
			ceilingUnitPrice = 5,
			holdCoin = 5,
		}, seat.clock())
	end
	if not outcome.ok then
		return false, outcome.reason
	end
	book = assert(outcome.state)
	for _, receipt in outcome.receipts or {} do
		local recipient = candidate.players[tostring(receipt.ownerId)]
		if not seat.live(recipient, receipt.ownerId) then
			return false, "partner_unavailable"
		end
		if receipt.kind == "proceeds" then
			if recipient.coin + receipt.coin > 100000 then
				return false, "coin_full"
			end
			recipient.coin += receipt.coin
		elseif receipt.kind == "purchase" then
			recipient.coin -= receipt.coin
			recipient.inventory = Content.stacks.addToBag(recipient.inventory, "shield", receipt.goods)
			if Content.stacks.entries(recipient.inventory) > Content.stacks.capacity(nil) then
				return false, "inventory_full"
			end
		end
		local acknowledged = Content.market.apply(book, {
			kind = "ack",
			opId = seat.newId(),
			actorId = receipt.ownerId,
			receiptIds = { receipt.receiptId },
		}, seat.clock())
		if not acknowledged.ok then
			return false, acknowledged.reason
		end
		book = assert(acknowledged.state)
	end
	candidate.market = book
	return true, nil
end

local function claim(profile: State.Profile): (boolean, string?)
	local progress = profile.journal.quests[Content.quest.id]
	if progress.status ~= "active" or progress.step ~= 2 then
		return false, "quest_incomplete"
	end
	progress.status = "completed"
	profile.journal.semanticEventIds["reward:Harbor Supplies"] = true
	profile.coin += 25
	xp(profile, 50)
	return true, nil
end

local function settle(candidate: State.World, trade: Trade.State, live: Live): (boolean, string?)
	for _, userId in trade.players do
		if not live(candidate.players[tostring(userId)], userId) then
			return false, "partner_unavailable"
		end
	end
	for _, userId in trade.players do
		local profile = candidate.players[tostring(userId)]
		local offer = trade.offers[userId]
		if profile.coin < offer.coin then
			return false, "insufficient_coin"
		end
		profile.coin -= offer.coin
		for _, stack in offer.items do
			local removed
			profile.inventory, removed = Content.stacks.removeFromBag(profile.inventory, stack.itemId, stack.count)
			if not removed then
				return false, "item_missing"
			end
		end
	end
	for index, userId in trade.players do
		local profile = candidate.players[tostring(userId)]
		local incoming = trade.offers[trade.players[3 - index]]
		profile.coin += incoming.coin
		if profile.coin > 100000 then
			return false, "coin_full"
		end
		for _, stack in incoming.items do
			if (profile.inventory[stack.itemId] or 0) + stack.count > 99 then
				return false, "stack_full"
			end
			profile.inventory = Content.stacks.addToBag(profile.inventory, stack.itemId, stack.count)
		end
		if Content.stacks.entries(profile.inventory) > Content.stacks.capacity(nil) then
			return false, "inventory_full"
		end
	end
	return true, nil
end

local function defeat(profile: State.Profile, defeatId: string): (boolean, string?)
	if profile.defeats[defeatId] then
		return false, "defeat_recorded"
	end
	profile.defeats[defeatId] = true
	local drop = assert(Content.loot.dropFor(Content.lootTables, "Warden", profile.characterId, 1))
	profile.loot[defeatId] = { itemId = drop.itemId, count = drop.count }
	xp(profile, 100)
	credit(profile, { kind = "enemy_defeated", targets = { enemyId = "Warden" } })
	return true, nil
end

local function perform(
	seat: Seat,
	intent: Protocol.Request,
	candidate: State.World,
	profile: State.Profile
): (boolean, string?)
	if intent.kind == "accept" then
		return accept(profile)
	elseif intent.kind == "equip" then
		return equip(profile, intent.itemId)
	elseif intent.kind == "loot" then
		return loot(profile, intent.defeatId)
	elseif intent.kind == "craft" then
		return craft(profile)
	elseif intent.kind == "list" or intent.kind == "buy" then
		return market(seat, candidate, profile, intent.kind == "list")
	elseif intent.kind == "claim" then
		return claim(profile)
	end
	return false, "request_invalid"
end

return table.freeze({ defeat = defeat, perform = perform, settle = settle, view = view })
