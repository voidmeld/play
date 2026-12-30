--!strict

local Bdd = require("@verify/src/bdd")
local Lock = require("./session-lock")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("session lock", function()
		it("acquisition, renewal, expiry takeover and release preserve exclusive ownership", function()
			local acquired = Lock.tryAcquire({ sessionId = nil, lockExpiry = 0 }, "one", 1, 10)
			expect(acquired.granted):toBe(true)
			local state = assert(acquired.newState)
			Spec.is(Lock.tryAcquire(state, "two", 2, 10).granted, false, Lock.release(state, "two"), nil)
			Spec.is(Lock.isLocked(state, "one", 10), true, Lock.isLocked(state, "one", 11), false)
			local renewed = Lock.tryAcquire(state, "one", 10, 10)
			expect(assert(renewed.newState).lockExpiry):toBe(20)
			local takeover = Lock.tryAcquire(state, "two", 11, 10)
			expect(takeover.reason):toBe("steal")
			expect(Lock.release(assert(takeover.newState), "two")):toEqual({ sessionId = nil, lockExpiry = 0 })
		end)

		it("decodes a stored lock and reads anything unusable as unlocked rather than held", function()
			expect(Lock.copy({ sessionId = "one", lockExpiry = 12 })):toEqual({ sessionId = "one", lockExpiry = 12 })
			expect(Lock.copy({ sessionId = "one", lockExpiry = "12" })):toEqual({ sessionId = "one", lockExpiry = 0 })
			expect(Lock.copy({ sessionId = "one", lockExpiry = math.huge })):toEqual({
				sessionId = "one",
				lockExpiry = 0,
			})
			for _, raw in { nil, "lock", { sessionId = 7, lockExpiry = 12 }, { sessionId = "", lockExpiry = 12 } } do
				expect(Lock.copy(raw).sessionId):toBeNil()
			end
			expect(Lock.copy(setmetatable({ sessionId = "one", lockExpiry = 12 }, {}))):toEqual({
				sessionId = nil,
				lockExpiry = 0,
			})
			local decoded = Lock.copy({ sessionId = "one", lockExpiry = 12 })
			expect(Lock.tryAcquire(decoded, "two", 11, 10).granted):toBe(false)
			expect(Lock.tryAcquire(Lock.copy(false), "two", 11, 10).reason):toBe("unlocked")
		end)
	end)
end
