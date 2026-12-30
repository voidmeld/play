# Persistence and requests

[API reference](../api.md) · [Signatures](../api-signatures.md)

## persistence

Provide session exclusion, profile save lifetime, ordered stores and bounded shutdown.

[persistence.luau](../../examples/snippets/persistence.luau) begins with its require:
```luau
local Persistence = require("@play/src/core/persistence")
```

Take a session lock, refuse a second server while it is held and hand it over once it lapses, as in [persistence.luau](../../examples/snippets/persistence.luau):
```luau
local locks = Persistence.session_lock
local first = locks.tryAcquire(locks.copy(nil), "server-a", now, 60)
local held = assert(first.newState)
assert(locks.isLocked(held, "server-a", now))
assert(locks.tryAcquire(held, "server-b", now, 60).reason == "held")
assert(locks.tryAcquire(held, "server-b", now + 60, 60).granted)
```

**State shape.** `LockState` identifies a lease owner/expiry. `session_lock.copy` decodes a lock read back from storage:
a nonempty string owner and a finite expiry are kept, and any other shape decodes as unlocked with expiry zero. A
damaged lock lets the next session take over instead of holding the profile forever. Profile-session `State` tracks
dirty/in-flight generations. Store queues retain per-key ordering and operation outcomes.

**Operations.** Signatures: [profile-session](../api-signatures.md#corepersistenceprofile-session),
[session-lock](../api-signatures.md#corepersistencesession-lock),
[record-store](../api-signatures.md#corepersistencerecord-store),
[store-host](../api-signatures.md#corepersistencestore-host).

**Required host operations.** Supply clocks, retry/backoff/jitter, backend read/write/update, budgets, circuit policy,
lease authority and schema/readback validation. The game owns partition keys. A clock whose reading is stored, such as a
lock or lease expiry, must be [shared time](../api.md#shared-time).

`record_store.configure` takes a detached record codec, empty-record constructor, equality, identity/revision projection
and pure revision replacement. Its `read` distinguishes absence from failed reads; `update` checks the exact captured
record inside every atomic callback and verifies the committed readback. Configure the revision ceiling. Record layouts,
migrations, payload validation and partition namespaces remain in the adopter. Codec functions must reject invalid
records and never mutate input or perform effects.

### Store host dependencies

`store_host.create(config).real(name, state, circuit, dependencies)` returns a `Store` over one engine data store.
`name` labels its observations and queued writes. `circuit` is the game's `Circuit`: it decides when an attempt may run
and holds the queue of failed writes. The host keeps the callback of each queued write under `state`, by the id the
circuit gave it. Keep that table as long as its circuit holds writes. `dependencies` is a `RealDependencies` table:

| Field | Purpose | Unit and clock |
| --- | --- | --- |
| `raw` | The engine data store. The host calls its `GetAsync`, `SetAsync` and `UpdateAsync` as methods. | None |
| `sleep(seconds)` | Yields between retries and while the host waits for request budget. | Seconds, as `config.backoff` returns them |
| `jitter()` | Returns the number `config.retry` passes to its delay. `data-store.retryPolicy` multiplies the delay by it. | A factor; 1 keeps the whole delay |
| `now()` | The time passed to every `Circuit` call. A queued write is tried again once `now()` reaches its `nextAttemptAt`. | The unit and clock of the game's circuit |
| `clock()` | A stopwatch for the observer. `durationMs` and `budgetWaitMs` are differences of two readings, times 1000. It is read only while `observer()` returns a function. | Seconds with a fraction, from one steady clock of this server |
| `requestBudget(kind)` | Returns how many requests of kind `get`, `set` or `update` the engine allows now. Below 1 the host sleeps, at most `config.maxAttempts` times. `writeBudget()` returns its `update` value and `readBudget()` its `get` value. | A count |
| `waitForBudget(kind)` | Optional. Replaces that wait for every call except the plain `get`. Returns whether a request may run and how many times it slept. | None |
| `observer()` | Optional. Returns nil or a function that receives one frozen `Observation` for each operation. | None |
| `uncachedOptions()` | Returns the options passed to `GetAsync` for `getUncachedOutcome`, such as get options with the cache off. | None |
| `validUncachedOptions(value)` | Checks those options. A missing, refused or failing value answers `uncached_read_unavailable`. | None |
| `userIdsOf(key, value)` | Optional. Chooses the UserIds written with a key, as the next subsection describes. | None |

`now` and `clock` are separate because they answer different questions: `now` schedules attempts, and `clock` only
measures them. The host stores neither reading, so neither needs [shared time](../api.md#shared-time) unless the game's circuit
saves its times. Supply `requestBudget` or `waitForBudget`, although the type marks both optional. With neither, only
the plain `get` reaches the data store; `set` and the calls that return an outcome answer `budget_exhausted`.
`config.clock` times the memory store's operations for its observer in the same way as `clock`.

### UserIds and metadata on stored keys

Roblox clears a key's UserIds and metadata on every write that does not pass them again. The real store from
`store_host.real` passes them again on every `update` and `updateOutcome`.

Its `UpdateAsync` callback is a `RawTransform`. It takes the current value and the key info, and returns the next value,
the key's UserIds and its metadata. It reads the existing tags with `GetUserIds` and `GetMetadata` inside a protected
call. A key info whose readers are missing or raise still writes the value. When the callback gets no key info and has
no UserIds to write, it returns the value alone, as it did before. Roblox passes no key info for a key in an ordered
data store. A key that does not exist yet has no tags to keep. A transform that returns nil still cancels. The callback
then returns one nil and never asks for UserIds.

Set `userIdsOf(key, value)` in `RealDependencies` to choose the UserIds yourself. It receives the key and the value
about to be written. A list it returns is written in place of the key's UserIds. Nil keeps the existing ones. Metadata
is kept either way. Use it to tag new keys and to correct old ones. `userIdsOf` runs inside the update callback, so it
must not yield and may run once per attempt. If it raises, that attempt fails like any other storage error. The store
never writes a key without the UserIds you asked for. Leave `userIdsOf` unset for an ordered data store, which accepts
no UserIds.

`set` calls `SetAsync(key, value)`, so it clears both tags. With `userIdsOf`, `set` calls
`SetAsync(key, value, userIds)` when the function returns a list. Metadata is still cleared. No Play module calls `set`.
Every write Play makes goes through `update` or `updateOutcome`, so only your own `set` calls can clear tags. The memory
store keeps no tags.

`RawStore.UpdateAsync` takes a `RawTransform` and may return more than one value; the store reads the first.
`RawStore.SetAsync` takes an optional list of UserIds after the value. A `RawStore` that calls the callback with one
argument and reads one result still satisfies the type and still works. A `RawStore` that wraps the native data store
must hand the callback both of its arguments and return every value the callback returns. Passing the callback straight
to the native `UpdateAsync` does both. A hand-written backend for [`persistence/store.new`](roblox-storage.md#roblox-persistence-store)
must do the same.

`updateOutcome` never runs a write again after it reports a failure. `set` and `update` report a failed attempt and keep
the write queued in key order. `hasPendingWrite` shows it and `flushQueuedWrites` retries it.

**Runnable example.** `lute run tools/gate.luau --file src/core/persistence/profile-session.verify.luau --name "preserves changes arriving during a successful save"`

**Invariants.** Independent keys can progress while each key stays ordered. Save acknowledgments preserve concurrent
dirty work. Expiry fences late completions; close respects its budget.

The profile-session suite owns acquisition-time validation, renewal retries, expiry fencing, dirty-generation retention
and close draining. Adopters test their configured lease, renewal, coalescing and shutdown boundaries and their
ordinary/immediate dirty-reason vocabulary.

The [leased-record fixture](../../src/roblox/leased-record-session.verify.luau) exercises record-store absence, stored
revision zero, mismatched snapshots, callback retries, readback uncertainty and a small revision ceiling. Run it with
`lute run tools/gate.luau --file src/roblox/leased-record-session.verify.luau`. The
[world recovery scenario](../../examples/world/recovery.verify.luau) restores two same-hour checkpoints into isolated
stores and checks value and receipt replay. It uses explicit detached snapshots; native backup history and production
restore policy remain with the host.

A store host update never drops a key's UserIds or metadata. A cancelled transform writes nothing and changes no tags.
The [store host specification](../../src/core/persistence/store-host.verify.luau) records the values the update callback
returns to a fake data store. It checks kept tags, replaced UserIds, a new key, a key info without readers, a cancelled
transform and a plain `set`. Run it with `lute run tools/gate.luau --file src/core/persistence/store-host.verify.luau`.

## net

Apply token buckets independently to network senders.

Bound an incoming payload graph before any handler reads it, then charge each sender's own token bucket, as in [net.luau](../../examples/snippets/net.luau):
```luau
local Net = require("@play/src/core/net")

local budget = { capacity = 2, refillPerSec = 1 }
local request = { itemId = "copper_ore", count = 2 }

local payload = Net.payload.create({
	bounds = { maxArguments = 2, maxEntries = 8, maxDepth = 2, maxString = 16, maxKey = 16 },
})
local decoded = payload.decode("buy", request)
assert(decoded.ok and decoded.value.n == 2 and decoded.value[2] ~= request)
local oversized = payload.decode("buy", request, "extra")
assert(not oversized.ok and oversized.reason == "arguments_exceeded")
local first, afterFirst = Net.rate_limit.consume({}, "player-1", budget, 10)
local second, afterSecond = Net.rate_limit.consume(afterFirst, "player-1", budget, 10)
local third, afterThird = Net.rate_limit.consume(afterSecond, "player-1", budget, 10)
assert(first and second and not third)
local other = Net.rate_limit.consume(afterThird, "player-2", budget, 10)
local refilled = Net.rate_limit.consume(afterThird, "player-1", budget, 11)
assert(other and refilled)
```

**State shape.** `Bucket` holds token/time state; `KeyedState` partitions buckets by sender identity.

**Operations.** Signatures: [rate-limit](../api-signatures.md#corenetrate-limit),
[payload](../api-signatures.md#corenetpayload).

`payload.create` captures bounds and returns a `decode(...unknown)` kernel result. It bounds argument count, unique
graph entries, table depth, each string and string key. It copies plain acyclic tables, preserves shared aliases and nil
argument positions through `Arguments.n`, and refuses function/thread values and non-finite numbers. The optional `atom`
predicate admits immutable native values, such as vectors or Roblox value types, without traversing them. Omit it to
accept only data values. This is graph admission; handlers still validate their own request schemas. Run
`lute run tools/gate.luau --only specs --file src/core/net/payload.verify.luau`.

**Required host operations.** Supply token capacity/refill policy, the time, sender identity and requested cost. The
host decodes requests and decides when to disconnect. A bucket compares `now` with its own `lastRefill`. Any steady
clock of one process serves a bucket held in memory. A bucket that is stored or moves between servers needs wall time
comparable across servers and restarts; see [shared time](../api.md#shared-time).

**Runnable example.** `lute run tools/gate.luau --file src/core/net/rate-limit.verify.luau --name "keyed budgets isolate senders and preserve the input state"`

**Invariants.** One sender cannot spend another sender's budget. Reversed or invalid time cannot manufacture tokens.
`tryConsume` and `consume` never change the bucket or keyed state they are given. A refusal returns a new bucket with
the refill applied and no token spent. Install the returned value after a refusal as well as after a success.
