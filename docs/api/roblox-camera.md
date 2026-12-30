# Camera and hit pause

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-camera

Project configured follow-camera dynamics and obstruction response.

`fitDistance` returns the minimum nonnegative retreat needed to enclose subject spheres at the requested viewport
aspect, vertical field of view in degrees and centered coverage fraction.

`chooseFit` samples the host ordered pitch and yaw candidates until a full fit is reachable. If all candidates are
obstructed, it returns the pose with the greatest fraction of the requested distance available. Zero clearance yields no
pose.

`encounterYaws(side, preferred?, fallback?)` builds the ordered yaw candidates, in degrees off the attacker-to-foe line,
for framing a melee encounter with `chooseFit`. Each preferred angle (default `ENCOUNTER_YAWS`, `{ 45, 75, 30 }`) is
tried first on the side the camera already occupies and then mirrored; a negative `side` puts negative yaws first, and
zero or a positive `side` puts positive yaws first. The host measures `side` and applies yaw with the same sign
convention. The last-resort yaw (default `ENCOUNTER_FALLBACK`, `165`, on the current side) is appended last; pass
`false` to omit it. Angles of `0` and `180` are not mirrored. Angles must lie in `[0, 180]`.

The default angles stay well away from the attacker-to-foe line. In melee the foe stands within a body length or two of
the attacker, so a camera within about 15 degrees of that line looks almost straight past the attacker's shoulder and
the attacker's own body covers the foe. Swinging 30 to 75 degrees off the line separates the two bodies on screen while
keeping both facing the camera; the near-reverse fallback only applies when every preferred angle is obstructed.

[roblox-camera.luau](../../examples/snippets/roblox-camera.luau) begins with its require:
```luau
local Camera = require("@play/src/roblox/camera")
```

Create the camera from your tuning, pick the first encounter yaw whose fit distance is clear and step the zoom spring and field of view, as in [roblox-camera.luau](../../examples/snippets/roblox-camera.luau):
```luau
local camera = Camera.create(tuning)
local distance = Camera.fitDistance(subjects, 16 / 9, 70, 0.8)
local pose = Camera.chooseFit(
	{ 15 },
	Camera.encounterYaws(1),
	function(pitch: number, yaw: number): (Pose, number, number)
		return { pitch = pitch, yaw = yaw }, clearanceAt(pitch, yaw), distance
	end
)
assert(pose ~= nil and pose.yaw == -45)
local zoom = camera.newSpring(12)
zoom = camera.springStep(zoom, camera.obstructedDistance(12, 6.5), 10, 1 / 60)
assert(zoom.position < 12 and zoom.position > 6)
local fov = camera.fovTarget(camera.sprintWiden(24, 16, false))
assert(fov > 70 and fov <= 78)
```

**State shape.** `Spring` holds position/velocity; `Obstruction` holds smoothing state.

