--!strict

local Actions = require("./internal/social-party-actions")
local Ops = require("./internal/social-ops")
local PartyHost = require("./party")
local PartyTypes = require("../core/social/membership")
local Rally = require("../core/social/rally")
local Read = require("../core/internal/read")
local Roster = require("./internal/social-party-roster")
local Value = require("../kernel/value")

type PartyOutcome = PartyHost.PartyOutcome
export type Handle = Actions.Handle

export type Admission = { read ok: true, read partyId: string, read members: { number }, read reason: nil }
export type AdmissionOutcome = Admission | { read ok: false, read reason: string, read partyId: nil, read members: nil }
export type MembershipOutcome = { read ok: boolean, read partyId: unknown }
export type AdmissionParty = { read read: (unknown) -> PartyOutcome }

local function admission(
	readMembership: ((string) -> MembershipOutcome)?,
	party: AdmissionParty,
	soloId: (number) -> string
): (number) -> AdmissionOutcome
	return function(userId: number): AdmissionOutcome
		if type(userId) ~= "number" or userId < 1 or userId % 1 ~= 0 or readMembership == nil then
			return { ok = false, reason = "membership_unavailable" }
		end
		local read, membership = pcall(assert(readMembership), tostring(userId))
		if not read or type(membership) ~= "table" or membership.ok ~= true then
			return { ok = false, reason = "membership_unavailable" }
		end
		if membership.partyId == nil then
			return { ok = true, partyId = soloId(userId), members = { userId } }
		end
		local outcome = party.read(membership.partyId)
		if not outcome.ok or not outcome.found or outcome.party == nil or outcome.party.disbandedAt ~= nil then
			return { ok = false, reason = "party_unavailable" }
		end
		local members: { number } = {}
		local included = false
		for _, member in outcome.party.members do
			local memberId = tonumber(member.accountId)
			if memberId == nil or memberId < 1 or memberId % 1 ~= 0 then
				return { ok = false, reason = "party_invalid" }
			end
			included = included or memberId == userId
			table.insert(members, memberId)
		end
		if not included then
			return { ok = false, reason = "membership_mismatch" }
		end
		return { ok = true, partyId = outcome.party.partyId, members = members }
	end
end

export type RallyJoinResult = { ok: false, reason: string } | { ok: true, objectiveId: string, replayed: boolean }

export type Dependencies = Actions.Dependencies

export type PartyResponse = Actions.PartyResponse

export type CandidateView = { read userId: number, read displayName: string, read source: "nearby" | "recent" }
export type PartyMemberView = {
	read userId: number,
	read displayName: string,
	read leader: boolean,
	read present: boolean,
	read canRemove: boolean,
	read canPromote: boolean,
}
export type PendingPartyInvite = { read partyId: string, read inviterUserId: number?, read inviterName: string }
export type PartyLeaderTransferView = {
	read recipientUserId: number?,
	read fromUserId: number?,
	read expiresAtSec: number,
	read canAccept: boolean,
}
export type PartyView = {
	read partyId: string,
	read viewerUserId: number,
	read leaderUserId: number?,
	read members: { PartyMemberView },
	read leaderTransfer: PartyLeaderTransferView | false,
}
export type PartyProjection = {
	read candidates: { CandidateView },
	read incoming: PendingPartyInvite | false,
	read party: PartyView | false,
	read joinedRallyObjectiveId: string | false,
}

export type ProjectionRefusal = { accountId: string, reason: string }
export type Config = {
	read lootMode: PartyTypes.LootMode,
	read rally: (unknown, string, string, number) -> { Rally.Row }?,
	read inviteTtlSec: number,
	read leaderTransferTtlSec: number,
	read maxProjectionRefusals: number,
	read maxDisplayName: number,
	read maxCandidates: number,
	read partyId: (number, number, number) -> string,
	read memberFallback: (string) -> string,
	read inviterFallback: string,
	read reportProjectionRefusal: (string, string) -> (),
}
export type Service = {
	read projectionRefusals: () -> { ProjectionRefusal },
	read party: Handle,
	read partyInvite: (number, number) -> PartyResponse,
	read partyAccept: (number) -> PartyResponse,
	read partyDecline: (number) -> PartyResponse,
	read partyLeave: (number) -> PartyResponse,
	read partyRemove: (number, number) -> PartyResponse,
	read partyTransferLeader: (number, number) -> PartyResponse,
	read partyAcceptLeaderTransfer: (number) -> PartyResponse,
	read partyDisband: (number) -> PartyResponse,
	read partyDisconnect: (number) -> PartyResponse,
	read partyReconnect: (number) -> PartyResponse,
	read partySweep: (string) -> PartyResponse,
	read partyProjection: (number) -> PartyProjection,
	read candidateProjection: (number) -> { CandidateView },
	read candidateNamed: (number, number) -> boolean,
	read partyAudience: (number) -> { number },
	read pendingInviteCount: () -> number,
	read rallyBoard: (string, string) -> { Rally.Row }?,
	read joinRally: (number, string, string) -> RallyJoinResult,
	read leaveRally: (number) -> { ok: boolean, replayed: boolean },
}
export type Host = {
	read create: (Dependencies, Handle) -> Service,
	read projectionRefusals: () -> { ProjectionRefusal },
}

