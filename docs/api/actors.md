# Actors, threat and death

[API reference](../api.md) · [Signatures](../api-signatures.md)

## actors

[actors.luau](../../examples/snippets/actors.luau) begins with its require:
```luau
local Actors = require("@play/src/core/actors")
```

Configure the leash rules with your tuning, restart pursuit at the attacker, read each frame's verdict and walk the actor home when the leash breaks, as in [actors.luau](../../examples/snippets/actors.luau):
```luau
local leash = Actors.leash.rules({
	pursuitTimeoutSec = 6,
	strayMultiplier = 2,
	unreachableSec = 4,
	evadeSpeedMultiplier = 2,
})
local pursuit = leash.engage({ x = 5, z = 0 })
local chasing, verdict = leash.pursue(pursuit, watch, 1)
assert(verdict == "hold" and chasing.idleSec == 1)
watch.position = { x = 31, z = 0 }
local _, broken = leash.pursue(chasing, watch, 1)
assert(broken == "leash")
local home, arrived = leash.evade(watch.position, origin, 8, 1)
assert(home.x == 15 and not arrived)
```

### Compose actor groups

Compile a closed itinerary once with `local sample = actors.circuit.compile(stops, speed)`. Each stop has a planar
`point` and a nonnegative `wait`. Call `sample(time)` with an elapsed clock in the same units as the waits. The result
gives the position, departing stop index and whether the group is resting. The return leg closes the cycle. Pausing the
supplied clock pauses movement.

| Example | Adopter decision |
| --- | --- |
| [Resident](../../examples/resident-route/run.luau) | Map resting stops to idle and work activities. |
| [Dungeon patrol](../../examples/dungeon-patrol/run.luau) | Interrupt the loop outside its leash and resume at the post after arrival. |
| [Herd](../../examples/wildlife-herd/run.luau) | Select speed and member spacing from danger and distance to the grazing area. |
| [Guard posts](../../examples/guard-patrol/run.luau) | Offset the relief guard’s clock by half a rotation. |
| [Caravan](../../examples/caravan/run.luau) | Follow connected roads and place escorts behind the wagon on each flank. |

Pass horizontal waypoints and a distance to `route.pointAt` to sample a route. Use `route.nearestS` to resume from an
observed position.

Call `group.advance(path, distance, speed, elapsed)` and retain the returned distance for the next tick. Pass its anchor
and unit heading to `group.slot(anchor, heading, forward, lateral)` for each member. Your offsets define the formation.
See the [guard patrol](../../examples/guard-patrol/run.luau).

For optional behaviour, pass an ordered list of `(group, elapsed) -> ()` functions to `group.update`. Each policy
observes the previous policy’s changes. Policies can advance or pause a group’s clock. A host can use the same interface
for scouting, support or reinforcement.

Call `engagement.step(groups, policy)` with a dense ordered list. Supply side and eligibility readers and a resolver.
Each group pairs with the first eligible opposing group still available. All pairs are selected before resolution. The
return value counts resolved pairs. The adopter owns support, retreat, replenishment and other group updates. See the
[two-sided skirmish](../../examples/skirmish/run.luau).

Use `engagement.assignTargets(attackers, rivals, range, across, lateralWeight)` for individual target assignment. Supply
dense rosters with unique member IDs, planar positions and optional current target IDs. Reach is exclusive. Reachable
reciprocal or existing engagements receive priority up to the fair share per rival. Remaining attackers prefer nearer,
less crowded rivals, with an optional lateral distance penalty. Results map attacker IDs to rival IDs and omit attackers
outside reach. Inputs retain their order.

The leash, aggro and respawn rules cover how far a spawn notices a player by level difference and how long it warns
before it attacks. They cover when a chase breaks off and the enemy walks home, when a defeated spawn returns and how
long it spares the player who just cleared it. The game supplies every tuning value and every content lookup. Play owns
the arithmetic and the order of checks.

**State shape.** `LeashConfig` sets `pursuitTimeoutSec` (how long a chase may go without fresh pressure),
`strayMultiplier` (how far past the aggro radius the target may stray from the engage point before that timeout counts),
`unreachableSec` and `evadeSpeedMultiplier`. A `LeashPursuit` holds the running `idleSec`, `unreachableSec` and the
engage `anchor`. A `LeashWatch` is one frame's observation: spawn `origin` and authored `radius`, current `position`,
base `aggroRadius`, `target` position, and whether the target is `unreachable` or the actor is `fleeing`. `pursue`
returns the next `LeashPursuit` and a `LeashVerdict`: `hold`, `leash`, `unreachable` or `timeout`.

