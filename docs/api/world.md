# Map and motion

[API reference](../api.md) · [Signatures](../api-signatures.md)

## map

Track discoveries, project normalized world markers into a viewport and find paths across a cell grid.

Convert a world position into normalized map coordinates and back, then find a path across a cell grid from your own open rule, as in [map.luau](../../examples/snippets/map.luau):
```luau
local Map = require("@play/src/core/map")

local rows = { "..#..", "..#..", "....." }
local bounds = { minX = -100, maxX = 100, minZ = 0, maxZ = 400 }

local marker = assert(Map.coordinates.worldToMap(bounds, { x = 0, z = 100 }))
assert(marker.u == 0.5 and marker.v == 0.25)
local world = assert(Map.coordinates.mapToWorld(bounds, marker))
assert(world.x == 0 and world.z == 100)
local grid: Map.GridPathGrid = {
	width = 5,
	height = 3,
	open = function(x: number, y: number): boolean
		return string.sub(rows[y], x, x) ~= "#"
	end,
}
local path = Map.gridPath.find(grid, { x = 1, y = 1 }, { x = 5, y = 1 })
assert(path[1].x == 1 and path[#path].x == 5 and path[#path].y == 1)
```

**State shape.** `ExploredState` stores discoveries by identity; bounds and points define coordinate conversion. Update
`State` records sample/revision cadence; `Viewport` contains projected markers.

