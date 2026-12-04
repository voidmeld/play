--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./route")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("route", function()
		it("samples and projects across duplicate waypoints", function()
			local path: { Module.Point } = { { x = 0, z = 0 }, { x = 0, z = 0 }, { x = 4, z = 0 } }
			expect(Module.length(path)):toBe(4)
			expect(Module.nearestS(path, { x = 3, z = 2 })):toBe(3)
			expect(Module.pointAt(path, 8).x):toBe(4)
		end)
	end)
end
