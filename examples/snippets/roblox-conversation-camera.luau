--!strict

local Camera = require("@play/src/roblox/camera")
local Conversation = require("@play/src/roblox/conversation-camera")

local dynamics = Camera.create({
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
local tuning: Conversation.Tuning = {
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
local safe: Conversation.Rect = { x = 0, y = 0, width = 1280, height = 720 }
local card: Conversation.Rect = { x = 760, y = 80, width = 480, height = 560 }
local speaker: Conversation.Point = { x = 0, y = 3, z = 0 }
local listener: Conversation.Point = { x = 0, y = 3, z = 6 }
local springs = { newSpring = dynamics.newSpring, springStep = dynamics.springStep }
local function clear(view: Conversation.View): boolean
	return view.eye.x < 0
end

local conversation = Conversation.create(springs, tuning)
local state = conversation.new()
local region = assert(conversation.space(safe, card))
local views = conversation.views(speaker, listener, safe.width, safe.height, 70, region)
local view = assert(conversation.choose(views, clear))
state = conversation.step(state, "speaker-1", true, false, 1 / 60)
assert(state.key == "speaker-1" and state.blend.position > 0 and not state.released)
if conversation.cameraGesture("MouseWheel", 0, 0, false, false) then
	state = conversation.step(state, "speaker-1", true, true, 1 / 60)
end
assert(state.released and state.blend.position == 0)

assert(region.x == 0 and region.width == 750 and region.height == 720)
assert(#views == 3 and view == views[2] and views[1].eye.x > 0 and view.eye.y == 4)
assert(conversation.choose(views, function(): boolean
	return false
end) == nil)
assert(conversation.space(safe, safe) == nil)
assert(not conversation.cameraGesture("MouseWheel", 0, 0, false, true))
assert(
	conversation.cameraGesture("Touch", 3, 0, false, false)
		and not conversation.cameraGesture("Touch", 1, 1, false, false)
)
state = conversation.step(state, "speaker-1", true, false, 1 / 60)
assert(state.released and state.blend.position == 0)
state = conversation.step(state, "speaker-2", true, false, 1 / 60)
assert(not state.released and state.blend.position > 0)
