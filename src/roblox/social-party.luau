--!strict

local Ops = require("./internal/social-ops")
local PartyHost = require("./party")
local PartyTypes = require("../core/social/membership")
local Rally = require("../core/social/rally")
local Read = require("../core/internal/read")
local Receipts = require("../core/internal/receipts")
local Value = require("../kernel/value")

type PartyOutcome = PartyHost.PartyOutcome
type Request = { partyId: string, accountId: string, by: string?, characterId: string?, at: number }
export type Handle = {
	read open: (unknown) -> PartyOutcome,
	read invite: (unknown) -> PartyOutcome,
	read accept: (unknown) -> PartyOutcome,
	read decline: (unknown) -> PartyOutcome,
	read leave: (unknown) -> PartyOutcome,
	read kick: (unknown) -> PartyOutcome,
	read transferLeader: (unknown) -> PartyOutcome,
	read acceptLeaderTransfer: (unknown) -> PartyOutcome,
	read disband: (unknown) -> PartyOutcome,
	read setLootMode: (unknown) -> PartyOutcome,
	read markAbsent: (unknown) -> PartyOutcome,
	read markPresent: (unknown) -> PartyOutcome,
	read sweep: (unknown) -> PartyOutcome,
	read read: (unknown) -> PartyOutcome,
}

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

export type Dependencies = {
	read projectPartyMembership: (string, string?) -> string?,
	read projectPartySnapshot: ((PartyTypes.State) -> string?)?,
	read partyMembership: (string) -> unknown,
	read candidateRows: (number) -> unknown,
	read realmFor: (number) -> string?,
	read characterFor: (number) -> string?,
	read displayNameFor: (number) -> string?,
	read clock: () -> number,
	read projectRallyJoin: (number, string?) -> (),
	read objectiveRows: () -> unknown,
	read inviteAllowed: ((number, number) -> boolean)?,
}

