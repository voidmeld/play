--!strict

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

assert(Locomotion.classify(config, 9.9) == "walk" and Locomotion.classify(config, 10) == "run")
local replicated = Locomotion.new(config)
local walking, shown = Locomotion.advance(config, replicated, "walk", 0)
assert(shown == "walk" and replicated.state == nil and walking.state == "walk")
assert(Motion.action.phase(swing, 0.1) == "anticipation")
assert(Motion.action.phase(swing, 0.5, 0.2) == "recovery")
assert(Motion.action.phase(swing, 2, 1.5) == "done")
assert(Motion.action.phase(swing, 0.1, nil, true) == "recovery")
assert(Motion.action.phase(swing, 0.3, nil, true) == "done")
local ending = Motion.action.position(swing, 5, marks)
assert(ending == 1)
