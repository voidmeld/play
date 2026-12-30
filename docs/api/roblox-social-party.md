# Party, records and chat adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-social-party

Each service exposes its bounded projection refusal history through `service.projectionRefusals()`. The configured host
retains its bounded aggregate history for existing observers.

Compose durable membership with invitation tracking, projections, reconnect/succession and rally admission. Import
[roblox/social-party](../../src/roblox/social-party.luau), call `configure(config)`, then
`create(dependencies, partyPort)`.

[roblox-social-party.luau](../../examples/snippets/roblox-social-party.luau) begins with its requires:
```luau
local Membership = require("@play/src/core/social/membership")
local Party = require("@play/src/roblox/party")
local Rally = require("@play/src/core/social/rally")
local SocialParty = require("@play/src/roblox/social-party")
```

Configure invitation lifetimes, projection bounds and party ids, bind the mounted party service with your membership projection and lookups, then invite and accept, as in [roblox-social-party.luau](../../examples/snippets/roblox-social-party.luau):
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

**State shape.** The supplied party port owns durable member, invite, loot and leadership state. This coordinator tracks
projected memberships, pending invitation routes, rally selections and a bounded refusal log. Exported view types
describe candidates, members, invitations and leadership transfer. Account ids are opaque strings; subject ids use the
Roblox host's numeric identity seam.

**Operations and host requirements.** Party commands cover invitations, acceptance/decline, leaving/removal, leadership
transfer/disband, disconnect/reconnect and expiry sweep. `partyProjection`, `candidateProjection` and `partyAudience`
derive server views. `rallyBoard`, `joinRally` and `leaveRally` bind authored objectives through the supplied rally
decoder. `pendingInviteCount` and `projectionRefusals` expose host observations.

`admission(readMembership, partyReadPort, soloId)` builds an authoritative numeric-subject roster query. Supply a
committed membership outcome and party readback plus a game-owned solo identifier. Missing/failed membership reads
refuse; a known ungrouped subject receives a solo roster. A grouped subject must still appear in the live party record,
and every member identity must be a positive integer.

