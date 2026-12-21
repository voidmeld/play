# Casual lobby example

A casual game gathers players in a lobby, waits until they are ready and starts an unrated match with even teams.
This example runs one lobby session with the Play families that carry that load, with no engine and no content of its own.
Run it with `lute run examples/casual-lobby/run.luau`; the source is [examples/casual-lobby/run.luau](../../examples/casual-lobby/run.luau).

## What it shows

| Step | Family | What the game gets |
| --- | --- | --- |
| Seat four players up to the capacity | [`match` lobby](../api.md#match) | Members in join order with the first as host; a fifth join refuses with `lobby_full` |
| Let the host leave | [`match` lobby](../api.md#match) | The next member in join order becomes host; another member's check refuses with `not_host` |
| Open a ready check that one player ignores | [`match` lobby](../api.md#match) | One second before the deadline the check still waits on that player. At the deadline it expires, names them and clears their ready flag. |
| Open a second check after a fifth player joins | [`match` lobby](../api.md#match) | An answer to the first check refuses with `check_stale` |
| Launch when everyone accepts | [`match` lobby](../api.md#match) | A frozen roster dealt into two teams of two in join order |
| Replay the launch | [`match` lobby](../api.md#match) | A late answer returns the same launch; the same check id cannot open again |
| List the phrase menu for the lobby channel | [`chat` phrases](../api.md#chat) | The phrases allowed there, in the order the game supplied |
| Send quick phrases | [`chat` phrases](../api.md#chat) | The listed text key for each admitted phrase; `channel_not_allowed` and `phrase_unknown` refusals cost nothing |
| Mix a typed line with phrases | [`chat` channels](../api.md#chat) | One sender budget covers both. The next phrase refuses with `rate_limited` and passes a second later. |

## What the game supplies

The game owns the capacity, the minimum, the check length, the team count and the ids of members and checks. It also owns the clock, where the lobby state is stored and what a launch starts.
The game supplies the phrase list, its text or text keys, the channel names and each sender's budget. It authenticates players, decides who hears each channel, runs platform privacy checks and draws the lobby and the phrase menu.
