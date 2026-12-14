--!strict

local Action = require("./motion/action")
local Locomotion = require("./motion/locomotion")

export type ActionTiming = Action.Timing
export type ActionPhase = Action.Phase
export type ActionMarks = Action.Marks
export type LocomotionGait = Locomotion.Gait
export type LocomotionConfig = Locomotion.Config
export type LocomotionSettle = Locomotion.Settle

export type API = {
	read action: typeof(Action),
	read locomotion: typeof(Locomotion),
}

local api: API = {
	action = Action,
	locomotion = Locomotion,
}

return table.freeze(api)
