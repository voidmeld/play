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
assert(Motion.action.phase(swing, 0.1) == "anticipation")
assert(Motion.action.phase(swing, 0.5, 0.2) == "recovery")
assert(Motion.action.phase(swing, 2, 1.5) == "done")
assert(Motion.action.phase(swing, 0.1, nil, true) == "recovery")
assert(Motion.action.phase(swing, 0.3, nil, true) == "done")
local ending = Motion.action.position(swing, 5, marks)
assert(ending == 1)

local idle: Motion.PoseClip = { frames = { { time = 0, pose = { waist = { 0, 0, 0 }, elbow = { 10, 0, 0 } } } } }
local stride: Motion.PoseClip = {
	looped = true,
	frames = { { time = 0, pose = { waist = { 0, 10, 0 } } }, { time = 1, pose = { waist = { 0, -10, 0 } } } },
}
local cut: Motion.PoseClip = {
	frames = { { time = 0, pose = { elbow = { 10, 0, 0 } } }, { time = 1, pose = { elbow = { 90, 0, 0 } } } },
}
local origin = Motion.pose.identity()
local rig: Motion.PoseRig = {
	root = "base",
	motors = {
		waist = { parent = "base", child = "torso", c0 = origin, c1 = origin },
		elbow = { parent = "torso", child = "arm", c0 = origin, c1 = origin },
	},
}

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
