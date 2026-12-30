# Identity and routing

[API reference](../api.md) · [Signatures](../api-signatures.md)

## identity

Coordinate rosters, names, account snapshots, creation, deletion and fenced leases.

[Character leases and retirement](characters.md#character-leases) covers the character store, arrival receipts, retirement
planner and a standalone fake-host example. The [adoption guide](../adoption.md) identifies the displaced game
implementations and their remaining policy/host bindings. Account and character leases share the
[kernel lease rules](kernel-storage.md#kernel-lease); their stored schemas and domain fences remain in their record codecs.

Acquire one fenced account lease, refuse a second session before expiry, then renew and release it with the exact revision and fence, as in [identity.luau](../../examples/snippets/identity.luau):
```luau
local Identity = require("@play/src/core/identity")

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

**State shape.** `Roster` holds stable character identities. Account snapshots hold profiles and receipts.
Creation/deletion `State` records phase, revision and fence; leases record owner and expiry.

**Operations.** Signatures: [account-lease](../api-signatures.md#coreidentityaccount-lease),
[account](../api-signatures.md#coreidentityaccount),
[character-lease-store](../api-signatures.md#coreidentitycharacter-lease-store),
[creation](../api-signatures.md#coreidentitycreation), [deletion](../api-signatures.md#coreidentitydeletion),
[name-claims](../api-signatures.md#coreidentityname-claims), [name-record](../api-signatures.md#coreidentityname-record),
[policy](../api-signatures.md#coreidentitypolicy), [retirement](../api-signatures.md#coreidentityretirement),
[roster](../api-signatures.md#coreidentityroster), [roster-selection](../api-signatures.md#coreidentityroster-selection),
[routing](../api-signatures.md#coreidentityrouting).
- [character-lease](../api-signatures.md#coreidentitycharacter-lease): `create`, `copy`, `equal`, `witness`, `claim`, `retire`, `restore`, `arrive`, receipt readers.
- [creation-record](../api-signatures.md#coreidentitycreation-record): `MAX_ID_BYTES`, `copy`, `copyReceipt`, `create`, `fromTransaction`, `matchesTransaction`, `receiptFromTransaction`, `receiptMatchesSeed`, `seedMatchesReceipt`, `validate`, `validateReceipt`, `validateStored`.

**Required host operations.** Supply `policy.Policy`, pure extension projectors and identity/key/destination validation.
Apply transaction plans through ordered durable operations and return actual readbacks. Lease and receipt times such as
`expiresAtUnix` are stored and compared across servers, so pass [shared time](../api.md#shared-time).

`creation-record` bounds `operationId`, `characterId`, `realmId`, `peopleId`, `classId` and `appearancePresetId` at
`MAX_ID_BYTES`, which is 128, as every earlier release did. A seed must also pass the roster's own check, which refuses
any of those five roster ids above 64 bytes. A receipt is not checked against the roster, so a saved receipt whose
`characterId` is 65 to 128 bytes long still reads; no seed matches it.

`creation-record.matchesTransaction(seed, candidate, stored)` is true only when `candidate` is a valid creation
transaction without a metatable and its ten identity fields equal the seed's. The transaction may be in any phase. Its
revision and fences are not compared. With `stored` true, both the seed and the transaction are validated as stored
records, so retired realms and peoples are allowed.

`name-record.claim` and `name-record.release` return the new record and a status. The statuses `owned`, `taken`,
`exhausted`, `absent` and `mismatch` mean nothing changed. On those statuses the first result is the caller's own table
when this rule set issued it through `validate`, `copy`, `empty`, `claim` or `release`. For any other input it is a
detached frozen copy. A value read straight from a store is never returned itself. Compare the status to detect a
change. Compare tables only for records the rule set issued.

`roster-selection.create(policy, accounts)` is the default `selection` port of the [roster lobby](roblox-lobby.md#roblox-roster-lobby).
`load` projects a settled account into frozen card lists for every realm in `policy.realms`. `select` admits only a
frozen pick of a currently owned character at the projected revision (refusing `revision_stale`, `intent_stale`,
`character_unowned`, `aggregate_unsettled` and malformed or expanded intents). `revalidateSelected` confirms a frozen
starter profile still matches the pick before departure. `opening` chooses the most recently played character or the
create affordance, and `owned` answers ownership for a settled account. It reads back only exact frozen states it could
have produced.

[Route admission](#route-admission) covers configured destination bindings, request/held-session fencing,
attempt/deadline budgets and arrival source checks. It has no native service dependency.

**Runnable example.** `lute run tools/gate.luau --file src/core/identity/account-lease.verify.luau --name "acquires one fenced account lease and permits exact-expiry takeover"`

**Invariants.** Foreign names survive stale release. Fences reject old owners. Missing or conflicting readbacks do not
advance a transaction. Extensions survive detached transitions.

## route-admission

Validate route policy, decide outgoing handoffs and admit destination arrivals using pure rules. Import
[identity/routing](../../src/core/identity/routing.luau) or `Identity.routing`, then call `create`. The game supplies realm
labels, identifier validators, text limits and fallback refusal policy.

[route-admission.luau](../../examples/snippets/route-admission.luau) begins with its require:
```luau
local Identity = require("@play/src/core/identity")
```

Create the routing rules, give every reason id a refusal row, project the policy and decide a handoff before admitting its arrival, as in [route-admission.luau](../../examples/snippets/route-admission.luau):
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

**State shape.** `Policy` is a frozen projection of a channel/universe/source binding, destination/place index,
attempt/time budgets, handoff freshness and refusal rows. `Request` contains character identity, request and currently
held session/acquisition/revision, selection/issue/current times, attempt and an authoritative destination resolution.
Decisions carry a route or a structured refusal. `Arrival` carries the expected channel, universe/place and
source/character/destination identities.

**Operations.** `projectPolicy` validates and detaches game content into a frozen policy, rejecting duplicate
destinations/places, malformed refusal tables and explicitly unrouted channel bindings. `decide` validates a request,
enforces its binding, attempt budget, clock ordering, deadline and held-session identity, then verifies its resolver
result and bound destination. An absent resolution is classified using known destination facts such as realm, level and
unlock policy. `refuse` creates an approved refusal, using the configured fallback when its reason or policy is invalid.
`accept` checks the arrival's channel/universe/source/place binding. `boundPlaceIds` projects the destination places.

The rules also expose two frozen values. `REASON_IDS` lists every refusal reason ID. `projectPolicy` returns nil when
one of them has no refusal row or when two rows share an ID. `REALMS` is the rules' own copy of the realm-key-to-label
map.

**Required host operations.** None are called by the rules. The host owns current time, held lease/session authority,
selection, destination resolution and actual teleport/recovery. A request carries `issuedAtUnix` and `nowUnix`, and a
route carries `deadlineAtUnix` to the destination server. Use wall time comparable across servers and restarts; see
[shared time](../api.md#shared-time). A resolver result must come from the game's authoritative admission path, including unlock
and destination eligibility; client-supplied matching fields are not proof of admission. Arrival checks establish a
binding match, not authentication of a native carrier or ownership of a character. The game must authenticate that
carrier and acquire/fence the destination lease before admitting a player. Never pass client data as the held-session
authority.

Configuration includes pure structural/namespaced identifier validators, the realm-key-to-label map,
identity/refusal/unrouted text limits, unknown request label and invalid-binding refusal. The factory copies its
configuration and realm map. Keep actual destinations, place IDs, player-facing lines, channel policy, budgets, clock
and native lifetime in the game.

**Runnable example.** `lute run tools/gate.luau --file src/core/identity/routing.verify.luau`

**Invariants**
- Unrecognized or malformed policy fails closed with the configured invalid-binding refusal.
- Mutable content cannot alter the projected policy or the factory's realm map.
- A request's channel/universe/source and current held session must match its authority.
- Clock regression, exhausted attempts and late requests cannot produce routes.
- Resolver subject/destination facts must match the captured request and projected catalog.
- Arrival place and source bindings must match the projected policy.
- The pure rules perform no storage, scheduling, discovery or native teleport operations.
