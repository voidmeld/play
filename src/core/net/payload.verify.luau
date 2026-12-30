--!strict

local Bdd = require("@verify/src/bdd")
local Payload = require("./payload")
local Result = require("../../kernel/result")
local Spec = require("../../../tools/fixtures/spec")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local decoder = Payload.create({
	bounds = { maxArguments = 3, maxEntries = 4, maxDepth = 2, maxString = 8, maxKey = 4 },
	atom = function(value: unknown): boolean
		return typeof(value) == "vector"
	end,
})

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("bounded payload graph", function()
		it("copies data graphs, preserves aliases, nil positions and admitted native atoms", function()
			local shared = { a = 1 }
			local source = { a = shared, b = shared }
			local decoded = Result.unwrap(decoder.decode(nil, source, vector.create(1, 2, 3)))
			Spec.is(decoded.n, 3, decoded[1], nil)
			local owned = assert(Value.raw(decoded[2]))
			Spec.is(owned.a == owned.b, true, owned.a == shared, false, decoded[3], (vector.create(1, 2, 3)))
		end)
		it(
			"refuses each graph bound, cycles, metatables and executable values, then accepts a corrected request",
			function()
				local cycle: { [string]: unknown } = {}
				cycle.a = cycle
				local invalid: { unknown } = {
					cycle,
					setmetatable({}, {}),
					{ a = { b = {} } },
					{ a = 1, b = 2, c = 3, d = 4, e = 5 },
					{ abcde = true },
					string.rep("x", 9),
					math.huge,
					function() end,
					coroutine.create(function() end),
					{ [true] = 1 },
				}
				for _, raw in invalid do
					expect(decoder.decode(raw).ok):toBe(false)
				end
				Spec.is(decoder.decode(1, 2, 3, 4).ok, false, decoder.decode({ a = 1 }, nil, true).ok, true)
			end
		)
	end)
end
