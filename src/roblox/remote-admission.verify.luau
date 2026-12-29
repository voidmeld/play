--!strict

local Admission = require("./remote-admission")
local Bdd = require("@verify/src/bdd")
local Payload = require("../core/net/payload")
local Result = require("../kernel/result")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

type Policies = {
	noticePolicy: ("window" | "streak")?,
	retainBudgets: boolean?,
	spawn: ((() -> ()) -> ())?,
	decode: ((...unknown) -> Result.Result<Payload.Arguments>)?,
	unbounded: boolean?,
	externalPayload: boolean?,
}
local function fixture(capacity: number?, supplied: Policies?)
	local policies: Policies = supplied or {}
	local state = { now = 0, connected = 0, disconnected = 0, notices = 0, hooks = 0, calls = 0, failConnect = false }
	local callbacks: { [string]: (string, ...unknown) -> () } = {}
	local service = Admission.new({
		clock = function(): number
			return state.now
		end,
		keyFor = function(player: string): string
			return player
		end,
		budget = function(_name: string): { capacity: number, refillPerSec: number }
			return { capacity = capacity or 3, refillPerSec = 1 }
		end,
		payload = if policies.externalPayload
			then nil
			else { bounds = { maxArguments = 2, maxEntries = 4, maxDepth = 2, maxString = 8, maxKey = 8 } },
		maxChannels = if policies.unbounded then nil else 2,
		maxHandlers = if policies.unbounded then nil else 4,
		maxKeys = if policies.unbounded then nil else 2,
		maxText = if policies.unbounded then nil else 16,
		refusalWindow = if policies.unbounded then nil else 2,
		noticePolicy = policies.noticePolicy,
		retainBudgets = policies.retainBudgets,
		spawn = policies.spawn,
		decode = policies.decode,
		connect = function(event: string, callback: (string, ...unknown) -> ()): () -> ()
			if state.failConnect then
				error("connect failed")
			end
			state.connected += 1
			callbacks[event] = callback
			return function()
				state.disconnected += 1
				callbacks[event] = nil
			end
		end,
		own = function(_release: () -> ()) end,
		notify = function(_name: string, _player: string, _reason: string)
			state.notices += 1
		end,
	})
	return {
		service = service,
		state = state,
		callbacks = callbacks,
		handler = function(_player: string, args: Payload.Arguments)
			state.calls += 1
			assert(args.n <= 2)
		end,
		refused = function(_player: string, _reason: string)
			state.hooks += 1
		end,
	}
end

