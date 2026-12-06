--!strict

local Bdd = require("@verify/src/bdd")
local HitPause = require("./hit-pause")
local Verify = require("@verify/src/core")

type Track = { name: string, speed: number, playing: boolean }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function rig()
		local now = 0
		local log: { string } = {}
		local frame: (() -> ())? = nil
		local connects, disconnects = 0, 0
		local attack = { name = "swing", speed = 1.5, playing = true }
		local recoil = { name = "recoil", speed = 1, playing = true }
		local idle = { name = "idle", speed = 0.8, playing = true }
		local bodies: { [string]: { Track } } = { attacker = { attack }, target = { recoil, idle } }
		local pause = HitPause.create({
			clock = function(): number
				return now
			end,
			connect = function(callback: () -> ()): () -> ()
				connects += 1
				frame = callback
				return function()
					disconnects += 1
					frame = nil
				end
			end,
			tracks = function(body: string): { Track }
				return bodies[body] or {}
			end,
			speed = function(track: Track): number
				return track.speed
			end,
			adjust = function(track: Track, speed: number)
				track.speed = speed
				table.insert(log, track.name .. "=" .. tostring(speed))
			end,
			playing = function(track: Track): boolean
				return track.playing
			end,
		}, { light = 0.05, heavy = 0.1, finisher = 0.2 })
		local function advance(to: number)
			now = to
			local callback = frame
			if callback ~= nil then
				callback()
			end
		end
		local function counts(): (number, number)
			return connects, disconnects
		end
		return pause, log, advance, counts, attack, recoil, idle
	end
	describe("hit pause", function()
		it("classifies hits and supplies default freeze durations", function()
			expect(HitPause.classify(false, false)):toBe("light")
			expect(HitPause.classify(true, false)):toBe("heavy")
			expect(HitPause.classify(false, true)):toBe("finisher")
			expect(HitPause.classify(true, true)):toBe("finisher")
			expect(HitPause.DEFAULT_DURATIONS.light):toBe(0.05)
			expect(HitPause.DEFAULT_DURATIONS.heavy):toBe(0.095)
			expect(HitPause.DEFAULT_DURATIONS.finisher):toBe(0.13)
		end)
		it("freezes both bodies and restores each previous speed in freeze order on release", function()
			local pause, log, advance, counts = rig()
			expect(pause.hit("heavy", { "attacker", "target" })):toBe(0.1)
			expect(log):toEqual({ "swing=0", "recoil=0", "idle=0" })
			expect(pause.held()):toBe(3)
			advance(0.05)
			expect(#log):toBe(3)
			advance(0.1)
			expect(log):toEqual({ "swing=0", "recoil=0", "idle=0", "swing=1.5", "recoil=1", "idle=0.8" })
			expect(pause.held()):toBe(0)
			local connects, disconnects = counts()
			expect(connects):toBe(1)
			expect(disconnects):toBe(1)
		end)
		it("merges overlapping freezes by extending the release without refreezing", function()
			local pause, log, advance, counts = rig()
			pause.hit("light", { "target" })
			advance(0.03)
			pause.hit("finisher", { "attacker", "target" })
			expect(log):toEqual({ "recoil=0", "idle=0", "swing=0" })
			advance(0.06)
			expect(pause.held()):toBe(3)
			advance(0.25)
			expect(log):toEqual({ "recoil=0", "idle=0", "swing=0", "recoil=1", "idle=0.8", "swing=1.5" })
			local connects, disconnects = counts()
			expect(connects):toBe(1)
			expect(disconnects):toBe(1)
		end)
		it("keeps a longer pending release when a shorter hit overlaps it", function()
			local pause, _log, advance, _counts, _attack, recoil = rig()
			pause.hit("finisher", { "target" })
			pause.hit("light", { "target" })
			advance(0.1)
			expect(recoil.speed):toBe(0)
			advance(0.2)
			expect(recoil.speed):toBe(1)
		end)
		it("restores only tracks that are still playing", function()
			local pause, log, advance, _counts, attack, recoil = rig()
			pause.hit("light", { "attacker", "target" })
			recoil.playing = false
			advance(0.05)
			expect(log):toEqual({ "swing=0", "recoil=0", "idle=0", "swing=1.5", "idle=0.8" })
			expect(attack.speed):toBe(1.5)
			expect(recoil.speed):toBe(0)
		end)
		it("releases everything at once and ignores bodies without playing tracks", function()
			local pause, log, _advance, counts = rig()
			pause.hit("light", { "missing" })
			expect(pause.held()):toBe(0)
			local idleConnects = counts()
			expect(idleConnects):toBe(0)
			pause.hit("heavy", { "attacker" })
			pause.release()
			expect(log):toEqual({ "swing=0", "swing=1.5" })
			local connects, disconnects = counts()
			expect(connects):toBe(1)
			expect(disconnects):toBe(1)
		end)
	end)
	describe("hit flash", function()
		local function flashRig(existing: boolean)
			local log: { string } = {}
			local due = 0
			local later: (() -> ())? = nil
			local flash = HitPause.flasher({
				present = function(_target: string): boolean
					return existing
				end,
				mount = function(target: string, color: HitPause.Rgb, fill: number): (string?, () -> ())
					table.insert(log, `mount {target} {color.r},{color.g},{color.b} {fill}`)
					return "highlight", function()
						table.insert(log, "dispose")
					end
				end,
				fade = function(handle: string, seconds: number)
					table.insert(log, `fade {handle} {seconds}`)
				end,
				schedule = function(seconds: number, callback: () -> ())
					due, later = seconds, callback
				end,
			})
			local function finish(): number
				local callback = later
				if callback ~= nil then
					callback()
				end
				return due
			end
			return flash, log, finish
		end
		it("mounts a white fill, fades it over the configured time and disposes it afterwards", function()
			local flash, log, finish = flashRig(false)
			expect(flash("foe")):toBe(true)
			expect(log):toEqual({ "mount foe 1,1,1 0.4", "fade highlight 0.09" })
			expect(math.abs(finish() - 0.11) < 1e-9):toBe(true)
			expect(log[3]):toBe("dispose")
		end)
		it("skips a target that already shows a flash", function()
			local flash, log = flashRig(true)
			expect(flash("foe")):toBe(false)
			expect(log):toEqual({})
		end)
		it("uses a consumer style and disposes a mount that produced no highlight", function()
			local log: { string } = {}
			local flash = HitPause.flasher({
				present = function(_target: string): boolean
					return false
				end,
				mount = function(_target: string, color: HitPause.Rgb, fill: number): (string?, () -> ())
					table.insert(log, `mount {color.r},{color.g},{color.b} {fill}`)
					return nil, function()
						table.insert(log, "dispose")
					end
				end,
				fade = function(_handle: string, _seconds: number)
					table.insert(log, "fade")
				end,
				schedule = function(_seconds: number, _callback: () -> ())
					table.insert(log, "schedule")
				end,
			}, { color = { r = 1, g = 0, b = 0 }, fill = 0.2, seconds = 0.2 })
			expect(flash("foe")):toBe(false)
			expect(log):toEqual({ "mount 1,0,0 0.2", "dispose" })
		end)
	end)
end
