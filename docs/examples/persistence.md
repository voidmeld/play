# Persistence example

A game with saved players loads each profile on one server at a time, changes it safely and hands it over on shutdown.
This example runs two servers over one store with the Play families that carry that load, with no engine and no content of its own.
Run it with `lute run examples/persistence/run.luau`; the source is [examples/persistence/run.luau](../../examples/persistence/run.luau).
On success it prints `Persistence: locked load, commits, renewal, drain, import and migration passed`.

## What it shows

| Step | Entry | What the game gets |
| --- | --- | --- |
| Put budgets and retries under every key | [`persistence` store host](../api.md#persistence) and [`persistence/store`](../api.md#roblox-persistence-store) | One kernel store port used by every later step |
| Load a new profile on the first server | [`profile-store`](../api.md#roblox-profile-store) | A created profile under a session lock, read back from the store |
| Refuse the same profile on a second server | [`profile-store`](../api.md#roblox-profile-store) | `session_held` and no write |
| Commit a change and refuse another | [`profile-store`](../api.md#roblox-profile-store) | `committed` after a matching readback; `rejected` with the game's reason and no write |
| Let time pass | [`profile-store`](../api.md#roblox-profile-store) | The lock is renewed on schedule |
| Shut the first server down | [`profile-store`](../api.md#roblox-profile-store) | Both profiles are saved and their locks freed. A later load there refuses with `draining`, and the second server loads the first profile. |
| Load a save written before the profile store | [`profile-store`](../api.md#roblox-profile-store) | The load refuses with `session_held` while the old server's lock lasts. After it expires, the game's `import` hook adopts the save. |
| Bring that save to the current schema | [`kernel` codec](../api.md#kernel-codec) | Ordered migration steps run and the current schema is saved |
| Load a value the `import` hook does not know | [`profile-store`](../api.md#roblox-profile-store) | `import_refused` with the hook's own reason |

## What the game supplies

The game owns the profile shape, its decoder and encoder, the migration steps and the `import` hook for saves that predate the profile store.
It owns the key names, lease and renewal seconds and each server's session id.
It decides when to load, release and drain.
The example's clock, timers, owner and memory store stand in for the engine and its data store.
The profile store's `owner` is optional; a game may leave it out.
A game passes [shared time](../api.md#shared-time) as the clock.
