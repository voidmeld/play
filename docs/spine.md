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
| Saved players and safe writes | [`identity`](api/identity.md#identity), [`persistence`](api/persistence.md#persistence), [`character`](api/characters.md#character) |
| Turn-based matches | [`match`](api/match.md#match) |
| Growth over time | [`progression`](api/progression.md#progression), [`stats`](api/abilities.md#stats), [`quest`](api/quests.md#quest), [`professions`](api/professions.md#professions) |
| Items and value | [`inventory`](api/items.md#inventory), [`loot`](api/items.md#loot), [`craft`](api/items.md#craft), [`trade`](api/economy.md#trade), [`mail`](api/economy.md#mail), [`market`](api/economy.md#market), [`vendors`](api/economy.md#vendors), [`bank`](api/items.md#bank), [`orders`](api/professions.md#orders) |
| People | [`social`](api/social.md#social), [`chat`](api/social.md#chat), [`events`](api/quests.md#events), [`dialogue`](api/social.md#dialogue) |
| World and movement | [`map`](api/world.md#map), [`motion`](api/world.md#motion) |
| Server boundary | [`net`](api/persistence.md#net) and the [Roblox adapters](api.md#host-operations) |
| Real-time combat and actors | [`threat`](api/actors.md#threat), [`cast`](api/abilities.md#cast), [`combat`](api/combat.md#combat), [`effects`](api/abilities.md#effects), [`control`](api/abilities.md#control), [`actors`](api/actors.md#actors), [`death`](api/actors.md#death) |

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
