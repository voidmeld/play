# Sessions

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-profile-sessions

Own lease admission, coalesced saves, renewal and bounded close.

[roblox-profile-sessions.luau](../../examples/snippets/roblox-profile-sessions.luau) begins with its requires:
```luau
local Engine = require("../../tools/fixtures/engine")
local Roblox = require("@verify/src/roblox")
local Sessions = require("@play/src/roblox/profile-sessions")
```

Create the session owner over your clock, scheduler and lease-guarded write, admit a leased profile, save it now or on request and unload it, as in [roblox-profile-sessions.luau](../../examples/snippets/roblox-profile-sessions.luau):
```luau
local sessions = Sessions.new(owner, dependencies)
sessions.admit("profile-1", 10, profile, onReleased)
local saved = sessions.save("profile-1")
assert(saved.ok and host.writes == 1)
host.profile = { coin = 5 }
assert(sessions.requestSave("profile-1"))
clock.advance(0)
assert(host.writes == 2)
local closed = sessions.unload("profile-1")
assert(closed.ok and host.released and not sessions.isAdmitted("profile-1"))
```

**State shape.** `Owner` holds the cancel functions of scheduled work through `own`, `createChild`, `dispose` and
`size`. `Outcome` is `{ ok, reason, expiresAt, lost }`.

