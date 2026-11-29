--!strict
local Bdd = require("@verify/src/bdd")
local PartyRun = require("./party-run")
local Run = require("../core/quest/run")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Seat = { userId: number, characterId: string | false, role: string }
type Ready = { members: { Seat }, leaderUserId: number }
type Member = { id: string, role: string }
type Acceptance = { requestId: string, runId: string, leaderId: string, members: { Member }, fingerprint: string }
type Record = { characterId: string, role: string }
type Extension = { completions: number }
type Projection = {
	kind: PartyRun.ViewKind,
	userId: number,
	feedbackId: string?,
	reason: string?,
	phaseIndex: number?,
	seats: number?,
	leaderUserId: number?,
}
type World = {
	now: number,
	party: { number },
	leader: number,
	records: { [number]: Record },
	published: { [number]: Projection },
	recovered: { { characters: { string }, anchor: string, feedback: string } },
	safe: boolean,
	refuseReplacement: boolean,
	duringReplacement: (() -> ())?,
	hold: string?,
	pending: boolean,
	ledger: PartyRun.Ledger<Acceptance, Member>,
	journey: PartyRun.Journey<Ready, Projection, Extension>,
}

local package: Run.Package = {
	id = "delve",
	entryId = "gate",
	returnId = "exit",
	recoveryWindowSec = 60,
	group = { minPlayers = 2, maxPlayers = 4 },
	phases = {
		{ id = "approach", kind = "traversal", contentId = "path" },
		{ id = "camp", kind = "checkpoint", contentId = "campfire" },
		{ id = "guardian", kind = "boss", contentId = "warden" },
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
		return state.checkpointId == nil or (state.checkpointId == "campfire" and state.phaseIndex >= 3)
	end,
	wipePhase = function(_, state)
		return state.phaseIndex
	end,
	replacementAllowed = function(_, state)
		return state.status == "active" and state.checkpointId ~= nil
	end,
	maxMembers = 4,
})

