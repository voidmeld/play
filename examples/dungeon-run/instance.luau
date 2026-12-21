--!strict

local PartyRun = require("../../src/roblox/party-run")
local Run = require("../../src/core/quest/run")
local Value = require("../../src/kernel/value")

export type Record = { characterId: string, level: number }
export type Seat = { userId: number, characterId: string | false }
export type Ready = { members: { Seat }, leaderUserId: number }
export type Member = { id: string }
export type Acceptance = {
	requestId: string,
	runId: string,
	leaderId: string,
	members: { Member },
	fingerprint: string,
}
export type Extension = { settlements: number }
export type Projection = {
	kind: PartyRun.ViewKind,
	userId: number,
	feedbackId: string?,
	reason: string?,
	phaseIndex: number?,
	leaderUserId: number?,
}
export type Recovery = { characters: { string }, anchor: string, feedback: string }
export type Host = {
	now: number,
	party: () -> PartyRun.PartyProjection,
	records: { [number]: Record },
	published: { [number]: Projection },
	recovered: { Recovery },
	settle: (runId: string, phaseId: string) -> string?,
	owing: (runId: string) -> boolean,
}
export type Room = {
	kind: string,
	position: { x: number, z: number },
	waves: { { { placementId: string } } },
	adds: { atHealthFraction: number }?,
	addPlacements: { string },
}
export type Spawn = { placementId: string, instanceId: string, maxHp: number }
export type Ledger = PartyRun.Ledger<Acceptance, Member>
export type Journey = PartyRun.Journey<Ready, Projection, Extension>

local package: Run.Package = {
	id = "vault",
	entryId = "hall",
	returnId = "courtyard",
	recoveryWindowSec = 60,
	group = { minPlayers = 3, maxPlayers = 3 },
	phases = {
		{ id = "antechamber", kind = "encounter", contentId = "antechamber" },
		{ id = "landing", kind = "checkpoint", contentId = "landing" },
		{ id = "warden", kind = "boss", contentId = "warden" },
	},
}

local rooms: { Room } = {
	{
		kind = "encounter",
		position = { x = 0, z = 20 },
		waves = { { { placementId = "sentry-a" }, { placementId = "sentry-b" } }, { { placementId = "sentry-c" } } },
		addPlacements = {},
	},
	{ kind = "checkpoint", position = { x = 0, z = 60 }, waves = {}, addPlacements = {} },
	{
		kind = "boss",
		position = { x = 0, z = 100 },
		waves = { { { placementId = "warden" } } },
		adds = { atHealthFraction = 0.5 },
		addPlacements = { "warden-add" },
	},
}

local health: { [string]: number } = {
	["sentry-a"] = 60,
	["sentry-b"] = 60,
	["sentry-c"] = 80,
	warden = 600,
	["warden-add"] = 40,
}

local core = Run.run({
	describe = function(value: Run.Package): Run.Package
		return value
	end,
	readPackage = function(value: unknown): Run.Package?
		return if value == package then package else nil
	end,
	validCheckpoint = function(_, state: Run.RunState): boolean
		return state.checkpointId == nil or (state.checkpointId == "landing" and state.phaseIndex >= 3)
	end,
	wipePhase = function(_, state: Run.RunState): number
		return state.phaseIndex
	end,
	replacementAllowed = function(_, state: Run.RunState): boolean
		return state.status == "active" and state.checkpointId ~= nil
	end,
	maxMembers = package.group.maxPlayers,
})

local function spawnFor(tracker: Run.Tracker, placementId: string): Spawn
	return {
		placementId = placementId,
		instanceId = `{tracker.runId}/{tracker.attempt}/{placementId}`,
		maxHp = health[placementId],
	}
end

