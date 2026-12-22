--!strict

local Circuit = require("../../src/core/actors/circuit")

local day = Circuit.compile({
	{ point = { x = 0, z = 0 }, wait = 4 },
	{ point = { x = 8, z = 0 }, wait = 12 },
}, 2)
local tasks = { "idle", "work" }
local function activity(time: number): string
	local sample = day(time)
	return if sample.resting then tasks[sample.index] else "walk"
end
assert(activity(3) == "idle" and activity(6) == "walk" and activity(8) == "work")
assert(activity(24) == "idle")
print("Resident route: idle, walk and work across one day passed")

return activity
