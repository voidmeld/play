--!strict

local PartyRun = require("@play/src/roblox/party-run")
local Run = require("@play/src/core/quest/run")
local Value = require("@play/src/kernel/value")

local Ports = require("../../tools/fixtures/ports")

type Record = { characterId: string }
type Seat = { userId: number, characterId: string }
type Ready = { members: { Seat } }
type Member = { id: string }
type Acceptance = { requestId: string, runId: string, leaderId: string, members: { Member } }
type Projection = { kind: PartyRun.ViewKind, feedbackId: string?, reason: string? }
type Host = {
	now: number,
	leader: number,
	records: { [number]: Record },
	published: { [number]: Projection },
	moved: { string },
}

local package: Run.Package = {
	id = "vault",
	entryId = "hall",
	returnId = "courtyard",
	recoveryWindowSec = 60,
	group = { minPlayers = 2, maxPlayers = 4 },
	phases = { { id = "warden", kind = "boss", contentId = "warden" } },
}
local core = Run.run({
	describe = function(value: Run.Package): Run.Package
		return value
	end,
	readPackage = function(value: unknown): Run.Package?
		return if value == package then package else nil
	end,
	validCheckpoint = function(_, state: Run.RunState): boolean
		return state.checkpointId == nil
	end,
	wipePhase = function(_, state: Run.RunState): number
		return state.phaseIndex
	end,
	replacementAllowed = Ports.always(false),
	maxMembers = package.group.maxPlayers,
})

local function admitRequest(value: unknown): (Acceptance?, string?)
	local request = Value.raw(value)
	local rows = if request ~= nil then Value.raw(request.members) else nil
	if
		request == nil
		or rows == nil
		or type(request.requestId) ~= "string"
		or type(request.runId) ~= "string"
		or type(request.leaderId) ~= "string"
	then
		return nil, "invalid_request"
	end
	local members: { Member } = {}
	for _, raw in rows do
		local row = Value.raw(raw)
		if row == nil or type(row.id) ~= "string" then
			return nil, "invalid_request"
		end
		members[#members + 1] = { id = row.id }
	end
	return { requestId = request.requestId, runId = request.runId, leaderId = request.leaderId, members = members }, nil
end

local function identity(acceptance: Acceptance): PartyRun.Identity
	local ids: { string } = {}
	for _, member in acceptance.members do
		ids[#ids + 1] = member.id
	end
	return {
		requestId = acceptance.requestId,
		runId = acceptance.runId,
		leaderId = acceptance.leaderId,
		fingerprint = acceptance.runId .. "/" .. acceptance.leaderId .. "/" .. table.concat(ids, ","),
		memberIds = ids,
	}
end

local function memberId(member: Member): string
	return member.id
end

local function substitute(): (Acceptance?, string?)
	return nil, "replacement_unavailable"
end

local function ports(
	ledger: PartyRun.Ledger<Acceptance, Member>,
	host: Host
): PartyRun.JourneyConfig<Record, Seat, Ready, Projection, {}, Acceptance, Member>
	local function partyOf(): PartyRun.PartyProjection
		local members: { PartyRun.PartyMember } = {}
		for userId in host.records do
			members[#members + 1] = { userId = userId, displayName = "player-" .. userId, present = true }
		end
		return { party = { partyId = "party-1", leaderUserId = host.leader, members = members } }
	end
	return {
		ledger = ledger,
		returnId = package.returnId,
		recoveryWindowSec = package.recoveryWindowSec,
		instanced = true,
		phaseIds = { "warden" },
		runPrefix = package.id,
		party = partyOf,
		recordFor = function(userId: number): Record?
			return host.records[userId]
		end,
		seat = {
			user = function(seat: Seat): number
				return seat.userId
			end,
			character = function(seat: Seat): string?
				return seat.characterId
			end,
		},
		members = function(ready: Ready): { Seat }
			return ready.members
		end,
		readiness = function(seats: { Seat }): Ready
			return { members = seats }
		end,
		readRows = Ports.none,
		admit = function(
			authorityUserId: number,
			_projection: PartyRun.PartyProjection,
			records: { [number]: Record },
			requestId: string,
			runId: string
		): PartyRun.Admission<Ready>
			local seats: { Seat } = {}
			local members: { Member } = {}
			for userId, record in records do
				seats[#seats + 1] = { userId = userId, characterId = record.characterId }
				members[#members + 1] = { id = record.characterId }
			end
			if authorityUserId ~= host.leader then
				return { ok = false, reason = "leader_required", readiness = { members = seats } }
			end
			return {
				ok = true,
				readiness = { members = seats },
				runId = runId,
				request = {
					requestId = requestId,
					runId = runId,
					leaderId = records[authorityUserId].characterId,
					members = members,
				},
			}
		end,
		replacement = function(): PartyRun.Replacement<Member, Seat>
			return { ok = false, reason = "replacement_unavailable" }
		end,
		project = function(view: PartyRun.View<Ready, Seat, {}>): Projection
			return { kind = view.kind, feedbackId = view.feedbackId, reason = view.reason }
		end,
		publish = function(userId: number, projection: Projection)
			host.published[userId] = projection
		end,
		recover = function(characters: { string })
			for _, characterId in characters do
				table.insert(host.moved, characterId)
			end
		end,
		clock = function(): number
			return host.now
		end,
		extension = function(): {}
			return {}
		end,
	}
end

local host: Host = {
	now = 100,
	leader = 1,
	records = { { characterId = "character-1" }, { characterId = "character-2" } },
	published = {},
	moved = {},
}

local ledger = assert(PartyRun.ledger({
	core = core,
	package = package,
	recoveryWindowSec = package.recoveryWindowSec,
	instanced = true,
	admit = admitRequest,
	identity = identity,
	memberId = memberId,
	substitute = substitute,
}))
local journey = assert(PartyRun.journey(ports(ledger, host)))
local started = journey.start(host.leader)
assert(started.ok and started.state.leaderId == "character-1")
local again = journey.start(2)
assert(not again.ok and again.reason == "run_already_active")

assert(#journey.memberUserIds(started.runId) == 2 and #journey.openRunIds() == 1)
assert(host.published[1].feedbackId == "journey_started" and host.published[2].feedbackId == "journey_started")
assert(assert(ledger.runState(started.runId)).status == "active" and #host.moved == 0)
