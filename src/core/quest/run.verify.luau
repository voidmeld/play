--!strict
local Bdd = require("@verify/src/bdd")
local Claims = require("./claims")
local Run = require("./run")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local destination = 1
type WK = "encounter" | "checkpoint" | "boss"
local function ph(id: string, kind: string, cid: string)
	return { id = id, kind = kind, contentId = cid }
end
local function pkg(
	id: string,
	en: string,
	ret: string,
	w: number,
	lo: number,
	hi: number,
	ps: { { id: string, kind: string, contentId: string } }
): Run.Package
	return {
		id = id,
		entryId = en,
		returnId = ret,
		recoveryWindowSec = w,
		group = { minPlayers = lo, maxPlayers = hi },
		phases = ps,
	}
end
local function mkRun(
	p: Run.Package,
	m: number,
	vc: (Run.Package, Run.RunState) -> boolean,
	wp: (Run.Package, Run.RunState) -> number
)
	return Run.run({
		describe = function(v: Run.Package): Run.Package
			return v
		end,
		readPackage = function(v: unknown): Run.Package?
			return if v == p then p else nil
		end,
		validCheckpoint = vc,
		wipePhase = wp,
		replacementAllowed = function(_, s)
			return s.status == "active" and s.checkpointId ~= nil
		end,
		maxMembers = m,
	})
end
local package =
	pkg("route", "entry", "return", 10, 2, 2, { ph("first", "checkpoint", "rest"), ph("last", "boss", "opponent") })
local route = pkg("delve", "gate", "exit", 300, 3, 5, {
	ph("approach", "traversal", "path"),
	ph("first", "encounter", "pack.one"),
	ph("second", "encounter", "pack.two"),
	ph("camp", "checkpoint", "campfire"),
	ph("final", "boss", "warden"),
})
local Core = mkRun(package, 2, function(_, s)
	return s.checkpointId == (if s.phaseIndex == 1 then nil else "rest")
end, function(_, s)
	return s.phaseIndex
end)
local Route = mkRun(route, 5, function(v, s)
	if s.status == "completed" and s.phaseIndex ~= #v.phases then
		return false
	end
	local latest: string? = if s.status == "completed" then "campfire" else nil
	for i = 1, s.phaseIndex - 1 do
		if s.status ~= "completed" and v.phases[i].kind == "checkpoint" then
			latest = v.phases[i].contentId
		end
	end
	return s.checkpointId == latest
end, function(_, s)
	return if s.checkpointId == nil then 1 else s.phaseIndex
end)
local Claim = Claims.claims({
	recordTtlSec = 100,
	claimLeaseSec = 10,
	carrierContract = "test.carrier",
	memberCount = 2,
	maxText = 256,
	retryDelaysSec = { 1 },
})
local function ok(r: Run.TransitionResult): Run.TransitionApplied
	assert(r.ok, if r.ok then "" else r.reason)
	return r
end
local function bad(r: Run.TransitionResult): Run.TransitionRejected
	assert(not r.ok, "expected refused")
	return r
end
local function sEv(id: string, runId: string, l: string, ms: { string }): { [string]: unknown }
	return { kind = "start", eventId = id, runId = runId, leaderId = l, memberIds = ms }
end
local function event(
	s: Run.RunState,
	k: string,
	id: string,
	m: string?,
	p: string?,
	ms: { string }?,
	rev: number?
): { [string]: unknown }
	return { kind = k, eventId = id, expectedRevision = rev or s.revision, memberId = m, phaseId = p, memberIds = ms }
end
local function go(s: Run.RunState?, e: unknown, at: number): Run.TransitionApplied
	return ok(Route.transition(route, s, e, at))
end
local function why(s: Run.RunState?, e: unknown, at: number): string
	return bad(Route.transition(route, s, e, at)).reason
end
local function start(): Run.RunState
	return ok(Core.transition(package, nil, sEv("start", "run", "a", { "b", "a" }), 0)).state
end
local function begin(id: string): Run.RunState
	return go(nil, sEv("start." .. id, id, "a", { "c", "a", "b" }), 100).state
