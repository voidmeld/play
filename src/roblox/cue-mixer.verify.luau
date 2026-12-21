--!strict

local Bdd = require("@verify/src/bdd")
local Mixer = require("./cue-mixer")
local Verify = require("@verify/src/core")

local function rig()
	local control = { now = 0, specReads = 0 }
	local specs: { [string]: Mixer.MixSpec } = {
		hit = { family = "impact", maxVoices = 2, minIntervalSec = 2, voiceSec = 10 },
		thud = { family = "impact", maxVoices = 2, minIntervalSec = 0, voiceSec = 4 },
		chime = { family = "interface", maxVoices = 1, minIntervalSec = 0, voiceSec = 1 },
		mute = { family = "silent", maxVoices = 0, minIntervalSec = 0, voiceSec = 1 },
	}
	local duck: Mixer.DuckSpec = { bedGain = 0.5, voiceBedGain = 0.25, families = { "impact" } }
	local mixer = Mixer.new({
		specFor = function(cueId: string): Mixer.MixSpec?
			control.specReads += 1
			return specs[cueId]
		end,
		duck = function(): Mixer.DuckSpec
			return duck
		end,
	}, function(): number
		return control.now
	end)
	return { mixer = mixer, control = control, specs = specs, duck = duck }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("cue mixer", function()
		it("starts idle with no voices and an unducked bed", function()
			local scene = rig()
			expect(scene.mixer:activeVoices("impact")):toBe(0)
			expect(scene.mixer:activeVoices("unknown")):toBe(0)
			expect(scene.mixer:duckGain()):toBe(1)
		end)
		it("admits a cue again exactly at its minimum interval and not before", function()
			local scene = rig()
			expect(scene.mixer:admit("hit")):toBe(true)
			scene.control.now = 1.5
			expect(scene.mixer:admit("hit")):toBe(false)
			scene.control.now = 2
			expect(scene.mixer:admit("hit")):toBe(true)
			expect(scene.mixer:activeVoices("impact")):toBe(2)
		end)
		it("measures the interval from the last admitted play, not from a refused one", function()
			local scene = rig()
			expect(scene.mixer:admit("hit")):toBe(true)
			scene.control.now = 1
			expect(scene.mixer:admit("hit")):toBe(false)
			scene.control.now = 2
			expect(scene.mixer:admit("hit")):toBe(true)
		end)
		it("shares one voice budget across every cue of a family", function()
			local scene = rig()
			expect(scene.mixer:admit("hit")):toBe(true)
			expect(scene.mixer:admit("thud")):toBe(true)
			expect(scene.mixer:admit("thud")):toBe(false)
			expect(scene.mixer:activeVoices("impact")):toBe(2)
			expect(scene.mixer:admit("chime")):toBe(true)
			expect(scene.mixer:activeVoices("interface")):toBe(1)
		end)
		it("does not start the retrigger interval when the family is full", function()
			local scene = rig()
			expect(scene.mixer:admit("thud")):toBe(true)
			expect(scene.mixer:admit("thud")):toBe(true)
			scene.control.now = 3
			expect(scene.mixer:admit("hit")):toBe(false)
			scene.control.now = 4
			expect(scene.mixer:admit("hit")):toBe(true)
		end)
		it("frees a voice exactly when its lifetime ends", function()
			local scene = rig()
			expect(scene.mixer:admit("chime")):toBe(true)
			scene.control.now = 0.5
			expect(scene.mixer:activeVoices("interface")):toBe(1)
			expect(scene.mixer:admit("chime")):toBe(false)
			scene.control.now = 1
			expect(scene.mixer:activeVoices("interface")):toBe(0)
			expect(scene.mixer:admit("chime")):toBe(true)
		end)
		it("retires voices independently so a long voice outlives a short one", function()
			local scene = rig()
			expect(scene.mixer:admit("hit")):toBe(true)
			expect(scene.mixer:admit("thud")):toBe(true)
			scene.control.now = 4
			expect(scene.mixer:activeVoices("impact")):toBe(1)
			scene.control.now = 10
			expect(scene.mixer:activeVoices("impact")):toBe(0)
		end)
		it("never admits a cue whose family allows no voices", function()
			local scene = rig()
			expect(scene.mixer:admit("mute")):toBe(false)
			expect(scene.mixer:gate("mute")):toBe(false)
			expect(scene.mixer:activeVoices("silent")):toBe(0)
		end)
		it("gates catalogued cues by the same limits and lets uncatalogued cues through untracked", function()
			local scene = rig()
			expect(scene.mixer:gate("chime")):toBe(true)
			expect(scene.mixer:gate("chime")):toBe(false)
			for _ = 1, 3 do
				expect(scene.mixer:gate("uncatalogued")):toBe(true)
				expect(scene.mixer:admit("uncatalogued")):toBe(false)
			end
			expect(scene.mixer:activeVoices("interface")):toBe(1)
		end)
		it("ducks the bed only while a listed family sounds", function()
			local scene = rig()
			expect(scene.mixer:admit("chime")):toBe(true)
			expect(scene.mixer:duckGain()):toBe(1)
			expect(scene.mixer:admit("thud")):toBe(true)
			expect(scene.mixer:duckGain()):toBe(0.5)
			scene.control.now = 4
			expect(scene.mixer:duckGain()):toBe(1)
		end)
		it("prefers the voice gain over family ducking and restores when voice ends", function()
			local scene = rig()
			scene.mixer:setVoiceActive(true)
			expect(scene.mixer:duckGain()):toBe(0.25)
			expect(scene.mixer:admit("hit")):toBe(true)
			expect(scene.mixer:duckGain()):toBe(0.25)
			scene.mixer:setVoiceActive(false)
			expect(scene.mixer:duckGain()):toBe(0.5)
			scene.mixer:setVoiceActive(false)
			expect(scene.mixer:duckGain()):toBe(0.5)
		end)
		it("reads the catalog on every decision so retuned limits apply at once", function()
			local scene = rig()
			expect(scene.mixer:admit("chime")):toBe(true)
			expect(scene.mixer:admit("chime")):toBe(false)
			scene.specs.chime = { family = "interface", maxVoices = 2, minIntervalSec = 0, voiceSec = 1 }
			expect(scene.mixer:admit("chime")):toBe(true)
			scene.duck.families = { "interface" }
			expect(scene.mixer:duckGain()):toBe(0.5)
		end)
		it("leaves borrowed specifications and duck settings unchanged", function()
			local scene = rig()
			table.freeze(scene.specs.hit)
			table.freeze(scene.duck.families)
			table.freeze(scene.duck)
			expect(scene.mixer:admit("hit")):toBe(true)
			expect(scene.mixer:duckGain()):toBe(0.5)
			expect(scene.specs.hit):toEqual({ family = "impact", maxVoices = 2, minIntervalSec = 2, voiceSec = 10 })
			expect(scene.duck):toEqual({ bedGain = 0.5, voiceBedGain = 0.25, families = { "impact" } })
		end)
		it("keeps separate mixers independent", function()
			local first, second = rig(), rig()
			expect(first.mixer:admit("chime")):toBe(true)
			first.mixer:setVoiceActive(true)
			expect(second.mixer:activeVoices("interface")):toBe(0)
			expect(second.mixer:admit("chime")):toBe(true)
			expect(second.mixer:duckGain()):toBe(1)
		end)
	end)
end
