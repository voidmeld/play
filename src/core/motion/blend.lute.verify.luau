--!strict

local Bdd = require("@verify/src/bdd")
local Blend = require("./blend")
local Pose = require("./pose")
local Verify = require("@verify/src/core")

local function hold(pose: Pose.Pose): Pose.Clip
	return { frames = { { time = 0, pose = pose } } }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function near(actual: { number }, wanted: { number })
		for index, value in wanted do
			expect(math.abs(actual[index] - value) < 1e-6):toBe(true)
		end
	end

	describe("motion blend", function()
		it("eases, ramps and shapes weights within their bounds", function()
			expect(Blend.smooth(-1)):toBe(0)
			expect(Blend.smooth(0.5)):toBe(0.5)
			expect(Blend.smooth(2)):toBe(1)
			expect(Blend.ramp(0, 1, 0.25, 1)):toBe(0.25)
			expect(Blend.ramp(1, 0, 5, 1)):toBe(0)
			expect(Blend.ramp(0, 1, 0, 0)):toBe(1)
			expect(Blend.approach(3, 7, 1, 0)):toBe(7)
			local halves = Blend.approach(Blend.approach(0, 1, 0.1, 0.3), 1, 0.1, 0.3)
			expect(math.abs(halves - Blend.approach(0, 1, 0.2, 0.3)) < 1e-9):toBe(true)
			expect(Blend.envelope(-0.1, 0.1, 0.2)):toBe(0)
			expect(Blend.envelope(0.1, 0.1, 0.2)):toBe(1)
			expect(Blend.envelope(0.3, 0.1, 0.2)):toBe(0)
			expect(Blend.envelope(0, 0, 0.2)):toBe(1)
		end)

		it("cross-fades with weights that always total one, even when interrupted", function()
			local fade = Blend.new("idle")
			Blend.fade(fade, "walk", 0.1, 0.2)
			expect(fade.weights):toEqual({ idle = 0.5, walk = 0.5 })
			for _, target in { "run", "idle", "walk", "walk" } do
				local total = 0
				for _, weight in Blend.fade(fade, target, 0.05, 0.2) do
					total += weight
				end
				expect(math.abs(total - 1) < 1e-9):toBe(true)
			end
			expect(Blend.fade(fade, "run", 1, 0.2)):toEqual({ run = 1 })
			expect(Blend.fade(fade, "run", 1, 0.2)):toEqual({ run = 1 })
		end)

		it("mixes base clips by weight and treats a missing joint as rest", function()
			local solved = Blend.solve({
				base = {
					{ clip = hold({ knee = { 40, 0, 0 }, hip = { 20, 0, 0 } }), position = 0, weight = 1 },
					{ clip = hold({ knee = { 0, 0, 0 } }), position = 0, weight = 3 },
					{ clip = hold({ neck = { 9, 0, 0 } }), position = 0, weight = 0 },
				},
			})
			near(Pose.joint(solved.knee), { 10, 0, 0 })
			near(Pose.joint(solved.hip), { 5, 0, 0 })
			expect(solved.neck):toBeNil()
		end)

		it("lays an overlay over its masked joints only", function()
			local solved = Blend.solve({
				base = { { clip = hold({ elbow = { 10, 0, 0 }, knee = { 10, 0, 0 } }), position = 0, weight = 1 } },
				overlays = {
					{
						clip = hold({ elbow = { 50, 0, 0 }, knee = { 50, 0, 0 } }),
						position = 0,
						weight = 0.5,
						joints = { elbow = true },
					},
				},
			})
			near(Pose.joint(solved.elbow), { 30, 0, 0 })
			near(Pose.joint(solved.knee), { 10, 0, 0 })
		end)

		it("adds procedural layers after the clips", function()
			local sway = { waist = { 0, 0, 8, 0, 0.5 } }
			expect(Blend.accumulate({ { pose = sway, weight = 0.5 }, { pose = sway, weight = 0.25 } })):toEqual({
				waist = { 0, 0, 6, 0, 0.375, 0 },
			})
			local solved = Blend.solve({
				base = { { clip = hold({ waist = { 0, 0, 10 } }), position = 0, weight = 1 } },
				layers = { { pose = sway, weight = 1 }, { pose = { neck = { 5, 0, 0 } }, weight = 1 } },
			})
			local tilt = math.rad(10)
			near(Pose.joint(solved.waist), { 0, 0, 18, -0.5 * math.sin(tilt), 0.5 * math.cos(tilt), 0 })
			near(Pose.joint(solved.neck), { 5, 0, 0 })
			expect(Blend.solve({ base = {} })):toEqual({})
		end)
	end)
end
