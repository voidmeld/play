# Async inbox example

An asynchronous two-player game keeps each match as one record and shows it in both players' lists, and the two players are rarely on the same server.
This example plays one match from two servers over one store with the Play family that carries that load, with no engine and no content of its own.
Run it with `lute run examples/async-inbox/run.luau`; the source is [examples/async-inbox/run.luau](../../examples/async-inbox/run.luau).
On success it prints `Async inbox: one match at revision 5 with a merged move and chat, a repaired row and a replayed save`.

## What it shows

Every step uses the [`persistence` projected write](../api.md#shared-rows-derived-from-a-record).

| Step | What the game gets |
| --- | --- |
| Create a match from server A | The record at revision one and a row in each player's inbox, with no mark left |
| Refuse a second create and a move out of turn | The game's own reason, `match_exists` or `not_your_turn`, and no write |
| Move on server B while server A sends a chat | Server B saves after server A. Its move runs on the newer record, so the move and the chat both survive. |
| Fail the write of one inbox row | `ok` with `projected = false` and the row's key. The row keeps its mark and its older revision. |
| Repair from the other server | `repair` derives the row from the record and clears the mark |
| Lose the reply to a record save | `store_failed`. The record is saved, and both inboxes keep the mark as a hint. |
| Read an inbox and repair the mark it shows | The reader passes the mark's token and its own key, and every row of the record catches up |
| Replay the uncertain move with the same token | `ok`, and the record is not saved again |
| Repair a match that has no record | `ok` with `saved = false`, and the reader's inbox stays as it was |
| List each inbox | Each player sees the match at the record's revision, whose turn it is and the chat count |

## What the game supplies

The game owns the match record, its decoder and encoder, the receipt that makes a token safe to repeat and the rules of a move and a chat.
It owns each inbox row, the limit a mark enforces, the rule that keeps the newer row and the key names.
The example keeps one mark per token in a row, so two commits of one match cannot erase each other's hint.
The example's store is a table with a pause and a planned fault; it stands in for the engine's data store.

## Not shown

The [async turn-based example](turns.md) covers turn deadlines, ratings, pairing and the `match` inbox limits.
[Choose a write tool](../api.md#choose-a-write-tool) says when a claim or one player's own data needs a different write.
