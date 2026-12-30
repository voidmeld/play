# Quest and profession adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-quest-durability

Coordinate journal hydration, dirty admission, coalesced saves, lease renewal and close draining. Import
[roblox/quest-durability](../../src/roblox/quest-durability.luau), call `configure(config)`, then `new(dependencies)`.
Session snapshots remain generic; a typed projection exposes only existence, revision and encoded quest progress to the
coordinator.

[roblox-quest-durability.luau](../../examples/snippets/roblox-quest-durability.luau) begins with its requires:
```luau
local Journal = require("@play/src/core/quest/journal")
local LeaseStores = require("@play/src/core/identity/character-lease-store")
local Leases = require("@play/src/core/identity/character-lease")
local ProfileSessions = require("@play/src/core/persistence/profile-session")
local QuestDurability = require("@play/src/roblox/quest-durability")
```

Configure journal and lease rules, your session ports and cadence, create the coordinator over your store and scheduling, then attach a character before accepting progress, as in [roblox-quest-durability.luau](../../examples/snippets/roblox-quest-durability.luau):
```luau
local durability = QuestDurability.configure({
	journal = journal,
	copyLease = lease.copy,
	renew = leaseStore.renew,
	release = leaseStore.release,
	session = session,
	snapshot = view,
	leaseSeconds = 20,
	renewSeconds = 5,
	retrySeconds = 1,
	defaultSaveDelay = 2,
	maxConsecutiveSaveFailures = 2,
	fenceLossReasons = { lease_stale = true, lease_lost = true, lease_expired = true, lease_not_owned = true },
}).new(ports)
local attached = durability.attach("hall", "character-1", "session-1", "acquisition-1")
```

**State shape.** Each attached character holds its session/acquisition identity, current lease/session state, opaque
snapshot, committed/pending journal, dirty storage map, retry count, scheduling flags and phase. Phases are active,
stopping, release or fenced. Durable records remain owned by the supplied store ports.

**Operations and required host operations.** `attach` acquires and hydrates before accepting writes.
`admitDirty(characterId, record)` validates a journal or current draft and queues it for saving. It returns a frozen
`{ ok, reason }`. `admitDirtyBatch(updates)` takes a list of `{ characterId, record }`. It installs every record or none
and returns a frozen `{ ok, refused }`. `refused` lists every refused entry as `{ index, characterId, reason }` in list
order. A malformed entry has no `characterId`. To save the valid entries of a refused batch, call `admitDirty` for each
one or resubmit the batch without the refused entries. `markDirty` and `markDirtyBatch` do the same work and return only
`ok`.

Admission applies the journal's storage rules, so a journal that could not be hydrated later is refused before it is
saved. `overwriteRecord` applies the same rules and reports the same record reasons.

| Reason | Cause |
| --- | --- |
| `not_attached` | The character has no attachment, or it ended while the lease was recovered. |
| `writes_stopped` | The attachment is stopping, releasing or fenced. When a save or lease refusal stopped it, the reason is that refusal instead. |
| `lease_reacquiring` | The lease lapsed and a reacquisition is in flight. |
| `lease_lost` | The lease lapsed. When a reacquisition was refused, the reason is that refusal instead. |
| `record_invalid` | The record is not a plain table. |
| `identity_mismatch` | The record names another character or zone. |
| a journal reason | The journal refused the record, for example `unsupported_version:<version>`, `invalid_quest_progress:<questId>`, `quest_progress_counts_missing:<questId>` or `reserved_quest_id:<questId>`. |
| `update_invalid` | Batch only. The entry is not a plain table or has no string `characterId`. |
| `character_duplicate` | Batch only. An earlier entry names the same character. |

The reasons and a refused batch appear in [roblox-quest-durability.luau](../../examples/snippets/roblox-quest-durability.luau):
```luau
local stuck = { quests = { errand = { status = "active", step = 2 } } }
local refused = durability.admitDirty("character-1", stuck)
local batch = durability.admitDirtyBatch({
	{ characterId = "character-1", record = progress },
	{ characterId = "character-2", record = progress },
})
assert(not refused.ok and refused.reason == "quest_progress_counts_missing:errand")
assert(not batch.ok and #batch.refused == 1 and batch.refused[1].index == 2)
assert(batch.refused[1].characterId == "character-2" and batch.refused[1].reason == "not_attached")
```

A journal saved by an earlier release can hold a step above 0 without counts. `attach` refuses it with
`quest_progress_counts_missing:<questId>` and releases the lease. Supply
`repairProgress = function(zoneId, characterId, questId, progress)` to repair such records. `attach` calls it for each
such quest, in ID order, with a frozen `{ status, step }`. Return the objective counts of that step, or `nil` to keep
the refusal. The host never guesses counts. A repaired attachment returns `repaired`, the repaired quest IDs, and queues
the repaired journal as dirty work, so the next flush stores it. `repaired` is absent when nothing was repaired. A hook
that raises refuses `quest_progress_repair_failed:<questId>`. Counts outside the journal bounds refuse with the
journal's count reason. A hook that detaches the character refuses `not_attached`. Every refusal leaves storage
unchanged.

