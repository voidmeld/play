--!strict
local Bdd = require("@verify/src/bdd")
local Claims = require("./claims")
local Run = require("./run")
local Verify = require("@verify/src/core")
local destination = 1

local package: Run.Package = {
	id = "route",
	entryId = "entry",
	returnId = "return",
	recoveryWindowSec = 10,
	group = { minPlayers = 2, maxPlayers = 2 },
	phases = {
		{ id = "first", kind = "checkpoint", contentId = "rest" },
		{ id = "last", kind = "boss", contentId = "opponent" },
	},
}
local Core = Run.run({
	describe = function(value: Run.Package): Run.Package
		return value
	end,
	readPackage = function(value: unknown): Run.Package?
		return if value == package then package else nil
	end,
	validCheckpoint = function(_, state)
		return state.checkpointId == (if state.phaseIndex == 1 then nil else "rest")
	end,
	wipePhase = function(_, state)
		return state.phaseIndex
	end,
	replacementAllowed = function(_, state)
		return state.status == "active" and state.checkpointId ~= nil
	end,
	maxMembers = 2,
})
local Claim = Claims.claims({
	recordTtlSec = 100,
	claimLeaseSec = 10,
	carrierContract = "test.carrier",
	memberCount = 2,
	maxText = 256,
	retryDelaysSec = { 1 },
})
local function start(): Run.RunState
	local result = Core.transition(package, nil, {
		kind = "start",
		eventId = "start",
		runId = "run",
		leaderId = "a",
		memberIds = { "b", "a" },
	}, 0)
	assert(result.ok)
	return result.state
end
local route: Run.Package = {
	id = "delve",
	entryId = "gate",
	returnId = "exit",
	recoveryWindowSec = 300,
	group = { minPlayers = 3, maxPlayers = 5 },
	phases = {
		{ id = "approach", kind = "traversal", contentId = "path" },
		{ id = "first", kind = "encounter", contentId = "pack.one" },
		{ id = "second", kind = "encounter", contentId = "pack.two" },
		{ id = "camp", kind = "checkpoint", contentId = "campfire" },
		{ id = "final", kind = "boss", contentId = "warden" },
	},
}
local Route = Run.run({
	describe = function(value: Run.Package): Run.Package
		return value
	end,
	readPackage = function(value: unknown): Run.Package?
		return if value == route then route else nil
	end,
	validCheckpoint = function(value: Run.Package, state: Run.RunState): boolean
		if state.status == "completed" and state.phaseIndex ~= #value.phases then
			return false
		end
		local latest: string? = nil
		for index = 1, state.phaseIndex - 1 do
			if value.phases[index].kind == "checkpoint" then
				latest = value.phases[index].contentId
			end
		end
		if state.status == "completed" then
			latest = "campfire"
		end
		return state.checkpointId == latest
	end,
	wipePhase = function(_, state: Run.RunState): number
		return if state.checkpointId == nil then 1 else state.phaseIndex
	end,
	replacementAllowed = function(_, state: Run.RunState): boolean
		return state.status == "active" and state.checkpointId ~= nil
	end,
	maxMembers = 5,
})
local function applied(result: Run.TransitionResult): Run.TransitionApplied
	if not result.ok then
		error("expected an applied transition, got " .. result.reason, 2)
	end
	return result
end
local function refused(result: Run.TransitionResult): Run.TransitionRejected
	if result.ok then
		error("expected a refused transition", 2)
	end
	return result
end
local function begin(runId: string, memberIds: { string }?): Run.RunState
	return applied(Route.transition(route, nil, {
		kind = "start",
		eventId = "start." .. runId,
		runId = runId,
		leaderId = "a",
		memberIds = memberIds or { "c", "a", "b" },
	}, 100)).state
end
local function advance(state: Run.RunState, index: number): Run.RunState
	return applied(Route.transition(route, state, {
		kind = "complete_phase",
		eventId = state.runId .. ".phase." .. index,
		expectedRevision = state.revision,
		phaseId = route.phases[index].id,
	}, 100 + index)).state
end
local function member(state: Run.RunState, id: string): Run.Member
	for _, entry in state.members do
		if entry.id == id then
			return entry
		end
	end
	error("member missing " .. id)
