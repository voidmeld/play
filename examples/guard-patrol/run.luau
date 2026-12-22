--!strict

local Circuit = require("../../src/core/actors/circuit")

local rotation = Circuit.compile({
	{ point = { x = 0, z = 0 }, wait = 3 },
	{ point = { x = 6, z = 0 }, wait = 3 },
}, 2)
local first, relief = rotation(2), rotation(2 + 6)
assert(first.resting and relief.resting and first.index ~= relief.index)
assert(rotation(4).point.x == 2 and rotation(10).point.x == 4)
assert(rotation(12).index == first.index)
print("Guard patrol: two posts, a rest at each and a relief on schedule passed")

return rotation
