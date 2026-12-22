--!strict

local Bdd = require("@verify/src/bdd")
local Engine = require("../../tools/fixtures/engine")
local Roblox = require("@verify/src/roblox")
local Sessions = require("./profile-sessions")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profile sessions", function()
		local function fixture(parallel: boolean?, partition: ((string) -> string)?)
			local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
			local clock = Engine.clock(environment)
			local owner = Engine.owner(environment, environment.root)
			local writes: { { release: boolean, generation: number, profile: number } } = {}
			local state: {
				fail: boolean,
				releases: number,
				value: number,
				warnings: number,
				expiresAt: number?,
				beforeReply: ((number) -> ())?,
			} =
				{ fail = false, releases = 0, value = 1, warnings = 0 }
			local sessions = Sessions.new(owner, {
				clock = clock.clock,
				schedule = clock.schedule,
				spawn = if parallel
					then function(callback: () -> ()): () -> ()
						local pending = environment.scheduler.spawn(callback)
						return function()
							environment.scheduler.cancel(pending)
						end
					end
					else nil,
				wait = if parallel
					then function()
						environment.scheduler.wait(0.5)
					end
					else nil,
				report = function(_kind: string, _key: string, _reason: string?)
					state.warnings += 1
				end,
				renewalDelay = 5,
				retryDelay = 1,
				drainBudget = 3,
				jitter = function(): number
					return 0
				end,
				jitterFraction = 0.1,
				keyFor = function(context: string): string
					return if partition ~= nil then partition(context) else context
				end,
				same = function(a: string, b: string): boolean
					return a == b
				end,
				write = function(
					profile: number,
					_context: string,
					expiry: number,
					current: () -> boolean,
					release: boolean,
					generation: number
				): Sessions.Outcome
					assert(current())
					assert(clock.clock() < expiry)
					table.insert(writes, { release = release, generation = generation, profile = profile })
					local result: Sessions.Outcome = if state.fail
						then { ok = false, reason = "offline" }
						else { ok = true, expiresAt = state.expiresAt or clock.clock() + 10 }
					if state.beforeReply ~= nil then
						state.beforeReply(generation)
					end
					return result
				end,
			})
			sessions.admit("profile", 10, function(): number?
				return state.value
			end, function()
				state.releases += 1
			end)
			return {
				clock = clock,
				owner = owner,
				sessions = sessions,
				writes = writes,
				state = state,
				environment = environment,
			}
		end
		it("renews from the current profile and retries failures without releasing ownership", function()
			local f = fixture()
			f.clock.advance(5)
			expect(#f.writes):toBe(1)
			f.state.value = 2
			f.state.fail = true
			expect(f.sessions.save("profile").ok):toBe(false)
			expect(f.sessions.isAdmitted("profile")):toBe(true)
			f.state.fail = false
			f.clock.advance(1)
			expect(#f.writes):toBe(3)
			expect(f.writes[3].profile):toBe(2)
			expect(f.state.releases):toBe(0)
			f.sessions.dispose()
			f.clock.advance(100)
			expect(#f.writes):toBe(3)
		end)
		it("retires local renewal work when another context replaces the admitted key", function()
			local f = fixture(false, function()
				return "profile"
			end)
			local baseline = #f.environment.root:GetDescendants()
			for index = 1, 50 do
				f.sessions.admit("replacement:" .. tostring(index), 10, function()
					return index
				end, function()
					f.state.releases += 100
				end)
			end
			expect(f.sessions.isAdmitted("profile")):toBe(false)
			expect(f.sessions.unload("profile").reason):toBe("not_admitted")
			expect(f.sessions.isAdmitted("replacement:50")):toBe(true)
			expect(f.environment.scheduler.pending()):toBe(1)
			expect(#f.environment.root:GetDescendants()):toBe(baseline)
			expect(#f.writes):toBe(0)
			expect(f.state.releases):toBe(0)
			expect(f.sessions.unload("replacement:50").ok):toBe(true)
			expect(#f.writes):toBe(1)
			expect(f.writes[1].profile):toBe(50)
			expect(f.state.releases):toBe(100)
			expect(f.environment.scheduler.pending()):toBe(0)
			expect(f.environment.scheduler.failures):toEqual({})
			f.sessions.dispose()
			f.owner.dispose()
			expect(#f.environment.root:GetDescendants()):toBe(0)
		end)
		it("does not resurrect admission when a late callback follows disposal", function()
			local f = fixture()
			f.sessions.dispose()
			local baseline = #f.environment.root:GetDescendants()
			f.sessions.admit("late", 10, function()
				return 2
			end, function()
				f.state.releases += 100
			end)
			expect(f.sessions.isAdmitted("late")):toBe(false)
			expect(f.sessions.requestSave("late")):toBe(false)
			expect(f.sessions.save("late").reason):toBe("not_admitted")
			expect(f.sessions.unload("late").reason):toBe("not_admitted")
			expect(f.sessions.drain()):toEqual({})
			expect(#f.environment.root:GetDescendants()):toBe(baseline)
			expect(f.environment.scheduler.pending()):toBe(0)
			expect(f.state.releases):toBe(0)
			f.clock.advance(100)
			expect(#f.writes):toBe(0)
			expect(f.environment.scheduler.failures):toEqual({})
			f.sessions.dispose()
			f.owner.dispose()
		end)
		it("failed close retains the lease until a committed retry and close replay is idempotent", function()
			local f = fixture()
			f.state.fail = true
			expect(f.sessions.unload("profile").ok):toBe(false)
			expect(f.state.releases):toBe(0)
			expect(f.sessions.requestSave("profile")):toBe(false)
			f.state.fail = false
			f.clock.advance(1)
			expect(f.state.releases):toBe(1)
			expect(f.sessions.isAdmitted("profile")):toBe(false)
			expect(f.sessions.unload("profile").ok):toBe(true)
			expect(f.writes[2].release):toBe(true)
			expect(f.sessions.ownedTaskCount("profile")):toBe(0)
		end)
		it("expiry fails closed without further store writes and disposal cancels queued retries", function()
			local f = fixture()
			f.state.fail = true
			f.clock.advance(10)
			local count = #f.writes
			expect(f.sessions.save("profile").reason):toBe("lock_lost")
			expect(#f.writes):toBe(count)
			expect(f.state.releases):toBe(0)
			f.owner.dispose()
			f.clock.advance(100)
			expect(#f.writes):toBe(count)
		end)
		it("does not let stale committed replies shorten or revive a newer lease", function()
			for _, expiry in { { older = 20, newer = 2 }, { older = 2, newer = 20 } } do
				local newer = expiry.newer
				local f = fixture()
				local held: thread? = nil
				local stale: Sessions.Outcome? = nil
				f.state.expiresAt = expiry.older
				f.state.beforeReply = function(generation)
					if generation == 1 then
						f.environment.scheduler.block(function(pending)
							held = pending
						end)
					end
				end
				f.environment.scheduler.spawn(function()
					stale = f.sessions.save("profile")
				end)
				expect(#f.writes):toBe(1)
				f.state.expiresAt = newer
				expect(f.sessions.save("profile").ok):toBe(true)
				f.environment.scheduler.resume(assert(held))
				f.clock.advance(0)
				expect(assert(stale).reason):toBe("operation_cancelled")
				f.clock.advance(3)
				local result = f.sessions.save("profile")
				expect(result.ok):toBe(newer > 3)
				if newer < 3 then
					expect(result.reason):toBe("lock_lost")
				end
				expect(#f.writes):toBe(if newer > 3 then 3 else 2)
				expect(f.state.releases):toBe(0)
				expect(f.environment.scheduler.failures):toEqual({})
				f.sessions.dispose()
			end
		end)
		it("drains the captured sessions when closing one also closes its partner", function()
			for _, parallel in { false, true } do
				local f = fixture(parallel)
				f.sessions.admit("other", 10, function()
					return 2
				end, function()
					f.state.releases += 1
				end)
				local first = true
				f.state.beforeReply = function()
					if first then
						first = false
						local context = if f.writes[1].profile == 1 then "other" else "profile"
						expect(f.sessions.unload(context).ok):toBe(true)
					end
				end
				local outcomes = f.sessions.drain()
				expect(outcomes.profile.ok):toBe(true)
				expect(outcomes.other.ok):toBe(true)
				expect(#f.writes):toBe(2)
				expect(f.state.releases):toBe(2)
				expect(f.environment.scheduler.failures):toEqual({})
				f.sessions.dispose()
			end
		end)
		it("does not close a replacement session admitted while its captured predecessor drains", function()
			for _, parallel in { false, true } do
				local f = fixture(parallel, function(context)
					return string.match(context, "^[^:]+") or context
				end)
				f.sessions.admit("other", 10, function()
					return 2
				end, function()
					f.state.releases += 1
				end)
				local replacement = ""
				f.state.beforeReply = function()
					if replacement == "" then
						local context = if f.writes[1].profile == 1 then "other" else "profile"
						replacement = context .. ":next"
						expect(f.sessions.unload(context).ok):toBe(true)
						f.sessions.admit(replacement, 10, function()
							return 3
						end, function()
							f.state.releases += 100
						end)
					end
				end
				local outcomes = f.sessions.drain()
				local key = string.match(replacement, "^[^:]+") or replacement
				expect(outcomes[key].reason):toBe("not_admitted")
				expect(f.sessions.isAdmitted(replacement)):toBe(true)
				expect(#f.writes):toBe(2)
				expect(f.state.releases):toBe(2)
				expect(f.environment.scheduler.failures):toEqual({})
				f.sessions.dispose()
			end
		end)
		it("keeps a returned held drain receipt unchanged after a late committed reply", function()
			local f = fixture(true)
			local held: thread? = nil
			local outcomes: { [string]: Sessions.Outcome }? = nil
			f.state.beforeReply = function()
				f.environment.scheduler.block(function(pending)
					held = pending
				end)
			end
			f.environment.scheduler.spawn(function()
				outcomes = f.sessions.drain()
			end)
			f.clock.advance(3)
			local observed = assert(outcomes)
			expect(observed.profile.reason):toBe("drain_held")
			expect(f.state.releases):toBe(0)
			f.environment.scheduler.resume(assert(held))
			f.clock.advance(0)
			expect(observed.profile.ok):toBe(false)
			expect(observed.profile.reason):toBe("drain_held")
			expect(f.sessions.unload("profile").ok):toBe(true)
			expect(f.state.releases):toBe(1)
			expect(f.environment.scheduler.failures):toEqual({})
			f.sessions.dispose()
		end)
		it("waits for a configured close retry within the asynchronous drain budget", function()
			local f = fixture(true)
			local outcomes: { [string]: Sessions.Outcome }? = nil
			f.state.fail = true
			f.environment.scheduler.spawn(function()
				outcomes = f.sessions.drain()
			end)
			f.clock.advance(0.5)
			expect(outcomes):toBe(nil)
			expect(#f.writes):toBe(1)
			f.state.fail = false
			f.state.value = 2
			f.clock.advance(1)
			expect(assert(outcomes).profile.ok):toBe(true)
			expect(#f.writes):toBe(2)
			expect(f.writes[2].profile):toBe(2)
			expect(f.writes[2].release):toBe(true)
			expect(f.state.releases):toBe(1)
			expect(f.environment.scheduler.failures):toEqual({})
			f.sessions.dispose()
		end)
		it("bounds failed close retries and retains the returned refusal after recovery", function()
			local f = fixture(true)
			local outcomes: { [string]: Sessions.Outcome }? = nil
			f.state.fail = true
			f.environment.scheduler.spawn(function()
				outcomes = f.sessions.drain()
			end)
			for _ = 1, 5 do
				f.clock.advance(0.5)
			end
			expect(outcomes):toBe(nil)
			expect(#f.writes):toBe(3)
			f.clock.advance(0.5)
			local observed = assert(outcomes)
			expect(observed.profile.ok):toBe(false)
			expect(observed.profile.reason):toBe("offline")
			expect(f.state.releases):toBe(0)
			expect(f.sessions.isAdmitted("profile")):toBe(true)
			local count = #f.writes
			f.clock.advance(1)
			expect(#f.writes):toBe(count)
			f.state.fail = false
			expect(f.sessions.unload("profile").ok):toBe(true)
			expect(observed.profile.ok):toBe(false)
			expect(observed.profile.reason):toBe("offline")
			expect(f.environment.scheduler.failures):toEqual({})
			f.sessions.dispose()
		end)
		it("does not wait for or close a replacement admitted during a close retry", function()
			local f = fixture(true, function()
				return "profile"
			end)
			local outcomes: { [string]: Sessions.Outcome }? = nil
			f.state.fail = true
			f.environment.scheduler.spawn(function()
				outcomes = f.sessions.drain()
			end)
			f.clock.advance(0.5)
			expect(outcomes):toBe(nil)
			f.sessions.admit("replacement", 10, function()
				return 3
			end, function()
				f.state.releases += 100
			end)
			f.clock.advance(0.5)
			expect(assert(outcomes).profile.ok):toBe(false)
			expect(f.sessions.isAdmitted("replacement")):toBe(true)
			expect(#f.writes):toBe(1)
			expect(f.state.releases):toBe(0)
			expect(f.environment.scheduler.failures):toEqual({})
			f.sessions.dispose()
		end)
		it("contains thrown writes and retries the current profile without releasing admission", function()
			for _, scheduled in { false, true } do
				local f = fixture()
				f.state.beforeReply = function(_generation: number): ()
					error("reply_unavailable", 0)
				end
				if scheduled then
					f.clock.advance(5)
				else
					local outcome = f.sessions.save("profile")
					expect(outcome.ok):toBe(false)
					expect(outcome.reason):toBe("save_failed")
				end
				expect(f.state.warnings):toBe(1)
				expect(f.state.releases):toBe(0)
				expect(f.sessions.isAdmitted("profile")):toBe(true)
				f.state.beforeReply = nil
				f.state.value = 2
				f.clock.advance(1)
				expect(#f.writes):toBe(2)
				expect(f.writes[2].profile):toBe(2)
				expect(f.environment.scheduler.failures):toEqual({})
				f.sessions.dispose()
			end
		end)
		it("coalesced request saves and synchronous drain release only admitted contexts", function()
			local f = fixture()
			expect(f.sessions.save("other").reason):toBe("not_admitted")
			expect(f.sessions.requestSave("profile")):toBe(true)
			f.clock.advance(0)
			expect(#f.writes):toBe(1)
			expect(f.sessions.drain().profile.ok):toBe(true)
			expect(f.state.releases):toBe(1)
		end)

		it("drops an entry whose write reports the lock lost and tells the host once", function()
			local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
			local clock = Engine.clock(environment)
			local writes, released = 0, 0
			local lost: { string } = {}
			local gone = false
			local sessions = Sessions.new(Engine.owner(environment, environment.root), {
				clock = clock.clock,
				schedule = clock.schedule,
				report = function(_kind: string, _key: string, _reason: string?) end,
				renewalDelay = 5,
				retryDelay = 1,
				drainBudget = 3,
				jitter = function(): number
					return 0
				end,
				jitterFraction = 0,
				keyFor = function(context: string): string
					return context
				end,
				same = function(a: string, b: string): boolean
					return a == b
				end,
				write = function(
					_profile: number,
					_context: string,
					_expiry: number,
					_current: () -> boolean,
					_release: boolean,
					_generation: number
				): Sessions.Outcome
					writes += 1
					if gone then
						return { ok = false, reason = "lock_lost", lost = true }
					end
					return { ok = true, expiresAt = clock.clock() + 10 }
				end,
				lost = function(context: string, reason: string?)
					table.insert(lost, context .. ":" .. (reason or ""))
				end,
			})
			sessions.admit("profile", 10, function(): number?
				return 1
			end, function()
				released += 1
			end)
			clock.advance(5)
			expect(writes):toBe(1)
			gone = true
			clock.advance(5)
			expect(writes):toBe(2)
			expect(lost):toEqual({ "profile:lock_lost" })
			expect(sessions.isAdmitted("profile")):toBe(false)
			expect(released):toBe(0)
			clock.advance(100)
			expect(writes):toBe(2)
			expect(sessions.save("profile").reason):toBe("not_admitted")
			expect(sessions.unload("profile").reason):toBe("not_admitted")
			expect(environment.scheduler.failures):toEqual({})
			sessions.dispose()
		end)

		it("defers a scheduled write while another is in flight and honours a request made meanwhile", function()
			local f = fixture(true)
			local held: thread? = nil
			f.state.beforeReply = function(generation: number)
				if generation == 1 then
					f.environment.scheduler.block(function(pending: thread)
						held = pending
					end)
				end
			end
			local outcome: Sessions.Outcome? = nil
			f.clock.advance(4)
			f.environment.scheduler.spawn(function()
				outcome = f.sessions.save("profile")
			end)
			expect(#f.writes):toBe(1)
			f.clock.advance(2)
			expect(#f.writes):toBe(1)
			expect(f.sessions.requestSave("profile")):toBe(true)
			f.clock.advance(0)
			expect(#f.writes):toBe(1)
			f.environment.scheduler.resume(assert(held))
			f.clock.advance(0)
			expect(assert(outcome).ok):toBe(true)
			expect(#f.writes):toBe(1)
			f.clock.advance(0)
			expect(#f.writes):toBe(2)
			expect(f.writes[2].generation):toBe(2)
			f.clock.advance(4.5)
			expect(#f.writes):toBe(2)
			f.clock.advance(1)
			expect(#f.writes):toBe(3)
			expect(f.state.warnings):toBe(0)
			expect(f.environment.scheduler.failures):toEqual({})
			f.sessions.dispose()
		end)

		it("stops waiting for a slow write one retry delay after a renewal came due", function()
			local f = fixture(true)
			local held: thread? = nil
			f.state.beforeReply = function(generation: number)
				if generation == 1 then
					f.environment.scheduler.block(function(pending: thread)
						held = pending
					end)
				end
			end
			local outcome: Sessions.Outcome? = nil
			f.clock.advance(4)
			f.environment.scheduler.spawn(function()
				outcome = f.sessions.save("profile")
			end)
			f.clock.advance(1)
			expect(#f.writes):toBe(1)
			f.clock.advance(0.9)
			expect(#f.writes):toBe(1)
			f.clock.advance(0.1)
			expect(#f.writes):toBe(2)
			expect(f.writes[2].generation):toBe(2)
			f.environment.scheduler.resume(assert(held))
			f.clock.advance(0)
			expect(assert(outcome).reason):toBe("operation_cancelled")
			f.clock.advance(5)
			expect(#f.writes):toBe(3)
			expect(f.environment.scheduler.failures):toEqual({})
			f.sessions.dispose()
		end)

		it("lets the store decide after local expiry only when asked to", function()
			for _, ask in { false, true } do
				local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
				local clock = Engine.clock(environment)
				local writes = 0
				local sessions = Sessions.new(Engine.owner(environment, environment.root), {
					clock = clock.clock,
					schedule = clock.schedule,
					report = function(_kind: string, _key: string, _reason: string?) end,
					renewalDelay = 50,
					retryDelay = 50,
					drainBudget = 3,
					jitter = function(): number
						return 0
					end,
					jitterFraction = 0,
					keyFor = function(context: string): string
						return context
					end,
					same = function(a: string, b: string): boolean
						return a == b
					end,
					write = function(
						_profile: number,
						_context: string,
						_expiry: number,
						_current: () -> boolean,
						_release: boolean,
						_generation: number
					): Sessions.Outcome
						writes += 1
						return { ok = true, expiresAt = clock.clock() + 10 }
					end,
					writeAfterExpiry = ask,
				})
				sessions.admit("profile", 10, function(): number?
					return 1
				end, function() end)
				clock.advance(20)
				local saved = sessions.save("profile")
				expect(saved.ok):toBe(ask)
				expect(writes):toBe(if ask then 1 else 0)
				if not ask then
					expect(saved.reason):toBe("lock_lost")
				end
				sessions.dispose()
			end
		end)

		it(
			"supplies a scope that runs each cleanup once, on request or at disposal, and disposes its children",
			function()
				local scope = Sessions.scope()
				local calls: { string } = {}
				local function cancel(name: string): () -> ()
					return function()
						table.insert(calls, name)
					end
				end
				local detach = scope.own(cancel("first"))
				scope.own(cancel("second"))
				expect(scope.size()):toBe(2)
				detach()
				detach()
				expect(calls):toEqual({ "first" })
				expect(scope.size()):toBe(1)
				local child = scope.createChild()
				child.own(cancel("child"))
				expect(scope.size()):toBe(2)
				expect(child.size()):toBe(1)
				local gone = scope.createChild()
				gone.own(cancel("gone"))
				gone.dispose()
				gone.dispose()
				expect(scope.size()):toBe(2)
				expect(calls):toEqual({ "first", "gone" })
				scope.dispose()
				scope.dispose()
				table.sort(calls)
				expect(calls):toEqual({ "child", "first", "gone", "second" })
				expect(scope.size()):toBe(0)
				expect(child.size()):toBe(0)
				scope.own(cancel("late"))
				child.own(cancel("late child"))
				table.sort(calls)
				expect(calls):toEqual({ "child", "first", "gone", "late", "late child", "second" })
				expect(table.isfrozen(scope) and table.isfrozen(child)):toBe(true)
			end
		)

		it("returns a frozen set of operations", function()
			local f = fixture()
			expect(table.isfrozen(f.sessions)):toBe(true)
			f.sessions.dispose()
		end)
	end)
end