`AggroConfig` holds a level `AggroCurve` (`perLevel` fraction of the base radius per level of difference, clamped
between `minFraction` and `maxFraction` of the base). An `AggroAlert` is a pending notice for one `actorId` with
`remainingSec` and `totalSec`. `peer` reads members through an `AggroView` that returns the id, pack, position and
whether the member can help, so it works over any actor record without copying it.

`RespawnConfig` sets the default `delayTicks` and the returning-player `graceSec`. A `RespawnGrace` names the spared
`actorId` and its `remainingSec`.

**Operations.** Signatures: [aggro](../api-signatures.md#coreactorsaggro), [leash](../api-signatures.md#coreactorsleash),
[respawn](../api-signatures.md#coreactorsrespawn).

**Required host operations.** None; the game owns actor records, ticks and side effects. Each frame it calls `pursue`
for engaged actors and starts an evade on any verdict other than `hold`; `evade` then returns the next planar position
home and whether the actor arrived, where the game restores health and clears threat. Call `engage` whenever fresh
threat lands so the pursuit clock restarts at the attacker. Use `reach` for a broad-phase query and `radius` for the
exact notice test, and `alert` and `advance` for warn-then-attack enemies. On defeat, store `at(defeatTick, authored)`;
on each tick, `due` says when to respawn, `grace(killerId)` spares the last killer, and `hold` keeps that grace only
while the game says the player is alive and inside the leash. Feed `inside` to the [threat table](#threat)'s
`insideLeash` candidate flag so leash pruning and pursuit agree. Content gates such as safe zones, quest-dormant spawns,
encounter phases and faction rules stay in the game and decide what it passes in.

**Runnable example.** `lute run tools/gate.luau --file src/core/actors/leash.verify.luau --name "times out a target that kites far from the engage point without fresh pressure"`

See also the [aggro](../../src/core/actors/aggro.verify.luau), [respawn](../../src/core/actors/respawn.verify.luau).

**Invariants.** A point on the leash rim is inside. A missing, zero or non-finite authored leash means unleashed. Leash
breaks win over unreachable breaks, which win over pursuit timeouts; a fleeing actor keeps its pursuit clock still.
Every scaled aggro radius stays within `reach` of its base, a non-positive base never notices anyone, and nonsense
levels read as level one. An alert fires exactly once. Pack support scans members in sorted id order and never returns
the asking member. Respawn falls back to the configured delay for missing or nonsense authored delays, and grace ends
the moment the game reports it no longer holds. These rules refuse malformed configuration at construction, are pure and
keep no state.

## threat

Select threat targets and freeze combat contribution eligibility at encounter end.

**State shape.** `table.State = { threat: { [string]: number }, targetActorId: string }`; contribution records hold
effective credit, presence and an encounter-end character snapshot.

**Operations.** Signatures: [contribution](../api-signatures.md#corethreatcontribution),
[table](../api-signatures.md#corethreattable).

**Required host operations.** Supply takeover/taunt tuning, eligible/alive/leash/melee observations, categories, radii
and deadlines. The host installs state, drives pursuit and persists rewards.

**Runnable example.** `lute run tools/gate.luau --file src/core/threat/contribution.verify.luau --name "credits only effective contested actions against an eligible relation"`

**Invariants.** Takeover requires exceeding the threshold. Ties use actor identity. Taunts exceed the current maximum.
Encounter-end eligibility cannot change with later movement or replacement.

## death

Decide what happens after a defeat: when release opens, where the character wakes, whether a party member may revive it,
and how much experience the defeat costs until the character walks back to its echo.

The death record itself (generation, phase, corpse, anchor and declared cost) is [progression recovery](progression.md#progression);
bind and hearth return is [progression hearth](progression.md#progression). This family supplies the rules around them.

[death.luau](../../examples/snippets/death.luau) begins with its require:
```luau
local Death = require("@play/src/core/death")
```

Configure release, revive and debt, stamp the defeat, gate recovery on the hold, charge the debt and apply the chosen release outcome, as in [death.luau](../../examples/snippets/death.luau):
```luau
local release = Death.release.release({ holdSec = 3 })
local revive = Death.revive.revive({ windowSec = 60, nearbyRange = 80, reach = 12, healthFraction = 0.25 })
local debt = Death.debt.debt({ startLevel = 10, slice = 0.1 })
local deadAt = assert(release.nextPendingAt(true, false, nil, 100))
assert(not release.canRecover(0, true, deadAt, 102, release.delaySec(1)))
assert(release.canRecover(0, true, deadAt, 103, release.delaySec(1)))
local owed = debt.amount(12, 12400, xpForLevel)
assert(owed == 100 and debt.floor(12, 12050, -owed, xpForLevel) == 12000)
local outcome = release.choose("bind", { anchor = point(0, 0), corpse = echo, bind = point(200, 50) })
assert(outcome.target.x == 200 and outcome.clearsEcho and outcome.debt == "forgive")
```

**State shape.** `ReleaseConfig` sets the minimum time a defeated character stays down. `ReleaseChoice` names how the
character returns: `anchor` (the saved recovery anchor), `release` (the release point), `post` (a forward post), `bind`
(the bound hearth point) or `revive` (in place, by an ally). `ReleasePoints` holds the candidate points and
`ReleaseOutcome` is the chosen target with the revive flag, whether the echo clears, and a `ReleaseDebtAction` (`keep`,
`restore` or `forgive`). `ReleaseResetState` describes a player-initiated reset request. `ReviveConfig` sets the wait
window, the nearby range that lets a defeated character wait, the reach a reviver must be within and the share of health
a revive restores. `ReviveClaim` is one revive attempt, `ReviveRefusal` its ordered refusals, `ReviveAlly` a party
member view and `ReviveWindow` an open wait tied to a defeat generation. `DebtConfig` sets the first level that pays
experience debt and the slice of the level span it costs. `PlacesConfig` supplies authored recovery places per zone, an
optional arrival hub per zone, forward posts per faction and the zone order. `PlacesOffer` is a recovery choice offered
on the death screen and `PlacesBeacon` a contested point whose holder unlocks a forward post.

**Operations.** Signatures: [release](../api-signatures.md#coredeathrelease), [revive](../api-signatures.md#coredeathrevive),
[debt](../api-signatures.md#coredeathdebt), [places](../api-signatures.md#coredeathplaces).

**Required host operations.** Record each defeat with `progression.recovery.die` and persist its anchor before offering
release. Feed body and actor observations to `release.nextPendingAt` to stamp the defeat moment, and gate a requested
release on `release.canRecover` with `release.delaySec(authored)`. Convert engine deaths and reset requests to exact
lethal damage with `lethalForEngineDeath` and `lethalForReset` so the authoritative actor dies once. On release, pass
the candidate points to `release.choose` and apply its outcome: place the character at `target`, restore
`revive.health(maxHp)` when `revive` is true, clear the echo when asked, and keep, restore or forgive the experience
debt. Compute the debt with `debt.amount` against your level curve, charge it with `debt.floor`, and settle it when
`debt.settles` reports the living character is back within reach of the echo. For ally revive, offer a wait only when
`revive.allyNearby` holds, store `revive.open(generation, now)`, and check `revive.refusal` with
`windowOpen = revive.isOpen(window, generation, now)` before reviving. For recovery places, supply the placed point
positions to `places.pick`, the faction and beacon holders to `places.offers`, and resolve the player's choice with
`places.resolve`. Text, prompts and telemetry stay in the game.

**Runnable example.** `lute run tools/gate.luau --file src/core/death/release.verify.luau --name "forgives the debt and clears the echo only when a bind point exists"`

See also the [revive specification](../../src/core/death/revive.verify.luau),
[debt specification](../../src/core/death/debt.verify.luau), [places specification](../../src/core/death/places.verify.luau).

**Invariants.** A defeated character stays down for at least the configured hold. Engine deaths and resets of a living
actor deal exactly its remaining health; a planned body refresh and a dead actor deal none. Revive refusals come in a
fixed order: self, not defeated, no window, reviver down, not allied, out of reach. Empty or non-string party identities
never match. A wait window belongs to one defeat generation and closes at its deadline. Debt never takes a character
below its level floor and is zero below the starting level. A forward post is offered only beside the camp, and only
while the faction holds the beacon nearest the fall (or any beacon from a keep). A missing choice resolves to the camp.
A malformed place configuration refuses at construction.
