# Kernel storage

[API reference](../api.md) · [Signatures](../api-signatures.md)

## kernel-store

`src/kernel/store` owns the atomic storage port, compare-and-swap transform and committed-[readback](../api.md#terms) check.
Exact types and operations are in the [signature appendix](../api-signatures.md#kernelstore). The primitive has no domain
state, key namespace, clock or host service. Records and character leases use the same port; their codecs and authority
rules remain in their systems. The shared [codec contract](kernel-records.md#kernel-codec) owns record decoders and domain
equality; record-store configuration supplies that pair as `codec`.

Readback is untrusted stored data. A successful read may carry nil for absence; failure is a refused Result. Decode the
payload before using it. An update transform may run repeatedly against different snapshots. It must be pure, return a
detached next value, or return nil to cancel. A port refuses a cancelled update with the reason `callback_cancelled`.
The store host answers it and the native binding passes it on. The record store and the character lease store read that
reason, so a hand-written port must use the same name. Only the final committed readback can authorize success; a value
calculated during an earlier callback is not a receipt.

`compareAndSwap` checks absence or the entire decoded expected record, then copies the desired record for the backend.
Revision equality alone does not prove that private payload fields still match. `committed` decodes and compares the
returned record against the desired value, refusing valid but divergent readback with `readback_conflict`. The record
store's `update` returns `readback_conflict` for that readback. It returns the same reason when the port cancels the
write with `callback_cancelled`, because the stored record no longer equals the snapshot. Read the record again before a
retry.

`confirm` reconciles a cancelled or uncertain update against a captured `codec.copyData` result. It reads through the
injected port and compares the entire stored value, including known absence. Invalid snapshots, unavailable reads and
divergent rows refuse. Social membership, record, ledger and inbox replays share it.

`transactor(writer, clock?)` returns a transaction function for read-modify-write records whose next value depends on
the stored one, such as leases, admission slots or checkpoints. Each call runs `change(current, now)` inside one atomic
update. The change returns the next value, or nil and a refusal reason to cancel; only the final attempt's refusal
counts, since the backend may rerun the callback against a newer snapshot. The optional clock is read on every attempt.
It must be finite and never move backwards across the transactor's calls. Otherwise the attempt cancels with
`clock_invalid`, so a write never carries an earlier time than one the same owner already committed. A clock whose
readings are stored and compared by other servers must be [shared time](../api.md#shared-time). A refusal wins over the backend's
reason; otherwise a backend refusal keeps its reason and a thrown or malformed reply refuses `store_failed`. Success
requires the committed readback to equal the final attempt's value as data, else `readback_mismatch`; the result carries
that readback. Like any uncertain write, a refusal after the backend may have committed must be reconciled by reading
durable state.

The [native binding](../../src/roblox/persistence/store.luau), described under
[roblox-persistence-store](roblox-storage.md#roblox-persistence-store), wraps the existing budgeted storage backend's uncached read and
atomic update operations. It exposes `read` and `update` through the kernel port, refuses malformed backend envelopes
and gives backend refusals a reason. A write-only backend may omit `getUncachedOutcome`; `read` then refuses
`read_unavailable`, which suits a transactor that only writes. An uncertain backend failure may follow a committed
write; a caller must reconcile durable state rather than infer that nothing happened.

The [fake host](../../tools/fixtures/persistence/store.luau) exposes the same port, with an injected clock, optional
initial records, fixture seeding, committed-write and update-attempt counts, and the backend's retry/fault seams. Its
`values` map is a test control for inspecting or poisoning durable bytes; authoritative consumers use the port, which
detaches readback from that map. Fixture controls are outside the authoritative port.

Run the executable example and invariants:
```sh
lute run tools/gate.luau --only specs --file src/kernel/store.verify.luau
```

The [specification](../../src/kernel/store.verify.luau) checks absent reads, full record comparison, final-callback
cancellation, failure after commit, exact readback, detached read values, and transactions with change refusals, clock
regression, backend reasons and divergent readback. It uses the real binding and fake backend, and does not claim native
cross-server or network proof.

[kernel-store.luau](../../examples/snippets/kernel-store.luau) begins with its requires:
```luau
local Codec = require("@play/src/kernel/codec")
local Result = require("@play/src/kernel/result")
local Store = require("@play/src/kernel/store")
local Value = require("@play/src/kernel/value")
```

Write through your atomic port with a compare-and-swap transform, accept only the committed readback, confirm an uncertain write and run a clocked transaction, as in [kernel-store.luau](../../examples/snippets/kernel-store.luau):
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

## kernel-lease

The lease kernel supplies pure acquisition, renewal and release rules. Its state contains a revision, optional session
and acquisition identities, and an expiry. An unowned state has no owner identities and zero expiry. It has no host
operations or persistence schema.

Configure revision, time and identity bounds and whether times must be whole numbers. Configuration is captured at
construction. Each operation returns the shared Result envelope. The [signature appendix](../api-signatures.md#kernellease)
owns exact declarations.

Acquisition replays an unexpired matching acquisition without advancing its revision. A different owner refuses while
its lease is fresh unless the caller has confirmed it dead. A confirmed live owner refuses takeover even after expiry.
Unknown liveness uses expiry. Successful acquisition, renewal and release advance the revision. Renewal and release
require both owner identities and the expected revision; renewal also requires an unexpired lease.

A state may also carry a `fence`, a fencing token that advances only when ownership changes hands. Configure
`fenced = true` to opt in; a record without a `fence` field then starts at zero. Without that option the kernel ignores
any `fence` field, so a domain record may keep its own field of that name. Acquisition by a new owner, including
takeover after expiry, advances it by one; a replay, renewal or release keeps it, so a released or expired owner's token
is never issued again. Stamp the fence on work an owner hands to other systems, such as reserved slots or queued writes,
and refuse work whose fence is older than the current one. Unlike the revision, the fence does not move on every
renewal, so stamped work stays valid for the whole ownership. Copy refuses a fence that is not a whole number in the
revision range and a held lease with fence zero; acquisition refuses `revision_max` when the fence would exceed the
revision limit. `withState` leaves the fence to the domain adapter, which stores it under its own field name.

The copy operation admits only the lease projection of a decoded domain record. Domain codecs own field sets and saved
formats. Account leases retain their version, false owner sentinels, Unix expiry name and acquisition fence; their
adapter maps those fields to the kernel state. Character leases retain their separate retirement and arrival receipts.
The kernel does not rewrite saved data or equate an acquisition fence with a write revision.

The caller supplies the clock value and any authoritative liveness observation. Other servers compare the stored expiry,
so `now` must be wall time comparable across servers and restarts. [Shared time](../api.md#shared-time) owns that rule. Never
infer death from an unavailable host operation. These rules decide a proposed transition; an atomic store must still
prove committed readback before an adapter grants authority.

Run the executable lifecycle and refusal examples:
```sh
lute run tools/gate.luau --only specs --file src/kernel/lease.verify.luau
```

The [specification](../../src/kernel/lease.verify.luau) proves idempotent acquisition, generation fencing, the opt-in
fencing token across replay, renewal, release and takeover, detached transitions, live and uncertain ownership, and
invalid state/time refusal. The identity account and character specifications prove their stored formats and host
readback contracts while consuming these same rules.

[kernel-lease.luau](../../examples/snippets/kernel-lease.luau) begins with its require:
```luau
local Lease = require("@play/src/kernel/lease")
```

Configure the lease rules with your bounds, then acquire, renew and take over an expired lease while the fence advances only on a change of owner, as in [kernel-lease.luau](../../examples/snippets/kernel-lease.luau):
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