local function fingerprint(runId: string, leaderId: string, members: { Member }): string
	local rows: { string } = {}
	for _, member in members do
		rows[#rows + 1] = member.id .. "|" .. member.role
	end
	table.sort(rows)
	return runId .. "/" .. leaderId .. "/" .. table.concat(rows, ",")
end

local function admitRequest(value: unknown): (Acceptance?, string?)
	local request = Value.raw(value)
	local rawMembers = if request ~= nil then Value.raw(request.members) else nil
	if
		request == nil
		or rawMembers == nil
		or type(request.requestId) ~= "string"
		or type(request.runId) ~= "string"
		or type(request.leaderId) ~= "string"
	then
		return nil, "invalid_request"
	end
	local members: { Member } = {}
	local seen: { [string]: boolean } = {}
	for _, raw in rawMembers do
		local member = Value.raw(raw)
		if member == nil or type(member.id) ~= "string" or type(member.role) ~= "string" or seen[member.id] then
			return nil, "invalid_request"
		end
		seen[member.id] = true
		members[#members + 1] = { id = member.id, role = member.role }
	end
	if #members < package.group.minPlayers then
		return nil, "group_too_small"
	end
	if not seen[request.leaderId] then
		return nil, "unknown_leader"
	end
	table.sort(members, function(left: Member, right: Member): boolean
		return left.id < right.id
	end)
	return {
		requestId = request.requestId,
		runId = request.runId,
		leaderId = request.leaderId,
		members = members,
		fingerprint = fingerprint(request.runId, request.leaderId, members),
	},
		nil
end

local function character(userId: number): string
	return "character." .. userId
end

local function world(count: number): World
	local ledgerConfig: PartyRun.LedgerConfig<Acceptance, Member> = {
		core = Core,
		package = package,
		recoveryWindowSec = package.recoveryWindowSec,
		instanced = true,
		admit = admitRequest,
		identity = function(acceptance: Acceptance): PartyRun.Identity
			local ids: { string } = {}
			for _, member in acceptance.members do
				ids[#ids + 1] = member.id
			end
			return {
				requestId = acceptance.requestId,
				runId = acceptance.runId,
				leaderId = acceptance.leaderId,
				fingerprint = acceptance.fingerprint,
				memberIds = ids,
			}
		end,
		memberId = function(member: Member): string
			return member.id
		end,
		substitute = function(acceptance: Acceptance, priorId: string, member: Member, leaderId: string)
			local members: { Member } = {}
			for _, current in acceptance.members do
				members[#members + 1] = if current.id == priorId then member else current
			end
			return admitRequest({
				requestId = acceptance.requestId,
				runId = acceptance.runId,
				leaderId = leaderId,
				members = members,
			})
		end,
	}
	local ledger = assert(PartyRun.ledger(ledgerConfig))
	local state: World
	local party: { number } = {}
	local records: { [number]: Record } = {}
	for userId = 1, count do
		table.insert(party, userId)
		records[userId] = { characterId = character(userId), role = if userId == 1 then "guard" else "scout" }
	end
	local function seatsFor(records: { [number]: Record }): { Seat }
		local seats: { Seat } = {}
		for _, userId in state.party do
			local record = records[userId]
			seats[#seats + 1] = {
				userId = userId,
				characterId = if record ~= nil then record.characterId else false,
				role = if record ~= nil then record.role else "none",
			}
		end
		return seats
	end
	local config: PartyRun.JourneyConfig<Record, Seat, Ready, Projection, Extension, Acceptance, Member> = {
		ledger = ledger,
		returnId = package.returnId,
		recoveryWindowSec = package.recoveryWindowSec,
		instanced = true,
		phaseIds = { "approach", "camp", "guardian" },
		runPrefix = "delve",
		party = function(_userId: number): PartyRun.PartyProjection
			local members: { PartyRun.PartyMember } = {}
			for _, userId in state.party do
				members[#members + 1] = { userId = userId, displayName = "member " .. userId, present = true }
			end
			return { party = { partyId = "party", leaderUserId = state.leader, members = members } }
		end,
		recordFor = function(userId: number): Record?
			return state.records[userId]
		end,
		seat = {
			user = function(seat: Seat): number
				return seat.userId
			end,
			character = function(seat: Seat): string?
				return if type(seat.characterId) == "string" then seat.characterId else nil
			end,
		},
		members = function(ready: Ready): { Seat }
			return ready.members
		end,
		readiness = function(seats: { Seat }, leaderUserId: number): Ready
			return { members = seats, leaderUserId = leaderUserId }
		end,
		readRows = function(value: unknown): { Seat }?
			local rows = Value.raw(value)
			if rows == nil then
				return nil
			end
			local seats: { Seat } = {}
			for _, raw in rows do
				local row = Value.raw(raw)
				if row == nil or type(row.userId) ~= "number" or type(row.role) ~= "string" then
					return nil
				end
				local id = row.characterId
				if id ~= false and type(id) ~= "string" then
					return nil
				end
				seats[#seats + 1] = { userId = row.userId, characterId = id, role = row.role }
			end
			return seats
		end,
		admit = function(
			authorityUserId: number,
			projection: PartyRun.PartyProjection,
			records: { [number]: Record },
			requestId: string,
			runId: string,
			_selection: unknown?
		): PartyRun.Admission<Ready>
			local party = projection.party
			local ready: Ready = { members = seatsFor(records), leaderUserId = authorityUserId }
			if type(party) ~= "table" or party.leaderUserId ~= authorityUserId then
				return { ok = false, reason = "leader_required", readiness = ready }
			end
			if #ready.members < package.group.minPlayers then
				return { ok = false, reason = "group_too_small", readiness = ready }
			end
			local members: { Member } = {}
			for _, seat in ready.members do
				if type(seat.characterId) ~= "string" then
					return { ok = false, reason = "character_required", readiness = ready }
				end
				members[#members + 1] = { id = seat.characterId, role = seat.role }
			end
			return {
				ok = true,
				readiness = ready,
				runId = runId,
				request = {
					requestId = requestId,
					runId = runId,
					leaderId = records[authorityUserId].characterId,
					members = members,
				},
			}
		end,
		replacement = function(userId: number, record: Record): PartyRun.Replacement<Member, Seat>
			if record.role == "none" then
				return { ok = false, reason = "role_required" }
			end
			return {
				ok = true,
				member = { id = record.characterId, role = record.role },
				row = { userId = userId, characterId = record.characterId, role = record.role },
			}
		end,
		project = function(view: PartyRun.View<Ready, Seat, Extension>): Projection
			return {
				kind = view.kind,
				userId = view.userId,
				feedbackId = view.feedbackId,
				reason = view.reason,
				phaseIndex = if view.state ~= nil then view.state.phaseIndex else nil,
				seats = if view.seats ~= nil then #view.seats else nil,
				leaderUserId = view.leaderUserId,
			}
		end,
		publish = function(userId: number, projection: Projection)
			state.published[userId] = projection
		end,
		recover = function(characters: { string }, anchor: string, feedback: string)
			table.insert(state.recovered, { characters = characters, anchor = anchor, feedback = feedback })
		end,
		clock = function(): number
			return state.now
		end,
		extension = function(): Extension
			return { completions = 0 }
		end,
		replacementSafe = function(_runId: string): boolean
			return state.safe
		end,
		commitReplacement = function(): boolean
			local during = state.duringReplacement
			if during ~= nil then
				during()
			end
			return not state.refuseReplacement
		end,
		beforeComplete = function(_run, _state, _phaseId: string, _outcomeId: string): PartyRun.Refused?
			local hold = state.hold
			return if hold ~= nil then { ok = false, reason = hold } else nil
		end,
		completed = function(run)
			run.extension.completions += 1
		end,
		pending = function(_run): boolean
			return state.pending
		end,
	}
	local built: World = {
		now = 100,
		party = party,
		leader = 1,
		records = records,
		published = {},
		recovered = {},
		safe = false,
		refuseReplacement = false,
		pending = false,
		ledger = ledger,
		journey = assert(PartyRun.journey(config)),
	}
	state = built
	return built
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function request(runId: string, members: { string }): { [string]: unknown }
		local rows: { { id: string, role: string } } = {}
		for _, id in members do
			rows[#rows + 1] = { id = id, role = "scout" }
		end
		return { requestId = "request." .. runId, runId = runId, leaderId = members[1], members = rows }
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
			local changed = ledger.accept(request("run", { "a", "c" }))
			expect(changed.ok):toBe(false)
			expect(if changed.ok then nil else changed.reason):toBe("acceptance_conflict")
			local invalid = ledger.accept({ requestId = "x" })
			expect(if invalid.ok then nil else invalid.reason):toBe("invalid_request")
		end)

		it("enters only accepted runs and refuses transitions for runs it never entered", function()
			local ledger = world(2).ledger
			expect(ledger.enter("missing", "enter", 1).ok):toBe(false)
			expect(ledger.transition("missing", { kind = "wipe" }, 1).ok):toBe(false)
			assert(ledger.accept(request("run", { "a", "b" })).ok)
			local entered = ledger.enter("run", "enter", 1)
			assert(entered.ok)
			expect(entered.state.leaderId):toBe("a")
			expect(ledger.runState("run")):toBe(entered.state)
		end)

		it("restores a saved run, keeps a newer revision it already holds and refuses a mismatched state", function()
			local source = world(2).ledger
			assert(source.accept(request("run", { "a", "b" })).ok)
			local entered = source.enter("run", "enter", 1)
			assert(entered.ok)
			local advanced = source.transition(
				"run",
				{
					kind = "complete_phase",
					eventId = "p1",
					expectedRevision = entered.state.revision,
					phaseId = "approach",
				},
				2
			)
			assert(advanced.ok)
			local target = world(2).ledger
			local restored = target.restore(request("run", { "a", "b" }), advanced.state)
			assert(restored.ok)
			expect(restored.replayed):toBe(false)
			expect(target.runState("run")):toEqual(advanced.state)
			local older = target.restore(request("run", { "a", "b" }), entered.state)
			assert(older.ok)
			expect(older.replayed):toBe(true)
			expect(target.runState("run")):toEqual(advanced.state)
			local mismatched = target.restore(request("other", { "a", "b" }), advanced.state)
			expect(if mismatched.ok then nil else mismatched.reason):toBe("invalid_request")
		end)

		it("retires only completed runs once every disconnected seat's recovery window has passed", function()
			local ledger = world(2).ledger
			assert(ledger.accept(request("run", { "a", "b" })).ok)
			local state = assert(ledger.enter("run", "enter", 1).state)
			local retired = ledger.retire("run", 2)
			expect(if retired.ok then nil else retired.reason):toBe("run_not_settled")
			local disconnected = ledger.transition(
				"run",
				{ kind = "disconnect", eventId = "d", expectedRevision = state.revision, memberId = "b" },
				2
			)
			assert(disconnected.ok)
			state = disconnected.state
			for index, phase in package.phases do
				local result = ledger.transition(
					"run",
					{
						kind = "complete_phase",
						eventId = "p" .. index,
						expectedRevision = state.revision,
						phaseId = phase.id,
					},
					3
				)
				assert(result.ok)
				state = result.state
			end
			local reserved = ledger.retire("run", 2 + package.recoveryWindowSec)
			expect(if reserved.ok then nil else reserved.reason):toBe("reconnect_reserved")
			local backwards = ledger.retire("run", 1)
			expect(if backwards.ok then nil else backwards.reason):toBe("clock_invalid")
			expect(ledger.retire("run", 3 + package.recoveryWindowSec)):toEqual({ ok = true, replayed = false })
			expect(ledger.runState("run")):toBeNil()
			expect(ledger.acceptance("run")):toBeNil()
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

	describe("party run journey admission", function()
		it("starts one run for the admitted party and refuses a second start from any member", function()
			local w, runId = begin(3)
			expect(string.sub(runId, 1, 6)):toBe("delve:")
			expect(w.journey.openRunIds()):toEqual({ runId })
			expect(w.journey.memberUserIds(runId)):toEqual({ 1, 2, 3 })
			for userId = 1, 3 do
				expect(assert(w.published[userId]).feedbackId):toBe("journey_started")
			end
			local again = w.journey.start(2)
			expect(if again.ok then nil else again.reason):toBe("run_already_active")
		end)

		it("publishes the admission refusal to the requester and opens no run", function()
			local w = world(3)
			local refused = w.journey.start(2)
			expect(if refused.ok then nil else refused.reason):toBe("leader_required")
			expect(assert(w.published[2]).kind):toBe("refused")
			expect(w.journey.openRunIds()):toEqual({})
			local preview = w.journey.readiness(2)
			expect(preview.kind):toBe("ready")
			expect(preview.reason):toBeNil()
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
			expect(after.phaseIndex):toBe(before.phaseIndex)
			expect(after.checkpointId):toBe("campfire")
			expect(w.recovered[#w.recovered].feedback):toBe("party_wiped")
			expect(#w.recovered[#w.recovered].characters):toBe(3)
			expect(assert(w.published[3]).feedbackId):toBe("party_wiped")
		end)

		it("lets one member depart while the rest continue, and stops projecting to them", function()
			local w, runId = begin(3)
			expect(w.journey.depart(3).ok):toBe(true)
			expect(w.journey.runForUser(3)):toBeNil()
			expect(w.recovered[#w.recovered]):toEqual({
				characters = { "character.3" },
				anchor = "exit",
				feedback = "member_departed",
			})
			advance(w, runId, 1)
			expect(assert(w.published[3]).feedbackId):toBe("member_departed")
			expect(assert(w.published[2]).feedbackId):toBe("phase_completed")
			expect(w.journey.activeUserIds(runId)):toEqual({ 1, 2 })
		end)

		it("passes leadership to the next connected member when the leader disconnects or departs", function()
			local w, runId = begin(3)
			expect(w.journey.disconnect(1).ok):toBe(true)
			expect(assert(w.ledger.runState(runId)).leaderId):toBe("character.2")
			expect(w.journey.runForUser(1)):toBeNil()
			expect(assert(w.published[2]).feedbackId):toBe("leader_departed")
			expect(assert(w.published[1]).feedbackId):toBe("member_departed")
			local rejoin = w.journey.reconnect(1)
			expect(if rejoin.ok then nil else rejoin.reason):toBe("run_not_active")
			expect(w.journey.openRunIds()):toEqual({ runId })
		end)

		it("closes the run and returns the remaining members when the last leader leaves", function()
			local w = begin(2)
			expect(w.journey.depart(2).ok):toBe(true)
			expect(w.journey.depart(1)):toEqual({ ok = true, closed = true })
			expect(w.journey.openRunIds()):toEqual({})
			expect(w.recovered[#w.recovered].feedback):toBe("journey_left")
			expect(w.recovered[#w.recovered].characters):toEqual({ "character.1" })
		end)

		it("keeps a disconnected seat through the recovery window and departs it once the window lapses", function()
			local w, runId = begin(3)
			expect(w.journey.disconnect(3).ok):toBe(true)
			expect(w.journey.activeUserIds(runId)):toEqual({ 1, 2 })
			w.now += package.recoveryWindowSec
			w.journey.expireLapsed(runId)
			expect(w.journey.runForUser(3) ~= nil):toBe(true)
			expect(w.journey.reconnect(3).ok):toBe(true)
			expect(w.recovered[#w.recovered].feedback):toBe("member_rejoined")
			expect(w.journey.disconnect(3).ok):toBe(true)
			w.now += package.recoveryWindowSec + 1
			advance(w, runId, 1)
			expect(w.journey.runForUser(3)):toBeNil()
			expect(w.recovered[#w.recovered - 0].feedback):toBe("member_departed")
			local late = w.journey.reconnect(3)
			expect(if late.ok then nil else late.reason):toBe("run_not_active")
		end)

		it("keeps a disconnected member who left the party and departs a connected one who left", function()
			local w, runId = begin(4)
			expect(w.journey.disconnect(3).ok):toBe(true)
			w.party = { 1, 2 }
			expect(w.journey.verifyParty(3)):toBe(true)
			expect(w.journey.verifyParty(4)):toBe(false)
			expect(w.journey.runForUser(4)):toBeNil()
			expect(w.journey.verifyParty(1)):toBe(true)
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
			local held = w.journey.observeWorldOutcome(runId, "guardian", runId .. ":3")
			expect(if held.ok then nil else held.reason):toBe("settlement_pending")
			expect(assert(w.ledger.runState(runId)).status):toBe("active")
			expect(assert(w.published[1]).feedbackId):toBe("settlement_pending")
			w.hold = nil
			advance(w, runId, 3)
			local run = assert(w.journey.runs()[1])
			expect(run.closed):toBe(true)
			expect(run.extension.completions):toBe(1)
			expect(w.journey.runForUser(1)):toBeNil()
			expect(assert(w.published[2]).feedbackId):toBe("journey_completed")
			local after = w.journey.observeWorldOutcome(runId, "guardian", "again")
			expect(if after.ok then nil else after.reason):toBe("run_not_active")
		end)

		it("refuses an outcome for a phase other than the current one", function()
			local w, runId = begin(2)
			local wrong = w.journey.observeWorldOutcome(runId, "camp", "early")
			expect(if wrong.ok then nil else wrong.reason):toBe("phase_conflict")
		end)

		it("retires finished runs only after the host reports nothing pending", function()
			local w, runId = begin(2)
			expect(w.journey.retireSettled()):toBe(0)
			for index = 1, 3 do
				advance(w, runId, index)
			end
			w.pending = true
			expect(w.journey.retireSettled()):toBe(0)
			expect(w.ledger.runState(runId) ~= nil):toBe(true)
			w.pending = false
			expect(w.journey.retireSettled()):toBe(1)
			expect(w.ledger.runState(runId)):toBeNil()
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
			w.records[4] = { characterId = character(4), role = "scout" }
			advance(w, runId, 1)
			advance(w, runId, 2)
			expect(w.journey.disconnect(3).ok):toBe(true)
			table.insert(w.party, 4)
			return w, runId
		end

		it("replaces a lapsed seat only for the leader at a safe checkpoint with a grouped newcomer", function()
			local w, runId = lapsed()
			local function reason(result: PartyRun.ReplacementResult): string?
				return if result.ok then nil else result.reason
			end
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
			expect(w.journey.runForUser(3)):toBeNil()
			expect(w.journey.runForUser(4) ~= nil):toBe(true)
			expect(w.recovered[#w.recovered]):toEqual({
				characters = { "character.4" },
				anchor = "campfire",
				feedback = "member_replaced",
			})
			local ids: { string } = {}
			for _, member in assert(w.ledger.acceptance(runId)).members do
				ids[#ids + 1] = member.id
			end
			expect(ids):toEqual({ "character.1", "character.2", "character.4" })
		end)

		it("keeps the original seat when the host refuses and drains member events queued meanwhile", function()
			local w, runId = lapsed()
			w.safe = true
			w.now += package.recoveryWindowSec + 1
			w.refuseReplacement = true
			w.duringReplacement = function()
				local blocked = w.journey.observeWorldOutcome(runId, "guardian", "during")
				expect(if blocked.ok then nil else blocked.reason):toBe("replacement_pending")
				expect(w.journey.disconnect(2)):toEqual({ ok = true, pending = true })
			end
			local refused = w.journey.replace(1, 4, "character.3")
			expect(if refused.ok then nil else refused.reason):toBe("replacement_lease_refused")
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
			expect(w.journey.disconnect(3).ok):toBe(true)
			expect(w.journey.depart(4).ok):toBe(true)
			expect(w.journey.release(runId)):toBe(true)
			expect(w.journey.runForUser(1)):toBeNil()
			local rows = table.clone(original.readiness.members)
			rows[2] = { userId = 2, characterId = false, role = "scout" }
			local snapshot = { runId = runId, partyId = original.partyId, leaderUserId = 1, rows = rows }
			expect(w.journey.restore(snapshot)):toEqual({ ok = true, replayed = false })
			local run = assert(w.journey.runForUser(1))
			expect(run.rejoinable[3]):toBe(true)
			expect(run.rejoinable[2]):toBeNil()
			expect(w.journey.runForUser(4)):toBeNil()
			expect(w.journey.restore(snapshot)):toEqual({ ok = true, replayed = true })
			expect(w.journey.release(runId)):toBe(true)
			local malformed = { runId = runId, partyId = original.partyId, leaderUserId = 1, rows = { 17 } }
			expect(w.journey.restore(malformed)):toEqual({ ok = false, reason = "restore_invalid" })
			expect(w.journey.runForUser(1)):toBeNil()
			expect(w.journey.restore({ runId = "missing", partyId = "p", leaderUserId = 1, rows = {} })):toEqual({
				ok = false,
				reason = "run_not_active",
			})
		end)
	end)
end
