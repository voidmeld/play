--!strict

local Animator = require("@play/src/roblox/animator")
local MotionAction = require("@play/src/core/motion/action")

local log: { string } = {}
local host: Animator.Host<string, string> = {
	load = function(clip: string): string?
		return clip
	end,
	play = function(track: string, _fade: number)
		table.insert(log, "play " .. track)
	end,
	stop = function(track: string, _fade: number)
		table.insert(log, "stop " .. track)
	end,
	setSpeed = function(track: string, speed: number)
		table.insert(log, `speed {track} {speed}`)
	end,
	setTime = function(track: string, seconds: number)
		table.insert(log, `time {track} {seconds}`)
	end,
	length = function(_track: string): number
		return 1.25
	end,
	destroy = function(track: string)
		table.insert(log, "destroy " .. track)
	end,
}
local elapsed = 0.25
local animator = Animator.create({
	host = host,
	gaits = { idle = "clip-idle", run = "clip-run" },
	actions = { swing = "clip-swing" },
})
local timing: MotionAction.Timing = { anticipation = 0.25, contact = 0.125, recovery = 0.5 }
local marks: MotionAction.Marks = { contact = 0.5, recovery = 0.75, ending = 1.25 }
animator.locomotion("idle")
animator.locomotion("run")
local at, speed = MotionAction.position(timing, elapsed, marks)
local playing = animator.action("swing", MotionAction.phase(timing, elapsed, elapsed), at, speed)
animator.dispose()
assert(playing)
assert(
	table.concat(log, ", ")
		== "play clip-idle, stop clip-idle, play clip-run, play clip-swing, speed clip-swing 2, time clip-swing 0.5, "
			.. "stop clip-run, stop clip-swing, destroy clip-idle, destroy clip-run, destroy clip-swing"
)
assert(not animator.locomotion("idle") and animator.loaded() == 0)
