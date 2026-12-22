--!strict

local Bdd = require("@verify/src/bdd")
local Camera = require("./camera")
local Conversation = require("./conversation-camera")
local Verify = require("@verify/src/core")

type Step = { from: number, target: number, omega: number, dt: number }

local function tuning(): Conversation.Tuning
	return {
		gap = 10,
		minimumSpace = 100,
		omega = 7,
		minimumDistance = 3,
		coverage = 0.5,
		eyeLift = 1,
		angles = { 90, -90, 0 },
		touchThresholdSquared = 4,
		stickThresholdSquared = 0.25,
	}
end

local function dynamics()
	return Camera.create({
		MIN_ZOOM = 4,
		MAX_ZOOM = 30,
		CLASSIC_MIN_ZOOM = 0.5,
		CLASSIC_MAX_ZOOM = 60,
		SHOULDER_RIGHT = 2,
		SHOULDER_UP = 1,
		BASE_FOV = 70,
		MAX_FOV_WIDEN = 8,
		SPRINT_SPEED_RATIO = 1.4,
		STRUCTURE_ALPHA = 0.5,
		OBSTRUCTION_OMEGA = 12,
		OBSTRUCTION_PADDING = 0.5,
		SPRINT_LEAD = 0.1,
		SPRINT_SPAN = 0.4,
	})
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("conversation camera state", function()
		it("takes the frozen camera dynamics directly as its spring operations", function()
			local camera = dynamics()
			expect(table.isfrozen(camera)):toBe(true)
			local core = Conversation.create(camera, tuning())
			local rest = core.new()
			expect(rest):toEqual({ key = nil, released = false, blend = camera.newSpring(0) })
			local eased = core.step(rest, "speaker", true, false, 0.25)
			expect(eased.blend):toEqual(camera.springStep(camera.newSpring(0), 1, 7, 0.25))
			expect(eased.blend.position > 0 and eased.blend.position < 1):toBe(true)
			expect(core.step(eased, "speaker", true, true, 0.25).blend):toEqual({ position = 0, velocity = 0 })
		end)
	end)
end
