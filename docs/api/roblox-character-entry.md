# Character entry

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-character-admission

Stage a leased character's arrival into a host's profile, session, actor, body and movement owners, then unwind those
owners safely on failure or departure. Import [roblox/character-admission](../../src/roblox/character-admission.luau) and
call `start(config, dependencies)`. The result is a started runtime or a structured setup refusal. Profiles remain
opaque generic values.

[roblox-character-admission.luau](../../examples/snippets/roblox-character-admission.luau) begins with its requires:
```luau
local Admission = require("@play/src/roblox/character-admission")
local Routing = require("@play/src/core/identity/routing")
```

Start admission with your profile projection config and native owner ports; players already present are admitted in stage order and unwound in reverse on cleanup, as in [roblox-character-admission.luau](../../examples/snippets/roblox-character-admission.luau):
```luau
local runtime = Admission.start(config, dependencies)
assert(runtime.phase == "character_admission_started")
assert(runtime.isAdmitted(subject))
local departure = assert(runtime.previewDeparture(subject))
assert(departure.characterId == "character-1" and departure.fence == 1)
assert(runtime.cleanup(subject) and not runtime.isAdmitted(subject))
assert(runtime.dispose())
```

**State shape.** The runtime tracks per-subject context and user/character/session/acquisition/revision identities,
destination, installed-owner flags, renewal state and pending cleanup. Context is a frozen six-field
identity/key/lease-revision record. Return snapshots capture the subject, character, destination, route identity and
fence. Optional per-coroutine timelines record bounded stage/storage observations.

**Operations.** `start` validates policy/place/reclaim inputs, installs owned subscriptions and admits current subjects.
Admission validates the subject and native route through injected authority, reserves any group claim, marks roster
departure, acquires character authority and fences it before loading/binding downstream owners. It compares profile
identity facts before projecting the game profile and admitting actor, body and movement. Optional receipt failure is
reported as a stage observation.

`cleanup` removes movement, body and actor owners before releasing session/profile/lease authority. Failed removal
retains its ownership flags for retry. Cleanup during renewal either waits within the configured budget or reports
failure with custody retained. `dispose` stops admission, releases subscriptions and attempts cleanup for every retained
entry. `isAdmitted` observes current movement and optional group authority. `previewDeparture`, `prepareReturn` and
`recover` expose fenced return snapshots and recovery; preparation reports a separate recoverable snapshot if cleanup
fails. Repeated disposal retries retained entries and failed unsubscribe handles, preserves completed cleanup, and
returns true once all custody settles. It never reopens admission. A concurrent disposal while native cleanup is
suspended returns false without starting another cleanup pass.

