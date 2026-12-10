--!strict
local Bdd = require("@verify/src/bdd")
local Stick = require("./thumbstick")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("thumbstick", function()
		test.it("clamps the knob and returns zero past the radius with a full dead zone", function()
			local pad = Stick.create({ radiusPx = 10, deadZone = 1, zoneWidth = 1, zoneHeight = 1 })
			local start = pad.anchorAt({ x = 1, y = 2 })
			local moved = pad.drag(start, { x = 1, y = 22 })
			test.expect(moved.vector):toEqual({ x = 0, y = 0 })
			test.expect(moved.knob):toEqual({ x = 0, y = 10 })
			test.expect(pad.drag(start, { x = 1, y = 22 }, 10, 0.5).vector):toEqual({ x = 0, y = -1 })
		end)
	end)
end
