--!strict

local Core = require("../../core/social/warband")
local PartyTypes = require("../../core/social/membership")
local RecordTypes = require("../social-records")

export type PartyResult = { read ok: boolean, read found: boolean?, read party: Party?, read reason: string? }
export type Dependencies = {
	records: Records?,
	membership: (string) -> unknown,
	readParty: (string) -> PartyResult,
	clock: () -> number,
	nameFor: (number) -> string?,
	objectiveAllowed: (number, string, string) -> boolean,
	inviteAllowed: (number, number) -> boolean,
}
export type Config = {
	read unitOf: (State, string) -> Core.Unit?,
	read command: (State, string) -> boolean,
	read maxParties: number,
	read requestTtlSec: number,
	read rallyZone: string,
	read warbandId: (string, number, number) -> string,
	read memberFallback: (number) -> string,
}

type Party = PartyTypes.State
type State = Core.State
type Records = RecordTypes.Service
type Beacon = { leaderUserId: number, leaderName: string, objectiveId: string }
type Request = { leaderUserId: number, objectiveId: string, expiresAtSec: number }

local function byLeader(left: Beacon, right: Beacon): boolean
	return left.leaderUserId < right.leaderUserId
end

return function(deps: Dependencies, config: Config, actorParty: (number) -> Party?)
	local requests: { [string]: { [string]: Request } } = {}

	local function ask(party: Party, host: State, userId: number, objectiveId: string): boolean
		local rows = requests[host.warbandId] or {}
		requests[host.warbandId] = rows
		local prior = rows[party.partyId]
		if prior ~= nil and prior.expiresAtSec > deps.clock() then
			prior.objectiveId = objectiveId
			return true
		end
		local count = 0
		for _, request in rows do
			count += if request.expiresAtSec > deps.clock() then 1 else 0
		end
		if count >= config.maxParties then
			return false
		end
		rows[party.partyId] =
			{ leaderUserId = userId, objectiveId = objectiveId, expiresAtSec = deps.clock() + config.requestTtlSec }
		return true
	end

	local function answered(warbandId: string, partyId: string)
		local rows = requests[warbandId]
		if rows ~= nil then
			rows[partyId] = nil
		end
	end

	local function prune()
		for bandId, rows in requests do
			for partyId, request in rows do
				local field = actorParty(request.leaderUserId)
				if
					request.expiresAtSec <= deps.clock()
					or field == nil
					or field.partyId ~= partyId
					or field.leaderId ~= tostring(request.leaderUserId)
				then
					rows[partyId] = nil
				end
			end
			if next(rows) == nil then
				requests[bandId] = nil
			end
		end
	end

	local function advertise(into: { Beacon }, userId: number, leader: number, objectiveId: string, zoneId: string?)
		if
			not deps.inviteAllowed(userId, leader)
			or (zoneId ~= nil and not deps.objectiveAllowed(userId, objectiveId, zoneId))
		then
			return
		end
		local leaderName = deps.nameFor(leader)
		if leaderName ~= nil then
			table.insert(into, { leaderUserId = leader, leaderName = leaderName, objectiveId = objectiveId })
		end
	end

	local function rallies(userId: number, realmId: string, bands: { [string]: State }): { Beacon }
		local found: { Beacon } = {}
		local seen: { [string]: boolean } = {}
		for _, host in bands do
			local objectiveId = host.rallyObjectiveId
			if
				not seen[host.warbandId]
				and host.realmId == realmId
				and objectiveId ~= nil
				and #host.units < config.maxParties
			then
				seen[host.warbandId] = true
				local commander = if host.commanderPartyId ~= nil then deps.readParty(host.commanderPartyId) else nil
				local party = if commander ~= nil and commander.ok then commander.party else nil
				local leader = if party ~= nil then tonumber(party.leaderId) else nil
				if leader ~= nil then
					advertise(found, userId, leader, objectiveId, config.rallyZone)
				end
			end
		end
		table.sort(found, byLeader)
		return found
	end

	local function asked(userId: number, warbandId: string): { Beacon }
		local found: { Beacon } = {}
		for _, request in requests[warbandId] or {} do
			advertise(found, userId, request.leaderUserId, request.objectiveId)
		end
		table.sort(found, byLeader)
		return found
	end

	return { ask = ask, answered = answered, prune = prune, rallies = rallies, asked = asked }
end
