--!strict

local Bdd = require("@verify/src/bdd")
local Roblox = require("@verify/src/roblox")
local Spec = require("../../tools/fixtures/spec")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

local function identity(overrides: { leaseRevision: number?, sessionId: string? }): Transfer.Identity
	return {
		userId = 7,
		characterId = "c1",
		key = "k1",
		sessionId = overrides.sessionId or "s1",
		acquisitionId = "a1",
		leaseRevision = overrides.leaseRevision or 1,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profile transfer", function()
		it("refuses a known stale identity before running its mutating callback", function()
			local balance = 10
			local result = Transfer.settle(
				function(_userId): Transfer.Identity?
					return identity({ leaseRevision = 2 })
				end,
				7,
				identity({}),
				true,
				function(): Transfer.Result
					balance -= 1
					return { ok = true, outcome = "committed" }
				end
			)
			Spec.is(result.reason, "session_replaced", result.outcome, "not_durable", balance, 10)
		end)
		it("compares completion against an owned identity snapshot", function()
			local current = {
				userId = 7,
				characterId = "c1",
				key = "k1",
				sessionId = "s1",
				acquisitionId = "a1",
				leaseRevision = 1,
			}
			local result = Transfer.settle(
				function(_userId): Transfer.Identity?
					return current
				end,
				7,
				current,
				true,
				function(): Transfer.Result
					current.leaseRevision = 2
					return { ok = true, outcome = "committed" }
				end
			)
			Spec.is(result.ok, false, result.reason, "session_replaced", current.leaseRevision, 2)
		end)
		it("contains identity observation failures before and after the write", function()
			for _, failedRead in { 1, 2 } do
				local reads, writes = 0, 0
				local result = Transfer.settle(
					function(_userId): Transfer.Identity?
						reads += 1
						if reads == failedRead then
							error("identity_unavailable", 0)
						end
						return identity({})
					end,
					7,
					identity({}),
					true,
					function(): Transfer.Result
						writes += 1
						return { ok = true, outcome = "committed" }
					end
				)
				Spec.is(result.ok, false, result.outcome, "not_durable", result.reason, "profile_unavailable")
				expect(writes):toBe(failedRead - 1)
			end
		end)
		it("keeps a completed effect uncertain when its suspended write loses the session", function()
			local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
			local current = identity({})
			local held: thread? = nil
			local result: Transfer.Result? = nil
			local effects = 0
			environment.scheduler.spawn(function()
				result = Transfer.settle(
					function(_userId): Transfer.Identity?
						return current
					end,
					7,
					current,
					true,
					function(): Transfer.Result
						effects += 1
						environment.scheduler.block(function(pending)
							held = pending
						end)
						return { ok = true, outcome = "committed" }
					end
				)
			end)
			expect(held == nil):toBe(false)
			current = identity({ leaseRevision = 2 })
			environment.scheduler.resume(assert(held))
			environment.step(0)
			Spec.is(assert(result).outcome, "not_durable", assert(result).reason, "session_replaced")
			expect(effects):toBe(1)
			expect(environment.scheduler.failures):toEqual({})
		end)
		it("matches a session only when every lease field agrees", function()
			expect(Transfer.sameSession(identity({}), identity({}))):toBe(true)
			expect(Transfer.sameSession(identity({}), identity({ leaseRevision = 2 }))):toBe(false)
			expect(Transfer.sameSession(identity({}), identity({ sessionId = "s2" }))):toBe(false)
			Spec.is(Transfer.sameSession(identity({}), nil), false, Transfer.sameSession(nil, nil), false)
		end)

		it("reads the profile and its context, or neither", function()
			local profile = { gold = 3 }
			local reader = {
				profile = function(_context: Transfer.Identity)
					return {
						peek = function(): { gold: number }?
							return profile
						end,
					}
				end,
			}
			local found, context = Transfer.profileFor(reader, function(_userId: number): Transfer.Identity?
				return identity({})
			end, 7)
			Spec.is(found == profile, true, context ~= nil, true)
			local missing, none = Transfer.profileFor(reader, function(_userId: number): Transfer.Identity?
				return nil
			end, 7)
			Spec.is(missing == nil, true, none == nil, true)
		end)

		it("settles a write and reports a replaced session or a failed write as not durable", function()
			local current = identity({})
			local committed: Transfer.Result = { ok = true, outcome = "committed", reason = nil }
			local function contextFor(_userId: number): Transfer.Identity?
				return current
			end
			expect(Transfer.settle(contextFor, 7, identity({}), true, function(): Transfer.Result
				return committed
			end).outcome):toBe("committed")
			local replaced = Transfer.settle(
				contextFor,
				7,
				identity({ leaseRevision = 9 }),
				true,
				function(): Transfer.Result
					return committed
				end
			)
			Spec.is(replaced.outcome, "not_durable", replaced.reason, "session_replaced")
			expect(Transfer.settle(contextFor, 7, identity({ leaseRevision = 9 }), false, function(): Transfer.Result
				return committed
			end).ok):toBe(true)
			local failed = Transfer.settle(contextFor, 7, identity({}), true, function(): Transfer.Result
				error("store down")
			end)
			Spec.is(failed.outcome, "not_durable", failed.reason, "profile_unavailable")
		end)

		it("refuses a second entry for a busy key and releases the key after an error", function()
			local busy: { [number]: boolean } = {}
			local inner: string? = nil
			local outer = Transfer.exclusive(busy, 1, "busy", function(): string
				inner = Transfer.exclusive(busy, 1, "busy", function(): string
					return "ran"
				end)
				return "done"
			end)
			Spec.is(outer, "done", inner, "busy", busy[1] == nil, true)
			local raised = pcall(Transfer.exclusive, busy, 1, "busy", function(): string
				error("boom")
			end)
			Spec.is(raised, false, busy[1] == nil, true)
		end)
	end)
end
