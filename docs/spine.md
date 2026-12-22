# Build a game with Play

Play is a set of reusable game systems for Roblox. Each family is pure, strict
Luau with no genre built in: a game supplies its content, policy and server
authority, and Play applies the rules and the recovery. The same families back
very different games.

## Start from an example

| Genre | What it shows | Walkthrough | Run it |
| --- | --- | --- | --- |
| MMORPG | One server and three clients with saved characters, quests, combat, loot, crafting, a market, trade and chat | [MMORPG example](examples/mmorpg.md) | `lute run examples/world/run.luau` |
| Real-time strategy | Bounded orders, a per-player order rate limit, grid hotkeys and controller chords, a squad marching in formation and target assignment between two lines | [Real-time strategy example](examples/rts.md) | `lute run examples/rts/run.luau` |
| Async turn-based | A saved match with a turn deadline, a move admitted once by the player on turn, a timeout, and each player's list of matches within limits | [Async turn-based example](examples/turns.md) | `lute run examples/turns/run.luau` |
| Instanced dungeon | A party of three through dialogue, admission, stats, casts, keyed hits, effects, control, threat, death, a wipe, rejoin, leader succession, loot and shared XP | [Instanced dungeon run example](examples/dungeon-run.md) | `lute run examples/dungeon-run/run.luau` |
| Casual lobby | Join order, host succession, a ready check that expires and one that launches two teams, and quick phrases under the chat budget | [Casual lobby example](examples/casual-lobby.md) | `lute run examples/casual-lobby/run.luau` |
| Async inbox | A match record written by two servers, each player's inbox derived from it, a merged concurrent move and chat, a row repaired after a failed write and a save replayed after a lost reply | [Async inbox example](examples/async-inbox.md) | `lute run examples/async-inbox/run.luau` |
| Saved players | Two servers over one store: locked load, commit, renewal, a fenced rename with its index keys repaired after a lost reply, a delete, drain, import and migration | [Persistence example](examples/persistence.md) | `lute run examples/persistence/run.luau` |
| Client presentation | Input contexts and bindings, camera fit, name plates, gait and held action animation and pose sync over fake hosts | [Client presentation example](examples/client-presentation.md) | `lute run examples/client-presentation/run.luau` |

## Example index

Every example is `examples/<name>/run.luau`; `lute run tools/run-examples.luau` runs them all.

| Example | Shows | Run it |
| --- | --- | --- |
| [caravan](../examples/caravan/run.luau), [dungeon-patrol](../examples/dungeon-patrol/run.luau), [guard-patrol](../examples/guard-patrol/run.luau), [resident-route](../examples/resident-route/run.luau), [wildlife-herd](../examples/wildlife-herd/run.luau) | [Actor groups](api.md#compose-actor-groups) on routes, with one [shared specification](../examples/movement/movement.verify.luau) | `lute run examples/caravan/run.luau` |
| [skirmish](../examples/skirmish/run.luau) | Engagement targets between two rosters | `lute run examples/skirmish/run.luau` |
| [character-leases](../examples/character-leases/run.luau) | [Character leases](api.md#character-leases) over a store | `lute run examples/character-leases/run.luau` |
| [input-bindings](../examples/input-bindings/run.luau), [thumbstick](../examples/thumbstick/run.luau) | [Bindings](api.md#roblox-input-bindings) and a touch [thumbstick](api.md#roblox-thumbstick) | `lute run examples/input-bindings/run.luau` |
| [party-rewards](../examples/party-rewards/run.luau) | [Party reward sharing](api.md#party-reward-sharing) | `lute run examples/party-rewards/run.luau` |
| [async-inbox](../examples/async-inbox/run.luau), [casual-lobby](../examples/casual-lobby/run.luau), [client-presentation](../examples/client-presentation/run.luau), [dungeon-run](../examples/dungeon-run/run.luau), [persistence](../examples/persistence/run.luau), [rts](../examples/rts/run.luau), [turns](../examples/turns/run.luau), [world](../examples/world/run.luau) | The genre walkthroughs above | `lute run examples/turns/run.luau` |
| [snippets](../examples/snippets) | One runnable file per [API](api.md#shared-setup) fragment | `lute run tools/check-snippets.luau` |

## Pick families by need

Most families serve any game. A few exist for genres with
real-time combat and roaming actors.

| Need | Families |
| --- | --- |
| Saved players and safe writes | [`identity`](api.md#identity), [`persistence`](api.md#persistence), [`character`](api.md#character) |
| Turn-based matches | [`match`](api.md#match) |
| Growth over time | [`progression`](api.md#progression), [`quest`](api.md#quest) |
| Items and value | [`inventory`](api.md#inventory), [`loot`](api.md#loot), [`trade`](api.md#trade), [`mail`](api.md#mail), [`market`](api.md#market), [`vendors`](api.md#vendors), [`bank`](api.md#bank) |
| People | [`social`](api.md#social), [`chat`](api.md#chat), [`events`](api.md#events) |
| Server boundary | [`net`](api.md#net) and the [Roblox adapters](api.md#host-operations) |
| Real-time combat and actors | [`threat`](api.md#threat), [`cast`](api.md#cast), [`combat`](api.md#combat), [`effects`](api.md#effects), [`control`](api.md#control), [`actors`](api.md#actors), [`death`](api.md#death) |

The [API task table](api.md#task-table) links every family's contract and
executable specification. Add a genre example under `examples/<name>` with a
walkthrough under `docs/examples`, and list it in both tables above.
