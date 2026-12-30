# Party adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-party-run

Run a party through a group instance: admission, phase progress, wipes, disconnects, departures, leader succession, seat
replacement, restore after a server move and retirement. Import [roblox/party-run](../../src/roblox/party-run.luau).
`ledger(config)` keeps the accepted rosters and run states over the [run](quests.md#quest) core; `journey(config)` coordinates
the party around one ledger and tells the game whom to move, where and why. Your game supplies the admission rules, the
readiness and projection shapes, the reward settlement and the native moves. The journey is generic over the member
record, the seat row, the readiness, the projection, the per-run extension, the acceptance and the accepted member.

[roblox-party-run.luau](../../examples/snippets/roblox-party-run.luau) begins with its requires:
```luau
local PartyRun = require("@play/src/roblox/party-run")
local Run = require("@play/src/core/quest/run")
local Value = require("@play/src/kernel/value")
```

Create the ledger over your run core, build the journey from your ports and admit the party its leader brings, as in [roblox-party-run.luau](../../examples/snippets/roblox-party-run.luau):
```luau
local ledger = assert(PartyRun.ledger({
	core = core,
	package = package,
	recoveryWindowSec = package.recoveryWindowSec,
	instanced = true,
	admit = admitRequest,
	identity = identity,
	memberId = memberId,
	substitute = substitute,
}))
local journey = assert(PartyRun.journey(ports(ledger, host)))
local started = journey.start(host.leader)
assert(started.ok and started.state.leaderId == "character-1")
local again = journey.start(2)
assert(not again.ok and again.reason == "run_already_active")
```

**State shape.** The ledger holds, per run id, the frozen acceptance and the current run state, and per request id the
accepted fingerprint. The journey holds open and retained runs (`runId`, `partyId`, `readiness`, `rejoinable` users,
`closed` and your `extension`), the run each user belongs to, and the member events deferred during a seat replacement.
Nothing is persisted by the journey; `restore` rebuilds a run from saved rows and the ledger's state.

**Operations and host requirements**
- `ledger(config)` takes the run `core` and its `package`, the `recoveryWindowSec`, whether the run is `instanced`
  (replaceable and retirable), and `admit`, `identity`, `memberId` and `substitute` ports over your acceptance. `accept`
  replays an identical request and refuses a changed roster under the same request or run (`acceptance_conflict`).
  `enter` starts an accepted run; `transition` refuses runs it never entered and any event while a replacement is
  pending. `replacementPlan`, `beginReplacement`, `commitReplacement` and `endReplacement` swap one member at a planned
  revision. `restore` installs a saved run unless it holds a newer revision. `retire` forgets a completed run once every
  disconnected seat's recovery window has passed (`reconnect_reserved`, `clock_invalid`, `run_not_settled`).
- `journey(config)` takes the ledger, `returnId`, `recoveryWindowSec`, `instanced`, the ordered `phaseIds`, a
  `runPrefix`, and ports for the party projection, member records, seat accessors, readiness, saved rows, admission,
  replacement members, projection, publishing, recovery moves and the clock. Run state stores disconnect times and can
  be restored on another server. So the clock must be wall time comparable across servers and restarts; see
  [shared time](../api.md#shared-time). Optional hooks: `replacementSafe` and `commitReplacement` gate and persist a seat
  replacement. `beforeComplete` holds a phase until your settlement is durable. `completed` runs once when the last
  phase completes and `pending` keeps a finished run from retiring while your settlement still owes something.
- `start` admits the party leader's party through `admit`. It refuses `run_already_active` when the requester already
  runs and `party_member_run_active` when another member does. It returns every refusal. It publishes only an admission
  refusal to the requester, and only when `admit` returned a readiness. The two run-active refusals and a refusal from
  the ledger's `accept` or `enter` are returned without a publish. `readiness` previews the same admission without
  starting.
- `wipe`, `disconnect`, `reconnect` and `depart` move members through the run core. A disconnecting leader departs and
  leadership passes to the next connected member; a reconnect after the recovery window departs the member.
  `expireLapsed` and `verifyParty` depart lapsed seats and connected members who left the party, and keep a disconnected
  member rejoinable. `leave` closes the run for everyone; `stop` closes every open run.
- `observeWorldOutcome(runId, phaseId, outcomeId)` completes the current phase once `beforeComplete` allows it, calls
  `completed` at the end and frees every member.
- `replacementSeat` and `replace` let the leader fill a lapsed seat with a grouped newcomer at a safe checkpoint. Member
  events arriving during the replacement are deferred and replayed after it settles.
- `restore`, `release`, `retireSettled`, `memberUserIds`, `activeUserIds`, `openRunIds`, `runs`, `runForUser` and
  `project` expose and recover runs for your host.

Keep admission rules, roles, reward plans, feedback copy, saved row schemas and native teleports in the game.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/party-run.verify.luau`

See also the [run](../../src/core/quest/run.verify.luau), [claims](../../src/core/quest/claims.verify.luau).

**Invariants**
- A member belongs to at most one open run, and a departed member is never projected to or restored into it.
- A phase never completes while `beforeComplete` refuses it, and `completed` runs once per run.
- A replacement never commits at a stale revision, and events arriving during it are applied after it settles.
- A finished run is retired only when no seat may still reconnect and the host reports nothing pending.

## roblox-party

Apply immutable party membership through an atomic store.

[roblox-party.luau](../../examples/snippets/roblox-party.luau) begins with its requires:
```luau
local Membership = require("@play/src/core/social/membership")
local Party = require("@play/src/roblox/party")
```

Configure the party host with your membership rules and schema, mount it over your atomic store port and open, invite and read one party, as in [roblox-party.luau](../../examples/snippets/roblox-party.luau):
```luau
local host = Party.party({ core = core, schemaVersion = 2, maxText = 128 })
local mounted = host.mount({ store = store, keyForParty = keyForParty, readMembership = readMembership })
local parties = assert(mounted.service, mounted.reason)
local opened = parties.open({ partyId = "party-1", realmId = "realm", founderId = "player-1", at = 0 })
assert(opened.ok and not opened.replayed)
local invited = parties.invite({
	partyId = "party-1",
	accountId = "player-2",
	invitedBy = "player-1",
	targetRealmId = "realm",
	at = 1,
})
assert(invited.ok and writes == 2)
local read = parties.read("party-1")
assert(read.ok and read.found and writes == 2)
```

**State shape.** `PartyOutcome` and `MountResult` distinguish accepted/readback/refused results over configured
membership state.

**Operations.** Signatures: [party](../api-signatures.md#robloxparty).

**Required host operations.** Inject the [kernel store port](kernel-storage.md#kernel-store), key builder, membership reader and
exact schema. The port supplies fresh reads and atomic updates through the kernel Result envelope. Reads do not invoke
an update callback. Pass the configured membership rules directly; their method ports are read-only.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/party.verify.luau --name "retries pure transforms and refuses old schemas without rewriting them"`

**Invariants.** Retried transforms do not leak captured results. Foreign schema and mismatched readback refuse. Creation
and updates compare the complete detached record, including fields beyond its clock. No-write replays confirm that exact
snapshot through the real reader before granting authority. Known absence comes from a successful fresh read; a
speculative callback cannot prove it.
