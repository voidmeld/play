--!strict

local Profiles = require("@play/src/roblox/input-profile")

local profiles: { [string]: Profiles.Profile } = {
	travel = {
		id = "travel",
		actions = {
			{ id = "move", keyboard = "WASD", gamepad = "Thumbstick1", touch = "thumbstick" },
			{ id = "select", keyboard = "Tab", gamepad = "ButtonR3", touch = "button" },
			{ id = "confirm", keyboard = "Return", gamepad = "ButtonA", touch = "screen" },
		},
	},
}
local routed: { string } = {}
local bound: { string } = {}
local releases = 0
local function bind(action: Profiles.Action, _touch: boolean, _handler: (Profiles.Device) -> ()): () -> ()
	table.insert(bound, action.id)
	return function()
		releases += 1
	end
end
local function thumbstick(handler: ({ x: number, y: number }) -> ()): () -> ()
	handler({ x = 0.5, y = 0 })
	return function()
		releases += 1
	end
end
local function dispatch(id: string, device: Profiles.Device)
	table.insert(routed, id .. ":" .. device)
end
local function intent(vector: { x: number, y: number }, device: Profiles.Device)
	table.insert(routed, ("move(%g,%g):%s"):format(vector.x, vector.y, device))
end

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

assert(table.concat(routed, " ") == "move(0.5,0):touch confirm:gamepad move(0,1):keyboard")
assert(#bound == 1 and bound[1] == "select" and releases == 2)
assert(not session.press("confirm", "touch") and not session.move({ x = 1, y = 0 }, "touch"))
local unknown = input.start({
	profile = "combat",
	owns = { "move" },
	bind = bind,
	thumbstick = thumbstick,
	dispatch = dispatch,
	intent = intent,
})
assert(unknown.phase == "refused" and unknown.reason == "profile_unknown")
assert(input.start({ profile = "travel", owns = { "move" } }).reason == "dependencies_invalid")
local unowned = input.start({
	profile = "travel",
	owns = { "dodge" },
	bind = bind,
	thumbstick = thumbstick,
	dispatch = dispatch,
	intent = intent,
})
assert(unowned.phase == "refused" and unowned.reason == "owned_actions_invalid" and unowned.press == nil)
assert(input.coverage(profiles.travel, { { "move" }, { "select", "confirm" } }))
assert(not input.coverage(profiles.travel, { { "move" } }))
assert(input.deviceOfInputName("Gamepad1") == "gamepad" and input.deviceOfInputName("MouseButton1") == "keyboard")
assert(input.deviceOfInputName("Touch") == "touch" and input.deviceOfInputName("Gyro") == nil)
