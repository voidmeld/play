--!strict
local Action = require("./action")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")

local TIMING: Action.Timing = { anticipation = 0.2, contact = 0.1, recovery = 0.3 }
local MARKS: Action.Marks = { contact = 0.4, recovery = 0.6, ending = 1.2 }
local STEEP: Action.Marks = { contact = 0.5, recovery = 0.6, ending = 1.2 }
local EVEN: Action.Marks = { contact = 0.4, ending = 1.2 }

local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end

type Wide = (Action.Timing, number, Action.Marks, ...unknown) -> (number, number)
local function widened(): Wide
	local _, released = pcall(function(): Wide
		error(Action.position, 0)
	end)
	return released
end
local wide = widened()

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("motion action", function()
		it("runs anticipation, contact and recovery when the outcome is known from the start", function()
			expect(Action.phase(TIMING, 0.1, 0.1)):toBe "anticipation"
			expect(Action.phase(TIMING, 0.25, 0.25)):toBe "contact"
			expect(Action.phase(TIMING, 0.4, 0.4)):toBe "recovery"
			expect(Action.phase(TIMING, 0.7, 0.7)):toBe "done"
		end)

		it("holds before a late confirmation and starts contact when it arrives", function()
			expect(Action.phase(TIMING, 0.5)):toBe "hold"
			expect(Action.phase(TIMING, 0.55, 0.05)):toBe "contact"
			expect(Action.phase(TIMING, 0.75, 0.25)):toBe "recovery"
		end)

		it("recovers after a refusal and keeps a held final pose", function()
			expect(Action.phase(TIMING, 0.1, nil, true)):toBe "recovery"
			expect(Action.phase(TIMING, 0.4, nil, true)):toBe "done"
			local held: Action.Timing = { anticipation = 0.2, contact = 0.1, recovery = 0.3, hold = true }
			expect(Action.phase(held, 2, 2)):toBe "contact"
		end)

		it("plays the clip to its contact mark during anticipation and through recovery after it", function()
			local marks: Action.Marks = { contact = 0.4, recovery = 0.6, ending = 1.2 }
			local at, speed = Action.position(TIMING, 0.1, marks)
			expect(near(at, 0.2)):toBe(true)
			expect(near(speed, 2)):toBe(true)
			at = Action.position(TIMING, 0.25, marks)
			expect(near(at, 0.5)):toBe(true)
			at, speed = Action.position(TIMING, 0.45, marks)
			expect(near(at, 0.9)):toBe(true)
			expect(near(speed, 2)):toBe(true)
			expect(near((Action.position(TIMING, 5, marks)), 1.2)):toBe(true)
		end)

		it("spreads contact and recovery evenly when the clip has no recovery mark", function()
			local at, speed = Action.position(TIMING, 0.4, { contact = 0.4, ending = 1.2 })
			expect(near(speed, 2)):toBe(true)
			expect(near(at, 0.8)):toBe(true)
		end)

		it("keeps an unconfirmed action at its contact mark with the clip stopped", function()
			local pending: number? = nil
			local unknown: boolean? = nil
			local at, speed = Action.outcomePosition(TIMING, 0.1, MARKS, pending)
			expect(near(at, 0.2)):toBe(true)
			expect(near(speed, 2)):toBe(true)
			expect({ Action.outcomePosition(TIMING, 0.2, MARKS, pending) }):toEqual({ 0.4, 0 })
			expect({ Action.outcomePosition(TIMING, 0.5, MARKS, pending, unknown) }):toEqual({ 0.4, 0 })
			expect({ Action.outcomePosition(TIMING, 0.5, MARKS) }):toEqual({ 0.4, 0 })
			expect({ Action.outcomePosition(TIMING, 60, MARKS, nil, false) }):toEqual({ 0.4, 0 })
			expect(Action.phase(TIMING, 0.5, pending, unknown)):toBe "hold"
			local instant: Action.Timing = { anticipation = 0, contact = 0.1, recovery = 0.3 }
			expect({ Action.outcomePosition(instant, 0, MARKS, pending) }):toEqual({ 0.4, 0 })
		end)

		it(
			"runs position through contact as if the outcome were known, whatever follows its three arguments",
			function()
				local at, speed = Action.position(TIMING, 0.5, MARKS)
				expect(near(at, 1)):toBe(true)
				expect(near(speed, 2)):toBe(true)
				for _, marks in { MARKS, STEEP, EVEN } do
					for _, elapsed in { 0, 0.1, 0.2, 0.25, 0.3, 0.45, 0.6, 5 } do
						local plain = { Action.position(TIMING, elapsed, marks) }
						expect({ Action.outcomePosition(TIMING, elapsed, marks, elapsed) }):toEqual(plain)
						expect({ wide(TIMING, elapsed, marks, nil) }):toEqual(plain)
						expect({ wide(TIMING, elapsed, marks, nil, nil) }):toEqual(plain)
						expect({ wide(TIMING, elapsed, marks, nil, true) }):toEqual(plain)
						expect({ wide(TIMING, elapsed, marks, 0) }):toEqual(plain)
						expect({ wide(TIMING, elapsed, marks, 0.05, false) }):toEqual(plain)
					end
				end
				local timing: Action.Timing = { anticipation = 0.25, contact = 0.125, recovery = 0.5 }
				local marks: Action.Marks = { contact = 0.5, recovery = 0.75, ending = 1.25 }
				expect({ Action.position(timing, 0.5, marks) }):toEqual({ 0.875, 1 })
				expect({ wide(timing, 0.5, marks, nil) }):toEqual({ 0.875, 1 })
				expect({ Action.outcomePosition(timing, 0.5, marks, nil) }):toEqual({ 0.5, 0 })
			end
		)

		it("plays contact and recovery in full from a late confirmation", function()
			local at, speed = Action.outcomePosition(TIMING, 0.5, MARKS, 0)
			expect(near(at, 0.4)):toBe(true)
			expect(near(speed, 2)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, 0.55, MARKS, 0.05)), 0.5)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, 0.6, MARKS, 0.1)), 0.6)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, 0.75, MARKS, 0.25)), 0.9)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, 5, MARKS, 4.5)), 1.2)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, 0.1, MARKS, 0.05)), 0.2)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, 0.75, MARKS, 0.25, true)), 0.9)):toBe(true)
		end)

		it("waits at the contact mark, as phase waits in anticipation, for a negative confirmed", function()
			for _, early in { -0.001, -1, -math.huge } do
				expect(Action.phase(TIMING, 0.5, early)):toBe "anticipation"
				expect({ Action.outcomePosition(TIMING, 0.5, MARKS, early) }):toEqual({ 0.4, 0 })
				expect({ Action.outcomePosition(TIMING, 60, MARKS, early, true) }):toEqual({ 0.4, 0 })
				expect(Action.phase(TIMING, 0.1, early)):toBe "anticipation"
				local at, speed = Action.outcomePosition(TIMING, 0.1, MARKS, early)
				expect(near(at, 0.2)):toBe(true)
				expect(near(speed, 2)):toBe(true)
			end
			expect(Action.phase(TIMING, 0.5, math.nan)):toBe "recovery"
			expect(near((Action.outcomePosition(TIMING, 0.5, MARKS, math.nan)), 1)):toBe(true)
			expect({ Action.outcomePosition(TIMING, 0.5, MARKS, math.nan) }):toEqual({
				Action.position(TIMING, 0.5, MARKS),
			})
		end)

		it("plays only the recovery part of the clip after a refusal", function()
			local at, speed = Action.outcomePosition(TIMING, 0, MARKS, nil, true)
			expect(near(at, 0.6)):toBe(true)
			expect(near(speed, 2)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, 0.15, MARKS, nil, true)), 0.9)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, 0.4, MARKS, nil, true)), 1.2)):toBe(true)
			expect(near((Action.outcomePosition(TIMING, -1, MARKS, nil, true)), 0.6)):toBe(true)
			local even, pace = Action.outcomePosition(TIMING, 0.1, { contact = 0.4, ending = 1.4 }, nil, true)
			expect(near(even, 0.9)):toBe(true)
			expect(near(pace, 2.5)):toBe(true)
		end)

		it("gives a clip position inside the part of the clip that the phase names", function()
			local function inside(elapsed: number, confirmed: number?, refused: boolean?): boolean
				local stage = Action.phase(TIMING, elapsed, confirmed, refused)
				local at, speed = Action.outcomePosition(TIMING, elapsed, MARKS, confirmed, refused)
				if stage == "anticipation" then
					if elapsed < TIMING.anticipation then
						return at <= 0.4 + 1e-9 and speed > 0
					end
					return at == 0.4 and speed == 0
				elseif stage == "hold" then
					return at == 0.4 and speed == 0
				elseif stage == "contact" then
					return at >= 0.4 - 1e-9 and at <= 0.6 + 1e-9 and speed > 0
				elseif stage == "recovery" then
					return at >= 0.6 - 1e-9 and at <= 1.2 + 1e-9 and speed > 0
				end
				return near(at, 1.2)
			end
			for step = 0, 40 do
				local elapsed = step * 0.025
				expect(inside(elapsed, nil, nil)):toBe(true)
				expect(inside(elapsed, nil, true)):toBe(true)
				expect(inside(elapsed, math.nan, nil)):toBe(true)
				for wait = -step, step do
					expect(inside(elapsed, wait * 0.025, nil)):toBe(true)
					expect(inside(elapsed, wait * 0.025, true)):toBe(true)
				end
			end
		end)
	end)
end
