--!strict

local Action = require("./motion/action")
local Blend = require("./motion/blend")
local Locomotion = require("./motion/locomotion")
local Pose = require("./motion/pose")

export type ActionTiming = Action.Timing
export type ActionPhase = Action.Phase
export type ActionMarks = Action.Marks
export type LocomotionGait = Locomotion.Gait
export type LocomotionConfig = Locomotion.Config
export type LocomotionSettle = Locomotion.Settle
export type BlendFade = Blend.Fade
export type BlendTrack = Blend.Track
export type BlendLayer = Blend.Layer
export type BlendRequest = Blend.Request
export type PoseVector = Pose.Vector
export type PoseMatrix = Pose.Matrix
export type PosePose = Pose.Pose
export type PoseTransforms = Pose.Transforms
export type PoseMotor = Pose.Motor
export type PoseRig = Pose.Rig
export type PoseFrame = Pose.Frame
export type PoseClip = Pose.Clip
export type PoseChain = Pose.Chain
export type PoseReach = Pose.Reach

export type API = {
	read action: typeof(Action),
	read blend: typeof(Blend),
	read locomotion: typeof(Locomotion),
	read pose: typeof(Pose),
}

local api: API = {
	action = Action,
	blend = Blend,
	locomotion = Locomotion,
	pose = Pose,
}

return table.freeze(api)
