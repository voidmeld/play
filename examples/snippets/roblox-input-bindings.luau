--!strict

local Bindings = require("@play/src/roblox/input-bindings")

local actions: { Bindings.Action<string> } = {
	{
		id = "jump",
		context = "world",
		keyboard = { "Space" },
		gamepad = "ButtonA",
		touch = "button",
		affordance = "Jump",
	},
	{
		id = "mount",
		context = "world",
		keyboard = { "H", "G" },
		gamepad = "ButtonX",
		chord = "ButtonL1",
		touch = "button",
		affordance = "Mount",
	},
	{ id = "close", context = "menu", keyboard = { "Escape" }, touch = "screen", affordance = "Close" },
}
local labels = { ButtonA = "A", ButtonX = "X", ButtonL1 = "LB", Escape = "Esc" }
local keys: { [string]: number } = { Space = 32, H = 104, G = 103, ButtonA = 1000, ButtonX = 1002, ButtonL1 = 1004 }
local heldChord = false
local function held(name: string): boolean
	return heldChord and name == "ButtonL1"
end

local bindings = Bindings.create(actions, labels, "ButtonL1")
assert(bindings.keyboardLabel("close") == "Esc" and bindings.gamepadLabel("mount") == "LB+X")
assert(bindings.matches("jump", "ButtonA") and not bindings.matches("mount", "ButtonX"))
assert(bindings.matchesCode("mount", keys.G, keys))
assert(not bindings.matchesInput("mount", keys.ButtonX, keys, held))
heldChord = true
assert(bindings.matchesInput("mount", keys.ButtonX, keys, held))
assert(#bindings.forContext("world") == 2)

assert(bindings.CHORD_MODIFIER == "ButtonL1" and #bindings.actions == 3 and table.isfrozen(bindings.actions))
assert(bindings.get("jump").affordance == "Jump" and bindings.primaryKeyboard("mount") == "H")
assert(#bindings.keyboardNames("mount") == 2 and bindings.gamepad("close") == nil)
assert(bindings.gamepadLabel("close") == nil and bindings.keyboardLabel("jump") == "Space")
assert(not pcall(bindings.get, "unlisted"))
