# Economy

[API reference](../api.md) · [Signatures](../api-signatures.md)

## market

Coordinate listings, fills, fees, wallet holds and economic conservation.

[market.luau](../../examples/snippets/market.luau) begins with its require:
```luau
local Market = require("@play/src/core/market")
```

Configure a book, list goods into a realm-local state, fill the listing against the buyer's hold and replay the same operation, as in [market.luau](../../examples/snippets/market.luau):
```luau
local book = Market.book.book(settings)
local empty = assert(book.emptyState("north", "copper_ore"))
local listed = book.apply(empty, listing, 1000)
assert(listed.ok and assert(listed.state).listings[1].listingId == "list-1")
local filled = book.apply(listed.state, purchase, 1010)
assert(filled.ok and assert(filled.state).burnedCoin == 2 and #assert(filled.state).listings == 0)
local proceeds = assert(book.receiptsFor(filled.state, 11))
assert(#proceeds == 1 and proceeds[1].kind == "proceeds" and proceeds[1].coin == 38)
assert(book.apply(filled.state, purchase, 1011).replayed)
```

**State shape.** Book `State` contains listings, operations and receipts. Wallet `State` retains pending holds/claims.
Conservation `Totals` and `Audit` compare both sides.

**Operations.** Signatures: [conservation](../api-signatures.md#coremarketconservation),
[goods](../api-signatures.md#coremarketgoods), [locker](../api-signatures.md#coremarketlocker),
[wallet](../api-signatures.md#coremarketwallet).
- [book](../api-signatures.md#coremarketbook): `book`; `book(config)` returns `apply`, `emptyState`, `feeFor`, `knowsOperation`, `projectReceipt`, `projectState`, `receiptsFor`, `search`.

**Required host operations.** Supply book/fee/expiry rules, goods classification, account conversion, identifiers,
clocks and durable coordination. The game provides realm admission and storage. Listings store their expiry and every
server compares it. Supply wall time comparable across servers and restarts; see [shared time](../api.md#shared-time). The host
must limit how often one actor calls `book.apply`. `maxOperationsPerActor` counts only accepted `list`, `cancel` and
`fill` commands inside `actorWindowSec`. A refused command returns no state, so the book cannot count it: a thousand
refused commands cost the actor nothing here. Spend a per-actor budget before each `apply`, for example a
[remote admission](roblox-remote.md#roblox-remote-admission) lane.

Set `settledRetentionSec` and `fenceReserve` on a shared durable book. Without them it keeps every operation for
`operationRetentionSec`, so enough trades close it to everyone. The book drops an operation early only after an `ack`
names it in `settledOpIds`. Name only operations the reporting wallet held itself and has saved: two wallets that share
an actor id cannot vouch for each other. Make `settledRetentionSec` longer than any write your store may still deliver.

Receipts stay on a book until their owner claims them, and a book holding `maxReceipts` refuses every trade. Set
`maxParcels` and give each owner a [locker](../../src/core/market/locker.luau) so absent owners cannot close it:

1. `spill` moves receipts, unchanged, from the owners with the most into the book's outbox. Each parcel has a serial
   that never repeats.
2. `deliver` puts a parcel in its owner's locker. The locker ignores a serial it has already passed, so a repeated or
   late delivery changes nothing.
3. `clear` removes the parcel from the outbox. Send it only after `deliver` succeeds.

Never delete a locker or restore a book or locker on its own: the serials in both are what stop a parcel landing twice.

When characters on one account have separate wallets, send `characterId` with `list`, `cancel`, `fill` and `ack`, and
pass it to `receiptsFor` and `Wallet.claim`. A listing stores it as `sellerCharacterId`, and every receipt it leads to
stores `ownerCharacterId`, on the book, in a parcel and in the locker. Only that character can cancel the listing, or
claim or acknowledge the receipt. Limits still count the whole account. Rows stored without a character stay open to the
account. Before paying such a receipt, send `bind` to the book or locker that holds it and pay only the receipts it
returns: the first character to bind a receipt keeps it. `Wallet.claim` refuses an unbound receipt as `receipt_unbound`
when it is given a character.

**Runnable example.** `lute run tools/gate.luau --file src/core/market/book.verify.luau --name "lists into a 48-hour realm-local book at the default 5% burning cut"`

**Invariants.** Goods and coin are conserved across holds and settlement except configured burns. Receipt replay is
idempotent. Refused or uncertain work cannot silently grant value.

## mail

Manage attachment [custody](../api.md#terms), claims, returns and uncertain-write recovery.

[mail.luau](../../examples/snippets/mail.luau) begins with its require:
```luau
local Mail = require("@play/src/core/mail")
```

Build the mailbox over your profile conversion, escrow the sender's attachments and advance the envelope until the recipient is credited, as in [mail.luau](../../examples/snippets/mail.luau):
```luau
local mailbox = Mail.mailbox.mailbox(config)
local mailId = assert(mailbox.id(11, "send-1"))
local parcel = { coin = 5, items = { { itemId = "copper_ore", count = 2 } } }
local prepared = assert(mailbox.prepare(mailId, 11, 20, parcel, 100, 60))
local escrowed = assert(mailbox.debit(sender, prepared.attachments))
local sent = assert(mailbox.advance(prepared, "dispatch"))
local claiming = assert(mailbox.advance(sent, "claim"))
local received = assert(mailbox.credit(recipient, claiming.attachments))
local claimed = assert(mailbox.advance(claiming, "deliver"))
assert(claimed.phase == "claimed" and mailbox.advance(claimed, "claim") == nil)
assert(escrowed.balance == 2 and escrowed.goods.copper_ore == 1)
assert(received.balance == 5 and received.goods.copper_ore == 2)
```

**State shape.** `Envelope` contains phase, sender/recipient, attachments and receipts. `Pointer` indexes mailbox
entries; `Account` holds coin and inventory.

**Operations.** Signatures: [mailbox](../api-signatures.md#coremailmailbox).

**Required host operations.** Supply profile/account conversion, bag capacity, item admission, limits, time and
identity. Persist mailbox transitions and account effects atomically. An envelope stores `createdAt`, `expiresAt` and
`returnedAt` as whole numbers. Supply wall time comparable across servers and restarts; see [shared time](../api.md#shared-time).

**Runnable example.** `lute run tools/gate.luau --file src/core/mail/mailbox.verify.luau --name "reads detached envelopes and refuses malformed or executable stored values"`

**Invariants.** Malformed/executable records refuse. Accepted reads are detached. Attachments cannot be claimed twice or
duplicated by return/recovery. The `mailbox` module table and every `mailbox(config)` result are frozen; the
configuration is not.

## trade

Settle mutually confirmed, revisioned offers and retain recovery receipts.

[trade.luau](../../examples/snippets/trade.luau) begins with its require:
```luau
local Trade = require("@play/src/core/trade")
```

Configure the exchange limits, record one side's offer and settle only after both players lock and confirm the same revision, as in [trade.luau](../../examples/snippets/trade.luau):
```luau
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
```

**State shape.** `State` holds offers, revision, locks, confirmations and settlement phase. Receipt records/wire
maps/pointers retain exact grant identity.

**Operations.** Signatures: [exchange](../api-signatures.md#coretradeexchange),
[receipt](../api-signatures.md#coretradereceipt).

**Required host operations.** Supply item/count/coin/user/revision bounds, receipt policy and authoritative identities.
The game handles proximity/admission and atomically persists both accounts.

**Runnable example.** `lute run tools/gate.luau --file src/core/trade/exchange.verify.luau --name "resets both locks and confirmations whenever an offer changes"`

**Invariants.** Offer edits clear both parties' locks and confirmations. Stale revisions refuse. Settlement and grant
receipts prevent duplicate application. The `exchange` module table and every `exchange(config)` result are frozen; the
configuration is not.

## vendors

Buy and sell against configured vendors, finite stock and owner-scoped buyback.

[vendors.luau](../../examples/snippets/vendors.luau) begins with its require:
```luau
local Vendors = require("@play/src/core/vendors")
```

Configure vendor arithmetic and admission, buy from finite stock, then sell an item back and reclaim it through the seller's own buyback receipt, as in [vendors.luau](../../examples/snippets/vendors.luau):
```luau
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
```

**State shape.** `State` contains stock and buyback receipts. `Account` is `{ gold, inventory }`. Operations return the
next vendor state, the account and a decision.

**Operations.** Signatures: [exchange](../api-signatures.md#corevendorsexchange).

**Required host operations.** Supply item admission, prices, inventory arithmetic, capacity, bounds, vendor catalog and
time. Persist state and account together; choose owner/vendor buyback keys. Buyback receipts store `expiresAt`. Supply
wall time comparable across servers and restarts; see [shared time](../api.md#shared-time).

**Runnable example.** `lute run tools/gate.luau --file src/core/vendors/exchange.verify.luau --name "purchases and sales exchange coin and holdings without mutating inputs"`

**Invariants.** A refusal returns both original inputs. Receipt IDs increase within state. Consumed buyback receipts
cannot apply twice.
