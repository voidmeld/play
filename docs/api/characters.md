# Characters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## character-leases

Keep one character session authoritative across renewal, takeover, departure/arrival and deletion recovery. Import
[core/identity](../../src/core/identity/init.luau); it exports the component APIs and their types.

[character-leases.luau](../../examples/snippets/character-leases.luau) begins with its requires:
```luau
local Codec = require("@play/src/kernel/codec")
local Identity = require("@play/src/core/identity")
local Result = require("@play/src/kernel/result")
```

Create the record policy and the store coordinator, then acquire, renew and release one character through your atomic store port, as in [character-leases.luau](../../examples/snippets/character-leases.luau):
```luau
local record = Identity.character_lease.create(policy)
local leases = Identity.character_lease_store.create({ record = record, identityLimit = 32, zoneIdLimit = 16 })
local held = leases.acquire(port, keyFor, "character-1", "session-a", "claim-1", 0, 20)
assert(held.ok and held.value.revision == 1 and held.value.expiresAt == 20)
local rival = leases.acquire(port, keyFor, "character-1", "session-b", "claim-2", 10, 20)
assert(not rival.ok)
local renewed = leases.renew(port, keyFor, "character-1", "session-a", "claim-1", 1, 10, 20)
assert(renewed.ok and renewed.value.revision == 2 and renewed.value.expiresAt == 30)
local released = leases.release(port, keyFor, "character-1", "session-a", "claim-1", 2)
assert(released.ok and released.value.sessionId == nil)
```