**Operations.** Signatures: [camera](../api-signatures.md#robloxcamera).

**Required host operations.** Supply tuning, collision observations and elapsed time; apply transforms in the game.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/camera.verify.luau --name "settles without overshoot and is stable across frame rates"`

**Invariants.** Spring motion stays stable across frame rates. Obstruction pulls inward immediately and eases outward.
Encounter yaws list every preferred angle on the camera's current side before its mirror and keep the fallback last.

## roblox-conversation-camera

Own conversation framing while allowing temporary obstruction and player override.

[roblox-conversation-camera.luau](../../examples/snippets/roblox-conversation-camera.luau) begins with its requires:
```luau
local Camera = require("@play/src/roblox/camera")
local Conversation = require("@play/src/roblox/conversation-camera")
```

Create the conversation camera over the camera's spring operations and your tuning, frame the speaker in the space the card leaves free and release ownership on a player camera gesture, as in [roblox-conversation-camera.luau](../../examples/snippets/roblox-conversation-camera.luau):
```luau
local conversation = Conversation.create(dynamics, tuning)
local state = conversation.new()
local region = assert(conversation.space(safe, card))
local views = conversation.views(speaker, listener, safe.width, safe.height, 70, region)
local view = assert(conversation.choose(views, clear))
state = conversation.step(state, "speaker-1", true, false, 1 / 60)
assert(state.key == "speaker-1" and state.blend.position > 0 and not state.released)
if conversation.cameraGesture("MouseWheel", 0, 0, false, false) then
	state = conversation.step(state, "speaker-1", true, true, 1 / 60)
end
assert(state.released and state.blend.position == 0)
```

**State shape.** `State` tracks conversation identity/ownership and framing; `Rect`/`View` describe measured safe space.

**Operations.**
- [conversation-camera](../api-signatures.md#robloxconversation-camera): `create`; `create(springs, tuning)` returns `cameraGesture`, `choose`, `new`, `space`, `step`, `views`.

**Required host operations.** Supply spring operations, tuning, conversation/speaker identity, UI bounds and sightline
results; apply native transforms. `create` only reads `newSpring` and `springStep`, so the frozen table that
`camera.create(tuning)` returns can be passed directly.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/conversation-camera.verify.luau --name "takes the frozen camera dynamics directly as its spring operations"`

**Invariants.** Temporary obstruction allows reacquisition. Manual override releases ownership until conversation
identity changes.

## roblox-hit-pause

Make melee contact readable on the client: briefly freeze the attacker's and target's playing animations on a confirmed
hit and flash the target. Import [roblox/hit-pause](../../src/roblox/hit-pause.luau). It is presentation only: it never
changes simulation, physics, hit resolution or input.

`create(host, durations?)` returns a `Pause`. `hit(class, bodies)` sets every playing track of each body to speed zero,
remembering its previous speed, and returns the freeze length for `class`. Defaults are `DEFAULT_DURATIONS`: `light`
0.05 s, `heavy` 0.095 s and `finisher` 0.13 s; pass `Durations` to replace them. A track that is already frozen is not
frozen again; its release time becomes the later of the pending and new release times. Each frame after a freeze, tracks
whose release time has passed get their remembered speed back in the order they were frozen, but only if the track is
still playing. The frame connection starts with the first freeze and disconnects when nothing is held. `release()`
restores every held track at once and disconnects, for teardown. `held()` counts held tracks.
`classify(heavy, finisher)` maps hit facts to a `HitClass`; `finisher` wins over `heavy`.

`flasher(host, style?)` returns a function that flashes a target and reports whether it did. A target that already shows
a flash is skipped. Otherwise the host mounts a fill in `style.color` (default white) at starting fill transparency
`style.fill` (default 0.4), fades it to fully transparent over `style.seconds` (default 0.09 s), and disposes it
`style.linger` (default 0.02 s) after the fade. Defaults are `DEFAULT_FLASH`. A mount that returns no handle is disposed
at once.

[roblox-hit-pause.luau](../../examples/snippets/roblox-hit-pause.luau) begins with its require:
```luau
local HitPause = require("@play/src/roblox/hit-pause")
```

Create the pause and the flasher over your animation-track and highlight operations, freeze both bodies on a confirmed hit and let the frame step restore them, as in [roblox-hit-pause.luau](../../examples/snippets/roblox-hit-pause.luau):
```luau
local pause = HitPause.create(host, { light = 0.05, heavy = 0.1, finisher = 0.2 })
local flash = HitPause.flasher(flashHost, { fill = 0.5, seconds = 0.1, linger = 0.05 })
local held = pause.hit(HitPause.classify(true, false), { "actor-a", "actor-b" })
assert(held == 0.1 and pause.held() == 2 and swing.speed == 0 and recoil.speed == 0)
assert(flash("actor-b") and not flash("actor-b"))
advance(0.1)
assert(pause.held() == 0 and swing.speed == 1.5 and recoil.speed == 1)
```

**State shape.** A `Pause` holds, per frozen track, its previous speed and release time, in freeze order, plus the frame
disconnect. A flasher holds only its resolved style.

**Operations.** Signatures: [hit-pause](../api-signatures.md#robloxhit-pause).

**Required host operations.** `Host` supplies `clock`, a frame-step `connect` that returns its disconnect, `tracks` (the
playing tracks of a body), `speed`, `adjust` and `playing`. `FlashHost` supplies `present`, `mount` (target, colour and
starting fill; returns a handle or nil and its dispose), `fade` and `schedule`. `clock` returns seconds from a steady
clock of this client; the value is never stored or sent. A Roblox client binds them thinly.
The engine fragment `hit-pause-host` is not run by the snippet check:
```luau
local pause = HitPause.create({
	clock = os.clock,
	connect = function(step)
		local connection = RunService.RenderStepped:Connect(step)
		return function()
			connection:Disconnect()
		end
	end,
	tracks = function(body: Instance)
		local animator = body:FindFirstChildWhichIsA("Animator", true)
		return if animator then animator:GetPlayingAnimationTracks() else {}
	end,
	speed = function(track: AnimationTrack)
		return track.Speed
	end,
	adjust = function(track: AnimationTrack, speed: number)
		track:AdjustSpeed(speed)
	end,
	playing = function(track: AnimationTrack)
		return track.IsPlaying
	end,
})
```

The flash host checks for a named `Highlight` under the target, parents a new one with `FillColor`, `FillTransparency`,
`OutlineTransparency = 1` and occluded depth, tweens `FillTransparency` to 1, and schedules its destruction with
`task.delay`.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/hit-pause.verify.luau --name "merges overlapping freezes by extending the release without refreezing"`

**Invariants**
- Only animation playback speed changes; simulation and input are untouched.
- Each held track is frozen once and restored once, to its speed before the first overlapping freeze.
- A track that stopped playing while frozen is not restarted.
- Overlapping freezes release at the latest requested time.
- A target never shows two flashes at once.
