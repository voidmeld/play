--!strict

local HitPause = require("@play/src/roblox/hit-pause")

type Track = { speed: number, playing: boolean }
type Flash = { target: string, color: HitPause.Rgb, fill: number, fadeSec: number?, disposed: boolean }

local now = 0
local frame: (() -> ())? = nil
local swing: Track = { speed = 1.5, playing = true }
local recoil: Track = { speed = 1, playing = true }
local tracksOf: { [string]: { Track } } = { ["actor-a"] = { swing }, ["actor-b"] = { recoil } }
local flashes: { [string]: Flash } = {}
local timers: { { seconds: number, callback: () -> () } } = {}
local function advance(to: number)
	now = to
	if frame ~= nil then
		frame()
	end
end
local host: HitPause.Host<string, Track> = {
	clock = function(): number
		return now
	end,
	connect = function(callback: () -> ()): () -> ()
		frame = callback
		return function()
			frame = nil
		end
	end,
	tracks = function(body: string): { Track }
		return tracksOf[body] or {}
	end,
	speed = function(track: Track): number
		return track.speed
	end,
	adjust = function(track: Track, speed: number)
		track.speed = speed
	end,
	playing = function(track: Track): boolean
		return track.playing
	end,
}
local flashHost: HitPause.FlashHost<string, Flash> = {
	present = function(target: string): boolean
		return flashes[target] ~= nil
	end,
	mount = function(target: string, color: HitPause.Rgb, fill: number): (Flash?, () -> ())
		local flash: Flash = { target = target, color = color, fill = fill, disposed = false }
		flashes[target] = flash
		return flash, function()
			flash.disposed = true
			flashes[target] = nil
		end
	end,
	fade = function(flash: Flash, seconds: number)
		flash.fadeSec = seconds
	end,
	schedule = function(seconds: number, callback: () -> ())
		table.insert(timers, { seconds = seconds, callback = callback })
	end,
}

local pause = HitPause.create(host, { light = 0.05, heavy = 0.1, finisher = 0.2 })
local flash = HitPause.flasher(flashHost, { fill = 0.5, seconds = 0.1, linger = 0.05 })
local held = pause.hit(HitPause.classify(true, false), { "actor-a", "actor-b" })
assert(held == 0.1 and pause.held() == 2 and swing.speed == 0 and recoil.speed == 0)
assert(flash("actor-b") and not flash("actor-b"))
advance(0.1)
assert(pause.held() == 0 and swing.speed == 1.5 and recoil.speed == 1)

assert(frame == nil and #timers == 1 and math.abs(timers[1].seconds - 0.15) < 1e-9)
local shown = assert(flashes["actor-b"])
assert(shown.fill == 0.5 and shown.fadeSec == 0.1 and shown.color.r == 1)
timers[1].callback()
assert(shown.disposed and flash("actor-b"))
pause.hit("finisher", { "actor-a" })
assert(swing.speed == 0 and pause.held() == 1)
pause.release()
assert(swing.speed == 1.5 and pause.held() == 0 and frame == nil)
assert(HitPause.classify(true, true) == "finisher" and HitPause.DEFAULT_DURATIONS.light == 0.05)
