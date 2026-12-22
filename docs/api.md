# API reference

[Play](../README.md) · [Signatures](api-signatures.md) · [Adoption](adoption.md) · [Genre examples](spine.md)

This page owns usage, return values and failure behavior for every public entry.
The generated [signature appendix](api-signatures.md#signature-appendix) is a separate page. It supplies exact declarations, including factory return operations.
The public-surface check requires an appendix entry for each public export.
The sections here explain how to use those declarations.

## Task table

| Task | Reference |
| --- | --- |
| Assemble a server and client UI | [Genre examples](spine.md) and the [MMORPG demo](examples/mmorpg.md), [presentation subscriptions](#presentation-subscriptions) |
| Admit values and stored records | [Kernel value](#kernel-value), [codec](#kernel-codec) and [result](#kernel-result) |
| Coordinate atomic writes and leases | [Kernel store](#kernel-store), [lease](#kernel-lease) and [persistence](#persistence) |
| Bind clocks, storage and native effects | [Host operations](#host-operations) |
| Select and update a target | [Threat](#threat) |
| Resolve misses, crits, dodges, parries, blocks and weapon skill | [Combat hit resolution](#hit-resolution) |
| Leash, notice, reset and respawn hostile actors | [Actors](#actors) |
| Admit and recover transactions | [Trade](#trade), [mail](#mail) and [market](#market) |
| Decode requests and apply state | [Inventory](#inventory), [progression](#progression) and [quest](#quest) |
| Release, revive and recover after a defeat | [Death](#death) |
| Talk to NPCs and route their choices | [Dialogue](#dialogue) |
| Find an opponent and take turns in a saved match with retries and deadlines | [Match](#match) |
| Choose a character's gait and time an action clip | [Motion](#motion) |
| Derive stats, health, mitigation and combat chances from level and gear | [Stats](#stats) |
| Divide rewards among nearby party members | [Party reward sharing](#party-reward-sharing) |
| Train professions, gather, fish and craft | [Professions](#professions) and its [adapter](#roblox-professions) |
| Form parties, fellowships, warbands and guilds | [Social](#social) |
| Load, lock, migrate, commit and drain saved profiles | [Profile store](#roblox-profile-store) and [persistence](#persistence) |
| Write a record and its index keys together and repair a partial write | [Writes across keys](#writes-across-keys) |
| Admit, bound and rate-limit remote requests with one declaration per message | [Net](#net), [message registry](#message-registry) and [remote admission](#roblox-remote-admission) |
| Run an instanced party run with entry limits that reset | [Party run](#roblox-party-run) and [lockouts](#lockouts-and-reset-periods) |
| Rotate periodic quests and unlock achievements | [Quest rotations](#periodic-quest-rotations) and [achievements](#achievements) |
| Gather players in a casual lobby with a ready check | [Casual lobby](#casual-lobby) |
| Send preset chat phrases | [Quick phrases](#quick-phrases) |
| Bind input, camera, prompts and name plates on a client | [Input contexts](#roblox-input-contexts), [camera](#roblox-camera), [world prompts](#roblox-world-prompts) and [name plates](#roblox-nameplates) |
| Play gaits and actions and show them to other clients | [Animator](#roblox-animator) and [pose sync](#pose-sync) |
| Draw a map and track a waypoint | [Map](#map) and its [adapter](#roblox-map) |
| Select another area | [Area index](#area-index) |

## Shared setup

Each fragment on this page is a contiguous part of a file under `examples/snippets`, named on the line before it.
`lute run tools/check-snippets.luau` runs every file and compares every fragment with its file.
A fragment that needs engine services is named on the line before it, which says that it is not run.
Fragments require Play through the `@play` alias; [adoption](adoption.md#require-play) gives the form for each context.
This one is from [threat.luau](../examples/snippets/threat.luau):

```luau
local Threat = require("@play/src/core/threat")
local rules = Threat.table.rules({ meleeTakeover = 1.1, rangedTakeover = 1.3, tauntLead = 1 })
local state = Threat.table.empty()
```

Require one family through `src/core/<family>`. Its `API` type exposes its components and prefixed type aliases.
Require one native adapter through `src/roblox/<adapter>` and kernel primitives through `src/kernel/<primitive>`.
Use dots for functions and returned operations unless a signature declares a method receiver.
`tools/fixtures` supplies fixtures for verification only. Its engine ports adapt Verify's virtual
scheduler and Instance destruction to the host contracts. Signals use Verify directly, including
ordered dispatch and independent yielding listeners. Time advances by simulated frames; delayed
work observes the current frame clock. `internal` modules are not public contracts.
The [quickstart](quickstart.md) runs a complete fixture. Each area below links executable specifications or examples.

### Returns and failures

Each declaration in the appendix states its return types. A factory returns the operations shown below its signature.
Keep the returned object for that configured instance. Do not assume factories have a common interface.
Pure transitions return new state or a result; the caller installs it under its authority boundary.
Some transitions reuse unchanged state. Treat all borrowed inputs as read-only.
Every module table is frozen, so assigning into one raises an error.
An optional result or `nil, reason` is a refusal. Inspect all declared return values before installing state.
Kernel result envelopes require `ok` before `value` or `reason`. Other response shapes remain operation-specific.
Assertions reject invalid trusted configuration or impossible arithmetic. Do not catch them and invent a successful result.
Decode untrusted input with the selected request or record projector.
Host failures retain uncertainty and recovery receipts. Never infer a committed write from a callback observation.
The same [threat.luau](../examples/snippets/threat.luau) continues:

```luau
local nextState, firstTarget = rules.add(state, "actor-a", 10, true)
state = nextState
assert(firstTarget)
state = rules.taunt(state, "actor-b")
assert(state.targetActorId == "actor-b")
```

`Threat.table.rules(config)` returns `add(state, actorId, amount, inMelee) -> (State, boolean)` and `taunt(state, actorId) -> State`.
The boolean reports that the previous holder was absent. Invalid ratios, actor IDs, non-finite additions and overflow raise.
The [threat specification](../src/core/threat/table.verify.luau) exercises takeover thresholds, taunts and invalid inputs.
The linked tests in each remaining area exercise that area's refusal and recovery shapes.

## Host operations

Read the selected `Config`, `Deps`, `Host` or operation-specific type in the appendix before binding an area.
There is no universal native host interface. Supply only its requested capabilities.

- Keep policy callbacks deterministic and stable for one configured instance.
- Supply monotonic time for elapsed deadlines inside one server, and [shared time](#shared-time) for every time that is stored or compared across servers.
- Install related state and profile effects atomically. Atomic-store transforms can retry and must have no external effects.
- Return actual committed readbacks. Retain receipts after missing replies or uncertain writes.
- Fence yielding work against session, body and operation generations.
- Disconnect listeners, cancel work and dispose owned native resources when their lifetime ends.

Core rules discover no services. Adapters use injected operations.
The consumer owns authentication, namespaces, content, policy and deployment.
Headless fixtures prove their configured hosts; they prove no native rendering, live durability or consumer acceptance.

### Shared time

A value that is stored and later compared by another server, or by this server after a restart, needs wall time comparable across servers and restarts.
That covers lease and lock expiries, lockout and rotation periods, deadlines and receipt times. Use whole UTC seconds such as `os.time()`.
A per-process clock such as `os.clock()` measures elapsed time inside one server only. Passing it where shared time is needed lets one server take a lock another still holds, or hold a dead lock for hours.
Every section that stores a time links here.

## Presentation subscriptions

Play events and networking use plain typed callbacks and caller-owned unsubscribe functions.
Core, kernel, Roblox and world runtime surfaces import no UI library. A consumer decodes network
responses before notifying a UI, projects only admitted state and disposes subscriptions with
their owning screen. A notice or refusal grants no state.

The [example client](../examples/world/roblox-client.luau) implements `subscribe(listener)`,
replays its latest decoded response and returns an idempotent unsubscribe function. Client disposal
disconnects transport and clears presentation listeners. The [example UI](../examples/world/ui.luau)
subscribes into Compose cells and renders Facet controls. Those dependencies are example-only;
another UI can subscribe to the same typed callback. The [MMORPG example](examples/mmorpg.md#subscribe-from-any-ui)
shows the bridge and the one-command server/three-client simulation.

## kernel-event-log

`src/kernel/event-log` exposes `create` with `Config<E, P>`, `State<E>`, `Projection<E, P>`
and `Change<E, P>`. Supply the required `maxId`, an optional `maxEvents` ceiling, an owned event decoder,
identity and complete equality functions, a fresh projection seed and an ordered `apply` callback.
`maxId` is the longest event ID in bytes, a whole number from 1 to 1000000. `create` raises without it.
An event whose ID is empty or longer than `maxId` refuses with `event_id_invalid`.
`apply` receives the projection, decoded event and prior admitted events; it can refuse time
regression, session ordering, negative balances or other domain invariants. Callbacks are pure and
must treat borrowed inputs as read-only. Decoder copies must own all mutable event fields.

`append` validates existing state, copies through the decoder, admits one event and returns a
kernel result with state, projection value and `replayed`. Equal IDs replay without reapplying;
changed IDs refuse with `event_id_conflict`. Full logs refuse new IDs, while identical replays work.
`project` validates the exact `{ events = ... }` stored shape. `replay` accepts a bounded dense
event array, deduplicates identical events and rebuilds the projection in order. `snapshot` returns
an owned, validated state for persistence. All four return explicit kernel refusal results;
rejected inputs leave caller state unchanged. Keep the previous state for corrected retries.
Ledger balances use a material/actor projection and signed deltas; reputation uses a standing
projection and credit events. Neither requires encoding domain fields as a different event type.

`duplicateIds = "refuse"` rejects every duplicate stored ID with `state_invalid`, including equal
events. The default `"deduplicate"` retains equal-event deduplication and conflicting-ID refusals.
Append retries still replay an identical event under either policy. Optional `projectRecord(raw)`
runs before validation of state records, event arrays and individual events, including appended
events. It can strip metadata and metatables from existing stored shapes; its output must pass the
normal exact-record, dense-array and event-decoder checks. Projector exceptions normalize to nil
and follow those checks' usual refusals. Keep it pure and return owned data. The decoder can freeze
its detached events. Without a projector, plain-table validation is unchanged.
Omit `maxEvents` for no event ceiling, or supply a positive finite integer; a configured ceiling
continues to apply before replay deduplication and to new appends.

Run `lute run tools/gate.luau --only specs --file src/kernel/event-log.verify.luau`.

Create a log from your decoder, identity, equality, seed and ordered apply callbacks, then append events and rebuild the projection from the stored shape, as in [kernel-event-log.luau](../examples/snippets/kernel-event-log.luau):

```luau
local log = Log.create({ maxId = 16, decode = decode, identity = identity, equal = equal, seed = seed, apply = apply })
local credit = log.append(empty, { id = "event-1", actor = "actor-a", delta = 5 })
assert(credit.ok and credit.value.value["actor-a"] == 5 and not credit.value.replayed)
local retry = log.append(credit.value.state, { id = "event-1", actor = "actor-a", delta = 5 })
assert(retry.ok and retry.value.replayed and #retry.value.state.events == 1)
local conflict = log.append(credit.value.state, { id = "event-1", actor = "actor-a", delta = 6 })
assert(not conflict.ok and conflict.reason == "event_id_conflict")
local overdraw = log.append(credit.value.state, { id = "event-2", actor = "actor-a", delta = -6 })
assert(not overdraw.ok and overdraw.reason == "balance_negative")
local rebuilt = log.project({ events = credit.value.state.events })
assert(rebuilt.ok and rebuilt.value.value["actor-a"] == 5)
```

## kernel-codec

`src/kernel/codec` owns the shared record-codec contract, versioned record admission
and stored-data copying/equality. Exact declarations are in the
[signature appendix](api-signatures.md#kernelcodec). It has no persistent state or host operations.

`Record<T>` supplies one `copy` decoder and one domain equality operation. The decoder
returns a value or a refusal reason; it owns the complete domain schema and the returned
value's ownership. Atomic stores use this contract for complete-record comparison and
committed readback. A record-store configuration supplies it as `codec`.

`project(value, invalidRecord, build)` reads a plain table into a typed projection.
The builder receives a shallow copy of the table and a field reader. Pass each decoded
value and its refusal reason to the reader. It accepts zero and false, and a missing
value ends the projection with that reason. The builder owns the projected shape,
optional fields and nested copies. Unknown source fields can coexist with a projection.
A non-table or metatable returns the supplied record refusal. Builder errors propagate.

`versioned` captures an owned field set and version. On each call it runs the supplied
pure migration, admits a plain record with no unknown fields, checks `schemaVersion`,
then calls the domain decoder. `required = true` requires every declared field; otherwise
the domain decoder decides which fields are optional. Migrations and domain decoders
remain policy supplied by the consumer. Missing migration means current-format data only.
Migration/decoder exceptions propagate; these are trusted configuration callbacks.

`migrations(config)` builds an ordered upgrade from `version`, `steps`, and optional `normalize`, `oldest` and `versionField`.
`steps[n]` turns a version `n` record into version `n + 1`; configuration asserts one step for every version from `oldest` to `version - 1`.
The returned function copies the stored record and reads its version from `versionField` (default `schemaVersion`).
It calls `normalize(version, row)` at every version it passes, including the current one, and runs each step in order.
It writes the new version into the version field after each step.
It returns a kernel result with `value`, `from` and `to`.
It refuses `record_invalid`, `schema_unsupported` for a version outside `oldest..version`, `migration_refused` and `normalize_refused`, with the step's reason as `detail`.
A step or `normalize` that throws becomes `migration_failed` or `normalize_failed` with the error text as `detail`, so a bad record never fails the store call it runs in.
`normalize` must be idempotent: it runs again on every load of a record that is already current.
The stored input is never mutated. Use it alone, as `versioned`'s `migrate` after unwrapping, or as the `schema.migrate` of the [profile store](#roblox-profile-store).

`copyData` returns the shared Result envelope. It copies nil, booleans, strings, finite
numbers and acyclic plain tables with string or finite numeric keys. Shared references
remain shared within the detached result. Cycles, metatables and executable or unsupported
leaves refuse with `value_invalid`. These are the existing fake storage host's value rules;
native storage limits remain the host's responsibility.

`storable(limits)` returns a copier for data bound for a key-value store that serializes
records as JSON-like trees. Besides the `copyData` rules it refuses the shapes such stores drop
or reject: keys that are not nonempty strings or whole numbers from one, tables that mix string
and numeric keys, and arrays with holes (`key_invalid`, `table_invalid`). It also enforces the
supplied limits on table entries in the whole tree, table nesting depth, string value length,
key length and total string bytes in keys and values (`entries_exceeded`, `depth_exceeded`,
`string_exceeded`, `key_invalid`, `bytes_exceeded`). Run it before an update transform so an
oversized or unserializable checkpoint is refused locally instead of failing or being silently
truncated by the backend. Shared references are copied separately, as a store would write them.

`equalData` compares all admitted data fields. Invalid data compares false even against
itself. It is for complete stored-data snapshots; domain-specific equality belongs in
`Record<T>.equal`.

Run the executable migration and snapshot examples:

```sh
lute run tools/gate.luau --only specs --file src/kernel/codec.verify.luau
```

The [specification](../src/kernel/codec.verify.luau) proves migration before version
admission, detached field policy, decoder refusals, shared-reference copying, rejection
of invalid graphs, storable shapes and limits, and complete equality. Account and character records use versioned
admission; storage hosts use the same data primitives.

Build a versioned record decoder from your field set and domain decoder, then admit the current format and refuse an older schema, as in [kernel-codec.luau](../examples/snippets/kernel-codec.luau):

```luau
local copy = Codec.versioned({
	version = 2,
	fields = { schemaVersion = true, amount = true },
	required = true,
	decode = function(raw: Value.Raw): (Row?, string?)
		local amount = Value.whole(raw.amount, 0, 100)
		if amount == nil then
			return nil, "amount_invalid"
		end
		return { schemaVersion = 2, amount = amount }, nil
	end,
})
local row = assert(copy({ schemaVersion = 2, amount = 7 }))
assert(row.amount == 7)
assert(select(2, copy({ schemaVersion = 1, amount = 7 })) == "schema_unsupported")
```

## kernel-lease

The lease kernel supplies pure acquisition, renewal and release rules. Its state contains a
revision, optional session and acquisition identities, and an expiry. An unowned state has no
owner identities and zero expiry. It has no host operations or persistence schema.

Configure revision, time and identity bounds and whether times must be whole numbers.
Configuration is captured at construction. Each operation returns the shared Result envelope.
The [signature appendix](api-signatures.md#kernellease) owns exact declarations.

Acquisition replays an unexpired matching acquisition without advancing its revision.
A different owner refuses while its lease is fresh unless the caller has confirmed it dead.
A confirmed live owner refuses takeover even after expiry. Unknown liveness uses expiry.
Successful acquisition, renewal and release advance the revision. Renewal and release require
both owner identities and the expected revision; renewal also requires an unexpired lease.

A state may also carry a `fence`, a fencing token that advances only when ownership changes
hands. Configure `fenced = true` to opt in; a record without a `fence` field then starts at zero.
Without that option the kernel ignores any `fence` field, so a domain record may keep its own
field of that name. Acquisition by a new owner, including
takeover after expiry, advances it by one; a replay, renewal or release keeps it, so a released
or expired owner's token is never issued again. Stamp the fence on work an owner hands to other
systems, such as reserved slots or queued writes, and refuse work whose fence is older than the
current one. Unlike the revision, the fence does not move on every renewal, so stamped work stays
valid for the whole ownership. Copy refuses a fence
that is not a whole number in the revision range and a held lease with fence zero; acquisition
refuses `revision_max` when the fence would exceed the revision limit. `withState` leaves the
fence to the domain adapter, which stores it under its own field name.

The copy operation admits only the lease projection of a decoded domain record. Domain codecs
own field sets and saved formats. Account leases retain their version, false owner sentinels,
Unix expiry name and acquisition fence; their adapter maps those fields to the kernel state.
Character leases retain their separate retirement and arrival receipts. The kernel does not
rewrite saved data or equate an acquisition fence with a write revision.

The caller supplies the clock value and any authoritative liveness observation.
Other servers compare the stored expiry, so `now` must be wall time comparable across servers and restarts.
[Shared time](#shared-time) owns that rule. Never infer
death from an unavailable host operation. These rules decide a proposed transition; an atomic
store must still prove committed readback before an adapter grants authority.

Run the executable lifecycle and refusal examples:

~~~sh
lute run tools/gate.luau --only specs --file src/kernel/lease.verify.luau
~~~

The [specification](../src/kernel/lease.verify.luau) proves idempotent acquisition,
generation fencing, the opt-in fencing token across replay, renewal, release and takeover,
detached transitions, live and uncertain ownership, and invalid state/time refusal. The identity account and character specifications prove their stored formats and host
readback contracts while consuming these same rules.

Configure the lease rules with your bounds, then acquire, renew and take over an expired lease while the fence advances only on a change of owner, as in [kernel-lease.luau](../examples/snippets/kernel-lease.luau):

```luau
local lease = Lease.configure(bounds)
local first = lease.acquire(free, { sessionId = "session-a", acquisitionId = "claim-1", now = 100, ttl = 30 })
assert(first.ok and first.value.kind == "acquired" and first.value.state.fence == 1)
local rival =
	lease.acquire(first.value.state, { sessionId = "session-b", acquisitionId = "claim-2", now = 110, ttl = 30 })
assert(not rival.ok and rival.reason == "lease_held")
local kept = lease.renew(
	first.value.state,
	{ sessionId = "session-a", acquisitionId = "claim-1", revision = 1, now = 120, ttl = 30 }
)
assert(kept.ok and kept.value.state.expiresAt == 150 and kept.value.state.fence == 1)
local taken =
	lease.acquire(kept.value.state, { sessionId = "session-b", acquisitionId = "claim-2", now = 150, ttl = 30 })
assert(taken.ok and taken.value.state.revision == 3 and taken.value.state.fence == 2)
```

## kernel-result

`src/kernel/result` owns the shared success or refusal envelope. Exact exported
types and helpers are in the [signature appendix](api-signatures.md#kernelresult). It has no
mutable state or host requirements. A refusal has a required reason and optional
detail; a success carries the operation's value, which may itself be nil. Envelope
fields are read-only; payload ownership stays with its domain.

Check `ok` before accessing the payload. The `reason` helper returns nil for success
and the refusal reason otherwise, without changing the envelope. Constructors do
not freeze payloads or decode untrusted data; domain codecs still own admission.
`unwrap` returns a successful value, including nil, or raises the refusal reason.
Use it when failure should abort the caller, such as fixture setup. Runtime bindings
that must return a refusal should branch on `ok` instead.

Atomic storage and lease operations use this contract. Other domain responses
remain described by their respective areas on this page.

Run the [atomic store specification](../src/kernel/store.verify.luau):

```sh
lute run tools/gate.luau --only specs --file src/kernel/store.verify.luau
```

It exercises successful absent reads, required refusal reasons, malformed backend
envelopes and divergent committed readbacks against fake storage ports.

Return the shared envelope from an operation, branch on `ok` at a runtime boundary and unwrap where failure should abort, as in [kernel-result.luau](../examples/snippets/kernel-result.luau):

```luau
local function halve(amount: number): Result.Result<number>
	if amount % 2 ~= 0 then
		return Result.fail("amount_odd", tostring(amount))
	end
	return Result.ok(amount / 2)
end

local even = halve(8)
assert(even.ok and even.value == 4 and Result.reason(even) == nil)
local odd = halve(7)
assert(not odd.ok and odd.reason == "amount_odd" and odd.detail == "7")
assert(Result.reason(odd) == "amount_odd")
assert(Result.unwrap(even) == 4)
local raised, message = pcall(Result.unwrap, odd)
assert(not raised and string.find(tostring(message), "amount_odd", 1, true) ~= nil)
```

## kernel-store

`src/kernel/store` owns the atomic storage port, compare-and-swap transform and
committed-readback check. Exact types and operations are in the [signature appendix](api-signatures.md#kernelstore).
The primitive has no domain state, key namespace, clock or host service. Records and
character leases use the same port; their codecs and authority rules remain in their systems.
The shared [codec contract](api.md#kernel-codec) owns record decoders and domain equality; record-store
configuration supplies that pair as `codec`.

Readback is untrusted stored data. A successful read may carry nil for absence;
failure is a refused Result. Decode the payload before using it. An update transform
may run repeatedly against different snapshots. It must be pure, return a detached
next value, or return nil to cancel.
A port refuses a cancelled update with the reason `callback_cancelled`. The store host answers it and the native binding passes it on.
`match.port`, the record store and the character lease store read that reason, so a hand-written port must use the same name.
Only the final committed readback can authorize
success; a value calculated during an earlier callback is not a receipt.

`compareAndSwap` checks absence or the entire decoded expected record, then copies
the desired record for the backend. Revision equality alone does not prove that
private payload fields still match. `committed` decodes and compares the returned
record against the desired value, refusing valid but divergent readback with `readback_conflict`.
The record store's `update` returns `readback_conflict` for that readback.
It returns the same reason when the port cancels the write with `callback_cancelled`, because the stored record no longer equals the snapshot.
Read the record again before a retry.

`confirm` reconciles a cancelled or uncertain update against a captured
`codec.copyData` result. It reads through the injected port and compares the entire
stored value, including known absence. Invalid snapshots, unavailable reads and
divergent rows refuse. Social membership, record, ledger and inbox replays share it.

`transactor(writer, clock?, tolerance?)` returns a transaction function for read-modify-write records
whose next value depends on the stored one, such as leases, admission slots or checkpoints.
Each call runs `change(current, now)` inside one atomic update. The change returns the next
value, or nil and a refusal reason to cancel; only the final attempt's refusal counts, since
the backend may rerun the callback against a newer snapshot. The optional clock is read on
every attempt. It must be finite and never move backwards across the transactor's calls.
Otherwise the attempt cancels with `clock_invalid`, so a write never carries an earlier time
than one the same owner already committed.
`transactor(writer, clock, tolerance)` takes an optional `tolerance` in the clock's unit, default 0.
A clock that steps back by no more than `tolerance` is held at its last reading instead of refusing; a larger step back still cancels with `clock_invalid`.
A clock whose readings are stored and compared by other servers must be [shared time](#shared-time).
A refusal wins over the backend's reason; otherwise
a backend refusal keeps its reason and a thrown or malformed reply refuses `store_failed`.
Success requires the committed readback to equal the final attempt's value as data, else
`readback_mismatch`; the result carries that readback. Like any uncertain write, a refusal
after the backend may have committed must be reconciled by reading durable state.

The [native binding](../src/roblox/persistence/store.luau), described under [roblox-persistence-store](#roblox-persistence-store), wraps the existing
budgeted storage backend's uncached read and atomic update operations. It exposes
`read` and `update` through the kernel port, refuses malformed backend envelopes and
gives backend refusals a reason. A write-only backend may omit `getUncachedOutcome`; `read` then
refuses `read_unavailable`, which suits a transactor that only writes.
An uncertain backend failure may follow a committed write; a caller must reconcile
durable state rather than infer that nothing happened.

The [fake host](../tools/fixtures/persistence/store.luau) exposes the same port,
with an injected clock, optional initial records, fixture seeding, committed-write and
update-attempt counts, and the backend's retry/fault seams. Its `values` map is a test
control for inspecting or poisoning durable bytes; authoritative consumers use the port,
which detaches readback from that map. Fixture controls are outside the authoritative port.

Run the executable example and invariants:

```sh
lute run tools/gate.luau --only specs --file src/kernel/store.verify.luau
```

The [specification](../src/kernel/store.verify.luau) checks absent reads, full
record comparison, final-callback cancellation, failure after commit, exact readback,
detached read values, and transactions with change refusals, clock regression, backend
reasons and divergent readback. It uses the real binding and fake backend, and does not
claim native cross-server or network proof.

Write through your atomic port with a compare-and-swap transform, accept only the committed readback, confirm an uncertain write and run a clocked transaction, as in [kernel-store.luau](../examples/snippets/kernel-store.luau):

```luau
local one: Record = { revision = 1, payload = "one" }
local two: Record = { revision = 2, payload = "two" }
local created = port.update("record", Store.compareAndSwap(false, one, one, codec))
assert(created.ok and Store.committed(created.value, one, codec).ok)
local swapped = port.update("record", Store.compareAndSwap(true, one, two, codec))
assert(swapped.ok and Result.unwrap(Store.committed(swapped.value, two, codec)).payload == "two")
local stale = port.update("record", Store.compareAndSwap(true, one, two, codec))
assert(not stale.ok and Store.confirm(port, "record", Codec.copyData(two)).ok)
local transact = Store.transactor(port, clock)
local stamped = transact("stamp", function(_current: unknown, at: number): (unknown, string?)
	return { at = at }, nil
end)
assert(stamped.ok and Codec.equalData(stamped.value, { at = 10 }))
```

## kernel-value

`src/kernel/value` is the single boundary primitive for field copies, plain records,
dense sequences and bounded scalar values. It imports no domains or hosts. Exact
operations and exported types are in the [signature appendix](api-signatures.md#kernelvalue).

There is no persistent state and no required host operation. Callers supply field
sets, numeric bounds and string limits; domain codecs decide which combinations form
valid game state.

`raw` makes a shallow field copy of a table, including a table with a metatable. It
does not admit a record or validate nested values. `hasMetatable` detects that boundary.
`record` and `dense` reject metatables by default; their explicit `plain = false`
option is for callers that already own that decision. Record admission rejects
unknown fields and can require every declared field. Dense admission rejects gaps,
non-sequence keys and lengths above the supplied maximum.

`finite`, `whole`, `opaque` and `identifier` validate scalar constraints without
coercion. `nonempty` accepts any nonempty string, including whitespace. `freezeDeep`
freezes an acyclic table tree; it is not a decoder or a cycle detector. The module's
operation table is frozen.

Run the executable boundary examples from the repository root:

```sh
lute run tools/gate.luau --only specs --file src/kernel/value.verify.luau
```

The [specification](../src/kernel/value.verify.luau) checks that copying fields
does not retain a metatable or virtual fields, while plain-record admission still
rejects the original table. It also checks finite numbers, nonempty strings and
whole-number bounds. Inventory cargo and identity records consume
these same operations; their system specifications own domain invariants.

Admit an untrusted row with an exact field set and bounded scalars, then freeze the detached result, as in [kernel-value.luau](../examples/snippets/kernel-value.luau):

```luau
local function decode(raw: unknown): { id: string, count: number, tags: { unknown } }?
	local row = Value.record(raw, fields, true)
	if row == nil then
		return nil
	end
	local id, count, tags = Value.identifier(row.id, 16), Value.whole(row.count, 0, 99), Value.dense(row.tags, 4)
	if id == nil or count == nil or tags == nil then
		return nil
	end
	return Value.freezeDeep({ id = id, count = count, tags = tags })
end
local item = assert(decode({ id = "copper_ore", count = 3, tags = { "ore" } }))
assert(item.count == 3 and table.isfrozen(item.tags))
assert(decode({ id = "copper_ore", count = 3, tags = { "ore" }, extra = true }) == nil)
assert(decode({ id = "copper ore", count = 3, tags = {} }) == nil)
```

## actors

Configure the leash rules with your tuning, restart pursuit at the attacker, read each frame's verdict and walk the actor home when the leash breaks, as in [actors.luau](../examples/snippets/actors.luau):

```luau
local leash = Actors.leash.rules({
	pursuitTimeoutSec = 6,
	strayMultiplier = 2,
	unreachableSec = 4,
	evadeSpeedMultiplier = 2,
})
local pursuit = leash.engage({ x = 5, z = 0 })
local chasing, verdict = leash.pursue(pursuit, watch, 1)
assert(verdict == "hold" and chasing.idleSec == 1)
watch.position = { x = 31, z = 0 }
local _, broken = leash.pursue(chasing, watch, 1)
assert(broken == "leash")
local home, arrived = leash.evade(watch.position, origin, 8, 1)
assert(home.x == 15 and not arrived)
```

### Compose actor groups

Compile a closed itinerary once with `local sample = actors.circuit.compile(stops, speed)`. Each stop has a planar `point` and a nonnegative `wait`. Call `sample(time)` with an elapsed clock in the same units as the waits. The result gives the position, departing stop index and whether the group is resting. The return leg closes the cycle. Pausing the supplied clock pauses movement.

| Example | Adopter decision |
| --- | --- |
| [Resident](../examples/resident-route/run.luau) | Map resting stops to idle and work activities. |
| [Dungeon patrol](../examples/dungeon-patrol/run.luau) | Interrupt the loop outside its leash and resume at the post after arrival. |
| [Herd](../examples/wildlife-herd/run.luau) | Select speed and member spacing from danger and distance to the grazing area. |
| [Guard posts](../examples/guard-patrol/run.luau) | Offset the relief guard’s clock by half a rotation. |
| [Caravan](../examples/caravan/run.luau) | Follow connected roads and place escorts behind the wagon on each flank. |


Pass horizontal waypoints and a distance to `route.pointAt` to sample a route. Use `route.nearestS` to resume from an observed position.

Call `group.advance(path, distance, speed, elapsed)` and retain the returned distance for the next tick. Pass its anchor and unit heading to `group.slot(anchor, heading, forward, lateral)` for each member. Your offsets define the formation. See the [guard patrol](../examples/guard-patrol/run.luau).

For optional behaviour, pass an ordered list of `(group, elapsed) -> ()` functions to `group.update`. Each policy observes the previous policy’s changes. Policies can advance or pause a group’s clock. A host can use the same interface for scouting, support or reinforcement.

Call `engagement.step(groups, policy)` with a dense ordered list. Supply side and eligibility readers and a resolver. Each group pairs with the first eligible opposing group still available. All pairs are selected before resolution. The return value counts resolved pairs. The adopter owns support, retreat, replenishment and other group updates. See the [two-sided skirmish](../examples/skirmish/run.luau).

Use `engagement.assignTargets(attackers, rivals, range, across, lateralWeight)` for individual target assignment. Supply dense rosters with unique member IDs, planar positions and optional current target IDs. Reach is exclusive. Reachable reciprocal or existing engagements receive priority up to the fair share per rival. Remaining attackers prefer nearer, less crowded rivals, with an optional lateral distance penalty. Results map attacker IDs to rival IDs and omit attackers outside reach. Inputs retain their order.


Keep hostile actors fair and predictable. The rules cover how far a spawn notices a player by level difference, how long it
warns before it attacks. They cover when a chase breaks off and the enemy walks home, when a defeated spawn returns. They also cover how
long it spares the player who just cleared it. Players test these rules first in any open world.
They are the easiest to get subtly wrong: an enemy that can be dragged across the map, one that never gives up on
an unreachable ledge, or one that respawns on top of the player who killed it.

The game supplies every tuning value and every content lookup. Play owns the arithmetic and the order of checks,
so the server simulation, client previews and tests share one definition of a leash.

### State shape

`LeashConfig` sets `pursuitTimeoutSec` (how long a chase may go without fresh pressure), `strayMultiplier` (how far
past the aggro radius the target may stray from the engage point before that timeout counts), `unreachableSec` and
`evadeSpeedMultiplier`. A `LeashPursuit` holds the running `idleSec`, `unreachableSec` and the engage `anchor`. A
`LeashWatch` is one frame's observation: spawn `origin` and authored `radius`, current `position`, base
`aggroRadius`, `target` position, and whether the target is `unreachable` or the actor is `fleeing`. `pursue`
returns the next `LeashPursuit` and a `LeashVerdict`: `hold`, `leash`, `unreachable` or `timeout`.

`AggroConfig` holds a level `AggroCurve` (`perLevel` fraction of the base radius per level of difference, clamped
between `minFraction` and `maxFraction` of the base). An `AggroAlert` is a pending notice for one `actorId` with
`remainingSec` and `totalSec`. `peer` reads members through an `AggroView` that returns the id, pack, position and
whether the member can help, so it works over any actor record without copying it.

`RespawnConfig` sets the default `delayTicks` and the returning-player `graceSec`. A `RespawnGrace` names the
spared `actorId` and its `remainingSec`.

Types and configuration are exported from [src/core/actors/init.luau](../src/core/actors/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [aggro](../src/core/actors/aggro.luau) | `rules`; rules return `radius`, `reach`, `alertSec`, `alert`, `advance`, `peer` | `Point`, `Alert`, `Curve`, `Config`, `View`, `Rules` |
| [leash](../src/core/actors/leash.luau) | `rules`; rules return `radius`, `distance`, `inside`, `engage`, `pursue`, `evade` | `Point`, `Pursuit`, `Watch`, `Verdict`, `Config`, `Rules` |
| [respawn](../src/core/actors/respawn.luau) | `rules`; rules return `delay`, `at`, `due`, `grace`, `hold` | `Config`, `Grace`, `Rules` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

None. The game owns actor records, ticks and side effects. Each frame it calls `pursue` for engaged actors and
starts an evade on any verdict other than `hold`; `evade` then returns the next planar position home and whether
the actor arrived, where the game restores health and clears threat. Call `engage` whenever fresh threat lands so
the pursuit clock restarts at the attacker. Use `reach` for a broad-phase query and `radius` for the exact notice
test, and `alert` and `advance` for warn-then-attack enemies. On defeat, store `at(defeatTick, authored)`; on each
tick, `due` says when to respawn, `grace(killerId)` spares the last killer, and `hold` keeps that grace only while
the game says the player is alive and inside the leash. Feed `inside` to the [threat table](#threat)'s
`insideLeash` candidate flag so leash pruning and pursuit agree. Content gates such as safe zones, quest-dormant
spawns, encounter phases and faction rules stay in the game and decide what it passes in.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/actors/leash.verify.luau --name "times out a target that kites far from the engage point without fresh pressure"
```

The executable specifications for [leash](../src/core/actors/leash.verify.luau),
[aggro](../src/core/actors/aggro.verify.luau) and [respawn](../src/core/actors/respawn.verify.luau) supply complete
configurations and cover leash edges, pursuit verdicts, evade movement, the level curve, alert windows, pack
support, respawn timers, returning-player grace and construction refusals.

### Invariants

A point on the leash rim is inside. A missing, zero or non-finite authored leash means unleashed. Leash breaks win
over unreachable breaks, which win over pursuit timeouts; a fleeing actor keeps its pursuit clock still. Every
scaled aggro radius stays within `reach` of its base, a non-positive base never notices anyone, and nonsense levels
read as level one. An alert fires exactly once. Pack support scans members in sorted id order and never returns the
asking member. Respawn falls back to the configured delay for missing or nonsense authored delays, and grace ends
the moment the game reports it no longer holds. Malformed configuration refuses at construction. Rules are pure
and keep no state.

## bank

Move items between carried inventory and a vault with bounded receipt replay.

Build the vault over your profile callbacks, then apply a deposit, replay its receipt and read each refusal, as in [bank.luau](../examples/snippets/bank.luau):

```luau
local vault = Bank.vault.vault(settings)
local carried: Profile = { inventory = { copper_ore = 3, keepsake = 1 }, bank = vault.default(), bagSlots = 2 }
local deposit = { kind = "deposit", itemId = "copper_ore", count = 2, bankerId = "banker-a", requestId = "request-1" }
local stored = assert(vault.apply(carried, deposit))
assert(stored.inventory.copper_ore == 1 and stored.bank.items.copper_ore == 2)
assert(vault.apply(stored, deposit) == stored)
local changed = { kind = "deposit", itemId = "copper_ore", count = 1, bankerId = "banker-a", requestId = "request-1" }
assert(select(2, vault.apply(stored, changed)) == "request_conflict")
local keepsake = { kind = "deposit", itemId = "keepsake", count = 1, bankerId = "banker-a", requestId = "request-2" }
assert(select(2, vault.apply(stored, keepsake)) == "item_permanent")
```

### State shape

`State = { items, receipts, receiptOrder }`; requests identify direction, item, count, banker and receipt.

Types and configuration are exported from [src/core/bank/init.luau](../src/core/bank/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [vault](../src/core/bank/vault.luau) | `adjust`, `vault`; `vault(config)` returns `apply`, `default`, `project`, `request`, `sameRequest` | `Inventory`, `Request`, `State`, `Config`, `Vault` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply profile read/write, permanent-item admission, capacity/fit and transfer callbacks. Persist inventory and vault together.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/bank/vault.verify.luau --name "refuses permanent carried items without moving or duplicating them"
```

The [executable specification](../src/core/bank/vault.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: refuses permanent carried items without moving or duplicating them.

### Invariants

A refused transfer moves nothing. Receipt replay cannot move an item twice. Permanent items remain carried.
A count is a whole number from one to `maxStack`. With `maxStack = math.huge`, a stored or requested count of `math.huge` is accepted.
The `vault` module table and every `vault(config)` result are frozen; the configuration is not.

## cast

Queue a cast near its cooldown deadline and reject stale wakeups.

Configure the queue window, admit a cast that arrives just inside its cooldown and consume it only with the matching token once it is due, as in [cast.luau](../examples/snippets/cast.luau):

```luau
local rules = Cast.queue.rules({ windowSec = 0.4, minRetrySec = 0.05, maxRequeues = 4 })
local windows = Cast.queue.windows(10, 1.5, 0, 0)
local remaining = Cast.queue.remaining(windows, 11.25)
assert(remaining == 0.25 and not Cast.queue.ready(windows, 11.25))
local idle = Cast.queue.empty<<string>>()
local queued, entry = rules.enqueue(idle, "ability-a", 0, "on_gcd", remaining, 11.25)
assert(entry ~= nil and entry.dueAt == 11.5 and entry.requeues == 1)
local early, nothing = Cast.queue.take(queued, entry.token, 11.4)
assert(early == queued and nothing == nil)
local drained, due = Cast.queue.take(queued, entry.token, 11.5)
assert(due ~= nil and due.payload == "ability-a" and drained.queued == nil)
```

### State shape

`State<T> = { nextToken, queued? }`; queued entries retain payload, due time and a generation token. `Windows` holds independent deadlines.

Types and configuration are exported from [src/core/cast/init.luau](../src/core/cast/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [queue](../src/core/cast/queue.luau) | `cancel`, `empty`, `ready`, `remaining`, `rules`, `take`, `windows`; `rules(config)` returns `delayFor`, `enqueue`, `minimumCadenceSec`, `shouldQueue` | `Config`, `Entry`, `State`, `Windows` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply time from one steady clock of the process that owns the queue, queue-window/retry tuning and immutable payloads. The game schedules wakeups, checks actor identity and executes the cast.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/cast/queue.verify.luau --name "queue admission preserves reason, inclusive window and finite boundaries"
```

The [executable specification](../src/core/cast/queue.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: queue admission preserves reason, inclusive window and finite boundaries.

### Invariants

Window admission is inclusive. Only a matching due token is consumed. Refusals retain the previous queue; cancellation invalidates old callbacks.

## character-leases

Keep one character session authoritative across renewal, takeover, departure/arrival and deletion recovery.
Import [core/identity](../src/core/identity/init.luau); it exports the component APIs and their types.

Create the record policy and the store coordinator, then acquire, renew and release one character through your atomic store port, as in [character-leases.luau](../examples/snippets/character-leases.luau):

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

### State shape

`CharacterLeaseRecord` contains `schemaVersion`, `revision`, `characterId`, optional `zoneId`,
optional `sessionId`/`acquisitionId`, `expiresAt`, and explicit `retirement`/`arrival` slots.
Each slot is either `false` or its typed receipt. A retirement receipt identifies operation,
fingerprint, fence and time; an arrival receipt identifies session, acquisition, fence and time.
An unowned row has both owner fields absent and zero expiry. Returned rows are detached mutable
values, allowing the game's atomic transform to compose them without changing its input.
The owner, revision and expiry projection uses the [kernel lease rules](api.md#kernel-lease).
Retirement and arrival remain domain receipts, validated by the character record codec.

### Operations

| Component | Operations |
| --- | --- |
| [character_lease](../src/core/identity/character-lease.luau) | `create(config)` returns record `create`, `copy`, `equal`, witness/claim decoders, `retire`, `restore`, `arrive`, `retired`, and receipt readers. |
| [character_lease_store](../src/core/identity/character-lease-store.luau) | `create(config)` returns atomic `acquire`, `renew`, `release`, `retire`, `restore`, and `arrive`. |
| [retirement](../src/core/identity/retirement.luau) | `create(config)` returns `view` and `decide`: retire, restore, settled, orphan or invalid. |

The [signature appendix](api-signatures.md#signature-appendix) contains every configuration field and result type.

### Refusal reasons

`acquire` refuses with `identity_invalid`, `zone_invalid` or `time_invalid` before it touches storage.
From storage it refuses with `character_retired`, `identity_mismatch`, `revision_max`, `lease_held`, a codec reason such as `record_invalid` or `schema_unsupported`, the store's own reason, `store_failure` or `readback_mismatch`.
`renew` refuses with `identity_invalid`, `revision_invalid`, `time_invalid` or `revision_max` before storage.
From storage it refuses with `lease_missing`, `character_retired`, `identity_mismatch`, `lease_not_owned`, `lease_stale`, `lease_expired`, `revision_max`, a codec reason, the store's own reason, `store_failure` or `readback_mismatch`.
`release` refuses with `identity_invalid` or `revision_invalid` before storage.
From storage it refuses with `lease_missing`, `identity_mismatch`, `lease_not_owned`, `lease_stale`, `revision_max`, a codec reason, the store's own reason, `store_failure` or `readback_mismatch`.
`lease_stale` means the caller still holds the lease at another revision. Read the lease and continue from its revision.
`lease_not_owned` means the stored lease does not prove the caller holds it. Stop writing for that session.
`readback_mismatch` and `store_failure` mean storage did not confirm the write. They say nothing about who holds the lease.

### Required host operations

Supply the saved schema, numeric/string bounds and a pure `migrate(unknown) -> unknown` projector.
The projector must leave its input unchanged; its result still passes the full record validator.
An identity projector deliberately refuses older schemas. Migration rules and their rollout belong to the game.
Factories snapshot scalar configuration; retirement also copies its phase maps. Phase sets must be disjoint.

Supply the [atomic store port](api.md#kernel-store) and a character-key builder. The port includes
uncached reads and atomic updates. A canceled callback that observes an apparent replay still
requires an uncached read confirming the expected record or permitted absence. Transport failures retain their
actual reason; an earlier callback observation never turns into success without durable readback.
A refusal may come from the read before the update or from the update's last callback run.
A store failure that carries no reason answers `store_failure`.
Restoring an absent key confirms uncached absence and returns the unowned empty record without
a write. Acquisition, retirement and arrival require complete-record receipts.

`acquire` reads the lease through the port's uncached `read` before it updates.
When that row is retired, at its last revision, or held by a session that counts as live, `acquire` returns the refusal and runs no update.
In every other case the update decides, as before. That includes a read that fails, raises or returns a row that cannot be decoded.
The port's `read` must be uncached. A cached read can keep answering `lease_held` after a release until the cache expires.
A granted `acquire` costs one read and one update. A refusal that the read decides costs one read.
A refused `retire`, `restore` or `arrive` cancels its update and writes nothing.

Pass authoritative timestamps, TTL and session-liveness observations. The timestamps are stored and compared
across servers, so they must be [shared time](#shared-time). Optional live-session callbacks
control early takeover and retention of a lapsed lease. Without an early-liveness callback, an
unexpired foreign session holds its lease. Use the same identity/zone limits in the store and record policy.
The game owns the namespace, leases' durable ordering, caller authentication, session scheduling,
deletion phase maps and notices. These modules never discover services or write storage themselves.

### Runnable example

```sh
lute run examples/character-leases/run.luau
```

The [complete example](../examples/character-leases/run.luau) uses a distinct schema and small
bounds, then drives the real store coordinator through the [verification host](../tools/fixtures/character-leases.luau).
It acquires, retires, drains the old owner, restores and consumes an arrival receipt once.

```sh
lute run tools/gate.luau --file src/core/identity/character-lease.verify.luau --file src/core/identity/retirement.verify.luau
```

### Invariants

- Renewal and release require exact character, session, acquisition and revision. Expiry is an exact boundary.
- Only `acquire`, `renew` and `release` advance `revision`. `retire`, `restore` and `arrive` change their receipt slot and keep `revision`, owner and expiry, so a retired character's holder releases with the revision it already holds.
- `release` answers success only to the caller that freed the lease. A caller that finds the lease free at `expectedRevision + 1` succeeds only if this repository saw it hold the lease at `expectedRevision` through the same store port.
- Any other caller that finds the lease free at the next revision gets `lease_not_owned`. The stored row keeps no trace of who released it.
- A repository keeps that proof in memory for at least the next 1024 releases of other keys. A retry through another repository, another port object or another server gets `lease_not_owned`; the lease is free either way.
- A `renew` that finds the lease already at `expectedRevision + 1` succeeds when the stored expiry equals `now + ttl`. Otherwise it answers `lease_stale`.
- `renew` answers `readback_mismatch` only when its own write reads back differently. A late duplicate never gets a storage-fault reason.
- A cancelled callback with no recorded cause answers `store_failure` in every operation.
- A row that the record policy cannot decode or build answers the codec's reason, or `record_invalid` when the codec gives none. This holds for mismatched store and record limits too.
- Arrival requires the acquired revision to exceed its departure fence; another holder cannot reuse a consumed departure.
- Only the retirement operation with the matching fingerprint and an adequate fence can restore its tombstone.
- Retired characters cannot acquire or arrive, while their existing owner can drain and release.
- Replay preserves receipts. Callback retries clear provisional results. Unconfirmed, forged or failed readback does not become success.
- Saved rows require both receipt slots. Schema, limits and planner phase admission come from caller policy.

The holder's replayed release settles and a bystander's does not; a held lease refuses a late acquire without a write; a late duplicate renewal is stale, as in [character-leases.luau](../examples/snippets/character-leases.luau):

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
missing, malformed and foreign receipt fields, fences every holder identity, compares complete records
and preserves detached replay results. Adopters retain checks for their configured schema, migrations,
limits and native persistence wiring. Atomic cases cover replayed acquisitions, malformed stored rows,
foreign identities, exact expiry, terminal revision reserve, retired-owner draining and durable receipt
recovery. Store callback retries and uncached readback remain observable at each adopter's native adapter.

See [adoption](adoption.md) for consumer boundary and cutover requirements.

## character

Coordinate death observations, recovery timers and cancellable body replacement.

Create the respawn host over your injected dependencies, track a player, schedule recovery after an observed death and let the timer respawn it, as in [character.luau](../examples/snippets/character.luau):

```luau
local host = Character.respawn_host.create(deps)
host.track("player-1")
died()
host.schedulePending("player-1")
assert(host.pendingAt["player-1"] == 0 and respawns == 0)
advance(5)
assert(respawns == 1 and host.pendingAt["player-1"] == nil)
```

### State shape

A `Host<P,C,O>` owns character generations and watches; `Observation<C>` carries current body/death observations.

Types and configuration are exported from [src/core/character/init.luau](../src/core/character/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [respawn-host](../src/core/character/respawn-host.luau) | `completeSpawn`, `create` | `Refresh`, `Observation`, `Dependencies`, `Host` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject ownership, observe/connect, schedule/cancel, current-session checks, spawn, body validation and destination restoration from `Dependencies`.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/character/respawn-host.verify.luau --name "uses authoritative death state after a previously live body disappears"
```

The [executable specification](../src/core/character/respawn-host.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: uses authoritative death state after a previously live body disappears.

### Invariants

A body change revokes old waits. Spawn retries are bounded. Restoration requires a current session and valid new body.

## chat

Project channel audiences, parse commands and budget senders.

Parse a channel command, test whether a listener is in the audience and charge the sender's budget, as in [chat.luau](../examples/snippets/chat.luau):

```luau
local channels = Chat.channels
local scope, text = channels.parse("/p regroup at the gate", { p = "party", w = "whisper" })
assert(scope == "party" and text == "regroup at the gate")
local party: Chat.ChannelsRule = { audience = "party", sameRealm = true, selfDelivery = true }
assert(channels.allows(party, speaker, ally, false))
assert(not channels.allows(party, speaker, stranger, true))
local budget: Chat.ChannelsBudget = { capacity = 1, refillPerSec = 0.5 }
local sent, bucket = channels.consume(nil, budget, 10)
local again, drained = channels.consume(bucket, budget, 10)
assert(sent and not again and drained.tokens == 0)
assert((channels.consume(drained, budget, 12)))
```

### State shape

`Member` describes audience admission; `Bucket` and `Budget` track consumption; `Audience` and `Rule` describe channel scope.
`Audiences` is a set of channel names the game declared, each with its `Rule`.

Types and configuration are exported from [src/core/chat/init.luau](../src/core/chat/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [channels](../src/core/chat/channels.luau) | `allows`, `audiences`, `consume`, `keep`, `pairName`, `parse`, `trim`, `window`; `audiences(rules)` returns `allows`, `names`, `rule` | `Member`, `Audience`, `Rule`, `Audiences`, `Bucket`, `Budget` |
| [phrases](../src/core/chat/phrases.luau) | `catalog`, `rules`; `rules(config)` returns `admit`, `catalog` | `Phrase`, `Config`, `Admitted`, `Refusal`, `API` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

`Audience` is a fixed union of six built-in checks: `say`, `realm`, `party`, `guild`, `warband` and `whisper`.
`channels.audiences(rules)` declares the game's own channel names.
`rules` maps each name to a `Rule`, and the rule's `audience` picks one of the six built-in checks.
It returns an `Audiences` value with `names`, `rule` and `allows`.
`names()` lists the declared names in ascending order, frozen.
`rule(name)` returns the frozen rule for a declared name and nil for any other value, so it also validates a channel a client sent.
`allows(name, speaker, listener, reachable, pair)` applies `channels.allows` with that name's rule and returns false for an undeclared name.
An empty name, an unknown audience or a flag that is not a boolean raises.
The value keeps its own copy of the rules.

`channels.keep(lines, limit)` returns two fresh lists: the newest `limit` lines, then the older lines it dropped, each in the original order.
It never changes `lines`, so it accepts a frozen or shared list.
`channels.trim(lines, limit)` is the in-place form: it removes the oldest lines from the list you pass and returns them.
Both keep the same lines for the same `limit`.
Declare channel names and keep a bounded history, as in [chat-phrases.luau](../examples/snippets/chat-phrases.luau):

```luau
local audiences = Chat.channels.audiences({
	team = { audience = "party", sameRealm = true, selfDelivery = true },
	lobby = { audience = "realm", sameRealm = true, selfDelivery = true },
})
assert(audiences.rule("team") ~= nil and audiences.rule("spectators") == nil)
assert(table.concat(audiences.names(), ",") == "lobby,team")
local history = table.freeze({ "one", "two", "three" })
local kept, dropped = Chat.channels.keep(history, 2)
assert(#history == 3 and kept[1] == "two" and dropped[1] == "one")
```

### Required host operations

Supply member observations, audience rules, sender budgets, time and history limits. The game performs platform privacy checks and transports admitted text.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/chat/channels.verify.luau --name "membership preserves proximity, realm, group and private pair boundaries"
```

The [executable specification](../src/core/chat/channels.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: membership preserves proximity, realm, group and private pair boundaries.

### Invariants

Private pair identities are deterministic. Realm/group/proximity filters do not leak membership. Rate refusal does not invent budget.
An undeclared channel name reaches no listener. `keep` and `window` leave their input unchanged; `trim` edits the list it is given.
The [example chat specification](../examples/world/chat.verify.luau) covers native filter failures
and sender/recipient session changes during filtering at the consumer's transport boundary.

### Quick phrases

Quick phrases let a player send a preset line instead of free text. The game supplies the list. Play checks the requested phrase id against the list and the channel, then spends the same sender budget that free text spends.

`Phrase` holds an id, its `text`, an optional category and an optional list of allowed channels. `text` is opaque to Play: use the line itself or a key the client translates. A phrase without `channels` is allowed in every channel whose name is a non-empty string of at most `maximumLength`. `Config` holds the list, `maximumPhrases` and `maximumLength`, which bounds each id, text, category and channel name.

| Component | Operations | Exported types |
| --- | --- | --- |
| [phrases](../src/core/chat/phrases.luau) | `rules`, `catalog`; the rules return `admit`, `catalog` | `Phrase`, `Config`, `Admitted`, `Refusal`, `API` |

- `admit(bucket, budget, now, phraseId, channel, cost)` returns the admitted phrase, a refusal and the bucket to keep. An admitted phrase carries its id, the channel, its text and its category, and is frozen. `cost` defaults to 1; a negative or non-finite `cost` raises `invalid phrase cost`.
- It refuses with `phrase_unknown`, `channel_invalid` or `channel_not_allowed`, in that order, before spending and hands back the bucket it was given. `channel_invalid` means the channel is not a non-empty string of at most `maximumLength`. That check applies to every phrase, including one that lists no channels. It refuses with `rate_limited` when [`channels.consume`](../src/core/chat/channels.luau) refuses, and returns that refilled bucket.
- `catalog(channel)` lists fresh copies of the phrases in the supplied order, all of them or only those allowed in one channel. A channel that `admit` would refuse as `channel_invalid` lists nothing. `Phrases.catalog(config, channel)` does the same from a configuration.

A list past `maximumPhrases`, a duplicate id, an empty or overlong id, text, category or channel name and a repeated channel raise.

#### Required host operations

The game supplies the phrase list, the channel names, each sender's bucket and budget and the clock value. Pass the same bucket and budget that the sender's free text uses, and store the returned bucket. The game authenticates the sender, checks the audience with `channels.allows`, performs platform privacy checks and delivers the admitted phrase. Clients send only a phrase id and a channel. Play bounds the channel's type and length; the game checks that it is one of its own channels, for example with `channels.audiences(rules).rule(channel)`.

#### Binding

One sender budget admits a team phrase, refuses it in another channel and then refuses a second phrase, from [chat-phrases.luau](../examples/snippets/chat-phrases.luau):

```luau
local Chat = require("@play/src/core/chat")
local phrases = Chat.phrases.rules({
	maximumPhrases = 8,
	maximumLength = 32,
	phrases = {
		{ id = "hello", text = "phrase.hello" },
		{ id = "push", text = "phrase.push", channels = { "team" } },
	},
})
local budget = { capacity = 1, refillPerSec = 1 }
local admitted, _, bucket = phrases.admit(nil, budget, 10, "push", "team")
local _, wrongChannel = phrases.admit(bucket, budget, 10, "push", "lobby")
local _, limited = phrases.admit(bucket, budget, 10, "hello", "lobby")
```

#### Invariants

Only a listed phrase in an allowed channel is admitted, and its text always comes from the list. A phrase and a free-text line draw from one bucket. A refused phrase never gains budget, and no `cost` adds budget. An admitted phrase never carries a channel that is not a bounded string. The catalog keeps the supplied order and never exceeds `maximumPhrases`. The rules keep their own copy of the list, so later changes to the configuration or to a returned catalog do not alter them.

#### Focused gate

```sh
lute run tools/gate.luau --file src/core/chat/phrases.verify.luau
```

The [executable specification](../src/core/chat/phrases.verify.luau) covers an unknown id, a malformed channel, a channel restriction, the budget shared with free text, the bucket returned on refusal, an invalid cost, catalog order, invalid configuration, frozen results and purity.

## combat

The combat family has two components. `contact` decides whether an attack connects at all: admit an
immutable attack snapshot, reserve one contact after anticipation, recheck current custody and spatial
evidence, and retain recovery until its deadline. `hits` decides what a connecting attack does: whether it
misses, crits, is dodged, parried or blocked, and whether the attacker's weapon skill improves. Import
`src/core/combat/contact` and use `configure(config)`, or `src/core/combat/hits` and use `rules(config)`.
Cast retry windows remain a separate [cast](api.md#cast) concern.

The family entry exports every component type under a prefix. Beside the `Hits*` aliases it exports
`ContactIdentity`, `ContactPlan<P>`, `ContactState<P>`, `ContactStatus`, `ContactTransition<P>`,
`ContactConfig<P>` and `ContactAPI<P>`.

Configure contact with your payload decoder and the hit rules with your tuning, then admit a swing, reserve and resolve its contact and roll the strike, as in [combat.luau](../examples/snippets/combat.luau):

```luau
local contact = Combat.contact.configure<<Payload>>({ copyPayload = copyPayload, epsilon = 1e-6, idLimit = 64 })
local hits = Combat.hits.rules(tuning)
local swing = Result.unwrap(contact.admit(plan))
local windup = contact.advance(swing, { tick = 11, dt = 0.25, source = source })
assert(windup.status == "contact" and windup.next ~= nil and windup.next.reserved)
local landed = contact.resolve(windup.next, observed(3))
assert(landed.status == "contact" and landed.next ~= nil and landed.next.contacted)
local miss = hits.missChance(10, 12, 48, hits.skillCap(10))
local struck = hits.strike({
	damage = swing.plan.payload.impact,
	kind = "physical",
	miss = miss,
	keys = { miss = "swing-1", crit = "swing-1" },
})
assert(struck.outcome == "crit" and struck.damage == 40)
```

### Hit resolution

Every action game with levels and gear needs the same table of chances. Players notice the moment it is
unfair or inconsistent: a miss chance that ignores level gaps, crits that differ between server and replay,
a block that sometimes runs before a dodge. `hits` owns that arithmetic and its order of checks so the
authoritative simulation, client previews, balance tools and tests share one definition.

`Config` sets the `Miss` curve (`base` chance, `perLevelAbove` for each level the defender leads,
`perSkillBelowCap` for each weapon skill point short of the cap, and a `max` ceiling), and the `Skill` progression.
`Skill` takes `perLevel` cap growth, `upFloor` minimum gain chance below the cap, and `favoredGap` that lifts a favored
weapon to within that many points of its cap. `Config` also sets the `Crit` base `chance` and a multiplier for each damage kind
the game names (for example physical and spell), and the `blockFraction` of damage a block lets through.
It also sets the `flatMiss` chance for attackers that have no weapon skill, and an optional keyed `Roll`.

A `Roll` receives a `Stream` (`miss`, `crit`, `skill`, `avoid`, `block` or `flat`) and the caller's key, and
returns a number in `[0, 1)`. The default passes the stream, a colon and the key to `hash`, as every earlier
release did, so recorded fights and tuned balance keep their outcomes. Inject a different source to share an
existing roll stream or to force outcomes in tests. Build keys from data that identifies one attack, such as tick,
attacker, target, ability and current health, so retries and replays agree.

`hash(key)` is unchanged. It passes a large number through `math.sin`, and the last digits of that result come from the host's math library.
A `hash` roll that falls very close to a chance could therefore differ between two hosts; whether it does has not been measured.
`exactHash(key)` is FNV-1a with an avalanche finalizer in exact 32-bit integer arithmetic, divided by 2^32.
It returns a number in `[0, 1)` that is identical on every host.
`exactRoll(stream, key)` is a ready `Roll` that passes the stream, a colon and the key to `exactHash`.
A game opts in with `roll = exactRoll`. Every roll then differs from the default one, so opt in before fights are recorded or balance is tuned.
Both rolls appear in [combat.luau](../examples/snippets/combat.luau):

```luau
local keyed = table.clone(tuning)
keyed.roll = nil
assert(Combat.hits.rules(keyed).roll("crit", "swing-1") == Combat.hits.hash("crit:swing-1"))
local exact = table.clone(tuning)
exact.roll = Combat.hits.exactRoll
assert(Combat.hits.rules(exact).roll("crit", "swing-1") == Combat.hits.exactHash("crit:swing-1"))
assert(Combat.hits.rules(exact).roll("crit", "swing-1") ~= Combat.hits.rules(keyed).roll("crit", "swing-1"))
```

| Operation | Purpose |
| --- | --- |
| `skillCap(level)` | Weapon skill ceiling for a level; nonsense levels read as level one |
| `skill(stored, level, favored)` | Current skill from a stored value, clamped to `[1, cap]` and lifted for a favored weapon |
| `missChance(attackerLevel, defenderLevel, skill, cap, hitBonus?)` | Miss chance after the ceiling, less any hit bonus, never negative |
| `skillUpChance(skill, cap)` and `train(skill, cap, key)` | Gain chance and the gained value, or nil |
| `critMultiplier(kind)` | Configured multiplier; an unknown kind is a programming error |
| `strike(Strike)` | Miss roll, then crit roll, returning `StrikeResult` `{ outcome, damage }` |
| `defend(Defend)` | One avoidance roll for dodge then parry, then a block roll, returning `DefendResult` |
| `flatMiss(key)` | Flat miss test for attackers without weapon skill |

A `Strike` carries the incoming `damage`, its `kind`, an optional `miss` chance (omit it for attacks that cannot
miss, such as spells), `critBonus` added to the base chance, `crit = false` for periodic ticks, and `StrikeKeys`.
A `Defend` carries `damage`, the defender's `dodge`, `parry` and `block` chances and `DefendKeys`; read those
chances from the [stats](#stats) sheet's `chances`. Missing, negative or non-finite chances and bonuses read as
zero.

The game keeps everything that is content: which abilities count as spells, which weapon a class favors, base
damage and weapon cadence, armor and resistances (use the stats sheet's `mitigate`), threat, presentation and
side effects. It stores the skill `train` returns.

```sh
lute run tools/gate.luau --file src/core/combat/hits.verify.luau
```

The [specification](../src/core/combat/hits.verify.luau) covers golden values of the exact hash, the default roll and the earlier hash.
It also covers skill caps and favored floors, training odds, the miss curve and ceiling, hit bonus, roll order, crit multipliers and rounding,
periodic opt-out, avoidance ordering, block fractions, flat misses and construction refusals. A miss consumes
no crit roll, a dodge or parry consumes no block roll, and rules are pure and keep no state.

### Contact

Import `src/core/combat/contact` and use `configure(config)`. The combat family exposes it as `contact`.

### State and operations

`Plan<P>` freezes source/target identities, body/content tokens, movement epochs, equipment token,
sequence, admission tick, phase durations, range and an opaque payload. `State<P>` holds that plan,
elapsed time, last clock tick, contact reservation and consumption. All returned records are immutable.

`admit(unknown)` returns the kernel result envelope. It rejects malformed records, nonfinite or
negative phase/range values and non-data payloads, copies identity and payload maps, then freezes them.
The injected payload decoder validates the adopter's schema and must return detached data without effects.

`advance(state, {tick, dt, source})` returns `waiting`, `contact`, `complete` or `cancelled` and the next
pending state. It skips the admission tick and duplicate clock delivery, rejects backwards/nonfinite
clocks, checks current source identity/liveness/control/equipment, and reserves contact at the configured
epsilon boundary. A large step still reserves only one contact. It does not invoke consequences.

`resolve(state, observation)` consumes that reservation after any intervening authoritative work.
It checks both current identities and liveness again. Invalid custody cancels; missing, blocked,
malformed, negative, nonfinite or out-of-range current distances and spatial observations miss.
Only a caller-approved `spatialExempt` for identical source/target IDs bypasses spatial evidence.
It returns `contact`, `missed` or `cancelled`; a consumed contact cannot repeat. A nil next state after
contact or miss means recovery also completed during that step.

### Host contract

No native host operations are required. Supply a finite fixed-time delta, an integer tick that never decreases,
current normalized identities, source equipment/control/liveness, target liveness, current physical
distance, current line-of-sight evidence and an explicit legality decision. IDs and tokens are opaque.
Configure identity bounds, epsilon and the payload decoder. Keep catalogs, class/realm legality,
reaction prerequisites, coefficients, resource policy, clock ownership and presentation routing local.

Install every returned state under one authoritative reducer. Resolve the reserved state against fresh
observations, install its successor, then apply at most one game consequence for a `contact` result.
Commit accepted resource/cooldown changes atomically with admission; refuse before modifying game state.
Do not serialize a client-supplied frozen plan as authority or reapply an old returned transition.

### Runnable example and invariants

```sh
lute run tools/gate.luau --file src/core/combat/contact.verify.luau
```

The [test scene](../tools/fixtures/combat.luau) uses the same public API with a numeric impact and
opaque metadata map. Its [specification](../src/core/combat/contact.verify.luau) exercises admission
isolation, exact/epsilon thresholds, duplicate delivery, zero/oversized phases, single contact and
recovery, invalid clocks, custody replacement, fresh spatial refusal and explicit self-contact.
Inputs remain unchanged on every refusal. These pure fixtures do not establish animation timing,
audible playback, native spatial sampling or a game's atomic resource wiring.

## control

Apply diminishing control durations with fixed reset deadlines.

Configure the duration steps and categories, then apply repeated control and install each returned state, as in [control.luau](../examples/snippets/control.luau):

```luau
local rules = Control.diminishing.rules({
	resetSec = 18,
	multipliers = { 1, 0.5, 0.25, 0 },
	categories = {
		stun = { family = "hard", durationCapSec = 6, immunityPrice = 0, immunityMinSec = 0, immunityMaxSec = 0 },
	},
})
local fresh = Control.diminishing.empty()
local first = rules.apply(fresh, "stun", 8, 100)
assert(first.step == "full" and first.grantedSec == 6)
local second = rules.apply(first.dr, "stun", 4, 105)
assert(second.step == "reduced" and second.grantedSec == 2 and second.dr.stun.windowExpiry == 118)
local third = rules.apply(second.dr, "stun", 4, 110)
local fourth = rules.apply(third.dr, "stun", 4, 117)
assert(third.grantedSec == 1 and fourth.immune and fourth.grantedSec == 0)
```

### State shape

`State` maps both category names and family names to `Bucket` values.
A category's bucket counts its duration steps until the reset deadline. A family's bucket holds that family's immunity window.
`Category` selects policy and `Result` returns the admitted duration and next state.

Types and configuration are exported from [src/core/control/init.luau](../src/core/control/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [diminishing](../src/core/control/diminishing.luau) | `clone`, `empty`, `rules`; `rules(config)` returns `apply` | `Bucket`, `State`, `Category`, `Config`, `Step`, `Result` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply category definitions, duration steps, reset windows and time. The host applies admitted control and installs state.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/control/diminishing.verify.luau --name "duration steps retain a fixed reset deadline and saturate until exact expiry"
```

The [executable specification](../src/core/control/diminishing.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: duration steps retain a fixed reset deadline and saturate until exact expiry.

### Invariants

Steps saturate at immunity until reset. Exact expiry resets the bucket. A repeated application does not slide the original reset deadline.

## craft

Validate and project recipe definitions into immutable material requirements.

Build a catalog from your source and rung rules, then project an authored row into a frozen recipe, as in [craft.luau](../examples/snippets/craft.luau):

```luau
local catalog = Craft.recipes.catalog({
	sources = { common = true, contested = true },
	rungs = {
		basic = { contested = { max = 0 } },
		advanced = { contested = { min = 1 } },
	},
})
local authored = {
	id = "recipe.copper_blade",
	rung = "basic",
	outputItemId = "item.copper_blade",
	inputs = { { materialId = "copper_ore", source = "common", quantity = 2 } },
}
local recipe = assert(catalog.projectRecipe(authored))
assert(recipe.inputs[1].quantity == 2 and table.isfrozen(recipe.inputs))
```

### State shape

`Recipe` contains material stacks and output; `Catalog` holds projected definitions under caller-provided source rules.

Types and configuration are exported from [src/core/craft/init.luau](../src/core/craft/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [recipes](../src/core/craft/recipes.luau) | `catalog`; `catalog(config)` returns `projectRecipe` | `MaterialStack`, `Recipe`, `SourceRule`, `Config`, `Catalog` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply authored rows, source classification, identifiers and bounds. Inventory spending, stations and durable grants belong to the game.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/craft/recipes.verify.luau --name "projects a frozen recipe and rejects malformed authored rows"
```

The [executable specification](../src/core/craft/recipes.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: projects a frozen recipe and rejects malformed authored rows.

### Invariants

Malformed rows refuse. Accepted recipes are detached and frozen. Material requirements come from game data.
The `recipes` module table and every `catalog(config)` result are frozen; the configuration is not.

## death

Decide what happens after a defeat: when release opens, where the character wakes, whether a party member may
revive it, and how much experience the defeat costs until the character walks back to its echo.

The death record itself (generation, phase, corpse, anchor and declared cost) is
[progression recovery](#progression); bind and hearth return is [progression hearth](#progression). This family
supplies the rules around them.

Configure release, revive and debt, stamp the defeat, gate recovery on the hold, charge the debt and apply the chosen release outcome, as in [death.luau](../examples/snippets/death.luau):

```luau
local release = Death.release.release({ holdSec = 3 })
local revive = Death.revive.revive({ windowSec = 60, nearbyRange = 80, reach = 12, healthFraction = 0.25 })
local debt = Death.debt.debt({ startLevel = 10, slice = 0.1 })
local deadAt = assert(release.nextPendingAt(true, false, nil, 100))
assert(not release.canRecover(0, true, deadAt, 102, release.delaySec(1)))
assert(release.canRecover(0, true, deadAt, 103, release.delaySec(1)))
local owed = debt.amount(12, 12400, xpForLevel)
assert(owed == 100 and debt.floor(12, 12050, -owed, xpForLevel) == 12000)
local outcome = release.choose("bind", { anchor = point(0, 0), corpse = echo, bind = point(200, 50) })
assert(outcome.target.x == 200 and outcome.clearsEcho and outcome.debt == "forgive")
```

### State shape

`ReleaseConfig` sets the minimum time a defeated character stays down. `ReleaseChoice` names how the character
returns: `anchor` (the saved recovery anchor), `release` (the release point), `post` (a forward post), `bind`
(the bound hearth point) or `revive` (in place, by an ally). `ReleasePoints` holds the candidate points and
`ReleaseOutcome` is the chosen target with the revive flag, whether the echo clears, and a `ReleaseDebtAction`
(`keep`, `restore` or `forgive`). `ReleaseResetState` describes a player-initiated reset request.
`ReviveConfig` sets the wait window, the nearby range that lets a defeated character wait, the reach a reviver
must be within and the share of health a revive restores. `ReviveClaim` is one revive attempt,
`ReviveRefusal` its ordered refusals, `ReviveAlly` a party member view and `ReviveWindow` an open wait tied to a
defeat generation. `DebtConfig` sets the first level that pays experience debt and the slice of the level span
it costs. `PlacesConfig` supplies authored recovery places per zone, an optional arrival hub per zone, forward
posts per faction and the zone order. `PlacesOffer` is a recovery choice offered on the death screen and
`PlacesBeacon` a contested point whose holder unlocks a forward post.

Types and configuration are exported from [src/core/death/init.luau](../src/core/death/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [release](../src/core/death/release.luau) | `release`; returns `HOLD_SEC`, `delaySec`, `canRecover`, `lethalForEngineDeath`, `lethalForReset`, `acceptsReset`, `nextPendingAt`, `zoneOrder`, `zoneHolding`, `choose` | `Point`, `Choice`, `DebtAction`, `Points`, `Outcome`, `ResetState`, `Config`, `Release` |
| [revive](../src/core/death/revive.luau) | `revive`; returns `WINDOW_SEC`, `NEARBY_RANGE`, `REACH`, `HEALTH_FRACTION`, `sameParty`, `allyNearby`, `refusal`, `open`, `isOpen`, `remainingSec`, `health` | `Point`, `Ally`, `Refusal`, `Window`, `Claim`, `Config`, `Revive` |
| [debt](../src/core/death/debt.luau) | `debt`; returns `START_LEVEL`, `SLICE`, `amount`, `floor`, `settles` | `Config`, `Debt` |
| [places](../src/core/death/places.luau) | `places`; returns `CAMP_CHOICE`, `POST_CHOICE`, `zones`, `forZone`, `arrivalFor`, `wakeOffsetFor`, `wakePointFor`, `nameFor`, `postsFor`, `postFor`, `pick`, `nearestBeacon`, `offers`, `resolve` | `Offset`, `Point`, `Place`, `Post`, `Beacon`, `Offer`, `Refusal`, `Config`, `Places` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Record each defeat with `progression.recovery.die` and persist its anchor before offering release. Feed body and
actor observations to `release.nextPendingAt` to stamp the defeat moment, and gate a requested release on
`release.canRecover` with `release.delaySec(authored)`. Convert engine deaths and reset requests to exact lethal
damage with `lethalForEngineDeath` and `lethalForReset` so the authoritative actor dies once. On release, pass the
candidate points to `release.choose` and apply its outcome: place the character at `target`, restore
`revive.health(maxHp)` when `revive` is true, clear the echo when asked, and keep, restore or forgive the
experience debt. Compute the debt with `debt.amount` against your level curve, charge it with `debt.floor`, and
settle it when `debt.settles` reports the living character is back within reach of the echo.
For ally revive, offer a wait only when `revive.allyNearby` holds, store `revive.open(generation, now)`, and
check `revive.refusal` with `windowOpen = revive.isOpen(window, generation, now)` before reviving.
For recovery places, supply the placed point positions to `places.pick`, the faction and beacon holders to
`places.offers`, and resolve the player's choice with `places.resolve`. Text, prompts and telemetry stay in the
game.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/death/release.verify.luau --name "forgives the debt and clears the echo only when a bind point exists"
```

The [executable specification](../src/core/death/release.verify.luau) supplies complete configured inputs and
expected results. The gate runs it through Verify; a module load alone is not a test. The
[revive specification](../src/core/death/revive.verify.luau) covers refusal order and wait windows, the
[debt specification](../src/core/death/debt.verify.luau) covers level slices and settlement, and the
[places specification](../src/core/death/places.verify.luau) covers nearest places, forward posts and choice
resolution.

### Invariants

A defeated character stays down for at least the configured hold. Engine deaths and resets of a living actor
deal exactly its remaining health; a planned body refresh and a dead actor deal none. Revive refusals come in a
fixed order: self, not defeated, no window, reviver down, not allied, out of reach. Empty or non-string party
identities never match. A wait window belongs to one defeat generation and closes at its deadline. Debt never
takes a character below its level floor and is zero below the starting level. A forward post is offered only
beside the camp, and only while the faction holds the beacon nearest the fall (or any beacon from a keep). A
missing choice resolves to the camp. Malformed configuration refuses at construction.

## dialogue

Admit NPC conversations, hold one open conversation per actor and route each choice to the host.

Bind conversation admission, your reach test and your offer hook into a session coordinator, then open a conversation and route a decoded choice to its offer, as in [dialogue.luau](../examples/snippets/dialogue.luau):

```luau
local rules = Dialogue.conversation.rules({ services = { "vendor" }, maxChoiceIndex = 8 })
local sessions = Dialogue.session.new({ admit = rules.admit, reach = reach, prepare = prepare, changed = changed })
local opened = assert(sessions.open("player-1", authored, { x = 3, y = 0, z = 0 }))
local request = rules.request("npc-a", 2)
assert(request.kind == "choice" and sessions.matches("player-1", request.npcId))
local selected = sessions.select("player-1", request.index)
assert(selected.ok and selected.choice.offer == "open_vendor" and #opened.choices == 2)
```

### State shape

`ConversationConversation` is the published conversation: title, body, choices, speaker `npcId`, optional
`ConversationPage` rows, `ConversationRewards` with `ConversationRewardItem` rows, a trainer flag, a service
handoff and a turn-in choice. `ConversationPageKind` separates story pages from task pages.
`ConversationRequest` is a decoded client choice; `ConversationPoint` is a position for reach checks.
`ConversationConfig` names the admitted service handoffs and the page, reward item, choice index and speaker ID
limits; `ConversationRules` holds the configured `admit`, `choosable` and `request` operations.
`SessionConfig` binds admission, speaker reach, an optional `prepare` hook that appends host offers, and an
optional `changed` observer. `SessionSessions` is the coordinator. `SessionSelection` is either an accepted
`SessionChoice` (conversation, index, the offer at that index and the opening `SessionToken`) or a
`SessionRefusal`. `ChoiceSender` deduplicates client choice sends.

Types and configuration are exported from [src/core/dialogue/init.luau](../src/core/dialogue/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [conversation](../src/core/dialogue/conversation.luau) | `rules`, `within`; rules return `admit`, `choosable`, `request` | `PageKind`, `Page`, `RewardItem`, `Rewards`, `Conversation`, `Request`, `Point`, `Config`, `Rules` |
| [session](../src/core/dialogue/session.luau) | `new`; sessions return `open`, `refresh`, `close`, `current`, `speaker`, `token`, `offer`, `reachable`, `matches`, `select`, `sweep`, `active` | `Token`, `Refusal`, `Choice`, `Selection`, `Config`, `Sessions` |
| [choice](../src/core/dialogue/choice.luau) | `once`; senders return `send`, `refused` | `Sender` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply the speaker reach test, for example `Conversation.within` against a prompt position and radius.
Use `prepare` to append service and quest offers to the authored choices; the session returns the offer
attached to a selected index and the host performs it. Use `changed` to replicate the open conversation.
Call `sweep` on a heartbeat to close conversations whose speaker is out of reach, and `close` when the actor
leaves. Decode remote choices with `request`, check `matches` against the open speaker, then `select`.
Compare `token` before and after running an offer to learn whether the offer opened a new conversation.
On the client, wrap the choice remote with `Choice.once` and call `refused` when the server refuses.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/dialogue/session.verify.luau --name "refuses selections in order of reach, open conversation and choice bounds"
```

The [executable specification](../src/core/dialogue/session.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.
The [conversation specification](../src/core/dialogue/conversation.verify.luau) covers admission and request decoding;
the [choice specification](../src/core/dialogue/choice.verify.luau) covers client deduplication.

### Invariants

Admission never trusts the wire: malformed required fields refuse the conversation, malformed optional rows are
dropped, caps hold and counts round down. A service handoff outside the configured list refuses the conversation.
`select` refuses in a fixed order: `out_of_range` (which closes the session), `no_active_dialogue`, then
`invalid_choice_index`. `Refusal` has a fourth value, `npc_mismatch`, which only `matches(actor, npcId)` returns.
`matches` refuses `no_active_dialogue` first, then `npc_mismatch` when the open conversation belongs to another NPC.
A conversation without a bound speaker has no reach limit. Each opening issues a new token;
refresh keeps it. `changed` fires once per publish and once per close of an open session.

## effects

Advance timed effects, stacks, periodic deadlines and dispels.

Apply a timed effect, advance it, stack it to the authored cap and refresh its duration, as in [effects.luau](../examples/snippets/effects.luau):

```luau
local timed = Effects.timed
local bleed: Effects.TimedApplication = { durationSec = 6, stackLimit = 2, tickInSec = 2 }
local applied = timed.application(nil, bleed)
assert(applied.stacks == 1 and applied.remainingSec == 6 and applied.tickInSec == 2)
local ticking = timed.advance(applied, 2)
assert(ticking.remainingSec == 4 and ticking.tickInSec == 0)
local stacked = timed.application(timed.application(ticking, bleed), bleed)
assert(stacked.stacks == 2 and stacked.remainingSec == 6 and stacked.tickInSec == 2)
local extended = timed.refresh(ticking, 3, "extend")
assert(extended.remainingSec == 7 and extended.totalSec == 9)
local spent = timed.advance(extended, 10)
assert(spent.remainingSec == 0 and timed.expired(spent, 1e-6) and not timed.expired(extended, 1e-6))
```

### State shape

`Entry` holds source, stack count, duration/expiry and periodic timing. `Application` and `Refresh` describe requested updates.

Types and configuration are exported from [src/core/effects/init.luau](../src/core/effects/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [timed](../src/core/effects/timed.luau) | `advance`, `advanceTicks`, `advanceTimes`, `application`, `count`, `dispelFirst`, `expired`, `refresh`, `remainingFraction`, `remainingSec` | `Entry`, `Application`, `Refresh` |

`advanceTicks(effect, dt, intervalSec, epsilon?)` advances an effect as `advance` does.
It returns the new entry and the number of ticks that came due.
It rearms `tickInSec` to the time left until the next tick and carries any overshoot, so ticks stay on their schedule.
A long step counts every tick in it.
A tick that lands on the effect's last moment counts, and no tick counts after the effect ends.
An effect without `tickInSec` never ticks.
A timer that `advance` already brought to zero ticks on the next call, even when `dt` is zero.
Pass the `epsilon` you pass to `expired`, so rounding cannot drop the tick at the end of the effect.
Keep it far below the interval. It defaults to zero.
A negative `dt`, or one that is not a number, counts no tick.
`intervalSec` must be positive and finite; any other value is a programming error and raises.
Count periodic ticks and rearm the timer, as in [effects.luau](../examples/snippets/effects.luau):

```luau
local burn: Effects.TimedApplication = { durationSec = 6, tickInSec = 2 }
local burning, ticks = timed.advanceTicks(timed.application(nil, burn), 5, 2, 1e-6)
assert(ticks == 2 and burning.remainingSec == 1 and burning.tickInSec == 1)
local ended, last = timed.advanceTicks(burning, 5, 2, 1e-6)
assert(last == 1 and timed.expired(ended, 1e-6))
local after, none = timed.advanceTicks(ended, 5, 2, 1e-6)
assert(none == 0 and after.tickInSec == ended.tickInSec)
```

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply applications, time/delta, refresh policy and stack caps. The host installs returned timing and applies the counted ticks before it removes an expired effect.
`advance` and `advanceTimes` only count `tickInSec` down to zero; a host that uses them applies and rearms the tick itself.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/effects/timed.verify.luau --name "applications increment to the authored cap and reset duration and tick phase"
```

The [executable specification](../src/core/effects/timed.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: applications increment to the authored cap and reset duration and tick phase.

### Invariants

Stack caps hold. Refresh resets the selected duration/tick phase. Expired effects do not continue ticking; dispel selection is deterministic.

## events

Resolve configured event schedules and track participation through reward-ticket recovery.

Configure the schedule over your catalog and reward keys, then resolve the active events and their merged effect for a moment in time, as in [events.luau](../examples/snippets/events.luau):

```luau
local schedule = Events.schedule.schedule({
	catalog = catalog,
	schemaVersion = 1,
	maxRewardMultiplier = 3,
	multiplierKeys = { "xpMultiplier" },
	bonusKeys = { "tokens" },
	contentKeys = { "questIds" },
	killSwitch = "events",
	enabledFlag = "enabled",
})
assert((schedule.validateCatalog(nil)))
local active = schedule.resolve(nil, { nowUnix = 160 })
assert(#active.events == 2 and active.events[1].id == "muster")
assert(active.effect.rewards.xpMultiplier == 3 and active.effect.rewards.tokens == 3)
assert(table.concat(active.effect.contentScale.questIds, ",") == "quest-b,quest-c,quest-a")
```

### State shape

`Catalog` contains configured events; schedule `Context` projects active effects; watch `State` tracks phase, work, participants and tickets.

Types and configuration are exported from [src/core/events/init.luau](../src/core/events/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [catalog](../src/core/events/catalog.luau) | `catalog`, `finite`; `catalog(config)` returns `projectEvent`, `validateCatalog` and the constant `SCHEMA_VERSION` | `Flag`, `Rollout`, `Schedule`, `Event`, `Catalog`, `Config` |
| [schedule](../src/core/events/schedule.luau) | `schedule`; `schedule(config)` returns `resolve`, `stableBucket`, `validateCatalog` and the constants `MAX_REWARD_MULTIPLIER` and `SCHEMA_VERSION` | `Event`, `Catalog`, `Context`, `Effect`, `Resolution`, `Config` |
| [watch](../src/core/events/watch.luau) | `watch`; `watch(config)` returns `claim`, `emptyState`, `join`, `leave`, `projectEvent`, `protect`, `protectionBindingsValid`, `sync`, `work` | `Phase`, `WorkPoint`, `Event`, `State`, `Result`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply calendars, rollout/admission rules, realm/work/protection definitions, clocks and rewards. Persist grants and acknowledgments in the game.
Schedule windows compare `nowUnix`, and a stored watch `State` keeps its deadlines.
Both need wall time comparable across servers and restarts; see [shared time](#shared-time).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/events/catalog.verify.luau --name "validates supplied schema and content hooks"
```

The [executable specification](../src/core/events/catalog.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: validates supplied schema and content hooks.

### Invariants

Resolution preserves priority and unique hooks. Returned content lists are detached. Reward tickets retain identity across recovery.
The `catalog`, `schedule` and `watch` module tables and every `catalog(config)`, `schedule(config)` and `watch(config)` result are frozen; the configuration and its catalog are not.

## identity

Coordinate rosters, names, account snapshots, creation, deletion and fenced leases.

[Character leases and retirement](api.md#character-leases) covers the character store, arrival receipts,
retirement planner and a standalone fake-host example. The [adoption guide](adoption.md) identifies
the displaced game implementations and their remaining policy/host bindings.
Account and character leases share the [kernel lease rules](api.md#kernel-lease); their stored schemas
and domain fences remain in their record codecs.

Acquire one fenced account lease, refuse a second session before expiry, then renew and release it with the exact revision and fence, as in [identity.luau](../examples/snippets/identity.luau):

```luau
local Lease = Identity.account_lease
local empty = assert(Lease.empty(101))
local held, status = Lease.acquire(empty, 101, "session-a", "acquisition-a", 100, 180)
assert(held ~= nil and status == "acquired" and held.fence == 1 and held.expiresAtUnix == 280)
local _, contested = Lease.acquire(held, 101, "session-b", "acquisition-b", 279, 180)
assert(contested == "held")
local renewed, renewal = Lease.renew(held, 101, "session-a", "acquisition-a", held.revision, held.fence, 120, 180)
assert(renewed ~= nil and renewal == "renewed" and renewed.fence == 1 and renewed.expiresAtUnix == 300)
local released, release = Lease.release(renewed, 101, "session-a", "acquisition-a", renewed.revision, renewed.fence)
assert(released ~= nil and release == "released" and released.sessionId == false)
```

### State shape

`Roster` holds stable character identities. Account snapshots hold profiles and receipts. Creation/deletion `State` records phase, revision and fence; leases record owner and expiry.

Types and configuration are exported from [src/core/identity/init.luau](../src/core/identity/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [account-lease](../src/core/identity/account-lease.luau) | `MAX_FENCE`, `MAX_ID_BYTES`, `MAX_REVISION`, `MAX_SAFE_INTEGER`, `SCHEMA_VERSION`, `acquire`, `cleared`, `copy`, `empty`, `equal`, `held`, `release`, `renew`, `validate` | `Lease` |
| [account](../src/core/identity/account.luau) | `characterCard`, `clearDeletionTerminal`, `clearTerminal`, `copy`, `create`, `empty`, `equal`, `equalStored`, `markCharacterDeparted`, `markCharacterLevel`, `markCharacterPlayed`, `receiptFor`, `removeCharacter`, `transition`, `transitionDeletion`, `validate`, `validateStored` | `DeletionState`, `Base`, `CreationReceipt`, `Account`, `Extension` |
| [character-lease](../src/core/identity/character-lease.luau) | `create`, `copy`, `equal`, `witness`, `claim`, `retire`, `restore`, `arrive`, receipt readers | `Config`, `API`, `Record`, `Retirement`, `Arrival`, `Witness`, `Claim` |
| [character-lease-store](../src/core/identity/character-lease-store.luau) | `create`, `acquire`, `renew`, `release`, `retire`, `restore`, `arrive` | `Config`, `API`, `Store`, `StoreOutcome`, `Outcome`, `Accepted`, `Refused` |
| [creation-record](../src/core/identity/creation-record.luau) | `MAX_ID_BYTES`, `MAX_ROSTER_ID_BYTES`, `copy`, `copyReceipt`, `create`, `fromTransaction`, `matchesTransaction`, `receiptFromTransaction`, `receiptMatchesSeed`, `seedMatchesReceipt`, `validate`, `validateReceipt`, `validateStored` | `Seed`, `Receipt` |
| [creation](../src/core/identity/creation.luau) | `copy`, `create`, `fingerprint`, `observeLeaseRelease`, `observeName`, `observeProfile`, `observeRollback`, `observeRoster`, `plan`, `prepare`, `requestRollback`, `takeover`, `validate`, `validateStored` | `Completion`, `Receipt`, `Phase`, `State`, `Prepared`, `Rejected`, `Accepted`, `Result`, `Plan` |
| [deletion](../src/core/identity/deletion.luau) | `copy`, `create`, `fingerprint`, `observeLeaseRelease`, `observeNameRelease`, `observeRollback`, `observeRoster`, `plan`, `prepare`, `requestRollback`, `takeover`, `validate` | `Phase`, `State`, `Prepared`, `Rejected`, `Accepted`, `Result`, `Plan` |
| [name-claims](../src/core/identity/name-claims.luau) | `availability`, `claim`, `create`, `release`, `validate` | `Claim`, `ClaimStatus`, `ReleaseStatus`, `Availability` |
| [name-record](../src/core/identity/name-record.luau) | `availability`, `claim`, `copy`, `create`, `empty`, `equal`, `release`, `validate` | `Record`, `Claim` |
| [policy](../src/core/identity/policy.luau) |  | `Policy` |
| [retirement](../src/core/identity/retirement.luau) | `create`, `view`, `decide` | `Config`, `API`, `View`, `Decision`, `Deletion`, `Retirement` |
| [roster](../src/core/identity/roster.luau) | `add`, `create`, `markDeparted`, `markLevel`, `markPlayed`, `realmCards`, `remove`, `removeStored`, `validate`, `validateStored` | `CharacterIdentity`, `Roster` |
| [roster-selection](../src/core/identity/roster-selection.luau) | `create`, `initial`, `load`, `select`, `revalidateSelected`, `opening`, `owned` | `AccountKernel`, `Kernel`, `API`, `State`, `Ready`, `Chosen`, `Refused`, `Projection`, `Intent`, `Opening`, `Selected`, `StarterProfile`, `CharacterIdentity` |
| [routing](../src/core/identity/routing.luau) | `create`, `projectPolicy`, `decide`, `refuse`, `accept`, `boundPlaceIds` | `Config`, `API`, `Policy`, `Binding`, `PlaceBinding`, `Budget`, `Handoff`, `DestinationProjection`, `RefusalRow`, `Session`, `Character`, `Request`, `Route`, `Refusal`, `Decision`, `Arrival` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply `policy.Policy`, pure extension projectors and identity/key/destination validation. Apply transaction plans through ordered durable operations and return actual readbacks.
Lease and receipt times such as `expiresAtUnix` are stored and compared across servers, so pass [shared time](#shared-time).

`creation-record` bounds `operationId` at `MAX_ID_BYTES`, which is 128.
It bounds `characterId`, `realmId`, `peopleId`, `classId` and `appearancePresetId` at `MAX_ROSTER_ID_BYTES`, which is 64 and equals the roster's own limit.
A receipt's `characterId` has the same 64-byte bound, so every valid receipt names a character that a seed can carry.

`creation-record.matchesTransaction(seed, candidate, stored)` is true only when `candidate` is a valid creation transaction without a metatable and its ten identity fields equal the seed's.
The transaction may be in any phase. Its revision and fences are not compared.
With `stored` true, both the seed and the transaction are validated as stored records, so retired realms and peoples are allowed.

`name-record.claim` and `name-record.release` return the new record and a status.
The statuses `owned`, `taken`, `exhausted`, `absent` and `mismatch` mean nothing changed.
On those statuses the first result is the caller's own table when this rule set issued it through `validate`, `copy`, `empty`, `claim` or `release`.
For any other input it is a detached frozen copy. A value read straight from a store is never returned itself.
Compare the status to detect a change. Compare tables only for records the rule set issued.

`roster-selection.create(policy, accounts)` is the default `selection` port of the
[roster lobby](#roblox-roster-lobby). `load` projects a settled account into frozen card lists for every realm in
`policy.realms`. `select` admits only a frozen pick of a currently owned character at the projected revision
(refusing `revision_stale`, `intent_stale`, `character_unowned`, `aggregate_unsettled` and malformed or
expanded intents). `revalidateSelected` confirms a frozen starter profile still matches the pick before
departure. `opening` chooses the most recently played character or the create affordance, and `owned`
answers ownership for a settled account. It reads back only exact frozen states it could have produced.

[Route admission](api.md#route-admission) covers configured destination bindings, request/held-session
fencing, attempt/deadline budgets and arrival source checks. It has no native service dependency.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/identity/account-lease.verify.luau --name "acquires one fenced account lease and permits exact-expiry takeover"
```

The [executable specification](../src/core/identity/account-lease.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: acquires one fenced account lease and permits exact-expiry takeover.

### Invariants

Foreign names survive stale release. Fences reject old owners. Missing or conflicting readbacks do not advance a transaction. Extensions survive detached transitions.

## inventory

Manage stack capacity, equipment exchanges and wear, plus replay-safe cargo custody, drops, recovery and delivery.

Configure stack, capacity and permanent-item policy. Check the room in the stack and the fit before adding, as in [inventory.luau](../examples/snippets/inventory.luau):

```luau
local stacks = Inventory.stacks.stacks({
	maxStack = 20,
	baseCapacity = 2,
	permanentItems = { keepsake = true },
	bagBonus = { satchel = 1 },
})
local bag = { keepsake = 1, copper_ore = 18 }
local offered = 5
local room = stacks.MAX_STACK - (bag.copper_ore or 0)
local taken = math.min(offered, room)
local filled = stacks.addToBag(bag, "copper_ore", taken)
assert(stacks.fits(bag, filled, stacks.capacity()))
assert(taken == 2 and offered - taken == 3 and filled.copper_ore == 20 and bag.copper_ore == 18)
assert(stacks.addToBag(bag, "copper_ore", offered).copper_ore == 20)
```

`addToBag` clamps: it never raises a stack above `maxStack`, and it does not report what it left out.
The last line shows it. Offered 5 with room for 2, it returns a stack of 20 and the other 3 are gone.
So compare the count with the room first, add only what fits, and keep or refuse the rest in the game.
`addToBag` does not check bag capacity either. Call `fits(before, after, capacity(bagItem))` before installing its result.
`fits` is true when the new bag is within the limit or uses no more entries than the old one. Permanent items use no entry.
`addToBag` returns an unchanged copy for a count that is not a whole number of at least 1, and raises for a permanent item.
`removeFromBag` returns the same bag and false when the item is permanent, the count is invalid or the bag holds too few.
Every plan leaves its input bag intact.

### State shape

`Inventory` maps item IDs to counts; `Holdings` adds equipment/bank views. Cargo `State` contains claims, drops, extraction and delivery history.
Equipment `Wear` tracks accumulated use per equipped slot and per-copy wear lists in bag and bank.
Equipment plans return new inventory/slot maps, displacement and refusal information without installing state.

Types and configuration are exported from [src/core/inventory/init.luau](../src/core/inventory/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [cargo](../src/core/inventory/cargo.luau) | `create`; `create` returns `carriedOf`, `census`, `emptyState`, `openDrops`, `projectState`, `retireTransient`, `step` | `Status`, `Cause`, `Claim`, `Drop`, `Total`, `Extraction`, `State`, `Intent`, `CommandKind`, `Command`, `Result`, `CensusRow`, `Config` |
| [equipment](../src/core/inventory/equipment.luau) | `equipment` configures wear normalization/copy transfers, breakage, repair quotes/plans and equip/unequip exchanges | `Requirements`, `ItemDef`, `ItemLookup`, `Equipment`, `Inventory`, `Wear`, `Decision`, `InventoryPort`, `Config`, `Plan`, `API` |
| [stacks](../src/core/inventory/stacks.luau) | `stacks`; `stacks(config)` returns `addToBag`, `capacity`, `copyBag`, `entries`, `fits`, `hasItem`, `isValidCount`, `normalizeBindings`, `permanent`, `removeFromBag`, `unboundCount` and the constants `BASE_CAPACITY` and `MAX_STACK` | `Inventory`, `Holdings`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply stack/capacity/permanent-item policy and cargo identity, quantity, timestamp and ledger bounds. The game persists inventory and settles emitted credit.
Cargo drop times and expiries are stored, so supply wall time comparable across servers and restarts; see [shared time](#shared-time).
Equipment additionally needs stack operations/limits and eligibility/slot policy. Supply item lookup with
durability bounds, contact/damage wear and repair cost. `repairWear` checks the current quote and funds,
then returns new wear and the exact debit; the game owns profile currency fields and atomic installation.
Keep item catalogs, class/proficiency rules, currency display, balance, bindings and native rig application local.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/inventory/cargo.verify.luau --name "hands off a dropped claim once and deposits it with replay-safe credit"
```

The [executable specification](../src/core/inventory/cargo.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: hands off a dropped claim once and deposits it with replay-safe credit.

Run the [equipment fixture](../src/core/inventory/equipment.verify.luau) with:

```sh
lute run tools/gate.luau --file src/core/inventory/equipment.verify.luau
```

It uses a three-unit stack bound, small bag capacity and neutral eligibility policy to exercise exchanges,
per-copy custody, breakage, current repair quotes, insufficient funds and malformed wear.

### Invariants

A stack never passes `maxStack`; `addToBag` clamps to it. Capacity holds only when the caller checks `fits`.
Bound/worn/permanent rules are explicit. A claim has one custodian and cannot be deposited twice.
The `stacks` module table and every `stacks(config)` result are frozen; the configuration is not.
The [cargo regression suite](../src/core/inventory/cargo.verify.luau) covers malformed commands,
caller clocks that run backwards, conflicting identities, terminal carry replays, exact-deadline recovery and loss,
and conservation across death, disconnect, teleport and extraction. Delivery receipts retain their
original settlement time and deterministic per-material credit identities when replayed. Saved records
with torn claim/drop membership, missing deliveries, inconsistent totals or contradictory recovery fail
closed; valid projections are detached and immutable. Settled transient losses can be retired.
Wear follows a particular copy through equipment, bag and bank operations. Plans preserve their input maps.
Broken items contribute no active equipment. A changed quote or insufficient funds cannot produce a repair.

## loot

Draw configured loot and settle party need/greed/pass choices.

Roll a deterministic drop with its receipt, open a party decision on it and settle the declared choices at the deadline, as in [loot.luau](../examples/snippets/loot.luau):

```luau
local roll = Loot.roll.roll({ receiptPrefix = "loot", receiptSeparator = ":" })
local drop = assert(roll.dropFor(tables, "mob-a", "player-1", 7))
local receipt = roll.receiptFor(drop, "mob-a", "player-1", 7)
local decisions = Loot.decision.decision({ windowSeconds = 30 })
local opened = assert(decisions.open(receipt, drop.itemId, seats, 100, 0))
local needed = assert(decisions.declare(opened, "player-1", "need", 101))
local _, refusal = decisions.declare(needed, "player-2", "need", 102)
assert(refusal == "need_not_legal")
local settled = assert(decisions.settle(needed, opened.deadline))
local result = assert(settled.result)
assert(result.winner == "player-1" and result.by == "need")
```

### State shape

Roll tables produce `Drop` values with receipt identity. A party `Decision` holds seats, choices, fixed deadline and saved `Result`.

Types and configuration are exported from [src/core/loot/init.luau](../src/core/loot/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [decision](../src/core/loot/decision.luau) | `decision`; `decision(config)` returns `declare`, `due`, `open`, `settle` | `Choice`, `Seat`, `Result`, `Decision`, `Refusal`, `Config` |
| [roll](../src/core/loot/roll.luau) | `roll`; `roll(config)` returns `dropFor`, `dropsFor`, `receiptFor`, `tableForMob`, `validRoll` | `Roll`, `Table`, `Drop`, `Config` |

`roll(config)` takes `receiptPrefix` and an optional `receiptSeparator`.
A receipt ID is the prefix, the separator, an `epoch:<n>:` marker when an epoch is given, then `tableId:mobId:actorId:tick`.
It ends with `:p<n>` for each pick after the first.
The separator defaults to the empty string, so IDs made by earlier releases do not change.
Without a separator, end the prefix with your own delimiter.
Choose a one-character separator that no prefix contains, such as `:`, so two prefixes cannot produce the same ID.
`roll(config)` raises when the prefix followed by the separator contains `epoch:`.
Such an ID could be read as carrying an epoch.
The prefix and the separator are read once, at configuration.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply authored tables, the receipt prefix and separator, the decision window, the party cursor and party eligibility. The host selects recipients and persists grants.
Neither component takes a random sample. A drop is a hash of the table, mob, actor and tick. A contested roll is a hash of the decision ID and the user ID.
A stored decision keeps its deadline, so its `now` must be wall time comparable across servers and restarts; see [shared time](#shared-time).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/loot/decision.verify.luau --name "closes thirty seconds after it opens"
```

The [executable specification](../src/core/loot/decision.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: closes thirty seconds after it opens.

### Invariants

Choice deadlines are fixed. Each seat chooses once under the configured decision rules. The saved result is reused; all-pass fallback advances the configured party cursor.

## mail

Manage attachment custody, claims, returns and uncertain-write recovery.

Build the mailbox over your profile conversion, escrow the sender's attachments and advance the envelope until the recipient is credited, as in [mail.luau](../examples/snippets/mail.luau):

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

### State shape

`Envelope` contains phase, sender/recipient, attachments and receipts. `Pointer` indexes mailbox entries; `Account` holds coin and inventory.

Types and configuration are exported from [src/core/mail/init.luau](../src/core/mail/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [mailbox](../src/core/mail/mailbox.luau) | `mailbox`; `mailbox(config)` returns `advance`, `attachments`, `credit`, `debit`, `id`, `pointers`, `prepare`, `read`, `sameRequest`, `valid` | `Inventory`, `Account`, `Stack`, `Attachments`, `Phase`, `Envelope`, `Pointer`, `Config`, `Mailbox` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply profile/account conversion, bag capacity, item admission, limits, time and identity. Persist mailbox transitions and account effects atomically.
An envelope stores `createdAt`, `expiresAt` and `returnedAt` as whole numbers.
Supply wall time comparable across servers and restarts; see [shared time](#shared-time).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/mail/mailbox.verify.luau --name "reads detached envelopes and refuses malformed or executable stored values"
```

The [executable specification](../src/core/mail/mailbox.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: reads detached envelopes and refuses malformed or executable stored values.

### Invariants

Malformed/executable records refuse. Accepted reads are detached. Attachments cannot be claimed twice or duplicated by return/recovery.
The `mailbox` module table and every `mailbox(config)` result are frozen; the configuration is not.

## match

Admit and commit turns in a saved match: idempotent request receipts, revision and seat checks, clock skew, and per-kind turn deadlines. Keep each player's list of saved matches within limits. Rate the two players when a match ends. Bridge one kernel store port to the stores that the leaderboard, pairing and invitations take.

Configure turn rules, admit the seat to move, commit its turn and replay the retried request as applied, as in [match.luau](../examples/snippets/match.luau):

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

### State shape

`Record<S>` holds the players, the match kind, a revision, creation and update times, an optional deadline, the game's own state `S` and a receipt per request. `Request` names a request id, the revision it was made against and a fingerprint of its intent.

`Inbox<Row, Entry>` is one player's list: match ids in arrival order, the game's summary `Row` for each projected match, and a pending `Entry` for each match whose write is not yet projected. The game keeps its own row and entry shapes and reads them through `InboxConfig` accessors, so a stored list keeps its format.

For ranked search, supply validated entries, a pure `ticket` projection and a symmetric `samePool` predicate. Use one time unit throughout. Tickets are active from creation up to, but excluding, expiry. Distinct players with different ticket ids can meet within the longer waiter's rating window. It starts at `initialWindow`, grows by `step` every `interval` and becomes unlimited at `unrestrictedAfter`. Use nonnegative whole limits and a positive interval and page size.

Pass a dense page of at most `maximumCandidates` entries and a set of excluded player ids to `choose`. It returns the original eligible entry with the nearest rating, then earliest creation, lowest player id and smallest ticket id, or nil. The host owns paging, cancellation and atomic claims. Recheck both tickets before committing a pair.

For period leaderboards, choose a positive integer period and a nonnegative anchor in one time unit. For Monday weeks in Unix milliseconds use 604800000 and 345600000. Pick a point cap that keeps the largest packed score at or below the largest exact integer. More points rank first, then earlier achievement within the period, then lower player id. `page` filters to the optional friends set plus the viewer before assigning ranks. `pinned` returns the viewer only when ranked outside this page.

Validate contributions on the server and use one ledger per scope, period and player. `post` counts positive eligible human ranked scores against another player. It deduplicates match id and move, credits only one match per opponent and never backdates a combined score. Use colon-free match ids. `writer` takes a decoder (nil means empty), a ledger key function and an ordered store selector. The ordered store uses decimal player ids. Supply actual committed snapshots from retryable updates. On unconfirmed writes retry the same contribution. `repair` rebuilds a monotone projection from a confirmed ledger.

`batch` consumes ordered, validated two-player history after the minimum scoring turns per seat. Pass a match-specific progress key. The emitter takes revision, seat, positive points and recorded time and must confirm both ledger and projection. Undated scores are skipped. Repeat pending batches with the same history or a newer authoritative revision. The host checks freshness before posting.

Feed descending packed rows to `append` with a single period and scope per index. `prefix` withholds the last tie group until a lower score arrives or the stream completes. Discard the index after a failed page advance or malformed input. The host owns pagination, caches, identity lookup and the authority to read friends.

For invitations, bind your mode, language and viewer-specific game types to `invitations.new`. Validate the actor, request id, display name, cursor and terms before calling. The server alone chooses whether `send` can start immediately. Ordinary offers and rematches need recipient consent. Resolve `source` from a finished match the actor participated in. It supplies the opponent and terms. Another request for that source reuses the active offer or accepted game within retention.

Keep recipient mailboxes and sender outboxes in separate namespaces. Decode version 1 records, check the owner and entry keys, enforce bounds and supply empty records for absent keys. `read` returns a snapshot and a code. `change` applies its callback to a fresh private copy on each atomic retry. A returned refusal string discards that attempt. Return the committed snapshot and code on success, or nil and a failure code on refusal or uncertainty. `port.invitations` over `port.fromKernel` meets this contract with your decoder. A missing sender confirmation stops delivery. Sent history reads at most one page of references, newest first with ascending ids for ties. A reference without a matching delivery has no invitation. Only an explicit retry attempts delivery.

Use one time unit for lifetime, retention and the authoritative clock. Bind `identity` to a fresh match id and private seed. Both players’ blocks prevent new contact. Recipient opt-out stops new delivery. Accepted consent can recover after expiry or a later block. Make `create` idempotent by match id. Return `saved` for durable success, `pending` for uncertainty, and `closed` only on permanent refusal with no game created. `open` must check membership and return only that actor’s view. Keep private entries on the server. The public projection omits seed and readiness.

For durable pairing, call `pairing.new` with two separately namespaced atomic stores and an authoritative clock. Validate actors, ids, seed, dense two-id lists and entries before calling. Project each entry to search facts. Equality must cover every immutable field. Decode version 1 records at the store boundary. A reserved or matched ticket carries its pair id, other states have none. A pair holds two distinct ticket ids in ascending player order. A wrong identity is a corrupt host record and raises an error.

A store returns success and the actual committed row, or nil for absence. An update may retry its pure transform. Nil from the transform cancels a write. Report uncertain writes as unsuccessful. `port.pairing` over `port.fromKernel` meets this contract. Reuse the same ticket ids, pair id and seed on retry. Never reuse an id for a different transaction. Ticket replies are private to the authenticated owner. Cancellation wins only while open.

`claim` reserves both tickets, optionally reserves an opponent guard and checks eligibility again before commit. Keep `compatible` pure and time-aware. Only `eligible` may consult external policy outside transforms. A definitive guard denial aborts the pair, while transient errors leave it repairable. Guard methods and `create` must be idempotent by pair id. Report success only after all creation effects, including indexes, are durable. On an interrupted claim, retry it or call `repair` by pair id. Committed consent survives expiry. Aborts release only their own reservations. Completion requires both matched tickets and a complete pair readback.

`Standing` is one player's rating with games, wins, losses and draws. `rules` takes the initial rating, a floor, `maximumGames`, the largest factor and a factor chosen from each standing. `maximumGames` is required: a whole number of at least 1. `read` returns nil for a standing with more games, and `pair` raises for a standing that has reached it. `pair` returns equal and opposite changes for a win, a loss or a draw (`winner` nil), never below the floor. `read` returns nil for a stored standing that its counts cannot reach.

Types and configuration are exported from [src/core/match/init.luau](../src/core/match/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [turns](../src/core/match/turns.luau) | `rules`, `seat`; the rules return `deadline`, `new`, `admit`, `commit`, `expire` | `Config`, `Record`, `Receipt`, `Request`, `Refusal`, `Admission` |
| [lobby](../src/core/match/lobby.luau) | `rules`; the rules return the operations listed under [casual lobby](#casual-lobby) | `Config`, `Check`, `Launch`, `State`, `Outcome`, `Step`, `Refusal`, `API` |
| [inbox](../src/core/match/inbox.luau) | `rules`; the rules return `reserve`, `project`, `ordered` | `Config`, `Inbox`, `Refusal` |
| [invitations](../src/core/match/invitations.luau) | `new`, `sameTerms`, `public`. The service supports `send`, `rematch`, `list`, `sent`, `respond`, `cancel`, `allow`, `block` and `contact` | `Config<M,L,G>`, `API<M,L,G>`, `Mailbox<M,L>`, `Outbox<M,L>`, `Store<T>`, `Reply<M,L,G>` |
| [leaderboard](../src/core/match/leaderboard.luau) | `rules`, `empty`, `index`, `pinned`, `batch`. The rules supply period arithmetic, posting, projection, incremental ranking and paging. | `Config`, `Ledger`, `Contribution`, `Projection<S>`, `Batch`, `Index`, `Page` |
| [pairing](../src/core/match/pairing.luau) | `new` returns `enqueue`, `get`, `cancel`, `claim` and `repair` | `Config<E>`, `API<E>`, `Ticket<E>`, `Pair<E>`, `Store<T>`, `Guard<E>`, `Effect`, `Reply<E>` |
| [search](../src/core/match/search.luau) | `rules` returns `active`, `window`, `compatible` and `choose` | `Config<Entry>`, `Ticket` |
| [rating](../src/core/match/rating.luau) | `rules`, `expected`; the rules return `empty`, `read`, `pair`, `expected` | `Config`, `Standing`, `Change` |
| [port](../src/core/match/port.luau) | `fromKernel`, `toKernel`, `pairing`, `invitations` | `Store`, `API` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

The game supplies its rules, the seat whose turn it is, an intent fingerprint and the timeout outcome. Persist each committed record with a compare-and-swap on its revision through the [kernel store](#kernel-store), and read it back before reporting success.
Records, tickets, invitations and leaderboard contributions store their times and deadlines. Supply wall time comparable across servers and restarts; see [shared time](#shared-time).

For the inbox, reserve the match in every player's list before writing it, write it, then project its summary with the request's token. A crash between the steps leaves a pending entry that the next read confirms or clears. `reserve` changes the list in place and returns a refusal (`PEER_LIMIT`, `ACTIVE_LIMIT` or `FULL`) or the id it evicted, so the game can drop data it keeps for that match.

### Store ports

`port` bridges the [kernel store](#kernel-store) port to the stores the match components take, so one storage backend serves them all.
Build the kernel port with the [native binding](#roblox-persistence-store) over a budgeted store host, then build one match store per namespace.

`port.fromKernel(port, keyFor?)` returns a `Store` with `get(id)` and `update(id, transform)`.
This is the store `leaderboard` takes for its ledger, its ordered projection and its batch progress.
`keyFor` maps an id to its storage key. Without it the id is the key. Give each store its own prefix.

- `get` returns true and the stored value, true and nil for absence, or false when the read failed.
- `update` returns true and the committed readback. It returns false when the write failed or its reply was lost.
- Treat false as uncertain: the write may have been committed. Retry the same operation or repair.
- A transform that returns nil cancels the write. `update` then returns true and the row the transform saw, or nil for absence.
- `update` reports unchanged only when the port refuses with `callback_cancelled` and the final attempt of the transform returned nil. Any other refusal is false.

`port.pairing(store, decode)` returns typed rows for the `tickets` and `pairs` stores of `pairing.new`.
`decode(stored)` returns the row for a stored value, or nil when the value is invalid.
A stored value that `decode` refuses reads as false. It is never passed to a transform and never overwritten.
A committed readback that `decode` refuses is false too.

`port.invitations(store, open)` returns the `mail` or `sent` store of `invitations.new`. The id is the owner's id as decimal text.
`open(owner, stored)` returns a fresh record for the stored value, an empty record for nil, or nil when the value is invalid.
`read` returns the record and `READY`.
`change` runs its callback on a fresh record in each attempt and returns the committed record and `SAVED`.
A refusal string from the callback cancels the write and comes back as the code.
A failed read or write, or a value `open` refuses, returns nil and `PERSISTENCE`.

`port.toKernel(store)` returns a frozen kernel port over a `Store`, for code that takes the kernel port.
It refuses with `read_failed`, `store_failure` or `callback_cancelled`.

The stores from `fromKernel`, `pairing` and `invitations` are plain frozen tables, as the components' `Store` types require.
`inbox`, `turns`, `lobby`, `search` and `rating` are pure rules and take no store.

Bridge a kernel port, write through it, read a cancelled transform as unchanged and turn the store back into a kernel port, as in [match-port.luau](../examples/snippets/match-port.luau):

```luau
local progress = Match.port.fromKernel(port, function(id: string): string
	return "progress:" .. id
end)
local saved, cursor = progress.update("match-1", function(current: unknown): unknown
	return math.max(if type(current) == "number" then current else 0, 4)
end)
assert(saved and cursor == 4)
local kept, unchanged = progress.update("match-1", function(_current: unknown): unknown
	return nil
end)
assert(kept and unchanged == 4)
local found, missing = progress.get("match-2")
assert(found and missing == nil)
local kernel = Match.port.toKernel(progress)
assert(Result.unwrap(kernel.read("match-1")) == 4)
```

Run `lute run tools/gate.luau --file src/core/match/port.verify.luau`.
The [executable specification](../src/core/match/port.verify.luau) round trips both directions over the fixture port and the store host's kernel binding.
It also runs the leaderboard writer and batch, pairing and invitations over one kernel port through the adapter, with dropped, lost and unreadable writes.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/match/turns.verify.luau --name "replays a retried request as applied and refuses a reused request id"
```

The [executable specification](../src/core/match/turns.verify.luau) supplies complete configured inputs and expected results.

This example exercises: replays a retried request as applied and refuses a reused request id.

### Invariants

A request id applies at most once; a retry with the same actor and fingerprint reports applied, and any other reuse refuses. A commit advances the revision by one and never moves time backwards. Only an overdue match with a seat to move expires, and the game decides its outcome.

An inbox counts open matches and unprojected pending entries against its limits, and evicts only the oldest finished match that is neither pending nor pinned. A projection never replaces a newer row, and clears a pending entry only for its own token.

### Casual lobby

A lobby gathers players before an unrated match. Members join up to a capacity and mark themselves ready. The host opens a ready check with a deadline. The check launches a frozen roster once every member accepts, or ends by naming who declined or who did not answer.

`State` holds the member ids in join order, a ready flag per member, the host, the open `Check` if any, the `Launch` that has not been cleared, a check `sequence` and a revision. `Check` holds its id, its deadline and the set of members who accepted. The lobby assigns check ids: the first check is 1 and each later check is one higher. `sequence` is the id of the last check opened, or 0 before the first. `Launch` holds the check id, the launch time, the roster in join order and the teams when configured. Every state, step, outcome and launch the rules return is frozen, with its lists. The exported types mark those fields `read`.

`rules(config)` takes `capacity`, `minimum`, `checkSeconds`, `maximumIdLength` and optional `teams`. `minimum` is at most `capacity`, and `teams` is at most `minimum`. Member ids are non-empty strings up to `maximumIdLength`. Use one time unit for `checkSeconds` and every `now`.

| Component | Operations | Exported types |
| --- | --- | --- |
| [lobby](../src/core/match/lobby.luau) | `rules`; the rules return `empty`, `join`, `leave`, `setReady`, `begin`, `respond`, `settle`, `clearLaunch`, `copy` | `Config`, `State`, `Check`, `Launch`, `Outcome`, `Step`, `Refusal`, `API` |

- `join(state, memberId)` appends a member who is not ready. It refuses with `MEMBER_INVALID`, `ALREADY_MEMBER`, `CHECK_OPEN` or `FULL`.
- `leave(state, memberId)` removes a member, passes the host to the next member in join order and cancels an open check. It leaves the other ready flags and an uncleared launch as they were. It refuses with `NOT_MEMBER`.
- `setReady(state, memberId, ready)` sets one flag. An unchanged flag returns the same state. Clearing the flag during an open check withdraws that member's accept, so the check waits for them again. Setting the flag does not accept a check. It refuses with `NOT_MEMBER`.
- `begin(state, memberId, now)` opens a check that closes at `now + checkSeconds` and gives it the next check id. Read the id from `check.id` on the returned state. The host counts as accepted and ready. It refuses with `NOT_MEMBER`, `NOT_HOST`, `CHECK_OPEN`, `LAUNCH_PENDING` or `BELOW_MINIMUM`.
- `respond(state, memberId, checkId, accept, now)` returns a `Step` with the next state and an `Outcome`. An accept marks the member ready, and the last accept launches. A decline cancels the check, clears the decliner's ready flag and reports `declined` with their id. Until the launch is cleared, an answer from a roster member that names the launched check returns the same launch. It refuses with `NOT_MEMBER`, `CHECK_STALE` or `CHECK_EXPIRED`.
- `settle(state, now)` never refuses. It reports `idle`, `waiting` with the deadline and the members still pending, `launched` with the launch, or `expired` with the members who did not answer. An expiry closes the check and clears those members' ready flags. It reports `launched` on every call until `clearLaunch` removes that launch.
- `clearLaunch(state, checkId)` acknowledges a launch. It removes the launch with that check id and leaves the members and their ready flags as they were. It refuses with `CHECK_STALE` when the state holds no launch with that id, so a second call for the same id refuses.
- `copy(raw)` decodes stored or remote state into fresh frozen tables. When a field breaks the rules above it returns nil and `STATE_INVALID`, `MEMBERS_INVALID`, `CHECK_INVALID` or `LAUNCH_INVALID`. A state that holds both an open check and a launch is `STATE_INVALID`. An open check whose id is not `sequence`, or that counts a member who is not ready as accepted, is `CHECK_INVALID`. A launch whose check id is above `sequence` is `LAUNCH_INVALID`.

Refusals return `nil` and a reason. Reasons are upper-case codes, as in the rest of the match family. Invalid configuration and a non-finite `now` raise.

#### Required host operations

The game supplies the capacity, the minimum, the check length, the team count, member ids and the clock value. The lobby assigns check ids. The game owns what a launch means: it reads the frozen roster and teams and starts its own match. The game authenticates each member, stores the state, compares revisions when it saves, and calls `settle` on its own schedule.
A stored check keeps its deadline. When the state is saved or shared between servers, `now` must be wall time comparable across servers and restarts; see [shared time](#shared-time).

Poll like this. When `settle` or `respond` reports `launched`, start the match for that launch's check id. Then store the state that `clearLaunch` returns. Until that state is stored, every `settle` reports the same launch, so a crash between the two steps repeats the report and never loses it. Key the match by the check id, so a repeated report starts nothing new. `begin` refuses with `LAUNCH_PENDING` until the launch is cleared.

#### Binding

Two players gather, the host opens a check, the second accept launches two teams and the host clears the launch it polled, from [match-lobby.luau](../examples/snippets/match-lobby.luau):

```luau
local Match = require("@play/src/core/match")
local lobbies = Match.lobby.rules({ capacity = 4, minimum = 2, checkSeconds = 20, maximumIdLength = 32, teams = 2 })
local lobby = lobbies.empty()
lobby = assert(lobbies.join(lobby, "player-1"))
lobby = assert(lobbies.join(lobby, "player-2"))
lobby = assert(lobbies.begin(lobby, "player-1", 100))
local check = assert(lobby.check)
lobby = assert(lobbies.respond(lobby, "player-2", check.id, true, 104)).state
local outcome = lobbies.settle(lobby, 105).outcome
assert(outcome.status == "launched")
local teams = assert(outcome.launch.teams)
assert(teams[1][1] == "player-1" and teams[2][1] == "player-2")
lobby = assert(lobbies.clearLaunch(lobby, outcome.launch.checkId))
assert(lobbies.settle(lobby, 106).outcome.status == "idle")
```

The [casual lobby example](examples/casual-lobby.md) runs a full session with `lute run examples/casual-lobby/run.luau`.

#### Invariants

No operation changes the state it is given. Every change adds one to the revision. The host is always the first member in join order. A check stays open only while every member who was present when it opened remains, and nobody joins while it is open. A member can answer strictly before the deadline; at the deadline the check expires unless everyone has accepted. A check id launches at most once: every check gets an id one higher than the last, and no id opens twice. A launch stays in the state until `clearLaunch` removes it, and no check opens before then, so a launch is never replaced unseen. Every accepted member is ready, and a check launches only when every member is accepted. Teams deal the roster in join order, one member to each team in turn, so team sizes differ by at most one and the same roster always gives the same teams.

#### Focused gate

```sh
lute run tools/gate.luau --file src/core/match/lobby.verify.luau
```

The [executable specification](../src/core/match/lobby.verify.luau) covers each refusal, host succession, the launch replay, the polling pattern, check ids, a withdrawn accept, a decline, the deadline boundary, a leave during a check, team assignment, the decoder and its reasons, frozen results and purity.

## map

Track discoveries, project normalized world markers into a viewport and find paths across a cell grid.

Convert a world position into normalized map coordinates and back, then find a path across a cell grid from your own open rule, as in [map.luau](../examples/snippets/map.luau):

```luau
local marker = assert(Map.coordinates.worldToMap(bounds, { x = 0, z = 100 }))
assert(marker.u == 0.5 and marker.v == 0.25)
local world = assert(Map.coordinates.mapToWorld(bounds, marker))
assert(world.x == 0 and world.z == 100)
local grid: Map.GridPathGrid = {
	width = 5,
	height = 3,
	open = function(x: number, y: number): boolean
		return string.sub(rows[y], x, x) ~= "#"
	end,
}
local path = Map.gridPath.find(grid, { x = 1, y = 1 }, { x = 5, y = 1 })
assert(path[1].x == 1 and path[#path].x == 5 and path[#path].y == 1)
```

### State shape

`ExploredState` stores discoveries by identity; bounds and points define coordinate conversion. Update `State` records sample/revision cadence; `Viewport` contains projected markers.

Types and configuration are exported from [src/core/map/init.luau](../src/core/map/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [coordinates](../src/core/map/coordinates.luau) | `mapToWorld`, `worldToMap` | `Bounds`, `WorldPoint`, `NormalizedPoint` |
| [exploration](../src/core/map/exploration.luau) | `new` | `Record`, `CatalogValue`, `ExploredState`, `Identity`, `WorldPoint`, `Poi`, `Observation`, `RevealResult`, `Presentation`, `Transition`, `System` |
| [geometry](../src/core/map/geometry.luau) | `imagePan`, `projectMarker`, `projectTrackedWaypoint` | `PanOffset`, `MarkerProjection` |
| [grid-path](../src/core/map/grid-path.luau) | `find` | `Cell`, `Point`, `Grid`, `Options` |
| [polyline](../src/core/map/polyline.luau) | `simplifyPolyline`, `smoothPolyline` | `PixelPoint` |
| [renderer](../src/core/map/renderer.luau) | `new`; `new` returns `compose` | `PreferredInput`, `Surface`, `Input`, `Result` |
| [updates](../src/core/map/updates.luau) | `new`; `new` returns `emptyState`, `transition` | `NormalizedPoint`, `Sample`, `State`, `PanUpdate`, `MarkerUpdate`, `Output`, `Result` |
| [viewport](../src/core/map/viewport.luau) | `build` | `NormalizedPoint`, `MarkerRow`, `TrackedWaypoint`, `Input`, `PoiMarker`, `Viewport` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply catalog normalization, marker-kind decoding, reveal radius, surface policy, observed position/time and marker revisions. The game renders native UI. For a grid path, supply the grid size, an `open` rule per cell and, optionally, a `pass` rule for steps into closed cells such as a building's own footprint.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/map/exploration.verify.luau --name "reveals the configured boundary once without mutating prior state or another zone"
```

The [executable specification](../src/core/map/exploration.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: reveals the configured boundary once without mutating prior state or another zone.

### Invariants

A discovery presents once. Zones do not share mutable discoveries. Coordinates clamp to valid bounds; only tracked waypoints clamp to the viewport edge.
A grid path starts at the start cell and ends at the goal cell, or is empty. It moves in eight directions and never cuts a diagonal past a closed corner. Its cost is the lowest available within the search budget, which defaults to every cell. A closed goal moves to the nearest open cell within `snap` rings, which default to none.

Markers are due on the first sample and whenever `markerRevision` rises above the revision last drawn.
A sample with an older revision is still accepted and can still pan. It emits no markers, and the stored revision does not move.
To draw again after a revision counter restarts, pass `emptyState()`.

`simplifyPolyline` and `smoothPolyline` return a new list of new point tables.
Editing a returned point never changes the input route, and neither function freezes its result.
Route copies and marker revisions appear in [map.luau](../examples/snippets/map.luau):

```luau
local route = Map.polyline.simplifyPolyline(path, 0.5)
assert(#route == 4 and route[1] ~= path[1] and route[1].x == 1)
route[1].x = 0.5
assert(path[1].x == 1)
local smooth = Map.polyline.smoothPolyline(route)
assert(#smooth == 6 and smooth[1] ~= route[1] and smooth[1].x == 0.5)
local updates = Map.updates.new(4)
local shown = assert(updates.transition(updates.emptyState(), { atSeconds = 0, player = marker, markerRevision = 2 }))
local stale = assert(updates.transition(shown.state, { atSeconds = 0.1, player = marker, markerRevision = 1 }))
assert(shown.output.markers ~= nil and stale.output.markers == nil and stale.state.markerRevision == 2)
```

`compose` asks the surface policy first.
For a disabled surface it returns the surface, a copy of the prior update state and no viewport.
It does not call the update policy then.
So a disabled surface accepts a missing or malformed sample, catalog, zone and image scale.
It still refuses an unknown input field, a declined surface and a prior state that is not a table of numbers.
The update state does not advance while the surface is disabled.
The first enabled sample is therefore compared with the state from before the surface was hidden.

## motion

Choose a moving character's gait from its speed without flicker, and time an action's anticipation, contact and recovery onto an animation clip.

Settle a gait from the speed sampled each frame and time an action's phase and clip position, as in [motion.luau](../examples/snippets/motion.luau):

```luau
local config = {
	gaits = { { name = "idle", speed = 0 }, { name = "walk", speed = 0.5 }, { name = "run", speed = 10 } },
	settle = 0.15,
}
local tracker = Locomotion.new(config)
assert(Locomotion.step(config, tracker, 6, 0) == "walk")
assert(Locomotion.step(config, tracker, 12, 0.05) == "walk")
assert(Locomotion.step(config, tracker, 12, 0.2) == "run")
assert(Locomotion.step(config, tracker, 0, 0.25) == "idle")
local swing: Motion.ActionTiming = { anticipation = 0.2, contact = 0.1, recovery = 0.3 }
local marks: Motion.ActionMarks = { contact = 0.4, recovery = 0.5, ending = 1 }
assert(Motion.action.phase(swing, 0.5) == "hold")
assert(Motion.action.phase(swing, 0.5, 0.05) == "contact")
local position, speed = Motion.action.position(swing, 0.1, marks)
assert(position == 0.2 and speed == 2)
```

### State shape

`Settle` holds the gait shown, when it started and how long each other candidate has been seen since. `Timing` gives an action's phase lengths in seconds; `Marks` gives the clip positions of contact, optional recovery and the end.

Types and configuration are exported from [src/core/motion/init.luau](../src/core/motion/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [action](../src/core/motion/action.luau) | `phase`, `position` | `Timing`, `Phase`, `Marks` |
| [locomotion](../src/core/motion/locomotion.luau) | `advance`, `classify`, `new`, `settle`, `step` | `Gait`, `Config`, `Settle` |
| [pose](../src/core/motion/pose.luau) | `codec`, `following`, `newer` and the constants `SEQUENCE_MODULUS` and `STALE_WINDOW`; see [pose sync](#pose-sync) | `Config`, `Sample`, `Codec` |

`phase(timing, elapsed, confirmed?, refused?)` names the part of the action.
`position(timing, elapsed, marks, confirmed?, refused?)` returns the clip position in seconds and the playback speed for the same inputs.
While the outcome is unknown, the position stays at `marks.contact` with speed zero once anticipation ends.
With `confirmed`, contact and recovery play from the moment of confirmation.
With `refused` and no `confirmed`, only the recovery part of the clip plays, starting at `elapsed` zero.
`confirmed` wins when both are given. Pass a `confirmed` of zero or more.
For a negative one, `position` counts it as zero and `phase` reports `anticipation`.

`position(timing, elapsed, marks)` with exactly three arguments is unchanged.
It treats the outcome as known from the start, the same as passing `elapsed` as `confirmed`.
A fourth argument, even nil, selects the rule above, so `position(timing, elapsed, marks, nil)` holds at the contact mark.
Hold, strike and refusal appear in [motion.luau](../examples/snippets/motion.luau):

```luau
local pending: number? = nil
local heldAt, heldSpeed = Motion.action.position(swing, 0.5, marks, pending)
assert(Motion.action.phase(swing, 0.5, pending) == "hold" and heldAt == 0.4 and heldSpeed == 0)
local struckAt = Motion.action.position(swing, 0.55, marks, 0.05)
assert(Motion.action.phase(swing, 0.55, 0.05) == "contact" and math.abs(struckAt - 0.45) < 1e-9)
local refusedAt = Motion.action.position(swing, 0.15, marks, nil, true)
assert(Motion.action.phase(swing, 0.15, nil, true) == "recovery" and math.abs(refusedAt - 0.75) < 1e-9)
```

`settle` and `step` update the caller-owned `Settle` in place and return the gait shown; use them for a per-frame tracker that one owner holds.
`advance(config, state, candidate, now)` leaves `state` untouched and returns a new `Settle` with the gait shown, for replicated or replayed state.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply the character's speed and the time each frame, gaits in rising speed with the first one as rest, and any airborne state such as jump or fall as a `settle` candidate. For an action, supply the seconds since it started and, once the outcome is known, the seconds since then; a game whose simulation already decided the outcome passes the elapsed time. Pass the same `confirmed` and `refused` values to `phase` and to `position`. The game plays the clips on its own animator at the returned position and speed.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/motion/locomotion.verify.luau --name "holds a gait through a brief flicker and switches once the new gait settles"
```

The [executable specification](../src/core/motion/locomotion.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: holds a gait through a brief flicker and switches once the new gait settles.

### Invariants

A gait changes only after the new one is seen for the settle time, except a return to rest, which is immediate. When several candidates compete, the one seen longest wins, and a tie goes to the first name in order. An action waits in `hold` until its outcome is confirmed, then plays contact and recovery for their full lengths; a refused action plays recovery only. While `phase` reports `hold`, `position` with the same inputs stays at the contact mark with speed zero. For the same inputs with a `confirmed` of zero or more, the position lies in the part of the clip that `phase` names. A held action stays in contact after recovery. During anticipation the clip reaches its contact mark exactly as anticipation ends, and the clip position never passes its end.

### Pose sync

Send one small, self-contained pose so other players' clients can show a character's gait, action and facing.
Import [core/motion/pose](../src/core/motion/pose.luau), or use `motion.pose`. It is not snapshot replication: each value stands alone, carries no position and depends on no earlier value.

`codec(config)` takes the game's ordered gait names and action ids, which travel as one-byte indexes, the `elapsedStep` in seconds used to quantize an action's elapsed time, and optional `yawBytes` (1 by default, or 2). Both ends must build the codec from the same configuration. It returns a `Codec` whose `size` is the fixed length in bytes: 5, or 6 with two yaw bytes.

| Byte | Field | Range |
| --- | --- | --- |
| 1 | Gait index | 1 to the number of gaits |
| 2 | Action index | 0 for no action, else 1 to the number of actions |
| 3 | Action elapsed time in steps | 0 to 255; longer times stay at 255, and it is 0 without an action |
| 4, or 4 and 5 | Facing yaw | One turn in 256 or 65536 steps, low byte first |
| Last | Sequence number | 0 to 255, wrapping |

`encode(sample)` returns the string, or nil and a reason: `gait_unknown`, `action_unknown`, `elapsed_invalid`, `yaw_invalid` or `seq_invalid`. Yaw is in radians and wraps into one turn; `seq` is any whole number from zero and is sent modulo `SEQUENCE_MODULUS` (256). `decode(value)` returns a frozen `Sample`, or nil and a reason: `pose_not_string`, `pose_wrong_length`, `gait_unknown`, `action_unknown` or `elapsed_without_action`. It accepts any value and never raises.

`changed(previous, sample)` is true when the gait, action, quantized elapsed time or quantized yaw differ, or when there is no previous sample; the sequence number is ignored. `newer(previous, seq)` is false only when `seq` is the last number shown or one of the 7 sent before it, counted around the wrap. It is true for every other number and when there is no previous one. `STALE_WINDOW` (8) is the count of numbers treated as not newer. `following(seq)` is the next sequence number.

A sender skips unchanged poses and numbers the rest, as in [motion-pose.luau](../examples/snippets/motion-pose.luau):

```luau
local codec = Pose.codec({ gaits = { "idle", "walk", "run" }, actions = { "swing" }, elapsedStep = 0.02 })
local last: Pose.Sample? = nil
local seq = 255
local function send(gait: string, action: string?, elapsed: number, yaw: number): string?
	local sample: Pose.Sample = { gait = gait, action = action, elapsed = elapsed, yaw = yaw, seq = seq }
	if not codec.changed(last, sample) then
		return nil
	end
	last, seq = sample, Pose.following(seq)
	return (codec.encode(sample))
end
```

A receiver treats every value as untrusted and drops stale or repeated poses, as in [motion-pose.luau](../examples/snippets/motion-pose.luau):

```luau
local shownSeq: number? = nil
local function receive(packet: unknown): Pose.Sample?
	local sample = codec.decode(packet)
	if sample == nil or not Pose.newer(shownSeq, sample.seq) then
		return nil
	end
	shownSeq = sample.seq
	return sample
end
```

#### State shape

`Sample` is `{ gait, action?, elapsed, yaw, seq }` with read-only fields. `Config` is `{ gaits, actions, elapsedStep, yawBytes? }`. A `Codec` keeps its own copy of the configured names and holds no per-character state; the sender keeps its last sent sample and next sequence number, and the receiver keeps the last sequence number shown.

Types are exported from [src/core/motion/pose.luau](../src/core/motion/pose.luau), and as `PoseConfig`, `PoseSample` and `PoseCodec` from [src/core/motion/init.luau](../src/core/motion/init.luau).

#### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [pose](../src/core/motion/pose.luau) | `codec`, `newer`, `following` and the constants `SEQUENCE_MODULUS` and `STALE_WINDOW`; `codec(config)` returns `encode`, `decode`, `changed` and the number `size` | `Config`, `Sample`, `Codec` |

#### Required host operations

Supply the same ordered gait names and action ids on every client and the server. Supply the character's gait, action, elapsed time and facing yaw each time it sends, and the transport. The game decides the send rate, who receives a pose, and whether the server relays or rewrites it. Admit the value through the game's remote admission and rate limit before decoding. A sender that starts over, for example after a respawn, may begin from any sequence number. A receiver hears it at once unless the new number is the last one shown or one of the 7 before it. In that case it hears the sender after at most `STALE_WINDOW` (8) dropped poses. A receiver that knows a sender started over should pass nil as `previous`. A gap of any length in received poses is treated the same way. A pose that arrives 8 or more sent poses late is shown as new until the next pose replaces it. A sender that pauses for long should resend at a steady low rate.

#### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/motion/pose.verify.luau --name "refuses malformed, truncated, oversize and out-of-range input without raising"
```

The [executable specification](../src/core/motion/pose.verify.luau) supplies complete configured inputs and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: refuses malformed, truncated, oversize and out-of-range input without raising.

#### Invariants

- Every encoded pose has the codec's fixed size and decodes to the same gait, action and sequence number.
- Decoded elapsed time is within half an `elapsedStep` of the sent value up to 255 steps, and decoded yaw is within half a yaw step.
- `decode` returns a sample or a reason for every input and never raises.
- Every accepted string re-encodes to itself, so equal strings mean equal poses.
- `encode`, `decode` and `changed` leave their inputs untouched, and the same configuration and sample always give the same string.
- A configuration with no gait, more than 255 gaits or actions, a repeated or empty name, a step that is not positive, or a yaw width other than 1 or 2 is rejected when the codec is built.
- A sender that starts over from any sequence number is heard after at most `STALE_WINDOW` dropped poses.
- A decoded `Sample` is frozen.

## market

Coordinate listings, fills, fees, wallet holds and economic conservation.

Configure a book, list goods into a realm-local state, fill the listing against the buyer's hold and replay the same operation, as in [market.luau](../examples/snippets/market.luau):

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

### State shape

Book `State` contains listings, operations and receipts. Wallet `State` retains pending holds/claims. Conservation `Totals` and `Audit` compare both sides.

Types and configuration are exported from [src/core/market/init.luau](../src/core/market/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [book](../src/core/market/book.luau) | `book`; `book(config)` returns `apply`, `emptyState`, `knowsOperation`, `projectState`, `receiptsFor`, `search` | `Listing`, `ReceiptKind`, `Receipt`, `Operation`, `State`, `Result`, `Command`, `Search`, `Config` |
| [conservation](../src/core/market/conservation.luau) | `conservation`; `conservation(config)` returns `audit`, `measure` | `Totals`, `Audit`, `Config` |
| [goods](../src/core/market/goods.luau) | `catalog`; `catalog(config)` returns `bookFor`, `bookIds`, `isCategoryBook`, `matches`, `tradeableCount` | `ItemFacts`, `Class`, `Config`, `Filters` |
| [wallet](../src/core/market/wallet.luau) | `wallet`; `wallet(config)` returns `beginBuy`, `beginConsign`, `claim`, `compose`, `emptyLedger`, `emptyState`, `heal`, `ledgerOf`, `npcTrade`, `projectLedger`, `projectState`, `refund`, `settleConsign` | `Pending`, `State`, `Ledger`, `Result`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply book/fee/expiry rules, goods classification, account conversion, identifiers, clocks and durable coordination. The game provides realm admission and storage.
Listings store their expiry and every server compares it. Supply wall time comparable across servers and restarts; see [shared time](#shared-time).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/market/book.verify.luau --name "lists into a 48-hour realm-local book at the default 5% burning cut"
```

The [executable specification](../src/core/market/book.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: lists into a 48-hour realm-local book at the default 5% burning cut.

### Invariants

Goods and coin are conserved across holds and settlement except configured burns. Receipt replay is idempotent. Refused or uncertain work cannot silently grant value.

## net

Apply token buckets independently to network senders.

Bound an incoming payload graph before any handler reads it, then charge each sender's own token bucket, as in [net.luau](../examples/snippets/net.luau):

```luau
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

### State shape

`Bucket` holds token/time state; `KeyedState` partitions buckets by sender identity.

Types and configuration are exported from [src/core/net/init.luau](../src/core/net/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [rate-limit](../src/core/net/rate-limit.luau) | `consume`, `newBucket`, `tryConsume` | `Config`, `Bucket`, `KeyedState` |
| [payload](../src/core/net/payload.luau) | `create`; `create(config)` returns `decode` | `Bounds`, `Arguments`, `Config` |

`payload.create` captures bounds and returns a `decode(...unknown)` kernel result. It bounds argument
count, unique graph entries, table depth, each string and string key. It copies plain acyclic tables,
preserves shared aliases and nil argument positions through `Arguments.n`, and refuses function/thread
values and non-finite numbers. The optional `atom` predicate admits immutable native values, such as
vectors or Roblox value types, without traversing them. Omit it to accept only data values. This is
graph admission; handlers still validate their own request schemas. Run
`lute run tools/gate.luau --only specs --file src/core/net/payload.verify.luau`.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply token capacity/refill policy, the time, sender identity and requested cost. The host decodes requests and decides when to disconnect.
A bucket compares `now` with its own `lastRefill`. Any steady clock of one process serves a bucket held in memory.
A bucket that is stored or moves between servers needs wall time comparable across servers and restarts; see [shared time](#shared-time).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/net/rate-limit.verify.luau --name "keyed budgets isolate senders and preserve the input state"
```

The [executable specification](../src/core/net/rate-limit.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: keyed budgets isolate senders and preserve the input state.

### Invariants

One sender cannot spend another sender's budget. Reversed or invalid time cannot manufacture tokens.
`tryConsume` and `consume` never change the bucket or keyed state they are given.
A refusal returns a new bucket with the refill applied and no token spent. Install the returned value after a refusal as well as after a success.

### Message registry

Declare each named message once so both ends encode and decode with the same codec, bounds, direction and cost.

| Component | Operations | Exported types |
| --- | --- | --- |
| [messages](../src/core/net/messages.luau) | `registry`; `registry(definitions, options?)` returns `decode`, `describe`, `encode`, `fingerprint`, `names` | `Direction`, `Side`, `Wire`, `Definition`, `Options`, `Description`, `Packet`, `Message`, `Registry` |

`messages.registry(definitions, options?)` takes an ordered list. Each `Definition` has a unique `name`, a
`direction` (`client_to_server`, `server_to_client` or `both`), a `decode(unknown) -> (value?, reason?)`, an
optional `encode(unknown) -> (wire?, reason?)`, optional payload `bounds`, an optional `atom` and an optional
`cost` (default 1). `options.bounds` and `options.atom` are the defaults for definitions without their own,
and a definition's own value replaces the shared one. `options.compact` makes `encode` emit the numeric id
instead of the name.

`atom(value) -> boolean` is the [payload](../src/core/net/payload.luau) predicate for a value that is not a
table, string, number, boolean or nil. Return true for the native values a message may carry, such as vectors
and buffers. Without an atom such a value refuses with `payload_refused` and the detail `value_invalid`.
Functions and threads never pass. An admitted native value reaches the decoder as it arrived, not as a copy.

Declaration asserts unique non-empty names, a valid direction, a callable `decode`, `encode` and `atom`, a
finite non-negative cost and valid bounds for every message. Ids are 1-based declaration positions, so
appending a message keeps earlier ids and reordering changes them.

`side` is `client` or `server`. `encode` and `decode` refuse any other value with `side_invalid` before they
look at the message.
`encode(side, name, value)` returns a `Packet` (`name`, `wire`, `payload`) or refuses `message_unknown`,
`direction_refused` when that side may not send it, `encode_refused` with the encoder's reason as `detail`, or
`payload_refused` when the outgoing value would not pass the receiver's bounds. `decode(side, wire, ...)`
accepts a name or an id and returns a `Message` (`name`, `value`, `cost`). It refuses `message_unknown`, then
`direction_refused` when that side may not receive it, then `payload_refused` with the
[payload](../src/core/net/payload.luau) reason as `detail` (more than one argument is `arguments_exceeded`),
then `decode_refused` with the decoder's reason as `detail`. The decoder only ever sees an admitted, owned
copy. `names()` lists names in id order. `describe(wire)` takes a name or a numeric id, whichever wire form
arrived, and returns the frozen `id`, `name`, `direction`, `cost` and `bounds`. It returns nil for any other
value. Call it before `decode` to charge a message's `cost` even when its payload or its decoder then refuses.
`fingerprint()` is a short string over every id, name, direction and bounds; exchange it at connect and refuse
a peer whose value differs. It does not cover `cost`, `atom` or `compact`.

The registry composes with [remote admission](api.md#roblox-remote-admission) without changing it: admission
keeps channel budgets, handler lanes and graph admission, and the handler decodes through the registry. The
message `cost` is the declared weight of one message. Pass it as the lane's `Options.cost` and the handler lane
spends it. A cost below one needs a game-owned [rate limit](../src/core/net/rate-limit.luau) bucket instead.
`decode` returns the cost only on success, so read it from `describe(wire)` when a refused message must still be paid for.
The fragment declares two messages and serves one through an admission lane that spends the declared cost, from [net-messages.luau](../examples/snippets/net-messages.luau):

```luau
local messages = Net.messages.registry({
	{ name = "step", direction = "client_to_server", decode = step, cost = 2 },
	{ name = "notice", direction = "server_to_client", decode = text },
}, { bounds = bounds })
local packet = Result.unwrap(messages.encode("client", "step", { x = 3, z = -4 }))
admission.register("step", function(player: string, args: Net.PayloadArguments)
	local message = messages.decode("server", "step", table.unpack(args, 1, args.n))
	if message.ok then
		steps[player] = message.value.value
		spent[player] = (spent[player] or 0) + message.value.cost
	end
end, { lane = { capacity = 2, refillPerSec = 1 }, cost = assert(messages.describe("step")).cost })
admission.receive("step", "player-1", packet.payload)
```

Price a wire value before decoding and admit a native value through `atom`, as in [net-messages.luau](../examples/snippets/net-messages.luau):

```luau
local priced = assert(messages.describe(packet.wire))
assert(priced.cost == 2 and messages.describe(priced.id) == priced and messages.describe("missing") == nil)
local aims = Net.messages.registry({
	{ name = "aim", direction = "client_to_server", decode = facing },
}, {
	bounds = bounds,
	atom = function(value: unknown): boolean
		return typeof(value) == "vector"
	end,
})
local aimed = Result.unwrap(aims.decode("server", "aim", vector.create(0, 0, 1)))
assert(aimed.value == vector.create(0, 0, 1))
```

Run `lute run tools/gate.luau --only specs --file src/core/net/messages.verify.luau`.

Invariants: both ends built from the same declaration agree on ids, bounds and directions, and a changed
declaration changes the fingerprint. A message is never decoded for a side that may not receive it. Decoders
never see unbounded, cyclic or executable input. Refusals are values; the registry holds no clock, sender or
transport state and never mutates its declaration or its arguments.

## orders

Advance work orders and realm patron payouts with durable claims.

Admit the authored patron catalog, pay one turn-in for the goods it consumes and replay the same turn-in id without a second payout, as in [orders.luau](../examples/snippets/orders.luau):

```luau
local patron = Orders.patron.patron(settings)
local catalog = assert(patron.catalog(authored))
local delivery = { turnInId = "turn-in-1", orderId = "order-a", realmId = "north", held = 7, atSec = 345610 }
local paid = patron.turnIn(patron.emptyState(), catalog, delivery)
assert(paid.ok and paid.payout == 24 and paid.consume == 6 and paid.itemId == "copper_ore")
local replay = patron.turnIn(paid.state, catalog, delivery)
assert(replay.replayed and replay.payout == 0 and replay.consume == 0)
```

### State shape

Work `State` holds orders, steps, phases and claims. Patron `State` holds order progress, calendar carry and payout history.

Types and configuration are exported from [src/core/orders/init.luau](../src/core/orders/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [patron](../src/core/orders/patron.luau) | `patron`; `patron(config)` returns `allowance`, `catalog`, `emptyState`, `projectState`, `turnIn`, `weekOf` | `Order`, `Catalog`, `State`, `Result`, `Config` |
| [work](../src/core/orders/work.luau) | `emptyState`, `projectOrder`, `projectState`, `step` | `Phase`, `WorkOrderStep`, `WorkOrder`, `State`, `CommandKind`, `Command`, `Result` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply catalog, payout/cap/calendar policy, command identity, clocks and reward settlement. The host persists accepted state with rewards.
A patron turn-in places `atSec` in a calendar week, and the stored state keeps that week. Supply wall time comparable across servers and restarts; see [shared time](#shared-time).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/orders/patron.verify.luau --name "accepts the authored catalog and refuses a payout above the weekly cap or a duplicate id"
```

The [executable specification](../src/core/orders/patron.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: accepts the authored catalog and refuses a payout above the weekly cap or a duplicate id.

### Invariants

Malformed definitions refuse. Progress follows declared steps. Claims replay without a second payout and respect configured caps.

## persistence

Provide session exclusion, profile save lifetime, ordered stores, bounded shutdown, writes that claim index keys with a record, and shared rows derived from a record.
The [persistence example](examples/persistence.md) and the [shared inbox example](examples/async-inbox.md) run the family end to end.

Configure an indexed write over a kernel store port, as in [persistence.luau](../examples/snippets/persistence.luau):

```luau
local writes = Persistence.indexed_write.configure({
	store = store,
	intentKey = function(recordKey: string): string
		return "intent:" .. recordKey
	end,
	maxIndexes = 4,
	maxIdBytes = 64,
	maxHistory = 8,
})
```

Commit one record with the name it claims, fenced by the caller's lock, from the same [persistence.luau](../examples/snippets/persistence.luau):

```luau
local outcome = writes.commit({
	id = "rename-1",
	owner = "player-1",
	recordKey = "card:player-1",
	found = false,
	expected = nil,
	desired = { name = "ash", revision = 1 },
	set = { { key = "name:ash", value = "player-1" } },
}, holdsLock)
assert(outcome.ok and not outcome.replayed)
```

### State shape

`LockState` identifies a lease owner/expiry. `session_lock.copy` decodes a lock read back from storage: a
nonempty string owner and a finite expiry are kept, and any other shape decodes as unlocked with expiry zero.
A damaged lock lets the next session take over instead of holding the profile forever. Profile-session `State` tracks dirty/in-flight generations. Store queues retain per-key ordering and operation outcomes.

Types and configuration are exported from [src/core/persistence/init.luau](../src/core/persistence/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [profile-session](../src/core/persistence/profile-session.luau) | `begin`, `close`, `create`, `dirty`, `due`, `finish`, `open`, `openAcquired` | `FlightKind`, `State`, `Outcome`, `Config` |
| [session-lock](../src/core/persistence/session-lock.luau) | `copy`, `isLocked`, `release`, `tryAcquire` | `LockState`, `AcquireResult` |
| [record-store](../src/core/persistence/record-store.luau) | `configure`, `read`, `update` | `Accepted<R>`, `Refused`, `Outcome<R>`, `View`, `Config<R>`, `API<R>`, `Store`, `StoreOutcome` |
| [indexed-write](../src/core/persistence/indexed-write.luau) | `configure`, `deleted`, `inspect`; `configure` returns `commit`, `repair`, `lookup`, `pending`, `record`, `erase` | `Store`, `Entry`, `Transaction`, `Fence`, `Committed`, `Refused`, `Outcome`, `Repair`, `Holder`, `Remove`, `Inspection`, `Config`, `API` |
| [projected-write](../src/core/persistence/projected-write.luau) | `configure`; it returns `commit`, `repair` | `Store`, `Change<R>`, `Outcome<R>`, `Config<R>`, `API<R>` |
| [profile-layout](../src/core/persistence/profile-layout.luau) | `KIND`, `FORMAT`, `envelope`, `inspect`, `open`, `seal` | `Stored`, `Layout`, `Inspection`, `API` |
| [store-host](../src/core/persistence/store-host.luau) | `create`, `drain`, `memory`, `real` | `Outcome`, `DrainOutcome`, `Operation`, `Observation`, `Observer`, `BudgetKind`, `QueuedWrite`, `Circuit`, `RawKeyInfo`, `RawTransform`, `RawStore`, `RealDependencies`, `MemoryStore`, `TestOptions`, `Store`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply clocks, retry/backoff/jitter, backend read/write/update, budgets, circuit policy, lease authority and schema/readback validation. The game owns partition keys.
A clock whose reading is stored, such as a lock or lease expiry, must be [shared time](#shared-time).

`record_store.configure` takes a detached record codec, empty-record constructor, equality, identity/revision
projection and pure revision replacement. Its `read` distinguishes absence from failed reads; `update`
checks the exact captured record inside every atomic callback and verifies the committed readback.
Configure the revision ceiling. Record layouts, migrations, payload validation and partition namespaces
remain in the adopter. Codec functions must reject invalid records and never mutate input or perform effects.

`indexed_write.configure` and `projected_write.configure` take kernel store ports.
Build them with [`persistence/store.new`](#roblox-persistence-store) over a budgeted store host, so every step inherits its budget, retry and circuit.
Each port's `update` must be atomic for its key and return the stored value.
For a projected write the game owns the record and row formats, their decoders, the key names, the token and its receipt, and when a reader repairs a mark.

### UserIds and metadata on stored keys

Roblox clears a key's UserIds and metadata on every write that does not pass them again.
The real store from `store_host.real` passes them again on every `update` and `updateOutcome`.

Its `UpdateAsync` callback is a `RawTransform`. It takes the current value and the key info, and returns the next value, the key's UserIds and its metadata.
It reads the existing tags with `GetUserIds` and `GetMetadata` inside a protected call. A key info whose readers are missing or raise still writes the value.
When the callback gets no key info and has no UserIds to write, it returns the value alone, as it did before.
Roblox passes no key info for a key in an ordered data store. A key that does not exist yet has no tags to keep.
A transform that returns nil still cancels. The callback then returns one nil and never asks for UserIds.

Set `userIdsOf(key, value)` in `RealDependencies` to choose the UserIds yourself.
It receives the key and the value about to be written.
A list it returns is written in place of the key's UserIds. Nil keeps the existing ones. Metadata is kept either way.
Use it to tag new keys and to correct old ones.
`userIdsOf` runs inside the update callback, so it must not yield and may run once per attempt.
If it raises, that attempt fails like any other storage error. The store never writes a key without the UserIds you asked for.
Leave `userIdsOf` unset for an ordered data store, which accepts no UserIds.

`set` calls `SetAsync(key, value)`, so it clears both tags.
With `userIdsOf`, `set` calls `SetAsync(key, value, userIds)` when the function returns a list. Metadata is still cleared.
No Play module calls `set`. Every write Play makes goes through `update` or `updateOutcome`, so only your own `set` calls can clear tags.
The memory store keeps no tags.

`RawStore.UpdateAsync` takes a `RawTransform` and may return more than one value; the store reads the first.
`RawStore.SetAsync` takes an optional list of UserIds after the value.
A `RawStore` that calls the callback with one argument and reads one result still satisfies the type and still works.
A `RawStore` that wraps the native data store must hand the callback both of its arguments and return every value the callback returns.
Passing the callback straight to the native `UpdateAsync` does both.
A hand-written backend for [`persistence/store.new`](#roblox-persistence-store) must do the same.

`updateOutcome` never runs a write again after it reports a failure.
`set` and `update` report a failed attempt and keep the write queued in key order. `hasPendingWrite` shows it and `flushQueuedWrites` retries it.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/persistence/profile-session.verify.luau --name "preserves changes arriving during a successful save"
```

The [executable specification](../src/core/persistence/profile-session.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: preserves changes arriving during a successful save.

### Invariants

Independent keys can progress while each key stays ordered. Save acknowledgments preserve concurrent dirty work. Expiry fences late completions; close respects its budget.

The profile-session suite owns acquisition-time validation, renewal retries, expiry fencing,
dirty-generation retention and close draining. Adopters test their configured lease, renewal,
coalescing and shutdown boundaries and their ordinary/immediate dirty-reason vocabulary.

The [leased-record fixture](../src/roblox/leased-record-session.verify.luau) exercises record-store
absence, stored revision zero, mismatched snapshots, callback retries, readback uncertainty and a small
revision ceiling. Run it with `lute run tools/gate.luau --file src/roblox/leased-record-session.verify.luau`.
The [world recovery scenario](../examples/world/recovery.verify.luau) restores two same-hour
checkpoints into isolated stores and checks value and receipt replay. It uses explicit detached
snapshots; native backup history and production restore policy remain with the host.

An indexed write never replaces a record that differs from `expected`, and never overwrites an index or intent value that is not its own format.
A projected write never saves a record that names a row its `mark` did not accept.
It never overwrites a concurrent writer's record with a stale one: the save always runs `change` on the stored value.
It never overwrites a record it cannot decode, and never writes a value the game's rules did not return.
Stopping after any store call leaves the record as the truth and marks on every row that may be behind.
Replaying the commit, or repairing the marks, ends in the state of an unbroken run.

A store host update never drops a key's UserIds or metadata. A cancelled transform writes nothing and changes no tags.
The [store host specification](../src/core/persistence/store-host.verify.luau) records the values the update callback returns to a fake data store.
It checks kept tags, replaced UserIds, a new key, a key info without readers, a cancelled transform and a plain `set`.
Run it with `lute run tools/gate.luau --file src/core/persistence/store-host.verify.luau`.

### Choose a write tool

| Need | Tool | Why |
| --- | --- | --- |
| One player's own data, loaded on one server at a time | [`ProfileStore`](#roblox-profile-store) | A session lock, migrations, committed readback, renewal and drain |
| A record that claims keys nobody else may hold, such as a unique name | [`indexed_write`](#writes-across-keys) | Exclusive claims with an intent, rollback and repair |
| A record several servers write, with a row per participant, such as a match and each player's inbox | [`projected_write`](#shared-rows-derived-from-a-record) | The record is the truth; rows are re-derived; no lock, intent or rollback |

`indexed_write` compares a whole record, so it cannot cover a key that `ProfileStore` renews.

### Writes across keys

`indexed_write.configure(config)` writes one record and up to `maxIndexes` index keys as one transaction over a kernel store port.
Build the port with [`persistence/store.new`](#roblox-persistence-store) over a store host, so every step inherits its budget and retry.
An index key is an exclusive claim: one key, one owner, one value.

`Config` fields:

| Field | Meaning |
| --- | --- |
| `store` | The port that holds records and index keys. |
| `intents` | Optional second port for intent keys. Default `store`. Use it when a record key leaves no room for a prefix. |
| `intentKey(recordKey)` | The key of the record's intent. One record has one intent key. |
| `maxIndexes` | The most `set` plus `clear` keys in one transaction, 0 to 4096. |
| `maxIdBytes` | The longest transaction `id` and `owner`, 1 to 1024. |
| `maxKeyBytes` | The longest record, intent or index key. Default 50, the engine's data store limit. |
| `maxHistory` | How many closed transactions each record remembers, 1 to 256. |
| `limits` | Optional `Codec.Limits` for record and index values. The default bounds total bytes, not nested key length. |
| `unfenced` | `true` allows calls without a fence. See the condition below. |
| `applied(record, id)` | Optional proof that the stored record already contains transaction `id`. |
| `remove`, `removeIntent` | Optional key removal, used only by `erase`. `removeIntent` defaults to `remove` when `intents` is unset. |

`store`, `intentKey`, `maxIndexes`, `maxIdBytes` and `maxHistory` are required. A limit outside its range raises.

A `Transaction` names an `id`, the `owner` of its index entries, the `recordKey`, whether the record was `found`, the `expected` record, the `desired` record, index entries to `set` and index keys to `clear`.
Records and index values are plain storable data: string keys or dense arrays. A table with sparse numeric keys is refused, because a store would return it changed.
Give the record a revision so that it never returns to an earlier value. The compare is by content.
`found = true` needs an `expected` record, and `found = false` needs `expected = nil`.
`desired = nil` with `found = true` deletes the record.

`commit(transaction, fence)` works in this order:

1. It writes the transaction as an intent under `intentKey(recordKey)`.
2. It reads the record. A record that is neither `expected` nor already the result ends the transaction with `expected_mismatch`.
3. It reserves each `set` key for the owner. A reserved value stays hidden from `lookup`.
4. It replaces the record only while the record still equals `expected`. This write is the commit point.
5. It frees each `clear` key that the owner holds, settles the reserved keys and closes the intent with the outcome.

Every write checks its own readback. The returned `record` is a copy of `desired`, which the record write proved; no further read is needed.

| Result | Meaning |
| --- | --- |
| `ok = true` | The record and every index key are committed. `replayed` reports a repeat of an `id`. `repaired` reports that another stranded transaction was finished first. `superseded` reports that a later transaction has closed since. |
| `ok = false`, `pending = false` | This call applied nothing and left no intent of its own. |
| `ok = false`, `pending = true` | The intent is, or may be, stored. Call `commit` with the same transaction, or `repair(recordKey)`. |

Refusals with `pending = false`:

| Reason | Meaning |
| --- | --- |
| `transaction_invalid`, `indexes_exceeded` | The transaction was not admitted. `detail` names the part: `id`, `key_length`, `found`, `kind`, `set`, `clear`, or `desired:` and `expected:` with the storable reason. |
| `index_taken` | Another owner holds or is claiming `key`. Every reservation of this transaction was undone. |
| `index_reserved` | Another transaction of the same owner has reserved `key`. `blocker` is that transaction's record key. Repair it, then try again with a new `id`. |
| `expected_mismatch` | The record was not applied by this call, or has been overwritten since. It does not prove that nothing was ever saved under this `id`. |
| `transaction_conflict` | The `id` is known with other content. `pending` is true when that other content is still stranded; repair the record. |
| `intent_pending` | Another transaction of this record is stranded and could not be repaired; `detail` says why. |
| `intent_superseded` | A later transaction of this record overtook this one. Its intent has left the history, or a later transaction already wrote one of its keys. |
| `outcome_conflict` | Two unfenced processes finished one transaction differently. |
| `sequence_exhausted` | The record's transaction counter reached its ceiling. |
| `index_invalid`, `index_unsupported`, `intent_invalid`, `intent_unsupported`, `record_invalid`, `record_unsupported` | A key holds a value that is not this format, or a newer version of it. The value is never overwritten. |

Refusals with `pending = true` are `store_failed`, `readback_mismatch`, `fence_lost` and a read failure's own reason.
After the commit point they also include `index_taken`, `index_reserved`, `index_invalid`, `index_unsupported` and `index_unsettled` with the `key`.
The record is then saved, and that key must be put right before `repair` can close the transaction.

Replays are answered from the intent's history. The record is read first only when `applied` is configured.
A repeat of a committed `id` returns `ok = true, replayed = true` with the record that transaction wrote.
A repeat of a rolled-back `id` returns the recorded refusal; use a new `id` to try again.
An `id` that has left the history is a new transaction, and usually refuses `expected_mismatch`.
With `applied`, a record that proves the `id` answers `ok = true, replayed = true, superseded = true` for the life of the record.

`repair(recordKey, fence)` finishes a stranded transaction: forward when the record still equals `expected`, already equals `desired`, or proves the `id` through `applied`; back otherwise.
It reports `repaired`, the `outcome` (`committed` or `rolled_back`), and `pending` when a step failed again.
A `commit` that finds another transaction pending repairs it first.

`lookup`, `pending` and `record` answer kernel results.
`lookup(indexKey)` returns the committed `owner` and `value`, or nil.
`pending(recordKey)` returns the id of a stranded transaction, or nil.
`record(recordKey)` returns the stored record, or nil when it is absent or deleted.

Rules for callers:

- **Fence.** `commit`, `repair` and `erase` raise unless they get a fence or the configuration says `unfenced = true`. A fence is a function that returns whether the caller still holds its authority, for example one that returns `profiles.holdsLock(subjectId)`. It is read before every write and again inside the store's transform, so it must not yield.
- **Unfenced mode.** It is supported when the record never returns to an earlier value and processes that share a record only ever finish the same pending transaction. A step that arrives after a later transaction of the same record is refused.
- **Outside writers.** Never write a record outside `indexed_write` while its intent is pending. Supply `applied` when other writers exist, so a stranded transaction they overtook still rolls forward.
- **Shared keys.** Reservation applies to these claim rows only. When two records of one owner set the same key, the transaction that settles last owns it, and a stranded transaction that had not reserved the key yet takes it when repaired. Write a shared key from one record, or use [`projected_write`](#shared-rows-derived-from-a-record).
- **Size and writes.** While an intent is pending it holds both `expected` and `desired`. A record must therefore fit twice, with its index entries, inside the store's size limit for one key. One transaction costs one read of the record, one write per `set` key twice, one per `clear` key, one for the record and two for the intent. Count those against the store's write budget.

Deleting. `desired = nil` writes `{ kind = "play.deleted", version = 1, id, seq }` at the record key and frees the `clear` keys in the same transaction.
A later transaction with `found = false` treats that value as absent, and `indexed_write.deleted(value)` tells a reader the same.
This is one deletion format, not the only one: a game may instead commit its own tombstone as `desired`.
The kernel port cannot remove a key conditionally, so true removal is a separate step.
`erase(recordKey, indexKeys, fence)` removes the deleted record, each listed index key that is free, and the intent key, through `Config.remove`.
It refuses `record_present`, `index_held`, `intent_pending` or `remove_unavailable` before removing anything, with the key as `detail`.
It returns the keys it removed. A removal that fails answers `store_failed` or `fence_lost` with the key; call `erase` again.
Run it under the subject's fence or with writers stopped.

Run `lute run tools/gate.luau --file src/core/persistence/indexed-write.verify.luau`.
The [executable specification](../src/core/persistence/indexed-write.verify.luau) fails each write of a rename and of a delete in turn, dropped and with a lost reply, then replays or repairs and compares the store with a clean run.
It also interleaves two processes over a yielding store at every step, with and without a fence.

### Shared rows derived from a record

`projected_write.configure(config)` saves one record and derives any number of shared rows from it over kernel store ports.
The record is the truth. A row is a view of it, for example each participant's inbox, and can always be derived again.
There is no owner, lock, intent row or rollback, so servers that share no lock can write the same record.
Use it for records with several participants written from different servers: asynchronous two-player matches, shared houses and group orders.
It returns `commit(id, token, change)` and `repair(id, token?, keys?)`.
This fragment is from [persistence-projected-write.luau](../examples/snippets/persistence-projected-write.luau):

```luau
local writes = Persistence.projected_write.configure({
	records = store,
	views = store,
	recordKey = function(id: string): string
		return "house:" .. id
	end,
	decode = decode,
	encode = encode,
	viewKeys = viewKeys,
	mark = mark,
	project = project,
})
local outcome = writes.commit("oak", "admit-1", admit("admit-1", "ash"))
assert(outcome.ok and outcome.saved and outcome.projected)
```

The game supplies every rule in `Config<R>`, where `R` is its own record type:

| Field | What it returns |
| --- | --- |
| `records`, `views` | The kernel store ports for records and for rows. They may be the same port. |
| `recordKey(id)` | The key of the record. |
| `decode(raw)` | The record held in a stored value, or nil and a reason. It never receives nil. |
| `encode(record)` | The value to store for a record. It never returns nil. |
| `viewKeys(record)` | The key of every row derived from this record. Order and repeats do not matter. |
| `mark(raw, key, id, token, record)` | The row with a mark for `id` and `token` added, or nil and a reason to refuse. |
| `project(raw, key, id, record, token)` | The row derived from `record`, with the mark of `token` cleared. |

`change(current)` returns the next record, or nil and a reason to refuse. `current` is nil when no record exists.
`mark` and `project` receive the row as stored now, or nil, and return the whole new row.
`project` receives a nil `record` when no record exists. The game's rule then removes the row for `id`.
`project` clears a mark only for the `token` it receives. A repair that names no token passes nil.
Returning nil with no reason keeps the stored value as it is. This holds for `change`, `mark` and `project`.
`change`, `mark` and `project` run inside the store's transform. They must be pure, and the store may run them again.
The module calls them only there, plus one call of `change` on the record it read, to learn the view keys.
`decode` and `encode` must agree: decoding a stored record and encoding it again gives the value `encode` gave.

`commit` works in this order:

1. It reads the record and runs `change` on it. A refusal returns that reason and writes nothing.
2. It collects the view keys of the proposed record and of the current record, and sorts them.
3. It marks each key in sorted order. A mark that refuses saves nothing.
4. It saves the record. The transform decodes the stored value, runs `change` on it and encodes the result.
5. It projects the saved record into every marked key and every key the record names, in sorted order.

Step 4 is where two servers meet. The second writer's `change` runs on the first writer's record.
The game's own rule merges it, or refuses it, and a refusal there writes no record.
Step 5 passes the token, so each row clears its mark.
A commit of a record with `n` rows costs one read and `2n + 1` updates.

These rules hold:

- `change` is idempotent by its own receipt. When the record already holds `token`, it returns the record unchanged.
- A repeated token changes nothing. `commit` reads the record, sees no change, projects it into its rows and answers `ok`.
- A mark is a hint, not a lock. It says a commit for `id` with `token` may be unfinished.
- A mark can also reserve room. A `mark` that refuses, for example on a full inbox, is definite: nothing is saved.
- The record is saved only when every view key of the stored record and of its replacement carries this commit's mark.
- When another writer changes those keys before the save, `commit` marks the new keys and tries the save again.
- After four save attempts that each found new keys, `commit` refuses with `views_changed` and saves nothing.
- After a definite refusal, `commit` reads the record again and projects it into the keys it marked, to clear its marks.
- That clearing is best effort. A mark it could not clear stays as a hint.
- A row never goes back to an older revision. `project` receives the stored row, so it is where the game keeps the newer one.
- The module adds no field, envelope or metadata to any stored value. Stored bytes belong to the game.
- It compares records only through `decode` and `encode`, never as raw stored values.
- A stored record that `decode` refuses is never overwritten. The result carries the decoder's reason.
- The module never deletes a key and needs no clock.

`commit` and `repair` return an `Outcome<R>`:

| Result | Meaning |
| --- | --- |
| `ok = true`, `saved = true`, `projected = true` | The record is stored and every row is derived. `record` is the stored record. |
| `ok = true`, `saved = true`, `projected = false` | The record is stored and a row is behind. `key` names the first such row and `reason` says why. |
| `ok = true`, `saved = false` | No record exists. For `commit`, `change` asked for none. `projected` reports the rows of `keys`. |
| `ok = false`, reason `store_failed` or `readback_mismatch` | Uncertain. The record may or may not be saved. `key` names the key that failed. |
| `ok = false`, any other reason | Definite. Nothing was saved. `key` names the record key, or the row whose mark refused. |

When `ok` is false, `saved` and `projected` are false and `record` is nil.
After an uncertain result, call `commit` again with the same `id` and `token`. The game's receipt makes the repeat safe.
An uncertain result leaves this commit's marks in place, because the record may be saved.
The module's own reasons are `store_failed`, `readback_mismatch`, `views_changed` and `record_invalid`.
`record_invalid` means `decode` refused with no reason, or `encode` returned nil. Every other reason is the game's.

`repair(id, token?, keys?)` reads the record and projects it into every key it names, plus `keys`.
Without a record it projects nil into `keys`, so the game's rule clears those rows and the marks of `token`.
Call it after `projected = false`, with the commit's token and the `key` the result named.
Call it when a reader finds a mark in its row, with the mark's `id` and token and the reader's own key.
A row the record no longer names is reached only through `keys`.

Three limits follow from having no lock:

- A repair that runs while the marked commit is still in flight clears its hint early. Give a mark time before repairing it. The game can keep the time in the mark.
- A row that two writers can mark at once should hold one mark per token, so one commit cannot erase another's hint.
- A change that removes a view key leaves that row to this commit alone. If the writer stops after the save, the mark stays until that row's reader repairs it.

The [`match` inbox](#match) rules fit these hooks. Decode the row, call `reserve` in `mark` and `project` in `project`, then encode it.

Run `lute run tools/gate.luau --file src/core/persistence/projected-write.verify.luau`.
The [executable specification](../src/core/persistence/projected-write.verify.luau) drops and loses each write in turn and replays the commit.
It runs two commits of one record through every interleaving of their store calls, and checks that no row moves back.
It also lets a writer that uses no marks change the record and a row at every step.
The [shared inbox example](examples/async-inbox.md) plays one match from two servers with `lute run examples/async-inbox/run.luau`.

### Stored formats and rolling releases

Every value Play writes on its own account carries a `kind` and a `version`. A reader refuses an unknown version and never treats another value as its own.

| Key | Stored value |
| --- | --- |
| Profile key, default layout | `{ kind = "play.profile", version = 1, lock, revision, data, ext }`. `ext` is an optional table that this version keeps unchanged. |
| Profile key, custom layout | The game's own bytes; see the [profile store](#roblox-profile-store). |
| `indexed_write` record key | The game's own bytes, or `{ kind = "play.deleted", version = 1, id, seq }` after a delete. |
| `indexed_write` intent key | `{ kind = "play.intent", version = 1, state, seq, recent, … }`. |
| `indexed_write` index key | `{ kind = "play.index", version = 1, owner, value, record, seq, reserve }`. |
| `projected_write` record and view keys | The game's own bytes. |

`indexed_write.inspect(value)` and `profile_layout.inspect(value)` classify a stored value for an audit or erasure tool.
Each returns the `kind` and `version` of a value in its own formats, and nil for any other value.
`indexed_write.inspect` also returns the transaction `id`, the `owner` and the `recordKey` where the value holds them, and the index `keys` an intent names.

A rolling release is safe only when Play's own metadata is absent from every key that older servers also read.
Older code reads an envelope, an index entry or a deletion marker as corrupt, and may drop fields it does not know when it saves.
For a key that older servers share, use a custom profile layout or `projected_write`, which store only the game's bytes, and add Play's formats only on keys that are new.

## professions

Configure the progression model, restore a saved state for its character, admit the issued tokens and accept the active order, as in [professions.luau](../examples/snippets/professions.luau):

```luau
local progression = Professions.progression.create({
	nodeIds = { copper_ore = true },
	milestones = { gather = { transactionId = "first:gather", eventKind = "gathered" } },
	orders = { supply = order },
	maxTokenLength = 12,
})
local saved = progression.default()
saved.gatherSlots.copper_ore = 2
saved.milestones.gather = progression.milestone("actor-a", "gather")
local restored = assert(progression.normalize(saved, "actor-a"))
local tokens = assert(progression.tokens(issued))
local accepted = assert(Professions.workOrders.step(restored.workOrder.state, order, { kind = "accept" }, 1))
assert(tokens.order == "order:1" and accepted.state.phase == "accepted")
local forged, reason = progression.normalize(saved, "actor-b")
assert(forged == nil and reason == "milestone_invalid")
```

### Tokens, work orders and milestones

`professions.tokens.create({ names, maxLength })` returns `normalize` and `matches`.
Issue unpredictable action tokens on the server. Bind them to the authoritative character and interaction revision.
Rotate tokens in the same transaction as the action. Play validates tokens; it does not generate randomness or commit state.
`normalize(raw, allowEmpty)` rejects missing or unknown names, duplicate nonempty values, metatables and malformed tokens.
Allow empty tokens only for saved states without issued actions. `matches(raw, name, supplied)` never accepts an empty token.

`professions.milestones.create(definitions)` returns `receipt(characterId, name)` and `normalize(raw, characterId)`.
Each definition supplies a stable transaction ID and event kind. Each receipt also contains the character ID.
Normalization rejects unknown milestones and receipts whose complete identity differs from the configured milestone and character.
Record receipts only after validated gameplay. A receipt alone does not authorize inventory or reward changes.

`professions.workOrders` exposes the same reducer as `orders.work`; both paths share one implementation.
Supply unique step IDs, unique tags, positive targets and a reward ID. Accept the order and apply validated progress.
Complete every step before claiming with a stable event ID.
The saved state keeps its last clock value and refuses an earlier one.
So supply wall time comparable across servers and restarts; see [shared time](#shared-time).
A replay reports the original reward with `replayed = true`. Grant rewards only for fresh claims.
Commit consumed items, progress, the claim receipt and the reward together through the authoritative host.

`professions.progression.create(config)` composes gather slots, milestone receipts, action tokens and one active order.
Supply allowed node IDs, milestone definitions, an order catalogue and the token length.
Its action tokens are `craft`, `equip` and `order`. Revisions and gather slots are safe nonnegative integers.
Capability rank is zero before a claim and one after a claim. The consumer owns what that rank unlocks.
`default()` creates an empty state. `normalize(raw, characterId)` returns a detached state or `nil, reason` for corrupt data.
`tokens(raw)` admits a complete issued token set. `milestone(characterId, name)` constructs a configured receipt.
Keep item IDs, order text, reward values, stations and UI in the consumer.

The [progression specification](../src/core/professions/progression.verify.luau) exercises tokens, identity, restoration and reward replay:

```sh
lute run tools/gate.luau --file src/core/professions/progression.verify.luau
```

Run skills, recipe transactions, harvesting, fishing and gathering sessions.

### Skills

`skills.create(config)` copies `config.catalogue`, each of its rows and `config.skillUpChance`.
Your tables stay unfrozen, and editing them later does not change the rules.
`core.catalogue`, `core.byId` and `core.SKILL_UP_CHANCE` are frozen copies.
`normalize(raw)` keeps a skill only when it is a finite whole number from `startSkill` to `skillCap`.
`sameState(left, right)` is true when `skills`, `recipes` and `questInputs` hold the same keys with equal values.
An absent `questInputs` equals only another absent one; it differs from an empty table.
`freezeState(state)` returns a frozen deep copy of `skills`, `recipes` and `questInputs` and leaves `state` unchanged.

### Sessions

Advance a session and keep what it returns, as in [professions.luau](../examples/snippets/professions.luau):

```luau
local started = assert(session.begin("gather", "copper_ore", 2, sampleAt(10, 0)))
local kept, verdict, interruption = session.advance(started, sampleAt(11, 40))
assert(verdict == "interrupt" and interruption == "moved" and kept.verdict == "interrupt")
assert(session.check(kept, sampleAt(12, 0)) == "interrupt")
assert(session.check(started, sampleAt(12, 0)) == "complete")
assert(select(2, session.check(started, sampleAt(math.nan, 0))) == "invalid_sample")
assert(select(2, session.begin("gather", "copper_ore", math.huge, sampleAt(10, 0))) == "invalid_sample")
```

`session.create({ moveTolerance, blocked })` raises `invalid move tolerance` unless `moveTolerance` is zero or greater.
Pass `math.huge` to allow any movement.
`begin(kind, key, durationSec, sample)` returns a session or `nil, reason`.
It refuses with `invalid_sample` when the duration is not positive and finite, or when `now`, `x`, `z` or `health` is not finite.
It gives the same reason when the end time would not be finite.
It then refuses with `dead`, the reason your `blocked` policy returns, or `in_combat`, in that order.
`check(session, sample)` returns `continue`, `complete` or `interrupt` with a reason.
It interrupts with `invalid_session` when the session's `endsAt`, `startX`, `startZ` or `startHealth` is not finite.
It interrupts with `invalid_sample` when the sample's `now`, `x`, `z` or `health` is not finite.
Both come before `dead`, the `blocked` reason, `in_combat`, `damaged` and `moved`, and neither asks the `blocked` policy.
`check` reads only the session and the sample you pass and keeps nothing.
A host that calls only `check` must drop the session on the first verdict other than `continue`.
Checked again with a later sample, a session that was interrupted can still answer `complete`.
`advance(session, sample)` returns the session to keep, then the same verdict and reason as `check`.
While the verdict is `continue` it returns the session you passed.
On `interrupt` or `complete` it returns a frozen copy that records the answer in `verdict` and `reason`.
`check` and `advance` repeat a recorded answer for every later sample, without reading the sample or asking the `blocked` policy.

### Fishing

`fishing.create(config)` raises unless `waitMin` and `waitMax` are finite and zero or greater and `biteWindow` is finite and greater than zero.
The wait runs from `waitMin` at a roll of 0 to `waitMax` at a roll of 1.
It reads those three values once, so editing the configuration table later does not change them.
`cast(line, state, now, waitRoll)` returns a waiting line or `nil, reason`.
It refuses with `invalid_sample` when `now` or `waitRoll` is not finite, then with `line_in_water`, then with `profession_not_known`.
It also refuses with `invalid_sample` when the clock is too large to hold the bite window.
A finite `waitRoll` outside 0 to 1 is clamped to the nearer bound.
`hook(line, now)` returns `true, "bite"` from the bite time up to the miss time.
Otherwise it returns `false` with a reason.
The reasons are `invalid_sample` for a clock that is not finite, `not_cast` for an idle line, `too_early` before the bite, and `too_slow` at or after the miss time.
`pick(zoneId, skill, roll)` returns nil when nothing can bite or when `roll` is not finite; a finite roll outside 0 to 1 is clamped.
`reel(state, zoneId, rng)` refuses with `invalid_sample` when the catch roll is not finite, and grants nothing.
A skill roll that is not finite lands the catch without a skill point.

### Harvesting

`canAttempt`, `harvestNode` and `skinCorpse` give the same reason for the same refusal.
They refuse with `unknown_profession` when the profession is not in the catalogue, then `profession_not_known` when the character has not learned it, then `skill_too_low`.
None of them checks a row or raises for one, because rows arrive with each call while a player gathers.
Check the rows once at start-up: `harvest.checkNode(nodeKind)` and `harvest.checkSkin(skinRow)` raise for a row whose yields cannot be granted.
The message is `invalid minimum yield`, `invalid maximum yield` or `invalid extra quantity`, then a colon and the row's `id` or `mobId`.
A checked row has a whole `minYield` of at least 0, a whole `maxYield` of at least `minYield`, and a whole `quantity` of at least 1 on every extra.
A `minYield` of 0 is valid. The roll can then yield a quantity of 0, and that entry stays in `yields`.
An unchecked row resolves as it did in earlier releases.
A `maxYield` at or below `minYield` yields `minYield` without a yield roll, and fractional yields give fractional quantities.
A negative yield or one that is not finite can give a quantity that is negative or not finite, so run the checks.
`harvestNode` and `skinCorpse` refuse with `invalid_sample` when a yield or extra roll is not finite, and grant nothing.
A finite yield or extra roll below 0 counts as 0, so a yield is never below `minYield`.
A skill roll that is not finite yields without a skill point.
Check a node row at start-up, as in [professions.luau](../examples/snippets/professions.luau):

```luau
Professions.harvest.checkNode(vein)
local reversed = table.clone(vein)
reversed.minYield = 3
local checked, fault = pcall(Professions.harvest.checkNode, reversed)
assert(not checked and string.find(tostring(fault), "invalid maximum yield: vein_a", 1, true) ~= nil)
```

### Gathering nodes

`gathering.create(config)` copies `config.realms`; your table stays unfrozen and `REALMS` is a frozen copy.
`step` and `computeYield` accept the amount `resolveYield` returns only when it is a whole number of at least 1.
For any other amount `step` returns nil and records no claim, and `computeYield` returns nil.

### State shape

Skill `State` holds learned professions/recipes. Crafting `Plan` captures reagents/output. Fishing `Line`, session `Session` and gathering `State` carry timing and claim identity.
A `Session` that `session.advance` returns after it ends also carries `verdict` and `reason`.

Types and configuration are exported from [src/core/professions/init.luau](../src/core/professions/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [crafting](../src/core/professions/crafting.luau) | `create`; `create(config)` returns `craft`, `plan` and the constant `MAX_STACK` | `Plan`, `Outcome`, `Config` |
| [fishing](../src/core/professions/fishing.luau) | `create`; `create(config)` returns `cast`, `hook`, `idle`, `isJunk`, `observe`, `pick`, `reel` | `Phase`, `Line`, `Catch`, `Config` |
| [gathering](../src/core/professions/gathering.luau) | `create`; `create(config)` returns `computeYield`, `emptyState`, `projectNode`, `step` and the constants `MAX_YIELD_MULTIPLIER`, `MIN_YIELD_MULTIPLIER` and `REALMS` | `RealmId`, `SpaceKind`, `Phase`, `Node`, `State`, `CommandKind`, `Command`, `Result` |
| [harvest](../src/core/professions/harvest.luau) | `checkNode`, `checkSkin`, `create`; `create(config)` returns `canAttempt`, `harvestNode`, `skinCorpse` | `Yield`, `Outcome`, `Config` |
| [milestones](../src/core/professions/milestones.luau) | `create`; `create(definitions)` returns `normalize`, `receipt` | `Receipt`, `Definition`, `Config`, `State` |
| [progression](../src/core/professions/progression.luau) | `create` and the constant `MAX_INTEGER`; `create(config)` returns `default`, `milestone`, `normalize`, `tokens` | `Tokens`, `WorkOrder`, `State`, `Config` |
| [session](../src/core/professions/session.luau) | `create`; `create(config)` returns `advance`, `begin`, `check` and the constant `MOVE_TOLERANCE` | `Kind`, `Session`, `Sample` |
| [skills](../src/core/professions/skills.luau) | `create`; `create(config)` returns `canLearn`, `canLearnRecipe`, `colorFor`, `copy`, `default`, `freezeState`, `knownRecipes`, `knows`, `learn`, `learnFromItem`, `learnRecipe`, `normalize`, `primaryCount`, `primarySlotsFree`, `profession`, `rollSkillUp`, `sameState`, `skillOf`, `skillUpChance`, `trainerRoster`, `unlearn`, the tables `catalogue` and `byId` and the constants `PRIMARY_SLOTS`, `SKILL_CAP`, `SKILL_UP_CHANCE` and `START_SKILL` | `Kind`, `Profession`, `State`, `Color`, `Config` |
| [tokens](../src/core/professions/tokens.luau) | `create`; `create(config)` returns `matches`, `normalize` | `Tokens`, `Config` |
| [types](../src/core/professions/types.luau) |  | `Sustain`, `Reagent`, `QuestInput`, `Thresholds`, `Source`, `Descriptor`, `Recipe`, `Extra`, `NodeKind`, `SkinRow`, `FishRow` |
| [workOrders](../src/core/orders/work.luau) | `emptyState`, `projectOrder`, `projectState`, `step`; the same module as `orders.work` | `Phase`, `WorkOrderStep`, `WorkOrder`, `State`, `CommandKind`, `Command`, `Result` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply catalogs, skill curves/chances, quality and yield rules, stations, item/profile operations, clocks and random samples. The adapter commits through injected profile/world ports.

Recipe `source` and `rung` are caller-defined labels. Play does not impose a game's source taxonomy
or activity names; the game owns their admission and presentation.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/professions/professions.verify.luau --name "admits configured skills and releases recipes without changing the prior snapshot"
```

The [executable specification](../src/core/professions/professions.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: admits configured skills and releases recipes without changing the prior snapshot.

### Invariants

Failed crafting spends nothing. Node claims replay safely. Catalogs and game rewards remain caller-owned.
A session that `session.advance` returned with `interrupt` cannot complete.
`session.check` alone keeps no state, so drop a session on its first verdict other than `continue`.

## progression

Compose levels, talents, recovery, bind and hearth, consumables, action bars, reputation, seasons and reward settlement.

Validate the authored level curve and commit an experience reward once per transaction id over your profile's receipts, as in [progression.luau](../examples/snippets/progression.luau):

```luau
local levels = Progression.levels.levels({
	curve = { id = "curve-a", maxLevel = 3, rows = rows },
	curveId = "curve-a",
	maxLevel = 3,
})
local transactions = Progression.fingerprinted_transactions.create(ledger)
local function grant(value: Profile): (Profile?, string?)
	return levels.awardXp(value, reward.xp), nil
end
local granted = transactions.commit(profile, "reward-1", reward, grant)
assert(granted.outcome == "committed" and granted.state.xp == 110 and granted.state.level == 2)
local replayed = transactions.commit(granted.state, "reward-1", reward, grant)
assert(replayed.outcome == "replayed" and replayed.state.xp == 110)
local changed = transactions.commit(granted.state, "reward-1", { xp = 500 }, grant)
assert(changed.outcome == "rejected" and changed.reason == "transaction_conflict")
```

### State shape

Each component has its own saved shape: talent ranks/loadouts, consumable channels/buffs, death records, actionbar slots, event ledgers, seasonal tracks and settlement receipts.

Types and configuration are exported from [src/core/progression/init.luau](../src/core/progression/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [actionbar](../src/core/progression/actionbar.luau) | `actionbar`; `actionbar(config)` returns `apply`, `assign`, `clear`, `contextFor`, `copy`, `decodeWire`, `default`, `effective`, `encodeWire`, `itemAction`, `itemId`, `layerEntries`, `normalize`, `placed`, `project`, `resolvePress`, `slotFor`, `swap` and the constants `BAR_COUNT`, `BAR_SIZE`, `MAX_WIRE_BYTES` and `SLOT_COUNT` | `State`, `Context`, `Layout`, `Intent`, `Config` |
| [achievements](../src/core/progression/achievements.luau) | `empty`, `rules`; the rules return the operations listed under [achievements](#achievements) | `Criterion`, `Achievement`, `Config`, `Record`, `Outcome`, `Progress`, `Row`, `Projection` |
| [consumables](../src/core/progression/consumables.luau) | `create`; `create(config)` returns `activeStats`, `advance`, `begin`, `copy`, `eligibility`, `interrupt`, `interruptActor`, `item`, `register`, `registerAll` | `Buff`, `Item`, `Channel`, `ActiveBuff`, `State`, `Actor`, `ActorView`, `Mob`, `Config` |
| [grants](../src/core/progression/grants.luau) | `grants`, `trainedKit`; `grants(config)` returns `compileProductionRegistry`, `forClass`, `gateFor`, `grantedIds`, `indexOf`, `isGranted`, `problemsFor`, `problemsForClassSchema` and the constants `CLASS_KITS`, `MAX_LEVEL` and `SLOT_COUNT` | `Grant`, `GrantIndex`, `ProductionRegistry`, `ProductionRegistryResult`, `Config`, `Lesson` |
| [hearth](../src/core/progression/hearth.luau) | `hearth`; `hearth(config)` returns `arrived`, `bind`, `destination`, `hearth`, `homeZone`, `normalize` | `Destination`, `Bind`, `State`, `BoundState`, `Config` |
| [hearth-host](../src/core/progression/hearth-host.luau) | `new`, `debounce`; hosts return `bind`, `hearth`, `resume`, `status`, `recover`, `forget` | `Point`, `Anchor`, `Observation`, `Status`, `Rules`, `Dependencies`, `Host` |
| [levels](../src/core/progression/levels.luau) | `levels`; `levels(config)` returns `awardXp`, `levelForXp`, `resolveLevel`, `rewardProjection`, `snapshotFromValues`, `validateCurve`, `xpBracket`, `xpForLevel` and the constant `MAX_LEVEL` | `CurveRow`, `Curve`, `Config`, `Progression`, `Snapshot`, `RewardProjection` |
| [recovery](../src/core/progression/recovery.luau) | `recovery`; `recovery(config)` returns `anchorPosition`, `anchoredLastPosition`, `decodeEcho`, `die`, `echoDistance`, `encodeEcho`, `lowHealth`, `recover`, `release` | `Point`, `Cost`, `Death`, `Position`, `AnchoredPosition`, `Config` |
| [reputation](../src/core/progression/reputation.luau) | `create`; `create(config)` returns `apply`, `emptyState`, `pointsFor`, `projectEvent`, `projectLadder`, `projectState`, `rankFor`, `standings` | `EventKind`, `Event`, `State`, `ApplyResult`, `Ladder`, `Standing`, `Config` |
| [season](../src/core/progression/season.luau) | `season`; `season(config)` returns `apply`, `claim`, `claimIn`, `definition`, `emptyState`, `projectState`, `projectTracks`, `projection`, `projectionIn`, `recordIn` | `Event`, `State`, `Result`, `PlaySource`, `Objective`, `Reward`, `AuthoredDefinition`, `Definition`, `ProjectionObjective`, `Projection`, `Config` |
| [settlement](../src/core/progression/settlement.luau) | `settlement`, `rewardQueue`; `settlement(config)` returns `applyPersonalReward`, `emptyRewardHistory`; `rewardQueue(deps)` returns `drain`, `settled`, `stage` | `RewardReceipt`, `RewardHistory`, `RewardRequest`, `RewardGrant`, `RewardApplied`, `RewardRejected`, `RewardResult`, `GrantResult`, `Config`, `QueueNotice`, `QueueConfig` |
| [standing-credit](../src/core/progression/standing-credit.luau) | `create`; `create(config)` returns `accrue`, `flush`, `pending`, `recoverNext`, `retire`, `seed`, `settle`, `total`, `writeReady` | `Outcome`, `Config` |
| [talent-ranks](../src/core/progression/talent-ranks.luau) | `FULL_RANK`, `INVALID_STATE`, `NO_POINTS`, `TIER_LOCKED`, `UNKNOWN_TALENT`, `addRank`, `availablePoints`, `bucketOf`, `rankRefusal`, `respecRole`, `spendByLine`, `spentPoints`, `stateProblem`, `specForRole` | `Loadout`, `Result`, `Node`, `Tier`, `Line`, `Spec`, `Bucket`, `RoleReason` |
| [talents](../src/core/progression/talents.luau) | `change`, `decodeIntent`, `default`, `fromLoadout`, `rules`, `toLoadout`; `rules(runtimeClass, compile)` returns `load`, `normalize` | `State`, `Loadout`, `Intent`, `Result` |
| [tracking](../src/core/progression/tracking.luau) | `tracking`; `tracking(config)` returns `canTrack` | `Config` |
| [transactions](../src/core/progression/transactions.luau) | `transactions`; `transactions(config)` returns `commit`, `isRecorded`, `ledgerKey`, `recordedKeys` and the constants `LEDGER_PREFIX`, `MAX_RECORDS`, `MAX_TRANSACTION_ID` and `Reason` | `CollectionSet`, `Outcome`, `Result`, `Config` |
| [fingerprinted-transactions](../src/core/progression/fingerprinted-transactions.luau) | `create`, `createWithReceipts`, `fingerprint`; both factories return `commit` | `Bounds`, `Receipts`, `ReceiptCodec`, `ReceiptConfig`, `Result`, `Config` |

`grants.trainedKit(roster, level)` returns eligible ability IDs ordered by unlock level and ID, plus a rank-one map. The supplied lesson roster keeps its original order.

`talent_ranks.specForRole(specs, role)` returns the unique borrowed full specification, preserving
the caller's enriched spec type and nested fields. It returns `nil, "unknown role"` when absent and
`nil, "ambiguous role"` when multiple specs match. `RoleReason` names those two refusals. Lookup
does not mutate the catalog; correcting a catalog permits a subsequent lookup. Rank and respec
operations use this same lookup. Run
`lute run tools/gate.luau --only specs --file src/core/progression/talent-ranks.verify.luau`.

`fingerprinted_transactions.create` supplies bounded payload receipts alongside the existing boolean
`transactions` API. `fingerprint` produces an exact canonical encoding, with typed keys, sorted table
keys and explicit depth, total-entry and byte limits. It refuses cycles, metatables, non-finite numbers
and non-data values. The encoding is the fingerprint; it has no hash collision risk.
`commit` copies the profile before the effect, stores the fingerprint on success, replays identical
payloads without calling the effect and refuses changed payloads with `transaction_conflict`.
Effect refusal leaves the original available for retry. Full receipt sets refuse new IDs without
eviction; the consumer owns receipt retirement and its replay horizon. Supply owned profile copies
and install the returned profile atomically. Persist receipts with the affected fields.
`Config.fingerprint(payload)` optionally supplies a validated canonical encoding and refusal reason.
Nonempty encodings are stored verbatim; nil, empty encodings and encoder exceptions refuse the payload.
Without it, `bounds` is required and the existing tagged canonical encoder is used unchanged.
Omit `maxTransactionId` or `maxRecords` to disable that ceiling; IDs must still be nonempty.
Existing configured ceilings retain their behavior.

`createWithReceipts(config, codec)` supports existing receipt shapes through `ReceiptConfig<T, R>`
and `ReceiptCodec<R>`. `codec.fingerprint(receipt)` reads its canonical string and
`codec.create(stamp)` constructs a new receipt. Existing receipts remain untouched. The original
`create(config)` retains string receipts and accepts the same optional encoder and ceilings.
Receipt codecs own shape validation and must return detached new receipts.

Run `lute run tools/gate.luau --only specs --file src/core/progression/fingerprinted-transactions.verify.luau`.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply curves, class/resource/admission policy, catalogs, numeric/time bounds and pure account/profile projectors. Standing-credit coordinates injected authority/readiness/write callbacks.

Use `hearth_host.new` to run bind and hearth for live players over the configured `hearth` rules. Supply
the subject, session context, saved record and body readers, `admit` for item or character refusals, `travel` and
`withTravel` to read and replace the saved travel value, and `update` and `save` for the durable write.
Supply `observe` for
the body's position, life and combat state, and optional `restriction` for game refusals such as instance exits,
optional `departsFrom` for zones that may hearth across zones. Supply `anchor`, `place` and `depart` for arrival and
cross-zone travel, `clock`, optional `resumes` to accept a rejoined lease, and optional `notify` for player notices.
The saved travel value stores `hearthReadyAt`, so `clock` must be wall time comparable across servers and restarts; see [shared time](#shared-time).
Each request runs once per subject at a time; a failed save rolls the travel value back and a thrown host operation
reports `request_failed`. Call `resume` after a cross-zone arrival, `recover` when a departure must be undone and
`forget` when the subject leaves. See the [hearth host specification](../src/core/progression/hearth-host.verify.luau).

Use `settlement.rewardQueue` when several participants earn a reward from one event.
Stage every eligible member before draining. Call the supplied confirmation inside the accepted
profile update, passing the lockout result. The queue retries unconfirmed claims and saves them in
claim-key order. For a released profile, supply its durable release readback. `settled(eventId)`
reports that every staged claim for the event has left the save queue. Delivery can still be pending.
The host enumerates persisted entitlements for current members and commits each grant idempotently.
The queue calls the reward notification only after that commit succeeds. It suppresses repeated
failure notices for each outstanding claim or delivery, and ignores overlapping drains. See the
[settlement specification](../src/core/progression/settlement.verify.luau).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/progression/actionbar.verify.luau --name "skips malformed and unearned loadout rows while retaining valid entries"
```

The [executable specification](../src/core/progression/actionbar.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: skips malformed and unearned loadout rows while retaining valid entries.

### Invariants

Refused transitions preserve caller state. Talent budgets and tier gates hold. Recovery deadlines do not pay twice. Personal grants must agree with both settlement ledgers.
The `levels` module table and every `levels(config)` result are frozen; the configuration and its curve are not.

### Achievements

`achievements` counts tracked statistics for one player and unlocks catalog entries when their criteria are
met. It holds rules only. The game supplies the catalog, the events and their receipt IDs, and grants any reward.

`achievements.rules(config)` takes a `catalog` keyed by achievement ID, `maxAchievements`, `maxCounter`,
`maxReceipts`, and optional `order` and `ignoreUnknown`. Each achievement has `criteria`, a list of
`{ key, threshold }`, and optional `points`, `requires` and `hidden`. Every criterion must be met.
`requires` lists achievements that must unlock first. An achievement with no criteria needs a prerequisite.
`order` lists every ID once and sets the catalog order. Without it the order is by ID.
`maxAchievements` bounds the catalog. It also bounds the unlocks one record may hold for achievements the
catalog does not list. `maxCounter` is where `record` and `set` stop raising a counter and the largest
threshold. An achievement has at most 32 criteria.
`maxReceipts` bounds the stored receipt IDs and is at most 4096. IDs and keys are at most 128 bytes.
Invalid configuration raises, including an unknown prerequisite and a prerequisite cycle.

| Operation | Result |
| --- | --- |
| `empty()` | A frozen record with no counters, unlocks or receipts. |
| `copy(raw)` | `(Record?, reason?)`. Admits stored data into a new frozen record. Refuses `record_invalid`, `counter_invalid`, `counters_full`, `unlocked_invalid`, `unlocked_full` or `receipts_invalid`. |
| `prune(record)` | A new frozen record without the counters the catalog does not track and the unlocks it does not list. Receipt IDs are kept. |
| `record(record, key, amount, receiptId)` | `(Outcome?, reason?)`. Adds a whole `amount` of at least 1 to a counter, once per receipt ID. |
| `set(record, key, value, receiptId)` | `(Outcome?, reason?)`. Raises a counter to `value`. A lower value changes nothing. |
| `project(record)` | A `Projection` with `rows` in catalog order, `points`, `possible`, `unlocked` and `total`. |
| `points(record)` | The points of every unlocked achievement in the catalog. |

A `Record` is `{ counters, unlocked, receipts }`. `unlocked` maps an achievement ID to the receipt ID that
unlocked it. An `Outcome` is `{ record, unlocked, replayed, applied }`. `unlocked` lists the achievements
this event unlocked, in catalog order, including any that a new unlock made available. `applied` is the
amount the counter rose. A receipt ID already in `receipts` returns `replayed = true` and an equal record.
`set` does not store its receipt ID, because repeating it changes nothing.

`record` and `set` refuse `receipt_invalid` and `key_unknown`. `record` refuses `amount_invalid` and `set`
refuses `value_invalid`. With `ignoreUnknown = true` an unknown key returns an equal record with `applied = 0`.
A key is known when a criterion names it.

A projected `Row` has `id`, `masked`, `hidden`, `unlocked`, `available`, `receiptId`, `points` and `criteria`
with `key`, `value`, `threshold` and `met`. `available` says the prerequisites are unlocked. A hidden
achievement that is still locked is masked: its row has no `id`, no criteria and 0 points, and `possible`
leaves its points out.

`copy` keeps counters for keys the catalog does not track and unlocks for achievements it does not list.
`record` and `set` carry them into every record they return. `points` and `project` read only the catalog,
so an unlisted unlock adds no points and no row. A server with an older catalog can load and save a record
without losing what a newer catalog earned.

`copy` refuses `unlocked_full` when a record holds more than `maxAchievements` unlisted unlocks. It refuses
`counters_full` when a record holds more than 32 × `maxAchievements` untracked counters. Listed unlocks and
tracked counters do not count toward these bounds. `record` and `set` add only those, so a record that `copy`
admitted is admitted again after any operation. A malformed entry is reported before a full record.

`copy` drops a counter of 0 and keeps a counter above `maxCounter` as stored. It keeps the newest
`maxReceipts` receipt IDs. Only `prune` drops untracked counters and unlisted unlocks.
An older catalog keeps what it does not know, as in [progression-achievements.luau](../examples/snippets/progression-achievements.luau):

```luau
local older = Progression.achievements.rules({
	catalog = { miner = { criteria = { { key = "copper_ore", threshold = 3 } }, points = 5 } },
	maxAchievements = 16,
	maxCounter = 1000000,
	maxReceipts = 32,
})
local loaded = assert(older.copy(second.record))
local saved = assert(older.record(loaded, "copper_ore", 1, "event-3")).record
local returned = assert(achievements.copy(saved))

assert(loaded.unlocked.veteran == "event-2" and older.points(loaded) == 5 and #older.project(loaded).rows == 1)
assert(returned.unlocked.veteran == "event-2" and achievements.points(returned) == 15)
assert(older.prune(loaded).unlocked.veteran == nil and older.prune(loaded).unlocked.miner == "event-1")
```

#### Required host operations

Supply one stable receipt ID per counted event and each player's stored record. Decode a stored record with
`copy`. Save the returned record and grant rewards for `Outcome.unlocked` under one storage authority.
An achievement removed from the catalog keeps its unlock in stored records until the game calls `prune`.
Call `prune` only when no running server still lists what it drops. Leave room in `maxAchievements` for the
achievements another release adds or retires.

#### Invariants

- No operation mutates a configuration or a record. Returned values are new and frozen.
- An event with a stored receipt ID counts once and unlocks once.
- A replay older than the newest `maxReceipts` events counts again. Size the window for the game's retries.
- `record` and `set` never raise a counter past `maxCounter`. No operation lowers a counter.
- `copy`, `record` and `set` keep untracked counters and unlisted unlocks unchanged. `points` and `project`
  ignore them. Only `prune` removes them, and it removes nothing the catalog knows.
- An unlock is never taken back by `copy`, `record` or `set`.
- An achievement unlocks only after every prerequisite. A newly added achievement whose criteria are already
  met unlocks on the next applied event.
- Rows and unlock lists follow the catalog order.

This fragment is from [progression-achievements.luau](../examples/snippets/progression-achievements.luau):

```luau
local Progression = require("@play/src/core/progression")
local achievements = Progression.achievements.rules({
	catalog = {
		miner = { criteria = { { key = "copper_ore", threshold = 3 } }, points = 5 },
		veteran = { criteria = { { key = "copper_ore", threshold = 5 } }, points = 10, requires = { "miner" } },
	},
	maxAchievements = 16,
	maxCounter = 1000000,
	maxReceipts = 32,
})
local first = assert(achievements.record(achievements.empty(), "copper_ore", 3, "event-1"))
local replay = assert(achievements.record(first.record, "copper_ore", 3, "event-1"))
local second = assert(achievements.record(replay.record, "copper_ore", 2, "event-2"))
local view = achievements.project(second.record)
```

Run the [achievements specification](../src/core/progression/achievements.verify.luau) with:

```sh
lute run tools/gate.luau --file src/core/progression/achievements.verify.luau
```

It exercises the threshold boundary, multiple criteria, prerequisites and cascades, catalog order, replayed
receipts, the receipt window, saturation, absolute stats, every refusal, ignored keys, the projection and
hidden masking, stored-data admission, invalid configuration and purity.

## quest

Index declarative objectives and coordinate saved journals, quest progress projections, runs and claims.

Declare objective kinds, index your quests and route a gameplay event to the objectives it credits, as in [quest.luau](../examples/snippets/quest.luau):

```luau
local catalog = Quest.objectives.catalog({
	order = { "kill", "collect" },
	kinds = {
		kill = { event = "mob_killed", required = { "mobId" } },
		collect = { event = "item_collected", required = { "itemId" }, targetIdField = "itemId" },
	},
})
local index = Quest.index.index({ catalog = catalog, quests = quests })
local credited = index.bindingsForEvent({ kind = "mob_killed", targets = { mobId = "mob-a" } })
assert(#credited == 1 and credited[1].questId == "quest-a" and credited[1].objectiveId == "slay")
assert(#index.bindingsForEvent({ kind = "mob_killed", targets = { mobId = "mob-b" } }) == 0)
local sources = index.byTarget("item_collected", "itemId")
assert(sources.copper_ore[1].objectiveId == "gather")
```

### State shape

`Objective`, `Binding` and `Event` describe matching; counters hold completions; run `RunState` holds members/phases/history; claims retain invitation and replacement identity.
Journal `Record` holds an exact version, zone/character identity, quest status/step/count maps and semantic
event receipt identities. Its parser copies admitted maps and applies configured bounds and vocabulary.

Types and configuration are exported from [src/core/quest/init.luau](../src/core/quest/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [claims](../src/core/quest/claims.luau) | `claims`; `claims(config)` returns `carrierFor`, `claimTransform`, `closeTransform`, `createTransform`, `inviteReplacementTransform`, `isReservedServer`, `newRecord`, `readRecord`, `readReplacementIdentity`, `rejoinTarget`, `renewTransform`, `replaceRosterTransform`, `retryDelaysSec`, `runKey`, `serverKey`, `teleportData`, `userKey`, `validRecord`, `writeThroughTransform` | `Invitation`, `ReplacementIdentity`, `Member`, `Record`, `Target`, `Transform`, `Config` |
| [counter](../src/core/quest/counter.luau) | `counter`; `counter(config)` returns `count`, `label`, `questIdFromMarkerName` | `Band`, `Counts`, `Config` |
| [index](../src/core/quest/index.luau) | `index`; `index(config)` returns `bindingsForEvent`, `byTarget`, `objectiveBindings` | `Config`, `TargetBinding` |
| [journal](../src/core/quest/journal.luau) | `journal` configures creation, decoding, bounded copying, saved-quest conversion and identity keys | `QuestProgress`, `Record`, `Config`, `API` |
| [lifecycle](../src/core/quest/lifecycle.luau) | `lifecycle`; `lifecycle(config)` returns `bindingForObjective`, `projectObjective`, `validateObjective` and the supplied `catalog` | `Objective`, `Binding`, `Event`, `Quest`, `Problem`, `Config` |
| [lockout](../src/core/quest/lockout.luau) | `empty`, `rules`, `window`; the rules return the operations listed under [lockouts](#lockouts-and-reset-periods) | `Calendar`, `Schedule`, `Activity`, `Config`, `Entry`, `Record`, `Scope`, `Window`, `Status`, `Subject`, `Request`, `Admitted`, `Refused`, `Admission` |
| [markers](../src/core/quest/markers.luau) | `markers`; `markers(config)` returns `colorForState`, `isActionable`, `shownState`, `stateForEntry`, `stateForGiver` | `QuestStatus`, `MarkerState`, `QuestEntry`, `Config` |
| [objectives](../src/core/quest/objectives.luau) | `absorbDefeats`, `catalog`, `nextRoom`, `projectedRoom`, `resumeRooms`; `catalog(config)` returns `binding`, `bindings`, `bindingsFor`, `contract`, `eventOf`, `events`, `kinds`, `known`, `matches`, `targetsOf`, `validate` | `Targets`, `KindSpec`, `Objective`, `Quest`, `Event`, `Binding`, `Problem`, `EventContract`, `Aliases`, `Config`, `Catalog`, `RoomProgress`, `Placement`, `RoomStep`, `RunProjection` |
| [progress](../src/core/quest/progress.luau) | `progress` configures admission, prerequisites, exclusive paths, objective lookup, ordered counts and replay status | `QuestProgress`, `Rule`, `Branch`, `Statuses`, `ObjectiveView`, `QuestView`, `ActorView`, `ContentView`, `Config`, `API` |
| [rotation](../src/core/quest/rotation.luau) | `empty`, `pick`, `rules`; the rules return the operations listed under [rotations](#periodic-quest-rotations) | `Calendar`, `Schedule`, `Window`, `Pick`, `Index`, `Pool`, `Config`, `Offers`, `Record`, `Roll` |
| [run](../src/core/quest/run.luau) | `encounters`, `newTracker`, `run`, `sharedCycle`; `run(config)` returns `transition`, `projectRunState` and the table `Reason`; `encounters(config)` returns `addSpawns`, `advance`, `calledSpawns`, `enterRoom`, `observe`, `reachedCheckpoint`, `waveSpawns`; `sharedCycle(config)` returns `callDue`, `moved`, `occupiedRetreat`, `presenceActive`, `repopulation`, `respawnAt`, `rollCount` | `Package`, `RunStatus`, `Member`, `RunState`, `StartEvent`, `CompletePhaseEvent`, `MemberEvent`, `WipeEvent`, `Event`, `Recovery`, `TransitionApplied`, `TransitionRejected`, `TransitionResult`, `Core`, `Config`, `Tracker`, `WaveReading`, `WaveRoom`, `WaveConfig`, `Decision`, `Health`, `Reinforcement`, `Repopulation`, `Retreat`, `CycleConfig` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply objective kinds/targets, quest definitions, level/marker policy, package/run admission and claim transforms. The game installs actor progress and persists rewards.
Journals additionally need the current saved version, bounds, status vocabulary, receipt status and literal
namespace plus semantic-event identity policy. The game owns the known quest catalog, leases, schema migration,
authoritative installation, storage keys and ordered persistence. Journal parsing does not write storage.

`storageQuests(record, knownQuestIds?)` and `fromStorageQuests(zoneId, characterId, stored, knownQuestIds?, repair?)`
apply one shared rule set. `storageQuests` refuses every journal that `fromStorageQuests` would refuse, so a
journal it returns always loads back. Both refuse `quest_progress_counts_missing:<questId>` for a claimable
status at a step above 0 with no counts or with empty counts. `storageQuests` refuses
`reserved_quest_id:<questId>` for a quest ID that starts with the event prefix. Both refuse
`unknown_quest_id:<questId>` when `knownQuestIds` is given and does not hold `true` for the ID. When several
quests are refused, the reason names the first in ID order.

`repair` is `(questId, progress) -> counts?`. `fromStorageQuests` calls it once for each stored quest that
lacks its counts, in ID order, with a frozen `{ status, step }`. The returned counts pass the same bounds as
stored counts and fill the returned record. `nil` or an empty table keeps
`quest_progress_counts_missing:<questId>`. Invalid counts refuse `counts_not_a_table:<questId>`,
`too_many_counts:<questId>` or `invalid_objective_count:<questId>`. Without `repair` the refusal stays.
The journal never guesses counts.

Progress uses four typed content/quest/objective/actor projections, a realm-admission policy and six status
names. Definitions and objectives remain generic: lookups return their original game types. Metadata
projections must be pure and stable during a reducer call. Keep content layout, realm/class catalogs,
rewards, objective/spatial policy and authoritative state installation in the game. Align the six progress
statuses with the journal's admitted vocabulary.

`reconcileOrdered` updates the progress map supplied by the actor projection. Call it with a draft owned
by the authoritative reducer. Other progress operations query that state and do not reserve or install it.

Use `run.encounters` to drive an encounter from authoritative mob readings. Supply the room
projection, spawn constructors, identity functions, call limits and checkpoint radius.
`enterRoom` starts the attempt. A missing reading keeps an enemy pending. A new successful
cast sequence can add reinforcements. `advance` emits calls first, installs the observed tracker,
then installs and emits any next wave or boss adds. A true return signals room completion.
At a checkpoint, `advance` samples member positions and uses horizontal distance. In combat, it reads each tracked mob by instance ID. `run.sharedCycle` supplies timed repopulation,
presence and reinforcement rules for shared rooms. Occupied rooms get a fresh warning when
they clear or reach the configured delay cap. The [run specification](../src/core/quest/run.verify.luau)
exercises both encounter models.

Use `objectives.nextRoom` with the host's room order and name projection. It returns the first
room with unfinished packs, the boss step after all required packs clear, or the return step
after a boss defeat. `resumeRooms` copies recorded defeats for the same character and cycle.
`absorbDefeats` merges newly observed defeat keys into that copy. `projectedRoom` selects the
active phase or the completed run's entrance. The host supplies waypoint positions and text.
See the [objective specification](../src/core/quest/objectives.verify.luau).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/quest/counter.verify.luau --name "counts level-eligible quests and turned-in completions"
```

The [executable specification](../src/core/quest/counter.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: counts level-eligible quests and turned-in completions.

Run the [journal fixture](../src/core/quest/journal.verify.luau) with:

```sh
lute run tools/gate.luau --file src/core/quest/journal.verify.luau
```

It uses version seven, a three-record budget, a two-status vocabulary and a namespace containing a pattern
character to prove literal receipt separation, round trips, copied state and strict recovery validation.
It also proves that every journal it stores loads back, that an unloadable journal is refused before it is
stored and that repair uses only the counts the caller supplies.

The [progress fixture](../src/core/quest/progress.verify.luau) uses a different model layout and status
vocabulary. Run it with:

```sh
lute run tools/gate.luau --file src/core/quest/progress.verify.luau
```

It exercises original-definition identity, domain/class/level admission, all/any prerequisites, replay
claims, ordered draft reconciliation and malformed/conflicting exclusive paths.

### Invariants

Objective metadata cannot become unintended event targets. Bindings retain authored order. Accepted phases replay safely; conflicting phase identities refuse.
Saved journals refuse unsupported versions, malformed counts, unknown quests and over-budget records.
Semantic receipts have a separate validated shape. A step above 0 in a claimable status requires objective
counts, when a journal is stored and when it is loaded. A journal that `storageQuests` returns loads back through
`fromStorageQuests` with the same `knownQuestIds`. A quest ID never starts with the event prefix in storage.
The `counter`, `index` and `lifecycle` module tables and their factory results are frozen.
`lifecycle(config).catalog` is the caller's own catalog table, returned as supplied and never frozen by Play.
Quest admission requires known matching realms, current eligibility, satisfied prerequisites, a compatible
exclusive path and no existing progress. Ordered reconciliation advances only the completed prefix and
preserves replay identity. Conflicting or incomplete branch metadata fails closed.

### Lockouts and reset periods

`lockout` limits how many distinct runs of an activity a character or a party may enter in one period.
It answers whether a roster may enter, who is locked and when entry opens again. It holds rules only.
The game supplies activities, limits, periods, the clock and any calendar. Every operation takes `now` in seconds.
Entries store their period, so `now` must be wall time comparable across servers and restarts; see [shared time](#shared-time).

A `Schedule` is either a fixed period `{ length, offset }` or `{ calendar }`. A day is `length = 86400` and a
week is `length = 604800`; `offset` places the reset instant. A period runs from its start up to, but not
including, its reset. `calendar(now)` returns `(periodStart, nextReset)` for irregular periods.
`lockout.window(schedule, now)` returns a frozen `{ periodStart, resetsAt }`. It returns `nil, "clock_invalid"` for a
non-finite clock, and for a clock too large to place inside a fixed period. A calendar answer that is not finite or does not hold `periodStart <= now < nextReset`
is refused with `calendar_invalid`.

`lockout.rules(config)` takes `activities` keyed by ID, optional shared `schedules` keyed by ID, `maxEntries`
and `maxRuns`. Each activity names exactly one of `schedule` or `scheduleId`, a whole `limit` of at least 1
and an optional `partyLimit`. `maxEntries` bounds the activities stored in one record. `maxRuns` bounds the
run IDs in one entry and every limit. IDs are at most 128 bytes. Invalid configuration raises.

| Operation | Result |
| --- | --- |
| `empty()` | A frozen record with no entries. |
| `copy(raw)` | `(Record?, reason?)`. Admits stored data into a new frozen record. Refuses `record_invalid`, `entry_invalid` or `entries_full`. |
| `prune(record, now)` | A new frozen record without lapsed entries and emptied entries. A live entry is kept even when the rules no longer know its activity. A clock that is not finite lapses no entry. |
| `window(activityId, now)` | `(Window?, reason?)` for a configured activity. |
| `status(record, activityId, runId?, now, scope?)` | `(Status?, reason?)` with `used`, `limit`, `remaining`, `periodStart`, `resetsAt` and `saved` for `runId`. Pass `nil` as `runId` to ask about no run. |
| `admit(request)` | `Admitted` or `Refused`. Reads records and never spends. |
| `commit(record, activityId, runId, now, scope?)` | `(Record?, reason?)`. Counts the run once in the entry's period. |
| `release(record, activityId, runId, now)` | `(Record?, reason?)`. Takes one run ID out of the entry, for a run that never started. |

Every operation takes its arguments in one order: record, activity ID, run ID, `now`, scope.
Every returned window, status and admission is frozen.

A `Record` is `{ entries = { [activityId] = { periodStart, resetsAt, runIds } } }`. Keep one per subject: a character
or a party. An entry keeps the period it was stamped with. `periodStart` and `resetsAt` come from the schedule at the
first commit of that period. An entry with no run IDs counts as absent.
`scope` is `"character"` by default and uses `limit`; `"party"` uses `partyLimit`.
A party operation on an activity without a party limit is refused with `party_unlimited`.

An entry is live from its `periodStart` until `now` reaches its `resetsAt`, whatever the schedule now says.
Moving `offset`, changing `length` or editing a calendar never reopens or shortens a live entry.
The first commit after an entry lapses stamps a new entry from the current schedule.
So the first period after a schedule change can be shorter than a full period.

A clock earlier than an entry's `periodStart` is refused with `period_ahead`, and nothing changes.
`status`, `commit`, `release` and `admit` refuse it, and `prune` keeps the entry.
This protects a newer period from a clock that stepped back and from a server that runs behind.
`commit` and `admit` still accept a run the entry already names, because that changes nothing.

A subject that holds the run ID is admitted without spending, in any period.
This covers a run that crosses the reset. The lapsed entry still names the run.
`admit` lists no spend for that subject, `commit` of that run returns an equal record and `status` reports
`saved = true`. `saved` is true whenever the subject's entry names `runId`, live or lapsed.
A lapsed entry counts nothing toward other runs: `used` is 0 and another run starts a new entry.
The subject's first commit of another run replaces the lapsed entry. `prune` drops it, and so does a commit into a
full record. After that the old run counts as a new run.
`release` of a run named by a lapsed entry takes that run out and keeps the rest.

`admit` takes `activityId`, `runId`, `now`, a `roster` of subject IDs in the caller's order, `members` records
keyed by subject ID and `party = { id, record }`. `party` is required when the activity has a `partyLimit`.
A request without it is refused with `party_missing` before any member is checked.
`party` is ignored when the activity has no `partyLimit`.
`admit` checks the members in roster order, then the party.
A refusal carries `reason`, the first refused `subjectId` and `resetsAt` when the period is known.
For `locked`, `party_locked` and `period_ahead`, `resetsAt` is the reset of the refused subject's own entry.
For the other reasons it is the schedule's next reset.
Reasons are `run_invalid`, `activity_unknown`, `clock_invalid`, `calendar_invalid`, `roster_invalid`,
`party_missing`, `member_missing`, `locked`, `party_locked`, `period_ahead` and `entries_full`.
A subject that already holds the run ID is admitted without spending.
An admission lists `spends`, the roster IDs that still need a commit, and `partySpends`.
Its `periodStart` and `resetsAt` are the schedule's period for `now`.

`commit` refuses `locked` when the limit of a live entry is spent, and `period_ahead` when the entry is stamped
ahead of `now`. It refuses `entries_full` when a new entry would pass `maxEntries` after lapsed entries are dropped.
That sweep drops only lapsed and emptied entries, as `prune` does.
It also refuses `run_invalid`, `activity_unknown`, `clock_invalid`, `calendar_invalid` and `party_unlimited`.
`status` refuses `activity_unknown`, `party_unlimited`, `clock_invalid`, `calendar_invalid` and `period_ahead`.
`release` refuses `activity_unknown`, `clock_invalid`, `calendar_invalid` and `period_ahead`.
`copy` refuses an entry without a finite `periodStart` and a later finite `resetsAt` with `entry_invalid`.

#### Required host operations

Supply a server clock in seconds, one stable run ID per run, the roster order and each subject's stored record.
Decode every stored record with `copy` before use. Commit each ID in `spends`, and the party record when
`partySpends` is true, then save those records under the game's own storage authority.
Admission and commit are separate steps. Serialize them per subject, or commit inside the atomic store transform
and treat a commit refusal as the final answer. Release a committed entry only for a run that never started.
A calendar must be pure and must return the same period for every instant inside it.
Use one server clock for every operation on a record. A clock that runs ahead lapses entries early and stamps
new ones in a later period; honest servers then answer `period_ahead` until their clocks reach that period.
Call `prune` only when the subject can no longer be inside a run from a lapsed period.

#### Invariants

- No operation mutates a record it is given. Returned records are new and frozen.
- A run ID counts at most once per subject and period. Replaying a commit or a release changes nothing.
- A lapsed entry counts as unused and still admits the runs it names. The first commit of another run replaces it.
- No operation erases, reopens or adds to an entry stamped ahead of `now`.
- A schedule change never reopens or shortens a live entry.
- `prune` and the sweep of a full record drop only lapsed and emptied entries, never a live one.
- A refusal for a spent limit names the first locked subject in roster order and the reset instant.
- A record never holds more than `maxEntries` entries or more than `maxRuns` run IDs in one entry.
- A lowered limit keeps stored runs: `remaining` is never negative and entry stays refused until the reset.

This fragment is from [quest-lockout.luau](../examples/snippets/quest-lockout.luau):

```luau
local Quest = require("@play/src/core/quest")
local lockout = Quest.lockout.rules({
	activities = { hall = { schedule = { length = 86400, offset = 3600 }, limit = 1 } },
	maxEntries = 8,
	maxRuns = 4,
})
local roster = { "actor-a" }
local saved = { ["actor-a"] = lockout.empty() }
local first = lockout.admit({ activityId = "hall", runId = "run-1", now = 90000, roster = roster, members = saved })
assert(first.ok and first.spends[1] == "actor-a")
saved["actor-a"] = assert(lockout.commit(saved["actor-a"], "hall", "run-1", 90000))
local second = lockout.admit({ activityId = "hall", runId = "run-2", now = 90001, roster = roster, members = saved })
assert(not second.ok and second.reason == "locked" and second.subjectId == "actor-a")
assert(second.resetsAt == 176400)
```

The same file goes on to a run that crosses the reset and to a clock that runs behind, in [quest-lockout.luau](../examples/snippets/quest-lockout.luau):

```luau
local again = lockout.admit({ activityId = "hall", runId = "run-1", now = 90001, roster = roster, members = saved })
assert(again.ok and #again.spends == 0)
local status = assert(lockout.status(saved["actor-a"], "hall", "run-1", 176400))
assert(status.used == 0 and status.remaining == 1 and status.resetsAt == 262800 and status.saved)
local rejoin = lockout.admit({ activityId = "hall", runId = "run-1", now = 176400, roster = roster, members = saved })
assert(rejoin.ok and #rejoin.spends == 0)
local _, behind = lockout.commit(saved["actor-a"], "hall", "run-2", 3600)
assert(behind == "period_ahead")
```

Run the [lockout specification](../src/core/quest/lockout.verify.luau) with:

```sh
lute run tools/gate.luau --file src/core/quest/lockout.verify.luau
```

It exercises period boundaries and offsets, calendars, oversized clocks, spending and refusals, lowered limits,
party records and a missing party record.
It also covers re-entry within a period and across a reset, an earlier clock, moved and shortened schedules,
replayed commits and releases, rollover and pruning.
Stored-data admission, the entry bound, frozen results, copied schedules and invalid configuration have cases too.

### Periodic quest rotations

`rotation` chooses which quests from each pool are on offer in a period, and tracks which of them a player
accepted, completed and claimed in that period. It decides eligibility only. Objective counting stays with
`counter` and `progress`. The game grants rewards. Every operation takes `now` in seconds.
Records store their period number and reset, so `now` must be wall time comparable across servers and restarts; see [shared time](#shared-time).

`rotation.rules(config)` takes a `seed`, a `schedule`, `pools` keyed by ID, `maxQuests`, and optional `cap`,
`index` and `pick`. The `schedule` is a lockout `Schedule`: a fixed period `{ length, offset }` or `{ calendar }`.
A week is `length = 604800`. A period runs from its start up to, but not including, its reset.
Each pool is `{ quests, count }` with `count` between 1 and the number of quests. A quest belongs to one pool.
`maxQuests` bounds the quest IDs in one record and the total offered in a period. `cap` limits completions in
one period. A calendar schedule needs `index(periodStart)`, which returns a whole period number that rises by
one each period. A fixed schedule numbers its periods from `offset`.
The period number is the identity of a period: offers and records are keyed by it.
`rules` copies the schedule and the pools, so a later edit of the configuration changes nothing.
IDs are at most 128 bytes. Invalid configuration raises.

| Operation | Result |
| --- | --- |
| `empty()` | A frozen record with no period. |
| `copy(raw)` | `(Record?, reason?)`. Admits stored data into a new frozen record. Refuses `record_invalid`, `quest_invalid` or `quests_full`. |
| `offers(now)` | `(Offers?, reason?)` with `period`, `periodStart`, `resetsAt`, `pools` of quest IDs keyed by pool ID, and `quests`, every offered ID. |
| `roll(record, now)` | `(Roll?, reason?)` with the `record` for the current period, `rolled`, `lapsed`, `abandoned`, `period`, `periodStart` and `resetsAt`. |
| `accept(record, questId, now)` | `(Record?, reason?)`. Adds a quest that is on offer now to `accepted`. |
| `complete(record, questId, now)` | `(Record?, reason?)`. Moves an accepted quest to `completed`. Reads the record, not the offer. |
| `claim(record, questId, now)` | `(Record?, reason?)`. Moves a completed quest to `claimed`. Reads the record, not the offer. |

The selection is a function of the seed, the pool ID, the pool's quests and `count`, and the period number only.
It does not depend on the order of `quests` in the configuration.
Each pool is dealt like a deck, `count` quests a period. A lap is `ceil(size / count)` periods.
Every lap offers every quest of the pool at least once, so every quest comes round within any two laps.

A pool with at least three times its `count` is shuffled afresh each lap.
When `count` does not divide the size, the last period of a lap fills up with quests from earlier in that lap.
A pool with fewer than three times its `count` turns through one seeded order, `count` quests at a time, and
wraps round.

A pool with at least twice its `count` never repeats a quest in the next period.
A pool with fewer than twice its `count` repeats exactly `2 * count - size` quests in the next period, the fewest
possible.
A pool of exactly twice its `count` alternates between its two halves, because nothing else avoids a repeat.
A pool whose `count` equals its size offers all of it.

`rotation.pick(seed, poolId, lap, slot)` is the default hash. It uses exact 32-bit integer arithmetic.
`lap` is the lap number, and 0 for the one order of a pool with fewer than three times its `count`.
A game may pass its own `pick`. It must return a whole number of at least 0 and be pure.
The selection is fixed. The specification holds golden offer lists, because a change would alter live offers.

A `Record` is `{ period, resetsAt, accepted, completed, claimed }`. `period` is the period number the lists
belong to. `resetsAt` is that period's reset when the record was rolled. A quest ID is in at most one list.
A record is current while the schedule gives its period number for `now`.
`roll` on a current record returns an equal record with `rolled = false`.
`roll` on an empty record, or on a record with an earlier period number, returns a fresh record with `rolled = true`.
`lapsed` lists completions that were never claimed. `abandoned` lists quests that were accepted and not completed.
`copy` refuses `record_invalid` for a record with only one of `period` and `resetsAt`, or with quests and neither.

A record with a later period number than the schedule gives is ahead.
While `now` is before the record's `resetsAt`, `roll` and every transition refuse `period_ahead` and change nothing.
This protects a newer record from a clock that stepped back and from a server that runs behind.
From the record's `resetsAt` on, `roll` replaces a record that is still ahead.
That happens only after the schedule was renumbered, and it bounds the wait to the record's own period.
Moving `offset` by less than one period shifts each period and keeps its number.
The record stays current for the moved period, so that period's quests cannot be claimed twice.

`accept`, `complete` and `claim` refuse `period_stale` when the record is empty or from an earlier period, and
`period_ahead` when it is ahead. Call `roll` after `period_stale`.
`accept` checks the record first and refuses `already_accepted` or `already_completed`.
Then it refuses `not_offered` when the quest is not on offer now, and `quests_full` at the bound.
`complete` and `claim` read the record only, never the current offer.
A quest accepted before its pool changed can still be completed and claimed in that period.
`complete` refuses `already_completed`, `not_accepted` and `cap_reached`.
`claim` refuses `already_claimed` and `not_completed`.
`offers`, `roll` and the transitions refuse `clock_invalid` or `calendar_invalid` for a bad clock or calendar.
They refuse `period_invalid` when `index` does not return a whole number in range.
`offers` and `accept` refuse `pick_invalid` for a bad `pick` result.
Every returned offers table, roll and record is frozen.

#### Required host operations

Supply a server clock in seconds and each player's stored record. Decode a stored record with `copy`.
Call `roll` before any transition, save the returned record, and settle `lapsed` under the game's own policy.
Call `complete` when the game's objective counting says the quest is done. Grant the reward and save the
claimed record under one storage authority.
Keep the seed, the pools and the schedule the same on every server, and use one server clock.
Changing a pool inside a period changes that period's offers for the pool.
Quests already accepted stay completable and claimable until the reset.
Keep period numbers rising. A schedule change that lowers them holds records ahead until their stored reset.

#### Invariants

- No operation mutates a configuration, a record or an offer. Returned values are new and frozen.
- The same seed, pools, schedule and instant give the same offers on every server.
- Every instant of a period gives the same offers. The next period starts exactly at `resetsAt`.
- A quest is accepted, completed and claimed at most once per period, in that order.
- A record never holds more than `maxQuests` quest IDs. Completions in a period never pass `cap`.
- Every quest of a pool is offered at least once in any two consecutive laps of `ceil(size / count)` periods.
- No operation erases a record that is ahead of `now` before that record's own reset.
- Moving `offset` by less than one period never lets one period's quests be claimed twice.

This fragment is from [quest-rotation.luau](../examples/snippets/quest-rotation.luau):

```luau
local Quest = require("@play/src/core/quest")
local rotation = Quest.rotation.rules({
	seed = "season-1",
	schedule = { length = 604800, offset = 0 },
	pools = { hunt = { quests = { "hunt-a", "hunt-b", "hunt-c", "hunt-d" }, count = 2 } },
	maxQuests = 8,
	cap = 1,
})
local now = 700000
local offers = assert(rotation.offers(now))
local saved = assert(rotation.roll(rotation.empty(), now)).record
saved = assert(rotation.accept(saved, offers.pools.hunt[1], now))
saved = assert(rotation.complete(saved, offers.pools.hunt[1], now))
saved = assert(rotation.claim(saved, offers.pools.hunt[1], now))
local _, twice = rotation.claim(saved, offers.pools.hunt[1], now)
```

The cap, the next roll and a clock that runs behind follow in [quest-rotation.luau](../examples/snippets/quest-rotation.luau):

```luau
saved = assert(rotation.accept(saved, offers.pools.hunt[2], now))
local _, capped = rotation.complete(saved, offers.pools.hunt[2], now)
assert(capped == "cap_reached")
local rolled = assert(rotation.roll(saved, offers.resetsAt))
assert(rolled.rolled and rolled.abandoned[1] == offers.pools.hunt[2] and #rolled.lapsed == 0)
local _, behind = rotation.roll(rolled.record, now)
assert(behind == "period_ahead" and rolled.record.period == 2)
```

Run the [rotation specification](../src/core/quest/rotation.verify.luau) with:

```sh
lute run tools/gate.luau --file src/core/quest/rotation.verify.luau
```

It exercises the default hash, golden offer lists, determinism, seed and period changes, the no-repeat rule,
coverage of every pool, small pools and exact halves.
It also covers the reset boundary, period numbering, calendars and custom picks, the largest period numbers,
rolling and lapses, an earlier clock, and moved and renumbered schedules.
Pool changes inside a period, every refusal, the cap, stored-data admission, the quest bound, invalid configuration,
frozen results and purity have cases too.

## roblox-animator

Play a character's gait and one-shot actions through an animator with clips the game supplies.
Import [roblox/animator](../src/roblox/animator.luau). It is presentation only: it holds no clip catalog, rig, joint model or asset id, and it never changes simulation.

`create(config)` returns an `Animator` for one character. `config.gaits` maps each gait name and `config.actions` maps each action id to an opaque clip handle; `config.host` turns a clip into a track and drives it. Tracks load the first time they are needed and are cached per clip, so two names that share a clip share a track.
A clip that fails to load is tried again on the first request that needs it at least `config.retrySeconds` after the failure (default `DEFAULT_RETRY_SECONDS`, 5).
A clip is tried at most `config.loadAttempts` times in all (default `DEFAULT_LOAD_ATTEMPTS`, 3); after the last failure it stays unloaded for that animator.
`create` raises `animator_fade_must_not_be_negative`, `animator_retry_seconds_must_not_be_negative` or `animator_load_attempts_must_be_positive` for a bad setting.

`locomotion(gait)` shows a gait and reports whether its clip is showing. A change stops the previous gait track and plays the new one, both with `config.fade` seconds (default `DEFAULT_FADE`, 0.2); the same gait again, or a gait that shares the showing clip, makes no host call. A gait with no clip, or one whose clip has not loaded, leaves the previous gait playing and returns false.
When a retry loads the clip, that request cross-fades to it and returns true.

`action(actionId, phase, position, speed?)` drives a one-shot clip from [`motion` action](#motion) and reports whether it is playing. Pass the phase from `phase` and the clip position and speed from `position` each frame, both with the same `confirmed` and `refused` values.
An action that waits for its outcome then holds at its contact mark. The first call with a phase other than `done` plays the clip with `config.actionFade` seconds (default `DEFAULT_ACTION_FADE`, 0.1), sets its speed and sets its time. Later calls set the speed only when it changes.
They set the time again when the phase or the speed changes or when the position moves back; between those points the track runs at the speed it was given.
In `hold`, or at speed zero, the track is frozen and its time follows each supplied position.
When the animator is about to set the time and `host.playing` reports that the track has stopped, it plays the track again first, then sets its speed and time.
So an action that starts over after its clip ran to the end plays again.
A running action that asks for the end of a measured clip is never played again, so an ended clip is not restarted on its last frame.
A position below zero or not a number counts as zero, and positions are kept within the clip's length once the host reports one. Phase `done` stops the clip with the action fade; pass it when the action ends or when the game cuts a refused action short. `done` for an action that is not playing does nothing and loads nothing. A different action id stops the playing action and starts the new one.

A gait and an action may share a clip.
While the action plays it drives the shared track: a gait change neither stops nor restarts that track.
When the action ends, a track that the showing gait uses is played again with `config.fade` instead of being stopped.
`stopAll` and `dispose` stop a shared track once.

`stopAll()` stops the gait and the action with their fades and forgets them, so the next request plays again. `dispose()` stops what is playing without a fade and destroys every loaded track; afterwards every operation is a no-op that returns false. `loaded()` counts the tracks currently held.

`config.report(reason, name)` is optional and is called once per name with `clip_missing` or `load_failed`; a retry that fails is not reported again.

A binding creates one animator per character, then feeds it the gait and the action each frame.
The action holds at its contact mark until its outcome is confirmed, as in [roblox-animator.luau](../examples/snippets/roblox-animator.luau):

```luau
local animator = Animator.create({
	host = host,
	gaits = { idle = "clip-idle", run = "clip-run" },
	actions = { swing = "clip-swing" },
})
local timing: MotionAction.Timing = { anticipation = 0.25, contact = 0.125, recovery = 0.5 }
local marks: MotionAction.Marks = { contact = 0.5, recovery = 0.75, ending = 1.25 }
local function show(elapsed: number, confirmed: number?): boolean
	local at, speed = MotionAction.position(timing, elapsed, marks, confirmed)
	return animator.action("swing", MotionAction.phase(timing, elapsed, confirmed), at, speed)
end
animator.locomotion("idle")
animator.locomotion("run")
local held = show(0.5, nil)
local struck = show(0.5625, 0.0625)
```

### State shape

An `Animator` holds the loaded track per clip in load order, and the attempt count and last failure time of each clip that failed to load.
It also holds the names already reported, the gait requested and its track, and the playing action's id, track, phase, speed and last position.

Types and configuration are exported from [src/roblox/animator.luau](../src/roblox/animator.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [animator](../src/roblox/animator.luau) | `create` and the constants `DEFAULT_FADE`, `DEFAULT_ACTION_FADE`, `DEFAULT_RETRY_SECONDS` and `DEFAULT_LOAD_ATTEMPTS`; `create(config)` returns `locomotion`, `action`, `stopAll`, `dispose`, `loaded` | `Phase`, `Host`, `Config`, `Animator` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

`Host` supplies `load` (clip to track, or nil when it cannot load), `play` and `stop` (track and fade seconds), `setSpeed`, `setTime`, `length` (seconds, or zero while unknown), `playing`, `destroy` and `clock`.
`play` starts the track at its normal speed.
`playing` reports whether the track is still playing; it is false once a clip that does not loop has ended.
`clock` returns seconds from a steady clock of this client. The value never leaves the animator.
It is read only when a load fails and while a failed clip waits for its retry.
A Roblox client binds the operations thinly over one `Animator` instance.
The engine fragment `animator-track-host` is not run by the snippet check:

```luau
local host = {
	load = function(clip: Animation)
		local loaded, track = pcall(animator.LoadAnimation, animator, clip)
		return if loaded then track else nil
	end,
	play = function(track: AnimationTrack, fade: number)
		track:Play(fade)
	end,
	stop = function(track: AnimationTrack, fade: number)
		track:Stop(fade)
	end,
	setSpeed = function(track: AnimationTrack, speed: number)
		track:AdjustSpeed(speed)
	end,
	setTime = function(track: AnimationTrack, seconds: number)
		track.TimePosition = seconds
	end,
	length = function(track: AnimationTrack)
		return track.Length
	end,
	playing = function(track: AnimationTrack)
		return track.IsPlaying
	end,
	destroy = function(track: AnimationTrack)
		track:Destroy()
	end,
	clock = os.clock,
}
```

The game supplies the clips, which gait and action to show, looping and priority on its own clips, and the moment to dispose, such as when the character is removed.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/animator.verify.luau --name "cross-fades from the previous gait track to the new one once and reuses loaded tracks"
```

The [executable specification](../src/roblox/animator.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: cross-fades from the previous gait track to the new one once and reuses loaded tracks.

### Invariants

- Only the supplied host operations touch tracks; the adapter names no clip, rig or asset.
- Each clip loads successfully at most once. A failed load is retried only on a request at least `retrySeconds` after the last failure, and at most `loadAttempts` times in all.
- An action that starts over after its clip ended is played again, and a running clip that rests at its end is not restarted.
- An action that ends on a clip the showing gait uses leaves that gait playing.
- A clip that a gait and an action share is stopped once by `stopAll` and by `dispose`.
- An unchanged gait makes no host call, and a gait change stops one track and plays one track.
- A missing clip or failed load never raises and is reported once per name.
- An action that ends or is refused is stopped once, and one that is refused before it plays is never loaded.
- `dispose` destroys every loaded track exactly once, and no host call follows it.

## roblox-bank

Admit authenticated personal-bank transfers and commit them with a durable profile receipt.
Import [roblox/bank](../src/roblox/bank.luau), call `configure(config)`, then `create(dependencies)`,
or `hub(dependencies)` for a per-viewer banker panel over the same host.

Configure the bank with your vault rules and profile commit, create it over your session, position and banker lookups, then admit transfer requests, as in [roblox-bank.luau](../examples/snippets/roblox-bank.luau):

```luau
local host = Bank.configure(config)
local bank = assert(host.create(dependencies))
local saved = bank.intent(player, deposit("request-1", "copper_ore"))
assert(saved.ok and saved.outcome == "committed" and assert(saved.bank).items.copper_ore == 1)
local replayed = bank.intent(player, deposit("request-1", "copper_ore"))
assert(replayed.ok and replayed.outcome == "replayed" and store.value.inventory.copper_ore == 2)
local forged = bank.intent({ UserId = 1 }, deposit("request-2", "copper_ore"))
assert(not forged.ok and forged.reason == "actor_or_rate_invalid")
local bound = bank.intent(player, deposit("request-3", "soulbound_key"))
assert(not bound.ok and bound.reason == "item_bound")
```

### State shape

`Result` reports acceptance, durability uncertainty, refusal and the read-back vault state.
`Location` and `Banker` describe place identity, finite position and banker availability.
The host stores only per-subject exclusion and rate windows. Vault items/receipts stay in the profile.

### Operations and host requirements

`intent` decodes a configured vault request, verifies the active subject, context, banker proximity
and item policy, then commits the transfer. `forget` releases rate state. `reachable` exposes the same
place/distance admission used by the coordinator.

Configure vault operations, profile read/commit, vault projection, transaction namespace and numeric
limits. The commit must atomically record its transaction with the effect, replay without applying
twice and return actual durability. Dependencies provide the authoritative subject/context/profile,
positions, banker lookup, item authorization, optional identity decoding and elapsed-time clock.
Keep catalogs, banker placement, profile shape, item-binding policy and remote lifetime in the game.

`hub(dependencies)` returns `projection`, `intent` and `forget` for a banker panel. `banker()` names the
`Site` (id, label, place) serving the current place and `bankerPositionFor(id)` locates it; the hub builds the
banker from both, so a request for any other banker is unreachable. `itemFor` labels and categorizes stacks,
`bankable` excludes items that never enter the bank, `carried` reads the bag and `slotCap` reports capacity.
`projection(userId)` lists every labelled carried or stored stack with reach, slot use, a server-issued request
token, the transfer still pending after an uncertain save and the latest reply. `intent` accepts only the current
token; a success issues a new one. An uncertain save keeps the exact request pending, refusing any different
transfer as `request_conflict` until the same request replays. `owns(profile, context)` and
`sameSession(left, right)` fence the panel to one character session: a departure, another character or a
replacement session drops the token, pending transfer and reply, and feedback from a save that completes after
the session changed is discarded.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/bank.verify.luau
lute run tools/gate.luau --file src/roblox/bank-hub.verify.luau
```

The [executable fixture](../src/roblox/bank.verify.luau) binds real vault rules and idempotent
profile commits. It checks receipt replay, forged subjects, distance, item admission, uncertain
saves and rate-state release.
The [hub fixture](../src/roblox/bank-hub.verify.luau) runs the panel over a profile store that can fail
before or after its write and yield mid-save. It restarts the server between deposits and withdrawals and keeps the
exact pending transfer through refused and ambiguous saves. It refuses forged players, other bankers, distance and
other places, and reports a full bank and unbankable items, and fences tokens, pending transfers and replies against
departures, other characters and replacement sessions.

### Invariants

- A subject must be the current authenticated instance for its identity.
- Bankers must be enabled and reachable in the same place.
- Item authorization is checked before admission and again inside the profile effect.
- A transfer is successful only after durable commit and receipt readback.
- Lost durability remains pending; replay cannot duplicate the transfer.
- A hub token, pending transfer or reply never crosses into another character or session.

## roblox-camera

Project configured follow-camera dynamics and obstruction response.

`fitDistance` returns the minimum nonnegative retreat needed to enclose subject spheres at the requested viewport aspect, vertical field of view in degrees and centered coverage fraction.

`chooseFit` samples the host ordered pitch and yaw candidates until a full fit is reachable. If all candidates are obstructed, it returns the pose with the greatest fraction of the requested distance available. Zero clearance yields no pose.

`encounterYaws(side, preferred?, fallback?)` builds the ordered yaw candidates, in degrees off the attacker-to-foe line, for framing a melee encounter with `chooseFit`. Each preferred angle (default `ENCOUNTER_YAWS`, `{ 45, 75, 30 }`) is tried first on the side the camera already occupies and then mirrored; a negative `side` puts negative yaws first, and zero or a positive `side` puts positive yaws first. The host measures `side` and applies yaw with the same sign convention. The last-resort yaw (default `ENCOUNTER_FALLBACK`, `165`, on the current side) is appended last; pass `false` to omit it. Angles of `0` and `180` are not mirrored. Angles must lie in `[0, 180]`.

The default angles stay well away from the attacker-to-foe line. In melee the foe stands within a body length or two of the attacker, so a camera within about 15 degrees of that line looks almost straight past the attacker's shoulder and the attacker's own body covers the foe. Swinging 30 to 75 degrees off the line separates the two bodies on screen while keeping both facing the camera; the near-reverse fallback only applies when every preferred angle is obstructed.

Create the camera from your tuning, pick the first encounter yaw whose fit distance is clear and step the zoom spring and field of view, as in [roblox-camera.luau](../examples/snippets/roblox-camera.luau):

```luau
local camera = Camera.create(tuning)
local distance = Camera.fitDistance(subjects, 16 / 9, 70, 0.8)
local pose = Camera.chooseFit(
	{ 15 },
	Camera.encounterYaws(1),
	function(pitch: number, yaw: number): (Pose, number, number)
		return { pitch = pitch, yaw = yaw }, clearanceAt(pitch, yaw), distance
	end
)
assert(pose ~= nil and pose.yaw == -45)
local zoom = camera.newSpring(12)
zoom = camera.springStep(zoom, camera.obstructedDistance(12, 6.5), 10, 1 / 60)
assert(zoom.position < 12 and zoom.position > 6)
local fov = camera.fovTarget(camera.sprintWiden(24, 16, false))
assert(fov > 70 and fov <= 78)
```

### State shape

`Spring` holds position/velocity; `Obstruction` holds smoothing state.

Types and configuration are exported from [src/roblox/camera.luau](../src/roblox/camera.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [camera](../src/roblox/camera.luau) | `chooseFit`, `create`, `encounterYaws`, `fitDistance` and the constants `ENCOUNTER_YAWS` and `ENCOUNTER_FALLBACK`; `create(tuning)` returns `fovTarget`, `isCameraStructure`, `newSpring`, `obstructedDistance`, `shoulderOffset`, `smoothObstruction`, `springStep`, `sprintWiden`, `yields`, `zoomLimits` | `Spring`, `Obstruction`, `Tuning`, `Subject` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply tuning, collision observations and elapsed time; apply transforms in the game.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/camera.verify.luau --name "settles without overshoot and is stable across frame rates"
```

The [executable specification](../src/roblox/camera.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: settles without overshoot and is stable across frame rates.

### Invariants

Spring motion stays stable across frame rates. Obstruction pulls inward immediately and eases outward.
Encounter yaws list every preferred angle on the camera's current side before its mirror and keep the fallback last.

## roblox-character-admission

Stage a leased character's arrival into a host's profile, session, actor, body and movement owners,
then unwind those owners safely on failure or departure. Import
[roblox/character-admission](../src/roblox/character-admission.luau) and call `start(config, dependencies)`.
The result is a started runtime or a structured setup refusal. Profiles remain opaque generic values.

Start admission with your profile projection config and native owner ports; players already present are admitted in stage order and unwound in reverse on cleanup, as in [roblox-character-admission.luau](../examples/snippets/roblox-character-admission.luau):

```luau
local runtime = Admission.start(config, dependencies)
assert(runtime.phase == "character_admission_started")
assert(runtime.isAdmitted(subject))
local departure = assert(runtime.previewDeparture(subject))
assert(departure.characterId == "character-1" and departure.fence == 1)
assert(runtime.cleanup(subject) and not runtime.isAdmitted(subject))
assert(runtime.dispose())
```

### State shape

The runtime tracks per-subject context and user/character/session/acquisition/revision identities,
destination, installed-owner flags, renewal state and pending cleanup. Context is a frozen six-field
identity/key/lease-revision record. Return snapshots capture the subject, character, destination,
route identity and fence. Optional per-coroutine timelines record bounded stage/storage observations.

### Operations

`start` validates policy/place/reclaim inputs, installs owned subscriptions and admits current subjects.
Admission validates the subject and native route through injected authority, reserves any group claim,
marks roster departure, acquires character authority and fences it before loading/binding downstream
owners. It compares profile identity facts before projecting the game profile and admitting actor,
body and movement. Optional receipt failure is reported as a stage observation.

`cleanup` removes movement, body and actor owners before releasing session/profile/lease authority.
Failed removal retains its ownership flags for retry. Cleanup during renewal either waits within the
configured budget or reports failure with custody retained. `dispose` stops admission, releases
subscriptions and attempts cleanup for every retained entry. `isAdmitted` observes current movement
and optional group authority. `previewDeparture`, `prepareReturn` and `recover` expose fenced return
snapshots and recovery; preparation reports a separate recoverable snapshot if cleanup fails.
Repeated disposal retries retained entries and failed unsubscribe handles, preserves completed cleanup,
and returns true once all custody settles. It never reopens admission. A concurrent disposal while
native cleanup is suspended returns false without starting another cleanup pass.

### Required host operations

Supply authenticated carrier/routing, roster/character lease, profile, session, actor, body, movement,
player-presence/subscription and receipt ports. Supply the clock and owned renewal scheduler, optional
wait/reclaim and group-authority/reconnect operations, and optional timeline publication/store observation.
The clock is compared with the stored lease expiry and stamps the roster's last-played time.
It must be wall time comparable across servers and restarts, in whole seconds; see [shared time](#shared-time).
Native operations may yield; return actual outcomes and maintain the supplied acquisition identity.
The game retains authentication, namespaces, native object lifetime and all gameplay authority.

Configuration supplies typed profile-fact and native profile projections, an identity comparison,
lease-failure reporting, identity/timeline limits, lease/retry/renewal/cleanup cadence and retry reasons.
Reclaim attempts, delays and wait operation belong to the runtime dependencies. Profile ports must
validate the full game model; the coordinator only checks the projected user/character/version facts.
Keep profile schemas, identity fields, attribute names, content, labels and telemetry destinations local.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/character-admission.verify.luau
```

The [fixture](../src/roblox/character-admission.verify.luau) supplies fake native owners, synthetic
place identities, an alternate profile layout/version and short lease timings. It checks stage order,
reverse cleanup, retained authority on failed removal, stale renewal callbacks across recovery, expiry
fencing and subscription setup failure. Consumer tests exercise real routing/profile/session ports.

### Invariants

- Actor/body/movement authority is installed only after identity and lease fencing.
- Downstream owner failure unwinds completed owners in reverse order.
- A failed actor removal cannot release session, profile or lease authority underneath it.
- Lease/session/acquisition/revision facts bind renewal and recovery.
- Expired renewal failure fences admission and reports through the game's telemetry port.
- Old scheduled callbacks cannot advance a replacement admission or a disposed runtime.
- Native projection, persistence, routing and gameplay operations remain injected and host-owned.

## roblox-character-creation

Create characters through one resumable, fenced transaction with a durable account, a global name registry and an
account lease. Import [roblox/character-creation](../src/roblox/character-creation.luau) and call `create(config)`
with the identity policy, the configured account aggregate (`identity.account.create(policy, extension)`) and a
catalog of the choices you offer. The family is generic over the account extension and the selection you present,
so adopter fields on the account survive every creation write and your client receives your own selection shape.

Create the family from your policy, account aggregate and catalog, bind its repository to your stores and submit a creation through the authority, as in [roblox-character-creation.luau](../examples/snippets/roblox-character-creation.luau):

```luau
local family = Creation.create({ policy = Accounts.policy, account = Accounts.accounts, catalog = Accounts.catalog })
local repository = assert(family.repository({
	accounts = stores,
	names = stores,
	leases = stores,
	accountKeyFor = world.accountKey,
	nameKeyFor = world.nameKey,
	leaseKeyFor = world.leaseKey,
}))
local authority =
	assert(family.authority({ repository = repository, now = now, identity = identity, approveName = approve }))
local created = authority.submit(101, request(" Example One "))
assert(created.ok and created.selection.name == "Example One" and created.selection.characterId == "character.1")
local taken = authority.submit(102, request("example one"))
assert(not taken.ok and taken.error == "name_taken")
```

### State shape

The account owns the roster, the committed profiles and receipts and the single live creation transaction. The
name registry holds one claim per canonical name across every account. The account lease holds one session and a
fence per account; every creation phase is written under the fence that prepared or took over the transaction.

### Operations and host requirements

`repository({ accounts, names, leases, accountKeyFor, nameKeyFor, leaseKeyFor })` binds the three records to stores
with `updateOutcome` and an optional uncached `getUncachedOutcome` read, such as `persistence.store-host` stores.
The key functions own store keys and scoping; a nil or throwing key refuses as `identity_invalid`. It returns:

- `loadAccount(userId)` creates an empty account on first read, applies `revive` to a stored row before validation
  and writes `upgrade` once when it returns a newer account.
- `compareAndSwapAccount(expected, desired)` writes exactly one revision, answers an exact replay as committed and
  refuses a stale writer as `account_conflict`. `preserve(existing, desired)` keeps fields that other writers own,
  such as quotas, out of the swap.
- `amendAccount(userId, amend)` runs a guarded update for extension writes and returns the amendment's own refusal.
- `claimName` and `releaseName` claim, replay, release and reclaim one canonical name. A claim left by the same
  account's prepared creation is replaced, so a crash between the claim and its account write cannot strand a name.
- `acquireAccountLease`, `renewAccountLease` and `releaseAccountLease` fence, renew, expire, take over and release
  the account lease, refusing as `lease_held`, `lease_not_owned`, `lease_expired`, `lease_absent` or `lease_stale`.

`authority({ repository, now, identity, approveName })` returns `submit` and `lookup`.
`now` stamps the account lease that other servers compare, so it must be wall time comparable across servers and restarts; see [shared time](#shared-time).
`submit(userId, request)`
takes `{ name, realmId, peopleId, classId, appearancePresetId }`, normalizes the name with `catalog.name` or the
policy, and checks `catalog.offered` and `approveName` before any write. It then takes the account lease, prepares the
transaction, claims the name, prepares the profile, commits the roster entry, releases the lease and clears the
terminal state. Before the roster commit any refusal rolls back the name and the lease; after it the creation only
moves forward. A later `submit` of the same request resumes a stranded creation under its stored operation,
persisting a takeover of an expired lease fence first, and a committed request replays its receipt without a new
identity. `lookup` answers a committed receipt or `receipt_absent`. `catalog.present` builds the selection; a
creation it cannot present refuses as `invalid_authorship`. Refusals name their cause (`invalid_authorship`,
`receipt_conflict`, `name_taken`, `creation_aborted`, lease and storage reasons); a throwing collaborator becomes
`authority_callback_failed`. `identity.account-lease` `held` and `cleared` check the lease readbacks for this host
and for [character deletion](#roblox-character-deletion), and its `authority` accepts this repository unchanged.
Keep store names, keys, content catalogs, name moderation and remotes in the game.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/character-creation.verify.luau
```

The [executable fixture](../src/roblox/character-creation.verify.luau) runs the authority over the neutral
[account fixture](../tools/fixtures/character-accounts.luau), whose repository is this host over one faulting
in-memory store; the character deletion spec drives the same repository. It traces every account write, refuses
before each phase and rolls back after each one, and loses the reply of every committed write. It takes over a lapsed
lease, replaces orphaned name claims, fills a roster to its cap and refuses a conflicting pending request. It contains
throwing collaborators and checks the repository's replay, collision, lease and extension-preserving swap rules.

### Invariants

- Every creation write is fenced by the account lease that prepared or took over the transaction.
- A creation is compensated only before its roster entry is durable; afterwards it only completes.
- Every resume reuses the stored operation identity; a name, profile or roster entry is never applied twice.
- A committed request replays its receipt and never allocates a second character.

## roblox-character-profile-admission

Admit a committed character into a zone: check the request against the account, take the character lease, then
read the character's profile or seed it from the committed creation record. Import
[roblox/character-profile-admission](../src/roblox/character-profile-admission.luau) and call `create(config)` with
the configured account aggregate (`identity.account.create(policy, extension)`), seed hooks, the character lease
store kernel (`identity.character-lease-store.create`) and the lease duration. The family is generic over the
account extension and your profile shape, and its `binding(...)` supplies the `character` and `fence` ports that
[character admission](#roblox-character-admission) consumes, so the runtime admits your profiles unchanged.
When [profile store](#roblox-profile-store) saves the same key, give `binding(...)` the store's `layout`.
Admission then reads and creates the profile in the shape the store saves.

Create the family from your account aggregate, seed hooks and lease store, bind it to one atomic store and admit a committed character under its lease, as in [roblox-character-profile-admission.luau](../examples/snippets/roblox-character-profile-admission.luau):

```luau
local family = ProfileAdmission.create({ account = accounts, seed = seeding, leases = leases, leaseSeconds = 180 })
local binding = family.binding({
	loadAccount = loadAccount,
	store = world.scene.store,
	leaseKey = Accounts.leaseKey,
	profiles = Accounts.profiles,
	liveHolder = Accounts.liveHolder,
	clock = clock,
})
local admitted = binding.admit(request)
assert(admitted.ok and assert(admitted.profile).name == "Example One")
assert(binding.admit(rival).reason == "lease_held")
assert(binding.release(101, "character.a", "session.1", "acquire.1", assert(admitted.lease).revision).ok)
```

### State shape

The family keeps no state. Each admission reads the account (or uses one the caller already holds), the character
lease record under `leaseKey(characterId)` and the profile record under `profiles.key(characterId)`.
With a `layout`, the binding opens and writes that record through the profile layout, and your hooks receive
only the layout's `data`.
Without a `layout`, the record is the bare profile, as before. An admitted
outcome carries the profile, the exact lease `{ characterId, sessionId, acquisitionId, revision }` and the frozen
context `{ userId, characterId, key, sessionId, acquisitionId, leaseRevision }` that profile sessions bind.

### Operations and host requirements

Configuration supplies `seed.offered(seed)` (is the committed choice still in your catalog), `seed.project(blank,
seed)` (write the creation choice into a blank profile) and `seed.matches(profile, seed)` (does a stored profile
still belong to this seed). Profile ports supply `key`, `context` (accept or refuse the proposed context),
`normalize(raw, context, now)` returning the profile or a refusal with an optional `{ reason, field }` detail, and
`blank(context, now)`.

- `validateRequest(raw)` accepts exactly `{ userId, characterId, sessionId, acquisitionId, account? }`.
- `admitter(ports)` returns `admit(request, phase?)` over injected `loadAccount`, `acquireLease`, `releaseLease`,
  `readProfile`, `createProfile`, `clock` and `profiles`. Before any lease it refuses `request_invalid`,
  `account_read_failed`, `account_invalid` (not this user's valid account), `character_unowned` (not on a settled
  roster) and `selection_invalid` (unsettled account, ambiguous seed or a choice no longer offered). A refused
  lease answers `lease_held` or `lease_unavailable`; a lease for another session answers `lease_invalid`. After the
  lease is held every refusal releases it exactly once and reports `releaseReason = "release_failed"` when that
  release is not confirmed: `context_invalid`, `clock_invalid`, `profile_read_failed`, `profile_invalid`,
  `profile_mismatch`, `profile_projection_failed`, `profile_create_failed` and `profile_collision`. Only
  `not_found` seeds a profile; any other read refusal never becomes a create.
  A profile port may answer a layout refusal: `record_foreign`, `record_invalid`, `envelope_unsupported`,
  `layout_failed` or `layout_invalid`.
  Admission then refuses with that same reason instead of `profile_read_failed`, `profile_create_failed` or
  `profile_collision`, and releases the lease once. A create that answers
  `already_exists` rereads the winner and admits it.
- `binding({ loadAccount, store, layout?, leaseKey, profiles, liveHolder, clock })` runs the admitter over one
  atomic store (`kernel.store` port).
  It returns `admit`, `release`, `fence` (consume a departure fence once through the lease store's `arrive`) and
  `lease` (`acquire`, `renew`, `release`). A lapsed lease is kept while `liveHolder(profile,
  now)` names its holder's session as still live (or throws), and taken over once it does not. The holder's profile is read
  before the atomic lease update, never inside it. A create writes only into an empty key and answers
  `already_exists` when a concurrent writer won.
- `layout` is optional. It is the profile layout (`core.persistence.profile_layout`) that
  [profile store](#roblox-profile-store) saves through; pass both the same layout.
  Without it the binding stores the bare profile.
  With it, a read opens the stored value and hands `normalize` and `liveHolder` only its `data`.
  A stored value the layout cannot open refuses admission with the layout's reason: `record_foreign`,
  `envelope_unsupported`, `layout_failed` or `record_invalid`.
  That value is never treated as absent and never overwritten.
  A custom layout's own refusal text reads as `record_invalid`.
  A create seals the new profile with a free lock and `revision = 1`, and writes nothing when sealing fails;
  admission then refuses `layout_invalid` or `layout_failed`.
  A lapsed lease is also kept while the stored `lock` names a session and its `lockExpiry` is later than `now`,
  whichever session holds that lock.
  A stored value the layout cannot open keeps a lapsed lease too.
  The lock expiry is compared with the binding's `clock`, so give the binding and the profile store the same
  clock. It must be [shared time](#shared-time) in whole seconds.
  Admission never imports an older shape; a layout whose `read` also opens that shape admits it unchanged.
- `carrier(account, profile)` derives `{ userId, characterId }` from a settled account and a frozen stored profile
  that matches exactly one seed, refusing `account_invalid`, `account_unsettled`, `profile_invalid` or
  `selection_invalid`. With a `layout`, pass the admitted profile, not the stored value.

Keep store names, key scoping, profile schemas, migrations and content catalogs in the game.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/character-profile-admission.verify.luau
lute run tools/gate.luau --file src/roblox/profile-store-admission.verify.luau
```

The [cross fixture](../src/roblox/profile-store-admission.verify.luau) runs one character through the profile
store, the store binding and the lobby assembly over one key.
It does so in the default envelope and in a flat layout, in both orders.
It also carries a bare profile forward through a layout that reads both shapes.

The [executable fixture](../src/roblox/character-profile-admission.verify.luau) commits characters through the
neutral [account fixture](../tools/fixtures/character-accounts.luau), whose profile ports describe a small
versioned profile with a session lock. It traces every port call through the refusals before the lease, the lease
matrix, release-once after each post-lease failure, collisions, floors, unknown fields and seed drift. It then runs
the store binding through renewal, live-holder takeover, departure fence replay, read failure and a concurrent
create winner.

### Invariants

- No lease is taken for a request, account or selection that cannot be admitted.
- Every refusal after the lease is held releases that exact lease revision once.
- A stored profile is never overwritten: a blank profile is written only into an empty key.
- A read failure never becomes a fresh profile, and a lock held by a live session keeps its lease.

## roblox-character-deletion

Delete a committed character with a durable, restorable tombstone and a bounded recently deleted list.
Import [roblox/character-deletion](../src/roblox/character-deletion.luau) and call `create(config)` with the
identity policy, the configured account aggregate (`identity.account.create(policy, extension)`), the character
lease record and store kernels and the retirement planner. The family is generic over the account extension, so
adopter fields on the account survive deletion and restore unchanged.

Create the family from your policy, account aggregate, lease kernels and retirement planner, then delete a character through the authority and list it as restorable, as in [roblox-character-deletion.luau](../examples/snippets/roblox-character-deletion.luau):

```luau
local family = Deletion.create({
	policy = Accounts.policy,
	account = Accounts.accounts,
	lease = Accounts.leaseRecord,
	leases = Accounts.leases,
	retirement = retirement,
})
local ledger = assert(family.persistence(records))
local authority =
	assert(family.authority({ repository = repository, persistence = ledger, now = clock, identity = mint }))
local deleted = authority.submit(101, { characterId = "character.a" })
assert(deleted.ok and deleted.deletion.name == "Example One")
local recent = authority.recentlyDeleted(101)
assert(recent.ok and #recent.entries == 1 and recent.entries[1].characterId == "character.a")
```

### State shape

The account owns the roster, profiles, receipts and the single live deletion transaction. Each user has one
tombstone ledger: an ordered, deduplicated array of at most `ledgerLimit` (default 24) tombstones, each the exact
roster card, creation profile and receipt of one owned character plus the deletion operation, fingerprint and fence.
A deleted character's lease record carries a retirement, so no session can lease it until it is restored.

### Operations and host requirements

`persistence({ store, leaseKeyFor, tombstoneKeyFor, clock })` binds the ledger and lease records to one atomic
`Store`. Its `clock` stamps stored leases and tombstones, so it must be wall time comparable across servers and restarts; see [shared time](#shared-time). `retireCharacter` and `restoreCharacter` stamp or lift the lease retirement. `entombCharacter` records a
tombstone, answering an exact replay without writing. `tombstoneFor`, `recentlyDeleted` and `exhumeCharacter` purge
expired rows before they answer. `reconcile(account, characterId)` repairs the lease record from the account alone:
it retires a row whose deletion is live and restores a row whose retirement no roster or deletion explains.

`authority({ repository, persistence, now, identity })` returns `submit`, `restore` and `recentlyDeleted`. The
repository supplies `loadAccount`, `compareAndSwapAccount`, `claimName`, `releaseName`, `acquireAccountLease` and
`releaseAccountLease` with committed readbacks. `submit(userId, { characterId })` takes the account lease, prepares
the deletion, writes the tombstone and the lease retirement before it removes the roster entry, then releases the
name and the lease. A later `submit` resumes a stranded deletion from its stored phase under the same operation,
taking over an expired lease fence first. Before the roster removal is durable, any refusal rolls back; after it,
the deletion only moves forward. `restore` reclaims the name, lifts the retirement, appends the tombstoned card,
profile and receipt to the roster and drops the tombstone, inside `retentionSeconds` (default 90 days).

`sealed(operationId)` marks deletions that the operator performed rather than the player: they stay in the
ledger for recovery tooling but are hidden from `recentlyDeleted` and refuse `restore` as `tombstone_sealed`.
Refusals name their cause (`character_absent`, `creation_in_progress`, `deletion_in_progress`,
`tombstone_absent`, `tombstone_expired`, `name_taken`, storage reasons); a throwing collaborator becomes
`authority_callback_failed`. Keep store names, keys, account extension, naming rules and remotes in the game.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/character-deletion.verify.luau
```

The [executable fixture](../src/roblox/character-deletion.verify.luau) runs the authority over a neutral
in-memory account repository and a faulting atomic store. It traces every account write, strands the deletion
after each write with and without a refused retirement, and loses the reply of each committed write. It rolls back
refused removals and unwritable tombstones, takes over a lapsed lease and restores inside the window with the exact
card, profile and receipt. It refuses a reclaimed name, purges past the window, hides sealed deletions and checks
the ledger's ordering, replay, conflict and eviction rules.

### Invariants

- The tombstone and the lease retirement are durable before the roster entry disappears.
- A deletion is compensated only before its roster removal is durable; afterwards it only completes.
- Every resume reuses the stored operation identity; no consequence is applied twice.
- A restore returns the exact stored card, profile and receipt, or leaves the account unchanged.

## roblox-roster-lobby

Run the character lobby of a persistent world: project each player's roster, admit one picked character, create and
delete characters, then route the admitted character to a destination place. Import
[roblox/roster-lobby](../src/roblox/roster-lobby.luau) and call `start(ports)`. The host is generic over your player
handle, your account aggregate and your teleport options. It composes the families you already use:
[character creation](#roblox-character-creation) for `creation.submit`,
[character deletion](#roblox-character-deletion) for `deletion.delete`, `restore` and `recent`,
[character profile admission](#roblox-character-profile-admission) for `admission.admit`, and
[identity routing](#identity) for the route and its refusals. Your game keeps the wire format, the creation catalog,
the destination catalog, reservations and every name the player reads.

Start the lobby over your ports, open a visit for an arriving player and answer their roster projection through the served channel, as in [roblox-roster-lobby.luau](../examples/snippets/roblox-roster-lobby.luau):

```luau
local lobby = Lobby.start(portsFor(policy))
assert(lobby.phase == "started" and lobby.stop ~= nil)
assert(added)(player)
local answer = assert(Value.raw(assert(project)(true, player, { requestId = "request-1" })))
assert(answer.kind == "projected" and marks[player] == "awaiting_selection")
local projection = assert(Value.raw(answer.detail))
assert(projection.revision == Result.unwrap(world.repository.loadAccount(101)).revision)
assert(lobby.stop() == "released")
```

### State shape

The lobby keeps one entry per present player: the selection state your `selection` port returned, the operation
token of the pick in flight, and four owned holdings (receipt, profile session, loaded profile and character
lease). Departure moves `ready -> inflight -> releasing -> teleporting`; a recovery returns it to
`awaiting_selection`. The player's status (`awaiting_selection`, `admitted`, `departing`, `released`,
`cleanup_refused`) is written through `players.mark`.

### Operations and host requirements

- `start(ports)` wires the five request channels through `serve`, opens a visit for every present and arriving
  player and returns `{ phase = "started", stop }`. It refuses `{ phase = "startup_refused", reason = "routing" }`
  when the routing policy binds no destination place. A serve port that throws disposes the lobby and rethrows.
  `stop()` releases every holding, calls `dispose` once and answers `released` or `cleanup_refused`.
- Projection (`wire.decodeProjection`) loads the account, resumes an interrupted creation with
  `creation.submit`, acknowledges a retirement notice through `accounts.acknowledgeRetirement` and answers
  `wire.projected(requestId, projection, userId, notice)` or a refusal: `projection_unwelcome`,
  `account_unavailable`, `account_retirement_pending`, `selection_unreadable` or `projection_unencodable`.
- Selection (`wire.decodeSelection`) checks `refusal(snapshot)`, asks `selection.select`, then holds the lease
  (`admission.admit`), the profile (`profiles.load`), the session (`sessions.bind`) and the receipt (`receipt`) in
  that order. Any failure after the lease releases what is held in reverse order and returns the visit to the
  roster. Stale and unowned picks map through `SELECTION_REASONS`; a held lease answers `selection_lease_held`
  with `admission.leaseHeldSeconds` as a retry hint. A rate-limited pick never releases the held character. Picking
  the held character again at the same account revision accepts it without releasing it. After a refused departure
  the next pick reacquires. A pick whose release failed answers `profile_still_leaving` and later picks retry that
  release, so the visit reopens once it settles; a pick that arrives during the release answers
  `selection_request_pending`.
- Departure (`wire.decodeDeparture`) revalidates the pick with `selection.revalidate`, asks
  `destinations.choose` and `destinations.resolve`, routes with `routing.decide`, issues a carrier through
  `handoff`, reserves a server when `reservation.applies(destinationId)`, releases every holding, then teleports.
  A thrown teleport or a reported failure for the issued carrier answers `released_recoverable` and returns the
  character to the roster; a reservation answers `capacity_unavailable` or `handoff_pending`; `travelPaused`
  answers `travel_paused`. A departure that arrives without an admitted, ready pick answers `departure_refused`, and
  the refusal hook receives `departure_unwelcome:` with the unmet condition.
- Creation (`creation.decode`) asks `creation.choose`, checks the roster limits, submits, calls `creation.created`
  and answers `creation.accepted` with the reloaded projection. Authority errors map through `CREATION_REASONS`.
- Deletion (`deletion.decode`) publishes `deletion.recent` for `list`, refuses unowned deletes and releases an
  admitted character before `delete` or `restore`. Authority errors map through `DELETION_REASONS`.
- `hooks` are optional and isolated: visit start and end, `direct(player, channels)` for automated launches,
  `boundary` diagnostics, refusal telemetry, departure health, phase timing and a log sink. A hook that throws never
  changes an admission.

Refusal details never travel to the client; they go to `hooks.refusal` and `hooks.log`.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/roster-lobby.verify.luau
```

The [executable fixture](../src/roblox/roster-lobby.verify.luau) commits characters through the neutral
[account fixture](../tools/fixtures/character-accounts.luau) and routes them with a small identity routing policy.
It traces holdings through admission, receipt failures (including a retry from inside the refusal, a session that
cannot release and a visit that ends mid-publication), and departure. It also traces profile saves that fail, a player who vanishes
mid-flight, carrier expiry, teleport failures, reservations, creation refusals and resume, deletion publication and
direct launch channels.

### Invariants

- A character is admitted only when lease, profile, session and receipt are all held and the acceptance was
  delivered.
- Every holding is released before a teleport, and a lease is kept when the profile save before it fails.
- A teleport failure is honoured only for the carrier the lobby issued.
- A failed send is never counted as delivered.

## roblox-roster-lobby-assembly

Bind the persistence half of a [roster lobby](#roblox-roster-lobby) in one call. Import
[roblox/roster-lobby-assembly](../src/roblox/roster-lobby-assembly.luau) and call `assemble(config)` with your account
repository, one atomic store for lease records, tombstones and profiles, the character lease store and record
kernels, your profile admission, creation and deletion factories, and the roster kernel.
When [profile store](#roblox-profile-store) saves the profiles, also pass the store's `layout`. It returns the lobby's
`accounts` and `admission` ports, the creation `submit`, and the deletion `recent`, `delete` and `restore`
operations, so your game writes only its wire format, catalogs, destinations, channels and telemetry. The assembly
is generic over the account extension, the creation selection and your profile shape.

Assemble the lobby persistence from your repository, stores, lease kernels and creation, deletion and admission factories, then create a character and admit it under its lease, as in [roblox-roster-lobby-assembly.luau](../examples/snippets/roblox-roster-lobby-assembly.luau):

```luau
local lobby = assert(Assembly.assemble(config))
local created = lobby.submit(101, choice)
assert(created.ok and created.selection.characterId == "character:guid-1")
local characterId = created.selection.characterId
local admitted = lobby.admission.admit({
	userId = 101,
	characterId = characterId,
	sessionId = "session-1",
	acquisitionId = "acquire-1",
	account = assert(lobby.accounts.load(101).value),
})
assert(admitted.ok and assert(admitted.lease).acquisitionId == "acquire-1")
```

### State shape

The assembly keeps no state of its own. Character leases live under `keys.lease(characterId)` and the tombstone
ledger under `keys.tombstone(userId)` in `store`; profiles are read and created through `records` (default
`store`) under `profiles.key(characterId)`, in the shape of `layout` when one is configured and as the bare
profile otherwise. Identities it mints are `character:<guid>` with operation
`create:<guid>` for creation, `delete:<guid>` for a player's deletion and `<retirement.prefix><guid>` for a
catalog retirement.

### Operations and host requirements

- `assemble(config)` returns the assembly, or `nil` and the reason a factory gave (`character`, `authorship`,
  `deletion_persistence`, `deletion_authority`, `retirement_authority` when it gave none).
- `admission.admit` runs your profile admission over leases taken for `leaseSeconds`. A lapsed lease is kept while
  `profiles.live(record, now)` says its holder's profile session is live and taken over once it is not; an
  unreadable profile counts as live. An unexpired lease is taken over only when its arrival has settled.
  The lease names an arrival by its own session, and `profiles.arrived(record, userId, characterId,
  acquisitionId)` confirms the stored profile committed that arrival and holds no session. `leaseHeldSeconds`
  answers the time left on a held lease for the client's retry hint.
- A profile read failure answers `store_failure`, never `not_found`, so admission never seeds over an
  unreadable profile. A create writes only into an empty key.
- `layout` is optional. It is the profile layout (`core.persistence.profile_layout`) that
  [profile store](#roblox-profile-store) saves through; pass both the same layout.
  With it, `readProfile` opens the stored value and answers only its `data`, and `profiles.live` and
  `profiles.arrived` receive only that `data`.
  A stored value the layout cannot open answers the layout's reason from `readProfile`: `record_foreign`,
  `envelope_unsupported`, `layout_failed` or `record_invalid`.
  The [profile admission](#roblox-character-profile-admission) admitter refuses admission with that reason.
  That value is never seeded over, counts as a live session and never counts as an arrival.
  `createProfile` seals the new profile with a free lock and `revision = 1` and writes nothing when sealing
  fails, answering `layout_invalid` or `layout_failed`.
  A stored `lock` that names a session and whose `lockExpiry` is later than `clock()` is a live profile session.
  A lapsed lease is then kept and an arrival is not settled, whatever `profiles.live` and `profiles.arrived`
  answer. Give the assembly and the profile store the same clock; it must be [shared time](#shared-time).
- `accounts.load` runs the retirement loader when `retirement` is configured. `accounts.acknowledgeRetirement`
  clears the account's `retirementNotice` with one revision-checked compare and swap.
- `retiring(deps)` is the retirement loader on its own: before the roster is read it retires every character
  whose `retirement.retiredId(card)` names content you stopped offering, through a deletion sealed by
  `retirement.prefix`, and resumes a stranded retirement from its tombstone. A refused retirement keeps the
  roster readable with the deletion view settled and reports `retirement.refused`; each completed one reports
  `retirement.retired` once. It answers `retirement_incomplete` after `accountLimit + 1` passes.
- `deletion.recent` lists recently deleted characters with only `characterId`, `displayName`, `realmId`, `level`
  and `daysRemaining`; sealed retirements stay hidden.
- `deletion.delete(userId, characterId)` returns the deletion authority's `SubmitResult`:
  `{ ok = true, deletion = { deleted, characterId, name } }` or `{ ok = false, error }`.
  `deletion.restore(userId, characterId)` returns its `RestoreResult`:
  `{ ok = true, restoration = { restored, characterId, name } }` or `{ ok = false, error }`.
- `destinations(config)` returns the lobby's `destinations` port over your destination rows, a
  `resolve(selected, unlockIds, destinationId)` check and a `homeZone(profile)` reader. A never-departed
  character goes where it asked; a returning one goes back to its saved door when it still resolves, else to
  the starter in its profile's home zone, else to the first starter that resolves. An unlock is offered only for
  the door the character last left through. `chooseDestination` exposes the same choice directly.

Keep store names, key scoping, profile schemas, catalogs and the retired-content rule in the game.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/roster-lobby-assembly.verify.luau
```

The [executable fixture](../src/roblox/roster-lobby-assembly.verify.luau) assembles the neutral
[account fixture](../tools/fixtures/character-accounts.luau) over one in-memory store. It admits and seeds a
committed character, keeps and takes over lapsed and arrived leases and refuses unreadable profiles.
It reads and seeds through the default envelope and a flat layout.
It acknowledges a retirement notice, retires and refuses retirements, deletes and restores, chooses destinations
and names the collaborator that could not be assembled.

### Invariants

- A lease held by a live session, or by an arrival not yet settled into the profile, is never taken over.
- An unreadable profile, or a stored value the layout cannot open, is never replaced by a seeded one.
- With a layout, a live lock in the stored profile is a live session for both the lapsed and the arrived
  takeover.
- A retired character leaves the roster only through a sealed, tombstoned deletion.

## roblox-party-run

Run a party through a group instance: admission, phase progress, wipes, disconnects, departures, leader
succession, seat replacement, restore after a server move and retirement. Import
[roblox/party-run](../src/roblox/party-run.luau). `ledger(config)` keeps the accepted rosters and run states over
the [run](#quest) core; `journey(config)` coordinates the party around one ledger and tells the game whom to move,
where and why. Your game supplies the admission rules, the readiness and projection shapes, the reward settlement
and the native moves. The journey is generic over the member record, the seat row, the readiness, the projection,
the per-run extension, the acceptance and the accepted member.

Create the ledger over your run core, build the journey from your ports and admit the party its leader brings, as in [roblox-party-run.luau](../examples/snippets/roblox-party-run.luau):

```luau
local ledger = assert(PartyRun.ledger({
	core = core,
	package = package,
	recoveryWindowSec = package.recoveryWindowSec,
	instanced = true,
	admit = admitRequest,
	identity = identity,
	memberId = memberId,
	substitute = substitute,
}))
local journey = assert(PartyRun.journey(ports(ledger, host)))
local started = journey.start(host.leader)
assert(started.ok and started.state.leaderId == "character-1")
local again = journey.start(2)
assert(not again.ok and again.reason == "run_already_active")
```

### State shape

The ledger holds, per run id, the frozen acceptance and the current run state, and per request id the accepted
fingerprint. The journey holds open and retained runs (`runId`, `partyId`, `readiness`, `rejoinable` users,
`closed` and your `extension`), the run each user belongs to, and the member events deferred during a seat
replacement. Nothing is persisted by the journey; `restore` rebuilds a run from saved rows and the ledger's state.

### Operations and host requirements

- `ledger(config)` takes the run `core` and its `package`, the `recoveryWindowSec`, whether the run is `instanced`
  (replaceable and retirable), and `admit`, `identity`, `memberId` and `substitute` ports over your acceptance.
  `accept` replays an identical request and refuses a changed roster under the same request or run
  (`acceptance_conflict`). `enter` starts an accepted run; `transition` refuses runs it never entered and any event
  while a replacement is pending. `replacementPlan`, `beginReplacement`, `commitReplacement` and `endReplacement`
  swap one member at a planned revision. `restore` installs a saved run unless it holds a newer revision.
  `retire` forgets a completed run once every disconnected seat's recovery window has passed
  (`reconnect_reserved`, `clock_invalid`, `run_not_settled`).
- `journey(config)` takes the ledger, `returnId`, `recoveryWindowSec`, `instanced`, the ordered `phaseIds`, a
  `runPrefix`, and ports for the party projection, member records, seat accessors, readiness, saved rows,
  admission, replacement members, projection, publishing, recovery moves and the clock.
  Run state stores disconnect times and can be restored on another server.
  So the clock must be wall time comparable across servers and restarts; see [shared time](#shared-time). Optional hooks:
  `replacementSafe` and `commitReplacement` gate and persist a seat replacement. `beforeComplete` holds a phase
  until your settlement is durable. `completed` runs once when the last phase completes and `pending` keeps a
  finished run from retiring while your settlement still owes something.
- `start` admits the party leader's party through `admit`. It refuses `run_already_active` when the requester
  already runs and `party_member_run_active` when another member does. It returns every refusal.
  It publishes only an admission refusal to the requester, and only when `admit` returned a readiness.
  The two run-active refusals and a refusal from the ledger's `accept` or `enter` are returned without a publish.
  `readiness` previews the same admission without starting.
- `wipe`, `disconnect`, `reconnect` and `depart` move members through the run core. A disconnecting leader
  departs and leadership passes to the next connected member; a reconnect after the recovery window departs the
  member. `expireLapsed` and `verifyParty` depart lapsed seats and connected members who left the party, and keep
  a disconnected member rejoinable. `leave` closes the run for everyone; `stop` closes every open run.
- `observeWorldOutcome(runId, phaseId, outcomeId)` completes the current phase once `beforeComplete` allows it,
  calls `completed` at the end and frees every member.
- `replacementSeat` and `replace` let the leader fill a lapsed seat with a grouped newcomer at a safe checkpoint.
  Member events arriving during the replacement are deferred and replayed after it settles.
- `restore`, `release`, `retireSettled`, `memberUserIds`, `activeUserIds`, `openRunIds`, `runs`, `runForUser` and
  `project` expose and recover runs for your host.

Keep admission rules, roles, reward plans, feedback copy, saved row schemas and native teleports in the game.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/party-run.verify.luau
```

The [executable fixture](../src/roblox/party-run.verify.luau) runs a neutral three-phase delve over the actual run
core. It accepts and replays rosters, restores and retires runs, admits and refuses parties, wipes, departs,
passes leadership, lapses and rejoins seats and checks party membership. It holds a phase for settlement, completes and
retires runs, replaces a lapsed seat with deferred events and restores a released run from saved rows. The
[run](../src/core/quest/run.verify.luau) and [claims](../src/core/quest/claims.verify.luau) specs cover the core
transitions and the reserved-server claim records beneath it.

### Invariants

- A member belongs to at most one open run, and a departed member is never projected to or restored into it.
- A phase never completes while `beforeComplete` refuses it, and `completed` runs once per run.
- A replacement never commits at a stale revision, and events arriving during it are applied after it settles.
- A finished run is retired only when no seat may still reconnect and the host reports nothing pending.

## roblox-chat

Bind admitted users to native channels and check platform privacy.

Pass your chat-permission query, channel seating and privacy lookups to the chat helpers, which bound the retries and report each refusal, as in [roblox-chat.luau](../examples/snippets/roblox-chat.luau):

```luau
local permission = Chat.permission(canChat, waitFor, false, 7, 3, 0.5)
assert(permission == "allowed")
local refusals = Chat.seat(channels, 7, nameOf, addUser)
assert(#refusals == 1 and refusals[1] == "trade:chat_off_or_absent")
assert(Chat.directAllowed(canWhisper, 7, 8) and not Chat.directAllowed(canWhisper, 7, 9))
local removed = Chat.removeForeign(children, nameOf, isChannel, keep, destroy)
assert(#removed == 1 and removed[1] == "legacy")
```

### State shape

The adapter returns permission/refusal results and lists of removed/refused channels; native channel ownership stays with the game.

Types and configuration are exported from [src/roblox/chat.luau](../src/roblox/chat.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [chat](../src/roblox/chat.luau) | `directAllowed`, `permission`, `removeForeign`, `seat` | `DirectQuery` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject privacy queries, wait/retry, channel naming/add/remove and native destruction.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/chat.verify.luau --name "channel seating reports refusal and errors without stopping other seats"
```

The [executable specification](../src/roblox/chat.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: channel seating reports refusal and errors without stopping other seats.

### Invariants

One failed channel does not stop other seats. Unavailable privacy queries remain distinguishable from denial.

## roblox-consumables

Coordinate durable item consumption before recovery dispatch.

Create the service over your consumable rules, snapshot, profile-commit and begin/cancel operations; the item is spent durably before recovery starts, as in [roblox-consumables.luau](../examples/snippets/roblox-consumables.luau):

```luau
local consumables = Host.create(dependencies)
local started, outcome = consumables.use("player-1", "food", 1)
assert(started and outcome == "rest_started" and bag.food == 1)
local replayed, stale = consumables.use("player-1", "food", 1)
assert(not replayed and stale == "stale_use" and bag.food == 1)
local status = consumables.status("player-1")
assert(status.cue == "resting" and status.hpRemaining == 20)
moving = true
consumables.enforce("player-1")
assert(cancelled == 1)
```

### State shape

Pending uses retain receipt, character identity and interruption generation; `Status` reports progress/refusal.

Types and configuration are exported from [src/roblox/consumables.luau](../src/roblox/consumables.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [consumables](../src/roblox/consumables.luau) | `create`, `decodeUseRequest`; `create` returns `enforce`, `forget`, `status`, `use` | `Actor`, `Snapshot`, `Status`, `CommitResult`, `Rules`, `Dependencies`, `Handle`, `UseRequest` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject snapshots, profile readiness, receipt reads, durable commits, begin/cancel commands and time.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/consumables.verify.luau --name "starts recovery only after durable consumption and rejects replayed input"
```

The [executable specification](../src/roblox/consumables.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: starts recovery only after durable consumption and rejects replayed input.

### Invariants

No recovery starts before consumption commits. Uncertain writes retain identity. Character/movement/control admission is checked again after yielding.

## roblox-contact-markers

Share animation-track watchers and confirm stamped contacts once.

Create the contact watcher over your stamp, track and marker operations, then present a contact once when the admitted marker fires for its stamp, as in [roblox-contact-markers.luau](../examples/snippets/roblox-contact-markers.luau):

```luau
local contacts = Markers.create(host)
local release = contacts.watch("actor-a")
assert(started)("swing")
local cancel = contacts.onContact("actor-a", "strike", 1, function()
	table.insert(landed, "strike@1")
end, true)
assert(contacts.confirmed("actor-a", "strike", 1) and #landed == 0)
markers.swing()
assert(#landed == 1 and landed[1] == "strike@1")
```

### State shape

Per-character watches retain track stamps, waiter identity and release callbacks.

Types and configuration are exported from [src/roblox/contact-markers.luau](../src/roblox/contact-markers.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [contact-markers](../src/roblox/contact-markers.luau) | `create`; `create` returns `confirmed`, `onContact`, `retrigger`, `watch` | `Host` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject `Host<C,T>` stamp, listen, marker and admit callbacks.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/contact-markers.verify.luau --name "rejects stale tracks, presents once per stamp, and releases the last watcher"
```

The [executable specification](../src/roblox/contact-markers.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: rejects stale tracks, presents once per stamp, and releases the last watcher.

### Invariants

Old tracks cannot confirm a new action. A contact presents once per stamp. The last watcher releases subscriptions.

## roblox-conversation-camera

Own conversation framing while allowing temporary obstruction and player override.

Create the conversation camera over the camera's spring operations and your tuning, frame the speaker in the space the card leaves free and release ownership on a player camera gesture, as in [roblox-conversation-camera.luau](../examples/snippets/roblox-conversation-camera.luau):

```luau
local conversation = Conversation.create(dynamics, tuning)
local state = conversation.new()
local region = assert(conversation.space(safe, card))
local views = conversation.views(speaker, listener, safe.width, safe.height, 70, region)
local view = assert(conversation.choose(views, clear))
state = conversation.step(state, "speaker-1", true, false, 1 / 60)
assert(state.key == "speaker-1" and state.blend.position > 0 and not state.released)
if conversation.cameraGesture("MouseWheel", 0, 0, false, false) then
	state = conversation.step(state, "speaker-1", true, true, 1 / 60)
end
assert(state.released and state.blend.position == 0)
```

### State shape

`State` tracks conversation identity/ownership and framing; `Rect`/`View` describe measured safe space.

Types and configuration are exported from [src/roblox/conversation-camera.luau](../src/roblox/conversation-camera.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [conversation-camera](../src/roblox/conversation-camera.luau) | `create`; `create(springs, tuning)` returns `cameraGesture`, `choose`, `new`, `space`, `step`, `views` | `Point`, `Rect`, `View`, `State`, `Tuning` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply spring operations, tuning, conversation/speaker identity, UI bounds and sightline results; apply native transforms.
`create` only reads `newSpring` and `springStep`, so the frozen table that `camera.create(tuning)`
returns can be passed directly.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/conversation-camera.verify.luau --name "snaps the blend to rest and releases the subject on an override"
```

The [executable specification](../src/roblox/conversation-camera.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: snaps the blend to rest and releases the subject on an override.

### Invariants

Temporary obstruction allows reacquisition. Manual override releases ownership until conversation identity changes.

## roblox-cue-mixer

Admit cue voices with retrigger, family caps and ducking.

Create the mixer over your cue catalog and clock, then admit cues against their interval and family voice budget and read the bed gain, as in [roblox-cue-mixer.luau](../examples/snippets/roblox-cue-mixer.luau):

```luau
local mixer = Mixer.new({
	specFor = function(cueId: string): Mixer.MixSpec?
		return specs[cueId]
	end,
	duck = function(): Mixer.DuckSpec
		return duck
	end,
}, clock)
assert(mixer:admit("hit") and not mixer:admit("hit"))
assert(mixer:admit("thud") and not mixer:admit("thud"))
assert(mixer:activeVoices("impact") == 2 and mixer:duckGain() == 0.5)
mixer:setVoiceActive(true)
assert(mixer:duckGain() == 0.25)
```

### State shape

`Mixer` retains cue deadlines and active voices by family; `MixSpec`/`DuckSpec` carry policy.

Types and configuration are exported from [src/roblox/cue-mixer.luau](../src/roblox/cue-mixer.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [cue-mixer](../src/roblox/cue-mixer.luau) | `new`; `new` returns `activeVoices`, `admit`, `duckGain`, `gate`, `setVoiceActive` | `MixSpec`, `DuckSpec`, `CueSource`, `Mixer` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply `CueSource`, mix definitions and a clock. Report native voice activity.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/cue-playback.verify.luau --name "limits voices and retriggers with a clock seam and ducks only active families"
```

The [executable specification](../src/roblox/cue-playback.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: limits voices and retriggers with a clock seam and ducks only active families.

### Invariants

Unknown cues refuse admission. Retrigger/cap admission is deterministic. Only configured active families cause ducking.

## roblox-cue-playback

Play admitted cue identities and drive bounded frame effects.

Build the cue player from your voice mount, scheduler, admission gate and catalog, then play a cue at a place or at the listener, as in [roblox-cue-playback.luau](../examples/snippets/roblox-cue-playback.luau):

```luau
local play = Playback.make({
	mountVoice = mountVoice,
	play = function(voice: Voice)
		voice.played = true
	end,
	schedule = function(seconds: number, callback: () -> ())
		table.insert(timers, { seconds = seconds, callback = callback })
	end,
	home = "listener",
	admit = admit,
	catalog = catalog,
	tailSec = 0.5,
})
assert(play("hit", "anvil") and play("hit"))
assert(not play("unlisted"))
```

### State shape

Voice lifetime belongs to the returned player; `VoiceProps`/`PlaySpec` describe configured native work.

Types and configuration are exported from [src/roblox/cue-playback.luau](../src/roblox/cue-playback.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [cue-playback](../src/roblox/cue-playback.luau) | `animator`, `make` | `VoiceProps`, `PlaySpec`, `Source`, `Deps` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject catalog/admission, voice mount/play, scheduler, home, tail duration, clock and render-connect operations.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/cue-playback.verify.luau --name "limits voices and retriggers with a clock seam and ducks only active families"
```

The [executable specification](../src/roblox/cue-playback.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: limits voices and retriggers with a clock seam and ducks only active families.

### Invariants

The optional `playbackSpeed` is forwarded as `PlaybackSpeed`. Set `voiceSec` to the duration at that speed. The adapter adds the configured tail before retiring the voice.

Animation begins at zero and clamps progress. Even if the host delivers the final frame during connection setup, the adapter disconnects once before calling the completion handler and ignores later frames.

## roblox-data-store

Retry injected operations with bounded exponential delay and jitter.

Open a named hash map on demand, scan a bounded number of pages for the first key and retry a write under your backoff policy, as in [roblox-data-store.luau](../examples/snippets/roblox-data-store.luau):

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

### State shape

`RetryPolicy` holds attempts/base/max delay; each run retains its latest result.

Types and configuration are exported from [src/roblox/data-store.luau](../src/roblox/data-store.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [data-store](../src/roblox/data-store.luau) | `delay`, `firstKey`, `hashMaps`, `retryPolicy`, `run` | `RetryPolicy` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject operation, sleep and random jitter; bind the actual backend in the game.

`hashMaps(resolve)` returns a map opener. Each open asks the resolver for MemoryStoreService and calls GetHashMap with the supplied nonempty name. Choose any session-only backend before calling the opener. Acquisition failures propagate to the caller.

`firstKey(maxPages, first, advance)` reads at most the given positive whole number of pages. Return a key or nil from `first` and return true from `advance` only after moving to another page. The scan stops on a key, exhaustion or the page limit. Host errors propagate.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/data-store.verify.luau --name "retries transient failures on the fake host clock and returns the committed result"
```

The [executable specification](../src/roblox/data-store.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: retries transient failures on the fake host clock and returns the committed result.

### Invariants

Attempts are bounded. The final committed result is returned. Delays respect configured maximum before jitter.

## roblox-equipment-queue

Serialize equipment application per owner across yielding work.

Create the apply queue over your spawn, liveness and apply operations; a newer request for the same player fences off the one still in flight, as in [roblox-equipment-queue.luau](../examples/snippets/roblox-equipment-queue.luau):

```luau
local queue = Queue.create({ spawn = spawn, active = active, current = current, perform = perform, warn = warn })
queue.request("player-1", "body-a")
queue.request("player-1", "body-b")
assert(queue.running("player-1") and queue.generation("player-1") == 2)

resume()
assert(#fences == 1 and fences[1] == false and #applied == 0)
resume()
assert(#fences == 2 and fences[2] == true and applied[1] == "body-b")
```

### State shape

`Queue<P,C>` retains latest pending body and per-owner generation.

Types and configuration are exported from [src/roblox/equipment-queue.luau](../src/roblox/equipment-queue.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [equipment-queue](../src/roblox/equipment-queue.luau) | `create`; `create(deps)` returns `dispose`, `forget`, `generation`, `invalidate`, `request`, `running` | `Deps`, `Queue` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject spawn, active/current body reads, perform and warn operations.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/equipment-queue.verify.luau --name "returns before stalled gear resolves and fences a stale request"
```

The [executable specification](../src/roblox/equipment-queue.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: returns before stalled gear resolves and fences a stale request.

### Invariants

Pending requests coalesce. Generations fence stale completion. Invalidate/forget/dispose revoke owned work.
The module table and every `create(deps)` queue are frozen; the dependencies are not.

## roblox-equipment-rig

Scope construction attempts, join meshes and settle equipment slots.

Bind the ownership lifetime and the bounded mesh cache to your host operations, roll back a refused attempt and settle a batch of slots, as in [roblox-equipment-rig.luau](../examples/snippets/roblox-equipment-rig.luau):

```luau
local lifetime = Rig.lifetime(ownership, adopt, report)
local meshes = Rig.meshCache(cache, 2)
local mesh = lifetime.attempt(function(): string?
	return meshes.resolve("head", step, clock)
end)
assert(mesh == "mesh:head" and not meshes.isInFlight("head"))
local refused = lifetime.attempt(function(): string?
	assert(ownership.current()).resources = 3
	return nil
end)
assert(refused == nil and owners[2].resources == 0)
local applied, failures = Rig.applyBatch(batchHost, state, { "head", "back" }, {}, {}, {}, retiredOwners, retiredPieces)
assert(#applied == 1 and failures[1].reason == "slot_locked")
lifetime.disposeLoose()
```

### State shape

`Ownership<O,C>` supplies lifetime/checkpoints; `MeshCache` and `BatchState` track bounded work and per-slot settlement.

Types and configuration are exported from [src/roblox/equipment-rig.luau](../src/roblox/equipment-rig.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [equipment-rig](../src/roblox/equipment-rig.luau) | `applyBatch`, `lifetime`, `meshCache`; `lifetime(ownership, adopt, report)` returns `afterExternal`, `assertCurrent`, `attempt`, `disposeLoose`, `withOwner` and the sentinel `stale`; `meshCache` returns `isInFlight`, `isRefused`, `refuse`, `refusedCount`, `reset`, `resolve` | `Ownership`, `MeshCache`, `Failure`, `BatchState`, `BatchHost` |

`stale` is a unique table that each `lifetime` creates.
`assertCurrent(fence)` raises it with `error(stale, 0)` when the fence answers false.
`afterExternal(fence, ok, value)` raises it when the fence answers false. A successful stale value is adopted and disposed first.
Catch the error with `pcall` and compare it with `stale` to tell stale work from a failure.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject ownership run/create/dispose/checkpoint/rollback, native mesh/adopt operations, recipes, fitting and reporting.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/equipment-rig.verify.luau --name "rolls back refused and throwing attempts without disposing the surrounding owner"
```

The [executable specification](../src/roblox/equipment-rig.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: rolls back refused and throwing attempts without disposing the surrounding owner.

### Invariants

Refused or throwing attempts roll back. Stale external results are disposed. Slot settlement does not dispose the surrounding owner.

## roblox-guild-bank

Settle authoritative profile inventory against a shared guild bank with durable holds and receipts.
Import [roblox/guild-bank](../src/roblox/guild-bank.luau), configure profile/ledger projections
and limits, then call `mount(dependencies)`. Call `bankLedger(core, dependencies)` to bind each
guild's bank to one atomic store.

Bind the shared bank to one atomic store, configure the host with your profile projections and mount it over your profile and membership ports, as in [roblox-guild-bank.luau](../examples/snippets/roblox-guild-bank.luau):

```luau
local bank = assert(GuildBank.bankLedger(bankRules, { store = scene.store, keyFor = keyFor, clock = clock }))
local guildBank = assert(GuildBank.configure(config).mount({
	bank = bank,
	materials = { { id = "copper_ore", label = "Copper ore" } },
	profileFor = profileFor,
	membershipFor = membershipFor,
	clock = clock,
	newOpId = newOpId,
}))
local deposited = guildBank.deposit(1, "copper_ore", 6)
assert(deposited.ok and profiles[1].inventory.copper_ore == 2)
local withdrawn = guildBank.withdraw(2, "copper_ore", 3)
assert(withdrawn.ok and profiles[2].inventory.copper_ore == 3)
local over = guildBank.withdraw(2, "copper_ore", 3)
assert(not over.ok and over.reason == "withdrawal_limit")
```

### State shape

The shared bank owns stock, withdrawals, receipt credits, operation fences and logs.
Profiles own pending deposit holds and unacknowledged receipt identities. The profile type is generic.
The host retains per-subject exclusion, recovery admission and cached bank projections.

### Operations and host requirements

`join` reconciles pending holds and receipt acknowledgments before admitting transfers.
`deposit` saves a profile debit before the bank mutation. `withdraw` verifies room, applies the shared
bank decision, saves receipt credits and acknowledges them. `refresh`, `projection` and `forget`
manage recovery and server views.

Configure ledger transitions, profile copy/inventory/ledger/capacity projections, receipt selection,
stack/transfer/display limits and matching recovery/receipt retention. Dependencies supply bank
read/atomic-apply ports, material labels, current/fresh membership, profile read/update/save, clock
and unique operation identities. Profile transforms must complete before returning and may retry.
Holds and receipts store the clock's value for retention.
Supply wall time comparable across servers and restarts; see [shared time](#shared-time).
The final callback acceptance governs saving; a missing callback cannot authorize a bank write.
Store replies must describe committed readback and distinguish uncertainty from definitive refusal.
Keep catalogs, profile schema, storage scope, role policy, session authority and native UI in the game.

`bankLedger(core, dependencies)` returns a `Bank` keeping one bank per fellowship under
`keyFor(fellowshipId)` in the supplied atomic `Store`. `core` is the configured guild bank
(`emptyState`, `projectState`, `apply`). Exact replays answer without writing, bank refusals are
definitive, any storage failure is ambiguous, and an unreadable stored bank refuses as `bank_invalid`.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/guild-bank.verify.luau
```

The [executable fixture](../src/roblox/guild-bank.verify.luau) composes actual bank and profile
ledger rules with neutral accounts. It checks deposits/claims, replay, member limits, lost replies,
callback retries, missing callbacks and missing bank readback.
The [durability fixture](../src/roblox/guild-bank-durability.verify.luau) mounts the host on a
`bankLedger` over a faulting store. It restarts the server between deposit and withdrawal and loses
withdrawal acknowledgements and deposit replies. It races members for the last stock, rereads
membership before every move, expires a departed member's receipt and settles a former guild's
receipt once, checking that every unit is in a bag, a hold, the stock or an unclaimed receipt.

### Invariants

- A durable profile debit precedes a deposit mutation on the shared bank.
- An uncertain deposit stays held until a known/voided operation fence settles it.
- Receipt credits are saved before acknowledgment and cannot be claimed twice.
- Missing bank state never authorizes clearing profile acknowledgment evidence.
- Final transform acceptance controls saving after retries.
- Holds beyond retention remain for audit; stale receipts expire only under current membership policy.

## roblox-hit-pause

Make melee contact readable on the client: briefly freeze the attacker's and target's playing animations on a confirmed hit and flash the target.
Import [roblox/hit-pause](../src/roblox/hit-pause.luau). It is presentation only: it never changes simulation, physics, hit resolution or input.

`create(host, durations?)` returns a `Pause`. `hit(class, bodies)` sets every playing track of each body to speed zero, remembering its previous speed, and returns the freeze length for `class`. Defaults are `DEFAULT_DURATIONS`: `light` 0.05 s, `heavy` 0.095 s and `finisher` 0.13 s; pass `Durations` to replace them. A track that is already frozen is not frozen again; its release time becomes the later of the pending and new release times. Each frame after a freeze, tracks whose release time has passed get their remembered speed back in the order they were frozen, but only if the track is still playing. The frame connection starts with the first freeze and disconnects when nothing is held. `release()` restores every held track at once and disconnects, for teardown. `held()` counts held tracks. `classify(heavy, finisher)` maps hit facts to a `HitClass`; `finisher` wins over `heavy`.

`flasher(host, style?)` returns a function that flashes a target and reports whether it did. A target that already shows a flash is skipped. Otherwise the host mounts a fill in `style.color` (default white) at starting fill transparency `style.fill` (default 0.4), fades it to fully transparent over `style.seconds` (default 0.09 s), and disposes it `style.linger` (default 0.02 s) after the fade. Defaults are `DEFAULT_FLASH`. A mount that returns no handle is disposed at once.

Create the pause and the flasher over your animation-track and highlight operations, freeze both bodies on a confirmed hit and let the frame step restore them, as in [roblox-hit-pause.luau](../examples/snippets/roblox-hit-pause.luau):

```luau
local pause = HitPause.create(host, { light = 0.05, heavy = 0.1, finisher = 0.2 })
local flash = HitPause.flasher(flashHost, { fill = 0.5, seconds = 0.1, linger = 0.05 })
local held = pause.hit(HitPause.classify(true, false), { "actor-a", "actor-b" })
assert(held == 0.1 and pause.held() == 2 and swing.speed == 0 and recoil.speed == 0)
assert(flash("actor-b") and not flash("actor-b"))
advance(0.1)
assert(pause.held() == 0 and swing.speed == 1.5 and recoil.speed == 1)
```

### State shape

A `Pause` holds, per frozen track, its previous speed and release time, in freeze order, plus the frame disconnect. A flasher holds only its resolved style.

Types and configuration are exported from [src/roblox/hit-pause.luau](../src/roblox/hit-pause.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [hit-pause](../src/roblox/hit-pause.luau) | `classify`, `create`, `flasher` and the constants `DEFAULT_DURATIONS` and `DEFAULT_FLASH`; `create` returns `held`, `hit`, `release`; `flasher` returns one function | `HitClass`, `Durations`, `Host`, `Pause`, `Rgb`, `FlashStyle`, `FlashHost` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

`Host` supplies `clock`, a frame-step `connect` that returns its disconnect, `tracks` (the playing tracks of a body), `speed`, `adjust` and `playing`. `FlashHost` supplies `present`, `mount` (target, colour and starting fill; returns a handle or nil and its dispose), `fade` and `schedule`. `clock` returns seconds from a steady clock of this client; the value is never stored or sent. A Roblox client binds them thinly.
The engine fragment `hit-pause-host` is not run by the snippet check:

```luau
local pause = HitPause.create({
	clock = os.clock,
	connect = function(step)
		local connection = RunService.RenderStepped:Connect(step)
		return function()
			connection:Disconnect()
		end
	end,
	tracks = function(body: Instance)
		local animator = body:FindFirstChildWhichIsA("Animator", true)
		return if animator then animator:GetPlayingAnimationTracks() else {}
	end,
	speed = function(track: AnimationTrack)
		return track.Speed
	end,
	adjust = function(track: AnimationTrack, speed: number)
		track:AdjustSpeed(speed)
	end,
	playing = function(track: AnimationTrack)
		return track.IsPlaying
	end,
})
```

The flash host checks for a named `Highlight` under the target, parents a new one with `FillColor`, `FillTransparency`, `OutlineTransparency = 1` and occluded depth, tweens `FillTransparency` to 1, and schedules its destruction with `task.delay`.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/hit-pause.verify.luau --name "merges overlapping freezes by extending the release without refreezing"
```

The [executable specification](../src/roblox/hit-pause.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: merges overlapping freezes by extending the release without refreezing.

### Invariants

- Only animation playback speed changes; simulation and input are untouched.
- Each held track is frozen once and restored once, to its speed before the first overlapping freeze.
- A track that stopped playing while frozen is not restarted.
- Overlapping freezes release at the latest requested time.
- A target never shows two flashes at once.

## roblox-input-bindings

Project configured keyboard/gamepad bindings, labels and chords.

Create the binding table from your action list, display labels and chord modifier, then match raw input and read device labels, as in [roblox-input-bindings.luau](../examples/snippets/roblox-input-bindings.luau):

```luau
local bindings = Bindings.create(actions, labels, "ButtonL1")
assert(bindings.keyboardLabel("close") == "Esc" and bindings.gamepadLabel("mount") == "LB+X")
assert(bindings.matches("jump", "ButtonA") and not bindings.matches("mount", "ButtonX"))
assert(bindings.matchesCode("mount", keys.G, keys))
assert(not bindings.matchesInput("mount", keys.ButtonX, keys, held))
heldChord = true
assert(bindings.matchesInput("mount", keys.ButtonX, keys, held))
assert(#bindings.forContext("world") == 2)
```

### State shape

`Action<C>` rows describe identity, context, keys, chord and touch affordance; the returned binding table indexes them.

Types and configuration are exported from [src/roblox/input-bindings.luau](../src/roblox/input-bindings.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [input-bindings](../src/roblox/input-bindings.luau) | `create`; `create` returns `forContext`, `gamepad`, `gamepadLabel`, `get`, `keyboardLabel`, `keyboardNames`, `matches`, `matchesCode`, `matchesInput`, `primaryKeyboard` | `Action` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply action rows, labels, modifier, enum-like key values and held-button query. Bind native events in the game.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run examples/input-bindings/run.luau
```

The [complete example](../examples/input-bindings/run.luau) includes configuration and executable assertions.

### Invariants

Chorded gamepad actions require the held modifier. Keyboard admission is independent. Context filtering returns only matching actions.

## roblox-input-contexts

Resolve native readiness against one deadline and adopt server templates.

Mount your planned server contexts through the surface operations, bind lookup to your instance operations and wait for an authored context and its actions under one deadline, as in [roblox-input-contexts.luau](../examples/snippets/roblox-input-contexts.luau):

```luau
local mounted = Contexts.mount(plan, surfaces, phases)
assert(mounted.phase == "ready" and #mounted.names == 2)
local input = Contexts.create(host)
local context = input.context(root, { "World" }, { "Jump" }, 5)
assert(context == world)
local action = input.action(context, "Jump")
assert(action == jump)
```

### State shape

`Template`, `Surfaces` and frozen `Mounted` readback describe context ownership.

Types and configuration are exported from [src/roblox/input-contexts.luau](../src/roblox/input-contexts.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [input-contexts](../src/roblox/input-contexts.luau) | `create`, `mount`; `create` returns `action`, `context` | `Template`, `Surfaces`, `Mounted` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject find/wait, clock, context/action conversion, names/minimum wait, surface queries and adoption.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/input-contexts.verify.luau --name "reuses existing server contexts and fails closed when their query throws"
```

The [executable specification](../src/roblox/input-contexts.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: reuses existing server contexts and fails closed when their query throws.

### Invariants

Readiness shares a deadline across the path. Wrong-class/missing actions refuse. Failed adoption/query cannot report a successful mount.

## roblox-input-profile

Coordinate device reach, action coverage and rollback-safe sessions.

Create the profiles with your phase names and start a session over your bind, thumbstick, dispatch and intent operations, as in [roblox-input-profile.luau](../examples/snippets/roblox-input-profile.luau):

```luau
local input = Profiles.create(profiles, { mounted = "mounted", refused = "refused" })
assert(input.parity(input.profile("travel")) and #input.reach(input.profile("travel"), "touch") == 3)
local session = input.start({
	profile = "travel",
	owns = { "move", "select", "confirm" },
	bind = bind,
	thumbstick = thumbstick,
	dispatch = dispatch,
	intent = intent,
})
assert(session.phase == "mounted" and session.press and session.move and session.stop)
assert(session.press("confirm", "gamepad") and session.move({ x = 0, y = 1 }, "keyboard"))
assert(not session.press("dodge", "keyboard"))
session.stop()
```

### State shape

`Profile` lists actions and affordances; `Session` owns admitted bindings until stop.

Types and configuration are exported from [src/roblox/input-profile.luau](../src/roblox/input-profile.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [input-profile](../src/roblox/input-profile.luau) | `create`; returned operations `coverage`, `deviceOfInputName`, `parity`, `profile`, `reach`, `start` and the constant `DEVICES` | `Device`, `TouchAffordance`, `Action`, `Profile`, `Session` |

`DEVICES` is the frozen list `keyboard`, `gamepad`, `touch`. `deviceOfInputName(name)` maps a native input type
name to a device. A name starting with `Gamepad` is `gamepad` and one starting with `Touch` is `touch`.
`Keyboard` and any name starting with `Mouse` are `keyboard`. Any other value, including a non-string, returns nil.

`start` checks in a fixed order and returns the first refusal.
First it refuses `dependencies_invalid` when the dependency table has a metatable or an unknown field.
It gives the same reason when any of `profile`, `owns`, `bind`, `thumbstick`, `dispatch` and `intent` is missing.
So a missing dependency is reported before an unknown profile.
Next it refuses `profile_unknown`, then `device_parity_broken`.
Then it refuses `dependencies_invalid` when `owns` is not a table or an operation is not a function.
Last come `owned_actions_invalid`, then `thumbstick_mount_failed` or `action_bind_failed` while mounting.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject bind, thumbstick, dispatch, intent and existing screen/button surfaces.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/input-profile.verify.luau --name "routes buttons, screen actions and movement across devices and rejects input after stop"
```

The [executable specification](../src/roblox/input-profile.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: routes buttons, screen actions and movement across devices and rejects input after stop.

### Invariants

Partial mounts roll back. Coverage is exclusive. Input after stop is ignored and owned bindings are released.

## roblox-inventory

Bind inventory reads, item mutation and receipt-backed reward bundles to an authoritative profile owner.
Import [roblox/inventory](../src/roblox/inventory.luau) and construct it with `create(config)`.

Create the service over your profile owner's configuration, then mutate items and commit one receipt-backed reward bundle, as in [roblox-inventory.luau](../examples/snippets/roblox-inventory.luau):

```luau
local inventory = Inventory.create(config)
assert(inventory.addItem(1, "ore", 3))
assert(inventory.getCount(peek, 1, "ore") == 5)
assert(inventory.removeItem(1, "ore", 1))
assert(not inventory.addItem(1, "key", 1))
local reward = { { id = "bar", count = 2 } }
assert(inventory.commitRewardTransaction(1, "reward-1", reward, 50, 7))
assert(not inventory.commitRewardTransaction(1, "reward-1", reward, 50, 7))
assert(inventory.hasItem(peek, 1, "bar", 2))
```

### State shape

`Inventory` maps item identities to counts. `RewardItem` is `{ id, count }`. The generic `Service<S,R,P>`
uses the game's subject, readable handle and profile types. It keeps no profile schema or durable store.
The game supplies context identity, inventory projection, capacity, receipt reads and reward projection.

### Operations and host requirements

`getItems`, `getCount` and `hasItem` accept the caller's reader, preserving reactive reads.
`addItem` and `removeItem` apply a guarded profile transform. `commitRewardTransaction` validates a
bundle and installs its inventory, rewards and receipt through one caller-provided projection.

Supply context/readable/peek/update operations; item admission, stack arithmetic and fit rules;
profile inventory read/write; receipt admission and reward projection; stack and receipt bounds.
`update` must finish its transform before returning. A true result means the final transform accepted;
the profile owner controls durable saving. Projectors must preserve their borrowed input.

Each transform rechecks its context and clears provisional acceptance when retried. Removal uses the
inventory seen by that transform. Reward bundles copy admitted item identities and counts before host work.
The game owns catalogs, profile shape, XP/currency policy, seasonal tracks, authority and native lifetime.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/inventory.verify.luau
```

The [executable fixture](../src/roblox/inventory.verify.luau) supplies a profile cell, context,
inventory policy and reward projector. It exercises active and lost authority, retries, capacity,
malformed rewards and receipt replay. See the [signature appendix](api-signatures.md#signature-appendix) for exact generic contracts.

### Invariants

- A refused mutation preserves the profile and its receipts.
- New stacks respect capacity; existing stacks can grow in an overfull bag under supplied fit policy.
- The final transform's context and result govern acceptance after a retry.
- A reward bundle and its receipt are projected together; replay cannot apply twice.
- Returned bags are detached, and caller changes cannot rewrite an admitted reward bundle.

## roblox-leased-record-session

Coordinate durable lease acquisition, record hydration, takeover fencing and payload saves over opaque
record schemas. Import [roblox/leased-record-session](../src/roblox/leased-record-session.luau) and
call `configure(config)`. It composes the configured lease store, profile-session rules and record store.

Configure the coordinator with your lease, session and record rules, acquire the lease and hydrate the record, then save a payload under that lease, as in [roblox-leased-record-session.luau](../examples/snippets/roblox-leased-record-session.luau):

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

### State shape

`Accepted<R>` contains the acquired lease, mutable profile-session state and authoritative
`record-store.Accepted<R>` snapshot. Saved outcomes carry the renewed lease even when a later stage
fails. The opaque record `R` remains owned by the adopter; projections expose only the subject identity
and payload replacement needed by the save coordinator.

### Operations and required host operations

`acquireAndHydrate` takes dependency ports and zone/subject/session/acquisition identities. It acquires
the lease, fences the previous owner's record partition, reads the requested record and opens a session
from the persisted expiry. On failure it attempts release and reports release uncertainty separately.
An old lease without a known partition requires the host's complete partition family before takeover.

`savePayload` marks the configured dirty reason, begins a save, renews the lease, checks the captured
snapshot and game-provided payload replacement, then runs record compare-and-swap and completes the
session. Supply a clock that is [shared time](#shared-time) and store read/atomic-update operations. These may yield; the stored
expiry and session completion rules fence late replies. Backend transforms must be side-effect free.

Keep storage scope, schemas/migrations, payload policy, subject projection, duration and dirty-reason
selection in the adopter. The record codec and replacement must return detached valid data, preserve
unmodified fields and perform no I/O. Native scheduling and gameplay authority are host responsibilities.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/leased-record-session.verify.luau
```

The [fixture](../src/roblox/leased-record-session.verify.luau) uses an alternate record shape,
numeric payload, four-revision ceiling, schema-seven lease, twenty-unit expiry and fake store/clock.
It includes final callback retry conflicts, uncertain readbacks, hydration failure, takeover fencing,
lease-length reply delays at renewal and storage, and game payload refusal.
Its Verify scheduler also suspends an old payload write after renewal while a second coordinator
lawfully takes over and saves, both within one partition and across partitions. Resuming the old
write preserves the takeover fences and new committed record; the old session remains dirty and lost.
It also owns exact acquisition replay, duplicate refusal before hydration, failed release reporting,
expiry during hydration, renewal refusal before record writes and dirty-generation retention after
conflicted or ambiguous saves. Adopters retain their actual schema/payload projection, storage adapter,
partition-family and retirement bindings; these fixtures do not certify native storage durability.

### Invariants

- A failed read is never interpreted as an absent record.
- Compare-and-swap checks the full captured record on every callback invocation.
- A successful store result must contain the exact desired committed record.
- Takeover fences the prior partition before accepting a new session.
- Hydration failure releases the acquired lease or reports why release is uncertain.
- Save failure retains dirty state and reports the renewed lease when one was persisted.
- Lease expiry fences completions even after a successful backend write.
- Payload replacement preserves opaque record fields and leaves the captured snapshot unchanged.

## roblox-mail

Coordinate receipt-backed mail delivery between authoritative profiles and an envelope store.
Import [roblox/mail](../src/roblox/mail.luau), call `configure(config)`, then `create(dependencies)`.
Call `inbox` to bind envelopes and per-player indexes to one store, and `hub` for a per-viewer mailbox panel.

Configure the mail host with your mailbox rules and profile projections, create it over your envelope store and session ports, then send and claim one attachment exactly once, as in [roblox-mail.luau](../examples/snippets/roblox-mail.luau):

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

### State shape

The pure mailbox supplies `Envelope` and `Pointer` shapes. Envelopes contain sender and recipient
identities, optional character identities, attachments, timestamps and a durable decision phase.
Profiles retain pending hold/claim pointers and the transaction ledger under game-owned projections.
The host keeps only in-flight exclusion and rate windows in memory.

### Operations and host requirements

`send` reserves inbox space, prepares an envelope, holds attachments and dispatches it.
`claim`, `returnMail` and `expire` choose durable outcomes. `recover` completes interrupted effects;
`admit` reconciles pointers on profile admission. `status` reads a participant's envelope.

Supply configured mailbox operations, profile lookup/update/commit, character and pointer
projections, identity decoding, storage and transaction namespaces, sender decoding and limits.
The profile commit port must atomically install its effect and transaction receipt, replay without
duplicating effects and report the actual durability outcome. Update callbacks may retry.

Per-instance dependencies supply envelope reads/atomic updates, active contexts, recipient lookup,
tradeability and send policy, inbox reservation/release, clock, TTL and session fencing selection.
Store updates must return the committed readback; uncertain writes are reconciled by reading.
Envelope timestamps are stored and compared on every server.
Supply wall time comparable across servers and restarts; see [shared time](#shared-time). Keep native player decoding, names, schemas and storage scope
in the game. When session fencing is enabled, both profile and envelope character identities must match.

`inbox(dependencies)` returns an `Inbox` over one atomic `Store`: envelopes under `envelopeKey(id)`
and a bounded per-player index under `indexKey(userId)` holding at most `limit` envelopes, which may
not exceed `maxPointers`. `reserve` adds an envelope to the sender's and recipient's indexes, answers
a replay of the same request, and refuses a changed replay as `request_conflict` or a full index.
`release` and `releaseRecipient` free the slots; `list` reads one player's index. The stored envelope
key must be the `envelopeKey` prefix followed by the id. Invalid dependencies return `dependencies_invalid`.

`hub(dependencies)` creates the service over `HubDependencies.inbox` and returns a `Hub`.
`projection(userId)` binds the viewer's current session and returns a `HubView`. It holds availability,
`HubRow`s for the viewer's character, the used index count against `maxEntries`, the latest
`HubReply`, and coin and tradeable stacks (capped by the optional `unboundCount`). It also holds a fresh `requestId`
from `newId` and the recipients found by the last lookup. The first projection after a session change
reloads the inbox. Loading admits the viewer, re-reserves an envelope found only in the index (or
cancels it when the recipient's index is full) and recovers each entry. It lists what is still open:
mail in transit or being decided, and expired mail for its sender only. A row reports `canClaim` for
the recipient before expiry and `canReclaim` for the sender of expired mail. It also reports `stored` once the
`returnWindowSec` after expiry or return has passed, whole `daysLeft`, a subject from the first item
label or `coinSubject`, and character names from `characterName` or `unknownName`.

`intent(player, request)` decodes the subject, requires the viewer's current session and its own
player from `playerFor`, and enforces the configured rate window. It accepts exactly these shapes.
`{ kind = "send", requestId, recipientId, recipientCharacterId, attachments }`,
`{ kind = "lookup", characterName }` (through the optional `recipients` resolver),
`{ kind = "refresh" }`, and `{ kind = "claim" | "return" | "retry", id }`. A retry recovers only mail the
viewer can read. Unknown fields refuse as `request_invalid`; a busy or flooded viewer gets `mail_busy`;
a replaced session gets `session_replaced`; a thrown dependency becomes a pending `mail_unavailable`.
Each reply reloads the inbox and stays on the view until the next session. `refresh` reloads directly;
`forget` drops the viewer's panel state. `account` projects coin and inventory from a profile.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/mail.verify.luau
```

The [executable fixture](../src/roblox/mail.verify.luau) uses neutral accounts and injectable
faults. It demonstrates uncertain writes, repeated requests, one-time delivery, interrupted claim
admission, unreadable decisions, character replacement and return to sender.
The [durability fixture](../src/roblox/mail-durability.verify.luau) mails an offline recipient,
stops the process at the hold, accept, grant and terminal boundaries, and races a claim against
expiry. It shows an inbox cap and expired mail held for its sender after the return window. It also
retries a terminal cleanup save without a second refund and refuses an attachment bound after the
inbox reservation.
The [hub fixture](../src/roblox/mail-hub.verify.luau) runs the panel over a real `inbox` store.
It stops the process at every send and claim write and recovers through a fresh hub. It replaces the
sender's session during a read or the hold, suspends a claim while the recipient returns the mail,
hides mail for another character on the same account, and holds the index cap and request conflicts.

### Invariants

- Reusing a request with different participants or attachments refuses the conflict.
- A hold and its pointer are installed together through an idempotent transaction.
- A durable decision precedes delivery; retries cannot duplicate the transfer.
- Unreadable decisions remain pending without authorizing new effects.
- Replacement characters cannot receive another character's attachment.
- Inbox release and pointer cleanup remain recoverable after the transfer settles.
- A claimed envelope never returns or expires, and a returned envelope never delivers.
- A panel lists and acts only for the viewer's current character and session.

## roblox-map

Bind the map renderer and viewport to mounted markers, pan, player and waypoint through host operations.

### State shape

The adapter owns the renderer's update state, the last pan, player point, waypoint view and visibility it sent,
and one entry per mounted marker keyed by zone and point of interest. `Sample<K>` is the renderer input without
`previousUpdateState`. `MarkerRow` is `zoneId`, `poiId` and the projected `x`, `y`; `WaypointView` adds
`edgeClamped`; `ScreenPoint` is `x`, `y`. `Waypoint` is one tracked world point in a zone.

Types and configuration are exported from [src/roblox/map.luau](../src/roblox/map.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [map](../src/roblox/map.luau) | `create`, `waypoint`; `create` returns `dispose`, `mounted`, `sample`, `updateState`; `waypoint` returns `arrived`, `clear`, `get`, `set`, `tracked` | `ScreenPoint`, `MarkerRow`, `WaypointView`, `Host`, `Sample`, `Config`, `WorldPoint`, `Waypoint` |

`create({ compose, host })` takes the `compose` of a configured [map renderer](#map). `sample(input)`
composes with the adapter's own update state and returns `true`. It returns `false, "sample_refused"` when the
renderer rejects the input and `false, "disposed"` after disposal; a refusal changes nothing. A composed sample
sends `setVisible` when the surface's enabled state changes. When the update policy produced a viewport, the
adapter diffs it against what is mounted. It sends `setPan`, `setPlayer` and `setWaypoint` only when their values
change. It sends `mountMarker` for a new marker, one `moveMarker` for a marker whose projection changed and one
`unmountMarker` for a marker that left the viewport. `mounted()` counts markers holding a handle. `updateState()` returns a copy of the policy state.

`waypoint({ radius, normalize })` tracks one world waypoint. `set(zoneId, point)` replaces it and refuses
`zone_invalid` or `position_invalid`. `clear()` reports whether one was set and `get()` returns it.
`tracked(zoneId)` returns the renderer's `trackedWaypoint` for that zone through `normalize`, or nil in another
zone; `arrived(zoneId, point)` is true within `radius` of it in the same zone, edge inclusive.

The fragment mounts one sample with a tracked waypoint, from [roblox-map.luau](../examples/snippets/roblox-map.luau):

```luau
local map = MapAdapter.create({ compose = renderer.compose, host = host })
waypoint.set("hall", { x = 50, z = 62.5 })
local mounted = map.sample({
	preferredInput = "touch",
	sample = { atSeconds = 1, player = { u = 0.5, v = 0.5 }, markerRevision = 0 },
	zoneId = "hall",
	markerRows = records,
	exploredMap = { hall = { gate = true, well = true } },
	imageScale = 2,
	trackedWaypoint = waypoint.tracked("hall"),
})
```

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply `mountMarker(row) -> handle?`, `moveMarker(handle, row)`, `unmountMarker(handle)`, `setPan(pan)`,
`setPlayer(point)`, `setWaypoint(view?)` and `setVisible(boolean)`. Coordinates are normalized to the map
window; the host scales them to its frames. A handle is whatever the host mounts. Returning nil from
`mountMarker` reports a failed mount. The waypoint helper takes `normalize(zoneId, worldPoint)`, usually the
[map coordinates](#map) projection over the zone's bounds.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/map.verify.luau --name "moves a changed marker once, unmounts a removed one once and mounts an added one"
```

The [executable specification](../src/roblox/map.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: moves a changed marker once, unmounts a removed one once and mounts an added one.

### Invariants

A quiet sample and a due sample that changes nothing make no host call. An unchanged marker costs nothing, a
moved one costs one move, a removed one is unmounted once. A failed mount is not retried until its row changes
or it leaves and returns. A disabled surface is hidden once and keeps its markers. `dispose` unmounts every
marker, clears the waypoint and hides the surface once; later samples are refused without a host call.
The pan, the player point, a marker and the waypoint are each sent again when either coordinate changes.
The waypoint is also sent again when only its `edgeClamped` flag changes.
`tracked(zoneId)` is nil for a waypoint set in another zone even when `normalize` could place it.

## roblox-market-profile-wallet

Project a market wallet from an authoritative profile and apply paired writes as deltas.
Import [roblox/market-profile-wallet](../src/roblox/market-profile-wallet.luau), call
`configure(config)`, then `create(dependencies)`.

Configure the wallet host with your profile projections, create one wallet over the profile owner's read, update and save operations and apply a paired read and write, as in [roblox-market-profile-wallet.luau](../examples/snippets/roblox-market-profile-wallet.luau):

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

### State shape

The profile type and item source are generic. The configured projections expose coin, inventory,
market ledger and tradeable goods. `Wallet` supplies `read`, `write` and `room` to settlement.
Each instance remembers one paired read; the profile owner retains authoritative state and durability.

### Operations and host requirements

`read` composes the current wallet and captures its baseline. `write` consumes that baseline,
applies the successor's deltas to the latest profile, installs its ledger and requests a durable save.
`room` reports current item room. `applyDelta` exposes the same pure projection for independent checks.

Configure wallet codecs, item source, profile projections, tradeable-goods policy, account writer,
capacity, entries, fit and unbound-count rules. Dependencies supply subject identity, material ids,
profile read/update/save operations and stack/entry bounds. Updates must complete their transform
before returning and may retry. A save must report settled durability. Keep one owning wallet
coordinator per session and retain uncertain writes for settlement recovery.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/market-profile-wallet.verify.luau
```

The [executable fixture](../src/roblox/market-profile-wallet.verify.luau) uses real wallet/stack
rules with a neutral profile. It checks concurrent rewards, paired-write consumption, bound removals,
capacity, callback retries and uncertain saves.

### Invariants

- Writes preserve rewards or inventory changes received after the paired read.
- A consumed or missing baseline cannot authorize another write.
- Negative balances, bound removal and capacity overflow preserve the refused profile.
- The final transform's acceptance determines whether saving proceeds after a retry.
- Success requires the profile owner to confirm durable saving.

## roblox-market-settlement

Coordinate an authoritative wallet with a shared order book without assuming cross-store atomicity.
Import [roblox/market-settlement](../src/roblox/market-settlement.luau) and call
`configure(config).create(dependencies)`. Call `bookLedger(core, dependencies)` to bind the order
book's `BookService` to one atomic store.

Configure settlement with your wallet transitions, bind the order book to an atomic store with bookLedger and settle one listing, purchase and claim between two wallets, as in [roblox-market-settlement.luau](../examples/snippets/roblox-market-settlement.luau):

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

### State shape

The wallet contains coin, goods, pending consign/buy operations and claimed receipt identities.
The order book contains listings, durable operation fences and unacknowledged receipts.
The coordinator keeps one in-memory exclusion flag per instance; durable recovery lives in those stores.

### Operations and host requirements

`consign` saves a goods debit before listing; `buy` saves a coin hold before filling an order.
`cancel` claims returned goods. `claimAll` saves eligible receipt credits as one wallet batch before
acknowledgment. `heal` resolves pending operations by writing a durable known/voided book fence.

Supply configured wallet transitions, book receipt projection and the wallet's matching recovery
retention. Bind the book's atomic `apply` and `read` ports, authoritative wallet read/durable write,
optional per-item room, a clock and unique operation identities.
The clock must give wall time comparable across servers and restarts; see [shared time](#shared-time). A definitive refusal may
refund; an uncertain outcome must remain pending. Only one coordinator may own a session's wallet.
Wallet writes must report settled durability and preserve the profile transaction/lease policy.
The game retains catalog policy, realm admission, storage namespaces, wallet projection and native UI.

`bookLedger(core, dependencies)` returns a `BookService` that keeps one order book per realm and
material under `keyFor(realm, material)` in the supplied atomic `Store`. `core` is the configured
order book (`emptyState`, `projectState`, `apply`). An exact command replay answers without writing;
a book refusal is definitive and writes nothing; any storage failure, including one after the write
landed or a retried transform that refuses after an earlier attempt produced a state, is ambiguous.
An unreadable stored book is refused as `book_invalid`. Missing dependencies return
`dependencies_invalid`.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/market-settlement.verify.luau
```

The [executable fixture](../src/roblox/market-settlement.verify.luau) binds pure configured book
and wallet transitions to in-memory ports. It checks conservation through fees, duplicate claim
recovery, lost replies, failed wallet saves, void fences and retention-bound audit holds.
The [recovery fixture](../src/roblox/market-recovery.verify.luau) runs four wallets against a
`bookLedger` over a store that fails before a write, loses the reply after one, or runs a transform
twice. It stops at every single point between debit, book write, settle, claim and acknowledgment,
races buyers and cancels, and audits that no coin or unit appears or vanishes.

### Invariants

- A book mutation follows a durable wallet debit or hold.
- An uncertain book outcome never authorizes a refund without a committed void fence.
- Receipt credits are durable before acknowledgment; replay cannot credit them twice.
- Claims which exceed item room remain on the book.
- Expiry sweep failure does not block already-visible claims.
- Holds beyond recovery retention remain for audit rather than risking duplicate credit.

## roblox-market

Coordinate market admission, catalog limits, cached book projections, merchant trades and item search.
Import [roblox/market](../src/roblox/market.luau), call `configure(config)`, then `mount(dependencies)`.

Bind the order book to your atomic store, configure the host and mount it over your catalog, wallets and admission policy, then list, buy and trade with the merchant, as in [roblox-market.luau](../examples/snippets/roblox-market.luau):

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

### State shape

`Catalog` describes material identities, labels, merchant prices and operation/search limits.
`Item<R>` contains display and filtering facts with the consumer's rarity type `R`.
Each host instance caches books, per-subject settlement handles, recovery admission and search filters.
Authoritative coin, goods and receipt state remain in the supplied wallets and books.

### Operations and host requirements

`join` and `refresh` heal pending operations, claim receipts and refresh books.
`list`, `buy`, `cancel`, `listItem` and `buyItem` enforce admission and configured limits before
calling settlement. `npcSell` and `npcBuy` make a single durable wallet transition at catalog prices.
`search`, `searchItems`, `listable` and `projection` return server-owned views; `forget` releases caches.

Configure item facts, item-category policy, filter matching, settlement, book search, merchant wallet
transition, fee display and bounds. The instance supplies catalog, book ports, authoritative wallets,
subject realm lookup, trading permission, a clock and operation identities.
The clock must give wall time comparable across servers and restarts; see [shared time](#shared-time). Wallets must expose
available room as well as durable reads/writes. Use one host per owning profile lifetime.
Keep actual catalogs, class/equipment policy, authentication, storage scope and UI in the game.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/market.verify.luau
```

The [executable fixture](../src/roblox/market.verify.luau) binds real order-book, wallet and
settlement systems to neutral catalogs. It exercises item purchases, custom rarity projections,
merchant prices, refused filters, permission loss and cache readmission.
The [durability fixture](../src/roblox/market-durability.verify.luau) mounts the host on live
profiles through `market-profile-wallet` and a faulting `bookLedger`. It restarts the server between
listing, sale and payout, loses listing replies, races buyers and cancels for single items, expires
listings, holds sellers to the cross-book cap and audits conservation after each step.

### Invariants

- Shared-book trading requires permission and completed recovery admission.
- Merchant trades use the catalog's floor/ceiling and do not depend on shared-book permission.
- Purchases which exceed wallet room refuse before holding coin.
- Search filters are decoded and results come from server-owned cached books.
- Recovery failure remains pending and observes the configured retry interval.
- Display projections never write authoritative profiles.

## roblox-messaging

Publish and receive typed notices over injected messaging.

Bind one topic to your messaging host and decoder, subscribe, publish and release the subscription, as in [roblox-messaging.luau](../examples/snippets/roblox-messaging.luau):

```luau
local rooms = Messaging.bind(host, "rooms", decode)
local release = assert(rooms.subscribe(function(notice: Notice)
	table.insert(received, notice.room)
end))
rooms.publish({ room = "hall" })
assert(#received == 1 and received[1] == "hall")
release()
rooms.publish({ room = "vault" })
assert(#received == 1)
```

### State shape

`Host` carries `available`, `spawn`, `publish`, `subscribe` and `warn`. The notice decoder is the third argument of `bind`, not a `Host` field.
`bind` returns `publish` and `subscribe` for one topic.

Types and configuration are exported from [src/roblox/messaging.luau](../src/roblox/messaging.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [messaging](../src/roblox/messaging.luau) | `bind`, `native`; `bind(host, topic, decode)` and `native(resolve)` each return `publish`, `subscribe` | `Host` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject `available`, `spawn`, `publish`, `subscribe` and the `warn` error report in `Host`, and pass the notice decoder to `bind`; own the returned disconnect.

`native(resolve)` provides the publish and subscribe operations for `bind`. It resolves MessagingService on each operation, passes through the original message and returns a disconnect function that runs at most once. Direct users receive host errors. The bound transport reports them through the configured warning handler.

The bound transport asks `host.available()` on every `publish` and `subscribe`.
When it is false, `publish` calls `host.warn("publish", "messaging_unavailable")` once and returns.
It does not call `spawn` or the host's `publish`, queues nothing and does not throw.
`subscribe` then calls `host.warn("subscribe", "messaging_unavailable")` and returns nil without asking the host to subscribe.
A failed host publish reports `warn("publish", failure)` from the spawned call.
A failed host subscribe reports `warn("subscribe", failure)` and returns nil.
A failed disconnect reports `warn("unsubscribe", failure)`.
Both unavailable reports appear in [roblox-messaging.luau](../examples/snippets/roblox-messaging.luau):

```luau
online = false
rooms.publish({ room = "cellar" })
assert(rooms.subscribe(function(_notice: Notice) end) == nil)
assert(#warnings == 2 and warnings[1] == "publish:messaging_unavailable")
assert(warnings[2] == "subscribe:messaging_unavailable" and #received == 1)
```

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/messaging.verify.luau --name "fanout decodes notices, isolates unavailable service and disconnects"
```

The [executable specification](../src/roblox/messaging.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: fanout decodes notices, isolates unavailable service and disconnects.

### Invariants

An unavailable publication or subscription is reported through `warn` with `messaging_unavailable`, once per call.
An unavailable publication is dropped, never queued. Malformed notices do not dispatch. Cleanup disconnects the subscription.

## roblox-movement-intake

Validate authoritative movement against body epochs, ordering and speed bounds.

Start the authority over your remote, step, player and snapshot ports, admit a player, and let a step acknowledge committed movement and revoke an impossible displacement, as in [roblox-movement-intake.luau](../examples/snippets/roblox-movement-intake.luau):

```luau
local authority = MovementIntake.start(dependencies)
assert(authority.phase == "movement_authority_started")
assert(authority.admitPlayer(player))
host.receive(true, player, { sequence = 1, epoch = 1, intent = { x = 1, z = 0 } })
body.x = 2
host.step()
local ack = host.acks[#host.acks]
assert(ack.epoch == 1 and ack.sequence == 1 and ack.acceptedCount == 1)
assert(host.applied.x == 1 and host.snapshots[#host.snapshots].x == 2)
body.x = 600
host.step()
```

### State shape

`State` retains epoch/sequence, baseline and motion budget; `Observation` and `Ack` carry host readback.

Types and configuration are exported from [src/roblox/movement-intake.luau](../src/roblox/movement-intake.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [movement-intake](../src/roblox/movement-intake.luau) | `start` | `Point`, `State`, `Observation`, `Normalized`, `Ack`, `Dependencies`, `StopResult`, `Started`, `Refused` |

`start` returns a frozen `Started` with `admitPlayer`, `removePlayer`, `stop` and `dispose`, or a frozen `Refused`.
`dispose` is the same function as `stop`. Either disconnects both ports, revokes every admitted player and returns
one frozen `StopResult`; every later call to either returns that same result.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject body/session observations, clock, world admission, movement normalization, correction and acknowledgment.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/movement-intake.verify.luau --name "refuses and restores a same-body frontier displacement"
```

The [executable specification](../src/roblox/movement-intake.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: refuses and restores a same-body frontier displacement.

### Invariants

A stale body or epoch cannot move a replacement. Distances are planar, over the observed `x` and `z`.
A step revokes a player whose body moved more than 24 studs from the last accepted position.
It also revokes one that moved more than 24 studs plus 48 studs per second from the start of the speed window.
A changed travel revision accepts the step instead and restarts the window.
The window starts at admission and restarts at the first accepted step one second or more after it began.
A displacement revoke calls `control.restore(body, x, z)` with the window start, not the last accepted position.
The body can therefore move back by everything it travelled in that window.
When `restore` returns true the final snapshot is the body's position after the restore.
When it returns false or throws, no final snapshot is written. No other revoke calls `restore`.

## roblox-movement-sender

Send client movement through an epoch handshake and acknowledgment ledger.

Start the sender over your remote, heartbeat, input action and camera ports, activate the current body and let acknowledged epochs ride on the held movement it sends, as in [roblox-movement-sender.luau](../examples/snippets/roblox-movement-sender.luau):

```luau
local sender = MovementSender.start(dependencies)
assert(sender.phase == "movement_sender_started")
assert(sender.activate(body) and host.enabled)
local handshake = host.sent[1]
host.acknowledge({ epoch = 7, sequence = handshake.sequence, intent = handshake.intent, acceptedCount = 1 })
assert(host.action({ x = 1, y = 0 }))
local held = host.sent[#host.sent]
assert(held.epoch == 7 and held.intent.x == 1 and held.intent.z == 0)
assert(sender.revoke(body) and not host.enabled)
local stopped = host.sent[#host.sent]
```

### State shape

Each connect port may return an unsubscribe function or a connection with a `Disconnect` method. Cleanup runs once per acquired subscription.
The connection retains body epoch, pending sequence samples, resend timing and held planar movement.

Types and configuration are exported from [src/roblox/movement-sender.luau](../src/roblox/movement-sender.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [movement-sender](../src/roblox/movement-sender.luau) | `start` | `Planar`, `Refused`, `Stopped`, `Started`, `StartResult`, `Payload`, `Connection`, `Subscription`, `Dependencies` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject start/stop/heartbeat/ack wiring, body placement observations, clock and network submission.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/movement-sender.verify.luau --name "echoes the acknowledged body epoch and clears held movement when placement invalidates it"
```

The [executable specification](../src/roblox/movement-sender.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: echoes the acknowledged body epoch and clears held movement when placement invalidates it.

### Invariants

Placement invalidation clears held movement. Acknowledgments reclaim only admitted samples. Invalid authority stops submission.

## roblox-nameplates

Decide how overhead name plates look, fade, size and share the screen, and cache the costly sight checks behind them.

Build the plate model from your tones, lay out one plate, fade it by distance and admit it to the screen through the sight cache, as in [roblox-nameplates.luau](../examples/snippets/roblox-nameplates.luau):

```luau
local model = Nameplates.model({
	tones = {
		npc = { widthPx = 160, heightPx = 52, nameTextSizePx = 20, minimumTextHeightPx = 16, maxDistance = 40 },
	},
	healthBar = { heightPx = 14, gapPx = 3, textSizePx = 12, levelWidthPx = 36 },
})
local sights = Nameplates.sightCache(0.25)
local meta = assert(model.meta("Ann", "npc", 3, "Smith"))
local layout = model.layoutFor(meta, 390)
local view = model.viewForDistance(meta.tone, 38)
local sight = sights.read("actor-a", true, 0, probe)
local shown =
	Nameplates.admitsToScreen({ visibleAtDistance = view.visible, occluded = sight.occluded, focused = false })
```

### State shape

`Meta` names a plate's text, tone, level and role line. `ToneStyle` configures each tone's size, range, health bar and
the narrower ambient band a hostile tone uses until focused. `Layout` is the resolved plate size and line split.

Types and configuration are exported from [src/roblox/nameplates.luau](../src/roblox/nameplates.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [nameplates](../src/roblox/nameplates.luau) | `model`, `screen`, `sightCache`, `passGate`, `admitsToScreen`, `fade`, `sameDistanceView`, `defaultMeasure`, `labelWidthPx`, `roleLineTopPx`, `secondaryTextSizeFor`, `maxLabelWidthFor` | `Meta`, `ToneStyle`, `HealthBar`, `ModelConfig`, `Model`, `Layout`, `Measure`, `DistanceView`, `Sight`, `SightCache`, `PassGate`, `Admission`, `ScreenConfig`, `Screen`, `ScreenRect`, `ScreenPlate`, `ScreenPlacement` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply the tones, health bar metrics and an optional text measure and role-line decorator; render plates in the game,
probe line of sight inside `SightCache.read` and pass clock times to the cache and pass gate.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/nameplates.verify.luau --name "keeps a focused or homeward hostile plate up past the ambient engagement band"
```

The [executable specification](../src/roblox/nameplates.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: keeps a focused or homeward hostile plate up past the ambient engagement band.

### Invariants

Plates fade only in the last part of their range and never past it. Focused plates are placed before ambient ones.
Each plate's sight is measured at most once per refresh interval, and recomputation waits for the pass gate.

## roblox-npc-motion

Project bounded planar movement and repair externally displaced bodies.

Create the movement and projection helpers from your tuning, step a body toward its target inside its leash and plan the transform to apply, as in [roblox-npc-motion.luau](../examples/snippets/roblox-npc-motion.luau):

```luau
local movement = Motion.movement(1e-6)
local projection = Motion.projection({ epsilon = 1e-4, facingEpsilon = 0.01, minimumDt = 0.001 })
local step = movement.moveToward(home, target, 2.5)
assert(step.x == 1.5 and step.y == 7 and step.z == 2)
assert(movement.insideLeash(home, 5, step))
local pose, changes = projection.plan(nil, observed, step, target, 0.1)
assert(changes.transform and pose.planarSpeed == 25)
local _, settled = projection.plan(pose, { position = pose.position, facing = pose.facing }, step, target, 0.1)
assert(not settled.transform)
local _, displaced = projection.plan(pose, observed, step, target, 0.1)
assert(displaced.transform)
```

### State shape

`Point`/`Planar` describe geometry; `Projection` and `Changes` compare cached and observed transforms.

Types and configuration are exported from [src/roblox/npc-motion.luau](../src/roblox/npc-motion.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [npc-motion](../src/roblox/npc-motion.luau) | `distance`, `movement`, `projection`; `movement` returns `insideLeash`, `moveToward`; `projection` returns `anchoredSurfaceY`, `groundedPivotY`, `plan` | `Planar`, `Point`, `Observed`, `Projection`, `Changes` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply epsilon/timing tuning, observed position/facing, grounding and native pivot application.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/npc-motion.verify.luau --name "limits planar movement, preserves elevation and admits the leash edge"
```

The [executable specification](../src/roblox/npc-motion.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: limits planar movement, preserves elevation and admits the leash edge.

### Invariants

Steps cannot overshoot. Elevation is preserved. Leash edges are inclusive and displaced bodies receive corrective projection.

## roblox-party

Apply immutable party membership through an atomic store.

Configure the party host with your membership rules and schema, mount it over your atomic store port and open, invite and read one party, as in [roblox-party.luau](../examples/snippets/roblox-party.luau):

```luau
local host = Party.party({ core = core, schemaVersion = 2, maxText = 128 })
local mounted = host.mount({ store = store, keyForParty = keyForParty, readMembership = readMembership })
local parties = assert(mounted.service, mounted.reason)
local opened = parties.open({ partyId = "party-1", realmId = "realm", founderId = "player-1", at = 0 })
assert(opened.ok and not opened.replayed)
local invited = parties.invite({
	partyId = "party-1",
	accountId = "player-2",
	invitedBy = "player-1",
	targetRealmId = "realm",
	at = 1,
})
assert(invited.ok and writes == 2)
local read = parties.read("party-1")
assert(read.ok and read.found and writes == 2)
```

### State shape

`PartyOutcome` and `MountResult` distinguish accepted/readback/refused results over configured membership state.

Types and configuration are exported from [src/roblox/party.luau](../src/roblox/party.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [party](../src/roblox/party.luau) | `party`; `party` returns `mount` | `StoreOutcome`, `Store`, `Dependencies`, `PartyOutcome`, `Service`, `MountResult`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject the [kernel store port](api.md#kernel-store), key builder, membership reader and
exact schema. The port supplies fresh reads and atomic updates through
the kernel Result envelope. Reads do not invoke an update callback.
Pass the configured membership rules directly; their method ports are read-only.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/party.verify.luau --name "retries pure transforms and refuses old schemas without rewriting them"
```

The [executable specification](../src/roblox/party.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: retries pure transforms and refuses old schemas without rewriting them.

### Invariants

Retried transforms do not leak captured results. Foreign schema and mismatched readback refuse.
Creation and updates compare the complete detached record, including fields beyond its clock.
No-write replays confirm that exact snapshot through the real reader before granting authority.
Known absence comes from a successful fresh read; a speculative callback cannot prove it.

## roblox-professions

Coordinate profession requests with authoritative world/profile commits.

Create the profession host over your profile, world and commit operations, route a decoded request into it and step it on your clock, as in [roblox-professions.luau](../examples/snippets/roblox-professions.luau):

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

### State shape

`ProfilePort`, `World` and typed payloads describe observed inputs and durable effects.

Types and configuration are exported from [src/roblox/professions.luau](../src/roblox/professions.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [professions](../src/roblox/professions.luau) | `decodeIntent`, `new`; `new(deps)` returns `forget`, `handle`, `harvestedSlots`, `interrupt`, `step` | `Fields`, `CommitResult`, `ProfilePort`, `SkinTarget`, `World`, `WorkKind`, `GatherPayload`, `SkinPayload`, `CraftPayload`, `WorkPayload`, `WorkMetadata`, `GatherEntry`, `SkinEntry`, `CraftEntry`, `WorkEntry`, `RecipeView`, `RecipeItemView`, `ProfessionView`, `ProfessionLesson`, `RecipeLesson`, `SupplyView`, `TrainerBook`, `Book`, `ResultExtras`, `ResultMessage`, `Message`, `Handle`, `CorePort`, `Policy`, `Deps`, `IntentPayload` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject skill/craft/gather rules, profile read/commit, world target/session observations, clock, random samples and dispatch.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/professions.verify.luau --name "reports why a fishing line was interrupted during a step"
```

The [executable specification](../src/roblox/professions.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: reports why a fishing line was interrupted during a step.

### Invariants

Durable consumption precedes success. Interrupted sessions cannot grant. Replayed node claims do not pay twice.
The host drops a session on its first verdict other than `continue`.
A fishing line interrupted during `step` reports the session's own reason: `damaged`, `moved`, your `blocked` reason or `invalid_sample`.
Work and fishing whose sample stops being finite end with `invalid_sample` instead of running on.
A `gather` or `skin` request for a row whose profession is not in the catalogue reports `unknown_profession`.

## roblox-persistence-store

Turn a data store backend into the kernel store port that the persistence family writes through.
Import [roblox/persistence/store](../src/roblox/persistence/store.luau).

### State shape

`Backend` is `{ getUncachedOutcome, updateOutcome }`. Each returns `{ ok, value, reason }` and no other field.
The port it returns has `read(key)` and `update(key, transform)`, both answering kernel results. It holds no state.

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [persistence/store](../src/roblox/persistence/store.luau) | `new` | `Port`, `Backend`, `API` |

`new(backend)` returns the frozen port.
`read` calls `getUncachedOutcome(key)` and `update` calls `updateOutcome(key, transform)`. Each answer becomes a kernel result.
A transform that returns nil cancels the write. The backend must then answer `ok = false` with the reason `callback_cancelled`, and the port passes it on.
A backend without `getUncachedOutcome` answers `read_unavailable` to every read.
A malformed backend answer becomes `read_failed` or `store_failure`. A refusal with no reason, or with a reason longer than 128 bytes, gets the same fallback.

### Required host operations

Supply a backend that reads without the engine's cache and updates atomically.
A store from [`store_host`](#persistence) `real` or `memory` already is one, and adds request budgets, retries and a circuit.
The backend must return what the store committed, and must return a key's UserIds and metadata from its update callback, or the engine clears them.
The update callback must not yield, and the engine may run it more than once.

This server bootstrap binds a real data store, the port and a [profile store](#roblox-profile-store). The engine fragment `datastore-bootstrap` is not run by the snippet check:

```luau
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local Play = game:GetService("ReplicatedStorage").Packages.Play
local Codec = require(Play.kernel.codec)
local PersistenceStore = require(Play.roblox.persistence.store)
local ProfileStore = require(Play.roblox["profile-store"])

local raw = DataStoreService:GetDataStore("Profiles")
local uncached = Instance.new("DataStoreGetOptions")
uncached.UseCache = false

local store = PersistenceStore.new({
	getUncachedOutcome = function(key)
		local ok, value = pcall(raw.GetAsync, raw, key, uncached)
		if not ok then
			return { ok = false, value = nil, reason = "read_failed" }
		end
		return { ok = true, value = value }
	end,
	updateOutcome = function(key, transform)
		local cancelled = false
		local ok, value = pcall(raw.UpdateAsync, raw, key, function(current, keyInfo)
			local nextValue = transform(current)
			cancelled = nextValue == nil
			if nextValue == nil then
				return nil
			end
			if keyInfo == nil then
				return nextValue
			end
			return nextValue, keyInfo:GetUserIds(), keyInfo:GetMetadata()
		end)
		if not ok then
			return { ok = false, value = nil, reason = "store_failure" }
		end
		if cancelled or value == nil then
			return { ok = false, value = nil, reason = "callback_cancelled" }
		end
		return { ok = true, value = value }
	end,
})

local function newOwner()
	local cleanups = {}
	local owner = {}
	function owner.own(cleanup)
		local token = {}
		cleanups[token] = cleanup
		return function()
			if cleanups[token] ~= nil then
				cleanups[token] = nil
				cleanup()
			end
		end
	end
	function owner.createChild()
		local child = newOwner()
		child.dispose = owner.own(child.dispose)
		return child
	end
	function owner.dispose()
		for token, cleanup in cleanups do
			cleanups[token] = nil
			cleanup()
		end
	end
	function owner.size()
		local count = 0
		for _ in cleanups do
			count += 1
		end
		return count
	end
	return owner
end

local profiles = ProfileStore.create({
	store = store,
	owner = newOwner(),
	sessionId = if game.JobId ~= "" then game.JobId else HttpService:GenerateGUID(false),
	keyFor = function(subjectId)
		return "profile:" .. subjectId
	end,
	schedule = function(seconds, run)
		local cancelled = false
		task.delay(seconds, function()
			if not cancelled then
				run()
			end
		end)
		return function()
			cancelled = true
		end
	end,
	spawn = function(run)
		task.spawn(run)
		return function() end
	end,
	wait = function()
		task.wait(0.1)
	end,
	leaseSeconds = 120,
	renewalSeconds = 40,
	retrySeconds = 5,
	drainSeconds = 20,
	onLost = function(subjectId)
		local player = Players:GetPlayerByUserId(tonumber(subjectId))
		if player ~= nil then
			player:Kick("Your saved data is in use on another server. Rejoin in a moment.")
		end
	end,
	schema = {
		version = 1,
		migrate = Codec.migrations({ version = 1, steps = {} }),
		decode = function(row)
			if type(row.coins) ~= "number" then
				return nil, "profile_invalid"
			end
			return { coins = row.coins }
		end,
		encode = function(profile)
			return { schemaVersion = 1, coins = profile.coins }
		end,
		create = function()
			return { coins = 0 }
		end,
	},
})

local function arrive(player)
	local subjectId = tostring(player.UserId)
	local loaded = profiles.load(subjectId)
	if not loaded.ok then
		player:Kick("Your saved data could not be loaded. Rejoin in a moment.")
	elseif player.Parent == nil then
		profiles.release(subjectId)
	end
end

local function addCoins(player, amount)
	local result = profiles.commit(tostring(player.UserId), function(profile)
		profile.coins += amount
		return profile
	end)
	return result.outcome == "committed"
end

Players.PlayerAdded:Connect(arrive)
for _, player in Players:GetPlayers() do
	task.spawn(arrive, player)
end
Players.PlayerRemoving:Connect(function(player)
	profiles.release(tostring(player.UserId))
end)
game:BindToClose(function()
	profiles.drain()
end)
```

The profile store omits `clock`, so it uses `os.time()`, which is [shared time](#shared-time).
`drainSeconds` stays below the engine's shutdown window of about 30 seconds, so the drain returns before the server is stopped.
The `owner` is a plain table. It cancels a subject's scheduled renewal when that subject is released or lost.
`schedule` cancels by a flag, so a timer that has already started is never stopped half way through a save.
This backend has no retry and no request budget. Build it over `store_host.real` to add them.
After a crash the lock lasts until `leaseSeconds` pass. A player who rejoins sooner gets `session_held`.
`addCoins` shows a change. Treat it as saved only when `commit` answers `committed`.
Pass `function() return profiles.holdsLock(subjectId) end` as the fence of an [indexed write](#writes-across-keys) for the same player.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/persistence/store.verify.luau
```

The [executable specification](../src/roblox/persistence/store.verify.luau) covers both operations, each fallback reason and the reason bound.
The [persistence example](examples/persistence.md) runs the port, two profile stores and an indexed write over one memory store.

### Invariants

The port never retries and never reports a write that the backend did not confirm. A cancelled transform is a refusal, not a failure. The port adds nothing to stored values.

## roblox-profile-store

Load, migrate, lock, commit, renew and drain player profiles through one assembly.
Import [roblox/profile-store](../src/roblox/profile-store.luau). It wires the session lock, [profile sessions](#roblox-profile-sessions), [profile transactions](#roblox-profile-transaction), [codec migrations](#kernel-codec) and a [profile layout](#stored-formats-and-rolling-releases) over one kernel store port.
The [server bootstrap](#roblox-persistence-store) binds it to a real data store. This fragment is from [roblox-profile-store.luau](../examples/snippets/roblox-profile-store.luau):

```luau
local profiles = ProfileStore.create({
	store = store,
	owner = owner(),
	sessionId = "server-a",
	keyFor = function(subjectId: string): string
		return "profile:" .. subjectId
	end,
	schedule = schedule,
	spawn = spawn,
	wait = wait,
	leaseSeconds = 120,
	renewalSeconds = 40,
	retrySeconds = 5,
	drainSeconds = 20,
```

The same [roblox-profile-store.luau](../examples/snippets/roblox-profile-store.luau) loads, commits, checks the lock and drains:

```luau
local loaded = Result.unwrap(profiles.load("player-1"))
local paid = profiles.commit("player-1", function(profile: Profile): (Profile?, string?)
	profile.coins += 25
	return profile, nil
end)
assert(loaded.created and paid.outcome == "committed")
assert(profiles.holdsLock("player-1"))
assert(profiles.drain()["player-1"].ok)
```

### State shape

The default layout stores `{ kind = "play.profile", version = 1, lock, revision, data, ext }` at each key.
`lock` is the session lock, `revision` rises by one on every write, `data` is the game's record with its version field, and `ext` is an optional table kept unchanged.
The adapter keeps one live profile per loaded subject. `Loaded<P>` carries a detached `profile`, `created`, `imported`, `migratedFrom` and `revision`.

Types and configuration are exported from [src/roblox/profile-store.luau](../src/roblox/profile-store.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [profile-store](../src/roblox/profile-store.luau) | `create` | `Imported`, `Schema<P>`, `Config<P>`, `Loaded<P>`, `Outcome`, `Commit`, `API` |

`create(config)` returns these operations:

| Operation | Result |
| --- | --- |
| `load(subjectId)` | A kernel result with `Loaded<P>`. One atomic write takes the lock, migrates the stored record and saves it; the profile comes from the committed readback. |
| `read(subjectId)` | A detached copy of the live profile, or nil. |
| `commit(subjectId, change)` | The [profile transaction](#roblox-profile-transaction) result: `committed` after the save and a matching readback, `rejected` when `change` refuses or the subject is not loaded, otherwise `rolled_back` or `ambiguous`. |
| `save(subjectId)` | Writes the live profile and renews the lock now. |
| `release(subjectId)` | Writes the live profile, frees the lock and forgets the subject. A release that fails keeps the subject loaded and is tried again every `retrySeconds`. |
| `drain()` | Refuses later loads, releases every loaded subject within `drainSeconds` and returns an outcome per subject. A release still unanswered at the deadline reports `drain_held`. |
| `holdsLock(subjectId)` | Whether this server's last confirmed lock on the subject has not expired. It does not yield, so it serves as a fence. |
| `isLoaded(subjectId)`, `revision(subjectId)` | Whether the subject is loaded, and its last committed revision. |
| `dispose()` | Cancels renewals and forgets every subject without writing. Locks then last until they expire. |

`save` and `release` answer `{ ok, reason, lost }`, and `not_admitted` for a subject that is not loaded.

`load` refuses with these reasons. A refusal leaves the stored value as it was, unless its row says otherwise:

| Reason | Meaning |
| --- | --- |
| `session_held` | Another session holds a live lock. `detail` is its session id. |
| `already_loaded`, `subject_invalid`, `draining`, `disposed` | The call was not admitted. A load that was already writing when `drain` began frees its lock again and answers `draining`. |
| `record_invalid`, `envelope_unsupported`, `layout_failed`, `layout_invalid` | The stored value is not this layout, is a newer envelope, or the layout does not round trip. |
| `import_refused`, `import_failed` | `schema.import` declined or threw; `detail` carries its reason. |
| `schema_unsupported`, `migration_refused`, `normalize_refused`, `migration_failed`, `normalize_failed`, `decode_failed`, the decoder's own reason | The record could not be brought to the current schema; `detail` carries the cause. |
| `encode_invalid`, `encode_failed`, `create_failed` | The schema's own output is not storable, has the wrong version or threw. |
| `revision_max`, `clock_invalid` | The stored revision is at its ceiling, or the clock stepped back further than `clockTolerance`. |
| `readback_mismatch` | The store did not return the value that was written, or that value does not decode. The lock is freed again when it was taken. |
| a store reason, `store_failed` or `load_failed` | The store failed. If the lock write landed and its reply was lost, `load` recognises its own lock by a read and succeeds; if that read fails too, retry on the same server. |

Lock loss. A write that finds another session's lock, or its own expired lock under a changed revision, reports `lock_lost` with `lost = true`.
A stored value that has become unreadable reports `record_invalid` or `envelope_unsupported` with `lost = true` in the same way.
The subject is dropped at once, `onLost(subjectId, reason, profile)` runs with the live in-memory profile, and `load` can be called again.
After a store outage longer than the lease, a write takes the lock back when the stored lock is still this session's and nobody else wrote.
A save or release whose reply was lost is confirmed by one read; a save that the record proves is `committed`, and the old value is not restored.

Renewal. The lock is renewed every `renewalSeconds`. A renewal that comes due while a save is in flight waits for it, for at most `retrySeconds`; then it runs and the slower save reports `operation_cancelled`.
So a renewal starts no later than `renewalSeconds + retrySeconds` after the last successful write, and configuration requires that sum to be below `leaseSeconds`.
A renewal that fails is tried again every `retrySeconds`.
Lock expiries are whole seconds: the expiry is rounded up.

Layouts and imports.
`layout` is a [profile layout](../src/core/persistence/profile-layout.luau): `read(raw)` returns `{ lock, revision, data, ext }` or `nil, reason`, and `write(stored)` returns the value to store.
A custom layout keeps an existing stored shape: it may add no top-level field, store no revision and write no lock field after release. Old and new servers can then share a record through a rolling release.
Without a stored revision, a write takes an expired lock back whenever the stored lock is still this session's.
Every write checks that `read(write(stored))` returns the same lock, data and extension, and refuses `layout_invalid` otherwise.
`schema.import(subjectId, stored)` runs when the layout answers `record_foreign`, that is, for a value saved without the layout.
It returns `{ data, lock }` or `nil, reason`. A live `lock` from the old format refuses `session_held`, exactly as a lock in the layout does.
Without `schema.import` such a value refuses `record_invalid` and is left as it is.
Give [character profile admission](#roblox-character-profile-admission) and the [lobby assembly](#roblox-roster-lobby-assembly) the same `layout`, so a profile saved here loads there.
When this store uses the default, pass them `profile_layout.envelope`.

### Required host operations

Supply `store`, a kernel store port from [`persistence/store.new`](#roblox-persistence-store).
Supply `owner`, `schedule`, `spawn` and `wait`; all four are required. `spawn` and `wait` let `drain` keep to `drainSeconds`.
`owner` holds the cancel function of each scheduled renewal. `own(cleanup)` returns a function that runs `cleanup` once and forgets it.
`createChild()` returns an owner for one subject, `dispose()` runs every cleanup the owner still holds, and `size()` counts them.
`schedule(seconds, run)` and `spawn(run)` each return a cancel function. `wait()` yields for a short time.
Supply a `sessionId` unique to this server process, `keyFor`, `leaseSeconds`, `renewalSeconds`, `retrySeconds` and `drainSeconds`.
`clock` is optional and defaults to `os.time()`. A supplied clock must be [shared time](#shared-time); `clockTolerance` (default 5 seconds) is how far it may step back before writes refuse `clock_invalid`.
`schema.version` is the current version, `schema.versionField` names the field that holds it (default `schemaVersion`), `schema.migrate` is a `Codec.migrations` function, `schema.decode` admits the current record, `schema.encode` writes it and `schema.create` builds a new profile.
Give `Codec.migrations` the same `versionField`. Its `normalize` hook runs on load only and must be idempotent.
The layout runs inside the store's update callback on every write, and on `load` the schema functions do too. They must not yield and may run more than once.
`limits` bounds the encoded record; the default bounds total bytes and does not limit nested key length.
`report(kind, subjectId, reason)` is optional and hears of a failed `write`, a failed `drain` release and a release `held` past the deadline.
`jitter` and `jitterFraction` are optional. `jitter()` returns a number from 0 up to 1, and `jitterFraction` is the largest share it takes off a renewal or retry delay.
The game owns the profile shape, the migration steps, key names and when to load, release and drain.
Set `drainSeconds` below the engine's shutdown window, and call `drain` from the shutdown hook.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/profile-store.verify.luau --name "keeps an existing flat record readable by older servers through a custom layout"
```

The [executable specification](../src/roblox/profile-store.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The [cross specification](../src/roblox/profile-store-admission.verify.luau) runs one character through the profile store and through admission.
The [persistence example](examples/persistence.md) runs two servers over one store.

### Invariants

A profile is live on one session at a time: a second session gets `session_held` until release or lease expiry.
Every write checks the lock inside the atomic callback.
A profile that cannot be read, migrated or decoded is never overwritten.
A commit reports `committed` only after the stored record matches the change.
A subject whose lock is lost is dropped and reported once; it is never retried forever.
A drain returns within `drainSeconds`, and a load that was in flight when it began frees its lock.

## roblox-profile-sessions

Own lease admission, coalesced saves, renewal and bounded close.

Create the session owner over your clock, scheduler and lease-guarded write, admit a leased profile, save it now or on request and unload it, as in [roblox-profile-sessions.luau](../examples/snippets/roblox-profile-sessions.luau):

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

### State shape

`Owner` holds the cancel functions of scheduled work through `own`, `createChild`, `dispose` and `size`. `Outcome` is `{ ok, reason, expiresAt, lost }`.

Types and configuration are exported from [src/roblox/profile-sessions.luau](../src/roblox/profile-sessions.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [profile-sessions](../src/roblox/profile-sessions.luau) | `admit`, `dispose`, `drain`, `isAdmitted`, `new`, `ownedTaskCount`, `requestSave`, `save`, `unload` | `Owner`, `Outcome`, `Dependencies` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject a clock, a scheduler, the lease-guarded `write`, `keyFor` and `same`, `report`, jitter, delays and the shutdown budget.
The host passes the lease expiry to `admit` and calls `requestSave` itself; `write` is the only persistence port.
`clock` must be [shared time](#shared-time), because lease expiries are compared across servers.

`write` may return `lost = true` with its refusal. The entry is then dropped without further retries, and the optional `lost(context, reason)` dependency is called once.
With `writeAfterExpiry = true` the adapter calls `write` even after the local lease expiry and lets the store decide; without it a lapsed lease answers `lock_lost` locally.
A scheduled write that comes due while another write is in flight waits for it, for at most `retryDelay`; then it runs and the slower write reports `operation_cancelled`.
A `requestSave` made during a write runs as soon as that write ends.
`drain` keeps to `drainBudget` only when `spawn` and `wait` are supplied; without them it releases one entry after another with no bound.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/profile-sessions.verify.luau --name "renews from the current profile and retries failures without releasing ownership"
```

The [executable specification](../src/roblox/profile-sessions.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: renews from the current profile and retries failures without releasing ownership.

### Invariants

Renewal uses the current profile. Failed saves preserve dirty work. Close does not release a foreign lease.
`isAdmitted` matches retained context identity. Closing or expired contexts can retain persistence
custody after write authority is lost; the host owns gameplay liveness.
Replacing an admitted key retires its predecessor's local renewal tasks and owner without a
durable release or `onReleased` receipt. The host must acquire the replacement lease lawfully.
Disposal is terminal: later admission callbacks do nothing and cannot recreate local authority,
owners or scheduled work. Disposal itself does not report a committed durable release.
Overlapping writes retain only the current generation's returned lease expiry. A delayed reply
from an older write returns `operation_cancelled` and cannot shorten or revive the newer lease.
`drain` captures each admitted context before starting closes. Interleaved removal is replayed
against that context; a replacement sharing its key is never closed on its predecessor's behalf.
With `spawn` and `wait`, drain also waits for configured close retries within its budget; it does
not accelerate their backoff or close replacement contexts. A committed retry returns success;
an unresolved refusal remains a refusal at the deadline. A first result still pending at the
injected deadline is `drain_held`. Returned
results are a snapshot and never turn into success after return. A late write can still complete
under its current generation; reconcile that actual completion through a fresh operation.
An exception from the native `write` callback returns `save_failed`, reports the failed write
and retains admission for retry. Retries read the current profile. This refusal does not prove
that storage was unchanged; the host still owns committed readback and uncertainty recovery.

The [bounded load specification](../src/roblox/profile-sessions-load.verify.luau) runs 200 profile
contexts against shared lease state. It checks save coalescing, 190 timely closes plus ten held
receipts, and delayed writes after a second coordinator lawfully acquires an expired lease.
Run `lute run tools/gate.luau --file src/roblox/profile-sessions-load.verify.luau`.
This is virtual-time integrity coverage, not a native storage-budget or population measurement.

## roblox-profile-transaction

`src/roblox/profile-transaction` exports `new`, returning `commit(context, change)` and
`finalize(context, previous, expected)`, and types
`Outcome`, `Restoration`, `Result`, `SessionPort<C>` and `Dependencies<C, P>`. Bind the `save` and
`isAdmitted` operations of `profile-sessions`, the existing live profile authority and a fresh durable
readback. This coordinator adds no store. Supply owned `copy`, complete-profile `equal`, and `verify`
for the action's exact expected fields, including revision and receipts where used.

`replace(context, expected, candidate)` must atomically compare the complete live state by value
against `expected`, check the current session, and install `candidate` only on equality. It must not
yield. Callbacks receive borrowed inputs; `change` receives an owned copy. Per-key exclusion covers
yielding saves/readbacks. Change-time interleavings refuse before installation.

`commit` applies the candidate, saves through the admitted session, reads storage and verifies both
live and durable expected fields. `committed` requires that verification under the same session,
after a successful save or after a refused save that was not overtaken.
On failure it restores the prior live profile only while the full live profile still equals
the candidate. `rolled_back` additionally requires readback equal to the complete prior profile;
`ambiguous` reports uncertain durability or superseded live state, even when live restoration succeeds.
`rejected` means no candidate was installed. `restoration` explicitly reports `not_applied`, `restored`,
`superseded` or `failed`; inspect `reason` and `saveReason`. Reconcile ambiguous storage before retrying;
this coordinator never rewrites storage to erase an uncertain transaction. Confirmed rollback permits
a corrected retry. Host exceptions return explicit uncertainty and release exclusion.
Cancelled, unadmitted or lock-lost saves supersede conditional restoration even while logical
session custody remains. Their outcome stays `ambiguous`; another writer can still hold the
candidate after an immediate read sees the baseline. Thrown saves and `save_failed` replies whose
readback shows the baseline also remain uncertain rather than confirming rollback from that read alone. Reconciliation covers
scheduled saves as well as the next explicit mutation.
A save that is refused or throws, but whose readback matches the candidate while the session is still admitted, is `committed`: the record proves it, and the old value is not restored. `saveReason` still carries the save's refusal.
A save that was overtaken (`operation_cancelled`, `not_admitted`, `lock_lost`) stays `ambiguous` even when the record matches.
`finalize` is unchanged: it restores before readback on a refused save.
`finalize` accepts a baseline captured before installation and the actual already-installed candidate.
It snapshots both, verifies the expected fields against live state before saving, saves without
reinstalling, reads back on successful save, and verifies both live and stored state. It shares the
same per-key exclusion and conditional restoration checks as `commit`. A pre-save verification
failure refuses persistence and restores only if the complete installed candidate still matches.
Refused or throwing saves attempt restoration immediately without readback; their outcome is
`ambiguous` because a failed save may already have written. The original `commit` retains its
installation and readback-after-refusal ordering. Callers own fresh transition evaluation and must
capture the previous profile before installation, rather than reconstructing it from live state.

Run `lute run tools/gate.luau --only specs --file src/roblox/profile-transaction.verify.luau`.

Create the coordinator over your session port, live profile authority and durable readback, then commit one guarded change and read its outcome, as in [roblox-profile-transaction.luau](../examples/snippets/roblox-profile-transaction.luau):

```luau
local transactions = Transaction.new({
	sessions = sessions,
	keyFor = keyFor,
	live = live,
	replace = replace,
	readback = readback,
	copy = copy,
	equal = equal,
	verify = equal,
})
local paid = transactions.commit("profile-1", spend(4))
assert(paid.outcome == "committed" and host.stored.balance == 6)
local refused = transactions.commit("profile-1", spend(50))
assert(refused.outcome == "rejected" and refused.reason == "cannot_afford")
```

## roblox-profile-transfer

Read and settle profiles under exact session identity and per-key exclusion.

Read the profile for the caller's current session and exclude concurrent work on its key.
Inside the strict settlement, check the funds, save the candidate durably, and only then install it and answer `committed`.
`save` stands for the game's durable write, one that answers true only after a committed readback.
With a [profile store](#roblox-profile-store), `commit` does the check, the save and the readback in one call.
A refused save answers `not_durable` and leaves the live profile unchanged, as in [roblox-profile-transfer.luau](../examples/snippets/roblox-profile-transfer.luau):

```luau
local function spend(userId: number, amount: number): Transfer.Result
	local current, identity = Transfer.profileFor(reader, contextFor, userId)
	if current == nil or identity == nil then
		return unavailable
	end
	return Transfer.exclusive(busy, identity.key, contended, function(): Transfer.Result
		return Transfer.settle(contextFor, userId, identity, true, function(): Transfer.Result
			if current.coin < amount then
				return { ok = false, outcome = "rejected", reason = "cannot_afford" }
			end
			local candidate: Profile = { coin = current.coin - amount }
			if not save(identity, candidate) then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			current.coin = candidate.coin
			return { ok = true, outcome = "committed" }
		end)
	end)
end
local paid = spend(7, 4)
assert(paid.ok and paid.outcome == "committed" and profile.coin == 6 and stored.coin == 6)
local poor = spend(7, 50)
assert(not poor.ok and poor.reason == "cannot_afford" and profile.coin == 6 and stored.coin == 6)
```

### State shape

`Identity` includes all lease fields; `Outcome`/`Result` and `Reader` preserve observed authority.

Types and configuration are exported from [src/roblox/profile-transfer.luau](../src/roblox/profile-transfer.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [profile-transfer](../src/roblox/profile-transfer.luau) | `exclusive`, `profileFor`, `sameSession`, `settle` | `Identity`, `Outcome`, `Result`, `Reader` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject current identity/profile observations, settled writes and keyed exclusion.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/profile-transfer.verify.luau --name "matches a session only when every lease field agrees"
```

The [executable specification](../src/roblox/profile-transfer.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: matches a session only when every lease field agrees.

### Invariants

Every identity field must agree. A stale session cannot settle a newer profile. Conflicting per-key work remains excluded.
Strict settlement captures the expected identity and checks it before invoking the write and again
after completion. A known stale identity cannot run its mutating callback; alias mutation cannot
rewrite the captured fence. Failed identity observations return `not_durable` / `profile_unavailable`.
A post-write refusal does not undo or disprove a committed effect: retain receipts and reconcile it.
Non-strict settlement retains its caller-owned session policy and does not query identity observations.

## roblox-quest-durability

Coordinate journal hydration, dirty admission, coalesced saves, lease renewal and close draining.
Import [roblox/quest-durability](../src/roblox/quest-durability.luau), call `configure(config)`,
then `new(dependencies)`. Session snapshots remain generic; a typed projection exposes only existence,
revision and encoded quest progress to the coordinator.

Configure journal and lease rules, your session ports and cadence, create the coordinator over your store and scheduling, then attach a character before accepting progress, as in [roblox-quest-durability.luau](../examples/snippets/roblox-quest-durability.luau):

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

### State shape

Each attached character holds its session/acquisition identity, current lease/session state, opaque
snapshot, committed/pending journal, dirty storage map, retry count, scheduling flags and phase.
Phases are active, stopping, release or fenced. Durable records remain owned by the supplied store ports.

### Operations and required host operations

`attach` acquires and hydrates before accepting writes. `admitDirty(characterId, record)` validates a journal
or current draft and queues it for saving. It returns a frozen `{ ok, reason }`.
`admitDirtyBatch(updates)` takes a list of `{ characterId, record }`. It installs every record or none and
returns a frozen `{ ok, refused }`. `refused` lists every refused entry as `{ index, characterId, reason }`
in list order. A malformed entry has no `characterId`. To save the valid entries of a refused batch, call
`admitDirty` for each one or resubmit the batch without the refused entries.
`markDirty` and `markDirtyBatch` do the same work and return only `ok`.

Admission applies the journal's storage rules, so a journal that could not be hydrated later is refused
before it is saved. `overwriteRecord` applies the same rules and reports the same record reasons.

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

The reasons and a refused batch appear in [roblox-quest-durability.luau](../examples/snippets/roblox-quest-durability.luau):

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
`repairProgress = function(zoneId, characterId, questId, progress)` to repair such records. `attach` calls it
for each such quest, in ID order, with a frozen `{ status, step }`. Return the objective counts of that step,
or `nil` to keep the refusal. The host never guesses counts. A repaired attachment returns `repaired`, the
repaired quest IDs, and queues the repaired journal as dirty work, so the next flush stores it.
`repaired` is absent when nothing was repaired. A hook that raises refuses
`quest_progress_repair_failed:<questId>`. Counts outside the journal bounds refuse with the journal's count
reason. A hook that detaches the character refuses `not_attached`. Every refusal leaves storage unchanged.

`flush` serializes a save,
retains work accepted during the operation and handles renewal/readback uncertainty. `overwriteRecord`
requires a validated full journal in a plain table and reports why it refuses one. `stopWrites`, `detach` and `drain` stop admission, flush and release.
`isAttached`, `canWrite` and `phase` expose bounded lifecycle observations.

Supply journal and lease rules, lease renewal/release operations, session acquire/save ports, snapshot
projection, clock, store/key functions and owned scheduling. Configure failure limits, lease duration,
renewal/retry cadence, default coalescing delay and fence-loss reasons.
Other servers compare the lease expiry, so the clock must be wall time comparable across servers and restarts; see [shared time](#shared-time).

Without `lapseRecovery`, any refused reacquisition of an expired lease fences the attachment. Supply
`lapseRecovery = { reasons, maxAttempts }` to keep it through a store outage longer than the lease: a refusal
listed in `reasons` keeps the phase, refuses new writes and retains accepted work. The host retries from
`retrySeconds`, doubling up to `renewSeconds`, and fences on any other refusal, on a changed snapshot, or when
`maxAttempts` consecutive attempts have failed. A caller's `detach` tries once immediately and counts toward the
limit. List only store-availability reasons. A listed refusal may have committed, so the next attempt reads the
lease and snapshot again before any save; the session acquire port must advance the snapshot revision when one
holder takes over from another. Session/store ports must report
settled outcomes and uncertainty; snapshot metadata must describe authoritative readback. Keep storage
codecs, current schema/migrations, namespaces, catalog, numeric/status policy and native lifetime in the game.

The actor accepting an attachment must own its gameplay authority. Ordered reconciliation and dirty
admission consume the authoritative reducer's records. Scheduling callbacks may outlive a detach;
the coordinator guards them against a replacement attachment. The host owns scheduled resource cleanup.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/quest-durability.verify.luau
```

The [fixture](../src/roblox/quest-durability.verify.luau) uses actual Play lease and session rules,
a fake storage host, an alternate snapshot layout, short renewal intervals and a different failure limit.
It exercises draining, atomic batch admission, failure retention, stale callbacks, in-flight updates,
renewal and divergent reacquisition. It also exercises admission reasons, complete batch refusals, refusal
of an unloadable journal before any save, and repair of a stored journal through `repairProgress`.
The same suite owns coalesced newest-journal saves, asymmetric batch retries, scheduler refusal,
admission retry, exact-holder adoption, long-lived renewal, transient and persistent renewal refusal,
and retryable save/release draining. Adopters retain their configured cadence and failure policy,
status/event encoding, storage namespace and actual yielding session/store integration checks.
The fake session ports do not certify native storage durability or an adopter's record compare-and-swap.

### Invariants

- Identity and current lease ownership fence every save.
- An attachment accepts dirty work only while active and writable.
- Reacquisition refuses a changed snapshot rather than overwriting a newer record.
- A failed save retains dirty work; repeated failures stop further admission while allowing drain.
- Batch preparation cannot partially install dirty records. A refused batch names every refused entry.
- Every admission path and `attach` apply one journal rule set. An admitted journal can be hydrated again.
- Hydration never invents progress. Missing counts come only from `repairProgress`.
- Admission checks the attachment again after a lease recovery, so a stopped or replaced attachment takes
  no new work.
- Updates accepted during a save remain pending for a later flush.
- Closing releases only after pending work drains; failed release remains retryable.
- Old callbacks cannot advance a replacement attachment, and metatable payloads are refused.

## roblox-remote-admission

`src/roblox/remote-admission` exports `new`, with `Handler<P>`, `InvokeHandler<P>`, `Refusal<P>`,
`Options<P>`, `Invoker<P>`, `Lane<P>`, `Dispatch` and `Dependencies<E, P>`. Its operations include
`serve`, `register`, `registerRaw`, `serveInvoke`, `lane`, `receive`, `dispatch`, `forget`, `served`
and `dispose`.
Supply a monotonic clock, authenticated sender key, per-channel aggregate budget, bounded payload
configuration, channel/handler/sender/text limits, native connect/ownership and refusal notification.
`serve` uses `remote-events.transport`, retaining one connection per channel and disconnecting the
last released handler. Failed native setup removes its pending registration, permitting retry.
The coordinator owns no native discovery or authentication.

Each invocation consumes one aggregate channel token before decoding. `Options.lane` adds a
per-handler sender bucket with capacity and refill no greater than the aggregate budget. Budget
refusals call each affected handler's `refused` hook; `notify` deduplicates each sender/channel/reason
within the positive `refusalWindow`. Refusals without admitted sender state deduplicate per channel.
Handler and hook exceptions cannot retain invocation exclusion.
`receive` returns accepted/refused handler counts and an optional channel refusal reason. Bounded
payload admission precedes handlers; handlers receive borrowed decoded arguments and must not mutate
them. Dispatch snapshots registrations, skips released handlers and defers new registrations until the
next invocation.
Without `spawn`, one invocation per sender and channel runs at once, including across yielding handlers. A request that arrives meanwhile is refused with `invocation_busy`.
With `spawn`, that exclusion covers admission, decoding and scheduling only: it ends before the scheduled event handlers finish.
Handlers of earlier requests from the same sender can then still be running, so a game that needs one at a time per sender must enforce that in its handler.
Invoke handlers are never scheduled, so they stay exclusive.
`forget(key)` clears budgets and notices, fences the remaining dispatch and preserves active exclusion
until the invocation returns. `dispose` releases every native connection and fences dispatch.
Limits refuse excess senders until the host forgets departed keys.

`register(name, handler, options)` registers without a native connection and returns an idempotent
removal function. `registerRaw` instead supplies the player and decoded argument varargs.
`serveInvoke(name, handler, options)` registers one synchronous request/response handler and returns
an `Invoker<P>` with `call(player, ...)` and idempotent `remove()`. Bind `call` to the host's native
invoke callback and remove that binding when releasing it. Invoke and event handlers cannot share a
channel; duplicate invoke setup refuses without disturbing the original registration. Calls share
aggregate admission, optional handler budgets, decoding, exclusion and per-key forget with events.
Replies preserve multiple values and nil slots. A refused or removed call returns nil unless
`refusedArgs` supplies a refusal reply. Removal fences old invokers even after channel reuse;
owner cleanup and disposal also fence calls.

`Options.refusedRecord(record)` receives a frozen record containing `player`, the original `handler`,
stable numeric `handlerId`, `channel`, `reason` and `payloadSize` (the original argument count,
including nil slots). The existing `refused(player, reason)` hook is unchanged and both can run.
`refusedArgs(player, ...)` receives original argument varargs and can return an invoke refusal reply.
Each hook is isolated from exceptions in the others. Hook calls are per refusal; notification
deduplication does not suppress them.

`lane(name, options)` supplies standalone `admit(player, ...)` and idempotent `remove()` operations.
It consumes only its optional handler budget, uses the same refusal hooks and per-key forget, and
does not register a dispatched handler or consume aggregate tokens. Standalone lanes count toward
the configured per-channel handler ceiling. `dispatch(name, player, ...)` invokes the same pipeline
as `receive` but returns the aggregate-admission boolean, even if all handler lanes refuse.

Optional `decode(...)` replaces payload decoding with a host-owned kernel result of packed
arguments. With it, `payload` can be omitted; decoder policy and ownership belong to the host.
Without it, the existing bounded `payload` decoder is unchanged. Omitted channel, handler, sender
and text ceilings disable those ceilings; supplied finite ceilings retain their existing behavior.
`retainBudgets = true` retains aggregate sender state after the final handler or lane is removed.
The default still releases that state. `noticePolicy = "streak"` deduplicates channel and individual
handler rate refusals until successful consumption of the corresponding bucket; the default
`"window"` retains the existing notification window. An omitted `refusalWindow` defaults to one
second. Optional `spawn(run)` schedules event handlers and `refusedArgs` event hooks; accepted
counts then describe scheduled callbacks, whose later errors belong to the host. Invoke callbacks
and their refusal replies stay synchronous. Without `spawn`, existing synchronous protected event
dispatch is unchanged.

Run
`lute run tools/gate.luau --only specs --file src/roblox/remote-admission.verify.luau`.

Serve a channel through aggregate admission with a narrower handler lane and a per-refusal hook, then forget a departed sender, as in [roblox-remote-admission.luau](../examples/snippets/roblox-remote-admission.luau):

```luau
local function move(player: Player, args: Payload.Arguments)
	table.insert(host.moves, player.userId .. ":" .. tostring(args[1]))
end
local release = admission.serve("move", "move", move, {
	lane = { capacity = 2, refillPerSec = 1 },
	refused = function(player: Player, reason: string)
		table.insert(host.refusals, player.userId .. ":" .. reason)
	end,
})
for _ = 1, 3 do
	host.fire.move(first, "north")
end
local passed = admission.receive("move", second, "south")
local malformed = admission.receive("move", second, "south", "extra")
admission.forget(tostring(first.userId))
```

## roblox-remote-events

Share one dispatcher per channel and release native handlers safely.

Build one transport over your registry and native connect, serve two handlers on one channel and release one while the shared connection stays, as in [roblox-remote-events.luau](../examples/snippets/roblox-remote-events.luau):

```luau
local transport = RemoteEvents.transport({
	register = register,
	served = served,
	connect = connect,
	receive = receive,
	own = own,
})
local releaseGreet = transport.serve("hello", "hello", greet, nil)
local releaseCount = transport.serve("hello", "hello", count, nil)
host.fire.hello("player-1", "wave")
releaseGreet()
host.fire.hello("player-2", "wave", "again")
```

### State shape

A transport retains disconnects by channel and release state per registration.

Types and configuration are exported from [src/roblox/remote-events.luau](../src/roblox/remote-events.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [remote-events](../src/roblox/remote-events.luau) | `transport`; the transport it returns has `serve` | `Host` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject `Host` register, served count, connect, receive and ownership callbacks.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/remote-events.verify.luau --name "one dispatcher per channel survives partial release and disconnects the last"
```

The [executable specification](../src/roblox/remote-events.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: one dispatcher per channel survives partial release and disconnects the last.

### Invariants

Partial release retains a shared dispatcher. The last handler disconnects it. Repeated release is harmless.

## roblox-screen-labels

Admit anchored labels around reserved screen rectangles.

Configure the label policy once, then place each frame's projected plates against your HUD reserves, top bar floor and viewport, as in [roblox-screen-labels.luau](../examples/snippets/roblox-screen-labels.luau):

```luau
local labels = Labels.create({ maximum = 2, farDistance = 40, farCount = 1, focusPriority = 2, defaultPriority = 0 })
local plates: { Labels.ScreenPlate } = {
	{ id = "actor-a", distanceStuds = 10, rect = Labels.rect(100, 100, 120, 30) },
	{ id = "actor-b", distanceStuds = 12, rect = Labels.rect(150, 110, 120, 30) },
	{ id = "actor-c", distanceStuds = 60, rect = Labels.rect(40, 520, 120, 30) },
	{ id = "actor-d", distanceStuds = 90, rect = Labels.rect(500, 200, 120, 30), priority = 2 },
}
local placed = labels.placementForScreen(plates, reserves, 36, viewport)
local shift = Labels.horizontalAvoidance(plates[2].rect, plates[1].rect, 8)
```

### State shape

`ScreenRect`, `ScreenPlate` and `ScreenPlacement` hold bounds, priority and admission/collapse results.

Types and configuration are exported from [src/roblox/screen-labels.luau](../src/roblox/screen-labels.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [screen-labels](../src/roblox/screen-labels.luau) | `contains`, `create`, `horizontalAvoidance`, `rect`, `rectsOverlap`; `create` returns `placementForScreen` | `ScreenRect`, `ScreenPlate`, `ScreenPlacement` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply crowd/range/priority limits, projections, screen/topbar bounds and reserves; render labels in the game.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/screen-labels.verify.luau --name "hides conflicting labels without displacing their anchors"
```

The [executable specification](../src/roblox/screen-labels.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: hides conflicting labels without displacing their anchors.

### Invariants

Conflicting labels collapse without moving anchors. Touching edges are clear. Placement stays within screen bounds.

## roblox-social-fellowship

Compose durable guild records with membership custody, privacy admission, invitations and projections.
Import [roblox/social-fellowship](../src/roblox/social-fellowship.luau) and configure the supplied
home/group policies, TTLs, refresh interval, identifiers and fallback labels. `create` takes dependencies,
a shared social host, member-name lookup, event-id source and notification callback.

Configure home slots, group admission and lifetimes, bind the fellowship host with your records, names and event ids, then create a fellowship and admit a member, as in [roblox-social-fellowship.luau](../examples/snippets/roblox-social-fellowship.luau):

```luau
local fellowships = Fellowships.configure({
	slots = homes.slots,
	slotFor = homes.slotFor,
	admit = group.admit,
	visibleRoster = group.visibleRoster,
	inviteTtlSec = 300,
	stewardAbsenceSec = 2592000,
	seenRefreshSec = 60,
	fellowshipId = prefixed,
	memberFallback = fallbackName,
}).create(deps, SocialHost.fellowships(records), nameFor, eventId, notify)
local created = fellowships.createFellowship(1, "group_a")
local invited = fellowships.fellowshipInvite(1, 2)
local joined = fellowships.answerFellowshipInvite(2, true)
```

### State shape

Durable fellowship and membership shapes come from `core/social/fellowship` and `roblox/social-records`.
The coordinator retains pending invitation routes and reconciled-user observations. Public view types
describe guild members, steward audit, pending invitations and home/creed projections. `BankMembership`
projects the member identities and role needed by a bank binding.

### Operations and host requirements

Operations cover direct founding, inviting/answering, member intents, bank membership, projections,
audiences, notices, steward observations, membership settlement and per-user cleanup.
Supply records, grouping-domain lookup, current clock, optional home catalog and fresh privacy relations.
Invitation deadlines are stored, so the clock must be wall time comparable across servers and restarts; see [shared time](#shared-time).
Use the same group admission/visibility policy as the game and TTLs consistent with its configured
fellowship rules. The supplied social host owns actor exclusion, cache/custody and durable record commits.
Keep names, home/catalog data, identifier namespaces, platform observations and native notices in the game.
Use the separate formation coordinator when founding requires multiple consents or a profile fee.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/social-fellowship.verify.luau --name "fellowship host"
```

The [executable fixture](../src/roblox/social-fellowship.verify.luau) composes real records,
membership custody, home and privacy rules with neutral identities. It covers domain admission,
durable seats, bank-role projection, privacy refusals, invitation expiry and configurable refresh cadence.

### Invariants

- Membership custody precedes durable founding or acceptance.
- Invitations require fresh privacy admission against the current members.
- Projections use the supplied visibility policy and authoritative member identities.
- Expired invitation routes cannot authorize acceptance.
- Steward observations respect the configured refresh interval.
- Forgetting a user releases coordinator caches and invitation routes.

## roblox-social-formation

Coordinate a multi-founder charter and an idempotent profile fee across durable social records.
Import [roblox/social-formation](../src/roblox/social-formation.luau), configure home/privacy policy,
founder count, fee display and fallback label, then `create` it with the shared social host and ports.

Configure founders and the fee, bind the fellowship host and your fee port, then take a charter from start through consent to completion, as in [roblox-social-formation.luau](../examples/snippets/roblox-social-formation.luau):

```luau
local formations = Formations.configure({
	slotFor = homes.slotFor,
	admit = group.admit,
	requiredFounders = 2,
	fee = 7,
	proposerFallback = "player",
}).create(deps, SocialHost.fellowships(records), nameFor, eventId, notify)
local poor = formations.start(2, "group_a")
local started = formations.start(1, "group_a")
local invited = formations.invite(1, 2)
local consented = formations.answer(2, "consent")
local completed = formations.complete(1)
```

### State shape

Durable formation state tracks founders, invitations, consent, expiry, fee phase and resulting guild.
A proposer pointer connects an interrupted charter with its fee. Public view types describe incoming
invitations, founders, progress and completion availability. The game retains the actual fee ledger,
currency representation, name/home catalog and persisted namespaces.
A response is `{ ok, state, replayed, reason, fellowshipId, founderUserId }`. `fellowshipId` is set only by a
completed `complete`. `founderUserId` is set only with the reason `founder_unavailable`.

### Operations and host requirements

`start`, `invite`, `answer`, `complete`, `projection` and `settle` coordinate the lifecycle.
Supply social records, shared membership custody, grouping-domain/name lookup, fresh privacy relations,
event ids, clock, home catalog and notifications. The fee port supplies idempotent hold/commit/refund
operations returning explicit committed/replayed/rejected/uncertain outcomes. The configured founder
count and fee must match the formation rules behind the record port. Bind durable profile effects and
exact session/character authority in the game; callbacks must reconcile receipts after uncertainty.
The charter stores `expiresAtSec` and every host compares it with the clock.
So the clock must be wall time comparable across servers and restarts; see [shared time](#shared-time).

**Refusals.** A refusal is `{ ok = false, state = nil, replayed = false, reason }`.
`start`, `invite`, `answer`, `complete` and `settle` refuse with `formation_unavailable` when no record port or no fee port is bound.
`projection` returns `false` in that case.
`start`, `invite`, `answer` and `complete` run one at a time for each actor on a host.
A call that arrives while the same actor's social operation is running refuses with `social_busy` and changes nothing.
`settle` and `projection` are not serialized and never return `social_busy`.
Reasons from the fee port, the admission policy, the formation rules and the record port pass through unchanged.

| Operation | Reasons the adapter itself returns |
| --- | --- |
| `start` | `social_busy`, `creation_denied`, `charter_requires_home_hub`, `formation_active`, `formation_settling`, `formation_unavailable`, the fee port's hold reason or `fee_unavailable` |
| `invite` | `social_busy`, `formation_unknown`, `realm_mismatch`, `name_unavailable`, `already_member`, the admission policy's reason, `formation_expired` |
| `answer` | `social_busy`, `invite_unknown`, `name_unavailable`, `already_member`, `formation_expired` |
| `complete` | `social_busy`, `formation_unknown`, `founders_missing`, `founder_unavailable`, `formation_expired`, `formation_closed` |
| `settle` | the fee port's refund reason or `fee_unavailable`, the record port's reason |

**Expiry.** A charter expires at `expiresAtSec`.
An `invite`, a consent or a `complete` that reaches the record at or after that second refuses with `formation_expired`.
The same call cancels the charter, refunds the fee and clears the proposer pointer.
It records no invitation and no founder seat, and `complete` releases the membership claims it made.
A decline or a withdrawal at expiry still returns `ok = true` with the cancelled charter.
`invite` and `complete` refuse for another reason first when one applies, such as `founders_missing`; the charter then waits for the next `settle`.
An invitation at expiry is refused and refunded in [roblox-social-formation.luau](../examples/snippets/roblox-social-formation.luau):

```luau
balances[4] = 7
assert(formations.start(4, "group_b").ok and balances[4] == 0)
counters.clock += 600
local late = formations.invite(4, 5)
assert(not late.ok and late.reason == "formation_expired" and balances[4] == 7)
```

**Names.** `invite` refuses with `realm_mismatch` when the target is not placed in the charter's realm.
It refuses with `name_unavailable` when the target is in the realm but `memberNameFor` returns nil.
A consent refuses with `name_unavailable` when the answering user has no display name.
It refuses with `already_member` only when that user belongs to a fellowship.

**Start.** `start` records the held fee on the new charter.
When that write is refused, `start` cancels the charter, refunds the fee, clears the pointer and returns the refusal.
When the write landed and only its answer was lost, `start` returns the forming charter.

**Answers.** A withdrawal reaches the user's own charter first.
It looks for the charter they founded or joined on this host, then the charter their durable proposer pointer names, then a charter that only invited them.
A proposer can therefore withdraw on a host that never saw the `start`.
Declining one charter's invitation leaves the user's founder seat in another charter.
Withdrawing from one charter leaves a pending invitation from another.
When a decline, a withdrawal or `settle` finds the charter cancelled, it returns the charter after the refund is recorded, so `state.feeState` is `refunded`.
It stays `held` when the refund or its record did not complete; the proposer pointer then remains for the next `settle`.

**Completion.** `complete` claims a pending membership for each founder before it completes the charter.
When a claim fails, it releases the claims it made in that call and refuses with `founder_unavailable`.
The response names that founder in `founderUserId`.
The charter stays forming with the fee held, so the proposer can retry `complete` or withdraw.
When the completion event is refused, `complete` releases its claims and returns that refusal.
When the write fails and the charter cannot be read back, it keeps the claims and returns the failure; a retry finishes or releases them.
A completion that landed with a lost answer founds the fellowship as usual.
A retried `complete` claims again for a founder whose pending claim was released in between.

**Settlement.** `settle` commits the fee of a completed charter only after it has read the fellowship record or created it.
When it creates the record, it also confirms every founder's membership and calls the fellowship notification once.
When the record can be neither read nor created, `settle` returns that refusal and keeps the pointer and the hold.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/social-fellowship.verify.luau --name "formation host"
```

The [executable fixture](../src/roblox/social-fellowship.verify.luau) uses a two-founder charter
and a seven-unit fee. It verifies completion, membership confirmation, repeated settlement and recovery
across uncertain holds, fee commits, refunds and an unreadable charter-write response.
The [sibling specification](../src/roblox/social-formation.verify.luau) covers expiry on every event, unavailable
founders, refused and lost writes, and settlement of a completed charter whose fellowship record is missing.
Run it with `lute run tools/gate.luau --file src/roblox/social-formation.verify.luau`.

### Invariants

An orphaned fee hold is refunded and its proposer pointer is durably cleared before an immediate
retry can create a fresh charter. Uncertain refunds or pointer-clear failures keep admission closed.

- A durable proposer pointer precedes the fee hold and charter write.
- Uncertain holds and refunds retain their proposer pointer for reconciliation.
- Privacy admission and current membership precede founder consent.
- All required membership claims precede charter completion.
- Completed guild records and membership confirmation remain recoverable across fee-commit failure.
- Proposer pointers clear only after the relevant fee outcome is confirmed.
- An invitation, a consent or a completion at or after expiry cancels the charter and refunds the fee in the same call.
- A refused or expired completion leaves no membership claim that it made.
- A release never removes a membership the founder gained elsewhere.
- The fee of a completed charter is committed only once its fellowship record exists.
- `founder_unavailable` names the founder in `founderUserId`.

## roblox-social-host

Coordinate actor exclusion, social caches and membership settlement.

Wrap the record service in a fellowship host, then found under actor exclusion, read the cached membership and settle it, as in [roblox-social-host.luau](../examples/snippets/roblox-social-host.luau):

```luau
local host = SocialHost.fellowships(records)
local founded = host.serially(1, function()
	return host.claimThenCommit(1, "f1", function()
		return records.found(charter)
	end)
end)
local membership = host.membershipOf(1, false)
local held = host.claimThenCommit(1, "f2", function()
	return records.found(charter)
end)
local settled = host.settleUnlessBusy(1)
```

### State shape

`Membership`, `Response` and `Host` bind observed record and per-actor ownership.

Types and configuration are exported from [src/roblox/social-host.luau](../src/roblox/social-host.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [social-host](../src/roblox/social-host.luau) | `fellowships`; `fellowships(source?)` returns `serially`, `loadRecord`, `cachedRecord`, `remember`, `membershipOf`, `cachedMembership`, `adopt`, `forget`, `settle`, `settleUnlessBusy`, `commitRecord`, `claimThenCommit`, `isMember` | `Membership`, `Response`, `Host` |

`serially(actorUserId, body)` runs `body` unless the same actor already has one running on this host.
In that case it returns `{ ok = false, state = nil, replayed = false, reason = "social_busy" }` and does not call `body`.
Every adapter operation that runs through `serially` can therefore return `social_busy`.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

`fellowships(source)` takes one argument: an optional [social records](#roblox-social-records) service.
It takes no clock, identity or exclusion port. The host keeps actor exclusion and both caches itself.
The records service supplies the durable reads, membership claims, confirmations and releases.
Without a service, `loadRecord`, `commitRecord` and `claimThenCommit` refuse with `fellowship_unavailable`, and `membershipOf` and `settle` return nil.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/social-host.verify.luau --name "confirms a claimed membership once the record commits and serves it from cache"
```

The [executable specification](../src/roblox/social-host.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: confirms a claimed membership once the record commits and serves it from cache.

### Invariants

Membership is confirmed only after record commit. Cached identity matches authority. Failed/uncertain settlement retains recovery work.

## roblox-social-notes

Coordinate preset inbox delivery and projections without accepting arbitrary message text.
Import [roblox/social-notes](../src/roblox/social-notes.luau), configure phrase parsing,
expiry projection, label and send interval, then call `create` with inbox and recipient ports.

Configure phrase decoding and the send interval, bind your inbox, catalog, filter and recipient sources, then send and project a note, as in [roblox-social-notes.luau](../examples/snippets/roblox-social-notes.luau):

```luau
local notes = SocialNotes.configure({
	phrases = function(_catalog: unknown): { Notes.Phrase }?
		return catalog
	end,
	live = function(stored: { Notes.Note }, _now: number): { Notes.Note }
		return stored
	end,
	presetLabel = "Set phrases",
	sendIntervalSec = 3,
}).create(deps, fellowshipOf, nearby, nameFor)
local sent = notes.send(1, 2, "greeting")
local hurried = notes.send(1, 2, "greeting")
local loaded = notes.refresh(2)
local view = notes.projection(2)
```

### State shape

Durable inbox records own note identities, authors, phrase identities, read status and receipt history.
The coordinator caches inboxes. For each sender it keeps the start time of the last send attempt, whether that
send is still running and whether it delivered a note. Catalog text remains external.

### Operations and required host operations

`recipients` deduplicates group and candidate views. `send` validates the preset, throttle, recipient,
sender name, contact policy and platform filter before delivery. `refresh`, `noticed`, `markRead`,
`projection` and `forget` manage readback, privacy, expiry and session lifetime.
Supply durable inbox operations, clock, names and recipients plus current catalog, contact, filter,
read-privacy and notification ports. A missing filter fails closed. The game owns phrase content,
permissions, storage namespace, native filtering and notifications.
Stored notes expire against the clock, so it must be wall time comparable across servers and restarts; see [shared time](#shared-time).

The cooldown limits attempts, not deliveries.
It starts when a send passes the `note_cooldown` check, before `send` reads recipients or the sender name and before it calls the contact policy, the filter or the inbox.
By default `send` refuses with `note_cooldown` within `sendIntervalSec` of the start of that sender's last attempt.
A send that is then refused, that the inbox refuses or whose host operation throws has still spent the interval.
A send refused for a missing inbox, with `phrase_unknown` or with `note_cooldown` starts no cooldown and calls none of those operations.
`attemptIntervalSec` is optional and defaults to `sendIntervalSec`. Set it lower to let a sender retry sooner after a send that delivered nothing.
An attempt that is still running, or that delivered a note, holds the sender for `sendIntervalSec` from its start.
An attempt that ended without a delivery holds the sender for `attemptIntervalSec` from its start.
`configure` raises `invalid note attempt interval` unless the value is from 0 to `sendIntervalSec`.
At 0 a refused send is not limited here, so limit the request before it reaches `send`.
A note counts as delivered as soon as the inbox stores it, before the cache refresh and the notification run.
`forget` clears the sender's cooldown. A send still running for a forgotten sender then leaves none.

`send` checks in this order and returns the first refusal:

1. `notes_unavailable` when no inbox is bound.
2. `phrase_unknown`.
3. `note_cooldown`.
4. `recipient_unknown`.
5. `name_unavailable` when the sender has no display name.
6. The contact policy's reason.
7. `notes_unavailable` when no filter is bound.
8. The filter's reason.
9. The inbox's delivery reason.

`projection` returns `label` whenever `available` is true, including for a reader who may not read notes.
The unavailable projection has no `label`. `notes` is a frozen list in every projection.
A refused send spends the interval as a delivered one does, as in [roblox-social-notes.luau](../examples/snippets/roblox-social-notes.luau):

```luau
host.now = 104
assert(notes.send(1, 2, "farewell").reason == "phrase_unknown")
assert(notes.send(2, 2, "greeting").reason == "recipient_unknown")
assert(notes.send(2, 1, "greeting").reason == "note_cooldown")
host.now = 107
assert(notes.send(2, 1, "greeting").ok and notes.send(2, 1, "greeting").reason == "note_cooldown")
notes.forget(2)
assert(not notes.projection(2).loaded)
```

A shorter attempt interval lets a refused send retry sooner, while a delivered note still costs the send interval, as in [roblox-social-notes.luau](../examples/snippets/roblox-social-notes.luau):

```luau
local lenient = SocialNotes.configure({
	phrases = decoded,
	live = kept,
	presetLabel = "Set phrases",
	sendIntervalSec = 3,
	attemptIntervalSec = 1,
}).create(deps, fellowshipOf, nearby, nameFor)
host.now = 200
assert(lenient.send(1, 1, "greeting").reason == "recipient_unknown")
assert(lenient.send(1, 2, "greeting").reason == "note_cooldown")
host.now = 201
assert(lenient.send(1, 2, "greeting").ok)
host.now = 203
assert(lenient.send(1, 2, "greeting").reason == "note_cooldown")
```

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/social-messaging.verify.luau
```

The [fixture](../src/roblox/social-messaging.verify.luau) uses real note rules and durable inbox
coordination with neutral phrases, a three-second throttle and a fifty-second lifetime.

### Invariants

- Only current catalog phrases reach durable delivery.
- Unknown recipients and refused contact/filter decisions cannot store notes.
- Privacy hides cached inbox contents; expiry removes notes from projections.
- Read acknowledgment changes durable inbox state before cache replacement.
- Forgetting a subject discards its throttle and inbox caches.
- A send that passes the cooldown check spends the sender's interval before any contact, filter or inbox operation runs.
- Two delivered notes of one sender start at least `sendIntervalSec` apart.

## roblox-social-panel

Turn the social families' client projections into one pure list of panel rows with ready-built server intents.

Build the panel rows from the published projections, your local state, host callbacks and content, then activate a row to send its ready-built intent, as in [roblox-social-panel.luau](../examples/snippets/roblox-social-panel.luau):

```luau
local rows = Panel.rows({
	projection = projection,
	state = state,
	host = host,
	content = content,
})
local refusal = find(rows, "Refusal").text
local invite = assert(find(rows, "Invite_9").activated)
local remove = assert(find(rows, "Remove_2").activated)
invite()
remove()
```

### State shape

`Projection` reads the party, warband, rally, fellowship, formation, notes, whisper, mail, bank, trade, market and
guild bank views those families already publish. `State` holds the pane, chat scope, drafts, selections and pending
review. `Row` is a label, button, input, slot grid, navigation strip, letter or trade exchange tagged with its pane.

Types and configuration are exported from [src/roblox/social-panel.luau](../src/roblox/social-panel.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [social-panel](../src/roblox/social-panel.luau) | `rows`, `say`, `summary`, `inviteable`, `guildInviteable`, `noteComposer`, `founded`, `creedText`, `creedNext`, `amount`, `marketDraft`, `marketOffer`, `marketSearchOffer`, `marketSearchNext`, `itemFilterLabel`, `itemFilterNext`, `itemFilterPage`, `itemDraft` | `Projection`, `State`, `Host`, `Content`, `Builder`, `Input`, `Row`, `RowKind`, `RowAction`, `Slot`, `TradeSide`, `Review`, `Intent`, `MailIntent`, `TradeIntent`, `CreedIntent`, `MaterialIntent`, `MailCommand`, `TradeCommand`, `TradeOffer`, `BankTransfer`, `ItemFilters`, `MarketItems`, `MailDraft`, `Creed`, `CreedDraft` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply `Host.send` for the returned intents, local selection and draft setters, a review setter and mute and block
actions. `Content.text` overrides any default English line or refusal by key, and names guilds (`guild.<id>`),
rallies (`rally.<id>`), places (`place.<id>`), realms (`realm.<id>`), creed choices and classes. `Content.extend`
appends the adopter's own sections before panes are chosen.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/social-panel.verify.luau --name "builds the wire intent for each choice and shows the consumer's refusal text"
```

The [executable specification](../src/roblox/social-panel.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: builds the wire intent for each choice and shows the consumer's refusal text.

### Invariants

Rows are a pure function of the projection, state and content. Every spending choice asks for a review first and
commits only on confirm. Only the current pane's rows and global rows are returned, or only the review while one is
pending for that pane.

## roblox-social-party

Each service exposes its bounded projection refusal history through `service.projectionRefusals()`. The configured host retains its bounded aggregate history for existing observers.

Compose durable membership with invitation tracking, projections, reconnect/succession and rally admission.
Import [roblox/social-party](../src/roblox/social-party.luau), call `configure(config)`, then
`create(dependencies, partyPort)`.

Configure invitation lifetimes, projection bounds and party ids, bind the mounted party service with your membership projection and lookups, then invite and accept, as in [roblox-social-party.luau](../examples/snippets/roblox-social-party.luau):

```luau
local social = SocialParty.configure({
	lootMode = "round_robin",
	rally = rally.project,
	inviteTtlSec = 10,
	leaderTransferTtlSec = 5,
	maxProjectionRefusals = 8,
	maxDisplayName = 16,
	maxCandidates = 2,
	partyId = newPartyId,
	memberFallback = fallbackName,
	inviterFallback = "player",
	reportProjectionRefusal = reportRefusal,
}).create(deps, parties)
local invited = social.partyInvite(1, 2)
local accepted = social.partyAccept(2)
```

### State shape

The supplied party port owns durable member, invite, loot and leadership state.
This coordinator tracks projected memberships, pending invitation routes, rally selections and a
bounded refusal log. Exported view types describe candidates, members, invitations and leadership
transfer. Account ids are opaque strings; subject ids use the Roblox host's numeric identity seam.

### Operations and host requirements

Party commands cover invitations, acceptance/decline, leaving/removal, leadership transfer/disband,
disconnect/reconnect and expiry sweep. `partyProjection`, `candidateProjection` and `partyAudience`
derive server views. `rallyBoard`, `joinRally` and `leaveRally` bind authored objectives through the
supplied rally decoder. `pendingInviteCount` and `projectionRefusals` expose host observations.

`admission(readMembership, partyReadPort, soloId)` builds an authoritative numeric-subject roster
query. Supply a committed membership outcome and party readback plus a game-owned solo identifier.
Missing/failed membership reads refuse; a known ungrouped subject receives a solo roster. A grouped
subject must still appear in the live party record, and every member identity must be a positive integer.

Supply the atomic party port plus membership read/projection, optional full snapshot projection,
candidate rows, grouping-domain lookup, current character identity, display names, clock and rally
selection projection. Configure rally policy, loot mode, TTLs, bounded observations/candidates,
party-id construction, fallback labels and refusal reporting. Keep native subscriptions, actual
names/text, visibility policy, objective catalogs and record/index storage scope in the game.
Use clocks and TTLs consistent with the supplied party rules.
Stored deadlines need wall time comparable across servers and restarts; see [shared time](#shared-time). Readbacks must reflect actual durable
outcomes; projection refusals are observed rather than treated as successful index writes.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/social-party.verify.luau
```

The [executable fixture](../src/roblox/social-party.verify.luau) composes real membership,
atomic party and rally systems with neutral identities. It tests candidate admission, durable
membership projection, pending-route cleanup, leadership succession, bounded refusals and rally expiry.

### Invariants

- Invitations target visible candidates in the same configured grouping domain.
- Successful member transitions project current seats and clear displaced seats.
- Pending invitation routes are released on accept, decline, replacement and departure.
- Reconnection uses current character identity and durable membership rules.
- Leadership and invitation deadlines use the supplied clock and matching TTLs.
- Refusal observations stay bounded, and expired objectives cannot admit a new rally selection.
- Admission distinguishes a known solo subject from unavailable membership and refuses mismatched rosters.

## roblox-social-records

Coordinate ordered durable records, ledgers, inboxes and indexes.

Create the record service over your store, key functions, clock and configured social rules, then claim, found and confirm a fellowship, as in [roblox-social-records.luau](../examples/snippets/roblox-social-records.luau):

```luau
local records = assert(Records.create({
	store = store,
	keyFor = fellowshipKey,
	memberKeyFor = memberKey,
	clock = clock,
	fellowship = fellowship,
	formation = formation,
	warband = { project = warband.read, found = warband.found, transition = warband.transition },
}))
local claimed = records.claimMembership(1, "f1")
local founded = records.found(charter)
local confirmed = records.confirmMembership(1, "f1")
local duplicate = records.found(charter)
local missing = records.read("f2")
```

### State shape

Typed store outcomes feed fellowship/formation/warband ports, settled ledgers, keyed records and bounded indexes.

Types and configuration are exported from [src/roblox/social-records.luau](../src/roblox/social-records.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [social-records](../src/roblox/social-records.luau) | `create`, `inbox`, `index`, `keyed`, `ledger`; `create` returns the `Service` described below; `ledger` returns `apply`, `read`; `inbox` returns `deliver`, `inbox`, `markRead`; `keyed` returns `getOutcome`, `updateOutcome`; `index` returns `add`, `list`, `remove` | `Outcome`, `Store`, `FellowshipPort`, `FormationPort`, `WarbandPort`, `Dependencies`, `Refusal`, `RecordResult`, `Result`, `FormationResult`, `Status`, `ProposerResult`, `Membership`, `MembershipResult`, `WarbandMembership`, `WarbandMembershipResult`, `LedgerOutcome`, `Settled`, `LedgerCore`, `LedgerDependencies`, `Ledger`, `InboxCore`, `InboxDependencies`, `InboxResult`, `Inbox`, `KeyedOutcome`, `KeyedDependencies`, `Keyed`, `IndexDependencies`, `IndexListing`, `Index`, `Service` |

`create(dependencies)` returns `(Service?, reason?)`. The `Service` operations fall in four groups.

| Group | `Service` operations |
| --- | --- |
| Fellowship record | `read`, `found`, `apply`, `foundFromFormation` |
| Fellowship membership | `readMembership`, `claimMembership`, `confirmMembership`, `releaseMembership` |
| Formation | `readFormation`, `startFormation`, `applyFormation`, `readProposerFormation`, `setProposerFormation`, `clearProposerFormation` |
| Warband | `readWarband`, `foundWarband`, `applyWarband`, `readWarbandMembership`, `claimWarbandMembership`, `confirmWarbandMembership`, `releaseWarbandMembership` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject compare-and-swap/update/read operations, record projectors, clocks, keys and bounds.
Records store the clock's value and every server compares it. Supply wall time comparable across servers and restarts; see [shared time](#shared-time).

Every constructor consumes the [kernel store port](api.md#kernel-store): `read` returns
uncached data and `update` returns committed data through the shared kernel Result envelope.
Bind the native budgeted backend with `roblox/persistence/store.new`.
Membership, formation-pointer, record, ledger and inbox replays use the kernel's complete
readback confirmation before granting authority. Failed or different readback refuses.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/social-records.verify.luau --name "refuses foreign guild and formation identities before applying events"
```

The [executable specification](../src/roblox/social-records.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: refuses foreign guild and formation identities before applying events.

### Invariants

Foreign record identity refuses before applying events. Ordered updates preserve readback identity. Duplicate receipts do not settle twice. Index reservation confirms the caller's complete entry through `same`; a matching identifier with another payload is insufficient, including after a lost write reply.

## roblox-social-warband

Coordinate several intact parties through durable membership records, invitations, orders and rally requests.
Import [roblox/social-warband](../src/roblox/social-warband.luau), configure the rule projections,
limits, request lifetime, rally location, identifiers and display fallback, then call `create(dependencies)`.

Configure unit and command rules and the rally zone, bind records, party readback and consent checks, then found a warband and invite another party, as in [roblox-social-warband.luau](../examples/snippets/roblox-social-warband.luau):

```luau
local warbands = SocialWarband.configure({
	unitOf = core.unitOf,
	command = core.command,
	maxParties = 20,
	requestTtlSec = 30,
	rallyZone = "zone_a",
	warbandId = function(partyId: string, _now: number, sequence: number): string
		return partyId .. ":band:" .. sequence
	end,
	memberFallback = fallbackName,
}).create(deps)
local founded = warbands.act(1, "found", 0, warbands.project(1, true).revision, "objective_a", "zone_a")
local invited = warbands.act(1, "invite", 3, warbands.project(1, true).revision, "objective_a", "zone_a")
local denied = warbands.act(2, "order:Regroup", 0, warbands.project(2, true).revision, "objective_a", "zone_a")
local view = warbands.project(1, true)
```

### State shape

Durable records own warband units, command, invitations, revisions and per-party membership claims.
The coordinator caches observed records and invitations plus short-lived requests for rally invitations.
Each party retains its own membership, leadership and loot state.

### Operations and host requirements

`act` handles founding, invitations, acceptance, departure, removal, command transfer, orders,
markers and rally requests. `project` reads a subject's current view; `refresh` reconciles cached bands.
Supply durable record operations, party membership/read ports, clock, names, contact permission and
objective validation. Reads and mutation replies must describe committed state; unavailable records
refuse admission. Warband records store the clock's value, so supply wall time comparable across servers and restarts; see [shared time](#shared-time). The game owns objective catalogs, location policy, storage namespaces and native notices.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/social-warband.verify.luau
```

The [fixture](../src/roblox/social-warband.verify.luau) uses real party, warband and record rules with
three independent parties, a seven-second request lifetime and a neutral rally location.

### Invariants

- Only current party leaders mutate a warband.
- Claims precede durable enrollment; confirmation and release reconcile interrupted membership changes.
- Commands use the expected durable revision and current party snapshots.
- Parties retain their membership and loot authority.
- Repeated rally requests do not extend their original expiry or enroll a party.
- Contact and objective permissions govern discovery and invitation requests.

## roblox-social-whispers

Coordinate platform-owned direct-chat channels and session projections.
Import [roblox/social-whispers](../src/roblox/social-whispers.luau), configure a symmetric pair
name and display fallback, then call `create` with realm, channel-open/close and name ports.

Configure pair naming, bind your direct-channel operations and realm lookup, then open, list and close whispers, as in [roblox-social-whispers.luau](../examples/snippets/roblox-social-whispers.luau):

```luau
local whispers = Whispers.configure({
	pairName = function(first: number, second: number): string
		return math.min(first, second) .. ":" .. math.max(first, second)
	end,
	memberFallback = function(userId: number): string
		return "player-" .. userId
	end,
}).create({ openWhisper = openChannel, closeWhisper = closeChannel, realmFor = realmFor }, nameFor)
local opened = whispers.open(1, 2)
local absent = whispers.open(1, 3)
local listed = whispers.projection(2)
local affected = whispers.close(1)
```

### State shape

The coordinator holds symmetric per-subject channel views and a per-pair pending flag. It stores no
message text. Native channels, filtering and communication permissions belong to the host platform.

### Operations and required host operations

`open` admits distinct subjects in the same realm, serializes concurrent opens for the pair and
revalidates both realm identities after the host returns.
`open` asks the host on every call, also for a pair that is already open, so the host's current permission decides.
Either participant may repeat it.
When the host refuses a pair that is open, `open` removes both cached sides, asks the host to close that channel and returns the host's refusal.
After a refused `open`, send both participants their projection; read `projection` before the call to learn whether the pair was open.
When the host names the same channel again, `open` returns it and changes nothing.
When the host names a different channel, `open` stores the new name for both sides and asks the host to close the old channel.
A host open that throws leaves an open pair as it was.
The realm check still runs first, so a repeat across realms refuses with `direct_chat_target_absent` before the host is asked.
That refusal leaves the cached pair for `close`.
When a participant leaves the realm while the host answers a repeated open, `open` closes the pair and the channel the host returned.
A host close that throws during `open` is rethrown after the cached sides are gone.
`open` has no limiter of its own, so limit the request before it reaches `open`.
`projection` provides sorted recipient views.
`close` first removes both cached sides of every channel of the subject.
It then asks the host to close each channel, in ascending order of the other participant's user id, and returns those ids.
When a host close throws, `close` still attempts the remaining channels and then rethrows the first failure.
The cached views are already gone, so a later `open` asks the host again.
A repeated open asks the host again, and a refusal closes the pair for both participants, as in [roblox-social-whispers.luau](../examples/snippets/roblox-social-whispers.luau):

```luau
local reopened = whispers.open(2, 1)
local repeated = whispers.open(1, 2)
assert(reopened.channelName == "direct-1-2" and repeated.channelName == "direct-1-2" and host.asked == 3)
host.blocked = true
local refused = whispers.open(1, 2)
assert(not refused.ok and refused.reason == "direct_chat_blocked" and host.closed[2] == "direct-1-2")
assert(#whispers.projection(1) == 0 and #whispers.projection(2) == 0)
host.blocked = false
assert(whispers.open(2, 1).ok and #whispers.projection(1) == 1 and #host.closed == 2)
```

The host must enforce current platform direct-chat permission, create/mark/seat channels, return
refusals and dispose channels when requested. The game owns namespace, display policy and native lifetime.
This module carries no lines; the host's native channel delivers them.
A pair that one participant has blocked can therefore exchange lines until either participant calls `open` again or the host calls `close`.
The host must stop delivery when a block is reported: check [`directAllowed`](#roblox-chat) for each line it relays, or `close` the pair.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/social-messaging.verify.luau
```

The [fixture](../src/roblox/social-messaging.verify.luau) checks reentrant open exclusion,
symmetric views/disposal and a realm change during the asynchronous host operation.

### Invariants

- Each pair has at most one in-flight open attempt.
- Presence and the admitted realm are rechecked after channel creation.
- A stale successful open is disposed without adding cached views.
- Pending exclusion is cleared even when the platform callback throws.
- Closing a subject removes its peer views; platform message handling remains external.
- Every `open` asks the host, and a pair the host refuses is closed for both participants.
- An open pair holds the channel name the host gave last, and a channel it replaced is closed.
- A host close that throws leaves no cached view behind.

## roblox-target-selection

Cycle ordered candidates, select pointer hits and release distant targets.

Bind your screen point type, resolve a tap to the nearest candidate, step the ranked cycle and release a target held out of range, as in [roblox-target-selection.luau](../examples/snippets/roblox-target-selection.luau):

```luau
local projected = Selection.create(function(point: Point): (number, number)
	return point.x, point.y
end)
local tapped = projected.tapSelection(nil, { x = 124, y = 104 }, candidates, 24)
local missed = projected.pickNearestToTap({ x = 400, y = 400 }, candidates, 24)
local first = assert(Selection.nextInCycle(nil, tapped, 0, 3, "actor-a,actor-b", ranked))
local second = assert(Selection.nextInCycle(first.cycle, first.id, 1, 3, "actor-a,actor-b", ranked))
local release = Selection.release(40, 2)
local held = release.observe(55, 10)
local dropped = release.observe(nil, 12)
```

### State shape

`Candidate<P>` carries stable identity/point; `Release` retains out-of-range timing.

`nextInCycle` returns a `Pick` with the selected ID and a `Cycle` to pass to the next press.
Supply the current selection, a clock in seconds, an idle timeout, a signature for the eligible
targets and a function returning their ranked IDs. Change the signature when membership or an
interrupting priority changes. Keep it stable when movement alone should preserve the cycle.
The cycle retains the ranked array. Supply an array whose contents stay stable for its lifetime.

Presses through the idle deadline reuse the saved order while the selection and signature match.
When the signature changes, the first unvisited target in the new order wins. When all have been
visited, the timeout elapses or the selection changes externally, a fresh cycle skips the selected
first choice if another target exists. An empty ranking returns nil.

Types and configuration are exported from [src/roblox/target-selection.luau](../src/roblox/target-selection.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [target-selection](../src/roblox/target-selection.luau) | `create`, `nextInCycle`, `pickNext`, `release`; `create` returns `pickNearestToTap`, `tapSelection`; `release` returns `observe`, `reset` | `Candidate`, `Cycle`, `Pick`, `Release` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply ordered candidates, coordinate reader, hit/radius observations, range and grace duration.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/target-selection.verify.luau --name "cycles, wraps and recovers from an absent selection"
```

The [executable specification](../src/roblox/target-selection.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: cycles, wraps and recovers from an absent selection.

### Invariants

Exact hits win. Equal distances use lexical identities. In-range observations reset release timing; missing points count as outside.

## roblox-thumbstick

Convert touch displacement into dead-zone movement and a bounded knob.

Create a pad from your radius, dead zone and touch zone, anchor it at the first touch and read the movement vector from each drag, as in [roblox-thumbstick.luau](../examples/snippets/roblox-thumbstick.luau):

```luau
local pad = Thumbstick.create({ radiusPx = 50, deadZone = 0.2, zoneWidth = 0.4, zoneHeight = 0.5 })
local stick = pad.anchorAt(touch)
local resting = pad.drag(stick, { x = 125, y = 400 })
local pushed = pad.drag(stick, { x = 120, y = 300 })
local half = pad.drag(stick, { x = 150, y = 400 })
local released = pad.release()
```

### State shape

`Stick = { anchor, knob, vector }`; each `Vec2` is `{ x, y }`.

Types and configuration are exported from [src/roblox/thumbstick.luau](../src/roblox/thumbstick.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [thumbstick](../src/roblox/thumbstick.luau) | `create`; `create` returns `anchorAt`, `drag`, `knobFor`, `release`, `vectorFor` and the constants `DEAD_ZONE`, `RADIUS_PX`, `ZONE_HEIGHT_SCALE`, `ZONE_WIDTH_SCALE` | `Vec2`, `Stick` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply radius/dead-zone/screen-zone tuning and observed touch points. The game tracks touches, draws UI and submits movement.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run examples/thumbstick/run.luau
```

The [complete example](../examples/thumbstick/run.luau) includes configuration and executable assertions.

### Invariants

Dead-zone input yields zero. Movement magnitude and knob displacement clamp at the radius. Release yields zero movement.

## roblox-trade

Coordinate a durable, revisioned two-profile exchange over injected profile and receipt stores.
Import [roblox/trade](../src/roblox/trade.luau), call `configure(config)`, then `create(dependencies)`.
Call `mount` to serve the intent remote, or `hub` for a per-viewer trade panel over the same service.

Create the trade service from your configured exchange policy and host ports, then open an exchange, place a revisioned offer and watch a stale request refuse, as in [roblox-trade.luau](../examples/snippets/roblox-trade.luau):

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

### State shape

`Account` projects coin, inventory and pending receipt pointers from the game's profile.
`State` extends the pure exchange state with captured character and session identities.
Durable receipts contain both offers, characters, the reviewed revision, decision and grant markers.
The game retains its profile schema, storage namespaces, migration and item policy.

### Operations and host requirements

`intent` admits an authenticated subject's open, offer, lock, confirm or cancel request.
`recover` reconciles a durable decision; `admit` recovers pointers for an arriving character.
`playerRemoving` cancels an active exchange; `sweepExpired` cancels expired offers.
`state` and `stateFor` expose the current exchange view.

`mount(dependencies)` creates the service and serves one remote named by `intentRemote`
(default `TradeIntent`) through `Bus.serve`. Each request's `Result` goes to `result`; while
`paused` returns true, requests receive `trade_paused` and nothing changes. It also subscribes
`admit` and `playerRemoving` to the host's profile admission and departure signals. `Mounted.dispose`
releases all three subscriptions. A missing bus, result sink, signal or `schedule` returns
`remote_unavailable`.

`hub(dependencies)` returns a `Hub` for a trade panel. `projection(userId)` binds the viewer's
current session and returns a `View`: coin, tradeable unbound stacks with labels, the open exchange
as a `HubState` keyed by stringified user id, a pending receipt id and the latest `HubReply`. The
first projection after a session change admits that character, so interrupted receipts recover
before the panel renders. A settled or cancelled exchange stays visible as the terminal reply after
the state clears. `intent` accepts the same requests as the service plus `{ kind = "retry", tradeId }`,
which recovers only a trade the viewer is in or holds a pointer for. A replaced session clears the
viewer's earlier reply. `forget` cancels the viewer's exchange and drops their panel state.
`HubDependencies` adds `itemFor` labels, optional `nameFor` display names, and the
`absentName` and `unknownItem` fallbacks.

Supply pure exchange and receipt codecs, account projection, capacity and unbound-item rules,
profile lookup, related-profile policy and transaction receipt admission. Supply a profile commit
operation which atomically records a transaction with its effect and returns the actual durability
outcome. Repeated transaction identifiers must replay without applying their effect again.

The receipt store's update callback may retry. It must return its committed value, or an uncertain
failure which the coordinator can reconcile by reading. `profileFor` must resolve an active exact
session. Context identities, authenticated subject identity, positions, authorization, identifiers,
clock and optional expiry scheduling come from the host. Positions require finite x, y and z.
Receipts store the clock's value. Supply wall time comparable across servers and restarts; see [shared time](#shared-time).
Receipt codecs must admit its range.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/trade.verify.luau
```

The [executable fixture](../src/roblox/trade.verify.luau) uses two neutral profile accounts,
an idempotent commit port and a receipt map. It tests conservation, repeated recovery, failed grants,
uncertain receipt writes, unreadable decisions, replacement sessions and expiry.
The [durability fixture](../src/roblox/trade-durability.verify.luau) stops the process at each hold,
decision and grant boundary, crashes after the decision, and grants players admitted on two servers.
It refuses forged, distant, unrelated and rate-flooded requests, then shows the mounted remote. The
[hub fixture](../src/roblox/trade-hub.verify.luau) yields inside the policy check while offers
change, sessions are replaced, partners leave or exchanges expire. Panels never confirm an unseen
revision, revive a cancelled exchange or deliver into another character on the same account.

### Invariants

- Consent applies only to the reviewed offer revision and captured sessions.
- Both holds precede a committed decision; a cancelled decision refunds recorded holds once.
- A committed decision remains recoverable until both grants and pointer cleanup settle.
- Unreadable or malformed decisions never authorize moving either account.
- Profile transaction replay cannot duplicate holds, grants or refunds.
- Game policy, profile projection and native remote lifetime remain outside the coordinator.
- Pausing the mounted remote refuses requests without touching any exchange.
- A panel confirms only the revision it saw, and a retry recovers only the viewer's own trade.

## roblox-travel-placement

Find clear, grounded arrival/entrance positions through injected geometry.

Search outward from a destination with your candidate, clearance, floor and commit operations until one frame is clear and on safe ground, as in [roblox-travel-placement.luau](../examples/snippets/roblox-travel-placement.luau):

```luau
local placed = Travel.place({
	count = 2,
	candidate = frameAt,
	clear = clear,
	ground = ground,
	floor = floorUnder,
	safe = level,
	commit = commit,
})
```

### State shape

`PlacementHost`/`EntranceHost` describe candidates and floor evidence; operations return a frame or nil.

Types and configuration are exported from [src/roblox/travel-placement.luau](../src/roblox/travel-placement.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [travel-placement](../src/roblox/travel-placement.luau) | `entrance`, `place` | `PlacementHost`, `EntranceHost` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject candidate/point generation, collision clearance, ground/near/far floor queries, safe checks and commit/frame construction.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/travel-placement.verify.luau --name "occupied arrival selects the first clear supported floor before committing"
```

The [executable specification](../src/roblox/travel-placement.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: occupied arrival selects the first clear supported floor before committing.

### Invariants

Placement commits only a clear supported candidate. Search is bounded. An unsafe or absent floor cannot produce a destination.
The host supplies a practical nonnegative whole `count`; `2 * count + 1` must fit the safe integer
range. Both searches capture that count before observations. Invalid counts return nil without
calling geometry or commit ports; exhausted searches return nil without committing a destination.

## roblox-world-prompts

Choose which nearby interactable an actor can use right now and bind the input that triggers it.

### State shape

A `Prompt` is one registered interactable. It has an `id`, a `position` getter returning plain `Point` numbers
(or nil while it has no place), an inclusive `range` and an optional `facing` cone in radians.
`Position` is the type of that getter, `() -> Point?`.
`Reach` is the `position` and `range` pair, which a `Prompt` and the server's `reach` check both use.
`facing` is the largest angle between the look direction and the prompt, from 0 to pi; pi admits every direction. It also has a
`priority` (default 0), an optional `enabled` predicate, optional `holdSeconds`, a `label` key and `onTrigger`. `Actor` is a position and a look
direction. `View` is what the host presents for the winner: `id`, `label`, the bound `action` and `holdSeconds`.
The adapter holds the registered prompts, one winner, one optional hold and the pressed flag.

Types and configuration are exported from [src/roblox/world-prompts.luau](../src/roblox/world-prompts.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [world-prompts](../src/roblox/world-prompts.luau) | `create`, `facing`, `reach`; `create(config)` returns `dispose`, `holding`, `register`, `release`, `trigger`, `update`, `winner` | `Point`, `Position`, `Reach`, `Actor`, `Prompt`, `View`, `HoldPhase`, `Host`, `Config`, `Outcome` |

`create({ action, margin, host })` binds `action` once and returns the adapter. `register(prompt)` returns its
unregister.
It raises `prompt_facing_invalid` for a `facing` below zero, above pi or not a number.
An unregister removes only the prompt it was returned for; after the same id is registered again, the old one does nothing.
`update()` reads the actor, keeps every enabled prompt that is placed, within `range` and inside its
`facing` cone, and picks one winner: highest `priority`, then nearest, then lowest `id`. The current winner keeps
its place against an equal-priority rival until that rival is nearer by more than `margin`; a higher priority
always takes over.
`trigger()` first checks the winner again against the actor as it is at that moment.
It returns `"triggered"` after calling the winner's `onTrigger`, or `"holding"` when the winner has `holdSeconds`.
It refuses with `disposed`, `already_pressed`, `no_winner`, `no_actor`, `prompt_disabled`, `out_of_range` or `not_facing`, checked in that order.
`no_actor` means the host has no actor; `prompt_disabled` means the winner's `enabled` now answers false.
`out_of_range` means the winner has no position or the actor is beyond its range; `not_facing` means the actor looks outside its cone.
A refused press fires nothing, starts no hold and does not use up the press; the winner stays shown until the next `update()`.
A hold completes in
the first `update()` at or after its seconds and is cancelled by `release()`, by the winner changing or leaving,
or by its unregister. One press fires at most once; `release()` arms the next press. The bound input calls
`trigger()` on press and `release()` on release.

`reach(actor, prompt, tolerance)` is the pure range check.
`prompt` is a `Reach`: any table with the `position` getter and `range` of a `Prompt`, so the server passes the definition the client registers.
It is true when the prompt has a position and the distance is at most `prompt.range + tolerance`.
It is false for a negative or non-finite range, tolerance or distance, and while the prompt has no position.
The range test in `update()` and `trigger()` is `reach` with tolerance zero.
`facing(actor, target, maxAngle)` is the cone check: true when the angle between the look direction and the target is at most `maxAngle`.
An angle of pi or more admits every direction, and a negative angle or one that is not a number admits none.
An actor with no look direction faces only a target it stands on.
The client adapter only proposes: the server re-validates every interaction request with `reach`
(and its own rules) against positions it owns before it changes anything.

The fragment binds one prompt to a host and triggers it, from [roblox-world-prompts.luau](../examples/snippets/roblox-world-prompts.luau):

```luau
local crate: Prompts.Reach = { position = cratePosition, range = 6 }
local prompts = Prompts.create({ action = "interact", margin = 1, host = host })
local unregister = prompts.register({
	id = "crate",
	position = crate.position,
	range = crate.range,
	facing = math.rad(60),
	label = "open_crate",
	onTrigger = function(id: string)
		table.insert(opened, id)
	end,
})
local winner = prompts.update()
local outcome = prompts.trigger()
```

The server checks the same definition with a tolerance, as in [roblox-world-prompts.luau](../examples/snippets/roblox-world-prompts.luau):

```luau
local tolerance = 1
assert(Prompts.reach(actor.position, crate, tolerance))
assert(not Prompts.reach({ x = -4, y = 0, z = 0 }, crate, tolerance))
assert(not Prompts.reach(actor.position, crate, -tolerance))
assert(Prompts.facing(actor, assert(crate.position()), math.rad(60)))
```

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply `actor()` (position and look direction, or nil while there is no body), a `clock()` in seconds,
`show(promptId, view)`, `hide(promptId)` and `bind(action, callback) -> unbind`, where the callback receives
true on press and false on release. Optional `hold(promptId, phase)` reports `started`, `completed` and
`cancelled` for progress feedback. Call `update()` from the frame step or a slower cadence the game chooses.
`clock()` only times holds on this client, so any steady local clock serves; its value is never stored or sent.

A game can back the host with its input contexts, with custom UI, or with engine prompts.
`promptFor`, `textFor` and `character` below are the game's.
This host is backed by engine prompts.
The engine fragment `world-prompts-proximity-host` is not run by the snippet check:

```luau
local ProximityPromptService = game:GetService("ProximityPromptService")

local shown: ProximityPrompt? = nil
local held: ProximityPrompt? = nil

local host = {
	actor = function()
		local root = character.PrimaryPart
		if root == nil then
			return nil
		end
		local at, look = root.Position, root.CFrame.LookVector
		return { position = { x = at.X, y = at.Y, z = at.Z }, look = { x = look.X, y = look.Y, z = look.Z } }
	end,
	clock = os.clock,
	show = function(promptId, view)
		local prompt = promptFor(promptId)
		prompt.ActionText = textFor(view.label)
		prompt.HoldDuration = 0
		prompt.Enabled = true
		shown = prompt
	end,
	hide = function(promptId)
		local prompt = promptFor(promptId)
		prompt.Enabled = false
		if shown == prompt then
			shown = nil
		end
	end,
	bind = function(_action, callback)
		local pressed = ProximityPromptService.PromptTriggered:Connect(function(prompt)
			if prompt ~= shown then
				return
			end
			if held ~= nil then
				callback(false)
			end
			held = prompt
			callback(true)
		end)
		local released = ProximityPromptService.PromptTriggerEnded:Connect(function(prompt)
			if prompt == held then
				held = nil
				callback(false)
			end
		end)
		return function()
			pressed:Disconnect()
			released:Disconnect()
		end
	end,
}
```

Each instance starts disabled with a generous `MaxActivationDistance`, so the adapter alone decides range,
facing and hold time and the engine shows one prompt at a time.
The service events fire for every engine prompt in the place.
So the host passes on a press only from the prompt it is showing and a release only for the prompt that was pressed.
A trigger from any other engine prompt never reaches the winner's handler.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/world-prompts.verify.luau --name "keeps the winner inside the hysteresis margin and yields beyond it or to priority"
```

The [executable specification](../src/roblox/world-prompts.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: keeps the winner inside the hysteresis margin and yields beyond it or to priority.

### Invariants

At most one prompt is shown. `show` and `hide` run once per winner change, never per update. The range edge is
inclusive. Equal candidates resolve by id whatever the registration order. A press fires at most once and never
without a winner. A cancelled hold never fires. `dispose` hides the winner, cancels the hold, unbinds once and
is idempotent; nothing reaches the host afterwards. The adapter never decides authority.
A press fires only a winner that is still enabled, in range and faced when the press arrives.
The client's range test and the server's `reach` read the same position getter and range.
An old unregister never removes a newer prompt with the same id.

## route-admission

Validate route policy, decide outgoing handoffs and admit destination arrivals using pure rules.
Import [identity/routing](../src/core/identity/routing.luau) or `Identity.routing`, then call `create`.
The game supplies realm labels, identifier validators, text limits and fallback refusal policy.

Create the routing rules, give every reason id a refusal row, project the policy and decide a handoff before admitting its arrival, as in [route-admission.luau](../examples/snippets/route-admission.luau):

```luau
local routing = Identity.routing.create(config)
for _, id in routing.REASON_IDS do
	table.insert(refusals, { id = id, recoverable = true, retryable = true, holdsAtDoor = true, line = id })
end
local policy = assert(routing.projectPolicy(content))
local decision = routing.decide(policy, request(11))
local route = assert(decision.route)
assert(decision.outcome == "routed" and route.destinationPlaceId == 303 and route.deadlineAtUnix == 15)
local late = routing.decide(policy, request(16))
assert(late.outcome == "refused" and assert(late.refusal).reason == "target_missed")
assert(routing.accept(policy, arrival).outcome == "accepted")
assert(routing.boundPlaceIds(policy)[1] == 303)
```

### State shape

`Policy` is a frozen projection of a channel/universe/source binding, destination/place index,
attempt/time budgets, handoff freshness and refusal rows. `Request` contains character identity,
request and currently held session/acquisition/revision, selection/issue/current times, attempt
and an authoritative destination resolution. Decisions carry a route or a structured refusal.
`Arrival` carries the expected channel, universe/place and source/character/destination identities.

### Operations

`projectPolicy` validates and detaches game content into a frozen policy, rejecting duplicate
destinations/places, malformed refusal tables and explicitly unrouted channel bindings. `decide`
validates a request, enforces its binding, attempt budget, clock ordering, deadline and held-session
identity, then verifies its resolver result and bound destination. An absent resolution is classified
using known destination facts such as realm, level and unlock policy. `refuse` creates an approved
refusal, using the configured fallback when its reason or policy is invalid. `accept` checks the
arrival's channel/universe/source/place binding. `boundPlaceIds` projects the destination places.

The rules also expose two frozen values. `REASON_IDS` lists every refusal reason ID.
`projectPolicy` returns nil when one of them has no refusal row or when two rows share an ID.
`REALMS` is the rules' own copy of the realm-key-to-label map.

### Required host operations

None are called by the rules. The host owns current time, held lease/session authority, selection,
destination resolution and actual teleport/recovery.
A request carries `issuedAtUnix` and `nowUnix`, and a route carries `deadlineAtUnix` to the destination server.
Use wall time comparable across servers and restarts; see [shared time](#shared-time). A resolver result must come from the game's
authoritative admission path, including unlock and destination eligibility; client-supplied matching
fields are not proof of admission. Arrival checks establish a binding match, not authentication of a
native carrier or ownership of a character. The game must authenticate that carrier and acquire/fence
the destination lease before admitting a player. Never pass client data as the held-session authority.

Configuration includes pure structural/namespaced identifier validators, the realm-key-to-label map,
identity/refusal/unrouted text limits, unknown request label and invalid-binding refusal. The factory
copies its configuration and realm map. Keep actual destinations, place IDs, player-facing lines,
channel policy, budgets, clock and native lifetime in the game.

### Runnable example

```sh
lute run tools/gate.luau --file src/core/identity/routing.verify.luau
```

The [fixture](../src/core/identity/routing.verify.luau) uses neutral realms, named synthetic place
identities, colon-separated destination IDs, smaller text limits and short budgets. It exercises frozen
projection, routing, exact deadlines, session fencing, refused resolutions, arrival binding and fallback text.

### Invariants

- Unrecognized or malformed policy fails closed with the configured invalid-binding refusal.
- Mutable content cannot alter the projected policy or the factory's realm map.
- A request's channel/universe/source and current held session must match its authority.
- Clock regression, exhausted attempts and late requests cannot produce routes.
- Resolver subject/destination facts must match the captured request and projected catalog.
- Arrival place and source bindings must match the projected policy.
- The pure rules perform no storage, scheduling, discovery or native teleport operations.

## social

Coordinate parties, fellowships, warbands, formation, shared banks, allies, notes and chronicles.

Configure party membership, open a party, invite and admit a second account and refuse an invite past capacity, as in [social.luau](../examples/snippets/social.luau):

```luau
local membership = Social.membership.membership(settings)
local opened = assert(membership.open({ partyId = "party-1", realmId = "north", founderId = "player-1", at = 0 }))
local invite =
	{ accountId = "player-2", invitedBy = "player-1", targetRealmId = "north", targetGrouped = false, at = 1 }
local invited = assert(membership.invite(opened.state, invite))
local joined = assert(membership.accept(invited.state, { accountId = "player-2", accepterGrouped = false, at = 2 }))
assert(#joined.state.members == 2 and joined.state.leaderId == "player-1")
local full, fullReason = membership.invite(joined.state, outsider)
assert(full == nil and fullReason == "party_full")
```

### State shape

Each component exports its own `State`: membership/invites/transfers, formation consent/fee holds, bank receipts, ally history, note delivery and witnessed vows.

Types and configuration are exported from [src/core/social/init.luau](../src/core/social/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [allies](../src/core/social/allies.luau) | `allies`; `allies` returns `emptyState`, `projectPrivate`, `projectState`, `transition` | `QualificationKind`, `Entry`, `State`, `Policy`, `Result`, `QualifyEvent`, `ReconcileEvent`, `Event`, `Authority`, `Config` |
| [chronicle](../src/core/social/chronicle.luau) | `chronicle`; `chronicle` returns `emptyState`, `projectChronicle`, `projectState`, `transition` | `ActiveStatus`, `TerminalStatus`, `Definition`, `ActiveVow`, `Deed`, `State`, `Applied`, `Rejected`, `Result`, `AccessPolicy`, `ContributionAuthority`, `Event`, `Config` |
| [fellowship](../src/core/social/fellowship.luau) | `fellowship`; `fellowship` returns `create`, `createFromFormation`, `projectState`, `transition`, `validCreed` | `Member`, `Invite`, `Creed`, `CreedDraft`, `FormationRequest`, `Event`, `EventDraft`, `Audit`, `State`, `FoundRequest`, `Result`, `Config` |
| [formation](../src/core/social/formation.luau) | `formation`; `formation` returns `projectState`, `start`, `transition` | `Founder`, `State`, `EventDraft`, `Event`, `StartRequest`, `Result`, `Config` |
| [group](../src/core/social/group.luau) | `group`; `group` returns `admit`, `emptyState`, `projectRelations`, `projectState`, `transition`, `visibleRoster` | `Relations`, `Admission`, `Ticket`, `State`, `Result`, `Decision`, `Request`, `Authority`, `MemberEvent`, `ReconcileEvent`, `Event`, `Config` |
| [guildbank](../src/core/social/guildbank.luau) | `guildbank`; `guildbank` returns `apply`, `emptyState`, `knowsOperation`, `projectState`, `receiptsFor` | `Receipt`, `Operation`, `Entry`, `Withdrawal`, `Command`, `State`, `Result`, `Config` |
| [guildhome](../src/core/social/guildhome.luau) | `guildhome`; `guildhome` returns `slotFor`, `slots` | `Slot`, `Config` |
| [guildledger](../src/core/social/guildledger.luau) | `guildledger`; `guildledger` returns `acked`, `beginDeposit`, `canWithdraw`, `claim`, `claimed`, `emptyLedger`, `projectLedger`, `refund`, `settle` | `Pending`, `Ledger`, `Limits`, `Receipt`, `ProfileInput`, `Config` |
| [membership](../src/core/social/membership.luau) | `membership`; `membership` returns `accept`, `acceptLeaderTransfer`, `decline`, `disband`, `invite`, `kick`, `leave`, `markAbsent`, `markPresent`, `open`, `projectState`, `setLootMode`, `sweep`, `transferLeader` | `LootMode`, `Member`, `Invite`, `LeaderTransfer`, `State`, `Result`, `Config`, `Core` |
| [notes](../src/core/social/notes.luau) | `notes`; `notes` returns `deliver`, `emptyState`, `live`, `markRead`, `phrases`, `projectState` | `Note`, `State`, `Result`, `Phrase`, `Catalog`, `Delivery`, `Config` |
| [profile](../src/core/social/profile.luau) | `profile`; `profile` returns `default`, `project` | `FellowshipIdentity`, `State`, `Config` |
| [rally](../src/core/social/rally.luau) | `rally`; `rally` returns `project` | `Row`, `Config` |
| [roster](../src/core/social/roster.luau) | `roster` configures snapshot reduction. `sharing` configures presence admission, eligibility, XP and contribution splits. | `Member`, `Party`, `Actor`, `Runtime`, `Result`, `Config`, `RewardParty`, `Point`, `Presence`, `XpEvent`, `ContributionEvent`, `Share`, `Contribution`, `SharingConfig`, `Sharing` |
| [warband](../src/core/social/warband.luau) | `warband`; `warband` returns `found`, `project`, `read`, `transition` | `Party`, `Unit`, `Invite`, `Transfer`, `Order`, `State`, `Event`, `Parties`, `Result`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply realm/capacity/privacy/rank/admission policy, bounds, clocks and pure projectors. Use injected durable records and host settlement for multi-record effects.
Social records store invitation, charter and note deadlines. Their `now` must be wall time comparable across servers and restarts; see [shared time](#shared-time).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/social/allies.verify.luau --name "combines every denial category without mutating the stored allies"
```

The [executable specification](../src/core/social/allies.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: combines every denial category without mutating the stored allies.

### Invariants

Invites reserve capacity and name a recipient. A blocked member cannot be bypassed. Foreign ownership and stale fences refuse; shared goods and receipts retain custody.

Membership owns invitation replay, grouped admission, ordered succession, leader-only authority,
transfer consent and expiry, connected-character tie breaking, absence deadlines and rejoin identity.
Changing leadership preserves the roster, reservations and loot state. Repeated absence and transfer
requests do not extend their deadlines. Games supply capacities, allowed realms, timing and reward policy.
Run these rules directly with neutral policy:

```sh
lute run tools/gate.luau --file src/core/social/membership.verify.luau
```

### Party reward sharing

Call `Social.roster.sharing(config)` with a party projector such as the configured membership's
`projectState`, a 3D radius, coordinate, text, time and quantity limits, a contribution kind
decoder and a pure `eventIdFor(eventId, accountId)`. The party projector supplies an ordered roster
with unique account IDs, absence times, realm and disband time. Supply authoritative observations
and choose an ID encoding unique to each event and recipient in your receipt store.

- `projectPresence(value)` copies a map of account IDs to bounded finite `{x, y, z}` points.
- `eligible(party, origin, presence)` returns present members with a reported position at or inside
  the radius, in roster order. Extra observed accounts never receive a share.
- `shareXp(party, event, presence)` takes `{eventId, at, origin, amount, groupBonus?}`. For an
  eligible group of size N, it rounds `amount * (1 + groupBonus * (N - 1))` to the nearest integer
  (half up), then divides the pool evenly. Earlier members receive the remainder. A missing bonus
  means zero. The returned rows include eligible members with zero XP.
- `splitContribution(party, event, presence)` takes `{eventId, at, origin, kind, units}` and returns
  only positive awards with `eventId`, `kind`, `accountId`, `realmId`, `units` and `at`. Repeating the
  same inputs yields the same rows. The game applies and deduplicates awards under its own authority.

All four operations return a detached, frozen result and nil, or nil and a reason. The splits forward
party projection errors and refuse a disbanded roster with `party_disbanded`. Malformed fields, IDs,
timestamps, origins and presence refuse before any awards are returned. XP requires a nonnegative
whole amount and a safely representable integer pool. Contributions require an admitted kind, positive
whole units and bounded derived IDs. An empty eligible group returns an empty array. For a nonempty
group the optional bonus must be finite and between zero and one inclusive.

Run the [two-member example](../examples/party-rewards/run.luau) with
`lute run examples/party-rewards/run.luau` or the [boundary cases](../src/core/social/sharing.verify.luau)
with `lute run tools/gate.luau --file src/core/social/sharing.verify.luau`.

## stats

Turn a character's level, worn gear and active effects into the numbers combat and the character sheet read.
These are effective stats after level-tier caps, maximum health, armor mitigation, configured derived values such as attack
or spell power, and gated defensive chances such as dodge or block.

The game names its stats, its equipment slot rule and every coefficient. Play owns the pipeline: base, gear and
effects add into a total, the total passes the level-tier caps into effective stats, and formulas read the
effective stats. One configuration then feeds the server's damage rules and the client's character sheet, so the
two never disagree.

Build the rules once from your stat names, slot rule and coefficients, then read a worn character's sheet, a derived value and mitigated damage, as in [stats.luau](../examples/snippets/stats.luau):

```luau
local sheets = Stats.sheet.rules({
	keys = { "armor", "might", "vigor" },
	slotAccepts = function(slot: string, category: string): boolean
		return slots[slot] == category
	end,
	tier = { levels = 10, soft = { might = 20 }, overSoft = 0.5 },
	health = { base = 50, perLevel = 10, stat = "vigor" },
	armor = { stat = "armor", constant = 100 },
	values = { attack = { terms = { { stat = "might" } } } },
})
local sheet = sheets.forSubject({ level = 3, equipment = { head = "cap", hand = "blade" } }, resolve)
assert(sheet.total.might == 26 and sheet.effective.might == 23)
assert(sheet.maxHealth == 72 and sheet.mitigation == 0.5)
assert(sheets.value("attack", sheet.effective) == 23)
assert(sheets.mitigate(40, sheet.effective.armor) == 20)
```

### State shape

`SheetConfig` lists the stat `keys` and a `slotAccepts(slot, category)` rule for which item categories count in which
equipment slot. It lists a `SheetTier` (levels per tier, per-tier `soft` and `hard` caps, and the value `overSoft` kept past
a soft cap). It lists a `SheetHealth` (base, per level and an optional stat that adds whole health), and a `SheetArmor` (the
armor stat and the mitigation constant). It also lists optional `values` and `chances` formulas. Optional `base` and
`effects` resolvers supply per-level or per-subject stats such as class attributes or active buffs.
`chanceInputs(subject, effective, resolve)` returns a `SheetChanceInputs` row per allowed chance; a chance it omits
is zero, so the game decides when a weapon may parry or a shield may block.

A `SheetFormula` adds `base` and its `terms` in order, then optionally takes the `mean` of the terms, applies
`scale` and clips at `cap`. Each `SheetTerm` reads one `stat` or one named `input`, optionally floor-divides it by
`per` and multiplies it by `scale`. Items resolve through `SheetResolver` to a definition with a `slot` category
and a `stats` table, or through `aggregate` to a `SheetContribution`. A `SheetSheet` holds `level`, `base`, `gear`,
`effects`, `total`, `effective`, `maxHealth`, `mitigation` and `chances`. Every stat map holds one number per key.

Types and configuration are exported from [src/core/stats/init.luau](../src/core/stats/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [sheet](../src/core/stats/sheet.luau) | `rules`; rules return `keys`, `level`, `tierOf`, `zero`, `sum`, `aggregate`, `fromDefinitions`, `effective`, `maxHealth`, `mitigation`, `mitigate`, `value`, `chances`, `forSubject` | `Values`, `Equipment`, `Contribution`, `Resolver`, `Term`, `Formula`, `Tier`, `Health`, `Armor`, `ChanceInputs`, `Config`, `Sheet`, `Rules` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

None. Supply item definitions through the resolver and character records with `level` and `equipment` (slot to
item id). Build the rules once from your content and share them between the server and the client. Read
`forSubject` for a character sheet, `effective` with your own totals for actors that do not wear items, `mitigate`
for incoming damage and `value` or `chances` for combat rolls. Rolls, random sources and presentation stay in the
game.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/stats/sheet.verify.luau --name "projects a subject's level, gear, effects, caps, health, mitigation and chances"
```

The [executable specification](../src/core/stats/sheet.verify.luau) supplies a complete configuration and covers
gear contribution, level tiers, health and armor, formulas, gated chances and construction refusals.

### Invariants

An item contributes only when its slot accepts its category and it is worn in exactly one slot. Negative,
non-finite and non-numeric amounts contribute nothing, and a total that would overflow keeps its last finite
value. Missing or nonsense levels read as level one. Past a soft cap only the `overSoft` share of the excess
counts; a hard cap clips. Maximum health is at least one and mitigated damage of a positive hit is at least one.
Mitigation stays below one. Unknown value names raise. Malformed configuration refuses at construction. Rules
are pure and keep no state.

## threat

Select threat targets and freeze combat contribution eligibility at encounter end.

### State shape

`table.State = { threat: { [string]: number }, targetActorId: string }`; contribution records hold effective credit, presence and an encounter-end character snapshot.

Types and configuration are exported from [src/core/threat/init.luau](../src/core/threat/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [contribution](../src/core/threat/contribution.luau) | `create`; `create` returns `asParticipant`, `eligible`, `eligibleAtEnd`, `finish`, `observe`, `record` | `Point`, `DungeonAdmission`, `Relation`, `Observation`, `Credit`, `ActorContribution`, `EndActor`, `Encounter`, `Participant`, `Config` |
| [table](../src/core/threat/table.luau) | `empty`, `prune`, `remove`, `rules`, `targetFor`; `rules(config)` returns `add`, `taunt` | `Config`, `State`, `Candidate`, `Pruned` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply takeover/taunt tuning, eligible/alive/leash/melee observations, categories, radii and deadlines. The host installs state, drives pursuit and persists rewards.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/threat/contribution.verify.luau --name "credits only effective contested actions against an eligible relation"
```

The [executable specification](../src/core/threat/contribution.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: credits only effective contested actions against an eligible relation.

### Invariants

Takeover requires exceeding the threshold. Ties use actor identity. Taunts exceed the current maximum. Encounter-end eligibility cannot change with later movement or replacement.

## trade

Settle mutually confirmed, revisioned offers and retain recovery receipts.

Configure the exchange limits, record one side's offer and settle only after both players lock and confirm the same revision, as in [trade.luau](../examples/snippets/trade.luau):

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

### State shape

`State` holds offers, revision, locks, confirmations and settlement phase. Receipt records/wire maps/pointers retain exact grant identity.

Types and configuration are exported from [src/core/trade/init.luau](../src/core/trade/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [exchange](../src/core/trade/exchange.luau) | `exchange`; `exchange(config)` returns `empty`, `offer`, `settled`, `step` | `Stack`, `Offer`, `Phase`, `State`, `Config` |
| [receipt](../src/core/trade/receipt.luau) | `receipts`; `receipts(config)` returns `pointers`, `project`, `wire` | `Record`, `Projected`, `Wire`, `Pointer`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply item/count/coin/user/revision bounds, receipt policy and authoritative identities. The game handles proximity/admission and atomically persists both accounts.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/trade/exchange.verify.luau --name "resets both locks and confirmations whenever an offer changes"
```

The [executable specification](../src/core/trade/exchange.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: resets both locks and confirmations whenever an offer changes.

### Invariants

Offer edits clear both parties' locks and confirmations. Stale revisions refuse. Settlement and grant receipts prevent duplicate application.
The `exchange` module table and every `exchange(config)` result are frozen; the configuration is not.

## vendors

Buy and sell against configured vendors, finite stock and owner-scoped buyback.

Configure vendor arithmetic and admission, buy from finite stock, then sell an item back and reclaim it through the seller's own buyback receipt, as in [vendors.luau](../examples/snippets/vendors.luau):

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

### State shape

`State` contains stock and buyback receipts. `Account` is `{ gold, inventory }`. Operations return the next vendor state, the account and a decision.

Types and configuration are exported from [src/core/vendors/init.luau](../src/core/vendors/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [exchange](../src/core/vendors/exchange.luau) | `empty`, `vendor`; `vendor(config)` returns `buy`, `buyBack`, `buyStock`, `sell`, `sellBack`, `validateVendor` | `Inventory`, `Account`, `Ware`, `Vendor`, `Decision`, `Receipt`, `State`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply item admission, prices, inventory arithmetic, capacity, bounds, vendor catalog and time. Persist state and account together; choose owner/vendor buyback keys.
Buyback receipts store `expiresAt`. Supply wall time comparable across servers and restarts; see [shared time](#shared-time).

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/vendors/exchange.verify.luau --name "purchases and sales exchange coin and holdings without mutating inputs"
```

The [executable specification](../src/core/vendors/exchange.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: purchases and sales exchange coin and holdings without mutating inputs.

### Invariants

A refusal returns both original inputs. Receipt IDs increase within state. Consumed buyback receipts cannot apply twice.

## Optional consumer lint

Register the installed `src/checks/lint-rules/play_boundaries.luau` in Lute's `rulepaths` for code outside host adapters. The rule identifies direct channel operations, service lookups and input signals by syntax. Consumers can budget findings by file and `category` (`remote`, `input`, `store`, `cross-server`). Computed names and runtime authority remain the host's responsibility.

Use `remote-events.transport` and `remote-admission.new` for server channels. Client channel calls belong in the client's host adapter, which the rule reports with that advice. Use `input-contexts.mount` and `input-bindings.forContext` for gameplay input, and `persistence/store.new` for budgeted stores. The host supplies native cross-server operations. It can validate a resolved service with `IsA` for `MemoryStoreService` or `MessagingService` without reporting a lookup. Use kernel leases and confirmed readbacks for durable coordination.

## Area index

The area table links every kernel primitive, configured rule family and native adapter on this page. Read only the area that the task needs.

| Area | Reference |
| --- | --- |
| event-log | [Contract](#kernel-event-log) |
| codec | [Contract](#kernel-codec) |
| lease | [Contract](#kernel-lease) |
| result | [Contract](#kernel-result) |
| store | [Contract](#kernel-store) |
| value | [Contract](#kernel-value) |
| actors | [Contract](#actors) |
| bank | [Contract](#bank) |
| cast | [Contract](#cast) |
| character-leases | [Contract](#character-leases) |
| character | [Contract](#character) |
| chat | [Contract](#chat) |
| combat | [Contract](#combat) |
| control | [Contract](#control) |
| craft | [Contract](#craft) |
| death | [Contract](#death) |
| dialogue | [Contract](#dialogue) |
| effects | [Contract](#effects) |
| events | [Contract](#events) |
| identity | [Contract](#identity) |
| inventory | [Contract](#inventory) |
| loot | [Contract](#loot) |
| mail | [Contract](#mail) |
| match | [Contract](#match) |
| map | [Contract](#map) |
| motion | [Contract](#motion) |
| market | [Contract](#market) |
| net | [Contract](#net) |
| orders | [Contract](#orders) |
| persistence | [Contract](#persistence) |
| professions | [Contract](#professions) |
| progression | [Contract](#progression) |
| quest | [Contract](#quest) |
| roblox-animator | [Contract](#roblox-animator) |
| roblox-bank | [Contract](#roblox-bank) |
| roblox-camera | [Contract](#roblox-camera) |
| roblox-character-admission | [Contract](#roblox-character-admission) |
| roblox-character-creation | [Contract](#roblox-character-creation) |
| roblox-character-profile-admission | [Contract](#roblox-character-profile-admission) |
| roblox-character-deletion | [Contract](#roblox-character-deletion) |
| roblox-roster-lobby | [Contract](#roblox-roster-lobby) |
| roblox-roster-lobby-assembly | [Contract](#roblox-roster-lobby-assembly) |
| roblox-party-run | [Contract](#roblox-party-run) |
| roblox-chat | [Contract](#roblox-chat) |
| roblox-consumables | [Contract](#roblox-consumables) |
| roblox-contact-markers | [Contract](#roblox-contact-markers) |
| roblox-conversation-camera | [Contract](#roblox-conversation-camera) |
| roblox-cue-mixer | [Contract](#roblox-cue-mixer) |
| roblox-cue-playback | [Contract](#roblox-cue-playback) |
| roblox-data-store | [Contract](#roblox-data-store) |
| roblox-equipment-queue | [Contract](#roblox-equipment-queue) |
| roblox-equipment-rig | [Contract](#roblox-equipment-rig) |
| roblox-guild-bank | [Contract](#roblox-guild-bank) |
| roblox-hit-pause | [Contract](#roblox-hit-pause) |
| roblox-input-bindings | [Contract](#roblox-input-bindings) |
| roblox-input-contexts | [Contract](#roblox-input-contexts) |
| roblox-input-profile | [Contract](#roblox-input-profile) |
| roblox-inventory | [Contract](#roblox-inventory) |
| roblox-leased-record-session | [Contract](#roblox-leased-record-session) |
| roblox-mail | [Contract](#roblox-mail) |
| roblox-map | [Contract](#roblox-map) |
| roblox-market-profile-wallet | [Contract](#roblox-market-profile-wallet) |
| roblox-market-settlement | [Contract](#roblox-market-settlement) |
| roblox-market | [Contract](#roblox-market) |
| roblox-messaging | [Contract](#roblox-messaging) |
| roblox-movement-intake | [Contract](#roblox-movement-intake) |
| roblox-movement-sender | [Contract](#roblox-movement-sender) |
| roblox-nameplates | [Contract](#roblox-nameplates) |
| roblox-npc-motion | [Contract](#roblox-npc-motion) |
| roblox-party | [Contract](#roblox-party) |
| roblox-professions | [Contract](#roblox-professions) |
| roblox-persistence-store | [Contract](#roblox-persistence-store) |
| roblox-profile-store | [Contract](#roblox-profile-store) |
| roblox-profile-sessions | [Contract](#roblox-profile-sessions) |
| roblox-profile-transaction | [Contract](#roblox-profile-transaction) |
| roblox-profile-transfer | [Contract](#roblox-profile-transfer) |
| roblox-quest-durability | [Contract](#roblox-quest-durability) |
| roblox-remote-admission | [Contract](#roblox-remote-admission) |
| roblox-remote-events | [Contract](#roblox-remote-events) |
| roblox-screen-labels | [Contract](#roblox-screen-labels) |
| roblox-social-fellowship | [Contract](#roblox-social-fellowship) |
| roblox-social-formation | [Contract](#roblox-social-formation) |
| roblox-social-host | [Contract](#roblox-social-host) |
| roblox-social-notes | [Contract](#roblox-social-notes) |
| roblox-social-panel | [Contract](#roblox-social-panel) |
| roblox-social-party | [Contract](#roblox-social-party) |
| roblox-social-records | [Contract](#roblox-social-records) |
| roblox-social-warband | [Contract](#roblox-social-warband) |
| roblox-social-whispers | [Contract](#roblox-social-whispers) |
| roblox-target-selection | [Contract](#roblox-target-selection) |
| roblox-thumbstick | [Contract](#roblox-thumbstick) |
| roblox-trade | [Contract](#roblox-trade) |
| roblox-travel-placement | [Contract](#roblox-travel-placement) |
| roblox-world-prompts | [Contract](#roblox-world-prompts) |
| route-admission | [Contract](#route-admission) |
| social | [Contract](#social) |
| stats | [Contract](#stats) |
| threat | [Contract](#threat) |
| trade | [Contract](#trade) |
| vendors | [Contract](#vendors) |