Supply the atomic party port plus membership read/projection, optional full snapshot projection, candidate rows,
grouping-domain lookup, current character identity, display names, clock and rally selection projection. Configure rally
policy, loot mode, TTLs, bounded observations/candidates, party-id construction, fallback labels and refusal reporting.
Keep native subscriptions, actual names/text, visibility policy, objective catalogs and record/index storage scope in
the game. Use clocks and TTLs consistent with the supplied party rules. Stored deadlines need wall time comparable
across servers and restarts; see [shared time](../api.md#shared-time). Readbacks must reflect actual durable outcomes; projection
refusals are observed rather than treated as successful index writes.

`Dependencies.inviteAllowed(inviterUserId, targetUserId)` is optional and has the shape of the
[warband](roblox-social-groups.md#roblox-social-warband) dependency of that name. Return false when either user has blocked the other or the
game's contact policy forbids the pair. `partyInvite` asks it after the candidate check and before it opens a party.
`partyAccept` asks it again for the same inviter and the accepting user. A false answer refuses with `invite_denied`. A
refused invitation opens no party and records nothing. A refused accept joins nobody and keeps the pending invitation,
as a character refusal does; the user can accept again or decline. `partyDecline` asks nothing. Without the dependency
neither operation asks, and both behave as in earlier releases. The host answers from its current data on each call, so
a block made after the invitation is seen at the accept. `partyDisconnect` already withdraws the invitations a departing
inviter sent, so the accept names an inviter who is still connected.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-party.verify.luau`

**Invariants**
- Invitations target visible candidates in the same configured grouping domain.
- When `inviteAllowed` is bound, an invitation and its acceptance each need a true answer for the inviter and the
  invited user.
- Successful member transitions project current seats and clear displaced seats.
- Pending invitation routes are released on accept, decline, replacement and departure.
- Reconnection uses current character identity and durable membership rules.
- Leadership and invitation deadlines use the supplied clock and matching TTLs.
- Refusal observations stay bounded, and expired objectives cannot admit a new rally selection.
- Admission distinguishes a known solo subject from unavailable membership and refuses mismatched rosters.

## roblox-social-records

Coordinate ordered durable records, ledgers, inboxes and indexes.

[roblox-social-records.luau](../../examples/snippets/roblox-social-records.luau) begins with its requires:
```luau
local Fellowship = require("@play/src/core/social/fellowship")
local Formation = require("@play/src/core/social/formation")
local Records = require("@play/src/roblox/social-records")
local Warband = require("@play/src/core/social/warband")
```

Create the record service over your store, key functions, clock and configured social rules, then claim, found and confirm a fellowship, as in [roblox-social-records.luau](../../examples/snippets/roblox-social-records.luau):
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

**State shape.** Typed store outcomes feed fellowship/formation/warband ports, settled ledgers, keyed records and
bounded indexes.

**Operations.**
- [social-records](../api-signatures.md#robloxsocial-records): `create`, `inbox`, `index`, `keyed`, `ledger`; `create` returns the `Service` described below; `ledger` returns `apply`, `read`; `inbox` returns `deliver`, `inbox`, `markRead`; `keyed` returns `getOutcome`, `updateOutcome`; `index` returns `add`, `list`, `remove`.

`create(dependencies)` returns `(Service?, reason?)`. The `Service` operations fall in four groups.

| Group | `Service` operations |
| --- | --- |
| Fellowship record | `read`, `found`, `apply`, `foundFromFormation` |
| Fellowship membership | `readMembership`, `claimMembership`, `confirmMembership`, `releaseMembership` |
| Formation | `readFormation`, `startFormation`, `applyFormation`, `readProposerFormation`, `setProposerFormation`, `clearProposerFormation` |
| Warband | `readWarband`, `foundWarband`, `applyWarband`, `readWarbandMembership`, `claimWarbandMembership`, `confirmWarbandMembership`, `releaseWarbandMembership` |

**Required host operations.** Inject compare-and-swap/update/read operations, record projectors, clocks, keys and
bounds. Records store the clock's value and every server compares it. It must return wall time comparable across
servers and restarts; see [shared time](../api.md#shared-time).

Every constructor consumes the [kernel store port](kernel-storage.md#kernel-store): `read` returns uncached data and `update`
returns committed data through the shared kernel Result envelope. Bind the native budgeted backend with
`roblox/persistence/store.new`. Membership, formation-pointer, record, ledger and inbox replays use the kernel's
complete readback confirmation before granting authority. Failed or different readback refuses.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-records.verify.luau --name "refuses foreign guild and formation identities before applying events"`

**Invariants.** Foreign record identity refuses before applying events. Ordered updates preserve readback identity.
Duplicate receipts do not settle twice. Index reservation confirms the caller's complete entry through `same`; a
matching identifier with another payload is insufficient, including after a lost write reply.

## roblox-chat

Bind admitted users to native channels and check platform privacy.

[roblox-chat.luau](../../examples/snippets/roblox-chat.luau) begins with its require:
```luau
local Chat = require("@play/src/roblox/chat")
```

Pass your chat-permission query, channel seating and privacy lookups to the chat helpers, which bound the retries and report each refusal, as in [roblox-chat.luau](../../examples/snippets/roblox-chat.luau):
```luau
local permission = Chat.permission(canChat, waitFor, false, 7, 3, 0.5)
assert(permission == "allowed")
local refusals = Chat.seat(channels, 7, nameOf, addUser)
assert(#refusals == 1 and refusals[1] == "trade:chat_off_or_absent")
assert(Chat.directAllowed(canWhisper, 7, 8) and not Chat.directAllowed(canWhisper, 7, 9))
local removed = Chat.removeForeign(children, nameOf, isChannel, keep, destroy)
assert(#removed == 1 and removed[1] == "legacy")
```

**State shape.** The adapter returns permission/refusal results and lists of removed/refused channels; native channel
ownership stays with the game.

**Operations.** Signatures: [chat](../api-signatures.md#robloxchat).

**Required host operations.** Inject privacy queries, wait/retry, channel naming/add/remove and native destruction.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/chat.verify.luau --name "channel seating reports refusal and errors without stopping other seats"`

**Invariants.** One failed channel does not stop other seats. Unavailable privacy queries remain distinguishable from
denial.
