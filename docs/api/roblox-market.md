# Market adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-market

Coordinate market admission, catalog limits, cached book projections, merchant trades and item search. Import
[roblox/market](../../src/roblox/market.luau), call `configure(config)`, then `mount(dependencies)`.

[roblox-market.luau](../../examples/snippets/roblox-market.luau) begins with its requires:
```luau
local Books = require("@play/src/core/market/book")
local Market = require("@play/src/roblox/market")
local Result = require("@play/src/kernel/result")
local Settlement = require("@play/src/roblox/market-settlement")
local Store = require("@play/src/kernel/store")
local Wallets = require("@play/src/core/market/wallet")
```

Bind the order book to your atomic store, configure the host and mount it over your catalog, wallets and admission policy, then list, buy and trade with the merchant, as in [roblox-market.luau](../../examples/snippets/roblox-market.luau):
```luau
local ledger = assert(Settlement.bookLedger(book, { store = store, keyFor = keyFor, clock = clock }))
local market = assert(Market.configure(config).mount({
	book = ledger,
	catalog = catalog,
	walletFor = walletFor,
	realmFor = realmFor,
	clock = clock,
	newOpId = newOpId,
	tradingAllowed = tradingAllowed,
}))
assert(market.list(1, "ore", 2, 5).ok)
assert(market.join(2).ok and market.buy(2, "ore", 2, 5).ok)
assert(market.projection(2).materials[1].held == 2)
assert(market.npcSell(1, "ore", 1).ok and host.accounts[1].coin == 101)
```

**State shape.** `Catalog` describes material identities, labels, merchant prices and operation/search limits. `Item<R>`
contains display and filtering facts with the consumer's rarity type `R`. Each host instance caches books, per-subject
settlement handles, recovery admission and search filters. Authoritative coin, goods and receipt state remain in the
supplied wallets and books.

**Operations and host requirements.** `join` and `refresh` heal pending operations, claim receipts and refresh books.
`list`, `buy`, `cancel`, `listItem` and `buyItem` enforce admission and configured limits before calling settlement.
`npcSell` and `npcBuy` make a single durable wallet transition at catalog prices. `search`, `searchItems`, `listable`
and `projection` return server-owned views; `forget` releases caches.

Configure item facts, item-category policy, filter matching, settlement, book search, merchant wallet transition, fee
display and bounds. The instance supplies catalog, book ports, authoritative wallets, subject realm lookup, trading
permission, a clock and operation identities. Its clock must give wall time comparable across servers and restarts; see
[shared time](../api.md#shared-time). Wallets must expose available room as well as durable reads/writes. Use one host per owning
profile lifetime. Supply `lockers` to use the settlement's receipt lockers. Supply `characterFor(userId)` when each
character has its own wallet: the host drops its settlement when the character changes, hides the account's other
characters' listings and answers `market_unavailable` while it returns nil. Keep actual catalogs, class/equipment
policy, authentication, storage scope and UI in the game.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/market.verify.luau`

See also the [durability fixture](../../src/roblox/market-durability.verify.luau).

**Invariants**
- Shared-book trading requires permission and completed recovery admission.
- Merchant trades use the catalog's floor/ceiling and do not depend on shared-book permission.
- Purchases which exceed wallet room refuse before holding coin.
- Search filters are decoded and results come from server-owned cached books.
- Recovery failure remains pending and observes the configured retry interval.
- Display projections never write authoritative profiles.

## roblox-market-profile-wallet

Project a market wallet from an authoritative profile and apply paired writes as deltas. Import
[roblox/market-profile-wallet](../../src/roblox/market-profile-wallet.luau), call `configure(config)`, then
`create(dependencies)`.

[roblox-market-profile-wallet.luau](../../examples/snippets/roblox-market-profile-wallet.luau) begins with its requires:
```luau
local MarketWallet = require("@play/src/roblox/market-profile-wallet")
local Stacks = require("@play/src/core/inventory/stacks")
local Wallets = require("@play/src/core/market/wallet")
```

Configure the wallet host with your profile projections, create one wallet over the profile owner's read, update and save operations and apply a paired read and write, as in [roblox-market-profile-wallet.luau](../../examples/snippets/roblox-market-profile-wallet.luau):
```luau
local wallets = MarketWallet.configure(config)
local wallet = assert(wallets.create({
	userId = 1,
	materials = { "ore" },
	maxItemCount = 10,
	maxInventoryEntries = 2,
	readProfile = readProfile,
	updateProfile = updateProfile,
	saveProfile = saveProfile,
}))
local base = assert(wallet.read())
local bought = rules.npcTrade(base, "buy", "ore", 1, 5)
assert(bought.ok and wallet.write(bought.state))
assert(host.profile.coin == 95 and host.profile.bag.ore == 4)
```

**State shape.** The profile type and item source are generic. The configured projections expose coin, inventory, market
ledger and tradeable goods. `Wallet` supplies `read`, `write` and `room` to settlement. Each instance remembers one
paired read; the profile owner retains authoritative state and durability.

**Operations and host requirements.** `read` composes the current wallet and captures its baseline. `write` consumes
that baseline, applies the successor's deltas to the latest profile, installs its ledger and requests a durable save.
`room` reports current item room. `applyDelta` exposes the same pure projection for independent checks.

Configure wallet codecs, item source, profile projections, tradeable-goods policy, account writer, capacity, entries,
fit and unbound-count rules. Dependencies supply subject identity, material ids, profile read/update/save operations and
stack/entry bounds. Updates must complete their transform before returning and may retry. A save must report settled
durability. Keep one owning wallet coordinator per session and retain uncertain writes for settlement recovery.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/market-profile-wallet.verify.luau`

**Invariants**
- Writes preserve rewards or inventory changes received after the paired read.
- A consumed or missing baseline cannot authorize another write.
- Negative balances, bound removal and capacity overflow preserve the refused profile.
- The final transform's acceptance determines whether saving proceeds after a retry.
- Success requires the profile owner to confirm durable saving.