export type PartyResponse = {
	read ok: boolean,
	read reason: string?,
	read party: PartyTypes.State?,
	read replayed: boolean?,
	read found: boolean?,
	read dissolved: boolean?,
	read strandedUserIds: { number }?,
}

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

	local function copyRefusals(log: { ProjectionRefusal }): { ProjectionRefusal }
		return Read.cloneArray(log, table.clone)
	end

	local function create(deps: Dependencies, partySource: Handle): Service
		local refusals: { ProjectionRefusal } = {}
		local function recordProjectionRefusal(accountId: string, reason: string?)
			if reason then
				local refusal = { accountId = accountId, reason = reason }
				Receipts.push(refusals, refusal, config.maxProjectionRefusals)
				Receipts.push(allRefusals, refusal, config.maxProjectionRefusals)
				config.reportProjectionRefusal(accountId, reason)
			end
		end
		local partyMembers: { [string]: { [string]: boolean } } = {}
		local pendingByUser: { [number]: { partyId: string, inviterUserId: number } } = {}
		local pendingTargetsByInviter: { [number]: { [number]: boolean } } = {}
		local pendingInviteCount = 0
		local joinedRallyByUser: { [number]: string } = {}
		local nextPartySequence = 0

		local function syncParty(outcome: PartyOutcome): PartyOutcome
			if not outcome.ok or outcome.party == nil then
				return outcome
			end
			local partyId = outcome.party.partyId
			local previous: { [string]: boolean } = partyMembers[partyId] or {}
			local current: { [string]: boolean } = {}
			if outcome.party.disbandedAt == nil then
				for _, member in outcome.party.members do
					current[member.accountId] = true
				end
			end
			for accountId in previous do
				if not current[accountId] then
					recordProjectionRefusal(accountId, deps.projectPartyMembership(accountId, nil))
				end
			end
			for accountId in current do
				recordProjectionRefusal(accountId, deps.projectPartyMembership(accountId, partyId))
			end
			partyMembers[partyId] = current
			if deps.projectPartySnapshot ~= nil then
				local refusal = deps.projectPartySnapshot(outcome.party)
				for accountId in current do
					recordProjectionRefusal(accountId, refusal)
				end
			end
			return outcome
		end

		local party: Handle = table.freeze({
			read = partySource.read,
			open = function(request: unknown): PartyOutcome
				return syncParty(partySource.open(request))
			end,
			invite = function(request: unknown): PartyOutcome
				return syncParty(partySource.invite(request))
			end,
			accept = function(request: unknown): PartyOutcome
				return syncParty(partySource.accept(request))
			end,
			decline = function(request: unknown): PartyOutcome
				return syncParty(partySource.decline(request))
			end,
			leave = function(request: unknown): PartyOutcome
				return syncParty(partySource.leave(request))
			end,
			kick = function(request: unknown): PartyOutcome
				return syncParty(partySource.kick(request))
			end,
			transferLeader = function(request: unknown): PartyOutcome
				return syncParty(partySource.transferLeader(request))
			end,
			acceptLeaderTransfer = function(request: unknown): PartyOutcome
				return syncParty(partySource.acceptLeaderTransfer(request))
			end,
			disband = function(request: unknown): PartyOutcome
				return syncParty(partySource.disband(request))
			end,
			setLootMode = function(request: unknown): PartyOutcome
				return syncParty(partySource.setLootMode(request))
			end,
			markAbsent = function(request: unknown): PartyOutcome
				return syncParty(partySource.markAbsent(request))
			end,
			markPresent = function(request: unknown): PartyOutcome
				return syncParty(partySource.markPresent(request))
			end,
			sweep = function(request: unknown): PartyOutcome
				return syncParty(partySource.sweep(request))
			end,
		})

		local function membershipFor(userId: number): string?
			local ok, value = pcall(deps.partyMembership, tostring(userId))
			return if ok and type(value) == "string" then value else nil
		end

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
				if
					row ~= nil
					and type(row.userId) == "number"
					and row.userId > 0
					and row.userId ~= actorUserId
					and type(row.displayName) == "string"
					and #row.displayName > 0
					and #row.displayName <= config.maxDisplayName
					and (row.source == "nearby" or row.source == "recent")
					and deps.realmFor(row.userId) == actorRealm
					and not seen[row.userId]
				then
					seen[row.userId] = true
					rows[#rows + 1] = table.freeze({
						userId = row.userId,
						displayName = row.displayName,
						source = row.source,
					})
					if #rows == config.maxCandidates then
						break
					end
				end
			end
			return table.freeze(rows)
		end

		local function candidateNamed(actorUserId: number, targetUserId: number): boolean
			for _, row in candidateProjection(actorUserId) do
				if row.userId == targetUserId then
					return true
				end
			end
			return false
		end

		local function partyCharacter(userId: number): (string?, string?)
			local characterId = deps.characterFor(userId)
			if type(characterId) ~= "string" or #characterId == 0 then
				return nil, "character_unavailable"
			end
			return characterId, nil
		end

		local function partyOf(outcome: PartyOutcome): PartyTypes.State?
			return if outcome.ok and outcome.found then outcome.party else nil
		end

		local function membersOf(outcome: PartyOutcome): { PartyTypes.Member }
			local state = partyOf(outcome)
			return if state ~= nil then state.members else {}
		end

		local function requestFor(partyId: string, userId: number, characterId: string?, by: number?): Request
			return {
				partyId = partyId,
				accountId = tostring(userId),
				by = if by ~= nil then tostring(by) else nil,
				characterId = characterId,
				at = deps.clock(),
			}
		end

		local function refuse(reason: string): PartyResponse
			return { ok = false, reason = reason }
		end

		local function partyProjection(actorUserId: number): PartyProjection
			local actorId = tostring(actorUserId)
			local partyId = membershipFor(actorUserId)
			local state: PartyTypes.State? = nil
			local own: PartyTypes.Member? = nil
			if partyId ~= nil then
				local before = party.read(partyId)
				if before.ok and before.found and before.party ~= nil then
					syncParty(before)
					local outcome = if before.party.disbandedAt == nil
						then party.sweep({ partyId = partyId, at = deps.clock() })
						else before
					state = if outcome.ok
							and outcome.found
							and assert(outcome.party).disbandedAt == nil
						then outcome.party
						else nil
					for _, member in if state ~= nil then state.members else {} do
						if member.accountId == actorId then
							own = member
						end
					end
					if own == nil then
						recordProjectionRefusal(actorId, deps.projectPartyMembership(actorId, nil))
						state = nil
					end
				end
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
			local incoming: PendingPartyInvite | false = false
			local pending = pendingByUser[actorUserId]
			local invited = if pending ~= nil then partyOf(party.read(pending.partyId)) else nil
			for _, invite in if invited ~= nil then invited.invites else {} do
				if invite.accountId == actorId and deps.clock() - invite.at < config.inviteTtlSec then
					local inviterUserId = tonumber(invite.invitedBy)
					incoming = table.freeze({
						partyId = pending.partyId,
						inviterUserId = inviterUserId,
						inviterName = if inviterUserId == nil
							then config.inviterFallback
							else deps.displayNameFor(inviterUserId) or config.inviterFallback,
					})
					break
				end
			end
			local canAcceptTransfer = false
			if
				own ~= nil
				and state ~= nil
				and state.leaderTransfer ~= nil
				and state.leaderTransfer.accountId == actorId
			then
				local characterId = partyCharacter(actorUserId)
				canAcceptTransfer = characterId ~= nil and (own.characterId == nil or own.characterId == characterId)
			end
			local view: PartyView | false = false
			if state ~= nil then
				local transfer: PartyLeaderTransferView | false = false
				if state.leaderTransfer ~= nil then
					local offered: PartyLeaderTransferView = {
						recipientUserId = tonumber(state.leaderTransfer.accountId),
						fromUserId = tonumber(state.leaderTransfer.by),
						expiresAtSec = state.leaderTransfer.at + config.leaderTransferTtlSec,
						canAccept = canAcceptTransfer,
					}
					table.freeze(offered)
					transfer = offered
				end
				local active: PartyView = {
					partyId = state.partyId,
					viewerUserId = actorUserId,
					leaderUserId = tonumber(state.leaderId),
					members = members,
					leaderTransfer = transfer,
				}
				table.freeze(active)
				view = active
			end
			local projection: PartyProjection = {
				candidates = candidateProjection(actorUserId),
				incoming = incoming,
				party = view,
				joinedRallyObjectiveId = joinedRallyByUser[actorUserId] or false,
			}
			table.freeze(projection)
			return projection
		end

		local function ensureParty(actorUserId: number): (string?, PartyResponse?)
			local held = membershipFor(actorUserId)
			if held ~= nil then
				return held, nil
			end
			local realmId = deps.realmFor(actorUserId)
			if realmId == nil then
				return nil, refuse("realm_unknown")
			end
			local characterId, characterReason = partyCharacter(actorUserId)
			if characterReason ~= nil then
				return nil, refuse(characterReason)
			end
			nextPartySequence += 1
			local partyId = config.partyId(actorUserId, deps.clock(), nextPartySequence)
			local opened = party.open({
				partyId = partyId,
				realmId = realmId,
				founderId = tostring(actorUserId),
				founderCharacterId = characterId,
				lootMode = config.lootMode,
				at = deps.clock(),
			})
			return if opened.ok then partyId else nil, opened
		end

		local function clearPendingInvite(targetUserId: number): string?
			local pending = pendingByUser[targetUserId]
			if pending == nil then
				return nil
			end
			pendingByUser[targetUserId] = nil
			pendingInviteCount -= 1
			local targets = pendingTargetsByInviter[pending.inviterUserId]
			if targets ~= nil then
				targets[targetUserId] = nil
				if next(targets) == nil then
					pendingTargetsByInviter[pending.inviterUserId] = nil
				end
			end
			return pending.partyId
		end

		local function partyInvite(actorUserId: number, targetUserId: number): PartyResponse
			if not candidateNamed(actorUserId, targetUserId) then
				return refuse("candidate_unknown")
			end
			if deps.inviteAllowed ~= nil and not deps.inviteAllowed(actorUserId, targetUserId) then
				return refuse("invite_denied")
			end
			local partyId, refusal = ensureParty(actorUserId)
			if partyId == nil then
				return assert(refusal)
			end
			local outcome = party.invite({
				partyId = partyId,
				accountId = tostring(targetUserId),
				invitedBy = tostring(actorUserId),
				targetRealmId = deps.realmFor(targetUserId),
				at = deps.clock(),
			})
			if outcome.ok then
				local previousPartyId = clearPendingInvite(targetUserId)
				if previousPartyId ~= nil and previousPartyId ~= partyId then
					party.decline(requestFor(previousPartyId, targetUserId))
				end
				pendingByUser[targetUserId] = { partyId = partyId, inviterUserId = actorUserId }
				pendingInviteCount += 1
				local targets = pendingTargetsByInviter[actorUserId] or {}
				pendingTargetsByInviter[actorUserId] = targets
				targets[targetUserId] = true
			end
			return outcome
		end

		local function partyAccept(actorUserId: number): PartyResponse
			local pending = pendingByUser[actorUserId]
			if pending == nil then
				return refuse("invite_unknown")
			end
			local characterId, reason = partyCharacter(actorUserId)
			if reason ~= nil then
				return refuse(reason)
			end
			if deps.inviteAllowed ~= nil and not deps.inviteAllowed(pending.inviterUserId, actorUserId) then
				return refuse("invite_denied")
			end
			local outcome = party.accept(requestFor(pending.partyId, actorUserId, characterId))
			if outcome.ok then
				clearPendingInvite(actorUserId)
			end
			return outcome
		end

		local function partyDecline(actorUserId: number): PartyResponse
			local pending = pendingByUser[actorUserId]
			if pending == nil then
				return refuse("invite_unknown")
			end
			local outcome = party.decline(requestFor(pending.partyId, actorUserId))
			if outcome.ok then
				clearPendingInvite(actorUserId)
			end
			return outcome
		end

		local function partyLeave(actorUserId: number): PartyResponse
			local partyId = membershipFor(actorUserId)
			if partyId == nil then
				return refuse("party_missing")
			end
			local before = party.read(partyId)
			local outcome = party.leave(requestFor(partyId, actorUserId))
			if not outcome.ok then
				return outcome
			end
			deps.projectPartyMembership(tostring(actorUserId), nil)
			local dissolved = type(outcome.party) == "table" and outcome.party.disbandedAt ~= nil
			local stranded: { number } = {}
			for _, member in if dissolved then membersOf(before) else {} do
				local strandedUserId = tonumber(member.accountId)
				if strandedUserId ~= nil and strandedUserId ~= actorUserId then
					stranded[#stranded + 1] = strandedUserId
				end
			end
			return {
				ok = outcome.ok,
				reason = outcome.reason,
				replayed = outcome.replayed,
				found = outcome.found,
				party = outcome.party,
				dissolved = dissolved,
				strandedUserIds = stranded,
			}
		end

		local function partyRemove(actorUserId: number, targetUserId: number): PartyResponse
			local partyId = membershipFor(actorUserId)
			if partyId == nil then
				return refuse("party_missing")
			end
			local outcome = party.kick(requestFor(partyId, targetUserId, nil, actorUserId))
			if outcome.ok then
				deps.projectPartyMembership(tostring(targetUserId), nil)
			end
			return outcome
		end

		local function partyTransferLeader(actorUserId: number, targetUserId: number): PartyResponse
			local partyId = membershipFor(actorUserId)
			if partyId == nil then
				return refuse("party_missing")
			end
			return party.transferLeader(requestFor(partyId, targetUserId, nil, actorUserId))
		end

		local function partyAcceptLeaderTransfer(actorUserId: number): PartyResponse
			local partyId = membershipFor(actorUserId)
			if partyId == nil then
				return refuse("party_missing")
			end
			local characterId, reason = partyCharacter(actorUserId)
			if reason ~= nil then
				return refuse(reason)
			end
			return party.acceptLeaderTransfer(requestFor(partyId, actorUserId, characterId))
		end

		local function partyDisband(actorUserId: number): PartyResponse
			local partyId = membershipFor(actorUserId)
			if partyId == nil then
				return refuse("party_missing")
			end
			local before = party.read(partyId)
			local outcome = party.disband({ partyId = partyId, by = tostring(actorUserId), at = deps.clock() })
			for _, member in if outcome.ok then membersOf(before) else {} do
				deps.projectPartyMembership(member.accountId, nil)
			end
			return outcome
		end

		local function partyDisconnect(actorUserId: number): PartyResponse
			joinedRallyByUser[actorUserId] = nil
			deps.projectRallyJoin(actorUserId, nil)
			local ownPendingPartyId = clearPendingInvite(actorUserId)
			if ownPendingPartyId ~= nil then
				party.decline(requestFor(ownPendingPartyId, actorUserId))
			end
			for targetUserId in table.clone(pendingTargetsByInviter[actorUserId] or {}) do
				local pendingPartyId = clearPendingInvite(targetUserId)
				if pendingPartyId ~= nil then
					party.decline(requestFor(pendingPartyId, targetUserId))
				end
			end
			local partyId = membershipFor(actorUserId)
			if partyId == nil then
				return { ok = true, party = nil }
			end
			return party.markAbsent(requestFor(partyId, actorUserId))
		end

		local function partySweep(partyId: string)
			local before = party.read(partyId)
			local outcome = party.sweep({ partyId = partyId, at = deps.clock() })
			if outcome.ok and outcome.party ~= nil then
				local current: { [string]: boolean } = {}
				for _, member in outcome.party.members do
					current[member.accountId] = true
				end
				for _, member in membersOf(before) do
					if not current[member.accountId] then
						deps.projectPartyMembership(member.accountId, nil)
					end
				end
			end
			return outcome
		end

		local function partyReconnect(actorUserId: number): PartyResponse
			local partyId = membershipFor(actorUserId)
			if partyId == nil then
				return { ok = true, party = nil }
			end
			local swept = partySweep(partyId)
			if not swept.ok then
				return swept
			end
			local characterId, reason = partyCharacter(actorUserId)
			if reason ~= nil then
				return refuse(reason)
			end
			return party.markPresent(requestFor(partyId, actorUserId, characterId))
		end

		return table.freeze({
			projectionRefusals = function()
				return copyRefusals(refusals)
			end,
			party = party,
			partyInvite = partyInvite,
			partyAccept = partyAccept,
			partyDecline = partyDecline,
			partyLeave = partyLeave,
			partyRemove = partyRemove,
			partyTransferLeader = partyTransferLeader,
			partyAcceptLeaderTransfer = partyAcceptLeaderTransfer,
			partyDisband = partyDisband,
			partyDisconnect = partyDisconnect,
			partyReconnect = partyReconnect,
			partySweep = partySweep,
			partyProjection = partyProjection,
			candidateProjection = candidateProjection,
			candidateNamed = candidateNamed,
			partyAudience = function(actorUserId: number): { number }
				local projected = partyProjection(actorUserId)
				return Ops.audience(actorUserId, if projected.party ~= false then projected.party.members else {})
			end,
			pendingInviteCount = function(): number
				return pendingInviteCount
			end,
			rallyBoard = function(zoneId: string, realmId: string): { Rally.Row }?
				return config.rally(deps.objectiveRows(), zoneId, realmId, deps.clock())
			end,
			joinRally = function(actorUserId: number, objectiveId: string, zoneId: string): RallyJoinResult
				local realmId = deps.realmFor(actorUserId)
				local rows = if realmId == nil
					then nil
					else config.rally(deps.objectiveRows(), zoneId, realmId, deps.clock())
				if rows == nil then
					return { ok = false, reason = "rally_unavailable" }
				end
				for _, row in rows do
					if row.objectiveId == objectiveId then
						if joinedRallyByUser[actorUserId] == objectiveId then
							return { ok = true, objectiveId = objectiveId, replayed = true }
						end
						joinedRallyByUser[actorUserId] = objectiveId
						deps.projectRallyJoin(actorUserId, objectiveId)
						return { ok = true, objectiveId = objectiveId, replayed = false }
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
			return copyRefusals(allRefusals)
		end,
	})
end

return table.freeze({ configure = configure, admission = admission })
