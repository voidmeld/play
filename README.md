# Play

Reusable game systems for Roblox, written in strict Luau.

Play is the gameplay layer under a persistent game of any genre. It covers quests, inventory and equipment,
loot, trade, mail, an auction market, a bank, guilds and parties, NPC dialogue, stats, levels and talents.
It also covers professions and crafting, threat and targeting, enemy leash, aggro and respawn, combat effects, chat, the world map,
and the persistence that keeps all of it safe across servers. Every rule is a pure Luau
function with no engine dependency, so it runs and is tested without Roblox Studio.
A matching set of Roblox adapters binds those rules to DataStores, remotes, characters
and input.

Play has no content of its own: no quests, items, zones or classes. Your game supplies the
data and the server authority; Play applies the rules and returns new state or a refusal.

Start from a [genre example](docs/spine.md). The [MMORPG example](docs/examples/mmorpg.md) runs one server and three
client screens with saved characters, inventory, quests, combat, crafting, market, trade and chat.
The client UI uses Compose and Facet as example-only dependencies. Play's runtime stays UI independent.

```console
lute run examples/world/run.luau
```

After [tool setup](docs/quickstart.md#prepare-the-tools), this command runs the complete headless
tour in Verify's simulator and saves UI trees and committed state under `.lute/tmp/world-demo`.
For one small pure-rules fixture, follow the [quickstart](docs/quickstart.md).

## What is inside

| Family | Systems | Entry |
| --- | --- | --- |
| Characters | Account and character leases, creation, naming, zone admission that seeds profiles from committed characters, deletion with a restorable tombstone ledger, retirement, rosters, a roster lobby that admits, creates, deletes and departs characters with a one-call persistence assembly, roster selection and catalog retirement, routing between places | [`identity`](docs/api.md#identity), [`character`](docs/api.md#character), [`character-creation`](docs/api.md#roblox-character-creation), [`character-profile-admission`](docs/api.md#roblox-character-profile-admission), [`character-deletion`](docs/api.md#roblox-character-deletion), [`roster-lobby`](docs/api.md#roblox-roster-lobby), [`roster-lobby-assembly`](docs/api.md#roblox-roster-lobby-assembly) |
| Progression | Levels and XP, talents and ranks with typed role lookup, action bar, consumables, reputation, seasons, recovery, bind and hearth, settlement of pending grants, fingerprinted transaction receipts | [`progression`](docs/api.md#progression) |
| Quests | Journal, objectives, counters, claims, markers, lifecycle and runs | [`quest`](docs/api.md#quest) |
| Items | Stacks, equipment slots, carried cargo | [`inventory`](docs/api.md#inventory) |
| Loot | Roll tables and loot decisions | [`loot`](docs/api.md#loot) |
| Matches | Saved turn-based matches: request receipts, revision and seat checks, clock skew and per-kind turn deadlines | [`match`](docs/api.md#match) |
| Economy | Player trade with receipts, mail with attachments, order book market with wallets and conservation, vendors, work orders, bank vaults with a banker panel | [`trade`](docs/api.md#trade), [`mail`](docs/api.md#mail), [`market`](docs/api.md#market), [`vendors`](docs/api.md#vendors), [`orders`](docs/api.md#orders), [`bank`](docs/api.md#bank) |
| Professions | Skills, gathering, harvest, fishing, crafting sessions, recipes | [`professions`](docs/api.md#professions), [`craft`](docs/api.md#craft) |
| Combat | Threat tables and contribution, cast queues, contact resolution, hit resolution (miss curve, crits, dodge, parry, block, weapon skill) with keyed rolls, timed effects, crowd control with diminishing returns | [`threat`](docs/api.md#threat), [`cast`](docs/api.md#cast), [`combat`](docs/api.md#combat), [`effects`](docs/api.md#effects), [`control`](docs/api.md#control) |
| Actors | Hostile leash and pursuit timeouts, evade home, level-scaled aggro radius, alert windows, pack support, respawn timers and returning-player grace | [`actors`](docs/api.md#actors) |
| Instances | Party runs through group instances with admission, wipes, rejoin windows, leader succession, seat replacement, restore and retirement, over the run core and reserved-server claims | [`party-run`](docs/api.md#roblox-party-run), [`quest`](docs/api.md#quest) |
| Social | Groups, parties, proximity-based XP and contribution sharing, fellowships, warbands, formations, membership, guild bank, guild home, guild ledger, allies, notes, chronicle | [`social`](docs/api.md#social) |
| Communication | Chat channels, scheduled world events with watches | [`chat`](docs/api.md#chat), [`events`](docs/api.md#events) |
| Death | Release timing, respawn choice, ally revive windows, experience debt with echo recovery, authored recovery places and forward posts | [`death`](docs/api.md#death) |
| Stats | Configured stat keys, gear contribution with slot rules, base and effect layers, level-tier soft and hard caps, maximum health, armor mitigation, derived values and gated defensive chances | [`stats`](docs/api.md#stats) |
| Dialogue | NPC conversations with pages and rewards, per-actor sessions with speaker reach, host offers for services and quests, one-send client choices | [`dialogue`](docs/api.md#dialogue) |
| World | Map geometry, coordinates, exploration, viewports and map updates | [`map`](docs/api.md#map) |
| Networking | Rate limits, bounded payload graphs, aggregate remote admission with handler lanes and deduplicated refusal notices | [`net`](docs/api.md#net), [`remote-admission`](docs/api.md#roblox-remote-admission) |
| Persistence | Profile sessions, session locks, record stores, store hosts, generic typed event logs, durable profile transactions with conditional rollback | [`persistence`](docs/api.md#persistence), [`event-log`](docs/api.md#kernel-event-log), [`profile-transaction`](docs/api.md#roblox-profile-transaction) |

Every family lives at `src/core/<family>` and exports an `API` type with its components.

The Roblox layer at `src/roblox/<adapter>` binds those rules to the engine. It covers DataStore
sessions and profile transfer, remote events, character admission, character creation with its account repository, character deletion and restore, the roster lobby, travel placement,
movement intake and sending, equipment rigs, input profiles and bindings, thumbstick.
It also covers target selection, [camera framing for multiple subjects](src/roblox/camera.luau) and melee encounters, [hit pause and flash](src/roblox/hit-pause.luau), screen labels, cue playback, chat, party and social hosts, party runs through group instances. It also binds trade with its
remote mount and viewer panel, mail with its inbox store and viewer panel,
market settlement with its order book store, the personal bank with its viewer panel, and the guild bank with its store. See [host operations](docs/api.md#host-operations).

The kernel at `src/kernel` holds the primitives everything else shares: value admission,
codecs, result envelopes, leases and atomic stores.

## Example

A threat table that decides which actor an enemy attacks:

```luau
local Threat = require("@play/src/core/threat")

local rules = Threat.table.rules({ meleeTakeover = 1.1, rangedTakeover = 1.3, tauntLead = 1 })
local state = Threat.table.empty()

local nextState, firstTarget = rules.add(state, "actor-a", 10, true)
state = nextState
assert(firstTarget)

state = rules.taunt(state, "actor-b")
assert(state.targetActorId == "actor-b")
```

Rules take state and return new state. Nothing is mutated, nothing touches the engine, and
an impossible request comes back as a refusal rather than a crash. The
[API reference](docs/api.md) shows the same pattern for every family, with the returns and
refusals of each call.

## How it fits together

| Surface | Purpose |
| --- | --- |
| `src/kernel` | Shared values, results, codecs, leases and atomic store contracts. |
| `src/core/<family>` | Configured rules and engine-independent coordinators. Each entry exports an `API` type and component aliases. |
| `src/roblox/<adapter>` | Typed Roblox adapters over supplied operations. |
| `examples/world` | The MMORPG example: a runnable server and three simulated clients with an optional Compose and Facet UI. |
| `tools/fixtures` | Deterministic fixtures for verification. Exclude this surface from shipped runtime trees. |

Verification uses Verify's simulated Instances, signals and virtual scheduler.
The fixtures configure Play rules and storage faults; they do not implement an engine.
Advancing time delivers due work at that simulated frame, including delayed wakeups.

Import only the public entries. Keep authoritative state transitions on the server.
[Architecture](docs/architecture.md) explains the boundaries between the layers.

## Install

Play installs with Lute's package manager, `lute pkg`, and needs Lute `1.0.1-nightly.20261120`
or newer. Add it to your `pkg.luau`, pinned to an exact commit:

```luau
return {
	package = {
		dependencies = {
			play = { sourceKind = "github", source = "https://github.com/voidmeld/play", rev = "<commit>" },
		},
	},
}
```

Run `lute pkg install --vendor`, commit `pkg.lock.luau` and ignore `.lpm/`. Alias the vendored
copy in `.config.luau` with `play = "./.lpm/play@<commit>"`, then
`require("@play/src/core/threat")`. The package ships `src` and `tools/fixtures` without
specifications. `tools/fixtures/engine.luau` requires `@verify/src/roblox`, so a consumer that
uses it also installs [Verify](https://github.com/voidmeld/verify) under the `verify` alias.
[Adoption](docs/adoption.md) walks through choosing a boundary. After a pin change, run the
specifications of the consumers you changed.
The consumer skill installs at `.lpm/play@<commit>/.agents/skills/play/SKILL.md`.

## Documentation

| Task | Document |
| --- | --- |
| Run the server and client UI demo | [MMORPG example](docs/examples/mmorpg.md) |
| Run the first fixture | [Quickstart](docs/quickstart.md) |
| Assemble a game from an example | [Genre examples](docs/spine.md) |
| Find public calls, returns and failures | [API reference](docs/api.md) |
| Bind storage, clocks and native resources | [Host operations](docs/api.md#host-operations) |
| Choose a reusable boundary and pin a consumer | [Adoption](docs/adoption.md) |
| Understand library boundaries | [Architecture](docs/architecture.md) |
| Set up tools or diagnose checks | [Validation](docs/validation.md) |
| Change this repository | [Maintainer guide](AGENTS.md) and [contributing](CONTRIBUTING.md) |

## Compatibility

The supported unit is an exact commit. The package version in `pkg.luau` follows
[semantic versioning](https://semver.org) at `0.x`, so a minor release may change a contract;
[CHANGELOG.md](CHANGELOG.md) records releases. Play supports Lute `1.0.1-nightly.20261120`.
Exported declarations, refusal meanings and saved schemas are contracts. A contract changes
together with its consumers. Internal helpers and verification fixtures are not public APIs.

## License

Play is [MIT licensed](LICENSE). Its development dependencies (Verify for specifications,
Compose and Facet for the example UI) are declared in [pkg.luau](pkg.luau) and locked in
[pkg.lock.luau](pkg.lock.luau).
