# Profile transactions and transfers

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-profile-transaction

`src/roblox/profile-transaction` exports `new`, returning `commit(context, change)` and
`finalize(context, previous, expected)`, and types `Outcome`, `Restoration`, `Result`, `SessionPort<C>` and
`Dependencies<C, P>`. Bind the `save` and `isAdmitted` operations of `profile-sessions`, the existing live profile
authority and a fresh durable readback. This coordinator adds no store. Supply owned `copy`, complete-profile `equal`,
and `verify` for the action's exact expected fields, including revision and receipts where used.

`SessionPort<C>` has two read-only fields, `isAdmitted` and `save`. The frozen table that `Sessions.new` returns can be
passed as `sessions`. `Result` is `{ outcome, restoration, reason, saveReason }` and has no `ok` field.

`replace(context, expected, candidate)` must atomically compare the complete live state by value against `expected`,
check the current session, and install `candidate` only on equality. It must not yield. Callbacks receive borrowed
inputs; `change` receives an owned copy. Per-key exclusion covers yielding saves/readbacks. Change-time interleavings
refuse before installation.

`commit` applies the candidate, saves through the admitted session, reads storage and verifies both live and durable
expected fields. `committed` requires that verification under the same session, after a successful save or after a
refused save that was not overtaken. On failure it restores the prior live profile only while the full live profile
still equals the candidate. `rolled_back` additionally requires readback equal to the complete prior profile;
`ambiguous` reports uncertain durability or superseded live state, even when live restoration succeeds. `rejected` means
no candidate was installed. `restoration` explicitly reports `not_applied`, `restored`, `superseded` or `failed`;
inspect `reason` and `saveReason`. Reconcile ambiguous storage before retrying; this coordinator never rewrites storage
to erase an uncertain transaction. Confirmed rollback permits a corrected retry. Host exceptions return explicit
uncertainty and release exclusion. Cancelled, unadmitted or lock-lost saves supersede conditional restoration even while
logical session custody remains. Their outcome stays `ambiguous`; another writer can still hold the candidate after an
immediate read sees the baseline. Thrown saves and `save_failed` replies whose readback shows the baseline also remain
uncertain rather than confirming rollback from that read alone. Reconciliation covers scheduled saves as well as the
next explicit mutation. A save that is refused or throws, but whose readback matches the candidate while the session is
still admitted, is `committed`: the record proves it, and the old value is not restored. `saveReason` still carries the
save's refusal. A save that was overtaken (`operation_cancelled`, `not_admitted`, `lock_lost`) stays `ambiguous` even
when the record matches. `finalize` is unchanged: it restores before readback on a refused save. `finalize` accepts a
baseline captured before installation and the actual already-installed candidate. It snapshots both, verifies the
expected fields against live state before saving, saves without reinstalling, reads back on successful save, and
verifies both live and stored state. It shares the same per-key exclusion and conditional restoration checks as
`commit`. A pre-save verification failure refuses persistence and restores only if the complete installed candidate
still matches. Refused or throwing saves attempt restoration immediately without readback; their outcome is `ambiguous`
because a failed save may already have written. The original `commit` retains its installation and
readback-after-refusal ordering. Callers own fresh transition evaluation and must capture the previous profile before
installation, rather than reconstructing it from live state.

Run `lute run tools/gate.luau --only specs --file src/roblox/profile-transaction.verify.luau`.

[roblox-profile-transaction.luau](../../examples/snippets/roblox-profile-transaction.luau) begins with its requires:
```luau
local Sessions = require("@play/src/roblox/profile-sessions")
local Transaction = require("@play/src/roblox/profile-transaction")
```

Create the coordinator over your session port, live profile authority and durable readback, then commit one guarded change and read its outcome, as in [roblox-profile-transaction.luau](../../examples/snippets/roblox-profile-transaction.luau):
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

Read the profile for the caller's current session and exclude concurrent work on its key. Inside the strict settlement,
check the funds, save the candidate durably, and only then install it and answer `committed`. `save` stands for the
game's durable write, one that answers true only after a committed readback.

[roblox-profile-transfer.luau](../../examples/snippets/roblox-profile-transfer.luau) begins with its require:
```luau
local Transfer = require("@play/src/roblox/profile-transfer")
```

A refused save answers `not_durable` and leaves the live profile unchanged, as in [roblox-profile-transfer.luau](../../examples/snippets/roblox-profile-transfer.luau):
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

**State shape.** `Identity` includes all lease fields; `Outcome`/`Result` and `Reader` preserve observed authority.

**Operations.** Signatures: [profile-transfer](../api-signatures.md#robloxprofile-transfer).

**Required host operations.** Inject current identity/profile observations, settled writes and keyed exclusion.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/profile-transfer.verify.luau --name "matches a session only when every lease field agrees"`

**Invariants.** Every identity field must agree. A stale session cannot settle a newer profile. Conflicting per-key work
remains excluded. Strict settlement captures the expected identity and checks it before invoking the write and again
after completion. A known stale identity cannot run its mutating callback; alias mutation cannot rewrite the captured
fence. Failed identity observations return `not_durable` / `profile_unavailable`. A post-write refusal does not undo or
disprove a committed effect: retain receipts and reconcile it. Non-strict settlement retains its caller-owned session
policy and does not query identity observations.