local function configure(config: Config): Host
	config = table.freeze(table.clone(config))
	for _, bound in { config.maxProjectionRefusals, config.maxDisplayName, config.maxCandidates } do
		assert(Value.whole(bound, 1, 9007199254740991) ~= nil, "invalid party projection bound")
	end
	assert(Value.finite(config.inviteTtlSec) and config.inviteTtlSec > 0, "invalid party invitation lifetime")
	assert(
		Value.finite(config.leaderTransferTtlSec) and config.leaderTransferTtlSec > 0,
		"invalid party transfer lifetime"
	)
	local allRefusals: { ProjectionRefusal } = {}

	local function create(deps: Dependencies, source: Handle): Service
		local refusals: { ProjectionRefusal } = {}
		local limit = config.maxProjectionRefusals
		local roster = Roster.create(deps, { refusals, allRefusals }, limit, config.reportProjectionRefusal)
		local joinedRallyByUser: { [number]: string } = {}
		local synced = roster.synced
		local party: Handle = table.freeze({
			read = source.read,
			open = synced(source.open),
			invite = synced(source.invite),
			accept = synced(source.accept),
			decline = synced(source.decline),
			leave = synced(source.leave),
			kick = synced(source.kick),
			transferLeader = synced(source.transferLeader),
			acceptLeaderTransfer = synced(source.acceptLeaderTransfer),
			disband = synced(source.disband),
			setLootMode = synced(source.setLootMode),
			markAbsent = synced(source.markAbsent),
			markPresent = synced(source.markPresent),
			sweep = synced(source.sweep),
		})

		local function candidateProjection(actorUserId: number): { CandidateView }
			local rawValue = deps.candidateRows(actorUserId)
			local raw = if Value.hasMetatable(rawValue) then nil else Value.raw(rawValue)
			if raw == nil then
				return {}
			end
			local actorRealm = deps.realmFor(actorUserId)
			local rows: { CandidateView } = {}
			local seen: { [number]: boolean } = {}
			for _, candidate in raw do
				local row = if Value.hasMetatable(candidate) then nil else Value.raw(candidate)
				if row == nil then
					continue
				end
				local userId, displayName, origin = row.userId, row.displayName, row.source
				if
					type(userId) == "number"
					and userId > 0
					and userId ~= actorUserId
					and type(displayName) == "string"
					and #displayName > 0
					and #displayName <= config.maxDisplayName
					and (origin == "nearby" or origin == "recent")
					and deps.realmFor(userId) == actorRealm
					and not seen[userId]
				then
					seen[userId] = true
					table.insert(rows, table.freeze({ userId = userId, displayName = displayName, source = origin }))
					if #rows == config.maxCandidates then
						break
					end
				end
			end
			return table.freeze(rows)
		end

		local function candidateNamed(actorUserId: number, targetUserId: number): boolean
			return Read.indexOf(candidateProjection(actorUserId), function(row: CandidateView): boolean
				return row.userId == targetUserId
			end) ~= nil
		end

		local actions = Actions(deps, config, party, candidateNamed)

		local function currentParty(actorId: string, partyId: string): (PartyTypes.State?, PartyTypes.Member?)
			local before = party.read(partyId)
			if not before.ok or not before.found or before.party == nil then
				return nil, nil
			end
			roster.sync(before)
			local outcome = if before.party.disbandedAt == nil
				then party.sweep({ partyId = partyId, at = deps.clock() })
				else before
			if outcome.ok and outcome.found then
				local state = assert(outcome.party)
				for _, member in if state.disbandedAt == nil then state.members else {} do
					if member.accountId == actorId then
						return state, member
					end
				end
			end
			roster.note(actorId, deps.projectPartyMembership(actorId, nil))
			return nil, nil
		end

		local function incomingFor(actorUserId: number, actorId: string): PendingPartyInvite | false
			local pending = actions.pendingFor(actorUserId)
			local read = if pending ~= nil then party.read(pending.partyId) else nil
			if pending == nil or read == nil or not read.ok or not read.found or read.party == nil then
				return false
			end
			for _, invite in read.party.invites do
				if invite.accountId == actorId and deps.clock() - invite.at < config.inviteTtlSec then
					local inviterUserId = tonumber(invite.invitedBy)
					local name = if inviterUserId == nil then nil else deps.displayNameFor(inviterUserId)
					return table.freeze({
						partyId = pending.partyId,
						inviterUserId = inviterUserId,
						inviterName = name or config.inviterFallback,
					})
				end
			end
			return false
		end

		local function transferFor(
			actorUserId: number,
			state: PartyTypes.State,
			own: PartyTypes.Member
		): PartyLeaderTransferView | false
			local transfer = state.leaderTransfer
			if transfer == nil then
				return false
			end
			local characterId = if transfer.accountId == own.accountId then actions.characterOf(actorUserId) else nil
			return table.freeze({
				recipientUserId = tonumber(transfer.accountId),
				fromUserId = tonumber(transfer.by),
				expiresAtSec = transfer.at + config.leaderTransferTtlSec,
				canAccept = characterId ~= nil and (own.characterId == nil or own.characterId == characterId),
			})
		end

		local function partyProjection(actorUserId: number): PartyProjection
			local actorId, partyId = tostring(actorUserId), actions.membershipFor(actorUserId)
			local state: PartyTypes.State?, own: PartyTypes.Member? = nil, nil
			if partyId ~= nil then
				state, own = currentParty(actorId, partyId)
			end
			local members: { PartyMemberView } = {}
			for _, member in if state ~= nil then state.members else {} do
				local userId = tonumber(member.accountId)
				if state ~= nil and userId ~= nil then
					local manages = actorId == state.leaderId and userId ~= actorUserId
					members[#members + 1] = table.freeze({
						userId = userId,
						displayName = deps.displayNameFor(userId) or config.memberFallback(member.accountId),
						leader = member.accountId == state.leaderId,
						present = member.absentSince == nil,
						canRemove = manages,
						canPromote = manages and member.absentSince == nil,
					})
				end
			end
			local incoming = incomingFor(actorUserId, actorId)
			local view: PartyView | false = false
			if state ~= nil and own ~= nil then
				view = table.freeze({
					partyId = state.partyId,
					viewerUserId = actorUserId,
					leaderUserId = tonumber(state.leaderId),
					members = members,
					leaderTransfer = transferFor(actorUserId, state, own),
				})
			end
			local candidates = candidateProjection(actorUserId)
			local joined: string | false = joinedRallyByUser[actorUserId] or false
			return table.freeze({
				candidates = candidates,
				incoming = incoming,
				party = view,
				joinedRallyObjectiveId = joined,
			})
		end

		local function rallyBoard(zoneId: string, realmId: string): { Rally.Row }?
			return config.rally(deps.objectiveRows(), zoneId, realmId, deps.clock())
		end

		return table.freeze({
			projectionRefusals = function()
				return Roster.copy(refusals)
			end,
			party = party,
			partyInvite = actions.partyInvite,
			partyAccept = actions.partyAccept,
			partyDecline = actions.partyDecline,
			partyLeave = actions.partyLeave,
			partyRemove = actions.partyRemove,
			partyTransferLeader = actions.partyTransferLeader,
			partyAcceptLeaderTransfer = actions.partyAcceptLeaderTransfer,
			partyDisband = actions.partyDisband,
			partyDisconnect = function(actorUserId: number): PartyResponse
				joinedRallyByUser[actorUserId] = nil
				deps.projectRallyJoin(actorUserId, nil)
				return actions.partyDisconnect(actorUserId)
			end,
			partyReconnect = actions.partyReconnect,
			partySweep = actions.partySweep,
			partyProjection = partyProjection,
			candidateProjection = candidateProjection,
			candidateNamed = candidateNamed,
			partyAudience = function(actorUserId: number): { number }
				local projected = partyProjection(actorUserId)
				return Ops.audience(actorUserId, if projected.party ~= false then projected.party.members else {})
			end,
			pendingInviteCount = actions.pendingInviteCount,
			rallyBoard = rallyBoard,
			joinRally = function(actorUserId: number, objectiveId: string, zoneId: string): RallyJoinResult
				local realmId = deps.realmFor(actorUserId)
				for _, row in if realmId ~= nil then rallyBoard(zoneId, realmId) or {} else {} do
					if row.objectiveId == objectiveId then
						local replayed = joinedRallyByUser[actorUserId] == objectiveId
						if not replayed then
							joinedRallyByUser[actorUserId] = objectiveId
							deps.projectRallyJoin(actorUserId, objectiveId)
						end
						return { ok = true, objectiveId = objectiveId, replayed = replayed }
					end
				end
				return { ok = false, reason = "rally_unavailable" }
			end,
			leaveRally = function(actorUserId: number)
				local previous = joinedRallyByUser[actorUserId]
				joinedRallyByUser[actorUserId] = nil
				deps.projectRallyJoin(actorUserId, nil)
				return { ok = true, replayed = previous == nil }
			end,
		})
	end

	return table.freeze({
		create = create,
		projectionRefusals = function()
			return Roster.copy(allRefusals)
		end,
	})
end

return table.freeze({ configure = configure, admission = admission })
