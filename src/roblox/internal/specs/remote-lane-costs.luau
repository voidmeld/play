--!strict

local Bdd = require("@verify/src/bdd")
local Fixture = require("./remote-fixture")
local Payload = require("../../../core/net/payload")
local Result = require("../../../kernel/result")
local Spec = require("../../../../tools/fixtures/spec")

local fixture, recorder = Fixture.fixture, Fixture.recorder

return function(test: Bdd.Bdd)
	local it, expect = test.it, test.expect
	local function refuses(setup: () -> ())
		expect(pcall(setup)):toBe(false)
	end
	it("spends a declared lane cost per request while the channel still spends one token", function()
		local f = fixture(4)
		local seen: { string } = {}
		local reasons, record = recorder()
		f.service.register("channel", f.handler, {
			lane = { capacity = 3, refillPerSec = 0 },
			cost = function(player: string, ...: unknown): number
				local weight = ...
				table.insert(seen, player .. ":" .. select("#", ...) .. ":" .. tostring(weight))
				return if type(weight) == "number" then weight else 1
			end,
			refusedRecord = record,
		})
		Spec.is(f.accepted("a", 2, "x"), 1, f.denied("a", 2), 1, f.accepted("a", 1), 1)
		Spec.is(f.denied("a"), 1, f.state.calls, 2)
		Spec.equal(reasons, { "lane_limited", "lane_limited" }, seen, { "a:2:2", "a:1:2", "a:1:1", "a:0:nil" })
		Spec.is(f.reason("a", 1), "channel_limited", #seen, 4, f.accepted("b", 3, nil), 1)
		Spec.is(f.denied("b", 1), 1, f.state.calls, 3, seen[5], "b:2:3")
	end)
	it(
		"charges one lane token for a computed cost outside one to the lane capacity and never runs the handler",
		function()
			local f = fixture(20)
			local declared, throws, weighed = 0, false, 0
			local reasons, record = recorder()
			f.service.register("channel", function(_player: string, _args: Payload.Arguments)
				weighed += 1
			end, {
				lane = { capacity = 3, refillPerSec = 0 },
				cost = function(_player: string): number
					if throws then
						error(1, 0)
					end
					return declared
				end,
				refusedRecord = record,
			})
			f.service.register("channel", f.handler, nil)
			for index, invalid in { 0, 0.5, -1, 3.5, 4, math.huge, -math.huge, math.nan } do
				declared = invalid
				local outcome = f.service.receive("channel", "a")
				Spec.is(outcome.accepted, 1, outcome.refused, 1, outcome.reason, nil)
				expect(reasons[index]):toBe("cost_invalid")
			end
			throws = true
			local thrown = f.service.receive("channel", "a")
			Spec.is(thrown.accepted, 1, thrown.refused, 1, thrown.reason, nil)
			Spec.is(reasons[9], "cost_invalid", weighed, 0, f.state.calls, 9, f.state.notices, 1)
			throws, declared = false, 1
			Spec.is(f.denied("a"), 1, reasons[10], "lane_limited", weighed, 0, f.state.notices, 2)
			f.state.now = 2
			declared = 0
			Spec.is(f.denied("a"), 1, reasons[11], "cost_invalid", f.state.notices, 3)
			for _, charged in { { cost = 4, thrown = false }, { cost = 1, thrown = true } } do
				local sender = "b" .. tostring(charged.cost)
				declared, throws = charged.cost, charged.thrown
				expect(f.denied(sender)):toBe(1)
				declared, throws = 2, false
				expect(f.accepted(sender)):toBe(2)
				declared = 1
				expect(f.denied(sender)):toBe(1)
				f.service.forget(sender)
			end
			expect(weighed):toBe(2)
			local repeated = { "cost_invalid", "lane_limited", "cost_invalid", "lane_limited" }
			expect(table.move(reasons, 12, 15, 1, {})):toEqual(repeated)
		end
	)
	it("spends a fixed lane cost and refuses one outside one to the lane capacity at registration", function()
		local f = fixture(10)
		f.service.register("channel", f.handler, { lane = { capacity = 3, refillPerSec = 0 }, cost = 2 })
		Spec.is(f.accepted("a"), 1, f.denied("a"), 1, f.accepted("b"), 1, f.state.calls, 2)
		for _, invalid in { 0, 0.5, -1, 3.5, 4, math.huge, -math.huge, math.nan } do
			refuses(function()
				f.service.register("channel", f.handler, { lane = { capacity = 3, refillPerSec = 0 }, cost = invalid })
			end)
		end
		refuses(function()
			f.service.register("channel", f.handler, { cost = 1 })
		end)
		expect(f.service.served("channel")):toBe(1)
		for _, valid in { 1, 1.5, 3 } do
			f.service.register("channel", f.handler, { lane = { capacity = 3, refillPerSec = 0 }, cost = valid })
		end
		expect(f.service.served("channel")):toBe(4)
		f.service.forget("a")
		Spec.is(f.accepted("c"), 4, f.accepted("c"), 2, f.accepted("c"), 1, f.accepted("c"), 0)
	end)
	it("weighs the decoded arguments of a dispatched request", function()
		local f = fixture(10, {
			decode = function(...: unknown): Result.Result<Payload.Arguments>
				local weight: unknown = if ... == "heavy" then 3 else 1
				local marker: unknown = "decoded"
				return Result.ok(table.pack(weight, marker))
			end,
		})
		local seen: { string } = {}
		f.service.register("channel", f.handler, {
			lane = { capacity = 3, refillPerSec = 0 },
			cost = function(_player: string, weight: unknown, marker: unknown): number
				table.insert(seen, tostring(weight) .. ":" .. tostring(marker))
				return if type(weight) == "number" then weight else 1
			end,
		})
		Spec.is(f.accepted("a", "heavy"), 1, f.denied("a", "light"), 1)
		expect(seen):toEqual({ "3:decoded", "1:decoded" })
	end)
	it("deduplicates weighted lane refusals inside the refusal window", function()
		local f = fixture(10)
		f.service.register("channel", f.handler, {
			lane = { capacity = 3, refillPerSec = 1 },
			cost = Spec.always(2),
			refused = f.refused,
		})
		Spec.is(f.accepted("a"), 1, f.denied("a"), 1, f.denied("a"), 1, f.state.notices, 1)
		f.state.now = 1
		Spec.is(f.accepted("a"), 1, f.denied("a"), 1, f.state.notices, 1)
		f.state.now = 2
		Spec.is(f.denied("a"), 1, f.state.notices, 2, f.state.hooks, 4, f.state.calls, 2)
	end)
	it("keeps separate limit and cost refusal streaks for a weighted lane until it admits a request", function()
		local f = fixture(10, { noticePolicy = "streak" })
		local declared = 2
		f.service.register("channel", f.handler, {
			lane = { capacity = 3, refillPerSec = 1 },
			cost = function(_player: string): number
				return declared
			end,
		})
		expect(f.accepted("a")):toBe(1)
		f.service.receive("channel", "a")
		f.service.receive("channel", "a")
		expect(f.state.notices):toBe(1)
		declared = 0
		f.service.receive("channel", "a")
		f.service.receive("channel", "a")
		expect(f.state.notices):toBe(2)
		f.state.now = 1
		declared = 2
		Spec.is(f.accepted("a"), 0, f.state.notices, 2)
		f.state.now = 2
		expect(f.accepted("a")):toBe(1)
		f.service.receive("channel", "a")
		expect(f.state.notices):toBe(3)
		declared = 0
		f.service.receive("channel", "a")
		expect(f.state.notices):toBe(4)
	end)
	it("weighs standalone lanes and invoke handlers and refuses a cost without a lane", function()
		local f = fixture(10)
		local reasons, record = recorder()
		local lane = f.service.lane("channel", {
			lane = { capacity = 2, refillPerSec = 0 },
			cost = function(player: string, ...: unknown): number
				local weight = ...
				assert(player == "a" or player == "b")
				return if type(weight) == "number" then weight else 1
			end,
			refusedRecord = record,
		})
		Spec.is(lane.admit("a", 2), true, lane.admit("a", 1), false, lane.admit("b", 3), false)
		Spec.is(lane.admit("b", 2), false, lane.admit("b", 1), true, lane.admit("b", 1), false)
		expect(reasons):toEqual({ "lane_limited", "cost_invalid", "lane_limited", "lane_limited" })
		expect(f.state.notices):toBe(3)
		local invoke = f.service.serveInvoke("request", Spec.always("reply"), {
			lane = { capacity = 2, refillPerSec = 0 },
			cost = Spec.always(2),
			refusedArgs = Spec.always("refused"),
		})
		Spec.is(invoke.call("a"), "reply", invoke.call("a"), "refused")
		refuses(function()
			f.service.register("channel", f.handler, { cost = Spec.always(1) })
		end)
		expect(f.service.served("channel")):toBe(0)
		f.service.register("channel", f.handler, nil)
		expect(f.accepted("a")):toBe(1)
	end)
end
