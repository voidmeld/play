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
| Select another area | [Area index](#area-index) |

## Shared setup

Each fragment on this page is a contiguous part of a file under `examples/snippets`, named on the line before it.
`lute run tools/check-snippets.luau` runs every file and compares every fragment with its file.
A fragment that needs engine services says that it is not run.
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
- Supply monotonic time for elapsed deadlines and the declared timestamps for durable records.
- Install related state and profile effects atomically. Atomic-store transforms can retry and must have no external effects.
- Return actual committed readbacks. Retain receipts after missing replies or uncertain writes.
- Fence yielding work against session, body and operation generations.
- Disconnect listeners, cancel work and dispose owned native resources when their lifetime ends.

Core rules discover no services. Adapters use injected operations.
The consumer owns authentication, namespaces, content, policy and deployment.
Headless fixtures prove their configured hosts; they prove no native rendering, live durability or consumer acceptance.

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
and `Change<E, P>`. Supply an optional event ceiling and bounded identity length, an owned event decoder,
identity and complete equality functions, a fresh projection seed and an ordered `apply` callback.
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

The caller supplies the clock value and any authoritative liveness observation. Never infer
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
next value, or return nil to cancel. Only the final committed readback can authorize
success; a value calculated during an earlier callback is not a receipt.

`compareAndSwap` checks absence or the entire decoded expected record, then copies
the desired record for the backend. Revision equality alone does not prove that
private payload fields still match. `committed` decodes and compares the returned
record against the desired value, refusing valid but divergent readback.

`confirm` reconciles a cancelled or uncertain update against a captured
`codec.copyData` result. It reads through the injected port and compares the entire
stored value, including known absence. Invalid snapshots, unavailable reads and
divergent rows refuse. Social membership, record, ledger and inbox replays share it.

`transactor(writer, clock?)` returns a transaction function for read-modify-write records
whose next value depends on the stored one, such as leases, admission slots or checkpoints.
Each call runs `change(current, now)` inside one atomic update. The change returns the next
value, or nil and a refusal reason to cancel; only the final attempt's refusal counts, since
the backend may rerun the callback against a newer snapshot. The optional clock is read on
every attempt. It must be finite and never move backwards across the transactor's calls.
Otherwise the attempt cancels with `clock_invalid`, so a write never carries an earlier time
than one the same owner already committed. A refusal wins over the backend's reason; otherwise
a backend refusal keeps its reason and a thrown or malformed reply refuses `store_failed`.
Success requires the committed readback to equal the final attempt's value as data, else
`readback_mismatch`; the result carries that readback. Like any uncertain write, a refusal
after the backend may have committed must be reconciled by reading durable state.

The [native binding](../src/roblox/persistence/store.luau) wraps the existing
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

## actors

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

### State shape

`State = { items, receipts, receiptOrder }`; requests identify direction, item, count, banker and receipt.

Types and configuration are exported from [src/core/bank/init.luau](../src/core/bank/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [vault](../src/core/bank/vault.luau) | `adjust`, `apply`, `default`, `project`, `request`, `sameRequest`, `vault` | `Inventory`, `Request`, `State`, `Config`, `Vault` |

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

## cast

Queue a cast near its cooldown deadline and reject stale wakeups.

### State shape

`State<T> = { nextToken, queued? }`; queued entries retain payload, due time and a generation token. `Windows` holds independent deadlines.

Types and configuration are exported from [src/core/cast/init.luau](../src/core/cast/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [queue](../src/core/cast/queue.luau) | `cancel`, `delayFor`, `empty`, `enqueue`, `minimumCadenceSec`, `ready`, `remaining`, `rules`, `shouldQueue`, `take`, `windows` | `Config`, `Entry`, `State`, `Windows` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply monotonic time, queue-window/retry tuning and immutable payloads. The game schedules wakeups, checks actor identity and executes the cast.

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

### Required host operations

Supply the saved schema, numeric/string bounds and a pure `migrate(unknown) -> unknown` projector.
The projector must leave its input unchanged; its result still passes the full record validator.
An identity projector deliberately refuses older schemas. Migration rules and their rollout belong to the game.
Factories snapshot scalar configuration; retirement also copies its phase maps. Phase sets must be disjoint.

Supply the [atomic store port](api.md#kernel-store) and a character-key builder. The port includes
uncached reads and atomic updates. A canceled callback that observes an apparent replay still
requires an uncached read confirming the expected record or permitted absence. Transport failures retain their
actual reason; an earlier callback observation never substitutes for durable readback.
Restoring an absent key confirms uncached absence and returns the unowned empty record without
a write. Acquisition, retirement and arrival require complete-record receipts.

Pass authoritative timestamps, TTL and session-liveness observations. Optional live-session callbacks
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
- Arrival requires the acquired revision to exceed its departure fence; another holder cannot reuse a consumed departure.
- Only the retirement operation with the matching fingerprint and an adequate fence can restore its tombstone.
- Retired characters cannot acquire or arrive, while their existing owner can drain and release.
- Replay preserves receipts. Callback retries clear provisional results. Unconfirmed, forged or failed readback does not become success.
- Saved rows require both receipt slots. Schema, limits and planner phase admission come from caller policy.

The executable character-lease suite owns generic record, receipt, atomic-store and handoff regressions. It rejects
missing, malformed and foreign receipt fields, fences every holder identity, compares complete records
and preserves detached replay results. Adopters retain checks for their configured schema, migrations,
limits and native persistence wiring. Atomic cases cover replayed acquisitions, malformed stored rows,
foreign identities, exact expiry, terminal revision reserve, retired-owner draining and durable receipt
recovery. Store callback retries and uncached readback remain observable at each adopter's native adapter.

See [adoption](adoption.md) for consumer boundary and cutover requirements.

## character

Coordinate death observations, recovery timers and cancellable body replacement.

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

### State shape

`Member` describes audience admission; `Bucket` and `Budget` track consumption; `Audience` and `Rule` describe channel scope.

Types and configuration are exported from [src/core/chat/init.luau](../src/core/chat/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [channels](../src/core/chat/channels.luau) | `allows`, `consume`, `pairName`, `parse`, `trim`, `window` | `Member`, `Audience`, `Rule`, `Bucket`, `Budget` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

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
The [example chat specification](../examples/world/chat.verify.luau) covers native filter failures
and sender/recipient session changes during filtering at the consumer's transport boundary.

## combat

The combat family has two components. `contact` decides whether an attack connects at all: admit an
immutable attack snapshot, reserve one contact after anticipation, recheck current custody and spatial
evidence, and retain recovery until its deadline. `hits` decides what a connecting attack does: whether it
misses, crits, is dodged, parried or blocked, and whether the attacker's weapon skill improves. Import
`src/core/combat/contact` and use `configure(config)`, or `src/core/combat/hits` and use `rules(config)`.
Cast retry windows remain a separate [cast](api.md#cast) concern.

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
returns a number in `[0, 1)`. The default hashes the stream and key with `hash`, so the same attack key always
produces the same outcome on every machine; inject a different source to share an existing roll stream or to
force outcomes in tests. Build keys from data that identifies one attack, such as tick, attacker, target,
ability and current health, so retries and replays agree.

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

The [specification](../src/core/combat/hits.verify.luau) covers stable keyed rolls, skill caps and favored
floors, training odds, the miss curve and ceiling, hit bonus, roll order, crit multipliers and rounding,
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

No native host operations are required. Supply a finite fixed-time delta, monotonic integer tick,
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

### State shape

`State` maps families to `Bucket` values; `Category` selects policy and `Result` returns the admitted duration and next state.

Types and configuration are exported from [src/core/control/init.luau](../src/core/control/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [diminishing](../src/core/control/diminishing.luau) | `apply`, `clone`, `empty`, `rules` | `Bucket`, `State`, `Category`, `Config`, `Step`, `Result` |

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

### State shape

`Recipe` contains material stacks and output; `Catalog` holds projected definitions under caller-provided source rules.

Types and configuration are exported from [src/core/craft/init.luau](../src/core/craft/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [recipes](../src/core/craft/recipes.luau) | `catalog`, `projectRecipe` | `MaterialStack`, `Recipe`, `SourceRule`, `Config`, `Catalog` |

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

## death

Decide what happens after a defeat: when release opens, where the character wakes, whether a party member may
revive it, and how much experience the defeat costs until the character walks back to its echo.

The death record itself (generation, phase, corpse, anchor and declared cost) is
[progression recovery](#progression); bind and hearth return is [progression hearth](#progression). This family
supplies the rules around them.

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
Selections refuse in a fixed order: out of reach (which closes the session), no open conversation, then an
invalid index. A conversation without a bound speaker has no reach limit. Each opening issues a new token;
refresh keeps it. `changed` fires once per publish and once per close of an open session.

## effects

Advance timed effects, stacks, periodic deadlines and dispels.

### State shape

`Entry` holds source, stack count, duration/expiry and periodic timing. `Application` and `Refresh` describe requested updates.

Types and configuration are exported from [src/core/effects/init.luau](../src/core/effects/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [timed](../src/core/effects/timed.luau) | `advance`, `advanceTimes`, `application`, `count`, `dispelFirst`, `expired`, `refresh`, `remainingFraction`, `remainingSec` | `Entry`, `Application`, `Refresh` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply applications, time/delta, refresh policy and stack caps. The host installs returned timing and applies emitted periodic effects.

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

### State shape

`Catalog` contains configured events; schedule `Context` projects active effects; watch `State` tracks phase, work, participants and tickets.

Types and configuration are exported from [src/core/events/init.luau](../src/core/events/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [catalog](../src/core/events/catalog.luau) | `catalog`, `finite`, `projectEvent`, `validateCatalog` | `Flag`, `Rollout`, `Schedule`, `Event`, `Catalog`, `Config` |
| [schedule](../src/core/events/schedule.luau) | `resolve`, `schedule`, `stableBucket`, `validateCatalog` | `Event`, `Catalog`, `Context`, `Effect`, `Resolution`, `Config` |
| [watch](../src/core/events/watch.luau) | `claim`, `emptyState`, `join`, `leave`, `projectEvent`, `protect`, `protectionBindingsValid`, `sync`, `watch`, `work` | `Phase`, `WorkPoint`, `Event`, `State`, `Result`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply calendars, rollout/admission rules, realm/work/protection definitions, clocks and rewards. Persist grants and acknowledgments in the game.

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

## identity

Coordinate rosters, names, account snapshots, creation, deletion and fenced leases.

[Character leases and retirement](api.md#character-leases) covers the character store, arrival receipts,
retirement planner and a standalone fake-host example. The [adoption guide](adoption.md) identifies
the displaced game implementations and their remaining policy/host bindings.
Account and character leases share the [kernel lease rules](api.md#kernel-lease); their stored schemas
and domain fences remain in their record codecs.

### State shape

`Roster` holds stable character identities. Account snapshots hold profiles and receipts. Creation/deletion `State` records phase, revision and fence; leases record owner and expiry.

Types and configuration are exported from [src/core/identity/init.luau](../src/core/identity/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [account-lease](../src/core/identity/account-lease.luau) | `MAX_FENCE`, `MAX_ID_BYTES`, `MAX_REVISION`, `MAX_SAFE_INTEGER`, `SCHEMA_VERSION`, `acquire`, `copy`, `empty`, `equal`, `release`, `renew`, `validate` | `Lease` |
| [account](../src/core/identity/account.luau) | `characterCard`, `clearDeletionTerminal`, `clearTerminal`, `copy`, `create`, `empty`, `equal`, `equalStored`, `markCharacterDeparted`, `markCharacterLevel`, `markCharacterPlayed`, `receiptFor`, `removeCharacter`, `transition`, `transitionDeletion`, `validate`, `validateStored` | `DeletionState`, `Base`, `CreationReceipt`, `Account`, `Extension` |
| [character-lease](../src/core/identity/character-lease.luau) | `create`, `copy`, `equal`, `witness`, `claim`, `retire`, `restore`, `arrive`, receipt readers | `Config`, `API`, `Record`, `Retirement`, `Arrival`, `Witness`, `Claim` |
| [character-lease-store](../src/core/identity/character-lease-store.luau) | `create`, `acquire`, `renew`, `release`, `retire`, `restore`, `arrive` | `Config`, `API`, `Store`, `StoreOutcome`, `Outcome`, `Accepted`, `Refused` |
| [creation-record](../src/core/identity/creation-record.luau) | `copy`, `copyReceipt`, `create`, `fromTransaction`, `matchesTransaction`, `receiptFromTransaction`, `receiptMatchesSeed`, `seedMatchesReceipt`, `validate`, `validateReceipt`, `validateStored` | `Seed`, `Receipt` |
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

### State shape

`Inventory` maps item IDs to counts; `Holdings` adds equipment/bank views. Cargo `State` contains claims, drops, extraction and delivery history.
Equipment `Wear` tracks accumulated use per equipped slot and per-copy wear lists in bag and bank.
Equipment plans return new inventory/slot maps, displacement and refusal information without installing state.

Types and configuration are exported from [src/core/inventory/init.luau](../src/core/inventory/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [cargo](../src/core/inventory/cargo.luau) | `carriedOf`, `census`, `create`, `emptyState`, `openDrops`, `projectState`, `retireTransient`, `step` | `Status`, `Cause`, `Claim`, `Drop`, `Total`, `Extraction`, `State`, `Intent`, `CommandKind`, `Command`, `Result`, `CensusRow`, `Config` |
| [equipment](../src/core/inventory/equipment.luau) | `equipment` configures wear normalization/copy transfers, breakage, repair quotes/plans and equip/unequip exchanges | `Requirements`, `ItemDef`, `ItemLookup`, `Equipment`, `Inventory`, `Wear`, `Decision`, `InventoryPort`, `Config`, `Plan`, `API` |
| [stacks](../src/core/inventory/stacks.luau) | `addToBag`, `capacity`, `copyBag`, `entries`, `fits`, `hasItem`, `isValidCount`, `normalizeBindings`, `permanent`, `removeFromBag`, `stacks`, `unboundCount` | `Inventory`, `Holdings`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply stack/capacity/permanent-item policy and cargo identity, quantity, timestamp and ledger bounds. The game persists inventory and settles emitted credit.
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

Capacity and stack limits hold. Bound/worn/permanent rules are explicit. A claim has one custodian and cannot be deposited twice.
The [cargo regression suite](../src/core/inventory/cargo.verify.luau) covers malformed commands,
monotonic caller clocks, conflicting identities, terminal carry replays, exact-deadline recovery and loss,
and conservation across death, disconnect, teleport and extraction. Delivery receipts retain their
original settlement time and deterministic per-material credit identities when replayed. Saved records
with torn claim/drop membership, missing deliveries, inconsistent totals or contradictory recovery fail
closed; valid projections are detached and immutable. Settled transient losses can be retired.
Wear follows a particular copy through equipment, bag and bank operations. Plans preserve their input maps.
Broken items contribute no active equipment. A changed quote or insufficient funds cannot produce a repair.

## loot

Draw configured loot and settle party need/greed/pass choices.

### State shape

Roll tables produce `Drop` values with receipt identity. A party `Decision` holds seats, choices, fixed deadline and saved `Result`.

Types and configuration are exported from [src/core/loot/init.luau](../src/core/loot/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [decision](../src/core/loot/decision.luau) | `decision`, `declare`, `due`, `open`, `settle` | `Choice`, `Seat`, `Result`, `Decision`, `Refusal`, `Config` |
| [roll](../src/core/loot/roll.luau) | `dropFor`, `dropsFor`, `receiptFor`, `roll`, `tableForMob`, `validRoll` | `Roll`, `Table`, `Drop`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply authored tables, receipt prefix, random samples, decision window and party eligibility. The host selects recipients and persists grants.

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

### State shape

`Envelope` contains phase, sender/recipient, attachments and receipts. `Pointer` indexes mailbox entries; `Account` holds coin and inventory.

Types and configuration are exported from [src/core/mail/init.luau](../src/core/mail/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [mailbox](../src/core/mail/mailbox.luau) | `advance`, `attachments`, `credit`, `debit`, `id`, `mailbox`, `pointers`, `prepare`, `read`, `sameRequest`, `valid` | `Inventory`, `Account`, `Stack`, `Attachments`, `Phase`, `Envelope`, `Pointer`, `Config`, `Mailbox` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply profile/account conversion, bag capacity, item admission, limits, time and identity. Persist mailbox transitions and account effects atomically.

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

## match

Admit and commit turns in a saved match: idempotent request receipts, revision and seat checks, clock skew, and per-kind turn deadlines. Keep each player's list of saved matches within limits. Rate the two players when a match ends.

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

Keep recipient mailboxes and sender outboxes in separate namespaces. Decode version 1 records, check the owner and entry keys, enforce bounds and supply empty records for absent keys. `read` returns a snapshot and a code. `change` applies its callback to a fresh private copy on each atomic retry. A returned refusal string discards that attempt. Return the committed snapshot and code on success, or nil and a failure code on refusal or uncertainty. A missing sender confirmation stops delivery. Sent history reads at most one page of references, newest first with ascending ids for ties. A reference without a matching delivery has no invitation. Only an explicit retry attempts delivery.

Use one time unit for lifetime, retention and the authoritative clock. Bind `identity` to a fresh match id and private seed. Both players’ blocks prevent new contact. Recipient opt-out stops new delivery. Accepted consent can recover after expiry or a later block. Make `create` idempotent by match id. Return `saved` for durable success, `pending` for uncertainty, and `closed` only on permanent refusal with no game created. `open` must check membership and return only that actor’s view. Keep private entries on the server. The public projection omits seed and readiness.

For durable pairing, call `pairing.new` with two separately namespaced atomic stores and an authoritative clock. Validate actors, ids, seed, dense two-id lists and entries before calling. Project each entry to search facts. Equality must cover every immutable field. Decode version 1 records at the store boundary. A reserved or matched ticket carries its pair id, other states have none. A pair holds two distinct ticket ids in ascending player order. A wrong identity is a corrupt host record and raises an error.

A store returns success and the actual committed row, or nil for absence. An update may retry its pure transform. Nil from the transform cancels a write. Report uncertain writes as unsuccessful. Reuse the same ticket ids, pair id and seed on retry. Never reuse an id for a different transaction. Ticket replies are private to the authenticated owner. Cancellation wins only while open.

`claim` reserves both tickets, optionally reserves an opponent guard and checks eligibility again before commit. Keep `compatible` pure and time-aware. Only `eligible` may consult external policy outside transforms. A definitive guard denial aborts the pair, while transient errors leave it repairable. Guard methods and `create` must be idempotent by pair id. Report success only after all creation effects, including indexes, are durable. On an interrupted claim, retry it or call `repair` by pair id. Committed consent survives expiry. Aborts release only their own reservations. Completion requires both matched tickets and a complete pair readback.

`Standing` is one player's rating with games, wins, losses and draws. `rules` takes the initial rating, a floor, the largest factor and a factor chosen from each standing. `pair` returns equal and opposite changes for a win, a loss or a draw (`winner` nil), never below the floor. `read` returns nil for a stored standing that its counts cannot reach.

Types and configuration are exported from [src/core/match/init.luau](../src/core/match/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [turns](../src/core/match/turns.luau) | `rules`, `seat`; the rules return `deadline`, `new`, `admit`, `commit`, `expire` | `Config`, `Record`, `Receipt`, `Request`, `Refusal`, `Admission` |
| [inbox](../src/core/match/inbox.luau) | `rules`; the rules return `reserve`, `project`, `ordered` | `Config`, `Inbox`, `Refusal` |
| [invitations](../src/core/match/invitations.luau) | `new`, `sameTerms`, `public`. The service supports `send`, `rematch`, `list`, `sent`, `respond`, `cancel`, `allow`, `block` and `contact` | `Config<M,L,G>`, `API<M,L,G>`, `Mailbox<M,L>`, `Outbox<M,L>`, `Store<T>`, `Reply<M,L,G>` |
| [leaderboard](../src/core/match/leaderboard.luau) | `rules`, `empty`, `index`, `pinned`, `batch`. The rules supply period arithmetic, posting, projection, incremental ranking and paging. | `Config`, `Ledger`, `Contribution`, `Projection<S>`, `Batch`, `Index`, `Page` |
| [pairing](../src/core/match/pairing.luau) | `new` returns `enqueue`, `get`, `cancel`, `claim` and `repair` | `Config<E>`, `API<E>`, `Ticket<E>`, `Pair<E>`, `Store<T>`, `Guard<E>`, `Effect`, `Reply<E>` |
| [search](../src/core/match/search.luau) | `rules` returns `active`, `window`, `compatible` and `choose` | `Config<Entry>`, `Ticket` |
| [rating](../src/core/match/rating.luau) | `rules`, `expected`; the rules return `empty`, `read`, `pair`, `expected` | `Config`, `Standing`, `Change` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

The game supplies its rules, the seat whose turn it is, an intent fingerprint and the timeout outcome. Persist each committed record with a compare-and-swap on its revision through the [kernel store](#kernel-store), and read it back before reporting success.

For the inbox, reserve the match in every player's list before writing it, write it, then project its summary with the request's token. A crash between the steps leaves a pending entry that the next read confirms or clears. `reserve` changes the list in place and returns a refusal (`PEER_LIMIT`, `ACTIVE_LIMIT` or `FULL`) or the id it evicted, so the game can drop data it keeps for that match.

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

## map

Track discoveries, project normalized world markers into a viewport and find paths across a cell grid.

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
| [renderer](../src/core/map/renderer.luau) | `compose`, `new` | `PreferredInput`, `Surface`, `Input`, `Result` |
| [updates](../src/core/map/updates.luau) | `emptyState`, `new`, `transition` | `NormalizedPoint`, `Sample`, `State`, `PanUpdate`, `MarkerUpdate`, `Output`, `Result` |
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

## motion

Choose a moving character's gait from its speed without flicker, and time an action's anticipation, contact and recovery onto an animation clip.

### State shape

`Settle` holds the gait shown, when it started and how long each other candidate has been seen since. `Timing` gives an action's phase lengths in seconds; `Marks` gives the clip positions of contact, optional recovery and the end.

Types and configuration are exported from [src/core/motion/init.luau](../src/core/motion/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [action](../src/core/motion/action.luau) | `phase`, `position` | `Timing`, `Phase`, `Marks` |
| [locomotion](../src/core/motion/locomotion.luau) | `advance`, `classify`, `new`, `settle`, `step` | `Gait`, `Config`, `Settle` |

`settle` and `step` update the caller-owned `Settle` in place and return the gait shown; use them for a per-frame tracker that one owner holds.
`advance(config, state, candidate, now)` leaves `state` untouched and returns a new `Settle` with the gait shown, for replicated or replayed state.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply the character's speed and the time each frame, gaits in rising speed with the first one as rest, and any airborne state such as jump or fall as a `settle` candidate. For an action, supply the seconds since it started and, once the outcome is known, the seconds since then; a game whose simulation already decided the outcome passes the elapsed time. The game plays the clips on its own animator at the returned position and speed.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/motion/locomotion.verify.luau --name "holds a gait through a brief flicker and switches once the new gait settles"
```

The [executable specification](../src/core/motion/locomotion.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: holds a gait through a brief flicker and switches once the new gait settles.

### Invariants

A gait changes only after the new one is seen for the settle time, except a return to rest, which is immediate. When several candidates compete, the one seen longest wins, and a tie goes to the first name in order. An action waits in `hold` until its outcome is confirmed, then plays contact and recovery for their full lengths; a refused action plays recovery only. A held action stays in contact after recovery. During anticipation the clip reaches its contact mark exactly as anticipation ends, and the clip position never passes its end.

## market

Coordinate listings, fills, fees, wallet holds and economic conservation.

### State shape

Book `State` contains listings, operations and receipts. Wallet `State` retains pending holds/claims. Conservation `Totals` and `Audit` compare both sides.

Types and configuration are exported from [src/core/market/init.luau](../src/core/market/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [book](../src/core/market/book.luau) | `apply`, `book`, `emptyState`, `knowsOperation`, `projectState`, `receiptsFor`, `search` | `Listing`, `ReceiptKind`, `Receipt`, `Operation`, `State`, `Result`, `Command`, `Search`, `Config` |
| [conservation](../src/core/market/conservation.luau) | `audit`, `conservation`, `measure` | `Totals`, `Audit`, `Config` |
| [goods](../src/core/market/goods.luau) | `bookFor`, `bookIds`, `catalog`, `isCategoryBook`, `matches`, `tradeableCount` | `ItemFacts`, `Class`, `Config`, `Filters` |
| [wallet](../src/core/market/wallet.luau) | `beginBuy`, `beginConsign`, `claim`, `compose`, `emptyLedger`, `emptyState`, `heal`, `ledgerOf`, `npcTrade`, `projectLedger`, `projectState`, `refund`, `settleConsign`, `wallet` | `Pending`, `State`, `Ledger`, `Result`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply book/fee/expiry rules, goods classification, account conversion, identifiers, clocks and durable coordination. The game provides realm admission and storage.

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

### State shape

`Bucket` holds token/time state; `KeyedState` partitions buckets by sender identity.

Types and configuration are exported from [src/core/net/init.luau](../src/core/net/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [rate-limit](../src/core/net/rate-limit.luau) | `consume`, `newBucket`, `tryConsume` | `Config`, `Bucket`, `KeyedState` |
| [payload](../src/core/net/payload.luau) | `create`, `decode` | `Bounds`, `Arguments`, `Config` |

`payload.create` captures bounds and returns a `decode(...unknown)` kernel result. It bounds argument
count, unique graph entries, table depth, each string and string key. It copies plain acyclic tables,
preserves shared aliases and nil argument positions through `Arguments.n`, and refuses function/thread
values and non-finite numbers. The optional `atom` predicate admits immutable native values, such as
vectors or Roblox value types, without traversing them. Omit it to accept only data values. This is
graph admission; handlers still validate their own request schemas. Run
`lute run tools/gate.luau --only specs --file src/core/net/payload.verify.luau`.

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply token capacity/refill policy, monotonic time, sender identity and requested cost. The host decodes requests and decides when to disconnect.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/net/rate-limit.verify.luau --name "keyed budgets isolate senders and preserve the input state"
```

The [executable specification](../src/core/net/rate-limit.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: keyed budgets isolate senders and preserve the input state.

### Invariants

One sender cannot spend another sender's budget. Refusal preserves state. Reversed or invalid time cannot manufacture tokens.

## orders

Advance work orders and realm patron payouts with durable claims.

### State shape

Work `State` holds orders, steps, phases and claims. Patron `State` holds order progress, calendar carry and payout history.

Types and configuration are exported from [src/core/orders/init.luau](../src/core/orders/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [patron](../src/core/orders/patron.luau) | `allowance`, `catalog`, `emptyState`, `patron`, `projectState`, `turnIn`, `weekOf` | `Order`, `Catalog`, `State`, `Result`, `Config` |
| [work](../src/core/orders/work.luau) | `emptyState`, `projectOrder`, `projectState`, `step` | `Phase`, `WorkOrderStep`, `WorkOrder`, `State`, `CommandKind`, `Command`, `Result` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply catalog, payout/cap/calendar policy, command identity, clocks and reward settlement. The host persists accepted state with rewards.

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

Provide session exclusion, profile save lifetime, ordered stores and bounded shutdown.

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
| [store-host](../src/core/persistence/store-host.luau) | `create`, `drain`, `memory`, `real` | `Outcome`, `DrainOutcome`, `Operation`, `Observation`, `Observer`, `BudgetKind`, `QueuedWrite`, `Circuit`, `RawStore`, `RealDependencies`, `MemoryStore`, `TestOptions`, `Store`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply clocks, retry/backoff/jitter, backend read/write/update, budgets, circuit policy, lease authority and schema/readback validation. The game owns partition keys.

`record_store.configure` takes a detached record codec, empty-record constructor, equality, identity/revision
projection and pure revision replacement. Its `read` distinguishes absence from failed reads; `update`
checks the exact captured record inside every atomic callback and verifies the committed readback.
Configure the revision ceiling. Record layouts, migrations, payload validation and partition namespaces
remain in the adopter. Codec functions must reject invalid records and never mutate input or perform effects.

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

## professions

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
Complete every step before claiming with a stable event ID and a monotonic clock.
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

### State shape

Skill `State` holds learned professions/recipes. Crafting `Plan` captures reagents/output. Fishing `Line`, session `Session` and gathering `State` carry timing and claim identity.

Types and configuration are exported from [src/core/professions/init.luau](../src/core/professions/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [crafting](../src/core/professions/crafting.luau) | `craft`, `create`, `plan` | `Plan`, `Outcome`, `Config` |
| [fishing](../src/core/professions/fishing.luau) | `cast`, `create`, `hook`, `idle`, `isJunk`, `observe`, `pick`, `reel` | `Phase`, `Line`, `Catch`, `Config` |
| [gathering](../src/core/professions/gathering.luau) | `computeYield`, `create`, `emptyState`, `projectNode`, `step` | `RealmId`, `SpaceKind`, `Phase`, `Node`, `State`, `CommandKind`, `Command`, `Result` |
| [harvest](../src/core/professions/harvest.luau) | `canAttempt`, `create`, `harvestNode`, `skinCorpse` | `Yield`, `Outcome`, `Config` |
| [session](../src/core/professions/session.luau) | `begin`, `check`, `create` | `Kind`, `Session`, `Sample` |
| [skills](../src/core/professions/skills.luau) | `canLearn`, `canLearnRecipe`, `copy`, `create`, `default`, `freezeState`, `knownRecipes`, `knows`, `learn`, `learnFromItem`, `learnRecipe`, `normalize`, `primaryCount`, `primarySlotsFree`, `profession`, `rollSkillUp`, `sameState`, `skillOf`, `skillUpChance`, `trainerRoster`, `unlearn` | `Kind`, `Profession`, `State`, `Color`, `Config` |
| [types](../src/core/professions/types.luau) |  | `Sustain`, `Reagent`, `QuestInput`, `Thresholds`, `Source`, `Descriptor`, `Recipe`, `Extra`, `NodeKind`, `SkinRow`, `FishRow` |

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

Failed crafting spends nothing. Interrupted sessions cannot complete. Node claims replay safely. Catalogs and game rewards remain caller-owned.

## progression

Compose levels, talents, recovery, bind and hearth, consumables, action bars, reputation, seasons and reward settlement.

### State shape

Each component has its own saved shape: talent ranks/loadouts, consumable channels/buffs, death records, actionbar slots, event ledgers, seasonal tracks and settlement receipts.

Types and configuration are exported from [src/core/progression/init.luau](../src/core/progression/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [actionbar](../src/core/progression/actionbar.luau) | `actionbar`, `apply`, `assign`, `clear`, `contextFor`, `copy`, `decodeWire`, `default`, `effective`, `encodeWire`, `itemAction`, `itemId`, `layerEntries`, `normalize`, `placed`, `project`, `resolvePress`, `slotFor`, `swap` | `State`, `Context`, `Layout`, `Intent`, `Config` |
| [consumables](../src/core/progression/consumables.luau) | `activeStats`, `advance`, `begin`, `copy`, `create`, `eligibility`, `interrupt`, `interruptActor`, `item`, `register`, `registerAll` | `Buff`, `Item`, `Channel`, `ActiveBuff`, `State`, `Actor`, `ActorView`, `Mob`, `Config` |
| [grants](../src/core/progression/grants.luau) | `compileProductionRegistry`, `forClass`, `gateFor`, `grantedIds`, `grants`, `indexOf`, `isGranted`, `problemsFor`, `problemsForClassSchema` | `Grant`, `GrantIndex`, `ProductionRegistry`, `ProductionRegistryResult`, `Config` |
| [hearth](../src/core/progression/hearth.luau) | `arrived`, `bind`, `destination`, `hearth`, `homeZone`, `normalize` | `Destination`, `Bind`, `State`, `BoundState`, `Config` |
| [hearth-host](../src/core/progression/hearth-host.luau) | `new`, `debounce`; hosts return `bind`, `hearth`, `resume`, `status`, `recover`, `forget` | `Point`, `Anchor`, `Observation`, `Status`, `Rules`, `Dependencies`, `Host` |
| [levels](../src/core/progression/levels.luau) | `awardXp`, `levelForXp`, `levels`, `resolveLevel`, `rewardProjection`, `snapshotFromValues`, `validateCurve`, `xpBracket`, `xpForLevel` | `CurveRow`, `Curve`, `Config`, `Progression`, `Snapshot`, `RewardProjection` |
| [recovery](../src/core/progression/recovery.luau) | `anchorPosition`, `anchoredLastPosition`, `decodeEcho`, `die`, `echoDistance`, `encodeEcho`, `lowHealth`, `recover`, `recovery`, `release` | `Point`, `Cost`, `Death`, `Position`, `AnchoredPosition`, `Config` |
| [reputation](../src/core/progression/reputation.luau) | `apply`, `create`, `emptyState`, `pointsFor`, `projectEvent`, `projectLadder`, `projectState`, `rankFor`, `standings` | `EventKind`, `Event`, `State`, `ApplyResult`, `Ladder`, `Standing`, `Config` |
| [season](../src/core/progression/season.luau) | `apply`, `claim`, `claimIn`, `definition`, `emptyState`, `projectState`, `projectTracks`, `projection`, `projectionIn`, `recordIn`, `season` | `Event`, `State`, `Result`, `PlaySource`, `Objective`, `Reward`, `AuthoredDefinition`, `Definition`, `ProjectionObjective`, `Projection`, `Config` |
| [settlement](../src/core/progression/settlement.luau) | `applyPersonalReward`, `emptyRewardHistory`, `settlement` | `RewardReceipt`, `RewardHistory`, `RewardRequest`, `RewardGrant`, `RewardApplied`, `RewardRejected`, `RewardResult`, `GrantResult`, `Config` |
| [standing-credit](../src/core/progression/standing-credit.luau) | `create` | `Outcome`, `Config` |
| [talent-ranks](../src/core/progression/talent-ranks.luau) | `FULL_RANK`, `INVALID_STATE`, `NO_POINTS`, `TIER_LOCKED`, `UNKNOWN_TALENT`, `addRank`, `availablePoints`, `bucketOf`, `rankRefusal`, `respecRole`, `spendByLine`, `spentPoints`, `stateProblem`, `specForRole` | `Loadout`, `Result`, `Node`, `Tier`, `Line`, `Spec`, `Bucket`, `RoleReason` |

`grants.trainedKit(roster, level)` returns eligible ability IDs ordered by unlock level and ID, plus a rank-one map. The supplied lesson roster keeps its original order.

`talent_ranks.specForRole(specs, role)` returns the unique borrowed full specification, preserving
the caller's enriched spec type and nested fields. It returns `nil, "unknown role"` when absent and
`nil, "ambiguous role"` when multiple specs match. `RoleReason` names those two refusals. Lookup
does not mutate the catalog; correcting a catalog permits a subsequent lookup. Rank and respec
operations use this same lookup. Run
`lute run tools/gate.luau --only specs --file src/core/progression/talent-ranks.verify.luau`.
| [talents](../src/core/progression/talents.luau) | `change`, `decodeIntent`, `default`, `fromLoadout`, `load`, `normalize`, `rules`, `toLoadout` | `State`, `Loadout`, `Intent`, `Result` |
| [tracking](../src/core/progression/tracking.luau) | `canTrack`, `tracking` | `Config` |
| [transactions](../src/core/progression/transactions.luau) | `commit`, `isRecorded`, `ledgerKey`, `recordedKeys`, `transactions` | `CollectionSet`, `Outcome`, `Result`, `Config` |
| [fingerprinted-transactions](../src/core/progression/fingerprinted-transactions.luau) | `create`, `createWithReceipts`, `commit`, `fingerprint` | `Bounds`, `Receipts`, `ReceiptCodec`, `ReceiptConfig`, `Result`, `Config` |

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

## quest

Index declarative objectives and coordinate saved journals, quest progress projections, runs and claims.

### State shape

`Objective`, `Binding` and `Event` describe matching; counters hold completions; run `RunState` holds members/phases/history; claims retain invitation and replacement identity.
Journal `Record` holds an exact version, zone/character identity, quest status/step/count maps and semantic
event receipt identities. Its parser copies admitted maps and applies configured bounds and vocabulary.

Types and configuration are exported from [src/core/quest/init.luau](../src/core/quest/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [claims](../src/core/quest/claims.luau) | `carrierFor`, `claimTransform`, `claims`, `closeTransform`, `createTransform`, `inviteReplacementTransform`, `isReservedServer`, `newRecord`, `readRecord`, `readReplacementIdentity`, `rejoinTarget`, `renewTransform`, `replaceRosterTransform`, `retryDelaysSec`, `runKey`, `serverKey`, `teleportData`, `userKey`, `validRecord`, `writeThroughTransform` | `Invitation`, `ReplacementIdentity`, `Member`, `Record`, `Target`, `Transform`, `Config` |
| [counter](../src/core/quest/counter.luau) | `count`, `counter`, `label`, `questIdFromMarkerName` | `Band`, `Counts`, `Config` |
| [index](../src/core/quest/index.luau) | `bindingsForEvent`, `byTarget`, `index`, `objectiveBindings` | `Config`, `TargetBinding` |
| [journal](../src/core/quest/journal.luau) | `journal` configures creation, decoding, bounded copying, saved-quest conversion and identity keys | `QuestProgress`, `Record`, `Config`, `API` |
| [lifecycle](../src/core/quest/lifecycle.luau) | `bindingForObjective`, `lifecycle`, `projectObjective`, `validateObjective` | `Objective`, `Binding`, `Event`, `Quest`, `Problem`, `Config` |
| [markers](../src/core/quest/markers.luau) | `colorForState`, `isActionable`, `markers`, `shownState`, `stateForEntry`, `stateForGiver` | `QuestStatus`, `MarkerState`, `QuestEntry`, `Config` |
| [objectives](../src/core/quest/objectives.luau) | `binding`, `bindings`, `bindingsFor`, `catalog`, `contract`, `eventOf`, `events`, `kinds`, `known`, `matches`, `targetsOf`, `validate` | `Targets`, `KindSpec`, `Objective`, `Quest`, `Event`, `Binding`, `Problem`, `EventContract`, `Aliases`, `Config`, `Catalog` |
| [progress](../src/core/quest/progress.luau) | `progress` configures admission, prerequisites, exclusive paths, objective lookup, ordered counts and replay status | `QuestProgress`, `Rule`, `Branch`, `Statuses`, `ObjectiveView`, `QuestView`, `ActorView`, `ContentView`, `Config`, `API` |
| [run](../src/core/quest/run.luau) | `run` | `Package`, `RunStatus`, `Member`, `RunState`, `StartEvent`, `CompletePhaseEvent`, `MemberEvent`, `WipeEvent`, `Event`, `Recovery`, `TransitionApplied`, `TransitionRejected`, `TransitionResult`, `Core`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply objective kinds/targets, quest definitions, level/marker policy, package/run admission and claim transforms. The game installs actor progress and persists rewards.
Journals additionally need the current saved version, bounds, status vocabulary, receipt status and literal
namespace plus semantic-event identity policy. The game owns the known quest catalog, leases, schema migration,
authoritative installation, storage keys and ordered persistence. Journal parsing does not write storage.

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
Semantic receipts have a separate validated shape. Resumed active steps require objective counts.
Quest admission requires known matching realms, current eligibility, satisfied prerequisites, a compatible
exclusive path and no existing progress. Ordered reconciliation advances only the completed prefix and
preserves replay identity. Conflicting or incomplete branch metadata fails closed.

## roblox-bank

Admit authenticated personal-bank transfers and commit them with a durable profile receipt.
Import [roblox/bank](../src/roblox/bank.luau), call `configure(config)`, then `create(dependencies)`,
or `hub(dependencies)` for a per-viewer banker panel over the same host.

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

### State shape

`Spring` holds position/velocity; `Obstruction` holds smoothing state.

Types and configuration are exported from [src/roblox/camera.luau](../src/roblox/camera.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [camera](../src/roblox/camera.luau) | `chooseFit`, `create`, `encounterYaws`, `fitDistance`, `fovTarget`, `isCameraStructure`, `newSpring`, `obstructedDistance`, `shoulderOffset`, `smoothObstruction`, `springStep`, `sprintWiden`, `yields`, `zoomLimits` | `Spring`, `Obstruction`, `Tuning`, `Subject` |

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

`authority({ repository, now, identity, approveName })` returns `submit` and `lookup`. `submit(userId, request)`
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

### State shape

The family keeps no state. Each admission reads the account (or uses one the caller already holds), the character
lease record under `leaseKey(characterId)` and the profile record under `profiles.key(characterId)`. An admitted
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
  `not_found` seeds a profile; any other read refusal never becomes a create. A create that answers
  `already_exists` rereads the winner and admits it.
- `binding({ loadAccount, store, leaseKey, profiles, liveHolder, clock })` runs the admitter over one atomic store
  (`kernel.store` port) and returns `admit`, `release`, `fence` (consume a departure fence once through the lease
  store's `arrive`) and `lease` (`acquire`, `renew`, `release`). A lapsed lease is kept while `liveHolder(profile,
  now)` names its holder's session as still live (or throws), and taken over once it does not. The holder's profile is read
  before the atomic lease update, never inside it. A create writes only into an empty key and answers
  `already_exists` when a concurrent writer won.
- `carrier(account, profile)` derives `{ userId, characterId }` from a settled account and a frozen stored profile
  that matches exactly one seed, refusing `account_invalid`, `account_unsettled`, `profile_invalid` or
  `selection_invalid`.

Keep store names, key scoping, profile schemas, migrations and content catalogs in the game.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/character-profile-admission.verify.luau
```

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

### State shape

The account owns the roster, profiles, receipts and the single live deletion transaction. Each user has one
tombstone ledger: an ordered, deduplicated array of at most `ledgerLimit` (default 24) tombstones, each the exact
roster card, creation profile and receipt of one owned character plus the deletion operation, fingerprint and fence.
A deleted character's lease record carries a retirement, so no session can lease it until it is restored.

### Operations and host requirements

`persistence({ store, leaseKeyFor, tombstoneKeyFor, clock })` binds the ledger and lease records to one atomic
`Store`. `retireCharacter` and `restoreCharacter` stamp or lift the lease retirement. `entombCharacter` records a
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
kernels, your profile admission, creation and deletion factories, and the roster kernel. It returns the lobby's
`accounts` and `admission` ports, the creation `submit`, and the deletion `recent`, `delete` and `restore`
operations, so your game writes only its wire format, catalogs, destinations, channels and telemetry. The assembly
is generic over the account extension, the creation selection and your profile shape.

### State shape

The assembly keeps no state of its own. Character leases live under `keys.lease(characterId)` and the tombstone
ledger under `keys.tombstone(userId)` in `store`; profiles are read and created through `records` (default
`store`) under `profiles.key(characterId)`. Identities it mints are `character:<guid>` with operation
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
- `accounts.load` runs the retirement loader when `retirement` is configured. `accounts.acknowledgeRetirement`
  clears the account's `retirementNotice` with one revision-checked compare and swap.
- `retiring(deps)` is the retirement loader on its own: before the roster is read it retires every character
  whose `retirement.retiredId(card)` names content you stopped offering, through a deletion sealed by
  `retirement.prefix`, and resumes a stranded retirement from its tombstone. A refused retirement keeps the
  roster readable with the deletion view settled and reports `retirement.refused`; each completed one reports
  `retirement.retired` once. It answers `retirement_incomplete` after `accountLimit + 1` passes.
- `deletion.recent` lists recently deleted characters with only `characterId`, `displayName`, `realmId`, `level`
  and `daysRemaining`; sealed retirements stay hidden.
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
committed character, keeps and takes over lapsed and arrived leases, refuses unreadable profiles, acknowledges a
retirement notice, retires and refuses retirements, deletes and restores, chooses destinations and names the
collaborator that could not be assembled.

### Invariants

- A lease held by a live session, or by an arrival not yet settled into the profile, is never taken over.
- An unreadable profile is never replaced by a seeded one.
- A retired character leaves the roster only through a sealed, tombstoned deletion.

## roblox-party-run

Run a party through a group instance: admission, phase progress, wipes, disconnects, departures, leader
succession, seat replacement, restore after a server move and retirement. Import
[roblox/party-run](../src/roblox/party-run.luau). `ledger(config)` keeps the accepted rosters and run states over
the [run](#quest) core; `journey(config)` coordinates the party around one ledger and tells the game whom to move,
where and why. Your game supplies the admission rules, the readiness and projection shapes, the reward settlement
and the native moves. The journey is generic over the member record, the seat row, the readiness, the projection,
the per-run extension, the acceptance and the accepted member.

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
  admission, replacement members, projection, publishing, recovery moves and the clock. Optional hooks:
  `replacementSafe` and `commitReplacement` gate and persist a seat replacement. `beforeComplete` holds a phase
  until your settlement is durable. `completed` runs once when the last phase completes and `pending` keeps a
  finished run from retiring while your settlement still owes something.
- `start` admits the party leader's party through `admit`, refuses when any member already runs
  (`run_already_active`, `party_member_run_active`) and publishes the refusal to the requester. `readiness`
  previews the same admission without starting.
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

### State shape

Pending uses retain receipt, character identity and interruption generation; `Status` reports progress/refusal.

Types and configuration are exported from [src/roblox/consumables.luau](../src/roblox/consumables.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [consumables](../src/roblox/consumables.luau) | `create`, `decodeUseRequest`, `enforce`, `forget`, `status`, `use` | `Actor`, `Snapshot`, `Status`, `CommitResult`, `Rules`, `Dependencies`, `Handle`, `UseRequest` |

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

### State shape

Per-character watches retain track stamps, waiter identity and release callbacks.

Types and configuration are exported from [src/roblox/contact-markers.luau](../src/roblox/contact-markers.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [contact-markers](../src/roblox/contact-markers.luau) | `confirmed`, `create`, `onContact`, `retrigger`, `watch` | `Host` |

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

### State shape

`State` tracks conversation identity/ownership and framing; `Rect`/`View` describe measured safe space.

Types and configuration are exported from [src/roblox/conversation-camera.luau](../src/roblox/conversation-camera.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [conversation-camera](../src/roblox/conversation-camera.luau) | `cameraGesture`, `choose`, `create`, `new`, `space`, `step`, `views` | `Point`, `Rect`, `View`, `State`, `Tuning` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply spring operations, tuning, conversation/speaker identity, UI bounds and sightline results; apply native transforms.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/camera.verify.luau --name "waits for streaming, survives temporary obstruction and releases until the next conversation"
```

The [executable specification](../src/roblox/camera.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: waits for streaming, survives temporary obstruction and releases until the next conversation.

### Invariants

Temporary obstruction allows reacquisition. Manual override releases ownership until conversation identity changes.

## roblox-cue-mixer

Admit cue voices with retrigger, family caps and ducking.

### State shape

`Mixer` retains cue deadlines and active voices by family; `MixSpec`/`DuckSpec` carry policy.

Types and configuration are exported from [src/roblox/cue-mixer.luau](../src/roblox/cue-mixer.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [cue-mixer](../src/roblox/cue-mixer.luau) | `activeVoices`, `admit`, `duckGain`, `gate`, `new`, `setVoiceActive` | `MixSpec`, `DuckSpec`, `CueSource`, `Mixer` |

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

### State shape

`Queue<P,C>` retains latest pending body and per-owner generation.

Types and configuration are exported from [src/roblox/equipment-queue.luau](../src/roblox/equipment-queue.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [equipment-queue](../src/roblox/equipment-queue.luau) | `create`, `dispose`, `forget`, `generation`, `invalidate`, `request`, `running` | `Deps`, `Queue` |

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

## roblox-equipment-rig

Scope construction attempts, join meshes and settle equipment slots.

### State shape

`Ownership<O,C>` supplies lifetime/checkpoints; `MeshCache` and `BatchState` track bounded work and per-slot settlement.

Types and configuration are exported from [src/roblox/equipment-rig.luau](../src/roblox/equipment-rig.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [equipment-rig](../src/roblox/equipment-rig.luau) | `afterExternal`, `applyBatch`, `assertCurrent`, `attempt`, `disposeLoose`, `isInFlight`, `isRefused`, `lifetime`, `meshCache`, `refuse`, `refusedCount`, `reset`, `resolve`, `withOwner` | `Ownership`, `MeshCache`, `Failure`, `BatchState`, `BatchHost` |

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

### State shape

A `Pause` holds, per frozen track, its previous speed and release time, in freeze order, plus the frame disconnect. A flasher holds only its resolved style.

Types and configuration are exported from [src/roblox/hit-pause.luau](../src/roblox/hit-pause.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [hit-pause](../src/roblox/hit-pause.luau) | `classify`, `create`, `flasher`, `hit`, `release`, `held` | `HitClass`, `Durations`, `Host`, `Pause`, `Rgb`, `FlashStyle`, `FlashHost` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

`Host` supplies `clock`, a frame-step `connect` that returns its disconnect, `tracks` (the playing tracks of a body), `speed`, `adjust` and `playing`. `FlashHost` supplies `present`, `mount` (target, colour and starting fill; returns a handle or nil and its dispose), `fade` and `schedule`. A Roblox client binds them thinly; this engine fragment is not run by the snippet check:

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

### State shape

`Action<C>` rows describe identity, context, keys, chord and touch affordance; the returned binding table indexes them.

Types and configuration are exported from [src/roblox/input-bindings.luau](../src/roblox/input-bindings.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [input-bindings](../src/roblox/input-bindings.luau) | `create`, `forContext`, `gamepad`, `gamepadLabel`, `get`, `keyboardLabel`, `keyboardNames`, `matches`, `matchesCode`, `matchesInput`, `primaryKeyboard` | `Action` |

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

### State shape

`Template`, `Surfaces` and frozen `Mounted` readback describe context ownership.

Types and configuration are exported from [src/roblox/input-contexts.luau](../src/roblox/input-contexts.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [input-contexts](../src/roblox/input-contexts.luau) | `action`, `context`, `create`, `mount` | `Template`, `Surfaces`, `Mounted` |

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

### State shape

`Profile` lists actions and affordances; `Session` owns admitted bindings until stop.

Types and configuration are exported from [src/roblox/input-profile.luau](../src/roblox/input-profile.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [input-profile](../src/roblox/input-profile.luau) | `coverage`, `create`, `parity`, `profile`, `reach`, `start` | `Device`, `TouchAffordance`, `Action`, `Profile`, `Session` |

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
malformed rewards and receipt replay. See the [API reference](api.md) for exact generic contracts.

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
session. Supply a monotonic clock and store read/atomic-update operations. These may yield; the stored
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
Use comparable persisted timestamps. Keep native player decoding, names, schemas and storage scope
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

## roblox-market-profile-wallet

Project a market wallet from an authoritative profile and apply paired writes as deltas.
Import [roblox/market-profile-wallet](../src/roblox/market-profile-wallet.luau), call
`configure(config)`, then `create(dependencies)`.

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
optional per-item room, comparable clock and unique operation identities. A definitive refusal may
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
subject realm lookup, trading permission, comparable clock and operation identities. Wallets must expose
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

### State shape

`Host` carries publication/subscription/decode capabilities; bind returns scoped lifetime operations.

Types and configuration are exported from [src/roblox/messaging.luau](../src/roblox/messaging.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [messaging](../src/roblox/messaging.luau) | `bind`, `native`, `publish`, `subscribe` | `Host` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject publish, subscribe, notice decode and error reporting; own the returned disconnect.

`native(resolve)` provides the publish and subscribe operations for `bind`. It resolves MessagingService on each operation, passes through the original message and returns a disconnect function that runs at most once. Direct users receive host errors. The bound transport reports them through the configured warning handler.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/roblox/messaging.verify.luau --name "fanout decodes notices, isolates unavailable service and disconnects"
```

The [executable specification](../src/roblox/messaging.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: fanout decodes notices, isolates unavailable service and disconnects.

### Invariants

Unavailable publication is observable. Malformed notices do not dispatch. Cleanup disconnects the subscription.

## roblox-movement-intake

Validate authoritative movement against body epochs, ordering and speed bounds.

### State shape

`State` retains epoch/sequence, baseline and motion budget; `Observation` and `Ack` carry host readback.

Types and configuration are exported from [src/roblox/movement-intake.luau](../src/roblox/movement-intake.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [movement-intake](../src/roblox/movement-intake.luau) | `start` | `Point`, `State`, `Observation`, `Normalized`, `Ack`, `Dependencies`, `StopResult`, `Started`, `Refused` |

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

Displacement/sustained-speed violations revoke authority. A stale body or epoch cannot move a replacement. Refusals restore the authoritative baseline.

## roblox-movement-sender

Send client movement through an epoch handshake and acknowledgment ledger.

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

### State shape

`Point`/`Planar` describe geometry; `Projection` and `Changes` compare cached and observed transforms.

Types and configuration are exported from [src/roblox/npc-motion.luau](../src/roblox/npc-motion.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [npc-motion](../src/roblox/npc-motion.luau) | `anchoredSurfaceY`, `distance`, `groundedPivotY`, `insideLeash`, `moveToward`, `movement`, `plan`, `projection` | `Planar`, `Point`, `Observed`, `Projection`, `Changes` |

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

### State shape

`PartyOutcome` and `MountResult` distinguish accepted/readback/refused results over configured membership state.

Types and configuration are exported from [src/roblox/party.luau](../src/roblox/party.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [party](../src/roblox/party.luau) | `mount`, `party` | `StoreOutcome`, `Store`, `Dependencies`, `PartyOutcome`, `Service`, `MountResult`, `Config` |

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

### State shape

`ProfilePort`, `World` and typed payloads describe observed inputs and durable effects.

Types and configuration are exported from [src/roblox/professions.luau](../src/roblox/professions.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [professions](../src/roblox/professions.luau) | `decodeIntent`, `forget`, `handle`, `harvestedSlots`, `interrupt`, `new`, `step` | `Fields`, `CommitResult`, `ProfilePort`, `SkinTarget`, `World`, `WorkKind`, `GatherPayload`, `SkinPayload`, `CraftPayload`, `WorkPayload`, `WorkMetadata`, `GatherEntry`, `SkinEntry`, `CraftEntry`, `WorkEntry`, `RecipeView`, `RecipeItemView`, `ProfessionView`, `ProfessionLesson`, `RecipeLesson`, `SupplyView`, `TrainerBook`, `Book`, `ResultExtras`, `ResultMessage`, `Message`, `Handle`, `CorePort`, `Policy`, `Deps`, `IntentPayload` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject skill/craft/gather rules, profile read/commit, world target/session observations, clock, random samples and dispatch.

### Runnable example

From the repository root after [tool setup](validation.md#tools):

```sh
lute run tools/gate.luau --file src/core/professions/professions.verify.luau --name "admits configured skills and releases recipes without changing the prior snapshot"
```

The [executable specification](../src/core/professions/professions.verify.luau) supplies complete configured inputs, fake host
operations where needed and expected results. The gate runs it through Verify; a module load alone is not a test.

This example exercises: admits configured skills and releases recipes without changing the prior snapshot.

### Invariants

Durable consumption precedes success. Interrupted sessions cannot grant. Replayed node claims do not pay twice.

## roblox-profile-sessions

Own lease admission, coalesced saves, renewal and bounded close.

### State shape

`Owner` binds profile/session identity; outcomes report save/renew/close state.

Types and configuration are exported from [src/roblox/profile-sessions.luau](../src/roblox/profile-sessions.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [profile-sessions](../src/roblox/profile-sessions.luau) | `admit`, `dispose`, `drain`, `isAdmitted`, `new`, `ownedTaskCount`, `requestSave`, `save`, `unload` | `Owner`, `Outcome`, `Dependencies` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject lease operations, profile reads, persistence, scheduling, dirty observation and shutdown budget.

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
live and durable expected fields. `committed` requires successful save and verification under the same
session. On failure it restores the prior live profile only while the full live profile still equals
the candidate. `rolled_back` additionally requires readback equal to the complete prior profile;
`ambiguous` reports uncertain durability or superseded live state, even when live restoration succeeds.
`rejected` means no candidate was installed. `restoration` explicitly reports `not_applied`, `restored`,
`superseded` or `failed`; inspect `reason` and `saveReason`. Reconcile ambiguous storage before retrying;
this coordinator never rewrites storage to erase an uncertain transaction. Confirmed rollback permits
a corrected retry. Host exceptions return explicit uncertainty and release exclusion.
Cancelled, unadmitted or lock-lost saves supersede conditional restoration even while logical
session custody remains. Their outcome stays `ambiguous`; another writer can still hold the
candidate after an immediate read sees the baseline. Thrown saves and `save_failed` replies also
remain uncertain rather than confirming rollback from that read alone. Reconciliation covers
scheduled saves as well as the next explicit mutation.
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

## roblox-profile-transfer

Read and settle profiles under exact session identity and per-key exclusion.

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

### State shape

Each attached character holds its session/acquisition identity, current lease/session state, opaque
snapshot, committed/pending journal, dirty storage map, retry count, scheduling flags and phase.
Phases are active, stopping, release or fenced. Durable records remain owned by the supplied store ports.

### Operations and required host operations

`attach` acquires and hydrates before accepting writes. `markDirty` validates a journal or current draft;
`markDirtyBatch` prepares every subject before installing any dirty record. `flush` serializes a save,
retains work accepted during the operation and handles renewal/readback uncertainty. `overwriteRecord`
requires a validated full journal. `stopWrites`, `detach` and `drain` stop admission, flush and release.
`isAttached`, `canWrite` and `phase` expose bounded lifecycle observations.

Supply journal and lease rules, lease renewal/release operations, session acquire/save ports, snapshot
projection, clock, store/key functions and owned scheduling. Configure failure limits, lease duration,
renewal/retry cadence, default coalescing delay and fence-loss reasons.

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
renewal and divergent reacquisition.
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
- Batch preparation cannot partially install dirty records.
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
next invocation. One invocation per sender/channel runs at once, including across yielding handlers.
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

## roblox-remote-events

Share one dispatcher per channel and release native handlers safely.

### State shape

A transport retains disconnects by channel and release state per registration.

Types and configuration are exported from [src/roblox/remote-events.luau](../src/roblox/remote-events.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [remote-events](../src/roblox/remote-events.luau) | `serve`, `transport` | `Host` |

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

### State shape

`ScreenRect`, `ScreenPlate` and `ScreenPlacement` hold bounds, priority and admission/collapse results.

Types and configuration are exported from [src/roblox/screen-labels.luau](../src/roblox/screen-labels.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [screen-labels](../src/roblox/screen-labels.luau) | `contains`, `create`, `horizontalAvoidance`, `placementForScreen`, `rect`, `rectsOverlap` | `ScreenRect`, `ScreenPlate`, `ScreenPlacement` |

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

### State shape

Durable fellowship and membership shapes come from `core/social/fellowship` and `roblox/social-records`.
The coordinator retains pending invitation routes and reconciled-user observations. Public view types
describe guild members, steward audit, pending invitations and home/creed projections. `BankMembership`
projects the member identities and role needed by a bank binding.

### Operations and host requirements

Operations cover direct founding, inviting/answering, member intents, bank membership, projections,
audiences, notices, steward observations, membership settlement and per-user cleanup.
Supply records, grouping-domain lookup, current clock, optional home catalog and fresh privacy relations.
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

### State shape

Durable formation state tracks founders, invitations, consent, expiry, fee phase and resulting guild.
A proposer pointer connects an interrupted charter with its fee. Public view types describe incoming
invitations, founders, progress and completion availability. The game retains the actual fee ledger,
currency representation, name/home catalog and persisted namespaces.

### Operations and host requirements

`start`, `invite`, `answer`, `complete`, `projection` and `settle` coordinate the lifecycle.
Supply social records, shared membership custody, grouping-domain/name lookup, fresh privacy relations,
event ids, clock, home catalog and notifications. The fee port supplies idempotent hold/commit/refund
operations returning explicit committed/replayed/rejected/uncertain outcomes. The configured founder
count and fee must match the formation rules behind the record port. Bind durable profile effects and
exact session/character authority in the game; callbacks must reconcile receipts after uncertainty.

### Runnable example

```sh
lute run tools/gate.luau --file src/roblox/social-fellowship.verify.luau --name "formation host"
```

The [executable fixture](../src/roblox/social-fellowship.verify.luau) uses a two-founder charter
and a seven-unit fee. It verifies completion, membership confirmation, repeated settlement and recovery
across uncertain holds, fee commits, refunds and an unreadable charter-write response.

### Invariants

An orphaned fee hold is refunded and its proposer pointer is durably cleared before an immediate
retry can create a fresh charter. Uncertain refunds or pointer-clear failures keep admission closed.

- A durable proposer pointer precedes the fee hold and charter write.
- Uncertain holds and refunds retain their proposer pointer for reconciliation.
- Privacy admission and current membership precede founder consent.
- All required membership claims precede charter completion.
- Completed guild records and membership confirmation remain recoverable across fee-commit failure.
- Proposer pointers clear only after the relevant fee outcome is confirmed.

## roblox-social-host

Coordinate actor exclusion, social caches and membership settlement.

### State shape

`Membership`, `Response` and `Host` bind observed record and per-actor ownership.

Types and configuration are exported from [src/roblox/social-host.luau](../src/roblox/social-host.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [social-host](../src/roblox/social-host.luau) | `fellowships` | `Membership`, `Response`, `Host` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject durable records/membership readback, claim/commit operations, clock, identity and actor exclusion.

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

### State shape

Durable inbox records own note identities, authors, phrase identities, read status and receipt history.
The coordinator caches inboxes and the last send attempt time per subject. Catalog text remains external.

### Operations and required host operations

`recipients` deduplicates group and candidate views. `send` validates the preset, throttle, recipient,
sender name, contact policy and platform filter before delivery. `refresh`, `noticed`, `markRead`,
`projection` and `forget` manage readback, privacy, expiry and session lifetime.
Supply durable inbox operations, clock, names and recipients plus current catalog, contact, filter,
read-privacy and notification ports. A missing filter fails closed. The game owns phrase content,
permissions, storage namespace, native filtering and notifications.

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

## roblox-social-panel

Turn the social families' client projections into one pure list of panel rows with ready-built server intents.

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
Use clocks and TTLs consistent with the supplied party rules. Readbacks must reflect actual durable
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

### State shape

Typed store outcomes feed fellowship/formation/warband ports, settled ledgers, keyed records and bounded indexes.

Types and configuration are exported from [src/roblox/social-records.luau](../src/roblox/social-records.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [social-records](../src/roblox/social-records.luau) | `add`, `apply`, `create`, `deliver`, `getOutcome`, `inbox`, `index`, `keyed`, `ledger`, `list`, `markRead`, `read`, `remove`, `updateOutcome` | `Outcome`, `Store`, `FellowshipPort`, `FormationPort`, `WarbandPort`, `Dependencies`, `Refusal`, `RecordResult`, `Result`, `FormationResult`, `Status`, `ProposerResult`, `Membership`, `MembershipResult`, `WarbandMembership`, `WarbandMembershipResult`, `LedgerOutcome`, `Settled`, `LedgerCore`, `LedgerDependencies`, `Ledger`, `InboxCore`, `InboxDependencies`, `InboxResult`, `Inbox`, `KeyedOutcome`, `KeyedDependencies`, `Keyed`, `IndexDependencies`, `IndexListing`, `Index`, `Service` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Inject compare-and-swap/update/read operations, record projectors, clocks, keys and bounds.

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

### State shape

Durable records own warband units, command, invitations, revisions and per-party membership claims.
The coordinator caches observed records and invitations plus short-lived requests for rally invitations.
Each party retains its own membership, leadership and loot state.

### Operations and host requirements

`act` handles founding, invitations, acceptance, departure, removal, command transfer, orders,
markers and rally requests. `project` reads a subject's current view; `refresh` reconciles cached bands.
Supply durable record operations, party membership/read ports, clock, names, contact permission and
objective validation. Reads and mutation replies must describe committed state; unavailable records
refuse admission. The game owns objective catalogs, location policy, storage namespaces and native notices.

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

### State shape

The coordinator holds symmetric per-subject channel views and a per-pair pending flag. It stores no
message text. Native channels, filtering and communication permissions belong to the host platform.

### Operations and required host operations

`open` admits distinct subjects in the same realm, serializes concurrent opens for the pair and
revalidates both realm identities after the host returns. `projection` provides sorted recipient
views. `close` removes both cached sides and closes native channels, returning affected subjects.
The host must enforce current platform direct-chat permission, create/mark/seat channels, return
refusals and dispose channels when requested. The game owns namespace, display policy and native lifetime.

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

## roblox-target-selection

Cycle ordered candidates, select pointer hits and release distant targets.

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
| [target-selection](../src/roblox/target-selection.luau) | `create`, `nextInCycle`, `observe`, `pickNearestToTap`, `pickNext`, `release`, `reset`, `tapSelection` | `Candidate`, `Cycle`, `Pick`, `Release` |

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

### State shape

`Stick = { anchor, knob, vector }`; each `Vec2` is `{ x, y }`.

Types and configuration are exported from [src/roblox/thumbstick.luau](../src/roblox/thumbstick.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [thumbstick](../src/roblox/thumbstick.luau) | `anchorAt`, `create`, `drag`, `knobFor`, `release`, `vectorFor` | `Vec2`, `Stick` |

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
Use a clock whose timestamps remain comparable after restart; receipt codecs must admit its range.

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

## route-admission

Validate route policy, decide outgoing handoffs and admit destination arrivals using pure rules.
Import [identity/routing](../src/core/identity/routing.luau) or `Identity.routing`, then call `create`.
The game supplies realm labels, identifier validators, text limits and fallback refusal policy.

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

### Required host operations

None are called by the rules. The host owns current time, held lease/session authority, selection,
destination resolution and actual teleport/recovery. A resolver result must come from the game's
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

### State shape

Each component exports its own `State`: membership/invites/transfers, formation consent/fee holds, bank receipts, ally history, note delivery and witnessed vows.

Types and configuration are exported from [src/core/social/init.luau](../src/core/social/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [allies](../src/core/social/allies.luau) | `allies`, `emptyState`, `projectPrivate`, `projectState`, `transition` | `QualificationKind`, `Entry`, `State`, `Policy`, `Result`, `QualifyEvent`, `ReconcileEvent`, `Event`, `Authority`, `Config` |
| [chronicle](../src/core/social/chronicle.luau) | `chronicle`, `emptyState`, `projectChronicle`, `projectState`, `transition` | `ActiveStatus`, `TerminalStatus`, `Definition`, `ActiveVow`, `Deed`, `State`, `Applied`, `Rejected`, `Result`, `AccessPolicy`, `ContributionAuthority`, `Event`, `Config` |
| [fellowship](../src/core/social/fellowship.luau) | `create`, `createFromFormation`, `fellowship`, `projectState`, `transition`, `validCreed` | `Member`, `Invite`, `Creed`, `CreedDraft`, `FormationRequest`, `Event`, `EventDraft`, `Audit`, `State`, `FoundRequest`, `Result`, `Config` |
| [formation](../src/core/social/formation.luau) | `formation`, `projectState`, `start`, `transition` | `Founder`, `State`, `EventDraft`, `Event`, `StartRequest`, `Result`, `Config` |
| [group](../src/core/social/group.luau) | `admit`, `emptyState`, `group`, `projectRelations`, `projectState`, `transition`, `visibleRoster` | `Relations`, `Admission`, `Ticket`, `State`, `Result`, `Decision`, `Request`, `Authority`, `MemberEvent`, `ReconcileEvent`, `Event`, `Config` |
| [guildbank](../src/core/social/guildbank.luau) | `apply`, `emptyState`, `guildbank`, `knowsOperation`, `projectState`, `receiptsFor` | `Receipt`, `Operation`, `Entry`, `Withdrawal`, `Command`, `State`, `Result`, `Config` |
| [guildhome](../src/core/social/guildhome.luau) | `guildhome`, `slotFor`, `slots` | `Slot`, `Config` |
| [guildledger](../src/core/social/guildledger.luau) | `acked`, `beginDeposit`, `canWithdraw`, `claim`, `claimed`, `emptyLedger`, `guildledger`, `projectLedger`, `refund`, `settle` | `Pending`, `Ledger`, `Limits`, `Receipt`, `ProfileInput`, `Config` |
| [membership](../src/core/social/membership.luau) | `accept`, `acceptLeaderTransfer`, `decline`, `disband`, `invite`, `kick`, `leave`, `markAbsent`, `markPresent`, `membership`, `open`, `projectState`, `setLootMode`, `sweep`, `transferLeader` | `LootMode`, `Member`, `Invite`, `LeaderTransfer`, `State`, `Result`, `Config`, `Core` |
| [notes](../src/core/social/notes.luau) | `deliver`, `emptyState`, `live`, `markRead`, `notes`, `phrases`, `projectState` | `Note`, `State`, `Result`, `Phrase`, `Catalog`, `Delivery`, `Config` |
| [profile](../src/core/social/profile.luau) | `default`, `profile`, `project` | `FellowshipIdentity`, `State`, `Config` |
| [rally](../src/core/social/rally.luau) | `project`, `rally` | `Row`, `Config` |
| [roster](../src/core/social/roster.luau) | `roster` configures snapshot reduction. `sharing` configures presence admission, eligibility, XP and contribution splits. | `Member`, `Party`, `Actor`, `Runtime`, `Result`, `Config`, `RewardParty`, `Point`, `Presence`, `XpEvent`, `ContributionEvent`, `Share`, `Contribution`, `SharingConfig`, `Sharing` |
| [warband](../src/core/social/warband.luau) | `found`, `project`, `read`, `transition`, `warband` | `Party`, `Unit`, `Invite`, `Transfer`, `Order`, `State`, `Event`, `Parties`, `Result`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply realm/capacity/privacy/rank/admission policy, bounds, clocks and pure projectors. Use injected durable records and host settlement for multi-record effects.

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
| [contribution](../src/core/threat/contribution.luau) | `asParticipant`, `create`, `eligible`, `eligibleAtEnd`, `finish`, `observe`, `record` | `Point`, `DungeonAdmission`, `Relation`, `Observation`, `Credit`, `ActorContribution`, `EndActor`, `Encounter`, `Participant`, `Config` |
| [table](../src/core/threat/table.luau) | `add`, `empty`, `prune`, `remove`, `rules`, `targetFor`, `taunt` | `Config`, `State`, `Candidate`, `Pruned` |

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

### State shape

`State` holds offers, revision, locks, confirmations and settlement phase. Receipt records/wire maps/pointers retain exact grant identity.

Types and configuration are exported from [src/core/trade/init.luau](../src/core/trade/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [exchange](../src/core/trade/exchange.luau) | `empty`, `exchange`, `offer`, `settled`, `step` | `Stack`, `Offer`, `Phase`, `State`, `Config` |
| [receipt](../src/core/trade/receipt.luau) | `pointers`, `project`, `receipts`, `wire` | `Record`, `Projected`, `Wire`, `Pointer`, `Config` |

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

## vendors

Buy and sell against configured vendors, finite stock and owner-scoped buyback.

### State shape

`State` contains stock and buyback receipts; `Account` contains inventory/coin; operations return next vendor state, account and decision.

Types and configuration are exported from [src/core/vendors/init.luau](../src/core/vendors/init.luau).

### Operations

| Component | Operations | Exported types |
| --- | --- | --- |
| [exchange](../src/core/vendors/exchange.luau) | `buy`, `buyBack`, `buyStock`, `empty`, `sell`, `sellBack`, `validateVendor`, `vendor` | `Inventory`, `Account`, `Ware`, `Vendor`, `Decision`, `Receipt`, `State`, `Config` |

Exact signatures and returned operations are in the [signature appendix](api-signatures.md#signature-appendix).

### Required host operations

Supply item admission, prices, inventory arithmetic, capacity, bounds, vendor catalog and time. Persist state and account together; choose owner/vendor buyback keys.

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

The area table links each configured rule family and native adapter. Read only the area that the task needs.

| Area | Reference |
| --- | --- |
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
| effects | [Contract](#effects) |
| events | [Contract](#events) |
| identity | [Contract](#identity) |
| inventory | [Contract](#inventory) |
| loot | [Contract](#loot) |
| mail | [Contract](#mail) |
| map | [Contract](#map) |
| market | [Contract](#market) |
| net | [Contract](#net) |
| orders | [Contract](#orders) |
| persistence | [Contract](#persistence) |
| professions | [Contract](#professions) |
| progression | [Contract](#progression) |
| quest | [Contract](#quest) |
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
| roblox-profile-sessions | [Contract](#roblox-profile-sessions) |
| roblox-profile-transfer | [Contract](#roblox-profile-transfer) |
| roblox-quest-durability | [Contract](#roblox-quest-durability) |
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
| route-admission | [Contract](#route-admission) |
| social | [Contract](#social) |
| stats | [Contract](#stats) |
| threat | [Contract](#threat) |
| trade | [Contract](#trade) |
| vendors | [Contract](#vendors) |
