--!strict

local Admission = require("./remote-admission")
local Bdd = require("@verify/src/bdd")
local Messages = require("../core/net/messages")
local Payload = require("../core/net/payload")
local Result = require("../kernel/result")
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
	local owned: { () -> () } = {}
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
		own = function(release: () -> ())
			table.insert(owned, release)
		end,
		notify = function(_name: string, _player: string, _reason: string)
			state.notices += 1
		end,
	})
	local function handler(_player: string, args: Payload.Arguments)
		state.calls += 1
		assert(args.n <= 2)
	end
	local function refused(_player: string, _reason: string)
		state.hooks += 1
	end
	return {
		service = service,
		state = state,
		callbacks = callbacks,
		owned = owned,
		handler = handler,
		refused = refused,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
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
			expect(f.service.receive("channel", "a", "throw").reason):toBe("dispatch_failed")
			expect(f.state.hooks):toBe(2)
			expect(f.service.receive("channel", "a", "ok").accepted):toBe(1)
		end)
		it("admits standalone lanes without consuming aggregate tokens or registering handlers", function()
			local f = fixture(1, { noticePolicy = "streak" })
			local lane = f.service.lane("channel", { lane = { capacity = 1, refillPerSec = 0 }, refused = f.refused })
			expect(f.service.served("channel")):toBe(0)
			expect(lane.admit("a")):toBe(true)
			expect(lane.admit("a")):toBe(false)
			expect(f.state.hooks):toBe(1)
			f.service.register("channel", f.handler, nil)
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			f.service.forget("a")
			expect(lane.admit("a")):toBe(true)
			lane.remove()
			lane.remove()
			expect(lane.admit("a")):toBe(false)
			local unlimited = f.service.lane("channel", nil)
			expect(unlimited.admit("a")):toBe(true)
			expect(unlimited.admit("a")):toBe(true)
			f.service.dispose()
			expect(unlimited.admit("a")):toBe(false)
		end)
		it("returns aggregate admission even when every handler lane refuses", function()
			local f = fixture(2)
			f.service.register("channel", f.handler, { lane = { capacity = 1, refillPerSec = 0 } })
			expect(f.service.dispatch("channel", "a")):toBe(true)
			expect(f.service.dispatch("channel", "a")):toBe(true)
			expect(f.state.calls):toBe(1)
			expect(f.service.dispatch("channel", "a")):toBe(false)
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
			expect(received):toBeNil()
			expect(refused):toBeNil()
			expect(#pending):toBe(2)
			for _, run in pending do
				run()
			end
			assert(received ~= nil and refused ~= nil)
			expect(received.n):toBe(2)
			expect(received[2]):toBe("x")
			expect(refused[2]):toBe("y")
			local invoke = f.service.serveInvoke("request", function(_player: string): string
				return "reply"
			end, nil)
			expect(invoke.call("a")):toBe("reply")
			expect(#pending):toBe(2)
		end)
		it("registers invoke lanes, preserves nil response slots and fences removal and duplicate setup", function()
			local f = fixture()
			local invoke = f.service.serveInvoke("request", function(player: string, ...: unknown): ...unknown
				return player, select("#", ...), ...
			end, nil)
			local reply = table.pack(invoke.call("a", nil, "x"))
			expect(reply.n):toBe(4)
			expect(reply[1]):toBe("a")
			expect(reply[2]):toBe(2)
			expect(reply[3]):toBeNil()
			expect(reply[4]):toBe("x")
			expect(f.state.connected):toBe(0)
			expect(pcall(function()
				f.service.serveInvoke("request", function(_player: string): nil
					return nil
				end, nil)
			end)):toBe(false)
			expect(f.service.served("request")):toBe(1)
			invoke.remove()
			invoke.remove()
			f.service.serveInvoke("request", function(_player: string): string
				return "replacement"
			end, nil)
			expect(invoke.call("a")):toBeNil()
			expect(f.service.served("request")):toBe(1)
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
			expect(reply.n):toBe(5)
			expect(reply[1]):toBe("refused")
			expect(reply[4]):toBeNil()
			expect(reply[5]):toBe("x")
			expect(f.state.hooks):toBe(1)
			expect(records[1].handler):toBe(handler)
			expect(records[1].player):toBe("a")
			expect(records[1].reason):toBe("channel_limited")
			expect(records[1].payloadSize):toBe(2)
			expect(table.isfrozen(records[1])):toBe(true)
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
			expect(invoke.call("a")):toBeNil()
			expect(invoke.call("a")):toBeNil()
			expect(calls):toBe(1)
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
			local ok = pcall(function()
				f.service.serve("channel", "event", f.handler, nil)
			end)
			expect(ok):toBe(false)
			expect(f.service.served("channel")):toBe(0)
			f.state.failConnect = false
			f.service.serve("channel", "event", f.handler, nil)
			expect(f.state.connected):toBe(1)
			expect(f.service.receive("channel", "a").accepted):toBe(1)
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
			expect(f.state.connected):toBe(1)
			expect(f.service.receive("channel", "a", 1).accepted):toBe(2)
			expect(f.service.receive("channel", "a", 1).accepted):toBe(1)
			expect(f.service.receive("channel", "a", 1).accepted):toBe(1)
			expect(f.service.receive("channel", "a", 1).reason):toBe("channel_limited")
			expect(f.state.notices):toBe(2)
			expect(f.state.hooks):toBe(4)
			f.state.now = 2
			expect(f.service.receive("channel", "a", 1).accepted):toBe(2)
			release()
			release()
			expect(f.service.served("channel")):toBe(1)
			expect(f.state.disconnected):toBe(0)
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
			expect(f.service.receive("channel", "a").refused):toBe(2)
			expect(f.state.notices):toBe(1)
			expect(f.state.hooks):toBe(4)
			f.state.now = 2
			f.service.receive("channel", "a")
			f.service.receive("channel", "a")
			expect(f.state.notices):toBe(2)
		end)
		it("bounds payload decoding and sender state and recovers through per-key forget", function()
			local f = fixture(10)
			f.service.serve("channel", "event", f.handler, { refused = f.refused })
			expect(f.service.receive("channel", "a", { a = { b = {} } }).reason):toBe("payload_invalid")
			expect(f.service.receive("channel", "a", 1, 2, 3).reason):toBe("payload_invalid")
			expect(f.state.calls):toBe(0)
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
			expect(f.service.receive("channel", "a").accepted):toBe(0)
			expect(f.state.calls):toBe(0)
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			expect(f.state.calls):toBe(1)
		end)
		it("fences forgotten dispatch and rejects weaker lanes without leaking a registration", function()
			local f = fixture()
			f.service.serve("channel", "event", function(_player: string, _args: Payload.Arguments)
				f.service.forget("a")
				expect(f.service.receive("channel", "a").reason):toBe("invocation_busy")
			end, nil)
			f.service.serve("channel", "event", f.handler, nil)
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			expect(f.state.calls):toBe(0)
			local ok = pcall(function()
				f.service.serve("channel", "event", f.handler, { lane = { capacity = 4, refillPerSec = 1 } })
			end)
			expect(ok):toBe(false)
			expect(f.service.served("channel")):toBe(2)
		end)
		it("spends a declared lane cost per request while the channel still spends one token", function()
			local f = fixture(4)
			local seen: { string } = {}
			local reasons: { string } = {}
			f.service.register("channel", f.handler, {
				lane = { capacity = 3, refillPerSec = 0 },
				cost = function(player: string, ...: unknown): number
					local weight = ...
					table.insert(seen, player .. ":" .. select("#", ...) .. ":" .. tostring(weight))
					return if type(weight) == "number" then weight else 1
				end,
				refusedRecord = function(record: Admission.Refusal<string>)
					table.insert(reasons, record.reason)
				end,
			})
			expect(f.service.receive("channel", "a", 2, "x").accepted):toBe(1)
			expect(f.service.receive("channel", "a", 2).refused):toBe(1)
			expect(f.service.receive("channel", "a", 1).accepted):toBe(1)
			expect(f.service.receive("channel", "a").refused):toBe(1)
			expect(f.state.calls):toBe(2)
			expect(reasons):toEqual({ "lane_limited", "lane_limited" })
			expect(seen):toEqual({ "a:2:2", "a:1:2", "a:1:1", "a:0:nil" })
			expect(f.service.receive("channel", "a", 1).reason):toBe("channel_limited")
			expect(#seen):toBe(4)
			expect(f.service.receive("channel", "b", 3, nil).accepted):toBe(1)
			expect(f.service.receive("channel", "b", 1).refused):toBe(1)
			expect(f.state.calls):toBe(3)
			expect(seen[5]):toBe("b:2:3")
		end)
		it(
			"charges one lane token for a computed cost outside one to the lane capacity and never runs the handler",
			function()
				local f = fixture(20)
				local declared, throws, weighed = 0, false, 0
				local reasons: { string } = {}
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
					refusedRecord = function(record: Admission.Refusal<string>)
						table.insert(reasons, record.reason)
					end,
				})
				f.service.register("channel", f.handler, nil)
				for index, invalid in { 0, 0.5, -1, 3.5, 4, math.huge, -math.huge, math.nan } do
					declared = invalid
					local outcome = f.service.receive("channel", "a")
					expect(outcome.accepted):toBe(1)
					expect(outcome.refused):toBe(1)
					expect(outcome.reason):toBeNil()
					expect(reasons[index]):toBe("cost_invalid")
				end
				throws = true
				local thrown = f.service.receive("channel", "a")
				expect(thrown.accepted):toBe(1)
				expect(thrown.refused):toBe(1)
				expect(thrown.reason):toBeNil()
				expect(reasons[9]):toBe("cost_invalid")
				expect(weighed):toBe(0)
				expect(f.state.calls):toBe(9)
				expect(f.state.notices):toBe(1)
				throws, declared = false, 1
				expect(f.service.receive("channel", "a").refused):toBe(1)
				expect(reasons[10]):toBe("lane_limited")
				expect(weighed):toBe(0)
				expect(f.state.notices):toBe(2)
				f.state.now = 2
				declared = 0
				expect(f.service.receive("channel", "a").refused):toBe(1)
				expect(reasons[11]):toBe("cost_invalid")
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
			expect(f.service.receive("channel", "b").accepted):toBe(1)
			expect(f.state.calls):toBe(2)
			for _, invalid in { 0, 0.5, -1, 3.5, 4, math.huge, -math.huge, math.nan } do
				expect(pcall(function()
					f.service.register(
						"channel",
						f.handler,
						{ lane = { capacity = 3, refillPerSec = 0 }, cost = invalid }
					)
				end)):toBe(false)
			end
			expect(pcall(function()
				f.service.register("channel", f.handler, { cost = 1 })
			end)):toBe(false)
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
		it("accepts as a lane cost exactly the costs a message registry accepts, up to the lane capacity", function()
			local f = fixture(10, { unbounded = true })
			local function declared(cost: number): (boolean, number?)
				local rows: { Messages.Definition } = {
					{
						name = "step",
						direction = "client_to_server",
						decode = function(value: unknown): (unknown?, string?)
							return value, nil
						end,
						cost = cost,
					},
				}
				local priced: number? = nil
				local built = pcall(function()
					local registry = Messages.registry(rows, {
						bounds = { maxArguments = 1, maxEntries = 1, maxDepth = 1, maxString = 1, maxKey = 1 },
					})
					priced = assert(registry.describe("step")).cost
				end)
				return built, priced
			end
			local function laned(cost: number): boolean
				return (
					pcall(function()
						f.service.register(
							"channel",
							f.handler,
							{ lane = { capacity = 9, refillPerSec = 0 }, cost = cost }
						)
					end)
				)
			end
			for _, cost in { 1, 1.5, 2, 9 } do
				local built, priced = declared(cost)
				expect(built):toBe(true)
				expect(priced):toBe(cost)
				expect(laned(cost)):toBe(true)
			end
			for _, cost in { -1, 0, 0.5, 0.999, math.huge, -math.huge, math.nan } do
				expect((declared(cost))):toBe(false)
				expect(laned(cost)):toBe(false)
			end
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
				cost = function(_player: string): number
					return 2
				end,
				refused = f.refused,
			})
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			expect(f.service.receive("channel", "a").refused):toBe(1)
			expect(f.service.receive("channel", "a").refused):toBe(1)
			expect(f.state.notices):toBe(1)
			f.state.now = 1
			expect(f.service.receive("channel", "a").accepted):toBe(1)
			expect(f.service.receive("channel", "a").refused):toBe(1)
			expect(f.state.notices):toBe(1)
			f.state.now = 2
			expect(f.service.receive("channel", "a").refused):toBe(1)
			expect(f.state.notices):toBe(2)
			expect(f.state.hooks):toBe(4)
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
			expect(f.service.receive("channel", "a").accepted):toBe(0)
			expect(f.state.notices):toBe(2)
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
			local reasons: { string } = {}
			local lane = f.service.lane("channel", {
				lane = { capacity = 2, refillPerSec = 0 },
				cost = function(player: string, ...: unknown): number
					local weight = ...
					assert(player == "a" or player == "b")
					return if type(weight) == "number" then weight else 1
				end,
				refusedRecord = function(record: Admission.Refusal<string>)
					table.insert(reasons, record.reason)
				end,
			})
			expect(lane.admit("a", 2)):toBe(true)
			expect(lane.admit("a", 1)):toBe(false)
			expect(lane.admit("b", 3)):toBe(false)
			expect(lane.admit("b", 2)):toBe(false)
			expect(lane.admit("b", 1)):toBe(true)
			expect(lane.admit("b", 1)):toBe(false)
			expect(reasons):toEqual({ "lane_limited", "cost_invalid", "lane_limited", "lane_limited" })
			expect(f.state.notices):toBe(3)
			local invoke = f.service.serveInvoke("request", function(_player: string): string
				return "reply"
			end, {
				lane = { capacity = 2, refillPerSec = 0 },
				cost = function(_player: string): number
					return 2
				end,
				refusedArgs = function(_player: string): string
					return "refused"
				end,
			})
			expect(invoke.call("a")):toBe("reply")
			expect(invoke.call("a")):toBe("refused")
			expect(pcall(function()
				f.service.register("channel", f.handler, {
					cost = function(_player: string): number
						return 1
					end,
				})
			end)):toBe(false)
			expect(f.service.served("channel")):toBe(0)
			f.service.register("channel", f.handler, nil)
			expect(f.service.receive("channel", "a").accepted):toBe(1)
		end)
		it("excludes a sender only while dispatch runs, so spawned handlers of earlier requests overlap", function()
			local threads: { thread } = {}
			local f = fixture(10, {
				spawn = function(run: () -> ())
					local thread = coroutine.create(run)
					table.insert(threads, thread)
					coroutine.resume(thread)
				end,
			})
			local running, peak = 0, 0
			f.service.register("channel", function(_player: string, _args: Payload.Arguments)
				running += 1
				peak = math.max(peak, running)
				coroutine.yield()
				running -= 1
			end, nil)
			for _ = 1, 3 do
				local outcome = f.service.receive("channel", "a")
				expect(outcome.accepted):toBe(1)
				expect(outcome.reason):toBeNil()
			end
			expect(running):toBe(3)
			expect(peak):toBe(3)
			for _, thread in threads do
				coroutine.resume(thread)
			end
			expect(running):toBe(0)
			local direct = fixture(10)
			local nested: string? = nil
			direct.service.register("channel", function(_player: string, _args: Payload.Arguments)
				nested = direct.service.receive("channel", "a").reason
			end, nil)
			expect(direct.service.receive("channel", "a").accepted):toBe(1)
			expect(nested):toBe("invocation_busy")
		end)
	end)
end