local function recorder(): ({ string }, (Admission.Refusal<string>) -> ())
	local reasons: { string } = {}
	return reasons, function(record: Admission.Refusal<string>)
		table.insert(reasons, record.reason)
	end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function refuses(setup: () -> ())
		expect(pcall(setup)):toBe(false)
	end
	describe("remote admission coordinator", function()
		it("isolates structured hook and injected decoder failures and releases invocation exclusion", function()
			local f = fixture(10, {
				decode = function(...: unknown): Result.Result<Payload.Arguments>
					local args = table.pack(...)
					if args[1] == "refuse" then
						return Result.fail("custom_refusal")
					elseif args[1] == "throw" then
						error("decoder failed")
					end
					return Result.ok(args)
				end,
			})
			f.service.register("channel", f.handler, {
				refused = f.refused,
				refusedRecord = function(_record: Admission.Refusal<string>)
					error("record hook failed")
				end,
				refusedArgs = function(_player: string, ...: unknown)
					error("argument hook failed")
				end,
			})
			expect(f.service.receive("channel", "a", "refuse").reason):toBe("payload_invalid")
			Spec.is(f.service.receive("channel", "a", "throw").reason, "dispatch_failed", f.state.hooks, 2)
			expect(f.service.receive("channel", "a", "ok").accepted):toBe(1)
		end)
		it("admits standalone lanes without consuming aggregate tokens or registering handlers", function()
			local f = fixture(1, { noticePolicy = "streak" })
			local lane = f.service.lane("channel", { lane = { capacity = 1, refillPerSec = 0 }, refused = f.refused })
			Spec.is(f.service.served("channel"), 0, lane.admit("a"), true, lane.admit("a"), false)
			expect(f.state.hooks):toBe(1)
			f.service.register("channel", f.handler, nil)
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			f.service.forget("a")
			expect(lane.admit("a")):toBe(true)
			lane.remove()
			lane.remove()
			expect(lane.admit("a")):toBe(false)
			local unlimited = f.service.lane("channel", nil)
			Spec.is(unlimited.admit("a"), true, unlimited.admit("a"), true)
			f.service.dispose()
			expect(unlimited.admit("a")):toBe(false)
		end)
		it("returns aggregate admission even when every handler lane refuses", function()
			local f = fixture(2)
			f.service.register("channel", f.handler, { lane = { capacity = 1, refillPerSec = 0 } })
			Spec.is(f.service.dispatch("channel", "a"), true, f.service.dispatch("channel", "a"), true)
			Spec.is(f.state.calls, 1, f.service.dispatch("channel", "a"), false)
		end)
		it("schedules raw event handlers and refusal arguments while keeping invoke replies synchronous", function()
			local pending: { () -> () } = {}
			local f = fixture(1, {
				spawn = function(run: () -> ())
					table.insert(pending, run)
				end,
			})
			local received: Payload.Arguments? = nil
			local refused: Payload.Arguments? = nil
			f.service.registerRaw("channel", function(_player: string, ...: unknown)
				received = table.pack(...)
			end, {
				refusedArgs = function(_player: string, ...: unknown)
					refused = table.pack(...)
				end,
			})
			f.service.receive("channel", "a", nil, "x")
			f.service.receive("channel", "a", nil, "y")
			Spec.is(received, nil, refused, nil, #pending, 2)
			for _, run in pending do
				run()
			end
			Spec.equal(received, table.pack(nil, "x"), refused, table.pack(nil, "y"))
			local invoke = f.service.serveInvoke("request", Spec.always("reply"), nil)
			Spec.is(invoke.call("a"), "reply", #pending, 2)
		end)
		it("registers invoke lanes, preserves nil response slots and fences removal and duplicate setup", function()
			local f = fixture()
			local invoke = f.service.serveInvoke("request", function(player: string, ...: unknown): ...unknown
				return player, select("#", ...), ...
			end, nil)
			local reply = table.pack(invoke.call("a", nil, "x"))
			expect(reply):toEqual(table.pack("a", 2, nil, "x"))
			expect(f.state.connected):toBe(0)
			refuses(function()
				f.service.serveInvoke("request", Spec.none, nil)
			end)
			expect(f.service.served("request")):toBe(1)
			invoke.remove()
			invoke.remove()
			f.service.serveInvoke("request", Spec.always("replacement"), nil)
			Spec.is(invoke.call("a"), nil, f.service.served("request"), 1)
			f.service.dispose()
			expect(f.service.served("request")):toBe(0)
		end)
		it("reports frozen structured refusals alongside legacy and original argument hooks", function()
			local f = fixture(1)
			local records: { Admission.Refusal<string> } = {}
			local function handler(_player: string, ...: unknown): number
				return select("#", ...)
			end
			local invoke = f.service.serveInvoke("request", handler, {
				refused = f.refused,
				refusedRecord = function(record: Admission.Refusal<string>)
					table.insert(records, record)
				end,
				refusedArgs = function(player: string, ...: unknown): ...unknown
					return "refused", player, select("#", ...), ...
				end,
			})
			expect(invoke.call("a")):toBe(0)
			local reply = table.pack(invoke.call("a", nil, "x"))
			expect(reply):toEqual(table.pack("refused", "a", 2, nil, "x"))
			expect(f.state.hooks):toBe(1)
			local record = records[1]
			Spec.is(record.handler, handler, record.player, "a")
			Spec.is(record.reason, "channel_limited", record.payloadSize, 2)
			expect(table.isfrozen(record)):toBe(true)
		end)
		it("shares invoke aggregate and handler budgets, forgets keys and recovers after handler errors", function()
			local f = fixture(3)
			local calls = 0
			local invoke = f.service.serveInvoke("request", function(_player: string): string
				calls += 1
				if calls == 1 then
					error("failed")
				end
				return "ok"
			end, { lane = { capacity = 1, refillPerSec = 0 }, refused = f.refused })
			Spec.is(invoke.call("a"), nil, invoke.call("a"), nil, calls, 1)
			expect(f.state.hooks):toBe(2)
			f.service.forget("a")
			expect(invoke.call("a")):toBe("ok")
			f.service.dispose()
			expect(invoke.call("a")):toBeNil()
		end)
		it("retains aggregate budgets after removal only when configured", function()
			for _, retain in { false, true } do
				local f = fixture(1, { retainBudgets = retain })
				local remove = f.service.register("channel", f.handler, nil)
				expect(f.service.receive("channel", "a").accepted):toBe(1)
				remove()
				f.service.register("channel", f.handler, nil)
				expect(f.service.receive("channel", "a").accepted):toBe(if retain then 0 else 1)
				f.service.forget("a")
				expect(f.service.receive("channel", "a").accepted):toBe(1)
			end
		end)
		it("deduplicates channel and handler refusal streaks until successful consumption", function()
			local f = fixture(1, { noticePolicy = "streak" })
			f.service.register("channel", f.handler, nil)
			f.service.receive("channel", "a")
			f.service.receive("channel", "a")
			f.state.now = 0.5
			f.service.receive("channel", "a")
			expect(f.state.notices):toBe(1)
			f.state.now = 1
			f.service.receive("channel", "a")
			f.service.receive("channel", "a")
			expect(f.state.notices):toBe(2)
			local lanes = fixture(10, { noticePolicy = "streak" })
			for _ = 1, 2 do
				lanes.service.register("channel", lanes.handler, { lane = { capacity = 1, refillPerSec = 1 } })
			end
			lanes.service.receive("channel", "a")
			lanes.service.receive("channel", "a")
			lanes.service.receive("channel", "a")
			expect(lanes.state.notices):toBe(2)
			lanes.state.now = 1
			lanes.service.receive("channel", "a")
			lanes.service.receive("channel", "a")
			expect(lanes.state.notices):toBe(4)
		end)
		it("accepts an injected decoder and spawn seam with omitted admission ceilings", function()
			local pending: { () -> () } = {}
			local f = fixture(10, {
				unbounded = true,
				externalPayload = true,
				decode = function(...: unknown): Result.Result<Payload.Arguments>
					return Result.ok(table.pack(...))
				end,
				spawn = function(run: () -> ())
					table.insert(pending, run)
				end,
			})
			for index = 1, 5 do
				f.service.register("channel", function(_player: string, args: Payload.Arguments)
					expect(args.n):toBe(3)
					f.state.calls += 1
				end, nil)
				f.service.register("channel" .. index, f.handler, nil)
			end
			expect(
				f.service.receive("channel", string.rep("a", 17), setmetatable({}, {}), nil, "long payload").accepted
			):toBe(5)
			expect(f.state.calls):toBe(0)
			for _, run in pending do
				run()
			end
			expect(f.state.calls):toBe(5)
		end)
		it("cleans refused native setup and permits a corrected registration", function()
			local f = fixture()
			f.state.failConnect = true
			refuses(function()
				f.service.serve("channel", "event", f.handler, nil)
			end)
			expect(f.service.served("channel")):toBe(0)
			f.state.failConnect = false
			f.service.serve("channel", "event", f.handler, nil)
			Spec.is(f.state.connected, 1, f.service.receive("channel", "a").accepted, 1)
		end)
		it("shares one native connection and charges the channel once with stricter handler lanes", function()
			local f = fixture()
			local release = f.service.serve(
				"channel",
				"event",
				f.handler,
				{ lane = { capacity = 1, refillPerSec = 0.5 }, refused = f.refused }
			)
			f.service.serve("channel", "event", f.handler, { refused = f.refused })
			Spec.is(f.state.connected, 1, f.service.receive("channel", "a", 1).accepted, 2)
			expect(f.service.receive("channel", "a", 1).accepted):toBe(1)
			expect(f.service.receive("channel", "a", 1).accepted):toBe(1)
			Spec.is(f.service.receive("channel", "a", 1).reason, "channel_limited", f.state.notices, 2)
			expect(f.state.hooks):toBe(4)
			f.state.now = 2
			expect(f.service.receive("channel", "a", 1).accepted):toBe(2)
			release()
			release()
			Spec.is(f.service.served("channel"), 1, f.state.disconnected, 0)
			f.service.dispose()
			f.service.dispose()
			expect(f.state.disconnected):toBe(1)
		end)
		it("deduplicates notifications across lanes and repeated refusals while invoking each refusal hook", function()
			local f = fixture(10)
			for _ = 1, 2 do
				f.service.serve(
					"channel",
					"event",
					f.handler,
					{ lane = { capacity = 1, refillPerSec = 1 }, refused = f.refused }
				)
			end
			f.callbacks.event("a", "ok")
			expect(f.service.receive("channel", "a").refused):toBe(2)
			Spec.is(f.service.receive("channel", "a").refused, 2, f.state.notices, 1, f.state.hooks, 4)
			f.state.now = 2
			f.service.receive("channel", "a")
			f.service.receive("channel", "a")
			expect(f.state.notices):toBe(2)
		end)
		it("bounds payload decoding and sender state and recovers through per-key forget", function()
			local f = fixture(10)
			f.service.serve("channel", "event", f.handler, { refused = f.refused })
			expect(f.service.receive("channel", "a", { a = { b = {} } }).reason):toBe("payload_invalid")
			Spec.is(f.service.receive("channel", "a", 1, 2, 3).reason, "payload_invalid", f.state.calls, 0)
			expect(f.service.receive("channel", "b", nil, true).accepted):toBe(1)
			expect(f.service.receive("channel", "c").reason):toBe("senders_full")
			f.service.forget("a")
			expect(f.service.receive("channel", "c").accepted):toBe(1)
			f.service.forget("c")
			expect(f.service.receive("channel", "a", { a = 1 }).accepted):toBe(1)
			f.state.now = -1
			expect(f.service.receive("channel", "a").reason):toBe("clock_invalid")
		end)
		it("snapshots dispatch, excludes recursive invocation and survives handler and hook failures", function()
			local f = fixture(10)
			local added = false
			f.service.serve("channel", "event", function(_player: string, _args: Payload.Arguments)
				if not added then
					added = true
					f.service.serve("channel", "event", f.handler, nil)
				end
				expect(f.service.receive("channel", "a").reason):toBe("invocation_busy")
				error("handler failed")
			end, {
				refused = function(_player: string, _reason: string)
					error("hook failed")
				end,
			})
			Spec.is(f.service.receive("channel", "a").accepted, 0, f.state.calls, 0)
			Spec.is(f.service.receive("channel", "a").accepted, 1, f.state.calls, 1)
		end)
		it("fences forgotten dispatch and rejects weaker lanes without leaking a registration", function()
			local f = fixture()
			f.service.serve("channel", "event", function(_player: string, _args: Payload.Arguments)
				f.service.forget("a")
				expect(f.service.receive("channel", "a").reason):toBe("invocation_busy")
			end, nil)
			f.service.serve("channel", "event", f.handler, nil)
			Spec.is(f.service.receive("channel", "a").accepted, 1, f.state.calls, 0)
			refuses(function()
				f.service.serve("channel", "event", f.handler, { lane = { capacity = 4, refillPerSec = 1 } })
			end)
			expect(f.service.served("channel")):toBe(2)
		end)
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
			expect(f.service.receive("channel", "a", 2, "x").accepted):toBe(1)
			expect(f.service.receive("channel", "a", 2).refused):toBe(1)
			expect(f.service.receive("channel", "a", 1).accepted):toBe(1)
			Spec.is(f.service.receive("channel", "a").refused, 1, f.state.calls, 2)
			expect(reasons):toEqual({ "lane_limited", "lane_limited" })
			expect(seen):toEqual({ "a:2:2", "a:1:2", "a:1:1", "a:0:nil" })
			Spec.is(f.service.receive("channel", "a", 1).reason, "channel_limited", #seen, 4)
			expect(f.service.receive("channel", "b", 3, nil).accepted):toBe(1)
			Spec.is(f.service.receive("channel", "b", 1).refused, 1, f.state.calls, 3, seen[5], "b:2:3")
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
				Spec.is(reasons[9], "cost_invalid", weighed, 0, f.state.calls, 9)
				expect(f.state.notices):toBe(1)
				throws, declared = false, 1
				Spec.is(f.service.receive("channel", "a").refused, 1, reasons[10], "lane_limited", weighed, 0)
				expect(f.state.notices):toBe(2)
				f.state.now = 2
				declared = 0
				Spec.is(f.service.receive("channel", "a").refused, 1, reasons[11], "cost_invalid")
				expect(f.state.notices):toBe(3)
				for _, charged in { { cost = 4, thrown = false }, { cost = 1, thrown = true } } do
					local sender = "b" .. tostring(charged.cost)
					declared, throws = charged.cost, charged.thrown
					expect(f.service.receive("channel", sender).refused):toBe(1)
					declared, throws = 2, false
					expect(f.service.receive("channel", sender).accepted):toBe(2)
					declared = 1
					expect(f.service.receive("channel", sender).refused):toBe(1)
					f.service.forget(sender)
				end
				expect(weighed):toBe(2)
				expect(table.move(reasons, 12, 15, 1, {})):toEqual({
					"cost_invalid",
					"lane_limited",
					"cost_invalid",
					"lane_limited",
				})
			end
		)
		it("spends a fixed lane cost and refuses one outside one to the lane capacity at registration", function()
			local f = fixture(10)
			f.service.register("channel", f.handler, { lane = { capacity = 3, refillPerSec = 0 }, cost = 2 })
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			expect(f.service.receive("channel", "a").refused):toBe(1)
			Spec.is(f.service.receive("channel", "b").accepted, 1, f.state.calls, 2)
			for _, invalid in { 0, 0.5, -1, 3.5, 4, math.huge, -math.huge, math.nan } do
				refuses(function()
					f.service.register(
						"channel",
						f.handler,
						{ lane = { capacity = 3, refillPerSec = 0 }, cost = invalid }
					)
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
			expect(f.service.receive("channel", "c").accepted):toBe(4)
			expect(f.service.receive("channel", "c").accepted):toBe(2)
			expect(f.service.receive("channel", "c").accepted):toBe(1)
			expect(f.service.receive("channel", "c").accepted):toBe(0)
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
			expect(f.service.receive("channel", "a", "heavy").accepted):toBe(1)
			expect(f.service.receive("channel", "a", "light").refused):toBe(1)
			expect(seen):toEqual({ "3:decoded", "1:decoded" })
		end)
		it("deduplicates weighted lane refusals inside the refusal window", function()
			local f = fixture(10)
			f.service.register("channel", f.handler, {
				lane = { capacity = 3, refillPerSec = 1 },
				cost = Spec.always(2),
				refused = f.refused,
			})
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			expect(f.service.receive("channel", "a").refused):toBe(1)
			Spec.is(f.service.receive("channel", "a").refused, 1, f.state.notices, 1)
			f.state.now = 1
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			Spec.is(f.service.receive("channel", "a").refused, 1, f.state.notices, 1)
			f.state.now = 2
			Spec.is(f.service.receive("channel", "a").refused, 1, f.state.notices, 2, f.state.hooks, 4)
			expect(f.state.calls):toBe(2)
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
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			f.service.receive("channel", "a")
			f.service.receive("channel", "a")
			expect(f.state.notices):toBe(1)
			declared = 0
			f.service.receive("channel", "a")
			f.service.receive("channel", "a")
			expect(f.state.notices):toBe(2)
			f.state.now = 1
			declared = 2
			Spec.is(f.service.receive("channel", "a").accepted, 0, f.state.notices, 2)
			f.state.now = 2
			expect(f.service.receive("channel", "a").accepted):toBe(1)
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
				f.service.register("channel", f.handler, {
					cost = Spec.always(1),
				})
			end)
			expect(f.service.served("channel")):toBe(0)
			f.service.register("channel", f.handler, nil)
			expect(f.service.receive("channel", "a").accepted):toBe(1)
		end)
	end)
end
