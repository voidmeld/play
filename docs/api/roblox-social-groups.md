# Fellowships and warbands

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-social-host

Coordinate actor exclusion, social caches and membership settlement.

[roblox-social-host.luau](../../examples/snippets/roblox-social-host.luau) begins with its requires:
```luau
local Social = require("../../tools/fixtures/social")
local SocialHost = require("@play/src/roblox/social-host")
```

Wrap the record service in a fellowship host, then found under actor exclusion, read the cached membership and settle it, as in [roblox-social-host.luau](../../examples/snippets/roblox-social-host.luau):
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

**State shape.** `Membership`, `Response` and `Host` bind observed record and per-actor ownership.

**Operations.** Signatures: [social-host](../api-signatures.md#robloxsocial-host).

`serially(actorUserId, body)` runs `body` unless the same actor already has one running on this host. In that case it
returns `{ ok = false, state = nil, replayed = false, reason = "social_busy" }` and does not call `body`. Every adapter
operation that runs through `serially` can therefore return `social_busy`.

**Required host operations.** `fellowships(source)` takes one argument: an optional
[social records](roblox-social-party.md#roblox-social-records) service. It takes no clock, identity or exclusion port. The host keeps actor
exclusion and both caches itself. The records service supplies the durable reads, membership claims, confirmations and
releases. Without a service, `loadRecord`, `commitRecord` and `claimThenCommit` refuse with `fellowship_unavailable`,
and `membershipOf` and `settle` return nil.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-host.verify.luau --name "confirms a claimed membership once the record commits and serves it from cache"`

**Invariants.** Membership is confirmed only after record commit. Cached identity matches authority. Failed/uncertain
settlement retains recovery work.

## roblox-social-fellowship

Compose durable guild records with membership custody, privacy admission, invitations and projections. Import
[roblox/social-fellowship](../../src/roblox/social-fellowship.luau) and configure the supplied home/group policies, TTLs,
refresh interval, identifiers and fallback labels. `create` takes dependencies, a shared social host, member-name
lookup, event-id source and notification callback.

[roblox-social-fellowship.luau](../../examples/snippets/roblox-social-fellowship.luau) begins with its requires:
```luau
local Fellowships = require("@play/src/roblox/social-fellowship")
local Groups = require("@play/src/core/social/group")
local Homes = require("@play/src/core/social/guildhome")
local Social = require("../../tools/fixtures/social")
local SocialHost = require("@play/src/roblox/social-host")
```

Configure home slots, group admission and lifetimes, bind the fellowship host with your records, names and event ids, then create a fellowship and admit a member, as in [roblox-social-fellowship.luau](../../examples/snippets/roblox-social-fellowship.luau):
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

**State shape.** Durable fellowship and membership shapes come from `core/social/fellowship` and
`roblox/social-records`. The coordinator retains pending invitation routes and reconciled-user observations. Public view
types describe guild members, steward audit, pending invitations and home/creed projections. `BankMembership` projects
the member identities and role needed by a bank binding.

**Operations and host requirements.** Operations cover direct founding, inviting/answering, member intents, bank
membership, projections, audiences, notices, steward observations, membership settlement and per-user cleanup. Supply
records, grouping-domain lookup, current clock, optional home catalog and fresh privacy relations. Invitation deadlines
are stored, so the clock must be wall time comparable across servers and restarts; see [shared time](../api.md#shared-time). Use
the same group admission/visibility policy as the game and TTLs consistent with its configured fellowship rules. The
supplied social host owns actor exclusion, cache/custody and durable record commits. Keep names, home/catalog data,
identifier namespaces, platform observations and native notices in the game. Use the separate formation coordinator when
founding requires multiple consents or a profile fee.

`answerFellowshipInvite(userId, true)` asks the admission policy again before it claims a seat. It reads fresh relations
for the accepting user and for every current member, as `fellowshipInvite` does. So a block, a moderation denial or a
privacy opt-out made after the invitation refuses the accept with the policy's reason, such as `blocked`. The accept
asks only what can have changed for the pair. It does not ask again for the inviter's rank, realm or presence: the
stored invitation already proves them. An invitation therefore still stands after its inviter lost rank, left the
fellowship or went offline, as in earlier releases. `relationsFor` may return nil for a member it cannot read, such as
one who is offline. The policy then covers the members it can read. It names the member who invited as the inviter, or
the first member it can read when it cannot read that one. The accepting user's own relations are always asked and are
checked against every member, readable or not. `fellowshipInvite` runs the same check for the invited user. The accept
refuses with `moderation_denied` when moderation denies that user, and with `blocked`, `moderation_denied` or
`privacy_denied` when their own lists name a member. When it can read no member, only that check runs. When
`relationsFor` returns nil for the accepting user, the accept refuses with `relations_missing`, whether or not a member
can be read. Because that user is online, a nil is a failed lookup; the invitation stands and the player can try again. A
host that binds no `relationsFor` asks nothing at accept, as in earlier releases; it cannot invite, because an
invitation needs the inviter's relations. A refused accept writes nothing and keeps the invitation, as
`name_unavailable` and `already_member` do; the user can accept again until it expires, or decline. A decline asks no
policy. An accept that the fellowship rules refuse anyway, such as one from another realm, keeps its own reason.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-fellowship.verify.luau`

**Invariants**
- Membership custody precedes durable founding or acceptance.
- An invitation and its acceptance each require fresh privacy admission against the current members.
- Projections use the supplied visibility policy and authoritative member identities.
- Expired invitation routes cannot authorize acceptance.
- Steward observations respect the configured refresh interval.
- Forgetting a user releases coordinator caches and invitation routes.

## roblox-social-warband

Coordinate several intact parties through durable membership records, invitations, orders and rally requests. Import
[roblox/social-warband](../../src/roblox/social-warband.luau), configure the rule projections, limits, request lifetime,
rally location, identifiers and display fallback, then call `create(dependencies)`.

[roblox-social-warband.luau](../../examples/snippets/roblox-social-warband.luau) begins with its requires:
```luau
local Membership = require("@play/src/core/social/membership")
local Social = require("../../tools/fixtures/social")
local SocialWarband = require("@play/src/roblox/social-warband")
local Warband = require("@play/src/core/social/warband")
```

Configure unit and command rules and the rally zone, bind records, party readback and consent checks, then found a warband and invite another party, as in [roblox-social-warband.luau](../../examples/snippets/roblox-social-warband.luau):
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

**State shape.** Durable records own warband units, command, invitations, revisions and per-party membership claims. The
coordinator caches observed records and invitations plus short-lived requests for rally invitations. Each party retains
its own membership, leadership and loot state.

**Operations and host requirements.** `act` handles founding, invitations, acceptance, departure, removal, command
transfer, orders, markers and rally requests. `project` reads a subject's current view; `refresh` reconciles cached
bands. Supply durable record operations, party membership/read ports, clock, names, contact permission and objective
validation. Reads and mutation replies must describe committed state; unavailable records refuse admission. Warband
records store the clock's value, so supply wall time comparable across servers and restarts; see
[shared time](../api.md#shared-time). The game owns objective catalogs, location policy, storage namespaces and native notices.

`act(userId, "invite", targetId, ...)` asks `inviteAllowed(userId, targetId)`, and `accept` asks it again before it
claims a membership. The accept passes the current leader of the party that invited and the accepting leader, so a block
made after the invitation is seen. A false answer refuses with `warband_invite_invalid`, as it does for an invitation.
So does an inviting party that no longer exists. An inviting party that cannot be read refuses with that read's reason,
such as `party_unavailable`. A refused accept claims nothing and keeps the invitation, as `warband_membership_held`
does; the leader can accept again until the invitation expires. `inviteAllowed` must answer for an inviting leader who
has gone offline: return true when the game cannot know, or false to refuse.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/social-warband.verify.luau`

**Invariants**
- Only current party leaders mutate a warband.
- Claims precede durable enrollment; confirmation and release reconcile interrupted membership changes.
- Commands use the expected durable revision and current party snapshots.
- Parties retain their membership and loot authority.
- Repeated rally requests do not extend their original expiry or enroll a party.
- Contact and objective permissions govern discovery and invitation requests.
- Contact permission is asked for an invitation and again for its acceptance.
