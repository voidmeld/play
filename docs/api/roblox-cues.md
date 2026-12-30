# Cues and actor motion

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-cue-mixer

Admit cue voices with retrigger, family caps and ducking.

[roblox-cue-mixer.luau](../../examples/snippets/roblox-cue-mixer.luau) begins with its require:
```luau
local Mixer = require("@play/src/roblox/cue-mixer")
```

Create the mixer over your cue catalog and clock, then admit cues against their interval and family voice budget and read the bed gain, as in [roblox-cue-mixer.luau](../../examples/snippets/roblox-cue-mixer.luau):
```luau
local mixer = Mixer.new({
	specFor = function(cueId: string): Mixer.MixSpec?
		return specs[cueId]
	end,
	duck = function(): Mixer.DuckSpec
		return duck
	end,
}, clock)
assert(mixer:admit("hit") and not mixer:admit("hit"))
assert(mixer:admit("thud") and not mixer:admit("thud"))
assert(mixer:activeVoices("impact") == 2 and mixer:duckGain() == 0.5)
mixer:setVoiceActive(true)
assert(mixer:duckGain() == 0.25)
```

**State shape.** `Mixer` retains cue deadlines and active voices by family; `MixSpec`/`DuckSpec` carry policy.

**Operations.** Signatures: [cue-mixer](../api-signatures.md#robloxcue-mixer).

**Required host operations.** Supply `CueSource`, mix definitions and a clock. Report native voice activity.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/cue-playback.verify.luau --name "limits voices and retriggers with a clock seam and ducks only active families"`

**Invariants.** Unknown cues refuse admission. Retrigger/cap admission is deterministic. Only configured active families
cause ducking.

## roblox-cue-playback

Play admitted cue identities and drive bounded frame effects.

[roblox-cue-playback.luau](../../examples/snippets/roblox-cue-playback.luau) begins with its require:
```luau
local Playback = require("@play/src/roblox/cue-playback")
```

Build the cue player from your voice mount, scheduler, admission gate and catalog, then play a cue at a place or at the listener, as in [roblox-cue-playback.luau](../../examples/snippets/roblox-cue-playback.luau):
```luau
local play = Playback.make({
	mountVoice = mountVoice,
	play = function(voice: Voice)
		voice.played = true
	end,
	schedule = function(seconds: number, callback: () -> ())
		table.insert(timers, { seconds = seconds, callback = callback })
	end,
	home = "listener",
	admit = admit,
	catalog = catalog,
	tailSec = 0.5,
})
assert(play("hit", "anvil") and play("hit"))
assert(not play("unlisted"))
```

**State shape.** Voice lifetime belongs to the returned player; `VoiceProps`/`PlaySpec` describe configured native work.

**Operations.** Signatures: [cue-playback](../api-signatures.md#robloxcue-playback).

**Required host operations.** Inject catalog/admission, voice mount/play, scheduler, home, tail duration, clock and
render-connect operations.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/cue-playback.verify.luau --name "limits voices and retriggers with a clock seam and ducks only active families"`

**Invariants.** The optional `playbackSpeed` is forwarded as `PlaybackSpeed`. Set `voiceSec` to the duration at that
speed. The adapter adds the configured tail before retiring the voice.

Animation begins at zero and clamps progress. Even if the host delivers the final frame during connection setup, the
adapter disconnects once before calling the completion handler and ignores later frames.

## roblox-contact-markers

Share animation-track watchers and confirm stamped contacts once.

[roblox-contact-markers.luau](../../examples/snippets/roblox-contact-markers.luau) begins with its require:
```luau
local Markers = require("@play/src/roblox/contact-markers")
```

Create the contact watcher over your stamp, track and marker operations, then present a contact once when the admitted marker fires for its stamp, as in [roblox-contact-markers.luau](../../examples/snippets/roblox-contact-markers.luau):
```luau
local contacts = Markers.create(host)
local release = contacts.watch("actor-a")
assert(started)("swing")
local cancel = contacts.onContact("actor-a", "strike", 1, function()
	table.insert(landed, "strike@1")
end, true)
assert(contacts.confirmed("actor-a", "strike", 1) and #landed == 0)
markers.swing()
assert(#landed == 1 and landed[1] == "strike@1")
```

**State shape.** Per-character watches retain track stamps, waiter identity and release callbacks.

**Operations.** Signatures: [contact-markers](../api-signatures.md#robloxcontact-markers).

**Required host operations.** Inject `Host<C,T>` stamp, listen, marker and admit callbacks.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/contact-markers.verify.luau --name "rejects stale tracks, presents once per stamp, and releases the last watcher"`

**Invariants.** Old tracks cannot confirm a new action. A contact presents once per stamp. The last watcher releases
subscriptions.

## roblox-npc-motion

Project bounded planar movement and repair externally displaced bodies.

Create the movement and projection helpers from your tuning, step a body toward its target inside its leash and plan the transform to apply, as in [roblox-npc-motion.luau](../../examples/snippets/roblox-npc-motion.luau):
```luau
local Motion = require("@play/src/roblox/npc-motion")

local home: Motion.Point = { x = 0, y = 7, z = 0 }
local target: Motion.Point = { x = 3, y = 99, z = 4 }
local observed: Motion.Observed = { position = { x = 0, z = 0 }, facing = { x = 0, z = -1 } }

local movement = Motion.movement(1e-6)
local projection = Motion.projection({ epsilon = 1e-4, facingEpsilon = 0.01, minimumDt = 0.001 })
local step = movement.moveToward(home, target, 2.5)
assert(step.x == 1.5 and step.y == 7 and step.z == 2)
assert(movement.insideLeash(home, 5, step))
local pose, changes = projection.plan(nil, observed, step, target, 0.1)
assert(changes.transform and pose.planarSpeed == 25)
local _, settled = projection.plan(pose, { position = pose.position, facing = pose.facing }, step, target, 0.1)
assert(not settled.transform)
local _, displaced = projection.plan(pose, observed, step, target, 0.1)
assert(displaced.transform)
```

**State shape.** `Point`/`Planar` describe geometry; `Projection` and `Changes` compare cached and observed transforms.

**Operations.** Signatures: [npc-motion](../api-signatures.md#robloxnpc-motion).

**Required host operations.** Supply epsilon/timing tuning, observed position/facing, grounding and native pivot
application.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/npc-motion.verify.luau --name "limits planar movement, preserves elevation and admits the leash edge"`

**Invariants.** Steps cannot overshoot. Elevation is preserved. Leash edges are inclusive and displaced bodies receive
corrective projection.
