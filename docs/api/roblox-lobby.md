# Roster lobby

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-roster-lobby

Run the character lobby of a persistent world: project each player's roster, admit one picked character, create and
delete characters, then route the admitted character to a destination place. Import
[roblox/roster-lobby](../../src/roblox/roster-lobby.luau) and call `start(ports)`. The host is generic over your player
handle, your account aggregate and your teleport options. It composes the families you already use:
[character creation](roblox-character-lifecycle.md#roblox-character-creation) for `creation.submit`, [character deletion](roblox-character-lifecycle.md#roblox-character-deletion)
for `deletion.delete`, `restore` and `recent`, [character profile admission](roblox-character-entry.md#roblox-character-profile-admission) for
`admission.admit`, and [identity routing](identity.md#identity) for the route and its refusals. Your game keeps the wire format,
the creation catalog, the destination catalog, reservations and every name the player reads.

[roblox-roster-lobby.luau](../../examples/snippets/roblox-roster-lobby.luau) begins with its requires:
```luau
local Accounts = require("../../tools/fixtures/character-accounts")
local Lobby = require("@play/src/roblox/roster-lobby")
local Result = require("@play/src/kernel/result")
local Roster = require("@play/src/core/identity/roster")
local Routing = require("@play/src/core/identity/routing")
local Value = require("@play/src/kernel/value")
```

Start the lobby over your ports, open a visit for an arriving player and answer their roster projection through the served channel, as in [roblox-roster-lobby.luau](../../examples/snippets/roblox-roster-lobby.luau):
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

**State shape.** The lobby keeps one entry per present player: the selection state your `selection` port returned, the
operation token of the pick in flight, and four owned holdings (receipt, profile session, loaded profile and character
lease). Departure moves `ready -> inflight -> releasing -> teleporting`; a recovery returns it to `awaiting_selection`.
The player's status (`awaiting_selection`, `admitted`, `departing`, `released`, `cleanup_refused`) is written through
`players.mark`.

**Operations and host requirements**
- `start(ports)` wires the five request channels through `serve`, opens a visit for every present and arriving player
  and returns `{ phase = "started", stop }`. It refuses `{ phase = "startup_refused", reason = "routing" }` when the
  routing policy binds no destination place. A serve port that throws disposes the lobby and rethrows. `stop()` releases
  every holding, calls `dispose` once and answers `released` or `cleanup_refused`.
- Projection (`wire.decodeProjection`) loads the account, resumes an interrupted creation with `creation.submit`,
  acknowledges a retirement notice through `accounts.acknowledgeRetirement` and answers
  `wire.projected(requestId, projection, userId, notice)` or a refusal: `projection_unwelcome`, `account_unavailable`,
  `account_retirement_pending`, `selection_unreadable` or `projection_unencodable`.
- Selection (`wire.decodeSelection`) checks `refusal(snapshot)`, asks `selection.select`, then holds the lease
  (`admission.admit`), the profile (`profiles.load`), the session (`sessions.bind`) and the receipt (`receipt`) in that
  order. Any failure after the lease releases what is held in reverse order and returns the visit to the roster. Stale
  and unowned picks map through `SELECTION_REASONS`; a held lease answers `selection_lease_held` with
  `admission.leaseHeldSeconds` as a retry hint. A rate-limited pick never releases the held character. Picking the held
  character again at the same account revision accepts it without releasing it. After a refused departure the next pick
  reacquires. A pick whose release failed answers `profile_still_leaving` and later picks retry that release, so the
  visit reopens once it settles; a pick that arrives during the release answers `selection_request_pending`.
- Departure (`wire.decodeDeparture`) revalidates the pick with `selection.revalidate`, asks `destinations.choose` and
  `destinations.resolve`, routes with `routing.decide`, issues a carrier through `handoff`, reserves a server when
  `reservation.applies(destinationId)`, releases every holding, then teleports. A thrown teleport or a reported failure
  for the issued carrier answers `released_recoverable` and returns the character to the roster; a reservation answers
  `capacity_unavailable` or `handoff_pending`; `travelPaused` answers `travel_paused`. A departure that arrives without
  an admitted, ready pick answers `departure_refused`, and the refusal hook receives `departure_unwelcome:` with the
  unmet condition.
- Creation (`creation.decode`) asks `creation.choose`, checks the roster limits, submits, calls `creation.created` and
  answers `creation.accepted` with the reloaded projection. Authority errors map through `CREATION_REASONS`.
- Deletion (`deletion.decode`) publishes `deletion.recent` for `list`, refuses unowned deletes and releases an admitted
  character before `delete` or `restore`. Authority errors map through `DELETION_REASONS`.
- `hooks` are optional and isolated: visit start and end, `direct(player, channels)` for automated launches, `boundary`
  diagnostics, refusal telemetry, departure health, phase timing and a log sink. A hook that throws never changes an
  admission.

Refusal details never travel to the client; they go to `hooks.refusal` and `hooks.log`.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/roster-lobby.verify.luau`

The lobby specification uses the [account fixture](../../tools/fixtures/character-accounts.luau).

**Invariants**
- A character is admitted only when lease, profile, session and receipt are all held and the acceptance was delivered.
- Every holding is released before a teleport, and a lease is kept when the profile save before it fails.
- A teleport failure is honoured only for the carrier the lobby issued.
- A failed send is never counted as delivered.

## roblox-roster-lobby-assembly

Bind the persistence half of a [roster lobby](#roblox-roster-lobby) in one call. Import
[roblox/roster-lobby-assembly](../../src/roblox/roster-lobby-assembly.luau) and call `assemble(config)` with your account
repository, one atomic store for lease records, tombstones and profiles, the character lease store and record kernels,
your profile admission, creation and deletion factories, and the roster kernel. It returns the lobby's `accounts` and
`admission` ports, the creation `submit`, and the deletion `recent`, `delete` and `restore` operations, so your game
writes only its wire format, catalogs, destinations, channels and telemetry. The assembly is generic over the account
extension, the creation selection and your profile shape.

[roblox-roster-lobby-assembly.luau](../../examples/snippets/roblox-roster-lobby-assembly.luau) begins with its requires:
```luau
local Accounts = require("../../tools/fixtures/character-accounts")
local Assembly = require("@play/src/roblox/roster-lobby-assembly")
local Roster = require("@play/src/core/identity/roster")
local Value = require("@play/src/kernel/value")
```

Assemble the lobby persistence from your repository, stores, lease kernels and creation, deletion and admission factories, then create a character and admit it under its lease, as in [roblox-roster-lobby-assembly.luau](../../examples/snippets/roblox-roster-lobby-assembly.luau):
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

**State shape.** The assembly keeps no state of its own. Character leases live under `keys.lease(characterId)` and the
tombstone ledger under `keys.tombstone(userId)` in `store`; profiles are read and created through `records` (default
`store`) under `profiles.key(characterId)`. Identities it mints are `character:<guid>` with operation `create:<guid>`
for creation, `delete:<guid>` for a player's deletion and `<retirement.prefix><guid>` for a catalog retirement.

**Operations and host requirements**
- `assemble(config)` returns the assembly, or `nil` and the reason a factory gave (`character`, `authorship`,
  `deletion_persistence`, `deletion_authority`, `retirement_authority` when it gave none).
- `admission.admit` runs your profile admission over leases taken for `leaseSeconds`. A lapsed lease is kept while
  `profiles.live(record, now)` says its holder's profile session is live and taken over once it is not; an unreadable
  profile counts as live. An unexpired lease is taken over only when its arrival has settled. The lease names an arrival
  by its own session, and `profiles.arrived(record, userId, characterId, acquisitionId)` confirms the stored profile
  committed that arrival and holds no session. `leaseHeldSeconds` answers the time left on a held lease for the client's
  retry hint.
- A profile read failure answers `store_failure`, never `not_found`, so admission never seeds over an unreadable
  profile. A create writes only into an empty key.
- `accounts.load` runs the retirement loader when `retirement` is configured. `accounts.acknowledgeRetirement` clears
  the account's `retirementNotice` with one revision-checked compare and swap.
- `retiring(deps)` is the retirement loader on its own: before the roster is read it retires every character whose
  `retirement.retiredId(card)` names content you stopped offering, through a deletion sealed by `retirement.prefix`, and
  resumes a stranded retirement from its tombstone. A refused retirement keeps the roster readable with the deletion
  view settled and reports `retirement.refused`; each completed one reports `retirement.retired` once. It answers
  `retirement_incomplete` after `accountLimit + 1` passes.
- `deletion.recent` lists recently deleted characters with only `characterId`, `displayName`, `realmId`, `level` and
  `daysRemaining`; sealed retirements stay hidden.
- `deletion.delete(userId, characterId)` returns the deletion authority's `SubmitResult`:
  `{ ok = true, deletion = { deleted, characterId, name } }` or `{ ok = false, error }`.
  `deletion.restore(userId, characterId)` returns its `RestoreResult`:
  `{ ok = true, restoration = { restored, characterId, name } }` or `{ ok = false, error }`.
- `destinations(config)` returns the lobby's `destinations` port over your destination rows, a
  `resolve(selected, unlockIds, destinationId)` check and a `homeZone(profile)` reader. A never-departed character goes
  where it asked; a returning one goes back to its saved door when it still resolves, else to the starter in its
  profile's home zone, else to the first starter that resolves. An unlock is offered only for the door the character
  last left through. `chooseDestination` exposes the same choice directly.

Keep store names, key scoping, profile schemas, catalogs and the retired-content rule in the game.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/roster-lobby-assembly.verify.luau`

The assembly specification uses the [account fixture](../../tools/fixtures/character-accounts.luau).

**Invariants**
- A lease held by a live session, or by an arrival not yet settled into the profile, is never taken over.
- An unreadable profile, or a stored value the layout cannot open, is never replaced by a seeded one.
- With a layout, a live lock in the stored profile is a live session for both the lapsed and the arrived takeover.
- A retired character leaves the roster only through a sealed, tombstoned deletion.
