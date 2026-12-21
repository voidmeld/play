--!strict

local Mixer = require("@play/src/roblox/cue-mixer")

local now = 0
local specs: { [string]: Mixer.MixSpec } = {
	hit = { family = "impact", maxVoices = 2, minIntervalSec = 0.5, voiceSec = 2 },
	thud = { family = "impact", maxVoices = 2, minIntervalSec = 0, voiceSec = 2 },
}
local duck: Mixer.DuckSpec = { bedGain = 0.5, voiceBedGain = 0.25, families = { "impact" } }
local function clock(): number
	return now
end

local mixer = Mixer.new({
	specFor = function(cueId: string): Mixer.MixSpec?
		return specs[cueId]
	end,
	duck = function(): Mixer.DuckSpec
		return duck
	end,
}, clock)
assert(mixer:admit("hit") and not mixer:admit("hit"))
assert(mixer:admit("thud") and not mixer:admit("thud"))
assert(mixer:activeVoices("impact") == 2 and mixer:duckGain() == 0.5)
mixer:setVoiceActive(true)
assert(mixer:duckGain() == 0.25)

mixer:setVoiceActive(false)
assert(not mixer:admit("unlisted") and mixer:gate("unlisted"))
now = 2
assert(mixer:activeVoices("impact") == 0 and mixer:duckGain() == 1)
assert(mixer:admit("hit"))
