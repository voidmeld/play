# Combat

[API reference](../api.md) · [Signatures](../api-signatures.md)

## combat

The combat family has three components. `targeting` decides who may be selected and attacked; see
[Targeting](#targeting). `contact` decides whether an attack connects at all: admit an immutable attack snapshot,
reserve one contact after anticipation, recheck current custody and spatial evidence, and retain recovery until its
deadline. `hits` decides what a connecting attack does: whether it misses, crits, is dodged, parried or blocked, and
whether the attacker's weapon skill improves. Import `src/core/combat/contact` and use `configure(config)`, or
`src/core/combat/hits` and use `rules(config)`. Cast retry windows remain a separate [cast](abilities.md#cast) concern.

[combat.luau](../../examples/snippets/combat.luau) begins with its requires:
```luau
local Combat = require("@play/src/core/combat")
local Contact = require("@play/src/core/combat/contact")
local Result = require("@play/src/kernel/result")
local Value = require("@play/src/kernel/value")
```

Configure contact with your payload decoder and the hit rules with your tuning, then admit a swing, reserve and resolve its contact and roll the strike, as in [combat.luau](../../examples/snippets/combat.luau):
```luau
local contact = Combat.contact.configure<<Payload>>({ copyPayload = copyPayload, epsilon = 1e-6, idLimit = 64 })
local hits = Combat.hits.rules(tuning)
local swing = Result.unwrap(contact.admit(plan))
local windup = contact.advance(swing, { tick = 11, dt = 0.25, source = source })
assert(windup.status == "contact" and windup.next ~= nil and windup.next.reserved)
local landed = contact.resolve(windup.next, observed(3))
assert(landed.status == "contact" and landed.next ~= nil and landed.next.contacted)
local miss = hits.missChance(10, 12, 48, hits.skillCap(10))
local struck = hits.strike({
	damage = swing.plan.payload.impact,
	kind = "physical",
	miss = miss,
	keys = { miss = "swing-1", crit = "swing-1" },
})
assert(struck.outcome == "crit" and struck.damage == 40)
```

### Hit resolution

Every action game with levels and gear needs the same table of chances. Players notice the moment it is unfair or
inconsistent: a miss chance that ignores level gaps, crits that differ between server and replay, a block that sometimes
runs before a dodge. `hits` owns that arithmetic and its order of checks so the authoritative simulation, client
previews, balance tools and tests share one definition.

`Config` sets the `Miss` curve (`base` chance, `perLevelAbove` for each level the defender leads, `perSkillBelowCap` for
each weapon skill point short of the cap, and a `max` ceiling), and the `Skill` progression. `Skill` takes `perLevel`
cap growth, `upFloor` minimum gain chance below the cap, and `favoredGap` that lifts a favored weapon to within that
many points of its cap. `Config` also sets the `Crit` base `chance` and a multiplier for each damage kind the game names
(for example physical and spell), and the `blockFraction` of damage a block lets through. It also sets the `flatMiss`
chance for attackers that have no weapon skill, and an optional keyed `Roll`.

A `Roll` receives a `Stream` (`miss`, `crit`, `skill`, `avoid`, `block` or `flat`) and the caller's key, and returns a
number in `[0, 1)`. The default passes the stream, a colon and the key to `hash`, as every earlier release did, so
recorded fights and tuned balance keep their outcomes. Inject a different source to share an existing roll stream or to
force outcomes in tests. Build keys from data that identifies one attack, such as tick, attacker, target, ability and
current health, so retries and replays agree.

`hash(key)` is unchanged. It passes a large number through `math.sin`, and the last digits of that result come from the
host's math library. A `hash` roll that falls very close to a chance could therefore differ between two hosts; whether
it does has not been measured. `exactHash(key)` is FNV-1a with an avalanche finalizer in exact 32-bit integer
arithmetic, divided by 2^32. It returns a number in `[0, 1)` that is identical on every host. `exactRoll(stream, key)`
is a ready `Roll` that passes the stream, a colon and the key to `exactHash`. A game opts in with `roll = exactRoll`.
Every roll then differs from the default one, so opt in before fights are recorded or balance is tuned.
Both rolls appear in [combat.luau](../../examples/snippets/combat.luau):
```luau
local keyed = table.clone(tuning)
keyed.roll = nil
assert(Combat.hits.rules(keyed).roll("crit", "swing-1") == Combat.hits.hash("crit:swing-1"))
local exact = table.clone(tuning)
exact.roll = Combat.hits.exactRoll
assert(Combat.hits.rules(exact).roll("crit", "swing-1") == Combat.hits.exactHash("crit:swing-1"))
assert(Combat.hits.rules(exact).roll("crit", "swing-1") ~= Combat.hits.rules(keyed).roll("crit", "swing-1"))
```

| Operation | Purpose |
| --- | --- |
| `skillCap(level)` | Weapon skill ceiling for a level; nonsense levels read as level one |
| `skill(stored, level, favored)` | Current skill from a stored value, clamped to `[1, cap]` and lifted for a favored weapon |
| `missChance(attackerLevel, defenderLevel, skill, cap, hitBonus?)` | Miss chance after the ceiling, less any hit bonus, never negative |
| `skillUpChance(skill, cap)` and `train(skill, cap, key)` | Gain chance and the gained value, or nil |
| `critMultiplier(kind)` | Configured multiplier; an unknown kind is a programming error |
| `strike(Strike)` | Miss roll, then crit roll, returning `StrikeResult` `{ outcome, damage }` |
| `defend(Defend)` | One avoidance roll for dodge then parry, then a block roll, returning `DefendResult` |
| `flatMiss(key)` | Flat miss test for attackers without weapon skill |

A `Strike` carries the incoming `damage`, its `kind`, an optional `miss` chance (omit it for attacks that cannot miss,
such as spells), `critBonus` added to the base chance, `crit = false` for periodic ticks, and `StrikeKeys`. A `Defend`
carries `damage`, the defender's `dodge`, `parry` and `block` chances and `DefendKeys`; read those chances from the
[stats](abilities.md#stats) sheet's `chances`. Missing, negative or non-finite chances and bonuses read as zero.

The game keeps everything that is content: which abilities count as spells, which weapon a class favors, base damage and
weapon cadence, armor and resistances (use the stats sheet's `mitigate`), threat, presentation and
side effects. It stores the skill `train` returns.
```sh
lute run tools/gate.luau --file src/core/combat/hits.verify.luau
```

The [specification](../../src/core/combat/hits.verify.luau) covers golden values of the exact hash, the default roll and
the earlier hash. It also covers skill caps and favored floors, training odds, the miss curve and ceiling, hit bonus,
roll order, crit multipliers and rounding, periodic opt-out, avoidance ordering, block fractions, flat misses and
construction refusals. A miss consumes no crit roll, a dodge or parry consumes no block roll, and rules are pure and
keep no state.

### Targeting

`targeting.rules(config)` gives the server and the client one definition of a legal target. It also ranks, cycles and
keeps a player's selection. [Threat](actors.md#threat) still chooses the target of a hostile actor.

Collect the legal candidates, step through them and check an action's own range, as in [combat.luau](../../examples/snippets/combat.luau):
```luau
local enemies = targeting.candidates(seeker, { distant, ally, near })
local firstPick = assert(targeting.press(nil, enemies, nil, 0))
local nextPick = assert(targeting.press(firstPick.cycle, enemies, firstPick.id, 1))
assert(firstPick.id == "actor-b" and nextPick.id == "actor-c")
assert(targeting.admit(seeker, distant, 20) == "target_out_of_range")
assert(targeting.admit(seeker, ally, 20) == "target_friendly")
local keptTarget, lapse = targeting.keep({}, { alive = true, valid = false, distance = 12 }, 10)
assert(keptTarget and not targeting.keep(lapse, { alive = true, valid = false, distance = 12 }, 11.5))
```

A `Subject` is what the game knows about one actor now: its offset from the source on the ground plane, whether it is
alive, ready to be fought, sheltered, in sight and attacking the source, and an optional `faction`. Compare factions in
one spelling; two actors without a faction are not friends.

| Operation | Purpose |
| --- | --- |
| `refusal(source, subject)` | Why the relation is not legal: `target_dead`, `target_not_ready`, `target_self`, `target_friendly` or `target_sheltered`, in that order. Nil means legal. |
| `admit(source, subject, rangeStuds)` | The same check, then `target_out_of_range` and `target_out_of_sight`. Run it on the server with fresh observations. |
| `measure(source, subject)` | A `Candidate` with its distance, aim, cone and hostility, for a legal or a friendly actor. |
| `candidates(source, subjects)` | The legal candidates within `rangeStuds` that are in sight. An attacker within `closeStuds` counts without sight. |
| `choices(visible)` | The hostile candidates in range, or the friendly ones when no hostile is visible, and whether one was. |
| `order(candidates)` | Ids: attackers, then those in the cone or close, then the rest. Within a group, nearer and better aimed first. |
| `press(cycle, candidates, selectedId, now)` | The next `Pick`, or nil without candidates. A new attacker interrupts the cycle. |
| `tap(choices, radius)` | The id nearest to a tap. `tapIdleShare` and `tapFriendlyShare` add that share of the radius to other actors, so an attacker wins a close call. |
| `keep(track, standing, now)` | Whether to keep the selection, and the next `Track`. |

`keep` drops a dead target at once, an invalid one after `graceSec`, and one beyond `releaseStuds` after `releaseSec`.
An unknown distance restarts the release time. Start with an empty track, and again after each new selection. Times are
seconds from one steady clock.

`targeting.nextInCycle` is the cycle that [target selection](roblox-interface.md#roblox-target-selection) also exports. A client selection grants nothing: admit the action again on the server.
```sh
lute run tools/gate.luau --file src/core/combat/targeting.lute.verify.luau
```

### Contact

Import `src/core/combat/contact` and use `configure(config)`. The combat family exposes it as `contact`.

**State and operations.** `Plan<P>` freezes source/target identities, body/content tokens, movement epochs, equipment
token, sequence, admission tick, phase durations, range and an opaque payload. `State<P>` holds that plan, elapsed time,
last clock tick, contact reservation and consumption. All returned records are immutable.

`admit(unknown)` returns the kernel result envelope. It rejects malformed records, nonfinite or negative phase/range
values and non-data payloads, copies identity and payload maps, then freezes them. The injected payload decoder
validates the adopter's schema and must return detached data without effects.

`advance(state, {tick, dt, source})` returns `waiting`, `contact`, `complete` or `cancelled` and the next pending state.
It skips the admission tick and duplicate clock delivery, rejects backwards/nonfinite clocks, checks current source
identity/liveness/control/equipment, and reserves contact at the configured epsilon boundary. A large step still
reserves only one contact. It does not invoke consequences.

`resolve(state, observation)` consumes that reservation after any intervening authoritative work. It checks both current
identities and liveness again. Invalid custody cancels; missing, blocked, malformed, negative, nonfinite or out-of-range
current distances and spatial observations miss. Only a caller-approved `spatialExempt` for identical source/target IDs
bypasses spatial evidence. It returns `contact`, `missed` or `cancelled`; a consumed contact cannot repeat. A nil next
state after contact or miss means recovery also completed during that step.

**Host contract.** No native host operations are required. Supply a finite fixed-time delta, an integer tick that never
decreases, current normalized identities, source equipment/control/liveness, target liveness, current physical distance,
current line-of-sight evidence and an explicit legality decision. IDs and tokens are opaque. Configure identity bounds,
epsilon and the payload decoder. Keep catalogs, class/realm legality, reaction prerequisites, coefficients, resource
policy, clock ownership and presentation routing local.

Install every returned state under one authoritative reducer. Resolve the reserved state against fresh observations,
install its successor, then apply at most one game consequence for a `contact` result. Commit accepted resource/cooldown
changes atomically with admission; refuse before modifying game state. Do not serialize a client-supplied frozen plan as
authority or reapply an old returned transition.

**Runnable example and invariants**
```sh
lute run tools/gate.luau --file src/core/combat/contact.verify.luau
```

The [test scene](../../tools/fixtures/combat.luau) uses the same public API with a numeric impact and opaque metadata map.
Its [specification](../../src/core/combat/contact.verify.luau) exercises admission isolation, exact/epsilon thresholds,
duplicate delivery, zero/oversized phases, single contact and recovery, invalid clocks, custody replacement, fresh
spatial refusal and explicit self-contact. Inputs remain unchanged on every refusal. These pure fixtures do not
establish animation timing, audible playback, native spatial sampling or a game's atomic resource wiring.
