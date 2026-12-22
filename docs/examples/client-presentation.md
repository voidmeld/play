# Client presentation example

A client shows what the simulation decided: it reads input, frames the camera, labels characters, animates them and shows other players' characters.
This example walks one pass of that loop with the Play adapters that carry it, with fake hosts, no engine and no content of its own.
Run it with `lute run examples/client-presentation/run.luau`; the source is [examples/client-presentation/run.luau](../../examples/client-presentation/run.luau).

## What it shows

| Step | Family | What the game gets |
| --- | --- | --- |
| Wait for an authored input context and its actions | [`roblox-input-contexts`](../api.md#roblox-input-contexts) | One deadline covers the context and both actions, and a named action is returned or refused |
| Map keys, a controller button and a controller chord to commands | [`roblox-input-bindings`](../api.md#roblox-input-bindings) | Each context lists its own commands, and the chord reaches a second command on the same button |
| Frame two subjects at phone and desktop aspect | [`roblox-camera`](../api.md#roblox-camera) | A portrait phone needs a longer distance than a desktop, and the first unobstructed angle is chosen |
| Project and place name plates | [`roblox-nameplates`](../api.md#roblox-nameplates) | An occluded or out-of-range plate is not shown, and an ambient plate yields to the focused one |
| Pick a gait from speed | [`motion` locomotion](../api.md#motion) | A brief burst of speed does not flicker the gait |
| Play the gait through an animator | [`roblox-animator`](../api.md#roblox-animator) | Each change stops one track and plays one track, and unchanged frames make no call |
| Hold an action until its outcome arrives | [`motion` action](../api.md#motion) and [`roblox-animator`](../api.md#roblox-animator) | The clip stops at its contact mark while the outcome is unknown and plays contact and recovery once it is confirmed |
| Send the pose to a remote observer | [`motion` pose sync](../api.md#motion) | Five bytes carry gait, action, facing and a sequence number; a truncated value is refused, and a stale one is dropped |

## What the game supplies

The game owns its input assets, key names, camera angles, plate tones and sizes, gaits, clips and the transport that carries a pose.
Play applies the families above through the host operations the game binds; here those are plain tables.
Screen projection of a character's position, the plates' appearance and the remote character's position stay in the game.
