# Formations

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-social-formation

Coordinate a multi-founder charter and an idempotent profile fee across durable social records. Import
[roblox/social-formation](../../src/roblox/social-formation.luau), configure home/privacy policy, founder count, fee
display and fallback label, then `create` it with the shared social host and ports.

[roblox-social-formation.luau](../../examples/snippets/roblox-social-formation.luau) begins with its requires:
```luau
local Formations = require("@play/src/roblox/social-formation")
local Groups = require("@play/src/core/social/group")
local Homes = require("@play/src/core/social/guildhome")
local Social = require("../../tools/fixtures/social")
local SocialHost = require("@play/src/roblox/social-host")
```

Configure founders and the fee, bind the fellowship host and your fee port, then take a charter from start through consent to completion, as in [roblox-social-formation.luau](../../examples/snippets/roblox-social-formation.luau):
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

**State shape.** Durable formation state tracks founders, invitations, consent, expiry, fee phase and resulting guild. A
proposer pointer connects an interrupted charter with its fee. Public view types describe incoming invitations,
founders, progress and completion availability. The game retains the actual fee ledger, currency representation,
name/home catalog and persisted namespaces. A response is
`{ ok, state, replayed, reason, fellowshipId, founderUserId }`. `fellowshipId` is set only by a completed `complete`.
`founderUserId` is set only with the reason `founder_unavailable`.

