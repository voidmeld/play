--!strict

local PartyHost = require("../party")
local PartyTypes = require("../../core/social/membership")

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
type PartyOutcome = PartyHost.PartyOutcome
type Pending = { read partyId: string, read inviterUserId: number }
type Request = { partyId: string, accountId: string, by: string?, characterId: string?, at: number }
type Config = { read lootMode: PartyTypes.LootMode, read partyId: (number, number, number) -> string }

return function(deps: Dependencies, config: Config, party: Handle, candidateNamed: (number, number) -> boolean)
	local pendingByUser: { [number]: Pending } = {}
	local targetsByInviter: { [number]: { [number]: boolean } } = {}
	local pendingCount = 0
	local nextPartySequence = 0

	local function clearInvite(targetUserId: number): string?
		local pending = pendingByUser[targetUserId]
		if pending == nil then
			return nil
		end
		pendingByUser[targetUserId] = nil
		pendingCount -= 1
		local targets = targetsByInviter[pending.inviterUserId]
		if targets ~= nil then
			targets[targetUserId] = nil
			if next(targets) == nil then
				targetsByInviter[pending.inviterUserId] = nil
			end
		end
		return pending.partyId
	end

	local function membershipFor(userId: number): string?
		local ok, value = pcall(deps.partyMembership, tostring(userId))
		return if ok and type(value) == "string" then value else nil
	end

	local function membersOf(outcome: PartyOutcome): { PartyTypes.Member }
		return if outcome.ok and outcome.found and outcome.party ~= nil then outcome.party.members else {}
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

	local function grouped(actorUserId: number, act: (string) -> PartyResponse): PartyResponse
		local partyId = membershipFor(actorUserId)
		return if partyId == nil then refuse("party_missing") else act(partyId)
	end

	local function characterOf(userId: number): string?
		local characterId = deps.characterFor(userId)
		return if type(characterId) == "string" and #characterId > 0 then characterId else nil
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
		local characterId = characterOf(actorUserId)
		if characterId == nil then
			return nil, refuse("character_unavailable")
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

	local function answered(actorUserId: number, outcome: PartyOutcome): PartyResponse
		if outcome.ok then
			clearInvite(actorUserId)
		end
		return outcome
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

	return {
		pendingFor = function(userId: number): Pending?
			return pendingByUser[userId]
		end,
		pendingInviteCount = function(): number
			return pendingCount
		end,
		membershipFor = membershipFor,
		characterOf = characterOf,
		partySweep = partySweep,
		partyInvite = function(actorUserId: number, targetUserId: number): PartyResponse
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
				local previousPartyId = clearInvite(targetUserId)
				if previousPartyId ~= nil and previousPartyId ~= partyId then
					party.decline(requestFor(previousPartyId, targetUserId))
				end
				pendingByUser[targetUserId] = { partyId = partyId, inviterUserId = actorUserId }
				pendingCount += 1
				local targets = targetsByInviter[actorUserId] or {}
				targetsByInviter[actorUserId] = targets
				targets[targetUserId] = true
			end
			return outcome
		end,
		partyAccept = function(actorUserId: number): PartyResponse
			local pending = pendingByUser[actorUserId]
			if pending == nil then
				return refuse("invite_unknown")
			end
			local characterId = characterOf(actorUserId)
			if characterId == nil then
				return refuse("character_unavailable")
			end
			if deps.inviteAllowed ~= nil and not deps.inviteAllowed(pending.inviterUserId, actorUserId) then
				return refuse("invite_denied")
			end
			return answered(actorUserId, party.accept(requestFor(pending.partyId, actorUserId, characterId)))
		end,
		partyDecline = function(actorUserId: number): PartyResponse
			local pending = pendingByUser[actorUserId]
			return if pending == nil
				then refuse("invite_unknown")
				else answered(actorUserId, party.decline(requestFor(pending.partyId, actorUserId)))
		end,
		partyLeave = function(actorUserId: number): PartyResponse
			return grouped(actorUserId, function(partyId: string): PartyResponse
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
			end)
		end,
		partyRemove = function(actorUserId: number, targetUserId: number): PartyResponse
			return grouped(actorUserId, function(partyId: string): PartyResponse
				local outcome = party.kick(requestFor(partyId, targetUserId, nil, actorUserId))
				if outcome.ok then
					deps.projectPartyMembership(tostring(targetUserId), nil)
				end
				return outcome
			end)
		end,
		partyTransferLeader = function(actorUserId: number, targetUserId: number): PartyResponse
			return grouped(actorUserId, function(partyId: string): PartyResponse
				return party.transferLeader(requestFor(partyId, targetUserId, nil, actorUserId))
			end)
		end,
		partyAcceptLeaderTransfer = function(actorUserId: number): PartyResponse
			return grouped(actorUserId, function(partyId: string): PartyResponse
				local characterId = characterOf(actorUserId)
				return if characterId == nil
					then refuse("character_unavailable")
					else party.acceptLeaderTransfer(requestFor(partyId, actorUserId, characterId))
			end)
		end,
		partyDisband = function(actorUserId: number): PartyResponse
			return grouped(actorUserId, function(partyId: string): PartyResponse
				local before = party.read(partyId)
				local outcome = party.disband({ partyId = partyId, by = tostring(actorUserId), at = deps.clock() })
				for _, member in if outcome.ok then membersOf(before) else {} do
					deps.projectPartyMembership(member.accountId, nil)
				end
				return outcome
			end)
		end,
		partyDisconnect = function(actorUserId: number): PartyResponse
			local function withdraw(targetUserId: number)
				local partyId = clearInvite(targetUserId)
				if partyId ~= nil then
					party.decline(requestFor(partyId, targetUserId))
				end
			end
			withdraw(actorUserId)
			for targetUserId in table.clone(targetsByInviter[actorUserId] or {}) do
				withdraw(targetUserId)
			end
			local partyId = membershipFor(actorUserId)
			return if partyId == nil
				then { ok = true, party = nil }
				else party.markAbsent(requestFor(partyId, actorUserId))
		end,
		partyReconnect = function(actorUserId: number): PartyResponse
			local partyId = membershipFor(actorUserId)
			if partyId == nil then
				return { ok = true, party = nil }
			end
			local swept = partySweep(partyId)
			if not swept.ok then
				return swept
			end
			local characterId = characterOf(actorUserId)
			return if characterId == nil
				then refuse("character_unavailable")
				else party.markPresent(requestFor(partyId, actorUserId, characterId))
		end,
	}
end
