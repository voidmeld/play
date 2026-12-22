--!strict

local Market = require("@play/src/core/market")

local settings: Market.BookConfig = {
	listingTtlSec = 3600,
	minFeeBps = 300,
	maxFeeBps = 500,
	defaultFeeBps = 500,
	maxListings = 600,
	maxReceipts = 2000,
	operationRetentionSec = 86400,
	actorWindowSec = 3600,
	maxReceiptsPerOwner = 160,
	maxOperations = 4096,
	maxOperationsPerActor = 256,
	maxListingsPerSeller = 20,
	maxCount = 1000000,
	maxPrice = 1000000000,
	maxId = 128,
	maxTime = 1000000000000,
	maxCoin = 1000000000000,
	categoryPrefix = "category.",
	maxSearch = 20,
	realms = { north = true },
}

local listing: Market.BookCommand =
	{ kind = "list", opId = "list-1", actorId = 11, actorRealmId = "north", count = 5, unitPrice = 8 }
local purchase: Market.BookCommand = {
	kind = "fill",
	opId = "fill-1",
	actorId = 20,
	actorRealmId = "north",
	quantity = 5,
	ceilingUnitPrice = 8,
	holdCoin = 40,
}

local book = Market.book.book(settings)
local empty = assert(book.emptyState("north", "copper_ore"))
local listed = book.apply(empty, listing, 1000)
assert(listed.ok and assert(listed.state).listings[1].listingId == "list-1")
local filled = book.apply(listed.state, purchase, 1010)
assert(filled.ok and assert(filled.state).burnedCoin == 2 and #assert(filled.state).listings == 0)
local proceeds = assert(book.receiptsFor(filled.state, 11))
assert(#proceeds == 1 and proceeds[1].kind == "proceeds" and proceeds[1].coin == 38)
assert(book.apply(filled.state, purchase, 1011).replayed)

assert(empty.feeBps == 500 and #empty.listings == 0 and #assert(listed.state).listings == 1)
local bought = assert(book.receiptsFor(filled.state, 20))
assert(#bought == 1 and bought[1].kind == "purchase" and bought[1].goods == 5 and bought[1].coin == 40)
local short: Market.BookCommand = {
	kind = "fill",
	opId = "fill-2",
	actorId = 20,
	actorRealmId = "north",
	quantity = 5,
	ceilingUnitPrice = 8,
	holdCoin = 39,
}
assert(book.apply(listed.state, short, 1010).reason == "hold_insufficient")
assert(book.emptyState("south", "copper_ore") == nil)
