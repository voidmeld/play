--!strict

local Orders = require("@play/src/core/orders")

local authored = {
	weeklyCoinCap = 30,
	orders = {
		{ orderId = "order-a", realmId = "north", itemId = "copper_ore", count = 6, payout = 24, label = "Ore" },
	},
}

local settings = {
	weekSec = 604800,
	weekAnchorSec = 345600,
	receiptWindow = 64,
	maxId = 128,
	maxOrders = 64,
	maxCount = 1000,
	maxCoin = 1000000,
	maxTime = 1000000000000,
	realms = { north = true },
}

local patron = Orders.patron.patron(settings)
local catalog = assert(patron.catalog(authored))
local delivery = { turnInId = "turn-in-1", orderId = "order-a", realmId = "north", held = 7, atSec = 345610 }
local paid = patron.turnIn(patron.emptyState(), catalog, delivery)
assert(paid.ok and paid.payout == 24 and paid.consume == 6 and paid.itemId == "copper_ore")
local replay = patron.turnIn(paid.state, catalog, delivery)
assert(replay.replayed and replay.payout == 0 and replay.consume == 0)

assert(assert(paid.state).paidThisWeek == 24 and assert(replay.state).paidThisWeek == 24)
local capped = patron.turnIn(
	paid.state,
	catalog,
	{ turnInId = "turn-in-2", orderId = "order-a", realmId = "north", held = 6, atSec = 345620 }
)
assert(not capped.ok and capped.reason == "weekly_cap_reached" and capped.consume == 0)
local short = patron.turnIn(
	patron.emptyState(),
	catalog,
	{ turnInId = "turn-in-3", orderId = "order-a", realmId = "north", held = 5, atSec = 345620 }
)
assert(not short.ok and short.reason == "goods_insufficient")
local nextWeek = patron.turnIn(
	paid.state,
	catalog,
	{ turnInId = "turn-in-4", orderId = "order-a", realmId = "north", held = 6, atSec = 345600 + 604800 }
)
assert(nextWeek.ok and nextWeek.payout == 24)

local order =
	{ id = "supply", rewardId = "reward-a", repeatable = false, steps = { { id = "s", tag = "t", targetCount = 1 } } }
local accepted = assert(Orders.work.step(Orders.work.emptyState(), order, { kind = "accept" }, 1))
assert(accepted.state.phase == "accepted" and accepted.accepted)
