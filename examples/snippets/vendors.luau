--!strict

local Vendors = require("@play/src/core/vendors")

local prices: { [string]: number } = { herb = 2, tool = 5 }
local config: Vendors.ExchangeConfig = {
	maxQuantity = 10,
	maxStack = 20,
	buybackLimit = 2,
	buybackSeconds = 10,
	exists = function(itemId: string): boolean
		return prices[itemId] ~= nil
	end,
	sellValue = function(itemId: string): number?
		return prices[itemId]
	end,
	add = function(inventory: Vendors.ExchangeInventory, itemId: string, count: number): Vendors.ExchangeInventory
		local result = table.clone(inventory)
		result[itemId] = (result[itemId] or 0) + count
		return result
	end,
	remove = function(
		inventory: Vendors.ExchangeInventory,
		itemId: string,
		count: number
	): (Vendors.ExchangeInventory, boolean)
		local held = inventory[itemId] or 0
		if held < count then
			return inventory, false
		end
		local result = table.clone(inventory)
		result[itemId] = if held > count then held - count else nil
		return result, true
	end,
	canCarry = function(_before: Vendors.ExchangeInventory, after: Vendors.ExchangeInventory): boolean
		local entries = 0
		for _ in after do
			entries += 1
		end
		return entries <= 2
	end,
}
local shop: Vendors.ExchangeVendor = {
	id = "vendor-a",
	npcId = "npc-a",
	wares = { { itemId = "herb", price = 4, stock = 3 }, { itemId = "tool", price = 8 } },
}
local purse: Vendors.ExchangeAccount = { gold = 20, inventory = {} }

local vendor = Vendors.exchange.vendor(config)
assert(vendor.validateVendor(shop))
local stocked, bought, purchase = vendor.buyStock(Vendors.exchange.empty(), purse, shop, "herb", 2, nil)
assert(purchase.ok and purchase.price == 8 and bought.gold == 12 and stocked.stock["vendor-a"].herb == 1)
local _, _, exhausted = vendor.buyStock(stocked, bought, shop, "herb", 2, nil)
assert(exhausted.reason == "out_of_stock")
local held, sold, sale = vendor.sellBack(stocked, bought, shop, "player-1", "herb", 2, 100)
assert(sale.ok and sold.gold == 16 and held.buyback["player-1"][1].id == 1)
local returned, restored, buyback = vendor.buyBack(held, sold, "player-1", 1, 2, nil, 105)
assert(buyback.ok and restored.gold == 12 and #returned.buyback["player-1"] == 0)

assert(purse.gold == 20 and next(purse.inventory) == nil and bought.inventory.herb == 2)
assert(sold.inventory.herb == nil and restored.inventory.herb == 2 and returned.nextReceipt == 2)
local again, same, replay = vendor.buyBack(returned, restored, "player-1", 1, 2, nil, 106)
assert(replay.reason == "unknown_buyback" and again == returned and same == restored)
local _, _, expired = vendor.buyBack(held, sold, "player-1", 1, 2, nil, 110)
assert(expired.reason == "buyback_expired")
local _, _, foreign = vendor.buyBack(held, sold, "player-2", 1, 2, nil, 105)
assert(foreign.reason == "unknown_buyback")
local poor, refusal = vendor.buy({ gold = 1, inventory = {} }, shop, "tool", 1, nil)
assert(refusal.reason == "insufficient_gold" and poor.gold == 1)
assert(select(2, vendor.validateVendor({ id = "vendor-b", npcId = "npc-b", wares = {} })) == "empty_wares")
