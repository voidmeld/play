# Matches

[API reference](../api.md) · [Signatures](../api-signatures.md)

## match

Admit and commit turns in a saved match: idempotent request receipts, revision and seat checks, clock skew, and per-kind
turn deadlines. Keep each player's list of saved matches within limits. Rate the two players when a match ends.

[match.luau](../../examples/snippets/match.luau) begins with its require:
```luau
local Match = require("@play/src/core/match")
```

Configure turn rules, admit the seat to move, commit its turn and replay the retried request as applied, as in [match.luau](../../examples/snippets/match.luau):
```luau
local turns = Match.turns.rules({ deadlines = { ranked = 600 }, clockSkew = 5, maximumPlayers = 2 })
local record = turns.new("match-1", { 11, 22 }, "ranked", board, 100)
local request = { id = "request-1", revision = record.revision, fingerprint = "place:5" }
local admission = turns.admit(record, 11, request, 160, record.state.turn, false)
assert(admission.status == "admitted" and admission.seat == 1)
local committed = turns.commit(record, 11, request, played, admission.at, false)
assert(committed.revision == 1 and committed.deadline == 760)
assert(turns.admit(committed, 11, request, 161, committed.state.turn, false).status == "applied")
local early = turns.admit(committed, 11, { id = "request-2", revision = 1, fingerprint = "place:1" }, 162, 2, false)
assert(early.status == "refused" and early.reason == "TURN")
```

**State shape.** `Record<S>` holds the players, the match kind, a revision, creation and update times, an optional
deadline, the game's own state `S` and a receipt per request. `Request` names a request id, the revision it was made
against and a fingerprint of its intent.

`Inbox<Row, Entry>` is one player's list: match ids in arrival order, the game's summary `Row` for each projected match,
and a pending `Entry` for each match whose write is not yet projected. The game keeps its own row and entry shapes and
reads them through `InboxConfig` accessors, so a stored list keeps its format.

For ranked search, supply validated entries, a pure `ticket` projection and a symmetric `samePool` predicate. Use one
time unit throughout. Tickets are active from creation up to, but excluding, expiry. Distinct players with different
ticket ids can meet within the longer waiter's rating window. It starts at `initialWindow`, grows by `step` every
`interval` and becomes unlimited at `unrestrictedAfter`. Use nonnegative whole limits and a positive interval and page
size.

Pass a dense page of at most `maximumCandidates` entries and a set of excluded player ids to `choose`. It returns the
original eligible entry with the nearest rating, then earliest creation, lowest player id and smallest ticket id, or
nil. The host owns paging, cancellation and atomic claims. Recheck both tickets before committing a pair.

For period leaderboards, choose a positive integer period and a nonnegative anchor in one time unit. For Monday weeks in
Unix milliseconds use 604800000 and 345600000. Pick a point cap that keeps the largest packed score at or below the
largest exact integer. More points rank first, then earlier achievement within the period, then lower player id. `page`
filters to the optional friends set plus the viewer before assigning ranks. `pinned` returns the viewer only when ranked
outside the returned page.

Validate contributions on the server and use one ledger per scope, period and player. `post` counts positive eligible
human ranked scores against another player. It deduplicates match id and move, credits only one match per opponent and
never backdates a combined score. Use colon-free match ids. `writer` takes a decoder (nil means empty), a ledger key
function and an ordered store selector. The ordered store uses decimal player ids. Supply actual committed snapshots
from retryable updates. On unconfirmed writes retry the same contribution. `repair` rebuilds a monotone projection from
a confirmed ledger.

`batch` consumes ordered, validated two-player history after the minimum scoring turns per seat. Pass a match-specific
progress key. The emitter takes revision, seat, positive points and recorded time and must confirm both ledger and
projection. Undated scores are skipped. Repeat pending batches with the same history or a newer authoritative revision.
The host checks freshness before posting.

Feed descending packed rows to `append` with a single period and scope per index. `prefix` withholds the last tie group
until a lower score arrives or the stream completes. Discard the index after a failed page advance or malformed input.
The host owns pagination, caches, identity lookup and the authority to read friends.

For invitations, bind your mode, language and viewer-specific game types to `invitations.new`. Validate the actor,
request id, display name, cursor and terms before calling. The server alone chooses whether `send` can start
immediately. Ordinary offers and rematches need recipient consent. Resolve `source` from a finished match the actor
participated in. It supplies the opponent and terms. Another request for that source reuses the active offer or accepted
game within retention.

