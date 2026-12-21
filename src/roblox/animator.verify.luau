--!strict

local Animator = require("./animator")
local Bdd = require("@verify/src/bdd")
local MotionAction = require("../core/motion/action")
local Verify = require("@verify/src/core")

type Track = { clip: string, seconds: number }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function rig(broken: { [string]: boolean }?)
		local log: { string } = {}
		local reports: { string } = {}
		local loads: { [string]: number } = {}
		local host: Animator.Host<string, Track> = {
			load = function(clip: string): Track?
				loads[clip] = (loads[clip] or 0) + 1
				if broken ~= nil and broken[clip] then
					return nil
				end
				table.insert(log, "load " .. clip)
				return { clip = clip, seconds = 1.25 }
			end,
			play = function(track: Track, fade: number)
				table.insert(log, `play {track.clip} {fade}`)
			end,
			stop = function(track: Track, fade: number)
				table.insert(log, `stop {track.clip} {fade}`)
			end,
			setSpeed = function(track: Track, speed: number)
				table.insert(log, `speed {track.clip} {speed}`)
			end,
			setTime = function(track: Track, seconds: number)
				table.insert(log, `time {track.clip} {seconds}`)
			end,
			length = function(track: Track): number
				return track.seconds
			end,
			destroy = function(track: Track)
				table.insert(log, "destroy " .. track.clip)
			end,
		}
		local animator = Animator.create({
			host = host,
			gaits = { idle = "clip-idle", walk = "clip-walk", run = "clip-run", stroll = "clip-walk" },
			actions = { swing = "clip-swing", block = "clip-block" },
			fade = 0.25,
			actionFade = 0.05,
			report = function(reason: string, name: string)
				table.insert(reports, reason .. " " .. name)
			end,
		})
		local function drain(): { string }
			local seen = table.clone(log)
			table.clear(log)
			return seen
		end
		return animator, drain, reports, loads
	end

	describe("animator", function()
		it("cross-fades from the previous gait track to the new one once and reuses loaded tracks", function()
			local animator, drain, _reports, loads = rig()
			expect(animator.locomotion("idle")):toBe(true)
			expect(drain()):toEqual({ "load clip-idle", "play clip-idle 0.25" })
			expect(animator.locomotion("walk")):toBe(true)
			expect(drain()):toEqual({ "load clip-walk", "stop clip-idle 0.25", "play clip-walk 0.25" })
			expect(animator.locomotion("idle")):toBe(true)
			expect(drain()):toEqual({ "stop clip-walk 0.25", "play clip-idle 0.25" })
			expect(loads["clip-idle"]):toBe(1)
			expect(animator.loaded()):toBe(2)
		end)

		it("does nothing while the gait is unchanged or two gaits share one clip", function()
			local animator, drain = rig()
			animator.locomotion("walk")
			drain()
			for _ = 1, 5 do
				expect(animator.locomotion("walk")):toBe(true)
			end
			expect(animator.locomotion("stroll")):toBe(true)
			expect(drain()):toEqual({})
		end)

		it("keeps the shown gait and reports once when a gait has no clip", function()
			local animator, drain, reports = rig()
			animator.locomotion("walk")
			drain()
			for _ = 1, 3 do
				expect(animator.locomotion("swim")):toBe(false)
			end
			expect(drain()):toEqual({})
			expect(reports):toEqual({ "clip_missing swim" })
			expect(animator.locomotion("run")):toBe(true)
			expect(drain()):toEqual({ "load clip-run", "stop clip-walk 0.25", "play clip-run 0.25" })
			expect(animator.locomotion("swim")):toBe(false)
			expect(reports):toEqual({ "clip_missing swim" })
		end)

		it("does not raise or retry when the host cannot load a clip", function()
			local animator, drain, reports, loads = rig({ ["clip-run"] = true, ["clip-swing"] = true })
			animator.locomotion("walk")
			drain()
			for _ = 1, 4 do
				expect(animator.locomotion("run")):toBe(false)
				expect(animator.locomotion("walk")):toBe(true)
				expect(animator.action("swing", "anticipation", 0, 1)):toBe(false)
			end
			expect(loads["clip-run"]):toBe(1)
			expect(loads["clip-swing"]):toBe(1)
			expect(reports):toEqual({ "load_failed run", "load_failed swing" })
			expect(drain()):toEqual({})
			expect(animator.loaded()):toBe(1)
		end)

		it("starts an action clip once, follows its speed, resyncs on each phase and stops with a fade", function()
			local animator, drain = rig()
			local timing: MotionAction.Timing = { anticipation = 0.25, contact = 0.125, recovery = 0.5 }
			local marks: MotionAction.Marks = { contact = 0.5, recovery = 0.75, ending = 1.25 }
			local function frame(elapsed: number): boolean
				local at, speed = MotionAction.position(timing, elapsed, marks)
				return animator.action("swing", MotionAction.phase(timing, elapsed, elapsed), at, speed)
			end
			expect(frame(0)):toBe(true)
			expect(drain()):toEqual({
				"load clip-swing",
				"play clip-swing 0.05",
				"speed clip-swing 2",
				"time clip-swing 0",
			})
			expect(frame(0.125)):toBe(true)
			expect(drain()):toEqual({})
			expect(frame(0.25)):toBe(true)
			expect(drain()):toEqual({ "time clip-swing 0.5" })
			expect(frame(0.375)):toBe(true)
			expect(drain()):toEqual({ "speed clip-swing 1", "time clip-swing 0.75" })
			expect(frame(0.5)):toBe(true)
			expect(drain()):toEqual({})
			expect(frame(0.875)):toBe(false)
			expect(drain()):toEqual({ "stop clip-swing 0.05" })
			expect(frame(1)):toBe(false)
			expect(drain()):toEqual({})
			expect(frame(0)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 2", "time clip-swing 0" })
		end)

		it("freezes a held action and scrubs it to each supplied position within the clip", function()
			local animator, drain = rig()
			animator.action("swing", "anticipation", 0.1, 2)
			drain()
			expect(animator.action("swing", "hold", 0.4, 2)):toBe(true)
			expect(drain()):toEqual({ "speed clip-swing 0", "time clip-swing 0.4" })
			animator.action("swing", "hold", 0.4, 2)
			expect(drain()):toEqual({})
			animator.action("swing", "hold", 0.45)
			expect(drain()):toEqual({ "time clip-swing 0.45" })
			animator.action("swing", "hold", 9)
			expect(drain()):toEqual({ "time clip-swing 1.25" })
			animator.action("swing", "contact", 0.5, 1.5)
			expect(drain()):toEqual({ "speed clip-swing 1.5", "time clip-swing 0.5" })
		end)

		it("stops a refused action with a fade and never starts one that is refused before it plays", function()
			local animator, drain, _reports, loads = rig()
			expect(animator.action("block", "done", 0, 1)):toBe(false)
			expect(drain()):toEqual({})
			expect(loads["clip-block"]):toBeNil()
			animator.action("swing", "anticipation", 0.1, 2)
			drain()
			expect(animator.action("block", "done", 0, 1)):toBe(false)
			expect(drain()):toEqual({})
			expect(animator.action("swing", "done", 0.1, 2)):toBe(false)
			expect(animator.action("swing", "done", 0.1, 2)):toBe(false)
			expect(drain()):toEqual({ "stop clip-swing 0.05" })
		end)

		it("replaces a playing action with another and leaves the gait running", function()
			local animator, drain, reports = rig()
			animator.locomotion("walk")
			animator.action("swing", "anticipation", 0, 2)
			drain()
			expect(animator.action("block", "contact", 0.3, 1)):toBe(true)
			expect(drain()):toEqual({
				"stop clip-swing 0.05",
				"load clip-block",
				"play clip-block 0.05",
				"speed clip-block 1",
				"time clip-block 0.3",
			})
			expect(animator.action("kick", "anticipation", 0, 1)):toBe(false)
			expect(animator.action("kick", "contact", 0.2, 1)):toBe(false)
			expect(drain()):toEqual({ "stop clip-block 0.05" })
			expect(reports):toEqual({ "clip_missing kick" })
			expect(animator.locomotion("walk")):toBe(true)
			expect(drain()):toEqual({})
		end)

		it("stops everything playing and plays again on the next request", function()
			local animator, drain = rig()
			animator.locomotion("walk")
			animator.action("swing", "anticipation", 0, 2)
			drain()
			animator.stopAll()
			expect(drain()):toEqual({ "stop clip-walk 0.25", "stop clip-swing 0.05" })
			animator.stopAll()
			expect(drain()):toEqual({})
			expect(animator.locomotion("walk")):toBe(true)
			expect(drain()):toEqual({ "play clip-walk 0.25" })
		end)

		it("disposes by stopping what plays and destroying every loaded track exactly once", function()
			local animator, drain = rig()
			animator.locomotion("idle")
			animator.locomotion("walk")
			animator.action("swing", "anticipation", 0, 2)
			drain()
			animator.dispose()
			expect(drain()):toEqual({
				"stop clip-walk 0",
				"stop clip-swing 0",
				"destroy clip-idle",
				"destroy clip-walk",
				"destroy clip-swing",
			})
			expect(animator.loaded()):toBe(0)
			animator.dispose()
			animator.stopAll()
			expect(animator.locomotion("run")):toBe(false)
			expect(animator.action("block", "anticipation", 0, 1)):toBe(false)
			expect(animator.action("swing", "done", 0, 1)):toBe(false)
			expect(drain()):toEqual({})
		end)

		it(
			"uses the default fades, snapshots the clip maps, leaves an unmeasured clip unclamped and rejects a negative fade",
			function()
				local played: { number } = {}
				local gaits: { [string]: string } = { idle = "clip-idle" }
				local host: Animator.Host<string, string> = {
					load = function(clip: string): string?
						return clip
					end,
					play = function(_track: string, fade: number)
						table.insert(played, fade)
					end,
					stop = function() end,
					setSpeed = function() end,
					setTime = function(_track: string, seconds: number)
						table.insert(played, seconds)
					end,
					length = function(): number
						return 0
					end,
					destroy = function() end,
				}
				local animator = Animator.create({ host = host, gaits = gaits, actions = { swing = "clip-swing" } })
				gaits.idle = nil
				expect(animator.locomotion("idle")):toBe(true)
				expect(animator.locomotion("crawl")):toBe(false)
				expect(animator.action("swing", "contact", 0.5, 1)):toBe(true)
				expect(played):toEqual({ Animator.DEFAULT_FADE, Animator.DEFAULT_ACTION_FADE, 0.5 })
				expect(table.isfrozen(animator)):toBe(true)
				expect(function()
					Animator.create({ host = host, gaits = {}, actions = {}, fade = -1 })
				end):toThrow "animator_fade_must_not_be_negative"
			end
		)
	end)
end
