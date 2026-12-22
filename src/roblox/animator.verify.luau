--!strict

local Animator = require("./animator")
local Bdd = require("@verify/src/bdd")
local MotionAction = require("../core/motion/action")
local Verify = require("@verify/src/core")

type Track = { clip: string, seconds: number, playing: boolean }
type Probe = { now: number, clockReads: number, playingReads: number, tracks: { [string]: Track } }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function rig(
		broken: { [string]: boolean }?,
		retrySeconds: number?,
		loadAttempts: number?,
		raising: { [string]: boolean }?
	)
		local log: { string } = {}
		local reports: { string } = {}
		local loads: { [string]: number } = {}
		local probe: Probe = { now = 0, clockReads = 0, playingReads = 0, tracks = {} }
		local host: Animator.Host<string, Track> = {
			load = function(clip: string): Track?
				loads[clip] = (loads[clip] or 0) + 1
				if raising ~= nil and raising[clip] then
					error("load raised")
				end
				if broken ~= nil and broken[clip] then
					return nil
				end
				table.insert(log, "load " .. clip)
				local track: Track = { clip = clip, seconds = 1.25, playing = false }
				probe.tracks[clip] = track
				return track
			end,
			play = function(track: Track, fade: number)
				track.playing = true
				table.insert(log, `play {track.clip} {fade}`)
			end,
			stop = function(track: Track, fade: number)
				track.playing = false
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
			playing = function(track: Track): boolean
				probe.playingReads += 1
				return track.playing
			end,
			destroy = function(track: Track)
				table.insert(log, "destroy " .. track.clip)
			end,
			clock = function(): number
				probe.clockReads += 1
				return probe.now
			end,
		}
		local animator = Animator.create({
			host = host,
			gaits = {
				idle = "clip-idle",
				walk = "clip-walk",
				run = "clip-run",
				stroll = "clip-walk",
				guard = "clip-block",
			},
			actions = { swing = "clip-swing", block = "clip-block" },
			fade = 0.25,
			actionFade = 0.05,
			retrySeconds = retrySeconds,
			loadAttempts = loadAttempts,
			report = function(reason: string, name: string)
				table.insert(reports, reason .. " " .. name)
			end,
		})
		local function drain(): { string }
			local seen = table.clone(log)
			table.clear(log)
			return seen
		end
		return animator, drain, reports, loads, probe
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
			local animator, drain, _reports, _loads, probe = rig()
			animator.locomotion("walk")
			drain()
			for _ = 1, 5 do
				expect(animator.locomotion("walk")):toBe(true)
			end
			expect(animator.locomotion("stroll")):toBe(true)
			expect(drain()):toEqual({})
			expect({ probe.clockReads, probe.playingReads }):toEqual({ 0, 0 })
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

		it("retries a failed load on the first request after the delay and stops after the last attempt", function()
			local broken = { ["clip-run"] = true, ["clip-swing"] = true }
			local animator, drain, reports, loads, probe = rig(broken, 2, 3)
			animator.locomotion("walk")
			drain()
			for _ = 1, 4 do
				expect(animator.locomotion("run")):toBe(false)
				expect(animator.action("swing", "anticipation", 0, 1)):toBe(false)
			end
			expect({ loads["clip-run"], loads["clip-swing"] }):toEqual({ 1, 1 })
			probe.now = 1.99
			expect(animator.locomotion("run")):toBe(false)
			expect(animator.action("swing", "anticipation", 0, 1)):toBe(false)
			expect({ loads["clip-run"], loads["clip-swing"] }):toEqual({ 1, 1 })
			probe.now = 2
			for _ = 1, 4 do
				expect(animator.locomotion("run")):toBe(false)
			end
			expect(loads["clip-run"]):toBe(2)
			probe.now = 3.99
			expect(animator.locomotion("run")):toBe(false)
			expect(loads["clip-run"]):toBe(2)
			probe.now = 4
			expect(animator.locomotion("run")):toBe(false)
			expect(loads["clip-run"]):toBe(3)
			probe.now = 1000
			local reads = probe.clockReads
			for _ = 1, 4 do
				expect(animator.locomotion("run")):toBe(false)
			end
			expect({ loads["clip-run"], probe.clockReads - reads }):toEqual({ 3, 0 })
			expect(reports):toEqual({ "load_failed run", "load_failed swing" })
			expect(drain()):toEqual({})
			expect(animator.loaded()):toBe(1)
			expect(animator.locomotion("walk")):toBe(true)
			expect(animator.action("swing", "done", 0, 1)):toBe(false)
			expect(drain()):toEqual({})
			broken["clip-swing"] = false
			expect(animator.action("swing", "contact", 0.5, 1)):toBe(true)
			expect(drain()):toEqual({
				"load clip-swing",
				"play clip-swing 0.05",
				"speed clip-swing 1",
				"time clip-swing 0.5",
			})
			expect({ loads["clip-swing"], animator.loaded() }):toEqual({ 2, 2 })
			expect(reports):toEqual({ "load_failed run", "load_failed swing" })
		end)

		it("shows a gait whose load succeeds on a retry and stops the one that kept playing", function()
			local broken = { ["clip-run"] = true }
			local animator, drain, reports, loads, probe = rig(broken, 2, 3)
			animator.locomotion("walk")
			drain()
			expect(animator.locomotion("run")):toBe(false)
			broken["clip-run"] = false
			expect(animator.locomotion("run")):toBe(false)
			expect(drain()):toEqual({})
			probe.now = 2
			expect(animator.locomotion("run")):toBe(true)
			expect(drain()):toEqual({ "load clip-run", "stop clip-walk 0.25", "play clip-run 0.25" })
			expect(animator.locomotion("run")):toBe(true)
			expect(drain()):toEqual({})
			expect(reports):toEqual({ "load_failed run" })
			expect(loads["clip-run"]):toBe(2)
		end)

		it("loads and plays a gait on the request after its load raised, with the earlier gait still shown", function()
			local raising: { [string]: boolean } = { ["clip-run"] = true }
			local animator, drain, _reports, loads = rig(nil, nil, nil, raising)
			expect(animator.locomotion("idle")):toBe(true)
			expect(drain()):toEqual({ "load clip-idle", "play clip-idle 0.25" })
			expect((pcall(animator.locomotion, "run"))):toBe(false)
			expect(drain()):toEqual({})
			raising["clip-run"] = nil
			expect(animator.locomotion("run")):toBe(true)
			expect(drain()):toEqual({ "load clip-run", "stop clip-idle 0.25", "play clip-run 0.25" })
			expect(loads["clip-run"]):toBe(2)
			expect(animator.locomotion("run")):toBe(true)
			expect(drain()):toEqual({})
		end)

		it("waits the default delay, never retries with one attempt and retries at once with no delay", function()
			local broken = { ["clip-run"] = true }
			local animator, _drain, _reports, loads, probe = rig(broken)
			expect({ Animator.DEFAULT_RETRY_SECONDS, Animator.DEFAULT_LOAD_ATTEMPTS }):toEqual({ 5, 3 })
			animator.locomotion("run")
			probe.now = 4.99
			animator.locomotion("run")
			expect(loads["clip-run"]):toBe(1)
			for now = 5, 60, 5 do
				probe.now = now
				animator.locomotion("run")
			end
			expect(loads["clip-run"]):toBe(3)
			local once, _, _, onceLoads, onceProbe = rig(broken, 0, 1)
			for now = 0, 3 do
				onceProbe.now = now
				expect(once.locomotion("run")):toBe(false)
			end
			expect(onceLoads["clip-run"]):toBe(1)
			local eager, _, _, eagerLoads = rig(broken, 0, 4)
			for _ = 1, 9 do
				expect(eager.action("block", "contact", 0, 1)):toBe(true)
				expect(eager.locomotion("run")):toBe(false)
			end
			expect(eagerLoads["clip-run"]):toBe(4)
			local stalled, _, _, stalledLoads, stalledProbe = rig(broken, 2, 3)
			stalled.locomotion("run")
			stalledProbe.now = math.nan
			stalled.locomotion("run")
			expect(stalledLoads["clip-run"]):toBe(1)
		end)

		it("starts an action clip once, follows its speed, resyncs on each phase and stops with a fade", function()
			local animator, drain, _reports, _loads, probe = rig()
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
			expect(probe.playingReads):toBe(0)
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
			expect(probe.clockReads):toBe(0)
		end)

		it("holds an unconfirmed action at its contact mark and resumes when the outcome arrives", function()
			local animator, drain, _reports, _loads, probe = rig()
			local timing: MotionAction.Timing = { anticipation = 0.25, contact = 0.125, recovery = 0.5 }
			local marks: MotionAction.Marks = { contact = 0.5, recovery = 0.75, ending = 1.25 }
			local function frame(elapsed: number, confirmed: number?): boolean
				local at, speed = MotionAction.outcomePosition(timing, elapsed, marks, confirmed)
				return animator.action("swing", MotionAction.phase(timing, elapsed, confirmed), at, speed)
			end
			expect(frame(0, nil)):toBe(true)
			drain()
			expect(frame(0.25, nil)):toBe(true)
			expect(drain()):toEqual({ "speed clip-swing 0", "time clip-swing 0.5" })
			local reads = probe.playingReads
			for _, elapsed in { 0.375, 0.5, 1 } do
				expect(frame(elapsed, nil)):toBe(true)
			end
			expect(drain()):toEqual({})
			expect(probe.playingReads):toBe(reads)
			expect(frame(1.0625, 0.0625)):toBe(true)
			expect(drain()):toEqual({ "speed clip-swing 2", "time clip-swing 0.625" })
			expect(frame(1.25, 0.25)):toBe(true)
			expect(drain()):toEqual({ "speed clip-swing 1", "time clip-swing 0.875" })
			expect(frame(1.7, 0.7)):toBe(false)
			expect(drain()):toEqual({ "stop clip-swing 0.05" })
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
			animator.action("swing", "hold", -3)
			expect(drain()):toEqual({ "time clip-swing 0" })
			animator.action("swing", "hold", math.nan)
			expect(drain()):toEqual({})
			animator.action("swing", "contact", 0.5, 1.5)
			expect(drain()):toEqual({ "speed clip-swing 1.5", "time clip-swing 0.5" })
		end)

		it("keeps the first position of an action within the clip", function()
			local animator, drain = rig()
			expect(animator.action("swing", "recovery", 9, 1)):toBe(true)
			expect(drain()):toEqual({
				"load clip-swing",
				"play clip-swing 0.05",
				"speed clip-swing 1",
				"time clip-swing 1.25",
			})
			expect(animator.action("block", "anticipation", -1, 1)):toBe(true)
			expect(drain()):toEqual({
				"stop clip-swing 0.05",
				"load clip-block",
				"play clip-block 0.05",
				"speed clip-block 1",
				"time clip-block 0",
			})
		end)

		it("sets the time again when the speed changes inside one phase", function()
			local animator, drain = rig()
			animator.action("swing", "contact", 0.5, 1)
			drain()
			expect(animator.action("swing", "contact", 0.6, 2)):toBe(true)
			expect(drain()):toEqual({ "speed clip-swing 2", "time clip-swing 0.6" })
			expect(animator.action("swing", "contact", 0.7, 2)):toBe(true)
			expect(drain()):toEqual({})
			expect(animator.action("swing", "contact", 0.8)):toBe(true)
			expect(drain()):toEqual({ "speed clip-swing 0", "time clip-swing 0.8" })
		end)

		it("plays an action again when it starts over after its clip ended", function()
			local animator, drain, _reports, _loads, probe = rig()
			animator.action("swing", "recovery", 1.2, 1)
			drain()
			probe.tracks["clip-swing"].playing = false
			expect(animator.action("swing", "recovery", 1.25, 1)):toBe(true)
			expect(animator.action("swing", "recovery", 1.25, 1)):toBe(true)
			expect(drain()):toEqual({})
			expect(probe.playingReads):toBe(0)
			expect(animator.action("swing", "anticipation", 0, 2)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 2", "time clip-swing 0" })
			expect(animator.action("swing", "anticipation", 0.1, 2)):toBe(true)
			expect(drain()):toEqual({})
			expect(animator.action("swing", "contact", 0.6, 2)):toBe(true)
			expect(drain()):toEqual({ "time clip-swing 0.6" })
			probe.tracks["clip-swing"].playing = false
			expect(animator.action("swing", "contact", 0.5, 2)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 2", "time clip-swing 0.5" })
			expect(animator.action("swing", "contact", 0.6, 2)):toBe(true)
			expect(drain()):toEqual({})
		end)

		it("leaves an ended clip alone while a running action still asks for its end", function()
			local animator, drain, _reports, _loads, probe = rig()
			animator.action("swing", "recovery", 1.2, 1)
			drain()
			probe.tracks["clip-swing"].playing = false
			expect(animator.action("swing", "contact", 1.25, 1)):toBe(true)
			expect(animator.action("swing", "recovery", 9, 2)):toBe(true)
			expect(drain()):toEqual({ "time clip-swing 1.25", "speed clip-swing 2", "time clip-swing 1.25" })
			expect(probe.playingReads):toBe(0)
			expect(animator.action("swing", "hold", 1.25)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 0", "time clip-swing 1.25" })
			probe.tracks["clip-swing"].playing = false
			expect(animator.action("swing", "recovery", 1.24, 2)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 2", "time clip-swing 1.24" })
			probe.tracks["clip-swing"].playing = false
			probe.tracks["clip-swing"].seconds = 0
			expect(animator.action("swing", "contact", 3, 2)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 2", "time clip-swing 3" })
		end)

		it("only sets the time when an action starts over while its clip still plays", function()
			local animator, drain, _reports, _loads, probe = rig()
			animator.action("swing", "contact", 0.6, 2)
			drain()
			expect(animator.action("swing", "contact", 0.5, 2)):toBe(true)
			expect(drain()):toEqual({ "time clip-swing 0.5" })
			expect(animator.action("swing", "anticipation", 0, 2)):toBe(true)
			expect(drain()):toEqual({ "time clip-swing 0" })
			expect(probe.playingReads):toBe(2)
			probe.tracks["clip-swing"].playing = false
			expect(animator.action("swing", "hold", 0.5, 2)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 0", "time clip-swing 0.5" })
			probe.tracks["clip-swing"].playing = false
			expect(animator.action("swing", "hold", 0.75, 2)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 0", "time clip-swing 0.75" })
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

		it("keeps a gait playing when an action on the same clip ends or is replaced", function()
			local animator, drain, _reports, loads = rig()
			expect(animator.locomotion("guard")):toBe(true)
			expect(drain()):toEqual({ "load clip-block", "play clip-block 0.25" })
			expect(animator.action("block", "contact", 0.3, 1)):toBe(true)
			expect(drain()):toEqual({ "play clip-block 0.05", "speed clip-block 1", "time clip-block 0.3" })
			expect(animator.action("block", "done", 0, 1)):toBe(false)
			expect(drain()):toEqual({ "play clip-block 0.25" })
			expect(animator.locomotion("guard")):toBe(true)
			expect(drain()):toEqual({})
			animator.action("block", "contact", 0.3, 1)
			drain()
			expect(animator.action("swing", "anticipation", 0, 2)):toBe(true)
			expect(drain()):toEqual({
				"play clip-block 0.25",
				"load clip-swing",
				"play clip-swing 0.05",
				"speed clip-swing 2",
				"time clip-swing 0",
			})
			expect({ loads["clip-block"], animator.loaded() }):toEqual({ 1, 2 })
		end)

		it("leaves a shared clip to its action while the gait changes away from it or onto it", function()
			local animator, drain = rig()
			animator.locomotion("guard")
			animator.action("block", "contact", 0.3, 1)
			drain()
			expect(animator.locomotion("walk")):toBe(true)
			expect(drain()):toEqual({ "load clip-walk", "play clip-walk 0.25" })
			expect(animator.action("block", "contact", 0.4, 1)):toBe(true)
			expect(drain()):toEqual({})
			expect(animator.locomotion("guard")):toBe(true)
			expect(drain()):toEqual({ "stop clip-walk 0.25" })
			expect(animator.locomotion("walk")):toBe(true)
			expect(drain()):toEqual({ "play clip-walk 0.25" })
			expect(animator.action("block", "done", 0, 1)):toBe(false)
			expect(drain()):toEqual({ "stop clip-block 0.05" })
			animator.action("block", "contact", 0.3, 1)
			animator.locomotion("guard")
			drain()
			expect(animator.action("block", "done", 0, 1)):toBe(false)
			expect(drain()):toEqual({ "play clip-block 0.25" })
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
			expect(animator.action("swing", "contact", 0.5, 1)):toBe(true)
			expect(drain()):toEqual({ "play clip-swing 0.05", "speed clip-swing 1", "time clip-swing 0.5" })
		end)

		it("stops a clip that a gait and an action share once", function()
			local animator, drain = rig()
			animator.locomotion("guard")
			animator.action("block", "contact", 0.3, 1)
			drain()
			animator.stopAll()
			expect(drain()):toEqual({ "stop clip-block 0.25" })
			expect(animator.locomotion("guard")):toBe(true)
			expect(drain()):toEqual({ "play clip-block 0.25" })
			animator.action("block", "contact", 0.3, 1)
			drain()
			animator.dispose()
			expect(drain()):toEqual({ "stop clip-block 0", "destroy clip-block" })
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
			"uses the default fades, snapshots the clip maps, keeps an unmeasured clip from zero up and rejects bad settings",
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
					playing = function(): boolean
						return true
					end,
					destroy = function() end,
					clock = function(): number
						return 0
					end,
				}
				local animator = Animator.create({ host = host, gaits = gaits, actions = { swing = "clip-swing" } })
				gaits.idle = nil
				expect(animator.locomotion("idle")):toBe(true)
				expect(animator.locomotion("crawl")):toBe(false)
				expect(animator.action("swing", "contact", 0.5, 1)):toBe(true)
				expect(animator.action("swing", "hold", 7)):toBe(true)
				expect(animator.action("swing", "hold", -2)):toBe(true)
				expect(played):toEqual({ Animator.DEFAULT_FADE, Animator.DEFAULT_ACTION_FADE, 0.5, 7, 0 })
				expect({ Animator.DEFAULT_FADE, Animator.DEFAULT_ACTION_FADE }):toEqual({ 0.2, 0.1 })
				expect(table.isfrozen(animator)):toBe(true)
				expect(function()
					Animator.create({ host = host, gaits = {}, actions = {}, fade = -1 })
				end):toThrow "animator_fade_must_not_be_negative"
				expect(function()
					Animator.create({ host = host, gaits = {}, actions = {}, actionFade = -1 })
				end):toThrow "animator_fade_must_not_be_negative"
				expect(function()
					Animator.create({ host = host, gaits = {}, actions = {}, retrySeconds = -1 })
				end):toThrow "animator_retry_seconds_must_not_be_negative"
				expect(function()
					Animator.create({ host = host, gaits = {}, actions = {}, loadAttempts = 0 })
				end):toThrow "animator_load_attempts_must_be_positive"
			end
		)
	end)
end