end
local function advance(s: Run.RunState, a: number, b: number?): Run.RunState
	for i = a, b or a do
		s = go(s, event(s, "complete_phase", s.runId .. ".phase." .. i, nil, route.phases[i].id), 100 + i).state
	end
	return s
end
local function member(s: Run.RunState, id: string): Run.Member
	for _, e in s.members do
		if e.id == id then
			return e
		end
	end
	error("member missing " .. id)
end
local function rm(k: WK, x: number, z: number, ws: { { { placementId: string } } }, af: number?): Run.WaveRoom
	return { kind = k, position = { x = x, z = z }, waves = ws, adds = if af then { atHealthFraction = af } else nil }
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local is = Spec.is
	local rules = Run.encounters({
		room = function(rs: { Run.WaveRoom }, i: number)
			return rs[i]
		end,
		describe = function(r: Run.WaveRoom)
			return r
		end,
		wave = function(r: Run.WaveRoom, _, i: number)
			return { r.waves[i][1].placementId }
		end,
		adds = Spec.always({ "add" }),
		call = function(_, _, c: string, seq: number, i: number)
			return c .. "/call/" .. seq .. "/" .. i
		end,
		ids = function(id: string)
			return id, "spawn/" .. id
		end,
		isCall = function(id: string)
			return string.find(id, "/call/", 1, true) ~= nil
		end,
		isCallerSpawn = function(id: string, c: string)
			return string.find(id, c .. "/call/", 1, true) == 1
		end,
		perCast = 1,
		liveCap = 2,
		checkpointRadius = 5,
	})
	local rooms: { Run.WaveRoom } = {
		rm("encounter", 0, 0, { { { placementId = "a" } }, { { placementId = "b" } } }),
		rm("checkpoint", 3, 4, {}),
		rm("boss", 0, 0, { { { placementId = "c" } } }, 0.4),
	}
	local R = Route.Reason
	describe("encounter progress", function()
		it("advances only after the wave and its called enemies are defeated", function()
			local init, first = rules.enterRoom(rooms, "party", 1, 1)
			local rd: { [string]: Run.WaveReading } =
				{ a = { hp = 1, maxHp = 1, resolvedAbilitySequence = 1, resolvedReinforcementCount = 3 } }
			local called, spawns = rules.calledSpawns(rooms, init, rd)
			expect(first):toEqual({ "a" })
			expect(spawns):toEqual({ "a/call/1/1" })
			rd.a = { hp = 0, maxHp = 1 }
			local partial, dec = rules.observe(rooms, called, rd)
			rd[spawns[1]] = { hp = 0, maxHp = 1 }
			local inst: Run.Tracker, spawned: { string } = partial, {}
			local function readMob(id: string): Run.WaveReading?
				return rd[string.sub(id, 7)]
			end
			local function noPos(): never
				error("no pos")
			end
			local function track(n: Run.Tracker)
				inst = n
			end
			local function spawn(rows: { string })
				for _, id in rows do
					table.insert(spawned, id)
				end
			end
			is(init.calledSequences.a, nil, #select(2, rules.calledSpawns(rooms, called, rd)), 0, dec.kind, "wait")
			expect(rules.advance(rooms, partial, readMob, noPos, spawn, track)):toBe(false)
			expect(spawned):toEqual({ "b" })
			rd.b = { hp = 0, maxHp = 1 }
			is(inst.waveIndex, 2, table.isfrozen(inst.pending), true)
			expect(rules.advance(rooms, inst, readMob, noPos, spawn, track)):toBe(true)
		end)
		it("requires positive observed health and an advancing call sequence", function()
			local tr = rules.enterRoom(rooms, "party", 1, 1)
			local r1 = { hp = math.nan, maxHp = 10, resolvedAbilitySequence = 1, resolvedReinforcementCount = 1 }
			local r2 = { hp = 10, maxHp = 10, resolvedAbilitySequence = math.nan, resolvedReinforcementCount = 1 }
			for _, r in { r1, r2 } do
				local observed, calls = rules.calledSpawns(rooms, tr, { a = r })
				is(#calls, 0, observed.calledSequences.a, nil)
			end
		end)
		it("resets attempts, checks horizontal checkpoint reach and calls boss adds once", function()
			local fresh, empty = rules.enterRoom(rooms, "party", 2, 2)
			local function noC(): Run.WaveReading?
				error("combat")
			end
			local function noF(_: unknown): ()
				error("fx")
			end
			local reached = rules.advance(rooms, fresh, noC, function(id)
				expect(id):toBe("party")
				return { { x = 3, z = 4 } }
			end, noF, noF)
			local observed, dec =
				rules.observe(rooms, rules.enterRoom(rooms, "party", 2, 3), { c = { hp = 4, maxHp = 10 } })
			local withAdds, adds = rules.addSpawns(rooms, observed)
			expect(adds):toEqual({ "add" })
			is(#empty, 0, reached, true, fresh.attempt, 2, dec.kind, "spawn_adds")
			is(rules.reachedCheckpoint(rooms, 2, { { x = 0, z = 0 } }), true)
			is(rules.reachedCheckpoint(rooms, 2, { { x = -1, z = 0 } }), false)
			is(rules.reachedCheckpoint(rooms, 1, { rooms[1].position }), false)
			is(#select(2, rules.addSpawns(rooms, withAdds)), 0)
			expect(select(2, rules.observe(rooms, withAdds, { c = { hp = 0, maxHp = 10 } })).kind):toBe("room_cleared")
		end)
		it("starts a fresh warning after occupancy lifts or reaches its delay cap", function()
			local c =
				Run.sharedCycle({ warningSeconds = 3, perCast = 2, liveCap = 3, pocketRadius = 5, heightTolerance = 2 })
			local row: Run.Repopulation = { dueAt = 10 }
			local warned, early = c.repopulation(c.repopulation(row, 14, true, 5), 15, true, 5)
			local n, seq = c.rollCount(1, { hp = 3, resolvedAbilitySequence = 2, resolvedReinforcementCount = 4 }, 2)
			is(early, false, warned.warnedAt, 15, select(2, c.repopulation(warned, 18, true, 5)), true)
			is(row.warnedAt, nil, n, 1, seq, 2)
		end)
	end)
	describe("run authority over a five phase route", function()
		it("starts a run only for a roster inside the group bounds that includes its leader", function()
			for n = 3, 5 do
				local ms: { string } = {}
				for i = 1, n do
					ms[i] = "m" .. i
				end
				local s = go(nil, sEv("start." .. n, "run." .. n, "m1", ms), 10).state
				is(#s.members, n, s.phaseIndex, 1, s.attempt, 1)
			end
			is(why(nil, sEv("s.bad", "r.bad", "a", { "a", "b" }), 10), "group_too_small")
			is(why(nil, sEv("s.bad", "r.bad", "a", { "a", "b", "c", "d", "e", "f" }), 10), R.invalidEvent)
			is(why(nil, sEv("s.bad", "r.bad", "z", { "a", "b", "c" }), 10), R.invalidEvent)
		end)
		it("advances phases in order and records the checkpoint once it is cleared", function()
			local s = begin("run.route")
			for i = 1, 3 do
				s = advance(s, i)
				expect(s.checkpointId):toBeNil()
			end
			s = advance(s, 4)
			is(s.phaseIndex, 5, s.checkpointId, "campfire")
			s = advance(s, 5)
			is(s.status, "completed", s.phaseIndex, 5)
		end)
		it("refuses phase skips, stale revisions and clock reversal and returns the untouched state", function()
			local s = begin("run.refuse")
			local function comp(id: string, rev: number, p: string, at: number): string
				local r = bad(Route.transition(route, s, event(s, "complete_phase", id, nil, p, nil, rev), at))
				if r.state ~= nil then
					expect(r.state):toEqual(s)
				end
				return r.reason
			end
			is(comp("skip", s.revision, "first", 101), R.phaseConflict)
			is(comp("stale", s.revision + 1, "approach", 101), R.revisionConflict)
			expect(comp("reverse", s.revision, "approach", 99)):toBe(R.invalidClock)
		end)
		it("replays an accepted event without a new revision and refuses a changed payload", function()
			local s = begin("run.replay")
			local c = event(s, "complete_phase", "replay", nil, "approach")
			local f = go(s, c, 101)
			local replay = go(f.state, c, 120)
			local conflict = table.clone(c)
			conflict.phaseId = "first"
			expect(replay.state):toEqual(f.state)
			is(replay.replayed, true, replay.state.lastClockSec, 101, why(f.state, conflict, 120), R.receiptConflict)
		end)
		it("restarts a wipe before any checkpoint at the entry with a new attempt", function()
			local s = advance(begin("run.early"), 1)
			local w = go(s, event(s, "wipe", "wipe.early", nil, nil, { "c", "a", "b" }), 110)
			is(w.state.phaseIndex, 1, w.state.checkpointId, nil, w.state.attempt, 2)
			expect(w.recovery):toEqual({ kind = "wipe", returnAnchorId = "gate", memberIds = { "a", "b", "c" } })
		end)
		it("recovers a whole connected roster wipe at the reached checkpoint and replays it once", function()
			local s = advance(begin("run.checkpoint"), 1, 4)
			local we = event(s, "wipe", "wipe.camp", nil, nil, { "b", "c", "a" })
			local w = go(s, we, 120)
			local replay = go(w.state, we, 130)
			expect(w.recovery):toEqual({ kind = "wipe", returnAnchorId = "campfire", memberIds = { "a", "b", "c" } })
			is(w.state.phaseIndex, 5, w.state.attempt, 2, replay.replayed, true, replay.state.attempt, 2)
		end)
		it("refuses a wipe whose roster is not exactly the connected members", function()
			local s = begin("run.partial")
			expect(why(s, event(s, "wipe", "wipe.partial", nil, nil, { "a", "b" }), 101)):toBe(R.wipeRosterMismatch)
		end)
		it("disconnects and reconnects a member at the injected clock and refuses a second reconnect", function()
			local s = begin("run.reconnect")
			local d = go(s, event(s, "disconnect", "lost.b", "b"), 101).state
			local b = go(d, event(d, "reconnect", "back.b", "b"), 102)
			local md, mb = member(d, "b"), member(b.state, "b")
			expect(b.recovery):toEqual({ kind = "reconnect", returnAnchorId = "gate", memberIds = { "b" } })
			is(md.connected, false, md.disconnectedAtSec, 101, md.departed, false, mb.connected, true)
			is(mb.disconnectedAtSec, nil)
			is(why(b.state, event(b.state, "reconnect", "twice", "b"), 103), R.alreadyConnected)
		end)
		it("admits a reconnect at the recovery window boundary and refuses it one second later", function()
			local s = begin("run.window")
			local lost = go(s, event(s, "disconnect", "lost.b", "b"), 101).state
			local be = event(lost, "reconnect", "boundary", "b")
			local b = go(lost, be, 401)
			local replay = go(b.state, be, 999)
			expect(replay.state):toEqual(b.state)
			is(why(lost, event(lost, "reconnect", "early", "b"), 100), R.invalidClock)
			is(why(lost, event(lost, "reconnect", "late", "b"), 402), R.recoveryWindowExpired)
			is(member(b.state, "b").connected, true, replay.replayed, true)
		end)
		it("requires an explicit leader departure and hands leadership to the next connected member", function()
			local s = begin("run.leader")
			local dep = go(s, event(s, "leader_departure", "left.a", "a"), 101)
			local ma = member(dep.state, "a")
			expect(dep.recovery):toEqual({
				kind = "leader_departure",
				returnAnchorId = "gate",
				memberIds = { "b", "c" },
			})
			is(why(s, event(s, "disconnect", "lost.a", "a"), 101), R.leaderDepartureRequired, dep.state.leaderId, "b")
			is(ma.connected, false, ma.disconnectedAtSec, 101, ma.departed, true)
			expect(why(dep.state, event(dep.state, "reconnect", "back.a", "a"), 102)):toBe(R.memberDeparted)
		end)
		it("refuses a leader departure when no connected successor remains", function()
			local s = begin("run.alone")
			for _, id in { "b", "c" } do
				s = go(s, event(s, "disconnect", "lost." .. id, id), 101 + s.revision).state
			end
			expect(why(s, event(s, "leader_departure", "left.a", "a"), 120)):toBe(R.noConnectedSuccessor)
		end)
		it("returns a member who reconnects after completion to the route's exit", function()
			local s = begin("run.exit")
			s = advance(go(s, event(s, "disconnect", "lost.c", "c"), 101).state, 1, 5)
			local record = go(s, event(s, "reconnect", "back.c", "c"), 130).recovery
			expect(record):toEqual({ kind = "reconnect", returnAnchorId = "exit", memberIds = { "c" } })
		end)
		it("refuses every event after completion except a member reconnect", function()
			local s = advance(begin("run.done"), 1, 5)
			expect(why(s, event(s, "wipe", "wipe.done", nil, nil, { "a", "b", "c" }), 130)):toBe(R.runNotActive)
		end)
		it("refuses unknown event fields and malformed persisted state instead of repairing it", function()
			local s = begin("run.malformed")
			local extra = event(s, "complete_phase", "extra", nil, "approach")
			extra.extra = true
			local function corrupt(mode: number, kind: string, mId: string?): string
				local c, ms = table.clone(s), {}
				for i, e in s.members do
					ms[i] = table.clone(e)
				end
				c.members = ms
				if mode == 1 then
					c.revision += 1
				elseif mode == 2 then
					c.members[2].disconnectedAtSec = 100
				else
					c.members[2].connected = false
				end
				local raw = event(c, kind, "c." .. mode, mId, if mId then nil else "approach")
				return why(c, raw, 101)
			end
			is(why(s, extra, 101), R.invalidEvent, corrupt(1, "complete_phase"), R.invalidState)
			is(corrupt(2, "disconnect", "b"), R.invalidState, corrupt(3, "reconnect", "b"), R.invalidState)
		end)
	end)
	describe("run progress and claims", function()
		it("replays accepted phases and refuses conflicts without progressing the caller", function()
			local s = start()
			local e = event(s, "complete_phase", "phase", nil, "first")
			local n = ok(Core.transition(package, s, e, 1))
			local replay = ok(Core.transition(package, n.state, e, 2))
			e.phaseId = "last"
			is(n.state.checkpointId, "rest", s.phaseIndex, 1, replay.replayed, true, replay.state.revision, 2)
			is(bad(Core.transition(package, n.state, e, 2)).reason, "receipt_conflict")
			expect(
				ok(Core.transition(package, n.state, event(n.state, "complete_phase", "end", nil, "last"), 3)).state.status
			):toBe("completed")
		end)
		it("keeps a disconnected seat through its recovery window and admits replacement after expiry", function()
			local s =
				ok(Core.transition(package, start(), event(start(), "complete_phase", "phase", nil, "first"), 1)).state
			local d = ok(Core.transition(package, s, event(s, "disconnect", "lost", "b"), 2)).state
			local request =
				{ kind = "replace", eventId = "replace", expectedRevision = 3, memberId = "b", replacementId = "c" }
			is(bad(Core.transition(package, d, request, 12)).reason, "replacement_seat_reserved")
			expect(ok(Core.transition(package, d, request, 13)).state.members[2].id):toBe("c")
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
			local taken = assert(Claim.claimTransform("server", "job-b", 11)(held))
			local advS = table.clone(start())
			advS.revision = 2
			local w = assert(Claim.writeThroughTransform("run", advS, "job-b", 12)(taken))
			is(Claim.claimTransform("server", "job-b", 10)(held), nil)
			is(Claim.renewTransform("run", "job-a", 11)(taken), nil)
			is(Claim.writeThroughTransform("run", start(), "job-b", 11)(taken), nil, w.stateRevision, 2)
			is(taken.stateRevision, 1)
			expect(Claim.claimTransform("other", "job-b", 12)(w)):toBeNil()
		end)
	end)
end
