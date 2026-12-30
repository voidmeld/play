--!strict

local Admission = require("./remote-admission")
local Bdd = require("@verify/src/bdd")
local Fixture = require("./internal/specs/remote-fixture")
local Payload = require("../core/net/payload")
local Result = require("../kernel/result")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local costCases = require("./internal/specs/remote-lane-costs")

local fixture = Fixture.fixture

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
			expect(f.reason("a", "refuse")):toBe("payload_invalid")
			Spec.is(f.reason("a", "throw"), "dispatch_failed", f.state.hooks, 2, f.accepted("a", "ok"), 1)
		end)
		it("admits standalone lanes without consuming aggregate tokens or registering handlers", function()
			local f = fixture(1, { noticePolicy = "streak" })
			local lane = f.service.lane("channel", { lane = { capacity = 1, refillPerSec = 0 }, refused = f.refused })
			Spec.is(f.service.served("channel"), 0, lane.admit("a"), true, lane.admit("a"), false, f.state.hooks, 1)
			f.service.register("channel", f.handler, nil)
			expect(f.accepted("a")):toBe(1)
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
			Spec.is(record.reason, "channel_limited", record.payloadSize, 2, table.isfrozen(record), true)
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
			Spec.is(invoke.call("a"), nil, invoke.call("a"), nil, calls, 1, f.state.hooks, 2)
			f.service.forget("a")
			expect(invoke.call("a")):toBe("ok")
			f.service.dispose()
			expect(invoke.call("a")):toBeNil()
		end)
		it("retains aggregate budgets after removal only when configured", function()
			for _, retain in { false, true } do
				local f = fixture(1, { retainBudgets = retain })
				local remove = f.service.register("channel", f.handler, nil)
				expect(f.accepted("a")):toBe(1)
				remove()
				f.service.register("channel", f.handler, nil)
				expect(f.accepted("a")):toBe(if retain then 0 else 1)
				f.service.forget("a")
				expect(f.accepted("a")):toBe(1)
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
			expect(f.accepted(string.rep("a", 17), setmetatable({}, {}), nil, "long payload")):toBe(5)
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
			Spec.is(f.state.connected, 1, f.accepted("a"), 1)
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
			Spec.is(f.state.connected, 1, f.accepted("a", 1), 2, f.accepted("a", 1), 1, f.accepted("a", 1), 1)
			Spec.is(f.reason("a", 1), "channel_limited", f.state.notices, 2, f.state.hooks, 4)
			f.state.now = 2
			expect(f.accepted("a", 1)):toBe(2)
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
			Spec.is(f.denied("a"), 2, f.denied("a"), 2, f.state.notices, 1, f.state.hooks, 4)
			f.state.now = 2
			f.service.receive("channel", "a")
			f.service.receive("channel", "a")
			expect(f.state.notices):toBe(2)
		end)
		it("bounds payload decoding and sender state and recovers through per-key forget", function()
			local f = fixture(10)
			f.service.serve("channel", "event", f.handler, { refused = f.refused })
			expect(f.reason("a", { a = { b = {} } })):toBe("payload_invalid")
			Spec.is(f.reason("a", 1, 2, 3), "payload_invalid", f.state.calls, 0, f.accepted("b", nil, true), 1)
			expect(f.reason("c")):toBe("senders_full")
			f.service.forget("a")
			expect(f.accepted("c")):toBe(1)
			f.service.forget("c")
			expect(f.accepted("a", { a = 1 })):toBe(1)
			f.state.now = -1
			expect(f.reason("a")):toBe("clock_invalid")
		end)
		it("snapshots dispatch, excludes recursive invocation and survives handler and hook failures", function()
			local f = fixture(10)
			local added = false
			f.service.serve("channel", "event", function(_player: string, _args: Payload.Arguments)
				if not added then
					added = true
					f.service.serve("channel", "event", f.handler, nil)
				end
				expect(f.reason("a")):toBe("invocation_busy")
				error("handler failed")
			end, {
				refused = function(_player: string, _reason: string)
					error("hook failed")
				end,
			})
			Spec.is(f.accepted("a"), 0, f.state.calls, 0, f.accepted("a"), 1, f.state.calls, 1)
		end)
		it("fences forgotten dispatch and rejects weaker lanes without leaking a registration", function()
			local f = fixture()
			f.service.serve("channel", "event", function(_player: string, _args: Payload.Arguments)
				f.service.forget("a")
				expect(f.reason("a")):toBe("invocation_busy")
			end, nil)
			f.service.serve("channel", "event", f.handler, nil)
			Spec.is(f.accepted("a"), 1, f.state.calls, 0)
			refuses(function()
				f.service.serve("channel", "event", f.handler, { lane = { capacity = 4, refillPerSec = 1 } })
			end)
			expect(f.service.served("channel")):toBe(2)
		end)
		costCases(test)
	end)
end
