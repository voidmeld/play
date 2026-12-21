--!strict

local Action = require("./motion/action")
local Locomotion = require("./motion/locomotion")
local Pose = require("./motion/pose")

export type ActionTiming = Action.Timing
export type ActionPhase = Action.Phase
export type ActionMarks = Action.Marks
export type LocomotionGait = Locomotion.Gait
export type LocomotionConfig = Locomotion.Config
export type LocomotionSettle = Locomotion.Settle
export type PoseConfig = Pose.Config
export type PoseSample = Pose.Sample
export type PoseCodec = Pose.Codec

export type API = {
	read action: typeof(Action),
	read locomotion: typeof(Locomotion),
	read pose: typeof(Pose),
}

local api: API = {
	action = Action,
	locomotion = Locomotion,
	pose = Pose,
}

return table.freeze(api)
