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

Smaller examples show one family at a time. The [actor group examples](api.md#compose-actor-groups)
cover patrols, routes, herds, guard rotations, caravans and skirmish engagements.

## Pick families by need

Most families serve any persistent game. A few exist for genres with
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
walkthrough under `docs/examples`, and list it in the table above.