**Required host operations.** Supply authenticated carrier/routing, roster/character lease, profile, session, actor,
body, movement, player-presence/subscription and receipt ports. Supply the clock and owned renewal scheduler, optional
wait/reclaim and group-authority/reconnect operations, and optional timeline publication/store observation. The clock is
compared with the stored lease expiry and stamps the roster's last-played time. It must be wall time comparable across
servers and restarts, in whole seconds; see [shared time](../api.md#shared-time). Native operations may yield; return actual
outcomes and maintain the supplied acquisition identity. The game retains authentication, namespaces, native object
lifetime and all gameplay authority.

Configuration supplies typed profile-fact and native profile projections, an identity comparison, lease-failure
reporting, identity/timeline limits, lease/retry/renewal/cleanup cadence and retry reasons. `start` raises unless
`retrySeconds` is at most `renewSeconds` and `renewSeconds + retrySeconds` is below `leaseSeconds`. Reclaim attempts,
delays and wait operation belong to the runtime dependencies. Profile ports must validate the full game model; the
coordinator only checks the projected user/character/version facts. Keep profile schemas, identity fields, attribute
names, content, labels and telemetry destinations local.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/character-admission.verify.luau`

Consumer tests exercise real routing/profile/session ports.

**Invariants**
- Actor/body/movement authority is installed only after identity and lease fencing.
- Downstream owner failure unwinds completed owners in reverse order.
- A failed actor removal cannot release session, profile or lease authority underneath it.
- Lease/session/acquisition/revision facts bind renewal and recovery.
- Expired renewal failure fences admission and reports through the game's telemetry port.
- Old scheduled callbacks cannot advance a replacement admission or a disposed runtime.
- Native projection, persistence, routing and gameplay operations remain injected and host-owned.

## roblox-character-profile-admission

Admit a committed character into a zone: check the request against the account, take the character lease, then read the
character's profile or seed it from the committed creation record. Import
[roblox/character-profile-admission](../../src/roblox/character-profile-admission.luau) and call `create(config)` with the
configured account aggregate (`identity.account.create(policy, extension)`), seed hooks, the character lease store
kernel (`identity.character-lease-store.create`) and the lease duration. The family is generic over the account
extension and your profile shape, and its `binding(...)` supplies the `character` and `fence` ports that
[character admission](#roblox-character-admission) consumes, so the runtime admits your profiles unchanged.

[roblox-character-profile-admission.luau](../../examples/snippets/roblox-character-profile-admission.luau) begins with its requires:
```luau
local Accounts = require("../../tools/fixtures/character-accounts")
local ProfileAdmission = require("@play/src/roblox/character-profile-admission")
```

Create the family from your account aggregate, seed hooks and lease store, bind it to one atomic store and admit a committed character under its lease, as in [roblox-character-profile-admission.luau](../../examples/snippets/roblox-character-profile-admission.luau):
```luau
local family = ProfileAdmission.create({ account = accounts, seed = seeding, leases = leases, leaseSeconds = 180 })
local binding = family.binding({
	loadAccount = loadAccount,
	store = world.scene.store,
	leaseKey = Accounts.leaseKey,
	profiles = Accounts.profiles,
	liveHolder = Accounts.liveHolder,
	clock = clock,
})
local admitted = binding.admit(request)
assert(admitted.ok and assert(admitted.profile).name == "Example One")
assert(binding.admit(rival).reason == "lease_held")
assert(binding.release(101, "character.a", "session.1", "acquire.1", assert(admitted.lease).revision).ok)
```

**State shape.** The family keeps no state. Each admission reads the account (or uses one the caller already holds), the
character lease record under `leaseKey(characterId)` and the profile record under `profiles.key(characterId)`. An
admitted outcome carries the profile, the exact lease `{ characterId, sessionId, acquisitionId, revision }` and the
frozen context `{ userId, characterId, key, sessionId, acquisitionId, leaseRevision }` that profile sessions bind.

**Operations and host requirements.** Configuration supplies `seed.offered(seed)` (is the committed choice still in your
catalog), `seed.project(blank, seed)` (write the creation choice into a blank profile) and `seed.matches(profile, seed)`
(does a stored profile still belong to this seed). Profile ports supply `key`, `context` (accept or refuse the proposed
context), `normalize(raw, context, now)` returning the profile or a refusal with an optional `{ reason, field }` detail,
and `blank(context, now)`.

- `validateRequest(raw)` accepts exactly `{ userId, characterId, sessionId, acquisitionId, account? }`.
- `admitter(ports)` returns `admit(request, phase?)` over injected `loadAccount`, `acquireLease`, `releaseLease`,
  `readProfile`, `createProfile`, `clock` and `profiles`. Before any lease it refuses `request_invalid`,
  `account_read_failed`, `account_invalid` (not this user's valid account), `character_unowned` (not on a settled
  roster) and `selection_invalid` (unsettled account, ambiguous seed or a choice no longer offered). A refused lease
  answers `lease_held` or `lease_unavailable`; a lease for another session answers `lease_invalid`. After the lease is
  held every refusal releases it exactly once and reports `releaseReason = "release_failed"` when that release is not
  confirmed: `context_invalid`, `clock_invalid`, `profile_read_failed`, `profile_invalid`, `profile_mismatch`,
  `profile_projection_failed`, `profile_create_failed` and `profile_collision`. Only `not_found` seeds a profile; any
  other read refusal never becomes a create. A create that answers `already_exists` rereads the winner and admits it.
- `binding({ loadAccount, store, leaseKey, profiles, liveHolder, clock })` runs the admitter over one atomic store
  (`kernel.store` port) and returns `admit`, `release`, `fence` (consume a departure fence once through the lease
  store's `arrive`) and `lease` (`acquire`, `renew`, `release`). A lapsed lease is kept while `liveHolder(profile, now)`
  names its holder's session as still live (or throws), and taken over once it does not. The holder's profile is read
  before the atomic lease update, never inside it. A create writes only into an empty key and answers `already_exists`
  when a concurrent writer won.
- `carrier(account, profile)` derives `{ userId, characterId }` from a settled account and a frozen stored profile that
  matches exactly one seed, refusing `account_invalid`, `account_unsettled`, `profile_invalid` or `selection_invalid`.

Keep store names, key scoping, profile schemas, migrations and content catalogs in the game.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/character-profile-admission.verify.luau`

See also the [account fixture](../../tools/fixtures/character-accounts.luau).

**Invariants**
- No lease is taken for a request, account or selection that cannot be admitted.
- Every refusal after the lease is held releases that exact lease revision once.
- A stored profile is never overwritten: a blank profile is written only into an empty key.
- A read failure never becomes a fresh profile, and a lock held by a live session keeps its lease.
