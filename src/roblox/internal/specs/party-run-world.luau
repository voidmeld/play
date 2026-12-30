--!strict

local PartyRun = require("../../party-run")
local Run = require("../../../core/quest/run")
local Value = require("../../../kernel/value")

type Seat = { userId: number, characterId: string | false, role: string }
type Ready = { members: { Seat }, leaderUserId: number }
export type Member = { id: string, role: string }
export type Acceptance =
	{ requestId: string, runId: string, leaderId: string, members: { Member }, fingerprint: string }
export type Record = { characterId: string, role: string }
type Extension = { completions: number }
export type Projection = {
	kind: PartyRun.ViewKind,
	userId: number,
	feedbackId: string?,
	reason: string?,
	phaseIndex: number?,
	seats: number?,
	leaderUserId: number?,
}
export type World = {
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
local core = Run.run({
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
	table.sort(members, function(left: Member, right: Member): boolean
		return left.id < right.id
	end)
	local parts = { request.runId, request.leaderId }
	for _, member in members do
		parts[#parts + 1] = member.id .. "|" .. member.role
	end
	local acceptance: Acceptance = {
		requestId = request.requestId,
		runId = request.runId,
		leaderId = request.leaderId,
		members = members,
		fingerprint = table.concat(parts, "/"),
	}
	return acceptance, nil
end

local function character(userId: number): string
	return "character." .. userId
end

local function world(count: number): World
	local ledgerConfig: PartyRun.LedgerConfig<Acceptance, Member> = {
		core = core,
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
			local requestId, runId = acceptance.requestId, acceptance.runId
			return admitRequest({ requestId = requestId, runId = runId, leaderId = leaderId, members = members })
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
	local config: PartyRun.JourneyConfig<Record, Seat, Ready, Projection, Extension, Acceptance, Member> = {
		ledger = ledger,
		returnId = package.returnId,
		recoveryWindowSec = package.recoveryWindowSec,
		instanced = true,
		phaseIds = { "approach", "camp", "guardian" },
		runPrefix = "delve",
		party = function(): PartyRun.PartyProjection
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
				return seat.characterId or nil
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
		admit = function(authorityUserId, projection, records, requestId, runId): PartyRun.Admission<Ready>
			local party = projection.party
			local ready: Ready = { members = {}, leaderUserId = authorityUserId }
			for _, userId in state.party do
				local record: Record | { characterId: false, role: string } = records[userId]
					or { characterId = false, role = "none" }
				table.insert(ready.members, { userId = userId, characterId = record.characterId, role = record.role })
			end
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
		replacementSafe = function(): boolean
			return state.safe
		end,
		commitReplacement = function(): boolean
			local during = state.duringReplacement
			if during ~= nil then
				during()
			end
			return not state.refuseReplacement
		end,
		beforeComplete = function(): PartyRun.Refused?
			local hold = state.hold
			return if hold ~= nil then { ok = false, reason = hold } else nil
		end,
		completed = function(run)
			run.extension.completions += 1
		end,
		pending = function(): boolean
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

return table.freeze({ package = package, character = character, world = world })
