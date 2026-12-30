# Play

Reusable game systems for Roblox, written in strict Luau.

Play is the gameplay layer under a game of any genre. It covers quests, inventory and equipment,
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
| Characters | Account and character leases, creation, naming, zone admission that seeds profiles from committed characters, deletion with a restorable tombstone ledger, retirement, rosters, a roster lobby that admits, creates, deletes and departs characters with a one-call persistence assembly, roster selection and catalog retirement, routing between places | [`identity`](docs/api/identity.md#identity), [`character`](docs/api/characters.md#character), [`character-creation`](docs/api/roblox-character-lifecycle.md#roblox-character-creation), [`character-profile-admission`](docs/api/roblox-character-entry.md#roblox-character-profile-admission), [`character-deletion`](docs/api/roblox-character-lifecycle.md#roblox-character-deletion), [`roster-lobby`](docs/api/roblox-lobby.md#roblox-roster-lobby), [`roster-lobby-assembly`](docs/api/roblox-lobby.md#roblox-roster-lobby-assembly) |
| Progression | Levels and XP, talents and ranks with typed role lookup, action bar, consumables, reputation, seasons, recovery, bind and hearth, settlement of pending grants, fingerprinted transaction receipts | [`progression`](docs/api/progression.md#progression) |
| Quests | Journal, objectives, counters, claims, markers, lifecycle and runs | [`quest`](docs/api/quests.md#quest) |
| Items | Stacks, equipment slots, carried cargo | [`inventory`](docs/api/items.md#inventory) |
| Loot | Roll tables and loot decisions | [`loot`](docs/api/items.md#loot) |
| Matches | Saved turn-based matches: request receipts, revision and seat checks, clock skew and per-kind turn deadlines; party reservations, claims and reconnects for one shared regional server | [`match`](docs/api/match.md#match) |
| Economy | Player trade with receipts, mail with attachments, order book market with wallets and conservation, vendors, work orders, bank vaults with a banker panel | [`trade`](docs/api/economy.md#trade), [`mail`](docs/api/economy.md#mail), [`market`](docs/api/economy.md#market), [`vendors`](docs/api/economy.md#vendors), [`orders`](docs/api/professions.md#orders), [`bank`](docs/api/items.md#bank) |
| Professions | Skills, gathering, harvest, fishing, crafting sessions, recipes | [`professions`](docs/api/professions.md#professions), [`craft`](docs/api/items.md#craft) |
| Combat | Threat tables and contribution, legal targets with target cycling, cast queues, contact resolution, hit resolution (miss curve, crits, dodge, parry, block, weapon skill) with keyed rolls, timed effects, crowd control with diminishing returns | [`threat`](docs/api/actors.md#threat), [`cast`](docs/api/abilities.md#cast), [`combat`](docs/api/combat.md#combat), [`effects`](docs/api/abilities.md#effects), [`control`](docs/api/abilities.md#control) |
| Actors | Hostile leash and pursuit timeouts, evade home, level-scaled aggro radius, alert windows, pack support, respawn timers and returning-player grace | [`actors`](docs/api/actors.md#actors) |
| Instances | Party runs through group instances with admission, wipes, rejoin windows, leader succession, seat replacement, restore and retirement, over the run core and reserved-server claims | [`party-run`](docs/api/roblox-party.md#roblox-party-run), [`quest`](docs/api/quests.md#quest) |
| Social | Groups, parties, proximity-based XP and contribution sharing, fellowships, warbands, formations, membership, guild bank, guild home, guild ledger, allies, notes, chronicle | [`social`](docs/api/social.md#social) |
| Communication | Chat channels, scheduled world events with watches | [`chat`](docs/api/social.md#chat), [`events`](docs/api/quests.md#events) |
| Death | Release timing, respawn choice, ally revive windows, experience debt with echo recovery, authored recovery places and forward posts | [`death`](docs/api/actors.md#death) |
| Stats | Configured stat keys, gear contribution with slot rules, base and effect layers, level-tier soft and hard caps, maximum health, armor mitigation, derived values and gated defensive chances | [`stats`](docs/api/abilities.md#stats) |
| Dialogue | NPC conversations with pages and rewards, per-actor sessions with speaker reach, host offers for services and quests, one-send client choices | [`dialogue`](docs/api/social.md#dialogue) |
| World | Map geometry, coordinates, exploration, viewports and map updates | [`map`](docs/api/world.md#map) |
| Motion | Gait choice without flicker, action timing, clip blending with procedural layers and two-bone reach | [`motion`](docs/api/world.md#motion) |
| Networking | Rate limits, bounded payload graphs, aggregate remote admission with handler lanes and deduplicated refusal notices | [`net`](docs/api/persistence.md#net), [`remote-admission`](docs/api/roblox-remote.md#roblox-remote-admission) |
| Persistence | Profile sessions with renewal and drain, session locks, record stores, store hosts, generic typed event logs, durable profile transactions with conditional rollback, zone records with batched writes and an event-id journal | [`persistence`](docs/api/persistence.md#persistence), [`profile-sessions`](docs/api/roblox-sessions.md#roblox-profile-sessions), [`event-log`](docs/api/kernel-content.md#kernel-event-log), [`profile-transaction`](docs/api/roblox-profile-transactions.md#roblox-profile-transaction), [`zone-store-host`](docs/api/roblox-storage.md#roblox-zone-store-host) |

Every family lives at `src/core/<family>` and exports an `API` type with its components.

The Roblox layer at `src/roblox/<adapter>` binds those rules to the engine over supplied operations:

| Area | Adapters |
| --- | --- |
| Storage | `data-store`, `persistence/store`, `profile-sessions`, `profile-transaction`, `profile-transfer`, `leased-record-session`, `quest-durability`, `zone-store-host` |
| Network | `remote-events`, `remote-admission`, `messaging`, `movement-intake`, `movement-sender` |
| Characters | `character-admission`, `character-profile-admission`, `character-creation`, `character-deletion`, `roster-lobby`, `roster-lobby-assembly`, `travel-placement` |
| Input and camera | `input-profile`, `input-bindings`, `input-contexts`, `thumbstick`, `target-selection`, [`camera`](src/roblox/camera.luau), `conversation-camera` |
| Presentation | `nameplates`, `screen-labels`, `contact-markers`, `cue-playback`, `cue-mixer`, [`hit-pause`](src/roblox/hit-pause.luau), `equipment-rig`, `equipment-queue`, `npc-motion` |
| Economy | `inventory`, `consumables`, `professions`, `trade`, `mail`, `market`, `market-settlement`, `market-profile-wallet`, `bank`, `guild-bank` |
| Social | `chat`, `party`, `party-run`, `social-host`, `social-panel`, `social-party`, `social-fellowship`, `social-warband`, `social-formation`, `social-notes`, `social-whispers`, `social-records` |

Each adapter has a section named `roblox-<adapter>` in the [API reference](docs/api.md). See [host operations](docs/api.md#host-operations).

The kernel at `src/kernel` holds the primitives everything else shares: value admission,
codecs, content schemas, result envelopes, leases and atomic stores.

## Example

A threat table that decides which actor an enemy attacks, from [threat.luau](examples/snippets/threat.luau):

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

Rules take state and return new state. Nothing touches the engine, and an impossible request
comes back as a refusal rather than a crash. Most operations leave the state you pass unchanged.
A few edit a table their caller owns in place, such as `chat.channels.trim`, the `match.inbox`
operations `reserve` and `project`, and the per-frame tracker `motion.locomotion` `settle` and `step`.
The
[API reference](docs/api.md) shows the same pattern for every family, with the returns and
refusals of each call.

## How it fits together

| Surface | Purpose |
| --- | --- |
| `src/kernel` | Shared values, results, codecs, leases and atomic store contracts. |
| `src/core/<family>` | Configured rules and engine-independent coordinators. Each entry exports an `API` type and component aliases. |
| `src/roblox/<adapter>` | Typed Roblox adapters over supplied operations. |
| `examples/world` | The MMORPG example: a runnable server and three simulated clients with an optional Compose and Facet UI. |
| `examples/<name>` | One runnable walkthrough per genre or task, listed in the [example index](examples/README.md); `examples/snippets` backs the API fragments. |
| `tools/fixtures` | Deterministic fixtures for verification. Exclude this surface from shipped runtime trees. |

Verification uses Verify's simulated Instances, signals and virtual scheduler.
The fixtures configure Play rules and storage faults; they do not implement an engine.
Advancing time delivers due work at that simulated frame, including delayed wakeups.

Import only the public entries. Keep authoritative state transitions on the server.
[Architecture](docs/architecture.md) explains the boundaries between the layers.

## Install

Play installs with Lute's package manager, `lute pkg`, and needs Lute `1.0.1-nightly.20261120` or newer.
[Rokit](https://github.com/rojo-rbx/rokit) is a toolchain manager: it installs the tool versions that a `rokit.toml` pins.
This repository pins Lute in [rokit.toml](rokit.toml) as `luau-lang/lute@1.0.1-nightly.20261120`.
Put the same entry under `[tools]` in your own `rokit.toml` and run `rokit install`.
Put Rokit's `bin` directory on `PATH` before you run `lute`.
Add Play to your `pkg.luau`, pinned to an exact commit.
The manifest fragment `consumer-manifest` is a template, so the [snippet check](docs/validation.md#documented-fragments) does not run it:

```luau
return {
	package = {
		dependencies = {
			play = { sourceKind = "github", source = "https://github.com/voidmeld/play", rev = "<commit>" },
		},
	},
}
```

Run `lute pkg install --vendor`, commit `pkg.lock.luau` and ignore `.lpm/`.
Alias the vendored copy in a `.config.luau` at the root of your repository.
The whole file is `return { luau = { aliases = { play = "./.lpm/play@<commit>" } } }`.
Then `require("@play/src/core/threat")` loads the threat family.

The package ships `src`, `tools/fixtures`, `docs`, `examples`, the consumer skill, `README.md`,
`CHANGELOG.md` and `LICENSE`. It ships no `*.verify.luau` specification; [pkg.luau](pkg.luau) lists the files.
`tools/fixtures/engine.luau` requires `@verify/src/roblox`, so a consumer that
uses it also installs [Verify](https://github.com/voidmeld/verify) under the `verify` alias.

The shipped examples run from the installed copy, for example
`lute run .lpm/play@<commit>/examples/turns/run.luau`. Three need development dependencies that
the package does not install, and fail there with `@verify is not a valid alias`:

| Example | Needs |
| --- | --- |
| `examples/world` | Verify, Compose and Facet |
| `examples/character-leases` | Verify |
| `examples/snippets/roblox-profile-sessions.luau` | Verify |

Run those three from a checkout of this repository after [tool setup](docs/quickstart.md#prepare-the-tools).

A Roblox place maps the vendored `src` with Rojo and requires it by instance path.
[Adoption](docs/adoption.md#distribute-to-roblox) gives the mapping, the require form for each
context and the boundary to choose. After a pin change, run the specifications of the consumers you changed.
The consumer skill installs at `.lpm/play@<commit>/.agents/skills/play/SKILL.md`.

## Documentation

| Task | Document |
| --- | --- |
| Run the server and client UI demo | [MMORPG example](docs/examples/mmorpg.md) |
| Run the first fixture | [Quickstart](docs/quickstart.md) |
| Choose families and assemble a game | [Build a game with Play](docs/spine.md) |
| Find public calls, returns and failures | [API reference](docs/api.md) and its generated [signatures](docs/api-signatures.md) |
| Map Play into a Roblox place and require it | [Distribution](docs/adoption.md#distribute-to-roblox) |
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