`flush` serializes a save, retains work accepted during the operation and handles renewal/readback uncertainty.
`overwriteRecord` requires a validated full journal in a plain table and reports why it refuses one. An
`overwriteRecord` whose save fails puts back the unsaved progress it replaced, so the failed journal is not stored
later. Progress that `markDirty` accepted while that save ran is newer, so it stays queued instead, and the next `flush`
or `detach` stores it. A `flush` that finds a save in flight answers `save_in_progress`. While unsaved work is queued,
it also schedules another flush after the save delay. A save slower than that delay therefore does not stop later saves.
`stopWrites`, `detach` and `drain` stop admission, flush and release. `isAttached`, `canWrite` and `phase` expose
bounded lifecycle observations.

Supply journal and lease rules, lease renewal/release operations, session acquire/save ports, snapshot projection,
clock, store/key functions and owned scheduling. Configure failure limits, lease duration, renewal/retry cadence,
default coalescing delay and fence-loss reasons. `configure` raises unless `retrySeconds` is at most `renewSeconds` and
`renewSeconds + retrySeconds` is below `leaseSeconds`. Other servers compare the lease expiry, so the clock must be wall
time comparable across servers and restarts; see [shared time](../api.md#shared-time).

Lease renewal runs only when the `scheduleLeaseRenewal` dependency is supplied. A renewal that fails while the lease is
still live is tried again after `retrySeconds`. The wait doubles on each further failure, up to `renewSeconds`. However
far it has grown, the wait is cut so that the next try comes no later than `retrySeconds` before the lease ends. It is
never cut below `retrySeconds`.

Without `lapseRecovery`, any refused reacquisition of an expired lease fences the attachment. Supply
`lapseRecovery = { reasons, maxAttempts }` to keep it through a store outage longer than the lease: a refusal listed in
`reasons` keeps the phase, refuses new writes and retains accepted work. The host retries from `retrySeconds`, doubling
up to `renewSeconds`, and fences on any other refusal, on a changed snapshot, or when `maxAttempts` consecutive attempts
have failed. A caller's `detach` tries once immediately and counts toward the limit. List only store-availability
reasons. A listed refusal may have committed, so the next attempt reads the lease and snapshot again before any save;
the session acquire port must advance the snapshot revision when one holder takes over from another. Session/store ports
must report settled outcomes and uncertainty; snapshot metadata must describe authoritative readback. Keep storage
codecs, current schema/migrations, namespaces, catalog, numeric/status policy and native lifetime in the game.

The actor accepting an attachment must own its gameplay authority. Ordered reconciliation and dirty admission consume
the authoritative reducer's records. Scheduling callbacks may outlive a detach; the coordinator guards them against a
replacement attachment. The host owns scheduled resource cleanup.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/quest-durability.verify.luau`

Adopters retain their configured cadence and failure policy, status/event encoding, storage namespace and actual
yielding session/store integration checks. The fake session ports do not certify native storage durability or an
adopter's record compare-and-swap.

**Invariants**
- Identity and current lease ownership fence every save.
- An attachment accepts dirty work only while active and writable.
- Reacquisition refuses a changed snapshot rather than overwriting a newer record.
- A failed save retains dirty work; repeated failures stop further admission while allowing drain.
- Batch preparation cannot partially install dirty records. A refused batch names every refused entry.
- Every admission path and `attach` apply one journal rule set. An admitted journal can be hydrated again.
- Hydration never invents progress. Missing counts come only from `repairProgress`.
- Admission checks the attachment again after a lease recovery, so a stopped or replaced attachment takes no new work.
- Updates accepted during a save remain pending for a later flush.
- Closing releases only after pending work drains; failed release remains retryable.
- Old callbacks cannot advance a replacement attachment, and metatable payloads are refused.

## roblox-professions

Coordinate profession requests with authoritative world/profile commits.

[roblox-professions.luau](../../examples/snippets/roblox-professions.luau) begins with its requires:
```luau
local Catalog = require("../../tools/fixtures/profession-catalog")
local Professions = require("@play/src/roblox/professions")
local Skills = require("@play/src/core/professions/skills")
local Stacks = require("@play/src/core/inventory/stacks")
```

Create the profession host over your profile, world and commit operations, route a decoded request into it and step it on your clock, as in [roblox-professions.luau](../../examples/snippets/roblox-professions.luau):
```luau
local professions = Professions.new(deps, policy)
local intent = assert(Professions.decodeIntent("craft", "recipe", nil))
professions.handle(1, intent.action, intent.arg, intent.extra)
host.at = 1
professions.step()
local crafted = host.results[#host.results]
assert(crafted.ok and crafted.action == "craft" and crafted.recipeId == "recipe")
assert(host.profile.inventory.bar == 1 and host.profile.inventory.ore == 2)
professions.handle(1, "skin", nil, nil)
local refused = host.results[#host.results]
assert(not refused.ok and refused.reason == "no_corpse")
```

**State shape.** `ProfilePort`, `World` and typed payloads describe observed inputs and durable effects.

**Operations.** Signatures: [professions](../api-signatures.md#robloxprofessions).

**Required host operations.** Inject skill/craft/gather rules, profile read/commit, world target/session observations,
clock, random samples and dispatch.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/professions.verify.luau --name "reports why a fishing line was interrupted during a step"`

**Invariants.** Durable consumption precedes success. Interrupted sessions cannot grant. Replayed node claims do not pay
twice. The host drops a session on its first verdict other than `continue`. A fishing line interrupted during `step`
reports the session's own reason: `damaged`, `moved`, your `blocked` reason or `invalid_sample`. Work and fishing whose
sample stops being finite end with `invalid_sample` instead of running on. A `gather` or `skin` request for a row whose
profession is not in the catalogue reports `unknown_profession`.
