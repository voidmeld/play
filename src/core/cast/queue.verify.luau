--!strict

local Bdd = require("@verify/src/bdd")
local Engine = require("../../../tools/fixtures/engine")
local Queue = require("./queue")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local config: Queue.Config = { windowSec = 0.4, minRetrySec = 0.05, maxRequeues = 4 }

local function newScene(config: Queue.Config)
	local clock = Engine.clock()
	local law = Queue.rules(config)
	local state: Queue.State<string> = { nextToken = 1 }
	local fired: { Queue.Entry<string> } = {}
	local function enqueue(
		payload: string,
		requeues: number,
		reason: string?,
		remainingSec: number?
	): Queue.Entry<string>?
		local updated, entry = law.enqueue(state, payload, requeues, reason, remainingSec, clock.clock())
		state = updated
		if entry ~= nil then
			local pending = entry
			clock.schedule(pending.dueAt - clock.clock(), function()
				local nextState, taken = Queue.take(state, pending.token, clock.clock())
				state = nextState
				if taken ~= nil then
					table.insert(fired, taken)
				end
			end)
		end
		return entry
	end
	return {
		clock = clock,
		law = law,
		enqueue = enqueue,
		cancel = function(token: number?)
			state = Queue.cancel(state, token)
		end,
		snapshot = function(): Queue.State<string>
			return state
		end,
		fired = fired,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("queue", function()
		it("queue admission preserves reason, inclusive window and finite boundaries", function()
			local law = Queue.rules(config)
			expect(law.shouldQueue("on_gcd", 0.4)):toBe(true)
			for _, remaining in { 0, -1, 0.41, math.huge, -math.huge, (math.huge - math.huge) } do
				expect(law.shouldQueue("on_gcd", remaining)):toBe(false)
			end
			Spec.is(law.shouldQueue("on_gcd", nil), false, law.shouldQueue(nil, 0.2), false)
			Spec.is(law.shouldQueue("on_cooldown", 0.2), false, law.delayFor(1e-17), 0.05)
			Spec.is(law.delayFor(0.3), 0.3, law.minimumCadenceSec(1.5), 1.1, law.minimumCadenceSec(0.2), 0)
		end)
		it("replacement fences stale callbacks and consumption is once only", function()
			local scene = newScene(config)
			local first = assert(scene.enqueue("first", 0, "on_gcd", 0.125))
			local original = scene.snapshot()
			local second = assert(scene.enqueue("second", 0, "on_gcd", 0.25))
			expect(second.token > first.token):toBe(true)
			scene.clock.advance(0.125)
			Spec.is(#scene.fired, 0, assert(scene.snapshot().queued).payload, "second")
			scene.clock.advance(0.125)
			Spec.is(#scene.fired, 1, scene.fired[1].payload, "second", scene.fired[1].requeues, 1)
			Spec.is(scene.snapshot().queued, nil, assert(original.queued).payload, "first")
			local unchanged, missing = Queue.take(scene.snapshot(), second.token, scene.clock.clock())
			Spec.is(unchanged == scene.snapshot(), true, missing, nil)
		end)
		it("cancellation retains token generations and isolates owners", function()
			local scene = newScene(config)
			local other = newScene(config)
			local first = assert(scene.enqueue("cancelled", 0, "on_gcd", 0.25))
			other.enqueue("other", 0, "on_gcd", 0.25)
			scene.cancel(first.token + 1)
			expect(scene.snapshot().queued):toEqual(first)
			scene.cancel(nil)
			local replacement = assert(scene.enqueue("replacement", 0, "on_gcd", 0.25))
			scene.cancel(first.token)
			expect(replacement.token > first.token):toBe(true)
			scene.clock.advance(1)
			other.clock.advance(1)
			Spec.is(#scene.fired, 1, scene.fired[1].payload, "replacement", other.fired[1].payload, "other")
			scene.enqueue("stopped", 0, "on_gcd", 0.25)
			scene.cancel(nil)
			scene.clock.advance(1)
			expect(#scene.fired):toBe(1)
		end)
		it("retry chains terminate at the bound and refusals preserve state identity", function()
			local scene = newScene(config)
			for attempt = 0, 3 do
				expect(assert(scene.enqueue("cast", attempt, "on_gcd", 1e-17)).requeues):toBe(attempt + 1)
				scene.clock.advance(0.05)
			end
			expect(#scene.fired):toBe(4)
			local original = scene.snapshot()
			for _, count in { 4, 5, -1, 0.5, math.huge, (math.huge - math.huge) } do
				Spec.is(scene.enqueue("cast", count, "on_gcd", 0.2), nil, scene.snapshot() == original, true)
			end
			Spec.is(scene.enqueue("cast", 0, "out_of_range", 0.2), nil, scene.snapshot() == original, true)
		end)
		it("early wakeups preserve the queue until the due clock", function()
			local empty: Queue.State<string> = { nextToken = 1 }
			local state, entry = Queue.rules(config).enqueue(empty, "cast", 0, "on_gcd", 0.25, 10)
			local early, missing = Queue.take(state, assert(entry).token, 10.125)
			Spec.is(early == state, true, missing, nil)
			local taken, result = Queue.take(state, assert(entry).token, 10.25)
			expect(result):toEqual(entry)
			Spec.is(taken.queued, nil, empty.nextToken, 1, empty.queued, nil)
			expect(Queue.empty()):toEqual({ nextToken = 1 })
		end)
		it("global cooldown, cast and channel windows expire independently over the clock seam", function()
			local scene = newScene(config)
			scene.clock.advance(10)
			local windows = Queue.windows(scene.clock.clock(), 1, 2, 3)
			expect(Queue.ready(windows, scene.clock.clock())):toBe(false)
			scene.clock.advance(1)
			local gcd, cast, channel = Queue.remaining(windows, scene.clock.clock())
			expect({ gcd, cast, channel }):toEqual({ 0, 1, 2 })
			scene.clock.advance(1)
			expect(Queue.ready(windows, scene.clock.clock())):toBe(false)
			scene.clock.advance(1)
			Spec.is(Queue.ready(windows, scene.clock.clock()), true, Queue.ready(windows, 20), true)
			expect(windows):toEqual({ gcdReadyAt = 11, castReadyAt = 12, channelReadyAt = 13 })
			expect(Queue.ready(Queue.windows(10, 0, 0, 0), 10)):toBe(true)
		end)
		it("configuration is captured and invalid timing fails before producing state", function()
			local supplied = table.clone(config)
			local law = Queue.rules(supplied)
			supplied.windowSec = 10
			expect(law.shouldQueue("on_gcd", 1)):toBe(false)
			for _, invalid in
				{
					{ windowSec = -1, minRetrySec = 0.05, maxRequeues = 4 },
					{ windowSec = 0.4, minRetrySec = 0, maxRequeues = 4 },
					{ windowSec = 0.4, minRetrySec = 0.05, maxRequeues = 0.5 },
					{ windowSec = math.huge, minRetrySec = 0.05, maxRequeues = 4 },
				}
			do
				expect((pcall(Queue.rules, invalid))):toBe(false)
			end
			expect((pcall(Queue.windows, (math.huge - math.huge), 0, 0, 0))):toBe(false)
			Spec.is(pcall(Queue.windows, 0, -1, 0, 0), false, pcall(law.delayFor, math.huge), false)
		end)
	end)
end
