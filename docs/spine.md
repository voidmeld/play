# Build a game with Play

Play is a set of reusable game systems for Roblox. Each family is pure, strict
Luau with no genre built in: a game supplies its content, policy and server
authority, and Play applies the rules and the recovery. The same families back
very different games.

## Pick families by need

Most families serve any game. A few exist for genres with
real-time combat and roaming actors.

| Need | Families |
| --- | --- |
| Saved players and safe writes | [`identity`](api.md#identity), [`persistence`](api.md#persistence), [`character`](api.md#character) |
| Turn-based matches | [`match`](api.md#match) |
| Growth over time | [`progression`](api.md#progression), [`stats`](api.md#stats), [`quest`](api.md#quest), [`professions`](api.md#professions) |
| Items and value | [`inventory`](api.md#inventory), [`loot`](api.md#loot), [`craft`](api.md#craft), [`trade`](api.md#trade), [`mail`](api.md#mail), [`market`](api.md#market), [`vendors`](api.md#vendors), [`bank`](api.md#bank), [`orders`](api.md#orders) |
| People | [`social`](api.md#social), [`chat`](api.md#chat), [`events`](api.md#events), [`dialogue`](api.md#dialogue) |
| World and movement | [`map`](api.md#map), [`motion`](api.md#motion) |
| Server boundary | [`net`](api.md#net) and the [Roblox adapters](api.md#host-operations) |
| Real-time combat and actors | [`threat`](api.md#threat), [`cast`](api.md#cast), [`combat`](api.md#combat), [`effects`](api.md#effects), [`control`](api.md#control), [`actors`](api.md#actors), [`death`](api.md#death) |

The [API task table](api.md#task-table) links each task to its contract, and
[architecture](architecture.md#domains-and-systems) maps every domain to its systems.

## What belongs in Play

A system belongs in Play when all of these hold:

- A game needs it now and can delete its own version when it adopts Play's.
- Other games would supply different content and policy and keep the same rules.
- It is complete: validation, refusals, recovery where it holds value, and an executable specification.

Content, balance numbers, zones, classes, player text and interface belong to the game.
A gap in the [coverage table](architecture.md#mmorpg-coverage-what-an-mmorpg-needs-and-where-play-stands)
is not a reason to build. It waits until a game needs it.

## Start from an example

| Game | What it shows | Walkthrough | Run it |
| --- | --- | --- | --- |
| MMORPG | One server and three clients with saved characters, quests, combat, loot, crafting, a market, trade and chat | [MMORPG example](examples/mmorpg.md) | `lute run examples/world/run.luau` |
| Real-time strategy | Bounded orders, a per-player order rate limit, grid hotkeys and controller chords, a squad marching in formation and target assignment between two lines | [Real-time strategy example](examples/rts.md) | `lute run examples/rts/run.luau` |
| Async turn-based | A saved match with a turn deadline, a move admitted once by the player on turn, a timeout, and each player's list of matches within limits | [Async turn-based example](examples/turns.md) | `lute run examples/turns/run.luau` |

Two more walkthroughs cover one part of a game: an [instanced dungeon run](examples/dungeon-run.md) and
[client presentation](examples/client-presentation.md). The [example index](../examples/README.md) lists the
smaller examples, which show one family at a time.
