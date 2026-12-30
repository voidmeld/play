# Mail and trade adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-mail

Coordinate receipt-backed mail delivery between authoritative profiles and an envelope store. Import
[roblox/mail](../../src/roblox/mail.luau), call `configure(config)`, then `create(dependencies)`. Call `inbox` to bind
envelopes and per-player indexes to one store, and `hub` for a per-viewer mailbox panel.

[roblox-mail.luau](../../examples/snippets/roblox-mail.luau) begins with its requires:
```luau
local Mail = require("@play/src/roblox/mail")
local Mailbox = require("@play/src/core/mail/mailbox")
local Transfer = require("@play/src/roblox/profile-transfer")
```

Configure the mail host with your mailbox rules and profile projections, create it over your envelope store and session ports, then send and claim one attachment exactly once, as in [roblox-mail.luau](../../examples/snippets/roblox-mail.luau):
```luau
local mail = assert(Mail.configure(config).create(dependencies))
local sent = mail.send(1, {
	requestId = "gift",
	recipientId = 2,
	recipientCharacterId = "character-2",
	attachments = { coin = 5, items = { { itemId = "ore", count = 2 } } },
})
assert(sent.ok and profiles[1].coin == 15 and profiles[1].bag.ore == 1)
local claimed = mail.claim(2, "1:gift")
assert(claimed.ok and profiles[2].coin == 15 and profiles[2].bag.ore == 2)
assert(not mail.claim(2, "1:gift").ok)
```

**State shape.** The pure mailbox supplies `Envelope` and `Pointer` shapes. Envelopes contain sender and recipient
identities, optional character identities, attachments, timestamps and a durable decision phase. Profiles retain pending
hold/claim pointers and the transaction ledger under game-owned projections. The host keeps only in-flight exclusion and
rate windows in memory.

**Operations and host requirements.** `send` reserves inbox space, prepares an envelope, holds attachments and
dispatches it. `claim`, `returnMail` and `expire` choose durable outcomes. `recover` completes interrupted effects;
`admit` reconciles pointers on profile admission. `status` reads a participant's envelope.

Supply configured mailbox operations, profile lookup/update/commit, character and pointer projections, identity
decoding, storage and transaction namespaces, sender decoding and limits. The profile commit port must atomically
install its effect and transaction receipt, replay without duplicating effects and report the actual durability outcome.
Update callbacks may retry.

