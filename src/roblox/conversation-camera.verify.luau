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

local function rig()
	local steps: { Step } = {}
	local springs: { number } = {}
	local settings = tuning()
	local core = Conversation.create({
		newSpring = function(position: number): Camera.Spring
			table.insert(springs, position)
			return { position = position, velocity = 0 }
		end,
		springStep = function(spring: Camera.Spring, target: number, omega: number, dt: number): Camera.Spring
			table.insert(steps, { from = spring.position, target = target, omega = omega, dt = dt })
			return { position = target, velocity = 0 }
		end,
	}, settings)
	return { core = core, steps = steps, springs = springs, tuning = settings }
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

local function lock<T>(value: T & {}): T
	table.freeze(value)
	return value
end

local function near(left: number, right: number): boolean
	return math.abs(left - right) < 1e-6
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("conversation camera state", function()
		it("starts unowned and at rest through the injected spring", function()
			local scene = rig()
			expect(scene.core.new()):toEqual({ key = nil, released = false, blend = { position = 0, velocity = 0 } })
			expect(scene.springs):toEqual({ 0 })
		end)
		it("drives the blend toward the subject only when it is available", function()
			local scene = rig()
			local state = scene.core.step(scene.core.new(), "speaker", false, false, 0.25)
			state = scene.core.step(state, "speaker", true, false, 0.5)
			expect(scene.steps):toEqual({
				{ from = 0, target = 0, omega = 7, dt = 0.25 },
				{ from = 0, target = 1, omega = 7, dt = 0.5 },
			})
			expect(state):toEqual({ key = "speaker", released = false, blend = { position = 1, velocity = 0 } })
		end)
		it("snaps the blend to rest and releases the subject on an override", function()
			local scene = rig()
			local state = scene.core.step(scene.core.new(), "speaker", true, false, 1)
			local steps = #scene.steps
			state = scene.core.step(state, "speaker", true, true, 1)
			expect(state):toEqual({ key = "speaker", released = true, blend = { position = 0, velocity = 0 } })
			expect(#scene.steps):toBe(steps)
			state = scene.core.step(state, "speaker", true, false, 1)
			expect(scene.steps[#scene.steps].target):toBe(0)
			expect(state.released):toBe(true)
		end)
		it("releases on departure while still easing the blend out", function()
			local scene = rig()
			local state = scene.core.step(scene.core.new(), "speaker", true, false, 1)
			state = scene.core.step(state, "speaker", true, false, 1, true)
			expect(state.released):toBe(true)
			expect(scene.steps[#scene.steps]):toEqual({ from = 1, target = 0, omega = 7, dt = 1 })
		end)
		it("clears a release when the subject changes and ignores departure without a subject", function()
			local scene = rig()
			local state = scene.core.step(scene.core.new(), "speaker", true, true, 1)
			expect(state.released):toBe(true)
			state = scene.core.step(state, "other", true, false, 1)
			expect(state.released):toBe(false)
			expect(scene.steps[#scene.steps].target):toBe(1)
			state = scene.core.step(state, nil, true, true, 1, true)
			expect(state):toEqual({ key = nil, released = false, blend = { position = 0, velocity = 0 } })
			state = scene.core.step(state, nil, true, false, 1, true)
			expect(state.released):toBe(false)
			expect(scene.steps[#scene.steps].target):toBe(0)
		end)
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
		it("returns a new state and leaves the borrowed one unchanged", function()
			local scene = rig()
			local before = scene.core.step(scene.core.new(), "speaker", true, false, 1)
			lock(before.blend)
			lock(before)
			local after = scene.core.step(before, "speaker", true, true, 1)
			expect(after ~= before):toBe(true)
			expect(before):toEqual({ key = "speaker", released = false, blend = { position = 1, velocity = 0 } })
		end)
	end)
	describe("conversation camera space", function()
		it("chooses the largest free region beside the card, set back by the gap", function()
			local core = rig().core
			local safe = { x = 0, y = 0, width = 1000, height = 600 }
			expect(core.space(safe, { x = 600, y = 0, width = 400, height = 600 })):toEqual({
				x = 0,
				y = 0,
				width = 590,
				height = 600,
			})
			expect(core.space(safe, { x = 0, y = 0, width = 300, height = 600 })):toEqual({
				x = 310,
				y = 0,
				width = 690,
				height = 600,
			})
			expect(core.space(safe, { x = 0, y = 400, width = 1000, height = 200 })):toEqual({
				x = 0,
				y = 0,
				width = 1000,
				height = 390,
			})
			expect(core.space(safe, { x = 0, y = 0, width = 1000, height = 150 })):toEqual({
				x = 0,
				y = 160,
				width = 1000,
				height = 440,
			})
		end)
		it("keeps the region inside an offset safe area", function()
			local core = rig().core
			local region = core.space(
				{ x = 40, y = 20, width = 800, height = 400 },
				{ x = 0, y = 0, width = 300, height = 500 }
			)
			expect(region):toEqual({ x = 310, y = 20, width = 530, height = 400 })
		end)
		it("accepts a region exactly at the minimum space and refuses one below it", function()
			local core = rig().core
			local safe = { x = 0, y = 0, width = 400, height = 100 }
			expect(core.space(safe, { x = 110, y = 0, width = 290, height = 100 })):toEqual({
				x = 0,
				y = 0,
				width = 100,
				height = 100,
			})
			expect(core.space(safe, { x = 109, y = 0, width = 291, height = 100 })):toBeNil()
		end)
		it("refuses when the card covers the safe area", function()
			local core = rig().core
			local safe = { x = 0, y = 0, width = 400, height = 300 }
			expect(core.space(safe, { x = 0, y = 0, width = 400, height = 300 })):toBeNil()
			expect(core.space(safe, { x = -50, y = -50, width = 900, height = 900 })):toBeNil()
		end)
		it("prefers the earlier side when two regions are equal and leaves its inputs unchanged", function()
			local core = rig().core
			local safe: Conversation.Rect = lock({ x = 0, y = 0, width = 500, height = 300 })
			local card: Conversation.Rect = lock({ x = 200, y = 0, width = 100, height = 300 })
			expect(core.space(safe, card)):toEqual({ x = 0, y = 0, width = 190, height = 300 })
			expect(safe):toEqual({ x = 0, y = 0, width = 500, height = 300 })
			expect(card):toEqual({ x = 200, y = 0, width = 100, height = 300 })
		end)
	end)
	describe("conversation camera views", function()
		local focus = { x = 10, y = 5, z = -4 }
		local toward = { x = 10, y = 5, z = 6 }
		local centred = { x = 0, y = 0, width = 800, height = 600 }
		it("offers one view per configured angle, in order, at eye lift and fitted distance", function()
			local core = rig().core
			local views = core.views(focus, toward, 800, 600, 90, centred)
			local distance = 600 / (math.tan(math.rad(45)) * 0.5) * (2 / 600)
			expect(#views):toBe(3)
			for index, expected in { { 1, 0 }, { -1, 0 }, { 0, 1 } } do
				local eye = views[index].eye
				expect(near(eye.x, focus.x + expected[1] * distance)):toBe(true)
				expect(near(eye.z, focus.z + expected[2] * distance)):toBe(true)
				expect(eye.y):toBe(6)
			end
		end)
		it("looks back across the focus and down from the lifted eye when the region is centred", function()
			local core = rig().core
			local view = core.views(focus, toward, 800, 600, 90, centred)[3]
			expect(near(view.look.x, view.eye.x)):toBe(true)
			expect(view.look.z < focus.z + 1 and view.look.z > focus.z - 1):toBe(true)
			expect(view.look.y < view.eye.y):toBe(true)
		end)
		it("turns the look away from the focus when the region is off centre", function()
			local core = rig().core
			local left = core.views(focus, toward, 800, 600, 90, { x = 0, y = 0, width = 200, height = 600 })[3]
			local right = core.views(focus, toward, 800, 600, 90, { x = 600, y = 0, width = 200, height = 600 })[3]
			expect(near(left.eye.x, right.eye.x)):toBe(true)
			expect(near(left.look.x - left.eye.x, -(right.look.x - right.eye.x))):toBe(true)
			expect(math.abs(left.look.x - left.eye.x) > 1):toBe(true)
		end)
		it("never comes closer than the minimum distance", function()
			local core = rig().core
			local views = core.views(focus, toward, 800, 600, 90, { x = 0, y = 0, width = 8000, height = 6000 })
			expect(near(views[3].eye.z, focus.z + 3)):toBe(true)
		end)
		it("backs away for a larger subject radius and a smaller region", function()
			local core = rig().core
			local base = core.views(focus, toward, 800, 600, 90, centred)[3].eye.z
			local wide = core.views(focus, toward, 800, 600, 90, centred, 4)[3].eye.z
			local tight = core.views(focus, toward, 800, 600, 90, { x = 0, y = 0, width = 200, height = 600 })[3].eye.z
			expect(near(wide - focus.z, 600 / (math.tan(math.rad(45)) * 0.5) * (4 / 800))):toBe(true)
			expect(wide > base):toBe(true)
			expect(near(tight - focus.z, 600 / (math.tan(math.rad(45)) * 0.5) * (2 / 200))):toBe(true)
		end)
		it("measures angles from the direction toward the other party", function()
			local core = rig().core
			local views = core.views(focus, { x = 20, y = 5, z = -4 }, 800, 600, 90, centred)
			expect(views[3].eye.x > focus.x):toBe(true)
			expect(near(views[3].eye.z, focus.z)):toBe(true)
			expect(views[1].eye.z < focus.z):toBe(true)
		end)
		it("returns no views without angles and leaves its inputs unchanged", function()
			local scene = rig()
			scene.tuning.angles = {}
			local frozenFocus = lock(table.clone(focus))
			local frozenRegion = lock(table.clone(centred))
			expect(scene.core.views(frozenFocus, lock(table.clone(toward)), 800, 600, 90, frozenRegion)):toEqual({})
			expect(frozenFocus):toEqual(focus)
			expect(frozenRegion):toEqual(centred)
		end)
	end)
	describe("conversation camera choice", function()
		it("takes the first clear view and stops testing the rest", function()
			local core = rig().core
			local views = core.views({ x = 0, y = 0, z = 0 }, { x = 0, y = 0, z = 1 }, 800, 600, 90, {
				x = 0,
				y = 0,
				width = 800,
				height = 600,
			})
			local tested: { Conversation.View } = {}
			local chosen = core.choose(views, function(view: Conversation.View): boolean
				table.insert(tested, view)
				return view == views[2]
			end)
			expect(chosen == views[2]):toBe(true)
			expect(#tested):toBe(2)
			expect(tested[1] == views[1]):toBe(true)
		end)
		it("chooses nothing when every view is blocked or none is offered", function()
			local core = rig().core
			local asked = 0
			local view = { eye = { x = 0, y = 0, z = 0 }, look = { x = 0, y = 0, z = 1 } }
			expect(core.choose({ view, view }, function(_view: Conversation.View): boolean
				asked += 1
				return false
			end)):toBeNil()
			expect(asked):toBe(2)
			expect(core.choose({}, function(_view: Conversation.View): boolean
				return true
			end)):toBeNil()
		end)
	end)
	describe("conversation camera gestures", function()
		it("requires touch and stick movement strictly beyond their thresholds", function()
			local core = rig().core
			expect(core.cameraGesture("Touch", 2, 0, false, false)):toBe(false)
			expect(core.cameraGesture("Touch", 2, 0.1, false, false)):toBe(true)
			expect(core.cameraGesture("Thumbstick2", 0, -0.5, false, false)):toBe(false)
			expect(core.cameraGesture("Thumbstick2", 0.3, -0.5, false, false)):toBe(true)
		end)
		it("ignores processed wheel input, still drags and the movement stick", function()
			local core = rig().core
			expect(core.cameraGesture("MouseWheel", 0, 0, false, true)):toBe(false)
			expect(core.cameraGesture("MouseMovement", 0, 0, true, false)):toBe(false)
			expect(core.cameraGesture("MouseMovement", 0, -1, true, false)):toBe(true)
			expect(core.cameraGesture("Thumbstick1", 1, 1, false, false)):toBe(false)
		end)
	end)
end