**Operations.** Signatures: [coordinates](../api-signatures.md#coremapcoordinates),
[exploration](../api-signatures.md#coremapexploration), [geometry](../api-signatures.md#coremapgeometry),
[grid-path](../api-signatures.md#coremapgrid-path), [polyline](../api-signatures.md#coremappolyline),
[renderer](../api-signatures.md#coremaprenderer), [updates](../api-signatures.md#coremapupdates),
[viewport](../api-signatures.md#coremapviewport).

**Required host operations.** Supply catalog normalization, marker-kind decoding, reveal radius, surface policy,
observed position/time and marker revisions. The game renders native UI. For a grid path, supply the grid size, an
`open` rule per cell and, optionally, a `pass` rule for steps into closed cells such as a building's own footprint.

**Runnable example.** `lute run tools/gate.luau --file src/core/map/exploration.verify.luau --name "reveals the configured boundary once without mutating prior state or another zone"`

**Invariants.** A discovery presents once. Zones do not share mutable discoveries. Coordinates clamp to valid bounds;
only tracked waypoints clamp to the viewport edge. A grid path starts at the start cell and ends at the goal cell, or is
empty. It moves in eight directions and never cuts a diagonal past a closed corner. Its cost is the lowest available
within the search budget, which defaults to every cell. A closed goal moves to the nearest open cell within `snap`
rings, which default to none.

Markers are due on the first sample and whenever `markerRevision` rises above the revision last drawn. A sample with an
older revision is still accepted and can still pan. It emits no markers, and the stored revision does not move. To draw
again after a revision counter restarts, pass `emptyState()`.

`simplifyPolyline` and `smoothPolyline` return a new list of new point tables. Editing a returned point never changes
the input route, and neither function freezes its result.
Route copies and marker revisions appear in [map.luau](../../examples/snippets/map.luau):
```luau
local route = Map.polyline.simplifyPolyline(path, 0.5)
assert(#route == 4 and route[1] ~= path[1] and route[1].x == 1)
route[1].x = 0.5
assert(path[1].x == 1)
local smooth = Map.polyline.smoothPolyline(route)
assert(#smooth == 6 and smooth[1] ~= route[1] and smooth[1].x == 0.5)
local updates = Map.updates.new(4)
local shown = assert(updates.transition(updates.emptyState(), { atSeconds = 0, player = marker, markerRevision = 2 }))
local stale = assert(updates.transition(shown.state, { atSeconds = 0.1, player = marker, markerRevision = 1 }))
assert(shown.output.markers ~= nil and stale.output.markers == nil and stale.state.markerRevision == 2)
```

`compose` asks the surface policy first. For a disabled surface it returns the surface, a copy of the prior update state
and no viewport. It does not call the update policy then. So a disabled surface accepts a missing or malformed sample,
catalog, zone and image scale. It still refuses an unknown input field, a declined surface and a prior state that is not
a table of numbers. The update state does not advance while the surface is disabled. The first enabled sample is
therefore compared with the state from before the surface was hidden.

## motion

Choose a moving character's gait from its speed without flicker, and time an action's anticipation, contact and recovery
onto an animation clip.

Settle a gait from the speed sampled each frame and time an action's phase and clip position, as in [motion.luau](../../examples/snippets/motion.luau):
```luau
local Motion = require("@play/src/core/motion")

local Locomotion = Motion.locomotion
local config = {
	gaits = { { name = "idle", speed = 0 }, { name = "walk", speed = 0.5 }, { name = "run", speed = 10 } },
	settle = 0.15,
}
local tracker = Locomotion.new(config)
assert(Locomotion.step(config, tracker, 6, 0) == "walk")
assert(Locomotion.step(config, tracker, 12, 0.05) == "walk")
assert(Locomotion.step(config, tracker, 12, 0.2) == "run")
assert(Locomotion.step(config, tracker, 0, 0.25) == "idle")
local swing: Motion.ActionTiming = { anticipation = 0.2, contact = 0.1, recovery = 0.3 }
local marks: Motion.ActionMarks = { contact = 0.4, recovery = 0.5, ending = 1 }
assert(Motion.action.phase(swing, 0.5) == "hold")
assert(Motion.action.phase(swing, 0.5, 0.05) == "contact")
local position, speed = Motion.action.position(swing, 0.1, marks)
assert(position == 0.2 and speed == 2)
```

**State shape.** `Settle` holds the gait shown, when it started and how long each other candidate has been seen since.
`Timing` gives an action's phase lengths in seconds; `Marks` gives the clip positions of contact, optional recovery and
the end.

**Operations.** Signatures: [action](../api-signatures.md#coremotionaction),
[locomotion](../api-signatures.md#coremotionlocomotion), [pose](../api-signatures.md#coremotionpose),
[blend](../api-signatures.md#coremotionblend).

`phase(timing, elapsed, confirmed?, refused?)` names the part of the action. `position(timing, elapsed, marks)` returns
the clip position in seconds and the playback speed. It treats the outcome as known from the start.

`settle` and `step` update the caller-owned `Settle` in place and return the gait shown.

### Pose and blend

`pose` holds the rig arithmetic and `blend` combines clips into one pose. Both work on plain tables, so a pose can be
solved and checked without the engine.

Cross-fade two gait clips, lay an action over one arm, add a procedural layer and resolve the part frames, as in [motion.luau](../../examples/snippets/motion.luau):
```luau
local fade = Motion.blend.new("idle")
local weights = Motion.blend.fade(fade, "walk", 0.1, 0.2)
local breath = { waist = { 2, 0, 0 } }
local transforms = Motion.blend.solve({
	base = {
		{ clip = idle, position = 0, weight = weights.idle },
		{ clip = stride, position = 0.25, weight = weights.walk },
	},
	overlays = { { clip = cut, position = position, weight = 1, joints = { elbow = true } } },
	layers = { { pose = breath, weight = Motion.blend.envelope(0.1, 0.1, 0.3) } },
})
local parts = Motion.pose.forward(rig, transforms)
assert(weights.idle == 0.5 and weights.walk == 0.5 and parts.arm ~= nil)
```

A `Pose` maps a joint name to `{ rx, ry, rz, x, y, z }`: degrees applied in X, Y, Z order, then an optional offset. A
`Matrix` is twelve numbers: the position, then the rotation by rows, in the order of the engine's
`CFrame:GetComponents()`. A `Clip` has frames in rising time from zero. Its easing is `"Cubic"` between frames unless it
says `"Linear"`. A joint that a frame leaves out is at rest there. `sample(clip, at)` holds the ends of a clip or wraps
a `looped` one. `duration(clip)` returns its length and raises when its times do not rise, so call it once when you load
a clip.

`solve(request)` returns one transform for each joint, in three steps:

1. It mixes the `base` tracks by weight. The weights need not total one.
2. It lays each of the `overlays` over the result by its weight, on the joints of its mask or on all of its joints.
3. It adds the `layers`, whose joint values are summed first.

Take the position of an action overlay from `action.position` and the target of `fade` from `locomotion.step`.
`fade(state, target, dt, seconds)` updates its caller-owned `Fade` in place and returns the weights, which always total
one. `approach` eases by a time constant and gives the same result at any frame rate. `ramp` moves at a constant rate,
and `envelope` rises and falls once.

`forward(rig, transforms)` returns the frame of every part relative to the rig's root. A rig with a cycle, or a part
without a motor, raises. `reach(rig, frames, chain, target, pole)` solves a two-bone limb, such as a leg or an arm, so
that its last part meets the `target` frame and bends toward `pole`.
It returns the three joint transforms and the new part frames, or nil with `target_unreachable` or `pole_invalid`. Keep the clip's own pose after a refusal.
```sh
lute run tools/gate.luau --file src/core/motion/pose.lute.verify.luau --file src/core/motion/blend.lute.verify.luau
```

**Required host operations.** Supply the character's speed and the time each frame, gaits in rising speed with the first
one as rest, and any airborne state such as jump or fall as a `settle` candidate. For an action, supply the seconds
since it started and, once the outcome is known, the seconds since then; a game whose simulation already decided the
outcome passes the elapsed time. The game plays the clips on its own animator at the returned position and speed.

**Runnable example.** `lute run tools/gate.luau --file src/core/motion/locomotion.verify.luau --name "holds a gait through a brief flicker and switches once the new gait settles"`

**Invariants.** A gait changes only after the new one is seen for the settle time, except a return to rest, which is
immediate. When several candidates compete, the one seen longest wins, and a tie goes to the first name in order. An
action waits in `hold` until its outcome is confirmed, then plays contact and recovery for their full lengths; a refused
action plays recovery only. A held action stays in contact after recovery. During anticipation the clip reaches its
contact mark exactly as anticipation ends, and the clip position never passes its end.
