# Async turn-based example

An async turn-based game saves each match between moves, lets each player move on their own schedule, and keeps a list of every player's matches.
This example plays a counting game with the Play families that carry that load, with no engine and no content of its own.
Run it with `lute run examples/turns/run.luau`; the source is [examples/turns/run.luau](../../examples/turns/run.luau).
On success it prints `Turns: a move admitted once, a timeout, inbox limits, ratings, a widened search, a recovered pairing, a rematch and a leaderboard passed`.

## What it shows

| Step | Family | What the game gets |
| --- | --- | --- |
| Start a saved match with a turn deadline for its kind | [`match` turns](../api/match.md#match) | A record at revision zero whose deadline follows each move |
| Admit a move once, by the player whose turn it is | [`match` turns](../api/match.md#match) | A retried request reports applied; a move out of turn refuses with `TURN` |
| Close a match whose player let the deadline pass | [`match` turns](../api/match.md#match) | The game decides the outcome; the deadline clears |
| Keep each player's list of matches | [`match` inbox](../api/match.md#match) | Reservation before the write, projection after it, a per-opponent limit and newest-first order |
| Rate the two players when a match ends | [`match` rating](../api/match.md#match) | Equal and opposite changes, a factor the game chooses, a rating floor and win, loss and draw counts |
| Find the next opponent | [`match` search](../api/match.md#match) | After 30 seconds the rating window widens to 40 points, enough to cover the 32-point gap |
| Claim both tickets and recover a lost reply | [`match` pairing](../api/match.md#match) | A new coordinator finds the saved game and completes both tickets without creating another game |
| Offer a rematch of the finished game | [`match` invitations](../api/match.md#match) | A repeated offer resolves to the same invitation. The recipient accepts before the fresh game starts. |
| Rank scoring moves from the paired match | [`match` leaderboard](../api/match.md#match) | Replaying a move leaves its score unchanged. The earlier equal score wins and the viewer sees their own rank off page. |

## What the game supplies

The game owns its board or state, its move rules, the fingerprint of a move and the outcome of a timeout. It also owns each list row's summary, its rating factor and floor, and where the records, lists and ratings are stored.
The game defines its search pools and wait intervals, supplies candidates and provides atomic ticket and pair stores. It also handles board drawing and notifications.
