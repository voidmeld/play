--!strict

local Books = require("@play/src/core/market/book")
local Result = require("@play/src/kernel/result")
local Settlement = require("@play/src/roblox/market-settlement")
local Store = require("@play/src/kernel/store")
local Wallets = require("@play/src/core/market/wallet")

local Economy = require("../../tools/fixtures/economy")

local book = Books.book(Economy.book)
local wallet = Wallets.wallet(Economy.wallet)
local host = Economy.market({
	assert(wallet.emptyState(1, 100, { ore = 5 })),
	assert(wallet.emptyState(2, 100, {})),
}, 100)
local store: Store.Port = host.store
local keyFor, clock, newOpId, walletFor = host.keyFor, host.clock, host.newOpId, host.walletFor

local settlement = Settlement.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = 500 })
local ledger = assert(Settlement.bookLedger(book, { store = store, keyFor = keyFor, clock = clock }))
local seller = assert(settlement.create({ book = ledger, wallet = walletFor(1), clock = clock, newOpId = newOpId }))
local buyer = assert(settlement.create({ book = ledger, wallet = walletFor(2), clock = clock, newOpId = newOpId }))
local listed = seller.consign("north", "ore", 2, 5)
assert(listed.ok and not listed.pending and host.accounts[1].goods.ore == 3)
local bought = buyer.buy("north", "ore", 2, 5)
assert(bought.ok and host.accounts[2].coin == 90)
assert(buyer.claimAll("north", "ore").ok and host.accounts[2].goods.ore == 2)
assert(seller.claimAll("north", "ore").ok and host.accounts[1].coin > 100)

local state = assert(ledger.read("north", "ore").state)
assert(host.accounts[1].coin + host.accounts[2].coin + state.burnedCoin == 200)
assert(Result.unwrap(store.read("book/north/ore")) ~= nil and seller.heal().ok)
local poor = buyer.buy("north", "ore", 1, 5)
assert(not poor.ok and not poor.pending and host.accounts[2].coin == 90)
local unbound, reason = settlement.create(nil)
assert(unbound == nil and reason == "dependencies_invalid")
