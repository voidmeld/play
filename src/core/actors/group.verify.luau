--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./group")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("group", function()
		it("stops at the endpoint and rotates the member offset", function()
			local d, p, h = Module.advance({ { x = 0, z = 0 }, { x = 3, z = 4 } }, 2, 5, 2)
			expect(d):toBe(5)
			local slot = Module.slot(p, h, 0, 5)
			expect(math.round(slot.x)):toBe(-1)
			expect(math.round(slot.z)):toBe(7)
		end)
	end)
end
