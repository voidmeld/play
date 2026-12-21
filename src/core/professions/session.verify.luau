--!strict
local Bdd = require("@verify/src/bdd")
local Session = require("./session")
local Verify = require("@verify/src/core")

local function sample(now: number): Session.Sample
	return { now = now, x = 10, z = -20, health = 50, alive = true, inCombat = false }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local seen: { { kind: Session.Kind, now: number } } = {}
	local session = Session.create({
		moveTolerance = 3,
		blocked = function(kind: Session.Kind, current: Session.Sample): string?
			table.insert(seen, { kind = kind, now = current.now })
			return if current.arrivalProtected then "protected" else nil
		end,
	})

	describe("profession session", function()
		it("begins a session that records where, when and at what health it started", function()
			local started, reason = session.begin("craft", "recipe-a", 2.5, sample(100))
			expect(reason):toBeNil()
			expect(started):toEqual({
				kind = "craft",
				key = "recipe-a",
				startedAt = 100,
				endsAt = 102.5,
				startX = 10,
				startZ = -20,
				startHealth = 50,
			})
			expect(session.MOVE_TOLERANCE):toBe(3)
			expect(table.isfrozen(session)):toBe(true)
		end)

		it("refuses to begin with a duration that is zero, negative or not finite", function()
			for _, duration in { 0, -1, math.huge, -math.huge, math.nan } do
				local started, reason = session.begin("gather", "node-a", duration, sample(0))
				expect(started):toBeNil()
				expect(reason):toBe("invalid_sample")
			end
		end)

		it("refuses to begin from a sample with a non-finite clock, position or health", function()
			local fields = { "now", "x", "z", "health" }
			for _, field in fields do
				for _, value in { math.huge, -math.huge, math.nan } do
					local current = sample(0)
					if field == "now" then
						current.now = value
					elseif field == "x" then
						current.x = value
					elseif field == "z" then
						current.z = value
					else
						current.health = value
					end
					local started, reason = session.begin("gather", "node-a", 1, current)
					expect(started):toBeNil()
					expect(reason):toBe("invalid_sample")
				end
			end
		end)

		it("refuses to begin while dead, blocked by the host or in combat, in that order", function()
			local current = sample(0)
			current.alive, current.arrivalProtected, current.inCombat = false, true, true
			expect(select(2, session.begin("fish", "pool-a", 1, current))):toBe("dead")
			current.alive = true
			expect(select(2, session.begin("fish", "pool-a", 1, current))):toBe("protected")
			current.arrivalProtected = false
			expect(select(2, session.begin("fish", "pool-a", 1, current))):toBe("in_combat")
			current.inCombat = false
			expect(session.begin("fish", "pool-a", 1, current) ~= nil):toBe(true)
			current.alive, current.health = false, math.nan
			expect(select(2, session.begin("fish", "pool-a", 1, current))):toBe("invalid_sample")
		end)

		it("asks the host policy with the session kind and the current sample", function()
			table.clear(seen)
			local started = assert(session.begin("skin", "corpse-a", 1, sample(5)))
			session.check(started, sample(5.5))
			expect(seen):toEqual({ { kind = "skin", now = 5 }, { kind = "skin", now = 5.5 } })
			table.clear(seen)
			local dead = sample(6)
			dead.alive = false
			session.check(started, dead)
			session.begin("skin", "corpse-a", 1, dead)
			expect(#seen):toBe(0)
		end)

		it("continues until the end time and completes exactly at it", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local status, reason = session.check(started, sample(10))
			expect(status):toBe("continue")
			expect(reason):toBeNil()
			expect((session.check(started, sample(11.999)))):toBe("continue")
			expect((session.check(started, sample(12)))):toBe("complete")
			expect((session.check(started, sample(1000)))):toBe("complete")
			expect(select(2, session.check(started, sample(12)))):toBeNil()
		end)

		it("interrupts for death, host policy and combat before damage, movement or completion", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local current = sample(20)
			current.alive, current.arrivalProtected, current.inCombat = false, true, true
			current.health, current.x = 1, 500
			local status, reason = session.check(started, current)
			expect(status):toBe("interrupt")
			expect(reason):toBe("dead")
			current.alive = true
			expect(select(2, session.check(started, current))):toBe("protected")
			current.arrivalProtected = nil
			expect(select(2, session.check(started, current))):toBe("in_combat")
			current.inCombat = false
			expect(select(2, session.check(started, current))):toBe("damaged")
			current.health = 50
			expect(select(2, session.check(started, current))):toBe("moved")
			current.x = 10
			expect((session.check(started, current))):toBe("complete")
		end)

		it("tolerates healing and equal health and interrupts on any loss", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local current = sample(11)
			current.health = 80
			expect((session.check(started, current))):toBe("continue")
			current.health = 50
			expect((session.check(started, current))):toBe("continue")
			current.health = 49.999
			expect(select(2, session.check(started, current))):toBe("damaged")
		end)

		it("allows movement up to the tolerance radius and interrupts just beyond it", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local current = sample(11)
			current.x = 13
			expect((session.check(started, current))):toBe("continue")
			current.x, current.z = 10, -23
			expect((session.check(started, current))):toBe("continue")
			current.x, current.z = 13, -19.9
			expect(select(2, session.check(started, current))):toBe("moved")
			current.x, current.z = 6.99, -20
			expect(select(2, session.check(started, current))):toBe("moved")
			local rooted = Session.create({
				moveTolerance = 0,
				blocked = function(_kind: Session.Kind, _current: Session.Sample): string?
					return nil
				end,
			})
			local still = assert(rooted.begin("craft", "recipe-a", 1, sample(0)))
			expect((rooted.check(still, sample(0.5)))):toBe("continue")
			current.x, current.z = 10.001, -20
			expect(select(2, rooted.check(still, current))):toBe("moved")
		end)

		it("keeps running rather than interrupting when a checked sample is not finite", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local current = sample(math.nan)
			current.x, current.health = math.nan, math.nan
			local status, reason = session.check(started, current)
			expect(status):toBe("continue")
			expect(reason):toBeNil()
			local unbounded = assert(session.begin("gather", "node-a", 1e308, sample(1e308)))
			expect(unbounded.endsAt):toBe(math.huge)
		end)

		it("leaves the session and samples unchanged and repeats the same verdict", function()
			local first = sample(10)
			local started = assert(session.begin("gather", "node-a", 2, first))
			local again = assert(session.begin("gather", "node-a", 2, first))
			expect(started):toEqual(again)
			expect(started == again):toBe(false)
			local current = sample(11)
			local snapshot = table.clone(started)
			expect((session.check(started, current))):toBe("continue")
			expect((session.check(started, current))):toBe("continue")
			expect(started):toEqual(snapshot)
			expect(first):toEqual(sample(10))
			expect(current):toEqual(sample(11))
		end)
	end)
end
