# Real-time strategy example

A real-time strategy game sends many small orders from each player and moves groups of units together.
This example shows the Play families that carry that load, with no engine and no content of its own.
Run it with `lute run examples/rts/run.luau`; the source is [examples/rts/run.luau](../../examples/rts/run.luau).

## What it shows

| Step | Family | What the game gets |
| --- | --- | --- |
| Bound each order before the server reads it | [`net` payload](../api/persistence.md#net) | Oversized or malformed orders are refused with a reason |
| Limit how fast one player can send orders | [`net` rate limit](../api/persistence.md#net) | A burst of sixty orders admits twenty, and the budget refills over time |
| Map grid hotkeys and controller buttons to commands | [`input-bindings`](../api.md#host-operations) | Each command panel has its own context, and a controller chord reaches a second page |
| March a squad along a route in formation | [`actors` group and route](../api/actors.md#actors) | Six slots follow the leader and turn with the route |
| Pair attackers with rivals and resolve a clash | [`actors` engagement](../api/actors.md#actors) | Targets spread across rivals, and each side loses strength in the clash |

## What the game supplies

The game owns its units, orders, maps, counters and victory rules. Play applies the families above and returns new state or a refusal.
Tile fog, the overhead camera and the command panel's contents stay in the game, because they are specific to the genre.
