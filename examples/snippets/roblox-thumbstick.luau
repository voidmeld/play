--!strict

local Thumbstick = require("@play/src/roblox/thumbstick")

local touch = { x = 120, y = 400 }

local pad = Thumbstick.create({ radiusPx = 50, deadZone = 0.2, zoneWidth = 0.4, zoneHeight = 0.5 })
local stick = pad.anchorAt(touch)
local resting = pad.drag(stick, { x = 125, y = 400 })
local pushed = pad.drag(stick, { x = 120, y = 300 })
local half = pad.drag(stick, { x = 150, y = 400 })
local released = pad.release()

assert(stick.vector.x == 0 and stick.vector.y == 0 and stick.anchor.x == 120)
assert(resting.vector.x == 0 and resting.knob.x == 5)
assert(pushed.vector.x == 0 and pushed.vector.y == 1 and pushed.knob.y == -50)
assert(math.abs(half.vector.x - 0.5) < 1e-9 and half.vector.y == 0 and half.knob.x == 30)
assert(released.x == 0 and released.y == 0 and pad.ZONE_WIDTH_SCALE == 0.4)
