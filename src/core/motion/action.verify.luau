--!strict
local Action = require("./action")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")

local TIMING: Action.Timing = { anticipation = 0.2, contact = 0.1, recovery = 0.3 }

local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end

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
	end)
end