Keep recipient mailboxes and sender outboxes in separate namespaces. Decode version 1 records, check the owner and entry
keys, enforce bounds and supply empty records for absent keys. `read` returns a snapshot and a code. `change` applies
its callback to a fresh private copy on each atomic retry. A returned refusal string discards that attempt. Return the
committed snapshot and code on success, or nil and a failure code on refusal or uncertainty. A missing sender
confirmation stops delivery. Sent history reads at most one page of references, newest first with ascending ids for
ties. A reference without a matching delivery has no invitation. Only an explicit retry attempts delivery.

Use one time unit for lifetime, retention and the authoritative clock. Bind `identity` to a fresh match id and private
seed. Both players’ blocks prevent new contact. Recipient opt-out stops new delivery. Accepted consent can recover after
expiry or a later block. Make `create` idempotent by match id. Return `saved` for durable success, `pending` for
uncertainty, and `closed` only on permanent refusal with no game created. `open` must check membership and return only
that actor’s view. Keep private entries on the server. The public projection omits seed and readiness.

For durable pairing, call `pairing.new` with two separately namespaced atomic stores and an authoritative clock.
Validate actors, ids, seed, dense two-id lists and entries before calling. Project each entry to search facts. Equality
must cover every immutable field. Decode version 1 records at the store boundary. A reserved or matched ticket carries
its pair id, other states have none. A pair holds two distinct ticket ids in ascending player order. A wrong identity is
a corrupt host record and raises an error.

A store returns success and the actual committed row, or nil for absence. An update may retry its pure transform. Nil
from the transform cancels a write. Report uncertain writes as unsuccessful. Reuse the same ticket ids, pair id and seed
on retry. Never reuse an id for a different transaction. Ticket replies are private to the authenticated owner.
Cancellation wins only while open.

`claim` reserves both tickets, optionally reserves an opponent guard and checks eligibility again before commit. Keep
`compatible` pure and time-aware. Only `eligible` may consult external policy outside transforms. A definitive guard
denial aborts the pair, while transient errors leave it repairable. Guard methods and `create` must be idempotent by
pair id. Report success only after all creation effects, including indexes, are durable. On an interrupted claim, retry
it or call `repair` by pair id. Committed consent survives expiry. Aborts release only their own reservations.
Completion requires both matched tickets and a complete pair readback.

`Standing` is one player's rating with games, wins, losses and draws. `rules` takes the initial rating, a floor,
`maximumGames`, the largest factor and a factor chosen from each standing. `maximumGames` is required: a whole number of
at least 1. `read` returns nil for a standing with more games, and `pair` raises for a standing that has reached it.
`pair` returns equal and opposite changes for a win, a loss or a draw (`winner` nil), never below the floor. `read`
returns nil for a stored standing that its counts cannot reach.

