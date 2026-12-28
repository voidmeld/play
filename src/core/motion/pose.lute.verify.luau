--!strict

local Bdd = require("@verify/src/bdd")
local Pose = require("./pose")
local Verify = require("@verify/src/core")

local function at(x: number, y: number, z: number): Pose.Matrix
	return Pose.transform({ 0, 0, 0, x, y, z })
end

local ARM: Pose.Rig = {
	root = "base",
	motors = {
		shoulder = { parent = "base", child = "upper", c0 = at(1, 2, 0), c1 = at(0, 1, 0) },
		elbow = { parent = "upper", child = "lower", c0 = at(0, -1, 0), c1 = at(0, 1, 0) },
		wrist = { parent = "lower", child = "hand", c0 = at(0, -1, 0), c1 = at(0, 0.25, 0) },
	},
}
local CHAIN: Pose.Chain = { first = "shoulder", second = "elbow", last = "wrist" }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function near(actual: { number }, wanted: { number })
		expect(#actual):toBe(#wanted)
		for index, value in wanted do
			expect(math.abs(actual[index] - value) < 1e-6):toBe(true)
		end
	end

	describe("motion pose", function()
		it("turns joint values into a transform and back, including a straight-up pitch", function()
			for _, joint in { { 10, -20, 30, 1, 2, 3 }, { -170, 45, 100, 0, 0, 0 }, { 0, 0, 0, 0, 0, 0 } } do
				near(Pose.joint(Pose.transform(joint)), joint)
			end
			local steep = Pose.transform({ 25, 90, 0, 0, 0, 0 })
			near(Pose.transform(Pose.joint(steep)), steep)
			near(Pose.multiply(steep, Pose.inverse(steep)), Pose.identity())
		end)

		it("interpolates along the shorter turn through every quaternion branch", function()
			for _, turn in { { 150, 210, 180 }, { 100, 250, 175 } } do
				for axis = 1, 3 do
					local from, to, middle = { 0, 0, 0 }, { 0, 0, 0, 2 }, { 0, 0, 0, 1 }
					from[axis], to[axis], middle[axis] = turn[1], turn[2], turn[3]
					near(Pose.interpolate(Pose.transform(from), Pose.transform(to), 0.5), Pose.transform(middle))
				end
			end
		end)

		it("samples, clamps and loops a clip and fills joints one frame leaves out", function()
			local clip: Pose.Clip = {
				easing = "Linear",
				frames = {
					{ time = 0, pose = { elbow = { 0, 0, 0 } } },
					{ time = 1, pose = { elbow = { 40, 0, 0 }, wrist = { 0, 20, 0 } } },
				},
			}
			near(Pose.joint(Pose.sample(clip, 0.25).elbow), { 10, 0, 0, 0, 0, 0 })
			near(Pose.joint(Pose.sample(clip, 0.5).wrist), { 0, 10, 0, 0, 0, 0 })
			near(Pose.joint(Pose.sample(clip, 9).elbow), { 40, 0, 0, 0, 0, 0 })
			near(Pose.joint(Pose.sample(clip, -1).elbow), { 0, 0, 0, 0, 0, 0 })
			local looped: Pose.Clip = { easing = "Linear", looped = true, frames = clip.frames }
			near(Pose.joint(Pose.sample(looped, 3.25).elbow), { 10, 0, 0, 0, 0, 0 })
			local eased: Pose.Clip = { frames = clip.frames }
			near(Pose.joint(Pose.sample(eased, 0.25).elbow), { 2.5, 0, 0, 0, 0, 0 })
			local still: Pose.Clip = { frames = { clip.frames[1] } }
			near(Pose.joint(Pose.sample(still, 4).elbow), { 0, 0, 0, 0, 0, 0 })
			expect(Pose.duration(clip)):toBe(1)
			expect(function()
				Pose.duration({ frames = { clip.frames[1], clip.frames[1] } })
			end):toThrow("motion_clip_times_must_rise")
		end)

		it("resolves part frames from the root through every motor", function()
			local rest = Pose.forward(ARM, {})
			near(rest.hand, at(1, -2.25, 0))
			local bent = Pose.forward(ARM, { shoulder = Pose.transform({ 0, 0, 90, 0, 0, 0 }) })
			near(Pose.point(bent.hand, { 0, 0, 0 }), { 5.25, 2, 0 })
		end)

		it("rejects a rig that has a cycle or a part without a motor", function()
			local origin = Pose.identity()
			expect(function()
				Pose.forward({
					root = "base",
					motors = {
						a = { parent = "two", child = "one", c0 = origin, c1 = origin },
						b = { parent = "one", child = "two", c0 = origin, c1 = origin },
					},
				}, {})
			end):toThrow("motion_rig_cycle")
			expect(function()
				Pose.forward({
					root = "base",
					motors = { a = { parent = "lost", child = "one", c0 = origin, c1 = origin } },
				}, {})
			end):toThrow("motion_rig_part_without_motor")
		end)

		it("reaches a target so the solved joints reproduce it, bending toward the pole", function()
			local rest = Pose.forward(ARM, {})
			for _, target in { at(1.5, 0.8, -0.5), at(1, 3.2, 0.2), at(2.2, 2, 0) } do
				local solved = assert(Pose.reach(ARM, rest, CHAIN, target, { 0, 0, -1 }))
				local world = Pose.forward(ARM, solved.joints)
				near(world.hand, target)
				near(world.lower, solved.frames.lower)
				expect(Pose.point(world.lower, { 0, 1, 0 })[3] < 0):toBe(true)
			end
		end)

		it("refuses a target out of reach or a pole along the limb", function()
			local rest = Pose.forward(ARM, {})
			local _, far = Pose.reach(ARM, rest, CHAIN, at(9, 0, 0), { 0, 0, -1 })
			expect(far):toBe("target_unreachable")
			local _, pole = Pose.reach(ARM, rest, CHAIN, at(1, 0.25, 0), { 0, 1, 0 })
			expect(pole):toBe("pole_invalid")
		end)
	end)
end
