# Input adapters

[API reference](../api.md) · [Signatures](../api-signatures.md)

## roblox-input-bindings

Project configured keyboard/gamepad bindings, labels and chords.

[roblox-input-bindings.luau](../../examples/snippets/roblox-input-bindings.luau) begins with its require:
```luau
local Bindings = require("@play/src/roblox/input-bindings")
```

Create the binding table from your action list, display labels and chord modifier, then match raw input and read device labels, as in [roblox-input-bindings.luau](../../examples/snippets/roblox-input-bindings.luau):
```luau
local bindings = Bindings.create(actions, labels, "ButtonL1")
assert(bindings.keyboardLabel("close") == "Esc" and bindings.gamepadLabel("mount") == "LB+X")
assert(bindings.matches("jump", "ButtonA") and not bindings.matches("mount", "ButtonX"))
assert(bindings.matchesCode("mount", keys.G, keys))
assert(not bindings.matchesInput("mount", keys.ButtonX, keys, held))
heldChord = true
assert(bindings.matchesInput("mount", keys.ButtonX, keys, held))
assert(#bindings.forContext("world") == 2)
```

**State shape.** `Action<C>` rows describe identity, context, keys, chord and touch affordance; the returned binding
table indexes them.

**Operations.** Signatures: [input-bindings](../api-signatures.md#robloxinput-bindings).

**Required host operations.** Supply action rows, labels, modifier, enum-like key values and held-button query. Bind
native events in the game.

**Runnable example.** `lute run examples/input-bindings/run.luau`

The [complete example](../../examples/input-bindings/run.luau) includes configuration and executable assertions.

**Invariants.** Chorded gamepad actions require the held modifier. Keyboard admission is independent. Context filtering
returns only matching actions.

## roblox-input-contexts

Resolve native readiness against one deadline and adopt server templates.

[roblox-input-contexts.luau](../../examples/snippets/roblox-input-contexts.luau) begins with its require:
```luau
local Contexts = require("@play/src/roblox/input-contexts")
```

Mount your planned server contexts through the surface operations, bind lookup to your instance operations and wait for an authored context and its actions under one deadline, as in [roblox-input-contexts.luau](../../examples/snippets/roblox-input-contexts.luau):
```luau
local mounted = Contexts.mount(plan, surfaces, phases)
assert(mounted.phase == "ready" and #mounted.names == 2)
local input = Contexts.create(host)
local context = input.context(root, { "World" }, { "Jump" }, 5)
assert(context == world)
local action = input.action(context, "Jump")
assert(action == jump)
```

**State shape.** `Template`, `Surfaces` and frozen `Mounted` readback describe context ownership.

**Operations.** Signatures: [input-contexts](../api-signatures.md#robloxinput-contexts).

**Required host operations.** Inject find/wait, clock, context/action conversion, names/minimum wait, surface queries
and adoption.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/input-contexts.verify.luau --name "reuses existing server contexts and fails closed when their query throws"`

**Invariants.** Readiness shares a deadline across the path. Wrong-class/missing actions refuse. Failed adoption/query
cannot report a successful mount.

## roblox-input-profile

Coordinate device reach, action coverage and rollback-safe sessions.

[roblox-input-profile.luau](../../examples/snippets/roblox-input-profile.luau) begins with its require:
```luau
local Profiles = require("@play/src/roblox/input-profile")
```

Create the profiles with your phase names and start a session over your bind, thumbstick, dispatch and intent operations, as in [roblox-input-profile.luau](../../examples/snippets/roblox-input-profile.luau):
```luau
local input = Profiles.create(profiles, { mounted = "mounted", refused = "refused" })
assert(input.parity(input.profile("travel")) and #input.reach(input.profile("travel"), "touch") == 3)
local session = input.start({
	profile = "travel",
	owns = { "move", "select", "confirm" },
	bind = bind,
	thumbstick = thumbstick,
	dispatch = dispatch,
	intent = intent,
})
assert(session.phase == "mounted" and session.press and session.move and session.stop)
assert(session.press("confirm", "gamepad") and session.move({ x = 0, y = 1 }, "keyboard"))
assert(not session.press("dodge", "keyboard"))
session.stop()
```

**State shape.** `Profile` lists actions and affordances; `Session` owns admitted bindings until stop.

**Operations.**
- [input-profile](../api-signatures.md#robloxinput-profile): `create`; returned operations `coverage`, `deviceOfInputName`, `parity`, `profile`, `reach`, `start` and the constant `DEVICES`.

`DEVICES` is the frozen list `keyboard`, `gamepad`, `touch`. `deviceOfInputName(name)` maps a native input type name to
a device. A name starting with `Gamepad` is `gamepad` and one starting with `Touch` is `touch`. `Keyboard` and any name
starting with `Mouse` are `keyboard`. Any other value, including a non-string, returns nil.

`start` checks in a fixed order and returns the first refusal. First it refuses `dependencies_invalid` when the
dependency table has a metatable or an unknown field. It gives the same reason when any of `profile`, `owns`, `bind`,
`thumbstick`, `dispatch` and `intent` is missing. So a missing dependency is reported before an unknown profile. Next it
refuses `profile_unknown`, then `device_parity_broken`. Then it refuses `dependencies_invalid` when `owns` is not a
table or an operation is not a function. Last come `owned_actions_invalid`, then `thumbstick_mount_failed` or
`action_bind_failed` while mounting.

**Required host operations.** Inject bind, thumbstick, dispatch, intent and existing screen/button surfaces.

**Runnable example.** `lute run tools/gate.luau --file src/roblox/input-profile.verify.luau --name "routes buttons, screen actions and movement across devices and rejects input after stop"`

**Invariants.** Partial mounts roll back. Coverage is exclusive. Input after stop is ignored and owned bindings are
released.

## roblox-thumbstick

Convert touch displacement into dead-zone movement and a bounded knob.

Create a pad from your radius, dead zone and touch zone, anchor it at the first touch and read the movement vector from each drag, as in [roblox-thumbstick.luau](../../examples/snippets/roblox-thumbstick.luau):
```luau
local Thumbstick = require("@play/src/roblox/thumbstick")

local touch = { x = 120, y = 400 }

local pad = Thumbstick.create({ radiusPx = 50, deadZone = 0.2, zoneWidth = 0.4, zoneHeight = 0.5 })
local stick = pad.anchorAt(touch)
local resting = pad.drag(stick, { x = 125, y = 400 })
local pushed = pad.drag(stick, { x = 120, y = 300 })
local half = pad.drag(stick, { x = 150, y = 400 })
local released = pad.release()
```

**State shape.** `Stick = { anchor, knob, vector }`; each `Vec2` is `{ x, y }`.

**Operations.** Signatures: [thumbstick](../api-signatures.md#robloxthumbstick).

**Required host operations.** Supply radius/dead-zone/screen-zone tuning and observed touch points. The game tracks
touches, draws UI and submits movement.

**Runnable example.** `lute run examples/thumbstick/run.luau`

The [complete example](../../examples/thumbstick/run.luau) includes configuration and executable assertions.

**Invariants.** Dead-zone input yields zero. Movement magnitude and knob displacement clamp at the radius. Release
yields zero movement.
