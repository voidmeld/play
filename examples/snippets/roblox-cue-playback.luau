--!strict

local Playback = require("@play/src/roblox/cue-playback")

type Voice = { name: string, props: Playback.VoiceProps, at: string, played: boolean, disposed: boolean }

local voices: { Voice } = {}
local timers: { { seconds: number, callback: () -> () } } = {}
local specs: { [string]: Playback.PlaySpec } = {
	hit = {
		soundId = "asset-hit",
		volume = 0.8,
		spatial = true,
		rollOffMinDistance = 8,
		rollOffMaxDistance = 60,
		voiceSec = 1.5,
	},
}
local function mountVoice(name: string, props: Playback.VoiceProps, at: string): (() -> (), Voice)
	local voice: Voice = { name = name, props = props, at = at, played = false, disposed = false }
	table.insert(voices, voice)
	return function()
		voice.disposed = true
	end, voice
end
local function admit(cueId: string): boolean
	return cueId ~= "muted"
end
local catalog: Playback.Source = {
	specFor = function(cueId: string): Playback.PlaySpec?
		return specs[cueId]
	end,
}

local play = Playback.make({
	mountVoice = mountVoice,
	play = function(voice: Voice)
		voice.played = true
	end,
	schedule = function(seconds: number, callback: () -> ())
		table.insert(timers, { seconds = seconds, callback = callback })
	end,
	home = "listener",
	admit = admit,
	catalog = catalog,
	tailSec = 0.5,
})
assert(play("hit", "anvil") and play("hit"))
assert(not play("unlisted"))

assert(#voices == 2 and voices[1].name == "Cue_hit" and voices[1].played)
assert(voices[1].at == "anvil" and voices[1].props.RollOffMaxDistance == 60 and voices[1].props.Volume == 0.8)
assert(voices[2].at == "listener" and voices[2].props.RollOffMaxDistance == nil)
assert(timers[1].seconds == 2 and not voices[1].disposed)
timers[1].callback()
assert(voices[1].disposed and not voices[2].disposed)
specs.muted = specs.hit
assert(not play("muted") and #voices == 2)

local now = 0
local frame: (() -> ())? = nil
local alphas: { number } = {}
local finished = 0
local animate = Playback.animator({
	clock = function(): number
		return now
	end,
	connect = function(callback: () -> ()): () -> ()
		frame = callback
		return function()
			frame = nil
		end
	end,
})
animate(2, function(alpha: number)
	table.insert(alphas, alpha)
end, function()
	finished += 1
end)
now = 1
assert(frame)()
now = 3
assert(frame)()
assert(frame == nil and finished == 1 and #alphas == 3 and alphas[2] == 0.5 and alphas[3] == 1)