**Operations.** Signatures: [profile-sessions](../api-signatures.md#robloxprofile-sessions).

`Sessions.new(owner, dependencies)` returns a frozen table of the other operations.

`Owner` is the port that holds the cancel functions of scheduled work. Its fields are read-only. A supplied owner keeps
this contract:

| Function | Contract |
| --- | --- |
| `own(cancel)` | Holds `cancel` and returns a function that forgets it and calls it, once. An owner that is already disposed calls `cancel` at once instead. |
| `createChild()` | Returns an owner for one admitted context. Disposing the parent disposes the child, and disposing the child removes it from the parent. |
| `dispose()` | Calls every cancel function the owner still holds. A second call does nothing. |
| `size()` | The number of cancel functions held. A live child counts as one in its parent. |

`own` receives the cancel function that `schedule` or `spawn` returned. The sessions call the function `own` returned
when scheduled work is replaced and when it starts to run. A cancel function is therefore also called from inside its
own work, and must then do nothing.

**Required host operations.** Inject a clock, a scheduler, the lease-guarded `write`, `keyFor` and `same`, `report`,
jitter, delays and the shutdown budget. The host passes the lease expiry to `admit` and calls `requestSave` itself;
`write` is the only persistence port. `clock` must be [shared time](../api.md#shared-time), because lease expiries are compared
across servers.

A scheduled write that comes due while another write is in flight waits for it, for at most `retryDelay`; then it runs
and the slower write reports `operation_cancelled`. A `requestSave` made during a write runs as soon as that write ends.
`drain` keeps to `drainBudget` only when `spawn` and `wait` are supplied; without them it releases one entry after
another with no bound.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/profile-sessions.verify.luau --name "renews from the current profile and retries failures without releasing ownership"`

**Invariants.** Renewal uses the current profile. Failed saves preserve dirty work. Close does not release a foreign
lease. `isAdmitted` matches retained context identity. Closing or expired contexts can retain persistence custody after
write authority is lost; the host owns gameplay liveness. Replacing an admitted key retires its predecessor's local
renewal tasks and owner without a durable release or `onReleased` receipt. The host must acquire the replacement lease
lawfully. Disposal is terminal: later admission callbacks do nothing and cannot recreate local authority, owners or
scheduled work. Disposal itself does not report a committed durable release. Overlapping writes retain only the current
generation's returned lease expiry. A delayed reply from an older write returns `operation_cancelled` and cannot shorten
or revive the newer lease. `drain` captures each admitted context before starting closes. Interleaved removal is
replayed against that context; a replacement sharing its key is never closed on its predecessor's behalf. With `spawn`
and `wait`, drain also waits for configured close retries within its budget; it does not accelerate their backoff or
close replacement contexts. A committed retry returns success; an unresolved refusal remains a refusal at the deadline.
A first result still pending at the injected deadline is `drain_held`. Returned results are a snapshot and never turn
into success after return. A late write can still complete under its current generation; reconcile that actual
completion through a fresh operation. An exception from the native `write` callback returns `save_failed`, reports the
failed write and retains admission for retry. Retries read the current profile. This refusal does not prove that storage
was unchanged; the host still owns committed readback and uncertainty recovery.

The [bounded load specification](../../src/roblox/profile-sessions-load.verify.luau) runs 200 profile contexts against
shared lease state. It checks save coalescing, 190 timely closes plus ten held receipts, and delayed writes after a
second coordinator lawfully acquires an expired lease. Run
`lute run tools/gate.luau --file src/roblox/profile-sessions-load.verify.luau`. This is virtual-time integrity coverage,
not a native storage-budget or population measurement.

## roblox-leased-record-session

Coordinate durable lease acquisition, record hydration, takeover fencing and payload saves over opaque record schemas.
Import [roblox/leased-record-session](../../src/roblox/leased-record-session.luau) and call `configure(config)`. It
composes the configured lease store, profile-session rules and record store.

[roblox-leased-record-session.luau](../../examples/snippets/roblox-leased-record-session.luau) begins with its requires:
```luau
local LeaseStores = require("@play/src/core/identity/character-lease-store")
local LeasedRecords = require("@play/src/roblox/leased-record-session")
local Leases = require("@play/src/core/identity/character-lease")
local Records = require("@play/src/core/persistence/record-store")
local Sessions = require("@play/src/core/persistence/profile-session")
local Value = require("@play/src/kernel/value")
```

Configure the coordinator with your lease, session and record rules, acquire the lease and hydrate the record, then save a payload under that lease, as in [roblox-leased-record-session.luau](../../examples/snippets/roblox-leased-record-session.luau):
```luau
local coordinator = LeasedRecords.configure({
	leaseRecord = leases,
	leaseStore = leaseStore,
	session = session,
	records = records,
	copyRecord = copyRecord,
	withPayload = withPayload,
	characterId = characterId,
	leaseSeconds = 20,
	dirtyReason = "payload",
})
local opened = coordinator.acquireAndHydrate(dependencies, "hall", "character-1", "session-1", "attempt-1")
assert(opened.ok and opened.zoneSnapshot.value.coin == 0)
local saved = coordinator.savePayload(dependencies, opened.session, opened.lease, opened.zoneSnapshot, 9)
assert(saved.ok and saved.zoneSnapshot.value.coin == 9)
```

**State shape.** `Accepted<R>` contains the acquired lease, mutable profile-session state and authoritative
`record-store.Accepted<R>` snapshot. Saved outcomes carry the renewed lease even when a later stage fails. The opaque
record `R` remains owned by the adopter; projections expose only the subject identity and payload replacement needed by
the save coordinator.

**Operations and required host operations.** `acquireAndHydrate` takes dependency ports and
zone/subject/session/acquisition identities. It acquires the lease, fences the previous owner's record partition, reads
the requested record and opens a session from the persisted expiry. On failure it attempts release and reports release
uncertainty separately. An old lease without a known partition requires the host's complete partition family before
takeover.

`savePayload` marks the configured dirty reason, begins a save, renews the lease, checks the captured snapshot and
game-provided payload replacement, then runs record compare-and-swap and completes the session. Supply a clock that is
[shared time](../api.md#shared-time) and store read/atomic-update operations. These may yield; the stored expiry and session
completion rules fence late replies. Backend transforms must be side-effect free.

Keep storage scope, schemas/migrations, payload policy, subject projection, duration and dirty-reason selection in the
adopter. The record codec and replacement must return detached valid data, preserve unmodified fields and perform no
I/O. Native scheduling and gameplay authority are host responsibilities.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/leased-record-session.verify.luau`

Its Verify scheduler also suspends an old payload write after renewal while a second coordinator lawfully takes over and
saves, both within one partition and across partitions. Resuming the old write preserves the takeover fences and new
committed record; the old session remains dirty and lost. Adopters retain their actual schema/payload projection,
storage adapter, partition-family and retirement bindings; these fixtures do not certify native storage durability.

**Invariants**
- A failed read is never interpreted as an absent record.
- Compare-and-swap checks the full captured record on every callback invocation.
- A successful store result must contain the exact desired committed record.
- Takeover fences the prior partition before accepting a new session.
- Hydration failure releases the acquired lease or reports why release is uncertain.
- Save failure retains dirty state and reports the renewed lease when one was persisted.
- Lease expiry fences completions even after a successful backend write.
- Payload replacement preserves opaque record fields and leaves the captured snapshot unchanged.
