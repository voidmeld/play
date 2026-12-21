--!strict

local Camera = require("@play/src/roblox/camera")
local distance = Camera.fitDistance({
	{ right = -4, up = 0, forward = -1, radius = 2 },
	{ right = 4, up = 0, forward = 1, radius = 3 },
}, 390 / 844, 70, 0.8)
assert(distance > 0)
