--!strict

local Bdd = require("@verify/src/bdd")
local Lease = require("./lease")
local Result = require("./result")
local Verify = require("@verify/src/core")

local rules = Lease.configure({
	maxRevision = 10,
	maxTime = 100,
	sessionIdLimit = 16,
	acquisitionIdLimit = 16,
	integerTime = false,
})

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("lease generations", function()
		it(
			"retains acquisition identity through replay, renewal and release without mutating the prior state",
			function()
				local initial: Lease.State = { revision = 0, expiresAt = 0 }
				local request = { sessionId = "owner", acquisitionId = "first", now = 1.5, ttl = 10 }
				local acquired = Result.unwrap(rules.acquire(initial, request))
				expect(acquired.kind):toBe("acquired")
				expect(Result.unwrap(rules.acquire(acquired.state, request)).kind):toBe("owned")
				local expected = { sessionId = "owner", acquisitionId = "first", revision = 1, now = 2, ttl = 10 }
				local renewed = Result.unwrap(rules.renew(acquired.state, expected)).state
				expect(renewed.revision):toBe(2)
				expect(renewed.expiresAt):toBe(12)
				expect(rules.release(renewed, expected).ok):toBe(false)
				local released = Result.unwrap(
					rules.release(renewed, { sessionId = "owner", acquisitionId = "first", revision = 2 })
				)
				expect(released.state.revision):toBe(3)
				expect(released.state.sessionId):toBeNil()
				expect(initial.revision):toBe(0)
				expect(acquired.state.expiresAt):toBe(11.5)
			end
		)

		it("advances an opt-in fencing token only when ownership changes hands", function()
			local rules = Lease.configure({
				maxRevision = 10,
				maxTime = 100,
				sessionIdLimit = 16,
				acquisitionIdLimit = 16,
				integerTime = false,
				fenced = true,
			})
			local initial: Lease.State = { revision = 0, expiresAt = 0 }
			local first = { sessionId = "owner", acquisitionId = "first", now = 1, ttl = 10 }
			local acquired = Result.unwrap(rules.acquire(initial, first)).state
			expect(acquired.fence):toBe(1)
			expect(Result.unwrap(rules.acquire(acquired, first)).state.fence):toBe(1)
			local renewal = { sessionId = "owner", acquisitionId = "first", revision = 1, now = 2, ttl = 10 }
			local renewed = Result.unwrap(rules.renew(acquired, renewal)).state
			expect(renewed.revision):toBe(2)
			expect(renewed.fence):toBe(1)
			local released = Result.unwrap(
				rules.release(renewed, { sessionId = "owner", acquisitionId = "first", revision = 2 })
			).state
			expect(released.sessionId):toBeNil()
			expect(released.fence):toBe(1)
			local next = { sessionId = "other", acquisitionId = "second", now = 3, ttl = 10 }
			local takeover = Result.unwrap(rules.acquire(released, next)).state
			expect(takeover.fence):toBe(2)
			expect(takeover.revision):toBe(4)
			local expired =
				Result.unwrap(rules.acquire(takeover, { sessionId = "third", acquisitionId = "x", now = 20, ttl = 1 }))
			expect(expired.state.fence):toBe(3)
			local unfenced = Result.unwrap(rules.acquire({ revision = 0, expiresAt = 0, fence = 0 }, first)).state
			expect(unfenced.fence):toBe(1)
			local plain = Lease.configure({
				maxRevision = 10,
				maxTime = 100,
				sessionIdLimit = 16,
				acquisitionIdLimit = 16,
				integerTime = false,
			})
			local domainFence = { revision = 1, expiresAt = 5, sessionId = "owner", acquisitionId = "first", fence = 0 }
			expect(Result.unwrap(plain.copy(domainFence)).fence):toBeNil()
			for _, value in
				{
					{ revision = 0, expiresAt = 0, fence = -1 },
					{ revision = 0, expiresAt = 0, fence = 1.5 },
					{ revision = 0, expiresAt = 0, fence = "1" },
					{ revision = 1, expiresAt = 5, sessionId = "owner", acquisitionId = "first", fence = 0 },
				}
			do
				expect(rules.copy(value).ok):toBe(false)
			end
			expect(Result.reason(rules.acquire({ revision = 0, expiresAt = 0, fence = 10 }, first))):toBe(
				"revision_max"
			)
		end)

		it("keeps uncertain ownership closed and rejects invalid state and time", function()
			local held: Lease.State = { revision = 1, sessionId = "other", acquisitionId = "prior", expiresAt = 10 }
			local request: {
				sessionId: string,
				acquisitionId: string,
				now: number,
				ttl: number,
				liveness: Lease.Liveness?,
			} =
				{ sessionId = "owner", acquisitionId = "next", now = 9, ttl = 10 }
			expect(rules.acquire(held, request).ok):toBe(false)
			request.liveness = "dead"
			expect(Result.unwrap(rules.acquire(held, request)).state.revision):toBe(2)
			request.now, request.liveness = 11, "alive"
			expect(rules.acquire(held, request).ok):toBe(false)
			request.liveness = "unknown"
			expect(rules.acquire(held, request).ok):toBe(true)
			request.ttl = math.huge
			expect(rules.acquire(held, request).ok):toBe(false)
			for _, value in
				{
					setmetatable({ revision = 0, expiresAt = 0 }, {}),
					{ revision = 0, expiresAt = 1 },
					{ revision = 0, expiresAt = 0, sessionId = "partial" },
				}
			do
				expect(rules.copy(value).ok):toBe(false)
			end
		end)
	end)
end
