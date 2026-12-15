# Async turn-based example

An async turn-based game saves each match between moves, lets each player move on their own schedule, and keeps a list of every player's matches.
This example plays a counting game with the Play families that carry that load, with no engine and no content of its own.
Run it with `lute run examples/turns/run.luau`; the source is [examples/turns/run.luau](../../examples/turns/run.luau).

## What it shows

| Step | Family | What the game gets |
| --- | --- | --- |
| Start a saved match with a turn deadline for its kind | [`match` turns](../api.md#match) | A record at revision zero whose deadline follows each move |
| Admit a move once, by the player whose turn it is | [`match` turns](../api.md#match) | A retried request reports applied; a move out of turn refuses with `TURN` |
| Close a match whose player let the deadline pass | [`match` turns](../api.md#match) | The game decides the outcome; the deadline clears |
| Keep each player's list of matches | [`match` inbox](../api.md#match) | Reservation before the write, projection after it, a per-opponent limit and newest-first order |
| Rate the two players when a match ends | [`match` rating](../api.md#match) | Equal and opposite changes, a factor the game chooses, a rating floor and win, loss and draw counts |

## What the game supplies

The game owns its board or state, its move rules, the fingerprint of a move and the outcome of a timeout. It also owns each list row's summary, its rating factor and floor, and where the records, lists and ratings are stored.
Board drawing, notifications and matchmaking stay in the game, because they are specific to it.
