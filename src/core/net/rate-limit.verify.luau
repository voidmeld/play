--!strict

local Bdd = require("@verify/src/bdd")
local Rate = require("./rate-limit")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("rate limit", function()
		it("keyed budgets isolate senders and preserve the input state", function()
			local budget = { capacity = 2, refillPerSec = 1 }
			local initial: Rate.KeyedState = {}
			local allowed, first = Rate.consume(initial, "one", budget, 0, 2)
			expect(allowed):toBe(true)
			expect(initial.one):toBeNil()
			local denied, exhausted = Rate.consume(first, "one", budget, 0)
			expect(denied):toBe(false)
			local other = Rate.consume(exhausted, "two", budget, 0)
			expect(other):toBe(true)
			local refilled = Rate.consume(exhausted, "one", budget, 1)
			expect(refilled):toBe(true)
		end)

		it("a reversed or invalid clock cannot manufacture tokens", function()
			local config = { capacity = 5, refillPerSec = 1 }
			local spent, bucket = Rate.tryConsume(Rate.newBucket(config, 100), config, 100, 5)
			expect(spent):toBe(true)
			local early, rewound = Rate.tryConsume(bucket, config, 90)
			expect(early):toBe(false)
			expect(rewound.lastRefill):toBe(100)
			local again, after = Rate.tryConsume(rewound, config, 100)
			expect(again):toBe(false)
			expect(after.tokens):toBe(0)
			local invalid, unchanged = Rate.tryConsume(after, config, math.nan)
			expect(invalid):toBe(false)
			expect(unchanged):toEqual({ tokens = 0, lastRefill = 100 })
			local endless = Rate.tryConsume(after, config, math.huge)
			expect(endless):toBe(false)
			local later = Rate.tryConsume(after, config, 101)
			expect(later):toBe(true)
		end)
	end)
end
