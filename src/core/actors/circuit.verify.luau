--!strict

local Bdd = require("@verify/src/bdd")
local Circuit = require("./circuit")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("circuit", function()
		test.it("samples waits, travel, arrival and repeated cycles from absolute time", function()
			local sample =
				Circuit.compile({ { point = { x = 0, z = 0 }, wait = 2 }, { point = { x = 4, z = 0 }, wait = 1 } }, 2)
			test.expect(sample(1).resting):toBe(true)
			test.expect(sample(2).resting):toBe(false)
			test.expect(sample(3).point.x):toBe(2)
			test.expect(sample(4).index):toBe(2)
			test.expect(sample(706).point.x):toBe(2)
		end)
		test.it("holds a stationary post indefinitely", function()
			local sample = Circuit.compile({ { point = { x = 9, z = 1 }, wait = 0 } }, 3)
			test.expect(sample(123).resting):toBe(true)
			test.expect(sample(123).point.x):toBe(9)
		end)
	end)
end
