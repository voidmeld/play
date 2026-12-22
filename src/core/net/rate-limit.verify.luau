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

		it("refuses a negative or non-number cost without charging or crediting the bucket", function()
			local config = { capacity = 5, refillPerSec = 1 }
			local _, bucket = Rate.tryConsume(Rate.newBucket(config, 100), config, 100, 3)
			for _, cost in { -1, -0.5, -math.huge, math.nan, math.huge } do
				local allowed, after = Rate.tryConsume(bucket, config, 101, cost)
				expect(allowed):toBe(false)
				expect(after):toEqual({ tokens = 3, lastRefill = 101 })
				local keyed, state = Rate.consume({ one = bucket }, "one", config, 101, cost)
				expect(keyed):toBe(false)
				expect(state.one):toEqual({ tokens = 3, lastRefill = 101 })
			end
			expect(bucket):toEqual({ tokens = 2, lastRefill = 100 })
			local free, kept = Rate.tryConsume(bucket, config, 100, 0)
			expect(free):toBe(true)
			expect(kept):toEqual({ tokens = 2, lastRefill = 100 })
			local exact, emptied = Rate.tryConsume(bucket, config, 100, 2)
			expect(exact):toBe(true)
			expect(emptied.tokens):toBe(0)
		end)
	end)
end
