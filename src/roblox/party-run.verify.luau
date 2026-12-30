--!strict
local Bdd = require("@verify/src/bdd")
local PartyRun = require("./party-run")
local Run = require("../core/quest/run")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local Worlds = require("./internal/specs/party-run-world")

type World = Worlds.World

local function reason(result: { read ok: boolean, read reason: string? }): string?
	assert(not result.ok, "expected refusal")
	return result.reason
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local package, world = Worlds.package, Worlds.world

	local function request(runId: string, members: { string }): { [string]: unknown }
		local rows: { { id: string, role: string } } = {}
		for _, id in members do
			rows[#rows + 1] = { id = id, role = "scout" }
		end
		return { requestId = "request." .. runId, runId = runId, leaderId = members[1], members = rows }
	end

	local function entered(): (PartyRun.Ledger<Worlds.Acceptance, Worlds.Member>, Run.RunState)
		local ledger = world(2).ledger
		assert(ledger.accept(request("run", { "a", "b" })).ok)
		return ledger, assert(ledger.enter("run", "enter", 1).state)
	end

	local function completePhase(eventId: string, phaseId: string, revision: number): { [string]: unknown }
		return { kind = "complete_phase", eventId = eventId, expectedRevision = revision, phaseId = phaseId }
	end

	describe("party run ledger", function()
		it("accepts one roster per request, replays it exactly and refuses a changed roster", function()
			local ledger = world(2).ledger
			local first = ledger.accept(request("run", { "a", "b" }))
			assert(first.ok)
			expect(first.replayed):toBe(false)
			local replay = ledger.accept(request("run", { "a", "b" }))
			assert(replay.ok)
			expect(replay.replayed):toBe(true)
			expect(reason(ledger.accept(request("run", { "a", "c" })))):toBe("acceptance_conflict")
			expect(reason(ledger.accept({ requestId = "x" }))):toBe("invalid_request")
		end)

		it("enters only accepted runs and refuses transitions for runs it never entered", function()
			local ledger = world(2).ledger
			expect(ledger.enter("missing", "enter", 1).ok):toBe(false)
			expect(ledger.transition("missing", { kind = "wipe" }, 1).ok):toBe(false)
			assert(ledger.accept(request("run", { "a", "b" })).ok)
			local state = assert(ledger.enter("run", "enter", 1).state)
			Spec.is(state.leaderId, "a", ledger.runState("run"), state)
		end)

		it("restores a saved run, keeps a newer revision it already holds and refuses a mismatched state", function()
			local source, initial = entered()
			local advanced = source.transition("run", completePhase("p1", "approach", initial.revision), 2)
			assert(advanced.ok)
			local target = world(2).ledger
			local restored = target.restore(request("run", { "a", "b" }), advanced.state)
			assert(restored.ok)
			expect(restored.replayed):toBe(false)
			expect(target.runState("run")):toEqual(advanced.state)
			local older = target.restore(request("run", { "a", "b" }), initial)
			assert(older.ok)
			expect(older.replayed):toBe(true)
			expect(target.runState("run")):toEqual(advanced.state)
			expect(reason(target.restore(request("other", { "a", "b" }), advanced.state))):toBe("invalid_request")
		end)

		it("retires only completed runs once every disconnected seat's recovery window has passed", function()
			local ledger, state = entered()
			expect(reason(ledger.retire("run", 2))):toBe("run_not_settled")
			local disconnected = ledger.transition(
				"run",
				{ kind = "disconnect", eventId = "d", expectedRevision = state.revision, memberId = "b" },
				2
			)
			assert(disconnected.ok)
			state = disconnected.state
			for index, phase in package.phases do
				local result = ledger.transition("run", completePhase("p" .. index, phase.id, state.revision), 3)
				assert(result.ok)
				state = result.state
			end
			expect(reason(ledger.retire("run", 2 + package.recoveryWindowSec))):toBe("reconnect_reserved")
			expect(reason(ledger.retire("run", 1))):toBe("clock_invalid")
			expect(ledger.retire("run", 3 + package.recoveryWindowSec)):toEqual({ ok = true, replayed = false })
			Spec.is(ledger.runState("run"), nil, ledger.acceptance("run"), nil)
			expect(ledger.retire("run", 100)):toEqual({ ok = true, replayed = true })
		end)
	end)

	local function begin(count: number): (World, string)
		local w = world(count)
		local started = w.journey.start(1)
		assert(started.ok)
		return w, started.runId
	end

	local function advance(w: World, runId: string, index: number)
		local result = w.journey.observeWorldOutcome(runId, package.phases[index].id, runId .. ":" .. index)
		assert(result.ok)
	end

	local function expectRecovered(w: World, characters: { string }, anchor: string, feedback: string)
		expect(w.recovered[#w.recovered]):toEqual({ characters = characters, anchor = anchor, feedback = feedback })
	end

	describe("party run journey admission", function()
		it("starts one run for the admitted party and refuses a second start from any member", function()
			local w, runId = begin(3)
			expect(string.sub(runId, 1, 6)):toBe("delve:")
			expect(w.journey.openRunIds()):toEqual({ runId })
			expect(w.journey.memberUserIds(runId)):toEqual({ 1, 2, 3 })
			for userId = 1, 3 do
				expect(assert(w.published[userId]).feedbackId):toBe("journey_started")
			end
			expect(reason(w.journey.start(2))):toBe("run_already_active")
		end)

		it("publishes the admission refusal to the requester and opens no run", function()
			local w = world(3)
			Spec.is(reason(w.journey.start(2)), "leader_required", assert(w.published[2]).kind, "refused")
			expect(w.journey.openRunIds()):toEqual({})
			local preview = w.journey.readiness(2)
			Spec.is(preview.kind, "ready", preview.reason, nil)
			expect(world(1).journey.readiness(1).reason):toBe("group_too_small")
		end)
	end)

	describe("party run journey recovery", function()
		it("returns a wiped party to the exit, keeps cleared phases and tells every member", function()
			local w, runId = begin(3)
			advance(w, runId, 1)
			advance(w, runId, 2)
			local before = assert(w.ledger.runState(runId))
			expect(w.journey.wipe(2).ok):toBe(true)
			local after = assert(w.ledger.runState(runId))
			Spec.is(after.phaseIndex, before.phaseIndex, after.checkpointId, "campfire")
			expectRecovered(w, { "character.1", "character.2", "character.3" }, "exit", "party_wiped")
			expect(assert(w.published[3]).feedbackId):toBe("party_wiped")
		end)

		it("lets one member depart while the rest continue, and stops projecting to them", function()
			local w, runId = begin(3)
			Spec.is(w.journey.depart(3).ok, true, w.journey.runForUser(3), nil)
			expectRecovered(w, { "character.3" }, "exit", "member_departed")
			advance(w, runId, 1)
			expect(assert(w.published[3]).feedbackId):toBe("member_departed")
			expect(assert(w.published[2]).feedbackId):toBe("phase_completed")
			expect(w.journey.activeUserIds(runId)):toEqual({ 1, 2 })
		end)

		it("passes leadership to the next connected member when the leader disconnects or departs", function()
			local w, runId = begin(3)
			expect(w.journey.disconnect(1).ok):toBe(true)
			Spec.is(assert(w.ledger.runState(runId)).leaderId, "character.2", w.journey.runForUser(1), nil)
			expect(assert(w.published[2]).feedbackId):toBe("leader_departed")
			expect(assert(w.published[1]).feedbackId):toBe("member_departed")
			expect(reason(w.journey.reconnect(1))):toBe("run_not_active")
			expect(w.journey.openRunIds()):toEqual({ runId })
		end)

		it("closes the run and returns the remaining members when the last leader leaves", function()
			local w = begin(2)
			expect(w.journey.depart(2).ok):toBe(true)
			expect(w.journey.depart(1)):toEqual({ ok = true, closed = true })
			expect(w.journey.openRunIds()):toEqual({})
			expectRecovered(w, { "character.1" }, "exit", "journey_left")
		end)

		it("keeps a disconnected seat through the recovery window and departs it once the window lapses", function()
			local w, runId = begin(3)
			expect(w.journey.disconnect(3).ok):toBe(true)
			expect(w.journey.activeUserIds(runId)):toEqual({ 1, 2 })
			w.now += package.recoveryWindowSec
			w.journey.expireLapsed(runId)
			Spec.is(w.journey.runForUser(3) ~= nil, true, w.journey.reconnect(3).ok, true)
			Spec.is(w.recovered[#w.recovered].feedback, "member_rejoined", w.journey.disconnect(3).ok, true)
			w.now += package.recoveryWindowSec + 1
			advance(w, runId, 1)
			Spec.is(w.journey.runForUser(3), nil, w.recovered[#w.recovered].feedback, "member_departed")
			expect(reason(w.journey.reconnect(3))):toBe("run_not_active")
		end)

		it("keeps a disconnected member who left the party and departs a connected one who left", function()
			local w, runId = begin(4)
			expect(w.journey.disconnect(3).ok):toBe(true)
			w.party = { 1, 2 }
			Spec.is(w.journey.verifyParty(3), true, w.journey.verifyParty(4), false)
			Spec.is(w.journey.runForUser(4), nil, w.journey.verifyParty(1), true)
			expect(w.journey.openRunIds()):toEqual({ runId })
			expect(w.journey.reconnect(3).ok):toBe(true)
		end)
	end)

	describe("party run journey completion", function()
		it("holds a phase while the host refuses settlement and completes it once settlement allows", function()
			local w, runId = begin(2)
			advance(w, runId, 1)
			advance(w, runId, 2)
			w.hold = "settlement_pending"
			expect(reason(w.journey.observeWorldOutcome(runId, "guardian", runId .. ":3"))):toBe("settlement_pending")
			expect(assert(w.ledger.runState(runId)).status):toBe("active")
			expect(assert(w.published[1]).feedbackId):toBe("settlement_pending")
			w.hold = nil
			advance(w, runId, 3)
			local run = assert(w.journey.runs()[1])
			Spec.is(run.closed, true, run.extension.completions, 1, w.journey.runForUser(1), nil)
			expect(assert(w.published[2]).feedbackId):toBe("journey_completed")
			expect(reason(w.journey.observeWorldOutcome(runId, "guardian", "again"))):toBe("run_not_active")
		end)

		it("refuses an outcome for a phase other than the current one", function()
			local w, runId = begin(2)
			expect(reason(w.journey.observeWorldOutcome(runId, "camp", "early"))):toBe("phase_conflict")
		end)

		it("retires finished runs only after the host reports nothing pending", function()
			local w, runId = begin(2)
			expect(w.journey.retireSettled()):toBe(0)
			for index = 1, 3 do
				advance(w, runId, index)
			end
			w.pending = true
			Spec.is(w.journey.retireSettled(), 0, w.ledger.runState(runId) ~= nil, true)
			w.pending = false
			Spec.is(w.journey.retireSettled(), 1, w.ledger.runState(runId), nil)
			expect(w.journey.runs()):toEqual({})
		end)

		it("returns every open run's members to the exit when the host stops", function()
			local w = begin(2)
			w.journey.stop()
			expect(w.journey.openRunIds()):toEqual({})
			expect(w.recovered[#w.recovered].feedback):toBe("journey_closed")
		end)
	end)

	describe("party run journey replacement and restore", function()
		local function lapsed(): (World, string)
			local w, runId = begin(3)
			w.records[4] = { characterId = Worlds.character(4), role = "scout" }
			advance(w, runId, 1)
			advance(w, runId, 2)
			expect(w.journey.disconnect(3).ok):toBe(true)
			table.insert(w.party, 4)
			return w, runId
		end

		it("replaces a lapsed seat only for the leader at a safe checkpoint with a grouped newcomer", function()
			local w, runId = lapsed()
			w.safe = true
			expect(reason(w.journey.replace(1, 4, "character.3"))):toBe("replacement_seat_reserved")
			w.now += package.recoveryWindowSec + 1
			expect(reason(w.journey.replace(2, 4, "character.3"))):toBe("leader_required")
			w.safe = false
			expect(reason(w.journey.replace(1, 4, "character.3"))):toBe("replacement_checkpoint_required")
			w.safe = true
			expect(reason(w.journey.replace(1, 9, "character.3"))):toBe("replacement_party_required")
			expect(assert(w.journey.project(assert(w.journey.runForUser(1)), 1)).seats):toBe(1)
			local replaced = w.journey.replace(1, 4, "character.3")
			assert(replaced.ok)
			Spec.is(w.journey.runForUser(3), nil, w.journey.runForUser(4) ~= nil, true)
			expectRecovered(w, { "character.4" }, "campfire", "member_replaced")
			local ids: { string } = {}
			for _, member in assert(w.ledger.acceptance(runId)).members do
				table.insert(ids, member.id)
			end
			expect(ids):toEqual({ "character.1", "character.2", "character.4" })
		end)

		it("keeps the original seat when the host refuses and drains member events queued meanwhile", function()
			local w, runId = lapsed()
			w.safe = true
			w.now += package.recoveryWindowSec + 1
			w.refuseReplacement = true
			w.duringReplacement = function()
				expect(reason(w.journey.observeWorldOutcome(runId, "guardian", "during"))):toBe("replacement_pending")
				expect(w.journey.disconnect(2)):toEqual({ ok = true, pending = true })
			end
			expect(reason(w.journey.replace(1, 4, "character.3"))):toBe("replacement_lease_refused")
			expect(w.journey.runForUser(4)):toBeNil()
			for _, member in assert(w.ledger.runState(runId)).members do
				if member.id == "character.2" then
					expect(member.connected):toBe(false)
				end
				expect(member.id == "character.4"):toBe(false)
			end
		end)

		it("restores a released run from saved rows without readmitting departed members", function()
			local w, runId = begin(4)
			local original = assert(w.journey.runForUser(1))
			Spec.is(w.journey.disconnect(3).ok, true, w.journey.depart(4).ok, true)
			Spec.is(w.journey.release(runId), true, w.journey.runForUser(1), nil)
			local rows = table.clone(original.readiness.members)
			rows[2] = { userId = 2, characterId = false, role = "scout" }
			local snapshot = { runId = runId, partyId = original.partyId, leaderUserId = 1, rows = rows }
			expect(w.journey.restore(snapshot)):toEqual({ ok = true, replayed = false })
			local run = assert(w.journey.runForUser(1))
			Spec.is(run.rejoinable[3], true, run.rejoinable[2], nil, w.journey.runForUser(4), nil)
			expect(w.journey.restore(snapshot)):toEqual({ ok = true, replayed = true })
			expect(w.journey.release(runId)):toBe(true)
			local malformed = { runId = runId, partyId = original.partyId, leaderUserId = 1, rows = { 17 } }
			expect(w.journey.restore(malformed)):toEqual({ ok = false, reason = "restore_invalid" })
			expect(w.journey.runForUser(1)):toBeNil()
			local missing = { runId = "missing", partyId = "p", leaderUserId = 1, rows = {} }
			expect(w.journey.restore(missing)):toEqual({ ok = false, reason = "run_not_active" })
		end)
	end)
end