**State shape.** `CharacterLeaseRecord` contains `schemaVersion`, `revision`, `characterId`, optional `zoneId`, optional
`sessionId`/`acquisitionId`, `expiresAt`, and explicit `retirement`/`arrival` slots. Each slot is either `false` or its
typed receipt. A retirement receipt identifies operation, fingerprint, fence and time; an arrival receipt identifies
session, acquisition, fence and time. An unowned row has both owner fields absent and zero expiry. Returned rows are
detached mutable values, allowing the game's atomic transform to compose them without changing its input. The owner,
revision and expiry projection uses the [kernel lease rules](kernel-storage.md#kernel-lease). Retirement and arrival remain domain
receipts, validated by the character record codec.

**Operations**

| Component | Operations |
| --- | --- |
| [character_lease](../../src/core/identity/character-lease.luau) | `create(config)` returns record `create`, `copy`, `equal`, witness/claim decoders, `retire`, `restore`, `arrive`, `retired`, and receipt readers. |
| [character_lease_store](../../src/core/identity/character-lease-store.luau) | `create(config)` returns atomic `acquire`, `renew`, `release`, `retire`, `restore`, and `arrive`. |
| [retirement](../../src/core/identity/retirement.luau) | `create(config)` returns `view` and `decide`: retire, restore, settled, orphan or invalid. |

The [signature appendix](../api-signatures.md#signature-appendix) contains every configuration field and result type.

**Refusal reasons.** `acquire` refuses with `identity_invalid`, `zone_invalid` or `time_invalid` before it touches
storage. From storage it refuses with `character_retired`, `identity_mismatch`, `revision_max`, `lease_held`, a codec
reason such as `record_invalid` or `schema_unsupported`, the store's own reason, `store_failure` or `readback_mismatch`.
`renew` refuses with `identity_invalid`, `revision_invalid`, `time_invalid` or `revision_max` before storage. From
storage it refuses with `lease_missing`, `character_retired`, `identity_mismatch`, `lease_not_owned`, `lease_stale`,
`lease_expired`, `revision_max`, a codec reason, the store's own reason, `store_failure` or `readback_mismatch`.
`release` refuses with `identity_invalid` or `revision_invalid` before storage. From storage it refuses with
`lease_missing`, `identity_mismatch`, `lease_not_owned`, `lease_stale`, `revision_max`, a codec reason, the store's own
reason, `store_failure` or `readback_mismatch`. `lease_stale` means the caller still holds the lease at another
revision. Read the lease and continue from its revision. `lease_not_owned` means the stored lease does not prove the
caller holds it. Stop writing for that session. `readback_mismatch` and `store_failure` mean storage did not confirm the
write. They say nothing about who holds the lease.

**Required host operations.** Supply the saved schema, numeric/string bounds and a pure `migrate(unknown) -> unknown`
projector. The projector must leave its input unchanged; its result still passes the full record validator. An identity
projector deliberately refuses older schemas. Migration rules and their rollout belong to the game. Factories snapshot
scalar configuration; retirement also copies its phase maps. Phase sets must be disjoint.

Supply the [atomic store port](kernel-storage.md#kernel-store) and a character-key builder. The port includes uncached reads and
atomic updates. A canceled callback that observes an apparent replay still requires an uncached read confirming the
expected record or permitted absence. Transport failures retain their actual reason; an earlier callback observation
never turns into success without durable readback. A refusal may come from the read before the update or from the
update's last callback run. A store failure that carries no reason answers `store_failure`. Restoring an absent key
confirms uncached absence and returns the unowned empty record without a write. Acquisition, retirement and arrival
require complete-record receipts.

`acquire` reads the lease through the port's uncached `read` before it updates. When that row is retired, at its last
revision, or held by a session that counts as live, `acquire` returns the refusal and runs no update. In every other
case the update decides, as before. That includes a read that fails, raises or returns a row that cannot be decoded. The
port's `read` must be uncached. A cached read can keep answering `lease_held` after a release until the cache expires. A
granted `acquire` costs one read and one update. A refusal that the read decides costs one read. A refused `retire`,
`restore` or `arrive` cancels its update and writes nothing.

Pass authoritative timestamps, TTL and session-liveness observations. The timestamps are stored and compared across
servers, so they must be [shared time](../api.md#shared-time). Optional live-session callbacks control early takeover and
retention of a lapsed lease. Without an early-liveness callback, an unexpired foreign session holds its lease. Use the
same identity/zone limits in the store and record policy. The game owns the namespace, leases' durable ordering, caller
authentication, session scheduling, deletion phase maps and notices. These modules never discover services or write
storage themselves.

**Runnable example.** `lute run examples/character-leases/run.luau`

The [complete example](../../examples/character-leases/run.luau) uses a distinct schema and small bounds, then drives the
real store coordinator through the [verification host](../../tools/fixtures/character-leases.luau).
It acquires, retires, drains the old owner, restores and consumes an arrival receipt once.
```sh
lute run tools/gate.luau --file src/core/identity/character-lease.verify.luau --file src/core/identity/retirement.verify.luau
```

**Invariants**
- Renewal and release require exact character, session, acquisition and revision. Expiry is an exact boundary.
- Only `acquire`, `renew` and `release` advance `revision`. `retire`, `restore` and `arrive` change their receipt slot
  and keep `revision`, owner and expiry, so a retired character's holder releases with the revision it already holds.
- `release` answers success only to the caller that freed the lease. A caller that finds the lease free at
  `expectedRevision + 1` succeeds only if this repository saw it hold the lease at `expectedRevision` through the same
  store port.
- Any other caller that finds the lease free at the next revision gets `lease_not_owned`. The stored row keeps no trace
  of who released it.
- A repository keeps that proof in memory for at least the next 1024 releases of other keys. A retry through another
  repository, another port object or another server gets `lease_not_owned`; the lease is free either way.
- A `renew` that finds the lease already at `expectedRevision + 1` succeeds when the stored expiry equals `now + ttl`.
  Otherwise it answers `lease_stale`.
- `renew` answers `readback_mismatch` only when its own write reads back differently. A late duplicate never gets a
  storage-fault reason.
- A cancelled callback with no recorded cause answers `store_failure` in every operation.
- A row that the record policy cannot decode or build answers the codec's reason, or `record_invalid` when the codec
  gives none. This holds for mismatched store and record limits too.
- Arrival requires the acquired revision to exceed its departure fence; another holder cannot reuse a consumed
  departure.
- Only the retirement operation with the matching fingerprint and an adequate fence can restore its tombstone.
- Retired characters cannot acquire or arrive, while their existing owner can drain and release.
- Replay preserves receipts. Callback retries clear provisional results. Unconfirmed, forged or failed readback does not
  become success.
- Saved rows require both receipt slots. Schema, limits and planner phase admission come from caller policy.

The holder's replayed release settles and a bystander's does not; a held lease refuses a late acquire without a write; a late duplicate renewal is stale, as in [character-leases.luau](../../examples/snippets/character-leases.luau):
```luau
local replayed = leases.release(port, keyFor, "character-1", "session-a", "claim-1", 2)
assert(replayed.ok and replayed.value.revision == 3)
local bystander = leases.release(port, keyFor, "character-1", "session-b", "claim-2", 2)
assert(not bystander.ok and bystander.reason == "lease_not_owned")
local second = leases.acquire(port, keyFor, "character-1", "session-b", "claim-2", 31, 20)
assert(second.ok and second.value.revision == 4)
local spent = writes
local late = leases.acquire(port, keyFor, "character-1", "session-c", "claim-3", 40, 20)
assert(not late.ok and late.reason == "lease_held" and writes == spent)
local extended = leases.renew(port, keyFor, "character-1", "session-b", "claim-2", 4, 40, 20)
assert(extended.ok and extended.value.revision == 5 and extended.value.expiresAt == 60)
local duplicate = leases.renew(port, keyFor, "character-1", "session-b", "claim-2", 4, 41, 20)
assert(not duplicate.ok and duplicate.reason == "lease_stale")
```

The executable character-lease suite owns generic record, receipt, atomic-store and handoff regressions. It rejects
missing, malformed and foreign receipt fields, fences every holder identity, compares complete records and preserves
detached replay results. Adopters retain checks for their configured schema, migrations, limits and native persistence
wiring. Atomic cases cover replayed acquisitions, malformed stored rows, foreign identities, exact expiry, terminal
revision reserve, retired-owner draining and durable receipt recovery. Store callback retries and uncached readback
remain observable at each adopter's native adapter.

See [adoption](../adoption.md) for consumer boundary and cutover requirements.

## character

Coordinate death observations, recovery timers and cancellable body replacement.

[character.luau](../../examples/snippets/character.luau) begins with its require:
```luau
local Character = require("@play/src/core/character")
```

Create the respawn host over your injected dependencies, track a player, schedule recovery after an observed death and let the timer respawn it, as in [character.luau](../../examples/snippets/character.luau):
```luau
local host = Character.respawn_host.create(deps)
host.track("player-1")
died()
host.schedulePending("player-1")
assert(host.pendingAt["player-1"] == 0 and respawns == 0)
advance(5)
assert(respawns == 1 and host.pendingAt["player-1"] == nil)
```

**State shape.** A `Host<P,C,O>` owns character generations and watches; `Observation<C>` carries current body/death
observations.

**Operations.** Signatures: [respawn-host](../api-signatures.md#corecharacterrespawn-host).

**Required host operations.** Inject ownership, observe/connect, schedule/cancel, current-session checks, spawn, body
validation and destination restoration from `Dependencies`.

**Runnable example.** `lute run tools/gate.luau --file src/core/character/respawn-host.verify.luau --name "uses authoritative death state after a previously live body disappears"`

**Invariants.** A body change revokes old waits. Spawn retries are bounded. Restoration requires a current session and
valid new body.
