--!strict

local Camera = require("@play/src/roblox/camera")

type Pose = { pitch: number, yaw: number }

local tuning: Camera.Tuning = {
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
}
local subjects: { Camera.Subject } = {
	{ right = -3, up = 0, forward = 0, radius = 2 },
	{ right = 3, up = 0, forward = 0, radius = 2 },
}
local observed: { number } = {}
local function clearanceAt(_pitch: number, yaw: number): number
	table.insert(observed, yaw)
	return if yaw == -45 then 100 else 2
end

local camera = Camera.create(tuning)
local distance = Camera.fitDistance(subjects, 16 / 9, 70, 0.8)
local pose = Camera.chooseFit(
	{ 15 },
	Camera.encounterYaws(1),
	function(pitch: number, yaw: number): (Pose, number, number)
		return { pitch = pitch, yaw = yaw }, clearanceAt(pitch, yaw), distance
	end
)
assert(pose ~= nil and pose.yaw == -45)
local zoom = camera.newSpring(12)
zoom = camera.springStep(zoom, camera.obstructedDistance(12, 6.5), 10, 1 / 60)
assert(zoom.position < 12 and zoom.position > 6)
local fov = camera.fovTarget(camera.sprintWiden(24, 16, false))
assert(fov > 70 and fov <= 78)

assert(distance > 0 and #observed == 2 and observed[1] == 45)
local yaws = Camera.encounterYaws(-1, { 0, 60 }, false)
assert(#yaws == 3 and yaws[1] == 0 and yaws[2] == -60 and yaws[3] == 60)
assert(Camera.encounterYaws(1)[7] == Camera.ENCOUNTER_FALLBACK)
local minimum, maximum = camera.zoomLimits(false)
assert(minimum == 4 and maximum == 30 and camera.obstructedDistance(12, nil) == 12)
local right, up = camera.shoulderOffset(0.5)
assert(right == 1 and up == 0.5)
assert(camera.smoothObstruction(10, 4, 1) == 4 and camera.smoothObstruction(4, 10, 0) == 4)
assert(camera.yields(true, false, true) and not camera.yields(true, false, false))
assert(camera.isCameraStructure({
	anchored = true,
	transparency = 0,
	collidable = true,
	structural = false,
	actor = false,
	effect = false,
}))
assert(Camera.chooseFit({ 15 }, { 0 }, function(): (Pose?, number, number)
	return nil, 0, 1
end) == nil)