Per-instance dependencies supply envelope reads/atomic updates, active contexts, recipient lookup, tradeability and send
policy, inbox reservation/release, clock, TTL and session fencing selection. Store updates must return the committed
readback; uncertain writes are reconciled by reading. Envelope timestamps are stored and compared on every server.
Mail needs wall time comparable across servers and restarts; see [shared time](../api.md#shared-time). Keep native player decoding,
names, schemas and storage scope in the game. When session fencing is enabled, both profile and envelope character
identities must match.

`inbox(dependencies)` returns an `Inbox` over one atomic `Store`: envelopes under `envelopeKey(id)` and a bounded
per-player index under `indexKey(userId)` holding at most `limit` envelopes, which may not exceed `maxPointers`.
`reserve` adds an envelope to the sender's and recipient's indexes, answers a replay of the same request, and refuses a
changed replay as `request_conflict` or a full index. `release` and `releaseRecipient` free the slots; `list` reads one
player's index. The stored envelope key must be the `envelopeKey` prefix followed by the id. Invalid dependencies return
`dependencies_invalid`.

`hub(dependencies)` creates the service over `HubDependencies.inbox` and returns a `Hub`. `projection(userId)` binds the
viewer's current session and returns a `HubView`. It holds availability, `HubRow`s for the viewer's character, the used
index count against `maxEntries`, the latest `HubReply`, and coin and tradeable stacks (capped by the optional
`unboundCount`). It also holds a fresh `requestId` from `newId` and the recipients found by the last lookup. The first
projection after a session change loads the inbox. Each load reads the index once and checks at most `lettersPerLoad`
letters (default 8, or `maxPointers` if lower). It re-reserves an envelope found only in the index (or cancels it when
the recipient's index is full) and recovers letters and profile pointers that are not settled. The letter a command
names goes first, then letters not checked yet, with interrupted claims ahead. Checked letters and character names stay
in memory for the session. A letter not checked yet is listed from the index without `canClaim`. `remaining` counts
entries not checked yet: call `refresh` again after a pause while it is above zero. A failed letter read ends the load
and keeps the rows. The rows list what is still open: mail in transit or being decided, and expired mail for its sender
only. A row reports `canClaim` for the recipient before expiry and `canReclaim` for the sender of expired mail. It also
reports `stored` once the `returnWindowSec` after expiry or return has passed, whole `daysLeft`, a subject from the
first item label or `coinSubject`, and character names from `characterName` or `unknownName`.

`intent(player, request)` decodes the subject, requires the viewer's current session and its own player from
`playerFor`, and enforces the configured rate window. It accepts exactly these shapes.
`{ kind = "send", requestId, recipientId, recipientCharacterId, attachments }`, `{ kind = "lookup", characterName }`
(through the optional `recipients` resolver), `{ kind = "refresh" }`, and `{ kind = "claim" | "return" | "retry", id }`.
A retry recovers only mail the viewer can read. Unknown fields refuse as `request_invalid`; a busy or flooded viewer
gets `mail_busy`; a replaced session gets `session_replaced`; a thrown dependency becomes a pending `mail_unavailable`.
Each command loads the inbox once, except a `lookup` on a loaded inbox, which reads nothing. The reply stays on the view
until the next command or session. `refresh` loads directly and also reads checked letters again, least recently read
first. To keep reads for saves, refuse the store port's `read` while the store's `readBudget()` is low. `forget` drops
the viewer's panel state. `account` projects coin and inventory from a profile.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/mail.verify.luau`

See also the [durability fixture](../../src/roblox/mail-durability.verify.luau),
[hub fixture](../../src/roblox/mail-hub.verify.luau).

**Invariants**
- Reusing a request with different participants or attachments refuses the conflict.
- A hold and its pointer are installed together through an idempotent transaction.
- A durable decision precedes delivery; retries cannot duplicate the transfer.
- Unreadable decisions remain pending without authorizing new effects.
- Replacement characters cannot receive another character's attachment.
- Inbox release and pointer cleanup remain recoverable after the transfer settles.
- A claimed envelope never returns or expires, and a returned envelope never delivers.
- A panel lists and acts only for the viewer's current character and session.

## roblox-trade

Coordinate a durable, revisioned two-profile exchange over injected profile and receipt stores. Import
[roblox/trade](../../src/roblox/trade.luau), call `configure(config)`, then `create(dependencies)`. Call `mount` to serve
the intent remote, or `hub` for a per-viewer trade panel over the same service.

[roblox-trade.luau](../../examples/snippets/roblox-trade.luau) begins with its requires:
```luau
local Exchange = require("@play/src/core/trade/exchange")
local Receipt = require("@play/src/core/trade/receipt")
local Trade = require("@play/src/roblox/trade")
local Transfer = require("@play/src/roblox/profile-transfer")
```

Create the trade service from your configured exchange policy and host ports, then open an exchange, place a revisioned offer and watch a stale request refuse, as in [roblox-trade.luau](../../examples/snippets/roblox-trade.luau):
```luau
local trade = assert(Trade.configure(policy).create(deps))
local opened = trade.intent(first, { kind = "open", targetUserId = 2 })
local tradeId = assert(opened.tradeId)
local offered = trade.intent(first, {
	kind = "offer",
	tradeId = tradeId,
	revision = 0,
	offer = { coin = 5, items = { { itemId = "copper_ore", count = 2 } } },
})
local stale = trade.intent(second, { kind = "lock", tradeId = tradeId, revision = 0 })
local current = assert(trade.stateFor(2))
```

**State shape.** `Account` projects coin, inventory and pending receipt pointers from the game's profile. `State`
extends the pure exchange state with captured character and session identities. Durable receipts contain both offers,
characters, the reviewed revision, decision and grant markers. The game retains its profile schema, storage namespaces,
migration and item policy.

**Operations and host requirements.** `intent` admits an authenticated subject's open, offer, lock, confirm or cancel
request. `recover` reconciles a durable decision; `admit` recovers pointers for an arriving character. `playerRemoving`
cancels an active exchange; `sweepExpired` cancels expired offers. `state` and `stateFor` expose the current exchange
view.

`mount(dependencies)` creates the service and serves one remote named by `intentRemote` (default `TradeIntent`) through
`Bus.serve`. Each request's `Result` goes to `result`; while `paused` returns true, requests receive `trade_paused` and
nothing changes. It also subscribes `admit` and `playerRemoving` to the host's profile admission and departure signals.
`Mounted.dispose` releases all three subscriptions. A missing bus, result sink, signal or `schedule` returns
`remote_unavailable`.

`hub(dependencies)` returns a `Hub` for a trade panel. `projection(userId)` binds the viewer's current session and
returns a `View`: coin, tradeable unbound stacks with labels, the open exchange as a `HubState` keyed by stringified
user id, a pending receipt id and the latest `HubReply`. The first projection after a session change admits that
character, so interrupted receipts recover before the panel renders. A settled or cancelled exchange stays visible as
the terminal reply after the state clears. `intent` accepts the same requests as the service plus
`{ kind = "retry", tradeId }`, which recovers only a trade the viewer is in or holds a pointer for. A replaced session
clears the viewer's earlier reply. `forget` cancels the viewer's exchange and drops their panel state. `HubDependencies`
adds `itemFor` labels, optional `nameFor` display names, and the `absentName` and `unknownItem` fallbacks.

Supply pure exchange and receipt codecs, account projection, capacity and unbound-item rules, profile lookup,
related-profile policy and transaction receipt admission. Supply a profile commit operation which atomically records a
transaction with its effect and returns the actual durability outcome. Repeated transaction identifiers must replay
without applying their effect again.

The receipt store's update callback may retry. It must return its committed value, or an uncertain failure which the
coordinator can reconcile by reading. `profileFor` must resolve an active exact session. Context identities,
authenticated subject identity, positions, authorization, identifiers, clock and optional expiry scheduling come from
the host. Positions require finite x, y and z. Receipts store the clock's value. Trades need wall time comparable
across servers and restarts; see [shared time](../api.md#shared-time). Receipt codecs must admit its range.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/trade.verify.luau`

See also the [durability fixture](../../src/roblox/trade-durability.verify.luau),
[hub fixture](../../src/roblox/trade-hub.verify.luau). Panels never confirm an unseen revision, revive a cancelled exchange
or deliver into another character on the same account.

**Invariants**
- Consent applies only to the reviewed offer revision and captured sessions.
- Both holds precede a committed decision; a cancelled decision refunds recorded holds once.
- A committed decision remains recoverable until both grants and pointer cleanup settle.
- Unreadable or malformed decisions never authorize moving either account.
- Profile transaction replay cannot duplicate holds, grants or refunds.
- Game policy, profile projection and native remote lifetime remain outside the coordinator.
- Pausing the mounted remote refuses requests without touching any exchange.
- A panel confirms only the revision it saw, and a retry recovers only the viewer's own trade.
