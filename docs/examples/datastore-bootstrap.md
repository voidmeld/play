# Data store bootstrap example

A Roblox server binds its data store to Play once, when it starts, and every later save goes through that binding.
This example runs the [server bootstrap of the API reference](../api.md#roblox-persistence-store) for two servers over one store, with fake engine services in place of the engine.
Run it with `lute run examples/datastore-bootstrap/run.luau`; the source is [examples/datastore-bootstrap/run.luau](../../examples/datastore-bootstrap/run.luau).
On success it prints `Data store bootstrap: two servers on one store, load, commit, held-lock refusal, release on leave, renewal with key tags, lost lock and shutdown drain passed`.

## Files

| File | Holds |
| --- | --- |
| [server.luau](../../examples/datastore-bootstrap/server.luau) | The bootstrap. `start` takes the engine's services and globals as parameters. Its body is the fragment that the API reference shows. |
| [engine.luau](../../examples/datastore-bootstrap/engine.luau) | The fakes: a data store whose `UpdateAsync` passes a key-info object, `Players` with its two signals, `game:BindToClose`, `task`, `HttpService` and `Instance.new`. |
| [run.luau](../../examples/datastore-bootstrap/run.luau) | The steps below, over one fake store and two fake servers. |

## What it shows

| Step | Entry | What the game gets |
| --- | --- | --- |
| Start a server with a player already present | [`profile-store`](../api.md#roblox-profile-store) | The loop over `Players:GetPlayers()` loads that player. A server with an empty `JobId` takes its session id from `GenerateGUID`. |
| A player joins and earns coins | [`profile-store`](../api.md#roblox-profile-store) | `PlayerAdded` loads the profile. `addCoins` answers true after the commit is read back without the engine's cache. |
| Change a player who is not loaded | [`profile-store`](../api.md#roblox-profile-store) | `addCoins` answers false |
| The same player joins the second server | [`profile-store`](../api.md#roblox-profile-store) | The load refuses with `session_held` while the first server holds the lock, and the bootstrap kicks the player |
| The player leaves the first server | [`profile-store`](../api.md#roblox-profile-store) | `PlayerRemoving` frees the lock. The second server then loads the profile with its coins. |
| A player leaves while the load is in flight | [`profile-store`](../api.md#roblox-profile-store) | The bootstrap releases the profile as soon as the load returns |
| The data store refuses requests | [`persistence/store`](../api.md#roblox-persistence-store) | The load fails and the player is kicked. The port answers `store_failure` to an update and `read_failed` to a read. |
| A transform returns nil | [`persistence/store`](../api.md#roblox-persistence-store) | `callback_cancelled`, and the stored value stays |
| The renewal timer fires | [`profile-store`](../api.md#roblox-profile-store) | The lock is renewed, and the key keeps its UserIds and metadata |
| Another server takes the lock | [`profile-store`](../api.md#roblox-profile-store) | The next renewal loses the profile and `onLost` kicks the player |
| The first server shuts down with a write and a load in flight | [`profile-store`](../api.md#roblox-profile-store) | The callback bound with `BindToClose` drains. It waits, saves and frees each profile, and later loads refuse with `draining`. |
| The second server loads a drained player | [`profile-store`](../api.md#roblox-profile-store) | The profile moves to the second server |

## What the game supplies

The game owns the profile shape and its schema, the store name and the key names.
It owns the lease, renewal, retry and drain seconds and the text of each kick.
In a place, `start` receives the engine's own services; the fakes exist so that the same lines run under Lute.
The bootstrap reads [shared time](../api.md#shared-time) from `os.time()`, which the fakes cannot advance.
So the run does not wait out `leaseSeconds` or `drainSeconds`: it frees a lock by a release, and its drain ends when the pending writes land.
