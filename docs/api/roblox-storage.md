# Storage adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-data-store

Retry injected operations with bounded exponential delay and jitter.

[roblox-data-store.luau](../../examples/snippets/roblox-data-store.luau) begins with its require:
```luau
local DataStore = require("@play/src/roblox/data-store")
```

Open a named hash map on demand, scan a bounded number of pages for the first key and retry a write under your backoff policy, as in [roblox-data-store.luau](../../examples/snippets/roblox-data-store.luau):
```luau
local open = DataStore.hashMaps(resolve)
local leases = open("leases")
assert(leases.name == "leases")
local key = DataStore.firstKey(5, first, advance)
assert(key == "receipt-9")
local retry = DataStore.retryPolicy({ attempts = 4, baseDelay = 0.5, maxDelay = 8 })
local ok, result = retry.run(write, sleep, jitter)
assert(ok and result == "saved")
```

**State shape.** `RetryPolicy` holds attempts/base/max delay; each run retains its latest result.

**Operations.** Signatures: [data-store](../api-signatures.md#robloxdata-store).

**Required host operations.** Inject operation, sleep and random jitter; bind the actual backend in the game.

`hashMaps(resolve)` returns a map opener. Each open asks the resolver for MemoryStoreService and calls GetHashMap with
the supplied nonempty name. Choose any session-only backend before calling the opener. Acquisition failures propagate to
the caller.

`firstKey(maxPages, first, advance)` reads at most the given positive whole number of pages. Return a key or nil from
`first` and return true from `advance` only after moving to another page. The scan stops on a key, exhaustion or the
page limit. Host errors propagate.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/data-store.verify.luau --name "retries transient failures on the fake host clock and returns the committed result"`

**Invariants.** Attempts are bounded. The final committed result is returned. Delays respect configured maximum before
jitter.

## roblox-persistence-store

Turn a data store backend into the kernel store port that the persistence family writes through.

[roblox-persistence-store.luau](../../examples/snippets/roblox-persistence-store.luau) begins with its require:
```luau
local PersistenceStore = require("@play/src/roblox/persistence/store")
```

Bind a backend, write through it, cancel a write and read the value back, as in [roblox-persistence-store.luau](../../examples/snippets/roblox-persistence-store.luau):
```luau
local store = PersistenceStore.new({
	getUncachedOutcome = function(key)
		return { ok = true, value = values[key] }
	end,
	updateOutcome = function(key, transform)
		local nextValue = transform(values[key])
		if nextValue == nil then
			return { ok = false, value = nil, reason = "callback_cancelled" }
		end
		values[key] = nextValue
		return { ok = true, value = nextValue }
	end,
})
local written = store.update("profile:1", function(_current)
	return 5
end)
assert(written.ok and written.value == 5)
local cancelled = store.update("profile:1", function(_current)
	return nil
end)
assert(not cancelled.ok and cancelled.reason == "callback_cancelled")
local read = store.read("profile:1")
assert(read.ok and read.value == 5)
```

**State shape.** `Backend` is `{ getUncachedOutcome, updateOutcome }`. Each returns `{ ok, value, reason }` and no other
field. The port it returns has `read(key)` and `update(key, transform)`, both answering kernel results. It holds no
state.

**Operations.** Signatures: [persistence/store](../api-signatures.md#robloxpersistencestore).

`new(backend)` returns the frozen port. `read` calls `getUncachedOutcome(key)` and `update` calls
`updateOutcome(key, transform)`. Each answer becomes a kernel result. A transform that returns nil cancels the write.
The backend must then answer `ok = false` with the reason `callback_cancelled`, and the port passes it on. A backend
without `getUncachedOutcome` answers `read_unavailable` to every read. A malformed backend answer becomes `read_failed`
or `store_failure`. A refusal with no reason, or with a reason longer than 128 bytes, gets the same fallback.

**Required host operations.** Supply a backend that reads without the engine's cache and updates atomically. A store
from [`store_host`](persistence.md#persistence) `real` or `memory` already is one, and adds request budgets, retries and a circuit.
The backend must return what the store committed, and must return a key's UserIds and metadata from its update callback,
or the engine clears them. The update callback must not yield, and the engine may run it more than once.

**Runnable example.** `lute run examples/snippets/roblox-persistence-store.luau`

**Invariants.** The port never retries and never reports a write that the backend did not confirm. A cancelled transform
is a refusal, not a failure. The port adds nothing to stored values.

## roblox-zone-store-host

Keep one saved record for each zone and subject, apply events to it at once and write them later in batches. Use it for
shared progress that several servers may write, such as objective counts or contribution. It needs no lease: a write
that finds a newer record starts again from that record. For a profile that one session must own, use
[profile sessions](roblox-sessions.md#roblox-profile-sessions).

Configure the service once with your state codec and reducer, bind it to a store, then submit events and call `step`, as in [roblox-zone-store-host.luau](../../examples/snippets/roblox-zone-store-host.luau):
```luau
local service = ZoneStore.configure<<Tally, Add>>({
	state = {
		copy = copyTally,
		equal = function(left: Tally, right: Tally): boolean
			return left.total == right.total
		end,
	},
	empty = function(): Tally
		return { total = 0 }
	end,
	apply = function(state: Tally, event: Add): (Tally?, string?)
		local total = state.total + event.amount
		if total > 100 then
			return nil, "tally_full"
		end
		return { total = total }, nil
	end,
	idLimit = 128,
	pendingLimit = 32,
	journalLimit = 256,
	flushDelay = 5,
	flushesPerStep = 4,
	maxAttempts = 3,
	backoff = function(failures: number): number
		return math.min(60, 2 ^ failures)
	end,
})
local zones = service.new({
	store = port,
	keyFor = function(zoneId: string, subjectId: string): string
		return zoneId .. ":" .. subjectId
	end,
	clock = function(): number
		return clock.now
	end,
	wait = function(seconds: number)
		clock.now += seconds
	end,
	dropped = function(event: ZoneStore.Dropped<Add>)
		print(event.eventId, event.reason)
	end,
})
assert(zones.load("zone-a", "actor-a").ok)
assert(zones.submit("zone-a", "actor-a", "defeat:17", { amount = 3 }).status == "accepted")
assert(zones.submit("zone-a", "actor-a", "defeat:17", { amount = 3 }).status == "replayed")
clock.now += 5
assert(zones.step() == 1 and zones.committed("zone-a", "actor-a", "defeat:17"))
assert(zones.drain(clock.now + 20).ok)
```

**State shape.** The stored `Envelope<S>` has `schemaVersion` 1, the zone and subject ids, a revision, your `state` and
a `journal` of event ids, oldest first. In memory the host keeps the last committed envelope, the events that are not
saved yet and the state with those events applied.

**Operations**

| Operation | Result |
| --- | --- |
| `load(zoneId, subjectId)` | Reads the record, or starts from `empty`. Call it before `submit`. |
| `submit(zoneId, subjectId, eventId, event)` | `accepted`, `replayed` for an id already pending or in the journal, or `refused` with a reason. An accepted event is not saved yet. |
| `read(zoneId, subjectId)` | The state with every accepted event, or nil when not loaded. |
| `committed(zoneId, subjectId, eventId)` | Whether the last confirmed record holds this id. Grant anything of value only after this is true. |
| `status(zoneId, subjectId)` | The number of pending events, consecutive failures and the last failure's reason. |
| `step()` | Writes up to `flushesPerStep` records that are due, oldest first, and returns how many were saved. |
| `flush(zoneId, subjectId)` | Writes one record now. |
| `unload(zoneId, subjectId)` | Writes what is pending, then forgets the record. After a failure the record stays loaded. |
| `drain(deadline)` | Refuses new work and writes everything until the deadline. Returns the [store host](persistence.md#persistence) `DrainOutcome`. |

`submit` refuses with `not_loaded`, `unloading`, `draining`, `event_id_invalid`, `pending_full`, `apply_failed` when the
reducer raises, or the reducer's own reason. `flush` returns `flush_in_progress` while another write of the record runs,
or the store's reason.

**Required host operations.** Supply an atomic [store port](kernel-storage.md#kernel-store), such as
[`persistence/store`](#roblox-persistence-store), whose `read` is uncached. Also supply `keyFor`, a steady `clock` in
seconds, `wait` and `dropped`. Call `step` from one repeating task, about once a second; it yields while the store does.
Call `drain` when the server closes. `state` copies and compares your state, and `apply(state, event)` returns new
state, or nil and a reason. It must be pure, because a rebase runs it again. Do not change an event after you submit it.
`migrate` may turn an older stored format into an envelope. `flushDelay` is how long a record collects events before it
is due. `backoff(failures)` gives the wait after a failed write.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/zone-store-host.lute.verify.luau --name "applies an event once when the write lands and its reply is lost"`

**Invariants.** State and journal change in one atomic write. After any failed write the host reads the record again
before it writes, and an id found in the journal is not applied twice. A rebase applies pending events again in order.
An accepted event that the newer state refuses goes to `dropped` with its reason, so tell the player or compensate
there. Only the newest `journalLimit` ids are kept. An id older than that would be applied again, so make the limit
larger than the number of events that can arrive before the last retry of one event. One id always names one event: the
host does not compare the content of a repeated id. Writes to one record never overlap.
