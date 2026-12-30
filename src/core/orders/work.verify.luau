--!strict

local Bdd = require("@verify/src/bdd")
local Shape = require("../social/shape")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local WorkOrderCore = require("./work")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function singleStepOrder<T>(overrides: T?)
		local order: { [string]: unknown } = {
			id = "order.single",
			rewardId = "reward.single",
			repeatable = true,
			steps = { { id = "step.one", tag = "tag.one", targetCount = 3 } },
		}
		if overrides ~= nil then
			for key, value in assert(Shape.raw(overrides)) do
				assert(type(key) == "string")
				order[key] = value
			end
		end
		return order
	end

	local function twoStepOrder()
		return {
			id = "order.double",
			rewardId = "reward.double",
			repeatable = true,
			steps = {
				{ id = "step.first", tag = "tag.first", targetCount = 2 },
				{ id = "step.second", tag = "tag.second", targetCount = 1 },
			},
		}
	end

	local function oneShotOrder()
		return {
			id = "order.once",
			rewardId = "reward.once",
			repeatable = false,
			steps = { { id = "step.only", tag = "tag.only", targetCount = 1 } },
		}
	end

	local function accept()
		return { kind = "accept" }
	end

	local function progress(tag: string, amount: number)
		return { kind = "progress", stepTag = tag, amount = amount }
	end

	local function complete()
		return { kind = "complete" }
	end

	local function claim(eventId: string)
		return { kind = "claim", eventId = eventId }
	end

	local function step(state: unknown, order: unknown, command: unknown, nowSec: number): WorkOrderCore.Result
		return assert(WorkOrderCore.step(state, order, command, nowSec))
	end

	local function run(state: unknown, order: unknown, commands: { unknown }, startSec: number): WorkOrderCore.Result
		local result = step(state, order, commands[1], startSec)
		for index = 2, #commands do
			result = step(result.state, order, commands[index], startSec + index - 1)
		end
		return result
	end

	local function finish(order: unknown, state: unknown?, startSec: number?): WorkOrderCore.Result
		local commands: { unknown } = { accept(), progress("tag.one", 3), complete() }
		return run(state or WorkOrderCore.emptyState(), order, commands, startSec or 0)
	end

	local function rejects(state: unknown, order: unknown, command: unknown, nowSec: unknown)
		expect((WorkOrderCore.step(state, order, command, nowSec))):toBeNil()
	end

	local function persisted(phase: string, claimed: boolean, claims: { [string]: string })
		return { lastClockSec = 0, phase = phase, stepProgress = {}, claimed = claimed, claims = claims }
	end

	local function reconstruct(state: WorkOrderCore.State)
		local rebuilt: Shape.Raw = {}
		for key, value in assert(Shape.raw(state)) do
			if type(value) == "table" then
				local copy: Shape.Raw = {}
				for innerKey, innerValue in assert(Shape.raw(value)) do
					copy[innerKey] = innerValue
				end
				rebuilt[key] = copy
			else
				rebuilt[key] = value
			end
		end
		return rebuilt
	end

	describe("WorkOrderCore order schema", function()
		it("projects a frozen order and rejects malformed authored rows", function()
			local order = WorkOrderCore.projectOrder(singleStepOrder())
			Spec.is(order ~= nil, true, table.isfrozen(assert(order)), true)
			expect((table.isfrozen((assert(order)).steps))):toBe(true)

			local dupIds = twoStepOrder()
			dupIds.steps[2].id = dupIds.steps[1].id
			local dupTags = twoStepOrder()
			dupTags.steps[2].tag = dupTags.steps[1].tag
			local malformed: { unknown } = {
				singleStepOrder({ id = "" }),
				singleStepOrder({ rewardId = "" }),
				singleStepOrder({ repeatable = "yes" }),
				singleStepOrder({ steps = {} }),
				singleStepOrder({ extra = true }),
				dupIds,
				dupTags,
				singleStepOrder({ steps = { { id = "step.one", tag = "tag.one", targetCount = 0 } } }),
				singleStepOrder({ steps = { { id = "step.one", tag = "tag.one", targetCount = 1.5 } } }),
			}
			for _, authored in malformed do
				expect((WorkOrderCore.projectOrder(authored))):toBeNil()
			end
		end)
	end)

	describe("WorkOrderCore lifecycle", function()
		it("accepts, progresses, completes, and claims a solo work order end to end", function()
			local order = singleStepOrder()
			local accepted = step(WorkOrderCore.emptyState(), order, accept(), 0)
			Spec.is(accepted.accepted, true, accepted.phase, "accepted")

			local first = step(accepted.state, order, progress("tag.one", 1), 10)
			Spec.is(first.progressed, true, first.state.stepProgress["step.one"], 1)

			local second = step(first.state, order, progress("tag.one", 2), 20)
			expect(second.state.stepProgress["step.one"]):toBe(3)

			local completed = step(second.state, order, complete(), 25)
			Spec.is(completed.completed, true, completed.phase, "completed")

			local claimed = step(completed.state, order, claim("evt.1"), 30)
			Spec.is(claimed.claimed, true, claimed.replayed, false, claimed.rewardId, "reward.single")
			expect(claimed.phase):toBe("unaccepted")
		end)
	end)

	describe("WorkOrderCore population-gated-spine falsifier", function()
		it("completes and claims for a solo player on a server of one with no population data anywhere", function()
			local order = twoStepOrder()
			local accepted = step(WorkOrderCore.emptyState(), order, accept(), 0)
			local killed = step(accepted.state, order, progress("tag.first", 2), 5)
			local delivered = step(killed.state, order, progress("tag.second", 1), 8)
			local completed = step(delivered.state, order, complete(), 9)
			local claimed = step(completed.state, order, claim("solo.evt"), 10)
			Spec.is(claimed.claimed, true, claimed.rewardId, "reward.double")
		end)

		it("rejects commands carrying any population-shaped field as malformed input", function()
			local badAccept = { kind = "accept", populationShares = { north = 1 } }
			rejects(WorkOrderCore.emptyState(), singleStepOrder(), badAccept, 0)
		end)
	end)

	describe("WorkOrderCore market-dependency falsifier", function()
		it("rejects any command or order carrying market, price, or currency fields", function()
			local order = singleStepOrder()
			local pricedCommand = { kind = "claim", eventId = "e", price = 10 }
			rejects(WorkOrderCore.emptyState(), order, pricedCommand, 0)

			local pricedOrder = singleStepOrder({ price = 10 })
			expect((WorkOrderCore.projectOrder(pricedOrder))):toBeNil()
		end)
	end)

	describe("WorkOrderCore decorative-service-credit falsifier", function()
		it("refuses to complete before every step reaches its target", function()
			local order = twoStepOrder()
			local accepted = step(WorkOrderCore.emptyState(), order, accept(), 0)
			local partial = step(accepted.state, order, progress("tag.first", 1), 5)
			rejects(partial.state, order, complete(), 6)
		end)

		it("refuses to claim a reward that was never completed", function()
			local order = singleStepOrder()
			local accepted = step(WorkOrderCore.emptyState(), order, accept(), 0)
			rejects(accepted.state, order, claim("evt"), 1)
			rejects(WorkOrderCore.emptyState(), order, claim("evt"), 1)
		end)
	end)

	describe("WorkOrderCore progress-validation falsifier", function()
		it("rejects progress against an untracked step tag", function()
			local order = singleStepOrder()
			local accepted = step(WorkOrderCore.emptyState(), order, accept(), 0)
			rejects(accepted.state, order, progress("not.a.real.tag", 1), 1)
		end)

		it("rejects progress while the order has not been accepted", function()
			local order = singleStepOrder()
			rejects(WorkOrderCore.emptyState(), order, progress("tag.one", 1), 1)
		end)

		it("clamps progress at the step target rather than overshooting", function()
			local order = singleStepOrder()
			local accepted = step(WorkOrderCore.emptyState(), order, accept(), 0)
			local overshoot = step(accepted.state, order, progress("tag.one", 50), 1)
			expect(overshoot.state.stepProgress["step.one"]):toBe(3)
		end)
	end)

	describe("WorkOrderCore infinite-resource falsifier", function()
		it("pays a reward exactly once per completion and refuses a second payout under a fresh event id", function()
			local order = singleStepOrder()
			local completed = finish(order)
			local claimed = step(completed.state, order, claim("evt.first"), 3)
			expect(claimed.claimed):toBe(true)
			rejects(claimed.state, order, claim("evt.second"), 4)
		end)
	end)

	describe("WorkOrderCore duplicate-claim falsifier", function()
		it("claims a completed order exactly once and replays idempotently under the same event id", function()
			local order = singleStepOrder()
			local completed = finish(order)
			local done = step(completed.state, order, claim("evt.dup"), 3)
			Spec.is(done.claimed, true, done.replayed, false)

			local replay = step(done.state, order, claim("evt.dup"), 40)
			Spec.is(replay.claimed, true, replay.replayed, true, replay.rewardId, done.rewardId)
			expect(replay.state.claims):toEqual(done.state.claims)
		end)

		it("keeps replaying an old claim event id correctly even after a new cycle begins", function()
			local order = singleStepOrder()
			local completed = finish(order)
			local firstClaim = step(completed.state, order, claim("evt.cycle1"), 3)

			local reCompleted = finish(order, firstClaim.state, 4)
			local secondClaim = step(reCompleted.state, order, claim("evt.cycle2"), 7)
			Spec.is(secondClaim.claimed, true, secondClaim.replayed, false)

			local oldReplay = step(secondClaim.state, order, claim("evt.cycle1"), 8)
			Spec.is(oldReplay.replayed, true, oldReplay.rewardId, firstClaim.rewardId)
		end)
	end)

	describe("WorkOrderCore unique-permanent-reward falsifier", function()
		it("re-accepts and re-claims a repeatable order for a second independent payout", function()
			local order = singleStepOrder()
			local completed = finish(order)
			local firstClaim = step(completed.state, order, claim("evt.a"), 3)
			expect(firstClaim.phase):toBe("unaccepted")

			local reAccepted = step(firstClaim.state, order, accept(), 4)
			expect(reAccepted.accepted):toBe(true)
			local commands: { unknown } = { progress("tag.one", 3), complete(), claim("evt.b") }
			local secondClaim = run(reAccepted.state, order, commands, 5)
			Spec.is(secondClaim.claimed, true, secondClaim.replayed, false)
		end)

		it("keeps an explicitly one-shot order from ever being re-accepted after its single claim", function()
			local order = oneShotOrder()
			local commands: { unknown } = { accept(), progress("tag.only", 1), complete(), claim("evt.once") }
			local claimed = run(WorkOrderCore.emptyState(), order, commands, 0)
			expect(claimed.phase):toBe("completed")

			rejects(claimed.state, order, accept(), 4)
			local replay = step(claimed.state, order, claim("evt.once"), 5)
			expect(replay.replayed):toBe(true)
		end)
	end)

	describe("WorkOrderCore resume-after-disconnect", function()
		it("resumes mid-progress from a reconstructed state without losing progress", function()
			local order = twoStepOrder()
			local accepted = step(WorkOrderCore.emptyState(), order, accept(), 0)
			local partial = step(accepted.state, order, progress("tag.first", 1), 5)
			expect(partial.state.stepProgress["step.first"]):toBe(1)

			local resumed = step(reconstruct(partial.state), order, progress("tag.first", 1), 20)
			expect(resumed.state.stepProgress["step.first"]):toBe(2)

			local delivered = step(resumed.state, order, progress("tag.second", 1), 21)
			local completed = step(delivered.state, order, complete(), 22)
			expect(completed.completed):toBe(true)

			local claimed = step(reconstruct(completed.state), order, claim("evt.resume"), 23)
			expect(claimed.claimed):toBe(true)
		end)

		it("resumes a reconstructed completed-but-unclaimed state and still pays exactly once", function()
			local order = singleStepOrder()
			local completed = finish(order)

			local claimed = step(reconstruct(completed.state), order, claim("evt.reconnect"), 10)
			expect(claimed.claimed):toBe(true)

			local replay = step(reconstruct(claimed.state), order, claim("evt.reconnect"), 20)
			expect(replay.replayed):toBe(true)
		end)
	end)

	describe("WorkOrderCore fail-closed validation", function()
		it("rejects malformed clocks, backward clocks, and bad command shapes", function()
			local order = singleStepOrder()
			local state = WorkOrderCore.emptyState()
			for _, clock in { math.huge - math.huge, math.huge, -math.huge, -1, "now" } do
				rejects(state, order, accept(), clock)
			end

			local advanced = step(state, order, accept(), 100).state
			rejects(advanced, order, progress("tag.one", 1), 99.5)

			rejects(state, order, { kind = "abandon" }, 10)
			rejects(state, order, { kind = "progress" }, 10)
			rejects(state, order, { kind = "claim" }, 10)
			rejects(state, order, nil, 10)
			rejects(state, nil, accept(), 10)
		end)

		it("rejects accepting while already accepted and progressing an unknown order tag mismatch", function()
			local order = singleStepOrder()
			local accepted = step(WorkOrderCore.emptyState(), order, accept(), 0)
			rejects(accepted.state, order, accept(), 1)
		end)

		it("rejects persisted state that no longer reconciles with the authored order shape", function()
			local order = twoStepOrder()
			local staleState = {
				lastClockSec = 0,
				phase = "accepted",
				stepProgress = { ["step.first"] = 1 },
				claimed = false,
				claims = {},
			}
			rejects(staleState, order, complete(), 1)
		end)

		it("rejects malformed persisted state shapes", function()
			local order = singleStepOrder()
			rejects({ phase = "unaccepted", claimed = false, claims = {} }, order, accept(), 10)
			rejects(persisted("spent", false, {}), order, accept(), 10)
			rejects(persisted("unaccepted", true, {}), order, accept(), 10)
			rejects(persisted("unaccepted", false, { [""] = "r" }), order, accept(), 10)
		end)
	end)

	describe("WorkOrderCore isolation", function()
		it("returns fresh state and claim ledgers that never alias the input", function()
			local order = singleStepOrder()
			local completed = finish(order)
			local claimed = step(completed.state, order, claim("iso"), 3)

			expect((claimed.state == completed.state)):toBe(false)
			expect((claimed.state.claims == completed.state.claims)):toBe(false)

			claimed.state.claims["iso"] = "tampered"
			local replay = step(claimed.state, order, claim("iso"), 4)
			expect((replay.state.claims == claimed.state.claims)):toBe(false)
		end)

		it("returns fresh empty states", function()
			local first = WorkOrderCore.emptyState()
			local second = WorkOrderCore.emptyState()
			Spec.is(first == second, false, first.stepProgress == second.stepProgress, false)
			expect((first.claims == second.claims)):toBe(false)
		end)
	end)
end