**Operations and host requirements.** `start`, `invite`, `answer`, `complete`, `projection` and `settle` coordinate the
lifecycle. Supply social records, shared membership custody, grouping-domain/name lookup, fresh privacy relations, event
ids, clock, home catalog and notifications. The fee port supplies idempotent hold/commit/refund operations returning
explicit committed/replayed/rejected/uncertain outcomes. The configured founder count and fee must match the formation
rules behind the record port. Bind durable profile effects and exact session/character authority in the game; callbacks
must reconcile receipts after uncertainty. The charter stores `expiresAtSec` and every host compares it with the clock.
It must be wall time comparable across servers and restarts; see [shared time](../api.md#shared-time).

**Refusals.** A refusal is `{ ok = false, state = nil, replayed = false, reason }`. `start`, `invite`, `answer`,
`complete` and `settle` refuse with `formation_unavailable` when no record port or no fee port is bound. `projection`
returns `false` in that case. `start`, `invite`, `answer` and `complete` run one at a time for each actor on a host. A
call that arrives while the same actor's social operation is running refuses with `social_busy` and changes nothing.
`settle` and `projection` are not serialized and never return `social_busy`. Reasons from the fee port, the admission
policy, the formation rules and the record port pass through unchanged.

| Operation | Reasons the adapter itself returns |
| --- | --- |
| `start` | `social_busy`, `creation_denied`, `charter_requires_home_hub`, `formation_active`, `formation_settling`, `formation_unavailable`, the fee port's hold reason or `fee_unavailable` |
| `invite` | `social_busy`, `formation_unknown`, `realm_mismatch`, `name_unavailable`, `already_member`, the admission policy's reason, `formation_expired` |
| `answer` | `social_busy`, `invite_unknown`, `name_unavailable`, `already_member`, the admission policy's reason for a consent, `formation_expired` |
| `complete` | `social_busy`, `formation_unknown`, `founders_missing`, `founder_unavailable`, `formation_expired`, `formation_closed` |
| `settle` | the fee port's refund reason or `fee_unavailable`, the record port's reason |

**Expiry.** A charter expires at `expiresAtSec`. An `invite`, a consent or a `complete` that reaches the record at or
after that second refuses with `formation_expired`. The same call cancels the charter, refunds the fee and clears the
proposer pointer. It records no invitation and no founder seat, and `complete` releases the membership claims it made. A
decline or a withdrawal at expiry still returns `ok = true` with the cancelled charter. `invite` and `complete` refuse
for another reason first when one applies, such as `founders_missing`; the charter then waits for the next `settle`.
An invitation at expiry is refused and refunded in [roblox-social-formation.luau](../../examples/snippets/roblox-social-formation.luau):
```luau
balances[4] = 7
assert(formations.start(4, "group_b").ok and balances[4] == 0)
counters.clock += 600
local late = formations.invite(4, 5)
assert(not late.ok and late.reason == "formation_expired" and balances[4] == 7)
```

**Names.** `invite` refuses with `realm_mismatch` when the target is not placed in the charter's realm. It refuses with
`name_unavailable` when the target is in the realm but `memberNameFor` returns nil. A consent refuses with
`name_unavailable` when the answering user has no display name. It refuses with `already_member` only when that user
belongs to a fellowship.

**Consent.** After those two checks, a consent asks the admission policy again with fresh relations for the consenting
user and every founder. So a block, a moderation denial or a privacy opt-out made after the invitation refuses the
consent with the policy's reason, such as `blocked`. The consent asks only what can have changed for the pair. It does
not ask again for the proposer's realm or presence: the stored invitation already proves them. `relationsFor` may return
nil for a founder it cannot read, such as one who is offline. The policy then covers the founders it can read. It names
the proposer as the inviter, or the first founder it can read when it cannot read the proposer. The consenting user's
own relations are always asked and are checked against every founder, readable or not. `invite` runs the same check for
the invited user. The consent refuses with `moderation_denied` when moderation denies that user, and with `blocked`,
`moderation_denied` or `privacy_denied` when their own lists name a founder. When it can read no founder, only that
check runs. When `relationsFor` returns nil for the consenting user, the consent refuses with `relations_missing`,
whether or not a founder can be read. That user is online, so a nil is a failed lookup; the invitation stands and the
player can try again. A host that binds no `relationsFor` asks nothing at consent, as in earlier releases; it cannot
invite, because an invitation needs the proposer's relations. A refused consent records nothing: the invitation stays
listed and the fee stays held, as after `name_unavailable`. The user can consent again, or decline, which cancels the
charter and refunds the fee. A consent that the formation rules refuse anyway keeps their reason: `realm_mismatch` for a
user who moved realm and `already_consented` for a founder. A decline or a withdrawal asks no policy.

**Start.** `start` records the held fee on the new charter. When that write is refused, `start` cancels the charter,
refunds the fee, clears the pointer and returns the refusal. When the write landed and only its answer was lost, `start`
returns the forming charter.

**Answers.** A withdrawal reaches the user's own charter first. It looks for the charter they founded or joined on this
host, then the charter their durable proposer pointer names, then a charter that only invited them. A proposer can
therefore withdraw on a host that never saw the `start`. Declining one charter's invitation leaves the user's founder
seat in another charter. Withdrawing from one charter leaves a pending invitation from another. When a decline, a
withdrawal or `settle` finds the charter cancelled, it returns the charter after the refund is recorded, so
`state.feeState` is `refunded`. It stays `held` when the refund or its record did not complete; the proposer pointer
then remains for the next `settle`.

**Completion.** `complete` claims a pending membership for each founder before it completes the charter. When a claim
fails, it releases the claims it made in that call and refuses with `founder_unavailable`. The response names that
founder in `founderUserId`. The charter stays forming with the fee held, so the proposer can retry `complete` or
withdraw. When the completion event is refused, `complete` releases its claims and returns that refusal. When the write
fails and the charter cannot be read back, it keeps the claims and returns the failure; a retry finishes or releases
them. A completion that landed with a lost answer founds the fellowship as usual. A retried `complete` claims again for
a founder whose pending claim was released in between.

**Settlement.** `settle` commits the fee of a completed charter only after it has read the fellowship record or created
it. When it creates the record, it also confirms every founder's membership and calls the fellowship notification once.
When the record can be neither read nor created, `settle` returns that refusal and keeps the pointer and the hold.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-fellowship.verify.luau`

See also the [sibling specification](../../src/roblox/social-formation.verify.luau). Run it with
`lute run tools/gate.luau --file src/roblox/social-formation.verify.luau`.

**Invariants.** An orphaned fee hold is refunded and its proposer pointer is durably cleared before an immediate retry
can create a fresh charter. Uncertain refunds or pointer-clear failures keep admission closed.

- A durable proposer pointer precedes the fee hold and charter write.
- Uncertain holds and refunds retain their proposer pointer for reconciliation.
- An invitation and a consent each pass the current membership check and a fresh privacy admission before they are
  recorded.
- All required membership claims precede charter completion.
- Completed guild records and membership confirmation remain recoverable across fee-commit failure.
- Proposer pointers clear only after the relevant fee outcome is confirmed.
- An invitation, a consent or a completion at or after expiry cancels the charter and refunds the fee in the same call.
- A refused or expired completion leaves no membership claim that it made.
- A release never removes a membership the founder gained elsewhere.
- The fee of a completed charter is committed only once its fellowship record exists.
- `founder_unavailable` names the founder in `founderUserId`.
