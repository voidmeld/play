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
		it("refuses to begin when the end time would not be finite", function()
			local started, reason = session.begin("gather", "node-a", 1e308, sample(1e308))
			expect(started):toBeNil()
			expect(reason):toBe("invalid_sample")
			local dead = sample(1e308)
			dead.alive = false
			expect(select(2, session.begin("gather", "node-a", 1e308, dead))):toBe("invalid_sample")
			local latest = assert(session.begin("gather", "node-a", 1e307, sample(1e308)))
			expect(latest.endsAt):toBe(1.1e308)
		end)

		it("refuses a move tolerance that is negative or not a number and admits an unbounded one", function()
			local function rules(moveTolerance: number)
				return Session.create({
					moveTolerance = moveTolerance,
					blocked = function(_kind: Session.Kind, _current: Session.Sample): string?
						return nil
					end,
				})
			end
			expect(function()
				rules(-0.001)
			end):toThrow("invalid move tolerance")
			expect(function()
				rules(math.nan)
			end):toThrow("invalid move tolerance")
			expect(function()
				rules(-math.huge)
			end):toThrow("invalid move tolerance")
			local free = rules(math.huge)
			local started = assert(free.begin("gather", "node-a", 2, sample(10)))
			local far = sample(11)
			far.x, far.z = 1e6, -1e6
			expect((free.check(started, far))):toBe("continue")
		end)

		it("interrupts when a checked sample has a non-finite clock, position or health", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			for _, field in { "now", "x", "z", "health" } do
				for _, value in { math.huge, -math.huge, math.nan } do
					local current = sample(11)
					if field == "now" then
						current.now = value
					elseif field == "x" then
						current.x = value
					elseif field == "z" then
						current.z = value
					else
						current.health = value
					end
					local status, reason = session.check(started, current)
					expect(status):toBe("interrupt")
					expect(reason):toBe("invalid_sample")
				end
			end
		end)

		it("reports an invalid sample before death or host policy and without asking the policy", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			table.clear(seen)
			local current = sample(math.nan)
			current.alive, current.arrivalProtected, current.inCombat = false, true, true
			local status, reason = session.check(started, current)
			expect(status):toBe("interrupt")
			expect(reason):toBe("invalid_sample")
			expect(#seen):toBe(0)
		end)

		it("interrupts a session whose own end, origin or starting health is not finite", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			for _, field in { "endsAt", "startX", "startZ", "startHealth" } do
				for _, value in { math.huge, -math.huge, math.nan } do
					local broken = table.clone(started)
					if field == "endsAt" then
						broken.endsAt = value
					elseif field == "startX" then
						broken.startX = value
					elseif field == "startZ" then
						broken.startZ = value
					else
						broken.startHealth = value
					end
					local status, reason = session.check(broken, sample(1000))
					expect(status):toBe("interrupt")
					expect(reason):toBe("invalid_session")
				end
			end
			local broken = table.clone(started)
			broken.endsAt = math.nan
			expect(select(2, session.check(broken, sample(math.nan)))):toBe("invalid_session")
			table.clear(seen)
			local dead = sample(11)
			dead.alive = false
			expect(select(2, session.check(broken, dead))):toBe("invalid_session")
			expect(#seen):toBe(0)
		end)
	end)
end