local waves: Run.WaveConfig<{ Room }, Room, Spawn> = {
	room = function(content: { Room }, index: number): Room?
		return content[index]
	end,
	describe = function(room: Room): Run.WaveRoom
		return { kind = room.kind, position = room.position, waves = room.waves, adds = room.adds }
	end,
	wave = function(room: Room, tracker: Run.Tracker, index: number): { Spawn }
		local spawns: { Spawn } = {}
		for _, placement in room.waves[index] do
			spawns[#spawns + 1] = spawnFor(tracker, placement.placementId)
		end
		return spawns
	end,
	adds = function(room: Room, tracker: Run.Tracker): { Spawn }
		local spawns: { Spawn } = {}
		for _, placementId in room.addPlacements do
			spawns[#spawns + 1] = spawnFor(tracker, placementId)
		end
		return spawns
	end,
	call = function(): Spawn?
		return nil
	end,
	ids = function(spawn: Spawn): (string, string)
		return spawn.placementId, spawn.instanceId
	end,
	isCall = function(): boolean
		return false
	end,
	isCallerSpawn = function(): boolean
		return false
	end,
	perCast = 1,
	liveCap = 4,
	checkpointRadius = 6,
}
local encounters = Run.encounters(waves)

local function fingerprint(runId: string, leaderId: string, members: { Member }): string
	local ids: { string } = {}
	for _, member in members do
		ids[#ids + 1] = member.id
	end
	table.sort(ids)
	return runId .. "/" .. leaderId .. "/" .. table.concat(ids, ",")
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
		if member == nil or type(member.id) ~= "string" or seen[member.id] then
			return nil, "invalid_request"
		end
		seen[member.id] = true
		members[#members + 1] = { id = member.id }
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

local function ledgerOver(): Ledger
	local config: PartyRun.LedgerConfig<Acceptance, Member> = {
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
			return admitRequest({
				requestId = acceptance.requestId,
				runId = acceptance.runId,
				leaderId = leaderId,
				members = members,
			})
		end,
	}
	return assert(PartyRun.ledger(config))
end

local function seatsFor(projection: PartyRun.PartyProjection, records: { [number]: Record }): { Seat }
	local seats: { Seat } = {}
	local party = projection.party
	if party then
		for _, member in party.members do
			local record = records[member.userId]
			seats[#seats + 1] = {
				userId = member.userId,
				characterId = if record ~= nil then record.characterId else false,
			}
		end
	end
	return seats
end

local function journeyOver(ledger: Ledger, host: Host): Journey
	local config: PartyRun.JourneyConfig<Record, Seat, Ready, Projection, Extension, Acceptance, Member> = {
		ledger = ledger,
		returnId = package.returnId,
		recoveryWindowSec = package.recoveryWindowSec,
		instanced = true,
		phaseIds = { "antechamber", "landing", "warden" },
		runPrefix = package.id,
		party = function(_userId: number): PartyRun.PartyProjection
			return host.party()
		end,
		recordFor = function(userId: number): Record?
			return host.records[userId]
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
				local id = if row ~= nil then row.characterId else nil
				if row == nil or type(row.userId) ~= "number" or (id ~= false and type(id) ~= "string") then
					return nil
				end
				seats[#seats + 1] = { userId = row.userId, characterId = id }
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
			local ready: Ready = { members = seatsFor(projection, records), leaderUserId = authorityUserId }
			if not party or party.leaderUserId ~= authorityUserId then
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
				members[#members + 1] = { id = seat.characterId }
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
				member = { id = record.characterId },
				row = { userId = userId, characterId = record.characterId },
			}
		end,
		project = function(view: PartyRun.View<Ready, Seat, Extension>): Projection
			return {
				kind = view.kind,
				userId = view.userId,
				feedbackId = view.feedbackId,
				reason = view.reason,
				phaseIndex = if view.state ~= nil then view.state.phaseIndex else nil,
				leaderUserId = view.leaderUserId,
			}
		end,
		publish = function(userId: number, projection: Projection)
			host.published[userId] = projection
		end,
		recover = function(characters: { string }, anchor: string, feedback: string)
			table.insert(host.recovered, { characters = characters, anchor = anchor, feedback = feedback })
		end,
		clock = function(): number
			return host.now
		end,
		extension = function(): Extension
			return { settlements = 0 }
		end,
		beforeComplete = function(run, _state, phaseId: string, _outcomeId: string): PartyRun.Refused?
			local held = host.settle(run.runId, phaseId)
			return if held ~= nil then { ok = false, reason = held } else nil
		end,
		completed = function(run)
			run.extension.settlements += 1
		end,
		pending = function(run): boolean
			return host.owing(run.runId)
		end,
	}
	return assert(PartyRun.journey(config))
end

return table.freeze({
	package = package,
	rooms = rooms,
	encounters = encounters,
	ledger = ledgerOver,
	journey = journeyOver,
})