end
local function event(state: Run.RunState, kind: string, memberId: string, eventId: string): { [string]: unknown }
	return { kind = kind, eventId = eventId, expectedRevision = state.revision, memberId = memberId }
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("encounter progress", function()
		local config: Run.WaveConfig<{ Run.WaveRoom }, Run.WaveRoom, string> = {
			room = function(rooms, index)
				return rooms[index]
			end,
			describe = function(room)
				return room
			end,
			wave = function(room, _, index)
				return { room.waves[index][1].placementId }
			end,
			adds = function()
				return { "add" }
			end,
			call = function(_, _, caller, sequence, index)
				return caller .. "/call/" .. sequence .. "/" .. index
			end,
			ids = function(id)
				return id, "spawn/" .. id
			end,
			isCall = function(id)
				return string.find(id, "/call/", 1, true) ~= nil
			end,
			isCallerSpawn = function(id, caller)
				return string.find(id, caller .. "/call/", 1, true) == 1
			end,
			perCast = 1,
			liveCap = 2,
			checkpointRadius = 5,
		}
		local rules = Run.encounters(config)
		local rooms: { Run.WaveRoom } = {
			{
				kind = "encounter",
				position = { x = 0, z = 0 },
				waves = { { { placementId = "a" } }, { { placementId = "b" } } },
			},
			{ kind = "checkpoint", position = { x = 3, z = 4 }, waves = {} },
			{
				kind = "boss",
				position = { x = 0, z = 0 },
				waves = { { { placementId = "c" } } },
				adds = { atHealthFraction = 0.4 },
			},
		}
		it("advances only after the wave and its called enemies are defeated", function()
			local initial, first = rules.enterRoom(rooms, "party", 1, 1)
			expect(first):toEqual({ "a" })
			local readings: { [string]: Run.WaveReading } = {
				a = { hp = 1, maxHp = 1, resolvedAbilitySequence = 1, resolvedReinforcementCount = 3 },
			}
			local called, spawns = rules.calledSpawns(rooms, initial, readings)
			expect(spawns):toEqual({ "a/call/1/1" })
			expect(initial.calledSequences.a):toBeNil()
			local _, replay = rules.calledSpawns(rooms, called, readings)
			expect(#replay):toBe(0)
			readings.a = { hp = 0, maxHp = 1 }
			local partial, decision = rules.observe(rooms, called, readings)
			expect(decision.kind):toBe("wait")
			readings[spawns[1]] = { hp = 0, maxHp = 1 }
			local installed = partial
			local spawned: { string } = {}
			local function track(nextTracker: Run.Tracker)
				installed = nextTracker
			end
			local function spawn(rows: { string })
				for _, id in rows do
					table.insert(spawned, id)
				end
			end
			local function readMob(instanceId: string): Run.WaveReading?
				return readings[string.sub(instanceId, #"spawn/" + 1)]
			end
			local function noPositions(): never
				error("combat does not sample checkpoint positions")
			end
			expect(rules.advance(rooms, partial, readMob, noPositions, spawn, track)):toBe(false)
			expect(spawned):toEqual({ "b" })
			expect(installed.waveIndex):toBe(2)
			expect(table.isfrozen(installed.pending)):toBe(true)
			readings.b = { hp = 0, maxHp = 1 }
			expect(rules.advance(rooms, installed, readMob, noPositions, spawn, track)):toBe(true)
		end)
		it("requires positive observed health and an advancing call sequence", function()
			local tracker = rules.enterRoom(rooms, "party", 1, 1)
			for _, reading in
				{
					{ hp = math.nan, maxHp = 10, resolvedAbilitySequence = 1, resolvedReinforcementCount = 1 },
					{ hp = 10, maxHp = 10, resolvedAbilitySequence = math.nan, resolvedReinforcementCount = 1 },
				}
			do
				local observed, calls = rules.calledSpawns(rooms, tracker, { a = reading })
				expect(#calls):toBe(0)
				expect(observed.calledSequences.a):toBeNil()
			end
		end)
		it("resets attempts, checks horizontal checkpoint reach and calls boss adds once", function()
			local fresh, empty = rules.enterRoom(rooms, "party", 2, 2)
			expect(#empty):toBe(0)
			local function noCombat(): Run.WaveReading?
				error("checkpoint sampled combat")
			end
			local function noEffects(_effect: unknown): ()
				error("checkpoint emitted combat effects")
			end
			expect(rules.advance(rooms, fresh, noCombat, function(runId)
				expect(runId):toBe("party")
				return { { x = 3, z = 4 } }
			end, noEffects, noEffects)):toBe(true)
			expect(fresh.attempt):toBe(2)
			expect(rules.reachedCheckpoint(rooms, 2, { { x = 0, z = 0 } })):toBe(true)
			expect(rules.reachedCheckpoint(rooms, 2, { { x = -1, z = 0 } })):toBe(false)
			expect(rules.reachedCheckpoint(rooms, 1, { rooms[1].position })):toBe(false)
			local boss = rules.enterRoom(rooms, "party", 2, 3)
			local observed, decision = rules.observe(rooms, boss, { c = { hp = 4, maxHp = 10 } })
			expect(decision.kind):toBe("spawn_adds")
			local withAdds, adds = rules.addSpawns(rooms, observed)
			expect(adds):toEqual({ "add" })
			local _, again = rules.addSpawns(rooms, withAdds)
			expect(#again):toBe(0)
			local _, cleared = rules.observe(rooms, withAdds, { c = { hp = 0, maxHp = 10 } })
			expect(cleared.kind):toBe("room_cleared")
		end)
		it("starts a fresh warning after occupancy lifts or reaches its delay cap", function()
			local cycle =
				Run.sharedCycle({ warningSeconds = 3, perCast = 2, liveCap = 3, pocketRadius = 5, heightTolerance = 2 })
			local row: Run.Repopulation = { dueAt = 10 }
			local waiting = cycle.repopulation(row, 14, true, 5)
			local warned, early = cycle.repopulation(waiting, 15, true, 5)
			expect(early):toBe(false)
			expect(warned.warnedAt):toBe(15)
			local _, ready = cycle.repopulation(warned, 18, true, 5)
			expect(ready):toBe(true)
			expect(row.warnedAt):toBeNil()
			local count, sequence =
				cycle.rollCount(1, { hp = 3, resolvedAbilitySequence = 2, resolvedReinforcementCount = 4 }, 2)
			expect(count):toBe(1)
			expect(sequence):toBe(2)
		end)
	end)
	describe("run authority over a five phase route", function()
		local Reason = Route.Reason
		it("starts a run only for a roster inside the group bounds that includes its leader", function()
			for count = 3, 5 do
				local members: { string } = {}
				for index = 1, count do
					members[#members + 1] = "m" .. index
				end
				local started = applied(Route.transition(route, nil, {
					kind = "start",
					eventId = "start." .. count,
					runId = "run." .. count,
					leaderId = "m1",
					memberIds = members,
				}, 10))
				expect(#started.state.members):toBe(count)
				expect(started.state.phaseIndex):toBe(1)
				expect(started.state.attempt):toBe(1)
			end
			local function startWith(leaderId: string, members: { string }): Run.TransitionRejected
				return refused(Route.transition(route, nil, {
					kind = "start",
					eventId = "start.bad",
					runId = "run.bad",
					leaderId = leaderId,
					memberIds = members,
				}, 10))
			end
			expect(startWith("a", { "a", "b" }).reason):toBe("group_too_small")
			expect(startWith("a", { "a", "b", "c", "d", "e", "f" }).reason):toBe(Reason.invalidEvent)
			expect(startWith("z", { "a", "b", "c" }).reason):toBe(Reason.invalidEvent)
		end)
		it("advances phases in order and records the checkpoint once it is cleared", function()
			local state = begin("run.route")
			for index = 1, 3 do
				state = advance(state, index)
				expect(state.checkpointId):toBeNil()
			end
			state = advance(state, 4)
			expect(state.phaseIndex):toBe(5)
			expect(state.checkpointId):toBe("campfire")
			state = advance(state, 5)
			expect(state.status):toBe("completed")
			expect(state.phaseIndex):toBe(5)
		end)
		it("refuses phase skips, stale revisions and clock reversal and returns the untouched state", function()
			local state = begin("run.refuse")
			local function complete(eventId: string, revision: number, phaseId: string, at: number): string
				local result = refused(Route.transition(route, state, {
					kind = "complete_phase",
					eventId = eventId,
					expectedRevision = revision,
					phaseId = phaseId,
				}, at))
				if result.state ~= nil then
					expect(result.state):toEqual(state)
				end
				return result.reason
			end
			expect(complete("skip", state.revision, "first", 101)):toBe(Reason.phaseConflict)
			expect(complete("stale", state.revision + 1, "approach", 101)):toBe(Reason.revisionConflict)
			expect(complete("reverse", state.revision, "approach", 99)):toBe(Reason.invalidClock)
		end)
		it("replays an accepted event without a new revision and refuses a changed payload", function()
			local state = begin("run.replay")
			local complete =
				{ kind = "complete_phase", eventId = "replay", expectedRevision = state.revision, phaseId = "approach" }
			local first = applied(Route.transition(route, state, complete, 101))
			local replay = applied(Route.transition(route, first.state, complete, 120))
			expect(replay.replayed):toBe(true)
			expect(replay.state):toEqual(first.state)
			expect(replay.state.lastClockSec):toBe(101)
			local conflict = table.clone(complete)
			conflict.phaseId = "first"
			expect(refused(Route.transition(route, first.state, conflict, 120)).reason):toBe(Reason.receiptConflict)
		end)
		it("restarts a wipe before any checkpoint at the entry with a new attempt", function()
			local state = advance(begin("run.early"), 1)
			local wiped = applied(Route.transition(route, state, {
				kind = "wipe",
				eventId = "wipe.early",
				expectedRevision = state.revision,
				memberIds = { "c", "a", "b" },
			}, 110))
			expect(wiped.state.phaseIndex):toBe(1)
			expect(wiped.state.checkpointId):toBeNil()
			expect(wiped.state.attempt):toBe(2)
			expect(wiped.recovery):toEqual({ kind = "wipe", returnAnchorId = "gate", memberIds = { "a", "b", "c" } })
		end)
		it("recovers a whole connected roster wipe at the reached checkpoint and replays it once", function()
			local state = begin("run.checkpoint")
			for index = 1, 4 do
				state = advance(state, index)
			end
			local wipe = {
				kind = "wipe",
				eventId = "wipe.camp",
				expectedRevision = state.revision,
				memberIds = { "b", "c", "a" },
			}
			local wiped = applied(Route.transition(route, state, wipe, 120))
			expect(wiped.state.phaseIndex):toBe(5)
			expect(wiped.state.attempt):toBe(2)
			expect(wiped.recovery):toEqual({
				kind = "wipe",
				returnAnchorId = "campfire",
				memberIds = { "a", "b", "c" },
			})
			local replay = applied(Route.transition(route, wiped.state, wipe, 130))
			expect(replay.replayed):toBe(true)
			expect(replay.state.attempt):toBe(2)
		end)
		it("refuses a wipe whose roster is not exactly the connected members", function()
			local state = begin("run.partial")
			local result = refused(Route.transition(route, state, {
				kind = "wipe",
				eventId = "wipe.partial",
				expectedRevision = state.revision,
				memberIds = { "a", "b" },
			}, 101))
			expect(result.reason):toBe(Reason.wipeRosterMismatch)
		end)
		it("disconnects and reconnects a member at the injected clock and refuses a second reconnect", function()
			local state = begin("run.reconnect")
			local disconnected =
				applied(Route.transition(route, state, event(state, "disconnect", "b", "lost.b"), 101)).state
			expect(member(disconnected, "b").connected):toBe(false)
			expect(member(disconnected, "b").disconnectedAtSec):toBe(101)
			expect(member(disconnected, "b").departed):toBe(false)
			local back =
				applied(Route.transition(route, disconnected, event(disconnected, "reconnect", "b", "back.b"), 102))
			expect(member(back.state, "b").connected):toBe(true)
			expect(member(back.state, "b").disconnectedAtSec):toBeNil()
			expect(back.recovery):toEqual({ kind = "reconnect", returnAnchorId = "gate", memberIds = { "b" } })
			local twice =
				refused(Route.transition(route, back.state, event(back.state, "reconnect", "b", "twice"), 103))
			expect(twice.reason):toBe(Reason.alreadyConnected)
		end)
		it("admits a reconnect at the recovery window boundary and refuses it one second later", function()
			local state = begin("run.window")
			local lost = applied(Route.transition(route, state, event(state, "disconnect", "b", "lost.b"), 101)).state
			local early = refused(Route.transition(route, lost, event(lost, "reconnect", "b", "early"), 100))
			expect(early.reason):toBe(Reason.invalidClock)
			local late = refused(Route.transition(route, lost, event(lost, "reconnect", "b", "late"), 402))
			expect(late.reason):toBe(Reason.recoveryWindowExpired)
			local boundaryEvent = event(lost, "reconnect", "b", "boundary")
			local boundary = applied(Route.transition(route, lost, boundaryEvent, 401))
			expect(member(boundary.state, "b").connected):toBe(true)
			local replay = applied(Route.transition(route, boundary.state, boundaryEvent, 999))
			expect(replay.replayed):toBe(true)
			expect(replay.state):toEqual(boundary.state)
		end)
		it("requires an explicit leader departure and hands leadership to the next connected member", function()
			local state = begin("run.leader")
			local direct = refused(Route.transition(route, state, event(state, "disconnect", "a", "lost.a"), 101))
			expect(direct.reason):toBe(Reason.leaderDepartureRequired)
			local departed =
				applied(Route.transition(route, state, event(state, "leader_departure", "a", "left.a"), 101))
			expect(departed.state.leaderId):toBe("b")
			expect(member(departed.state, "a").connected):toBe(false)
			expect(member(departed.state, "a").disconnectedAtSec):toBe(101)
			expect(member(departed.state, "a").departed):toBe(true)
			expect(departed.recovery):toEqual({
				kind = "leader_departure",
				returnAnchorId = "gate",
				memberIds = { "b", "c" },
			})
			local rejoin =
				refused(Route.transition(route, departed.state, event(departed.state, "reconnect", "a", "back.a"), 102))
			expect(rejoin.reason):toBe(Reason.memberDeparted)
		end)
		it("refuses a leader departure when no connected successor remains", function()
			local state = begin("run.alone")
			for _, id in { "b", "c" } do
				state = applied(
					Route.transition(route, state, event(state, "disconnect", id, "lost." .. id), 101 + state.revision)
				).state
			end
			local result = refused(Route.transition(route, state, event(state, "leader_departure", "a", "left.a"), 120))
			expect(result.reason):toBe(Reason.noConnectedSuccessor)
		end)
		it("returns a member who reconnects after completion to the route's exit", function()
			local state = begin("run.exit")
			state = applied(Route.transition(route, state, event(state, "disconnect", "c", "lost.c"), 101)).state
			for index = 1, 5 do
				state = advance(state, index)
			end
			local back = applied(Route.transition(route, state, event(state, "reconnect", "c", "back.c"), 130))
			expect(back.recovery):toEqual({ kind = "reconnect", returnAnchorId = "exit", memberIds = { "c" } })
		end)
		it("refuses every event after completion except a member reconnect", function()
			local state = begin("run.done")
			for index = 1, 5 do
				state = advance(state, index)
			end
			local result = refused(Route.transition(route, state, {
				kind = "wipe",
				eventId = "wipe.done",
				expectedRevision = state.revision,
				memberIds = { "a", "b", "c" },
			}, 130))
			expect(result.reason):toBe(Reason.runNotActive)
		end)
		it("refuses unknown event fields and malformed persisted state instead of repairing it", function()
			local state = begin("run.malformed")
			local extra = refused(Route.transition(route, state, {
				kind = "complete_phase",
				eventId = "extra",
				expectedRevision = state.revision,
				phaseId = "approach",
				extra = true,
			}, 101))
			expect(extra.reason):toBe(Reason.invalidEvent)
			local function corrupt(mutate: (Run.RunState) -> (), kind: string, memberId: string): string
				local copy = table.clone(state)
				local members: { Run.Member } = {}
				for index, entry in state.members do
					members[index] = table.clone(entry)
				end
				copy.members = members
				mutate(copy)
				local raw: { [string]: unknown } = event(copy, kind, memberId, "corrupt." .. kind)
				if kind == "complete_phase" then
					raw = { kind = kind, eventId = "corrupt", expectedRevision = copy.revision, phaseId = "approach" }
				end
				return refused(Route.transition(route, copy, raw, 101)).reason
			end
			expect(corrupt(function(copy: Run.RunState)
				copy.revision += 1
			end, "complete_phase", "")):toBe(Reason.invalidState)
			expect(corrupt(function(copy: Run.RunState)
				copy.members[2].disconnectedAtSec = 100
			end, "disconnect", "b")):toBe(Reason.invalidState)
			expect(corrupt(function(copy: Run.RunState)
				copy.members[2].connected = false
			end, "reconnect", "b")):toBe(Reason.invalidState)
		end)
	end)
	describe("run progress and claims", function()
		it("replays accepted phases and refuses conflicts without progressing the caller", function()
			local state = start()
			local event = { kind = "complete_phase", eventId = "phase", expectedRevision = 1, phaseId = "first" }
			local next = Core.transition(package, state, event, 1)
			assert(next.ok)
			expect(next.state.checkpointId):toBe("rest")
			expect(state.phaseIndex):toBe(1)
			local replay = Core.transition(package, next.state, event, 2)
			assert(replay.ok)
			expect(replay.replayed):toBe(true)
			expect(replay.state.revision):toBe(2)
			event.phaseId = "last"
			local conflict = Core.transition(package, next.state, event, 2)
			assert(not conflict.ok)
			expect(conflict.reason):toBe("receipt_conflict")
			local complete = Core.transition(package, next.state, {
				kind = "complete_phase",
				eventId = "end",
				expectedRevision = 2,
				phaseId = "last",
			}, 3)
			assert(complete.ok)
			expect(complete.state.status):toBe("completed")
		end)
		it("keeps a disconnected seat through its recovery window and admits replacement after expiry", function()
			local state = start()
			local phase = Core.transition(package, state, {
				kind = "complete_phase",
				eventId = "phase",
				expectedRevision = 1,
				phaseId = "first",
			}, 1)
			assert(phase.ok)
			local disconnected = Core.transition(package, phase.state, {
				kind = "disconnect",
				eventId = "lost",
				expectedRevision = 2,
				memberId = "b",
			}, 2)
			assert(disconnected.ok)
			local request =
				{ kind = "replace", eventId = "replace", expectedRevision = 3, memberId = "b", replacementId = "c" }
			local held = Core.transition(package, disconnected.state, request, 12)
			assert(not held.ok)
			expect(held.reason):toBe("replacement_seat_reserved")
			local replaced = Core.transition(package, disconnected.state, request, 13)
			assert(replaced.ok)
			expect(replaced.state.members[2].id):toBe("c")
		end)
		it("fences old jobs and stale revisions after claim takeover", function()
			local record = assert(Claim.newRecord({
				runId = "run",
				packageId = "route",
				placeId = destination,
				accessCode = "access",
				privateServerId = "server",
				partyId = "party",
				leaderUserId = 1,
				request = {},
				rows = {},
				runState = start(),
				members = { { userId = 1, characterId = "a" }, { userId = 2, characterId = "b" } },
			}, 0))
			local held = assert(Claim.claimTransform("server", "job-a", 0)(record))
			expect(Claim.claimTransform("server", "job-b", 10)(held)):toBeNil()
			local taken = assert(Claim.claimTransform("server", "job-b", 11)(held))
			expect(Claim.renewTransform("run", "job-a", 11)(taken)):toBeNil()
			expect(Claim.writeThroughTransform("run", start(), "job-b", 11)(taken)):toBeNil()
			local advanced = table.clone(start())
			advanced.revision = 2
			local written = assert(Claim.writeThroughTransform("run", advanced, "job-b", 12)(taken))
			expect(written.stateRevision):toBe(2)
			expect(taken.stateRevision):toBe(1)
			expect(Claim.claimTransform("other", "job-b", 12)(written)):toBeNil()
		end)
	end)
end
