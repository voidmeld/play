# Progression

[API reference](../api.md) · [Signatures](../api-signatures.md)

## progression

Compose levels, talents, recovery, bind and hearth, consumables, action bars, reputation, seasons and reward settlement.

[progression.luau](../../examples/snippets/progression.luau) begins with its require:
```luau
local Progression = require("@play/src/core/progression")
```

Validate the authored level curve and commit an experience reward once per transaction id over your profile's receipts, as in [progression.luau](../../examples/snippets/progression.luau):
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

**State shape.** Each component has its own saved shape: talent ranks/loadouts, consumable channels/buffs, death
records, actionbar slots, event ledgers, seasonal tracks and settlement receipts.

**Operations.** Signatures: [actionbar](../api-signatures.md#coreprogressionactionbar),
[consumables](../api-signatures.md#coreprogressionconsumables), [grants](../api-signatures.md#coreprogressiongrants),
[hearth](../api-signatures.md#coreprogressionhearth), [hearth-host](../api-signatures.md#coreprogressionhearth-host),
[levels](../api-signatures.md#coreprogressionlevels), [recovery](../api-signatures.md#coreprogressionrecovery),
[reputation](../api-signatures.md#coreprogressionreputation), [season](../api-signatures.md#coreprogressionseason),
[settlement](../api-signatures.md#coreprogressionsettlement),
[talent-ranks](../api-signatures.md#coreprogressiontalent-ranks), [talents](../api-signatures.md#coreprogressiontalents),
[tracking](../api-signatures.md#coreprogressiontracking), [transactions](../api-signatures.md#coreprogressiontransactions),
[fingerprinted-transactions](../api-signatures.md#coreprogressionfingerprinted-transactions).
- [standing-credit](../api-signatures.md#coreprogressionstanding-credit): `create`; `create(config)` returns `accrue`, `flush`, `pending`, `recoverNext`, `retire`, `seed`, `settle`, `total`, `writeReady`.

`grants.trainedKit(roster, level)` returns eligible ability IDs ordered by unlock level and ID, plus a rank-one map. The
supplied lesson roster keeps its original order.

`talent_ranks.specForRole(specs, role)` returns the unique borrowed full specification, preserving the caller's enriched
spec type and nested fields. It returns `nil, "unknown role"` when absent and `nil, "ambiguous role"` when multiple
specs match. `RoleReason` names those two refusals. Lookup does not mutate the catalog; correcting a catalog permits a
subsequent lookup. Rank and respec operations use this same lookup. Run
`lute run tools/gate.luau --only specs --file src/core/progression/talent-ranks.verify.luau`.

`fingerprinted_transactions.create` supplies bounded payload receipts alongside the existing boolean `transactions` API.
`fingerprint` produces an exact canonical encoding, with typed keys, sorted table keys and explicit depth, total-entry
and byte limits. It refuses cycles, metatables, non-finite numbers and non-data values. The encoding is the fingerprint;
it has no hash collision risk. `commit` copies the profile before the effect, stores the fingerprint on success, replays
identical payloads without calling the effect and refuses changed payloads with `transaction_conflict`. Effect refusal
leaves the original available for retry. Full receipt sets refuse new IDs without eviction; the consumer owns receipt
retirement and its replay horizon. Supply owned profile copies and install the returned profile atomically. Persist
receipts with the affected fields. `Config.fingerprint(payload)` optionally supplies a validated canonical encoding and
refusal reason. Nonempty encodings are stored verbatim; nil, empty encodings and encoder exceptions refuse the payload.
Without it, `bounds` is required and the existing tagged canonical encoder is used unchanged. Omit `maxTransactionId` or
`maxRecords` to disable that ceiling; IDs must still be nonempty. Existing configured ceilings retain their behavior.

`createWithReceipts(config, codec)` supports existing receipt shapes through `ReceiptConfig<T, R>` and
`ReceiptCodec<R>`. `codec.fingerprint(receipt)` reads its canonical string and `codec.create(stamp)` constructs a new
receipt. Existing receipts remain untouched. The original `create(config)` retains string receipts and accepts the same
optional encoder and ceilings. Receipt codecs own shape validation and must return detached new receipts.

Run `lute run tools/gate.luau --only specs --file src/core/progression/fingerprinted-transactions.verify.luau`.

**Required host operations.** Supply curves, class/resource/admission policy, catalogs, numeric/time bounds and pure
account/profile projectors. Standing-credit coordinates injected authority/readiness/write callbacks.

Use `hearth_host.new` to run bind and hearth for live players over the configured `hearth` rules. Supply the subject,
session context, saved record and body readers, `admit` for item or character refusals, `travel` and `withTravel` to
read and replace the saved travel value, and `update` and `save` for the durable write. Supply `observe` for the body's
position, life and combat state, and optional `restriction` for game refusals such as instance exits, optional
`departsFrom` for zones that may hearth across zones. Supply `anchor`, `place` and `depart` for arrival and cross-zone
travel, `clock`, optional `resumes` to accept a rejoined lease, and optional `notify` for player notices. The saved
travel value stores `hearthReadyAt`, so `clock` must be wall time comparable across servers and restarts; see
[shared time](../api.md#shared-time). Each request runs once per subject at a time; a failed save rolls the travel value back and
a thrown host operation reports `request_failed`. Call `resume` after a cross-zone arrival, `recover` when a departure
must be undone and `forget` when the subject leaves. See the
[hearth host specification](../../src/core/progression/hearth-host.verify.luau).

Use `settlement.rewardQueue` when several participants earn a reward from one event. Stage every eligible member before
draining. Call the supplied confirmation inside the accepted profile update, passing the lockout result. The queue
retries unconfirmed claims and saves them in claim-key order. For a released profile, supply its durable release
readback. `settled(eventId)` reports that every staged claim for the event has left the save queue. Delivery can still
be pending. The host enumerates persisted entitlements for current members and commits each grant idempotently. The
queue calls the reward notification only after that commit succeeds. It suppresses repeated failure notices for each
outstanding claim or delivery, and ignores overlapping drains. See the
[settlement specification](../../src/core/progression/settlement.verify.luau).

**Runnable example.** `lute run tools/gate.luau --file src/core/progression/actionbar.verify.luau --name "skips malformed and unearned loadout rows while retaining valid entries"`

**Invariants.** Refused transitions preserve caller state. Talent budgets and tier gates hold. Recovery deadlines do not
pay twice. Personal grants must agree with both settlement ledgers. The `levels` module table and every `levels(config)`
result are frozen; the configuration and its curve are not.
