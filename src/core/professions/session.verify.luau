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

		it("advances a running session without changing or replacing it", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local kept, status, reason = session.advance(started, sample(11))
			expect(kept == started):toBe(true)
			expect(status):toBe("continue")
			expect(reason):toBeNil()
			expect(started.verdict):toBeNil()
			expect(started.reason):toBeNil()
			expect(table.isfrozen(started)):toBe(false)
		end)

		it("keeps an interrupt so a later sample cannot complete the advanced session", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local away = sample(11)
			away.x = 500
			local kept, status, reason = session.advance(started, away)
			expect(status):toBe("interrupt")
			expect(reason):toBe("moved")
			expect(kept == started):toBe(false)
			expect(kept):toEqual({
				kind = "gather",
				key = "node-a",
				startedAt = 10,
				endsAt = 12,
				startX = 10,
				startZ = -20,
				startHealth = 50,
				verdict = "interrupt",
				reason = "moved",
			})
			expect(table.isfrozen(kept)):toBe(true)
			expect(started.verdict):toBeNil()
			expect(started.reason):toBeNil()
			expect(table.isfrozen(started)):toBe(false)
			local laterStatus, laterReason = session.check(kept, sample(12))
			expect(laterStatus):toBe("interrupt")
			expect(laterReason):toBe("moved")
			local again, repeated, repeatedReason = session.advance(kept, sample(1000))
			expect(again == kept):toBe(true)
			expect(repeated):toBe("interrupt")
			expect(repeatedReason):toBe("moved")
			expect((session.check(started, sample(12)))):toBe("complete")
		end)

		it("keeps a completion so a later sample cannot interrupt the advanced session", function()
			local started = assert(session.begin("craft", "recipe-a", 2, sample(10)))
			local kept, status, reason = session.advance(started, sample(12))
			expect(status):toBe("complete")
			expect(reason):toBeNil()
			expect(kept.verdict):toBe("complete")
			expect(kept.reason):toBeNil()
			expect(kept.endsAt):toBe(12)
			expect(table.isfrozen(kept)):toBe(true)
			local dead = sample(13)
			dead.alive, dead.x = false, 500
			local laterStatus, laterReason = session.check(kept, dead)
			expect(laterStatus):toBe("complete")
			expect(laterReason):toBeNil()
			local again, repeated = session.advance(kept, dead)
			expect(again == kept):toBe(true)
			expect(repeated):toBe("complete")
			expect(select(2, session.check(started, dead))):toBe("dead")
		end)

		it("answers an ended session without reading the sample or asking the host policy", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local protected = sample(11)
			protected.arrivalProtected = true
			local kept, _, reason = session.advance(started, protected)
			expect(reason):toBe("protected")
			table.clear(seen)
			local unreadable = sample(math.nan)
			unreadable.x, unreadable.health = math.nan, math.nan
			local status, repeated = session.check(kept, unreadable)
			expect(status):toBe("interrupt")
			expect(repeated):toBe("protected")
			local same, advanced, advancedReason = session.advance(kept, unreadable)
			expect(same == kept):toBe(true)
			expect(advanced):toBe("interrupt")
			expect(advancedReason):toBe("protected")
			expect(#seen):toBe(0)
		end)

		it("keeps an invalid sample or session as the reason of the advanced session", function()
			local started = assert(session.begin("gather", "node-a", 2, sample(10)))
			local kept, status, reason = session.advance(started, sample(math.nan))
			expect(status):toBe("interrupt")
			expect(reason):toBe("invalid_sample")
			expect(kept.verdict):toBe("interrupt")
			expect(select(2, session.check(kept, sample(12)))):toBe("invalid_sample")
			local broken = table.clone(started)
			broken.startX = math.nan
			local ended = session.advance(broken, sample(11))
			expect(ended.reason):toBe("invalid_session")
			expect(ended.verdict):toBe("interrupt")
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
