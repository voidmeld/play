--!strict

local Bdd = require("@verify/src/bdd")
local Queue = require("./equipment-queue")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local function fixture()
	local threads: { thread } = {}
	local active = true
	local traces: { { character: string, before: boolean, after: boolean? } } = {}
	local warnings: { string } = {}
	local queue = Queue.create({
		spawn = function(body: () -> ())
			local co = coroutine.create(body)
			table.insert(threads, co)
			local ok, reason = coroutine.resume(co)
			assert(ok, tostring(reason))
		end,
		active = function()
			return active
		end,
		current = function(_player: string, _character: string)
			return true
		end,
		perform = function(_player: string, character: string, fence: () -> boolean)
			if character == "broken" then
				error("mesh service threw")
			end
			local trace: { character: string, before: boolean, after: boolean? } =
				{ character = character, before = fence() }
			table.insert(traces, trace)
			coroutine.yield()
			trace.after = fence()
		end,
		warn = function(message: string)
			table.insert(warnings, message)
		end,
	})
	local function resolve()
		for _, co in threads do
			if coroutine.status(co) == "suspended" then
				local ok, reason = coroutine.resume(co)
				assert(ok, tostring(reason))
			end
		end
	end
	return queue, traces, warnings, resolve, function(value: boolean)
		active = value
	end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("equipment application queue", function()
		it("returns before stalled gear resolves and fences a stale request", function()
			local queue, traces, _warnings, resolve = fixture()
			queue.request("a", "first")
			Spec.is(traces[1].before, true, traces[1].after, nil, queue.running("a"), true)
			queue.invalidate("a")
			resolve()
			Spec.is(traces[1].after, false, queue.running("a"), false)
		end)
		it("drains only the newest pending body while keeping players independent", function()
			local queue, traces, _warnings, resolve = fixture()
			queue.request("a", "first")
			queue.request("a", "second")
			queue.request("a", "third")
			queue.request("b", "other")
			Spec.is(queue.generation("a"), 3, #traces, 2)
			resolve()
			resolve()
			Spec.is(#traces, 3, traces[1].after, false, traces[3].character, "third")
			Spec.is(traces[3].after, true, queue.running("a"), false)
		end)
		it("keeps draining after a failed apply and forgets departed players when the service stops", function()
			local queue, traces, warnings, resolve, setActive = fixture()
			queue.request("a", "broken")
			queue.request("a", "first")
			queue.request("a", "second")
			expect(#warnings):toBe(1)
			expect(warnings[1]):toContain("mesh service threw")
			setActive(false)
			resolve()
			expect(#traces):toBe(1)
			queue.forget("a")
			Spec.is(queue.generation("a"), nil, queue.running("a"), false)
			queue.dispose()
		end)
	end)
end
