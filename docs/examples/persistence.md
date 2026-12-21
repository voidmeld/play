# Persistence example

A game with saved players loads each profile on one server at a time, changes it safely, keeps secondary keys in step with it and hands it over on shutdown.
This example runs two servers over one store with the Play families that carry that load, with no engine and no content of its own.
Run it with `lute run examples/persistence/run.luau`; the source is [examples/persistence/run.luau](../../examples/persistence/run.luau).

## What it shows

| Step | Entry | What the game gets |
| --- | --- | --- |
| Put budgets and retries under every key | [`persistence` store host](../api.md#persistence) and [`persistence/store`](../api.md#roblox-profile-store) | One kernel store port used by every later step |
| Load a new profile on the first server | [`profile-store`](../api.md#roblox-profile-store) | A created profile under a session lock, read back from the store |
| Refuse the same profile on a second server | [`profile-store`](../api.md#roblox-profile-store) | `session_held` and no write |
| Commit a change and refuse another | [`profile-store`](../api.md#roblox-profile-store) | `committed` after a matching readback; `rejected` with the game's reason and no write |
| Let time pass | [`profile-store`](../api.md#roblox-profile-store) | The lock is renewed on schedule |
| Claim a unique name with the record | [`persistence` indexed write](../api.md#writes-across-keys) | The record and its name key commit together |
| Lose a reply mid-rename | [`persistence` indexed write](../api.md#writes-across-keys) | The transaction stays pending, the old name stays visible and the new one stays hidden |
| Repair and replay | [`persistence` indexed write](../api.md#writes-across-keys) | The rename finishes once; the repeat reports `replayed` |
| Take a held name | [`persistence` indexed write](../api.md#writes-across-keys) | `index_taken`, and nothing of the rival transaction remains |
| Shut the first server down | [`profile-store`](../api.md#roblox-profile-store) | The profile is saved, the lock is freed and the second server loads it |
| Load a profile saved by an older schema | [`kernel` codec](../api.md#kernel-codec) | Ordered migration steps run and the current schema is saved |

## What the game supplies

The game owns the profile shape, its decoder and encoder, the migration steps, key names, lease and renewal seconds and each server's session id.
It decides which keys are indexes, what a transaction id is and when to load, release and drain.
The example's clock, timers, owner and memory store stand in for the engine and its data store.
