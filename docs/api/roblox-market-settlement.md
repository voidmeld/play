# Market settlement

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-market-settlement

Coordinate an authoritative wallet with a shared order book without assuming cross-store atomicity. Import
[roblox/market-settlement](../../src/roblox/market-settlement.luau) and call `configure(config).create(dependencies)`. Call
`bookLedger(core, dependencies)` to bind the order book's `BookService` to one atomic store.

[roblox-market-settlement.luau](../../examples/snippets/roblox-market-settlement.luau) begins with its requires:
```luau
local Books = require("@play/src/core/market/book")
local Result = require("@play/src/kernel/result")
local Settlement = require("@play/src/roblox/market-settlement")
local Store = require("@play/src/kernel/store")
local Wallets = require("@play/src/core/market/wallet")
```

Configure settlement with your wallet transitions, bind the order book to an atomic store with bookLedger and settle one listing, purchase and claim between two wallets, as in [roblox-market-settlement.luau](../../examples/snippets/roblox-market-settlement.luau):
```luau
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
```

**State shape.** The wallet contains coin, goods, pending consign/buy operations and claimed receipt identities. The
order book contains listings, durable operation fences and unacknowledged receipts. The coordinator keeps one in-memory
exclusion flag per instance; durable recovery lives in those stores.

**Operations and host requirements.** `consign` saves a goods debit before listing; `buy` saves a coin hold before
filling an order. `cancel` claims returned goods. `claimAll` saves eligible receipt credits as one wallet batch before
acknowledgment. `heal` resolves pending operations by writing a durable known/voided book fence.

Supply configured wallet transitions, book receipt projection and the wallet's matching recovery retention. Bind the
book's atomic `apply` and `read` ports, authoritative wallet read/durable write, optional per-item room, a clock and
unique operation identities. The clock must give wall time comparable across servers and restarts; see
[shared time](../api.md#shared-time). A definitive refusal may refund; an uncertain outcome must remain pending. Only one
coordinator may own a session's wallet. Wallet writes must report settled durability and preserve the profile
transaction/lease policy. The game retains catalog policy, realm admission, storage namespaces, wallet projection and
native UI.

`bookLedger(core, dependencies)` returns a `BookService` that keeps one order book per realm and material under
`keyFor(realm, material)` in the supplied atomic `Store`. `core` is the configured order book (`emptyState`,
`projectState`, `apply`). An exact command replay answers without writing; a book refusal is definitive and writes
nothing; any storage failure, including one after the write landed or a retried transform that refuses after an earlier
attempt produced a state, is ambiguous. An unreadable stored book is refused as `book_invalid`. Missing dependencies
return `dependencies_invalid`.

`lockerLedger(core, dependencies)` returns a `LockerService` with one locker per realm and owner under
`keyFor(realm, ownerId)`, with the same outcome rules and `locker_invalid` for an unreadable locker.

Pass `lockers` to `create` and `relief` to `configure` to keep unclaimed receipts from closing a book. After a trade
leaves `relief.receipts` or more on the book, the coordinator moves `relief.owners` owners' receipts to their lockers. A
trade refused as `book_saturated` does the same and is tried once more. `consign` refuses with `receipts_unclaimed`
while the owner's locker holds `relief.unclaimed` receipts, and counts them again every `relief.listings` listings.

`claimEvery(realm, books)` collects the named books and the locker. It acknowledges everything the wallet has already
credited before crediting anything new, `claimBatch` receipts at a time. Name every book the owner can trade in, and
keep `claimBatch` at half the wallet's `claimedWindow` or less: a receipt must never leave the wallet's memory while it
can still be claimed.

Pass `characterId` to `create` when the wallet belongs to one character of an account. The coordinator then lists,
cancels, claims and counts waiting receipts for that character only. It binds a receipt stored without a character
before it credits it, which costs one more write for each batch that holds one. If the bind is refused or its reply is
lost, nothing is credited and the next claim reads again. A receipt that does not fit the wallet is not bound.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/market-settlement.verify.luau`

See also the [recovery fixture](../../src/roblox/market-recovery.verify.luau),
[overflow fixture](../../src/roblox/market-overflow.verify.luau),
[character fixture](../../src/roblox/market-character.verify.luau).

**Invariants**
- A book mutation follows a durable wallet debit or hold.
- An uncertain book outcome never authorizes a refund without a committed void fence.
- Receipt credits are durable before acknowledgment; replay cannot credit them twice.
- Claims which exceed item room remain on the book.
- Expiry sweep failure does not block already-visible claims.
- Holds beyond recovery retention remain for audit rather than risking duplicate credit.