**Operations.** Signatures: [turns](../api-signatures.md#corematchturns), [inbox](../api-signatures.md#corematchinbox),
[pairing](../api-signatures.md#corematchpairing), [search](../api-signatures.md#corematchsearch),
[rating](../api-signatures.md#corematchrating).
- [invitations](../api-signatures.md#corematchinvitations): `new`, `sameTerms`, `public`. The service supports `send`, `rematch`, `list`, `sent`, `respond`, `cancel`, `allow`, `block` and `contact`.
- [leaderboard](../api-signatures.md#corematchleaderboard): `rules`, `empty`, `index`, `pinned`, `batch`. The rules supply period arithmetic, posting, projection, incremental ranking and paging.
- [regional-admission](../api-signatures.md#corematchregional-admission): `rules`, `host`; see [Regional admission](#regional-admission).

### Regional admission

Use `regional_admission` when many parties share one long-lived server for a region, such as an open battle. It holds
places for a whole party while its members travel, admits each player once, and keeps the place of a player who drops.

Reserve a party's places, claim one on arrival and keep it through a disconnect, as in [match.luau](../../examples/snippets/match.luau):
```luau
local allocated = Result.unwrap(region.allocate(region.empty(), owner, "default", "allocation-a", 100))
local routed = Result.unwrap(region.open(allocated, "allocation-a", "code-a", "server-a", 101))
local held = Result.unwrap(region.reserve(routed, owner, arrival, 110))
assert(held.slots["11"].state == "reserved" and held.slots["22"].state == "reserved")
local inside = Result.unwrap(region.claim(held, owner, server, arrival, 120))
local dropped = Result.unwrap(region.depart(inside, owner, server, arrival, false, 130))
assert(region.reconnect(dropped, owner, server, 11, 200).ok)
assert(Result.reason(region.reconnect(dropped, owner, server, 11, 250)) == "reconnect_missing")
```

`rules(config)` returns pure operations on a `State`. Each returns a [result](kernel-records.md#kernel-result) with new state, or a
refusal; the state you pass is unchanged.

| Operation | Purpose |
| --- | --- |
| `allocate`, `open` | Claim the right to reserve the region's server, then record its access code. Other callers get `allocation_pending` until `allocationSeconds` pass. |
| `reserve` | Hold a place for every member of the party and bind the requester's ticket. It refuses with `capacity_unavailable` unless the whole party fits. |
| `assign` | Check that a booting server is the one the route names, before it takes its lease. |
| `claim` | Turn a reservation into a place on the server that owns the region. Repeating it changes nothing. |
| `renew` | Record the owner's longer lease on every active place. Call it after each lease renewal. |
| `depart` | Free the place after a deliberate departure, or keep it for `reconnectSeconds`. |
| `reconnect`, `ticketOf` | Confirm a kept place and read the ticket to resume. |
| `restore` | Put a player back whose departure to another place failed. |
| `cancel` | Withdraw a reservation that was not used. The place stays held until it expires, and the same player can reserve it again. |
| `copy`, `empty` | Decode saved state, or start without any. |

A `Ticket` names the user, character, route and the fence of the character's lease. A reservation with an older fence is
refused. `Authority` is the lease of the server that runs the region. `claim`, `renew`, `depart`, `reconnect` and
`restore` refuse any other server and an expired lease. When a server is lost, its players keep their places for
`reconnectSeconds` after the last lease that `renew` recorded. When the lease and the boot time have both passed, the
next reservation allocates a new server and drops all old places.

`host(rules, deps)` runs these operations against one stored record of your own type `R`, so your authority lease and
match checkpoint can live in the same atomic record. Supply `records`: `copy` decodes the record and must keep every
field you own, `create` starts one, `view` returns its admission state and authority, and `install` returns a record
with new state. A record whose admission state is damaged must be refused by `copy`; `view` returns nil only when the
record has none. Also supply the store, its key, [shared time](../api.md#shared-time) in whole seconds, a fresh id,
`reserveServer`, `sleep` and the retry limits. `host.reserve` allocates the server when needed. It waits and retries on
`write_pending` and `allocation_pending`; other store failures are returned. After an uncertain failure, repeat the call
with the same ticket.
Check on the server that the private server has no owner before you call `assign`; the rules do not see that fact.
```sh
lute run tools/gate.luau --file src/core/match/regional-admission.lute.verify.luau
```

**Required host operations.** The game supplies its rules, the seat whose turn it is, an intent fingerprint and the
timeout outcome. Persist each committed record with a compare-and-swap on its revision through the
[kernel store](kernel-storage.md#kernel-store), and read it back before reporting success. Records, tickets, invitations and leaderboard
contributions store their times and deadlines. Those values need wall time comparable across servers and
restarts; see [shared time](../api.md#shared-time).

For the inbox, reserve the match in every player's list before writing it, write it, then project its summary with the
request's token. A crash between the steps leaves a pending entry that the next read confirms or clears. `reserve`
changes the list in place and returns a refusal (`PEER_LIMIT`, `ACTIVE_LIMIT` or `FULL`) or the id it evicted, so the
game can drop data it keeps for that match.

**Runnable example.** `lute run tools/gate.luau --file src/core/match/turns.verify.luau --name "replays a retried request as applied and refuses a reused request id"`

**Invariants.** A request id applies at most once; a retry with the same actor and fingerprint reports applied, and any
other reuse refuses. A commit advances the revision by one and never moves time backwards. Only an overdue match with a
seat to move expires, and the game decides its outcome.

An inbox counts open matches and unprojected pending entries against its limits, and evicts only the oldest finished
match that is neither pending nor pinned. A projection never replaces a newer row, and clears a pending entry only for
its own token.
