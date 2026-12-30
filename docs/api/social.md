# Social, chat and dialogue

[API reference](../api.md) · [Signatures](../api-signatures.md)

## social

Coordinate parties, fellowships, warbands, formation, shared banks, allies, notes and chronicles.

[social.luau](../../examples/snippets/social.luau) begins with its require:
```luau
local Social = require("@play/src/core/social")
```

Configure party membership, open a party, invite and admit a second account and refuse an invite past capacity, as in [social.luau](../../examples/snippets/social.luau):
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

**State shape.** Each component exports its own `State`: membership/invites/transfers, formation consent/fee holds, bank
receipts, ally history, note delivery and witnessed vows.

**Operations.** Signatures: [allies](../api-signatures.md#coresocialallies),
[chronicle](../api-signatures.md#coresocialchronicle), [fellowship](../api-signatures.md#coresocialfellowship),
[formation](../api-signatures.md#coresocialformation), [group](../api-signatures.md#coresocialgroup),
[guildbank](../api-signatures.md#coresocialguildbank), [guildhome](../api-signatures.md#coresocialguildhome),
[guildledger](../api-signatures.md#coresocialguildledger), [membership](../api-signatures.md#coresocialmembership),
[notes](../api-signatures.md#coresocialnotes), [profile](../api-signatures.md#coresocialprofile),
[rally](../api-signatures.md#coresocialrally), [warband](../api-signatures.md#coresocialwarband).
- [roster](../api-signatures.md#coresocialroster): `roster` configures snapshot reduction. `sharing` configures presence admission, eligibility, XP and contribution splits.

**Required host operations.** Supply realm/capacity/privacy/rank/admission policy, bounds, clocks and pure projectors.
Use injected durable records and host settlement for multi-record effects.
`group.subjectAllows(own, candidateUserId, memberUserIds)` judges an invited user by their own relations alone. It
refuses `relations_conflict` when the relations belong to another user, `blocked`, `moderation_denied` or
`privacy_denied` when they name a member, and `moderation_denied` when moderation denies the user. Social records store
invitation, charter and note deadlines. Their `now` must be wall time comparable across servers and restarts; see
[shared time](../api.md#shared-time).

**Runnable example.** `lute run tools/gate.luau --file src/core/social/allies.verify.luau --name "combines every denial category without mutating the stored allies"`

**Invariants.** Invites reserve capacity and name a recipient. A blocked member cannot be bypassed. Foreign ownership
and stale fences refuse; shared goods and receipts retain custody.

Membership owns invitation replay, grouped admission, ordered succession, leader-only authority, transfer consent and
expiry, connected-character tie breaking, absence deadlines and rejoin identity. Changing leadership preserves the
roster, reservations and loot state. Repeated absence and transfer requests do not extend their deadlines. Games supply
capacities, allowed realms, timing and reward policy.
Run these rules directly with neutral policy:
```sh
lute run tools/gate.luau --file src/core/social/membership.verify.luau
```

### Party reward sharing

Call `Social.roster.sharing(config)` with a party projector such as the configured membership's `projectState`, a 3D
radius, coordinate, text, time and quantity limits, a contribution kind decoder and a pure
`eventIdFor(eventId, accountId)`. The party projector supplies an ordered roster with unique account IDs, absence times,
realm and disband time. Supply authoritative observations and choose an ID encoding unique to each event and recipient
in your receipt store.

- `projectPresence(value)` copies a map of account IDs to bounded finite `{x, y, z}` points.
- `eligible(party, origin, presence)` returns present members with a reported position at or inside the radius, in
  roster order. Extra observed accounts never receive a share.
- `shareXp(party, event, presence)` takes `{eventId, at, origin, amount, groupBonus?}`. For an eligible group of size N,
  it rounds `amount * (1 + groupBonus * (N - 1))` to the nearest integer (half up), then divides the pool evenly.
  Earlier members receive the remainder. A missing bonus means zero. The returned rows include eligible members with
  zero XP.
- `splitContribution(party, event, presence)` takes `{eventId, at, origin, kind, units}` and returns only positive
  awards with `eventId`, `kind`, `accountId`, `realmId`, `units` and `at`. Repeating the same inputs yields the same
  rows. The game applies and deduplicates awards under its own authority.

All four operations return a detached, frozen result and nil, or nil and a reason. The splits forward party projection
errors and refuse a disbanded roster with `party_disbanded`. Malformed fields, IDs, timestamps, origins and presence
refuse before any awards are returned. XP requires a nonnegative whole amount and a safely representable integer pool.
Contributions require an admitted kind, positive whole units and bounded derived IDs. An empty eligible group returns an
empty array. For a nonempty group the optional bonus must be finite and between zero and one inclusive.

Run the [two-member example](../../examples/party-rewards/run.luau) with `lute run examples/party-rewards/run.luau` or the
[boundary cases](../../src/core/social/sharing.verify.luau) with
`lute run tools/gate.luau --file src/core/social/sharing.verify.luau`.

## chat

Project channel audiences, parse commands and budget senders.

[chat.luau](../../examples/snippets/chat.luau) begins with its require:
```luau
local Chat = require("@play/src/core/chat")
```

Parse a channel command, test whether a listener is in the audience and charge the sender's budget, as in [chat.luau](../../examples/snippets/chat.luau):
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

**State shape.** `Member` describes audience admission; `Bucket` and `Budget` track consumption; `Audience` and `Rule`
describe channel scope.

**Operations.** Signatures: [channels](../api-signatures.md#corechatchannels).

`Audience` is a fixed union of six built-in checks: `say`, `realm`, `party`, `guild`, `warband` and `whisper`. A rule
whose `audience` is not one of them allows nobody.

`channels.trim(lines, limit)` bounds a history in place: it removes the oldest lines from the list you pass until
`limit` remain and returns the removed lines, oldest first. It needs a list it may edit, so clone a frozen or shared
list first. A `limit` of zero or less empties the list, and a `limit` that is not a number removes nothing. `trim`
returns for every `limit`.
Trim a history to its bound, as in [chat.luau](../../examples/snippets/chat.luau):
```luau
local history = { "one", "two", "three" }
local removed = Chat.channels.trim(history, 2)
assert(#history == 2 and history[1] == "two" and removed[1] == "one")
```

**Required host operations.** Supply member observations, audience rules, sender budgets, time and history limits. The
game performs platform privacy checks and transports admitted text.

**Runnable example.** `lute run tools/gate.luau --file src/core/chat/channels.verify.luau --name "membership preserves proximity, realm, group and private pair boundaries"`

**Invariants.** Private pair identities are deterministic. Realm/group/proximity filters do not leak membership. Rate
refusal does not invent budget. A rule with an unknown audience reaches no listener. `window` leaves its input
unchanged; `trim` edits the list it is given. The [example chat specification](../../examples/world/chat.verify.luau)
covers native filter failures and sender/recipient session changes during filtering at the consumer's transport
boundary.

## dialogue

Admit NPC conversations, hold one open conversation per actor and route each choice to the host.

[dialogue.luau](../../examples/snippets/dialogue.luau) begins with its require:
```luau
local Dialogue = require("@play/src/core/dialogue")
```

Bind conversation admission, your reach test and your offer hook into a session coordinator, then open a conversation and route a decoded choice to its offer, as in [dialogue.luau](../../examples/snippets/dialogue.luau):
```luau
local rules = Dialogue.conversation.rules({ services = { "vendor" }, maxChoiceIndex = 8 })
local sessions = Dialogue.session.new({ admit = rules.admit, reach = reach, prepare = prepare, changed = changed })
local opened = assert(sessions.open("player-1", authored, { x = 3, y = 0, z = 0 }))
local request = rules.request("npc-a", 2)
assert(request.kind == "choice" and sessions.matches("player-1", request.npcId))
local selected = sessions.select("player-1", request.index)
assert(selected.ok and selected.choice.offer == "open_vendor" and #opened.choices == 2)
```

**State shape.** `ConversationConversation` is the published conversation: title, body, choices, speaker `npcId`,
optional `ConversationPage` rows, `ConversationRewards` with `ConversationRewardItem` rows, a trainer flag, a service
handoff and a turn-in choice. `ConversationPageKind` separates story pages from task pages. `ConversationRequest` is a
decoded client choice; `ConversationPoint` is a position for reach checks. `ConversationConfig` names the admitted
service handoffs and the page, reward item, choice index and speaker ID limits; `ConversationRules` holds the configured
`admit`, `choosable` and `request` operations. `SessionConfig` binds admission, speaker reach, an optional `prepare`
hook that appends host offers, and an optional `changed` observer. `SessionSessions` is the coordinator.
`SessionSelection` is either an accepted `SessionChoice` (conversation, index, the offer at that index and the opening
`SessionToken`) or a `SessionRefusal`. `ChoiceSender` deduplicates client choice sends.

**Operations.** Signatures: [conversation](../api-signatures.md#coredialogueconversation),
[session](../api-signatures.md#coredialoguesession), [choice](../api-signatures.md#coredialoguechoice).

**Required host operations.** Supply the speaker reach test, for example `Conversation.within` against a prompt position
and radius. Use `prepare` to append service and quest offers to the authored choices; the session returns the offer
attached to a selected index and the host performs it. Use `changed` to replicate the open conversation. Call `sweep` on
a heartbeat to close conversations whose speaker is out of reach, and `close` when the actor leaves. Decode remote
choices with `request`, check `matches` against the open speaker, then `select`. Compare `token` before and after
running an offer to learn whether the offer opened a new conversation. On the client, wrap the choice remote with
`Choice.once` and call `refused` when the server refuses.

**Runnable example.** `lute run tools/gate.luau --file src/core/dialogue/session.verify.luau --name "refuses selections in order of reach, open conversation and choice bounds"`

See also the [conversation specification](../../src/core/dialogue/conversation.verify.luau),
[choice specification](../../src/core/dialogue/choice.verify.luau).

**Invariants.** Admission never trusts the wire: malformed required fields refuse the conversation, malformed optional
rows are dropped, caps hold and counts round down. A service handoff outside the configured list refuses the
conversation. `select` refuses in a fixed order: `out_of_range` (which closes the session), `no_active_dialogue`, then
`invalid_choice_index`. `Refusal` has a fourth value, `npc_mismatch`, which only `matches(actor, npcId)` returns.
`matches` refuses `no_active_dialogue` first, then `npc_mismatch` when the open conversation belongs to another NPC. A
conversation without a bound speaker has no reach limit. Each opening issues a new token; refresh keeps it. `changed`
fires once per publish and once per close of an open session.
