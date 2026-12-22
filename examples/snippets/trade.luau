--!strict

local Trade = require("@play/src/core/trade")

local limits = {
	maxItems = 8,
	maxCount = 100,
	maxCoin = 1000000,
	maxUserId = 9007199254740991,
	maxRevision = 1000,
	idLimit = 64,
}

local exchange = Trade.exchange.exchange(limits)
local opened = assert(exchange.empty("trade-1", 11, 20))
local parcel = { coin = 5, items = { { itemId = "copper_ore", count = 2 } } }
local state = assert(exchange.step(opened, 11, { kind = "offer", revision = 0, offer = parcel }))
for _, kind in { "lock", "confirm" } do
	state = assert(exchange.step(state, 11, { kind = kind, revision = 1 }))
	state = assert(exchange.step(state, 20, { kind = kind, revision = 1 }))
end
local settled = assert(exchange.settled(state))
assert(settled.phase == "settled" and settled.offers[11].items[1].count == 2)

assert(opened.revision == 0 and opened.phase == "open" and opened.offers[11].coin == 0)
assert(state.phase == "confirmed" and state.revision == 1 and exchange.settled(opened) == nil)
assert(select(2, exchange.step(settled, 11, { kind = "cancel", revision = 1 })) == "trade_locked")
assert(select(2, exchange.step(opened, 11, { kind = "lock", revision = 3 })) == "revision_stale")
assert(select(2, exchange.step(opened, 12, { kind = "lock", revision = 0 })) == "not_participant")
local locked = assert(exchange.step(assert(exchange.step(opened, 11, { kind = "lock", revision = 0 })), 20, {
	kind = "lock",
	revision = 0,
}))
local edited = assert(exchange.step(locked, 20, { kind = "offer", revision = 0, offer = { coin = 7, items = {} } }))
assert(locked.phase == "locked" and edited.phase == "open" and next(edited.locks) == nil)
assert(exchange.offer({ coin = -1, items = {} }) == nil and exchange.empty("trade-2", 11, 11) == nil)
