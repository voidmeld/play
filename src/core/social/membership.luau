--!strict
--!native
local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Ledger = require("./internal/ledger")
local PartyRead = require("./internal/party-read")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type LootMode = PartyRead.LootMode
export type Member = PartyRead.Member
export type Invite = PartyRead.Invite
export type LeaderTransfer = PartyRead.LeaderTransfer
export type State = PartyRead.State

export type Result = {
	state: State,
	replayed: boolean,
}

export type Config = PartyRead.Config
type Need = Codec.RequireField
type Change = {
	read members: { Member }?,
	read invites: { Invite }?,
	read leaderId: string?,
	read lootMode: LootMode?,
	read disbandedAt: number?,
}

local demand = Read.demand

local OPEN_FIELDS = Fields.set("partyId", "realmId", "founderId", "founderCharacterId", "lootMode", "at")
local INVITE_REQUEST_FIELDS = Fields.set("accountId", "invitedBy", "targetRealmId", "targetGrouped", "at")
local ACCEPT_FIELDS = Fields.set("accountId", "characterId", "accepterGrouped", "at")
local PRESENT_FIELDS = Fields.set("accountId", "characterId", "at")
local ACCOUNT_FIELDS = Fields.set("accountId", "at")
local TARGET_FIELDS = Fields.set("accountId", "by", "at")
local DISBAND_FIELDS = Fields.set("by", "at")
local LOOT_MODE_FIELDS = Fields.set("by", "lootMode", "at")
local SWEEP_FIELDS = Fields.set("at")

local function indexOf(rows: { read [number]: { read accountId: string } }, accountId: string): number?
	for index, row in rows do
		if row.accountId == accountId then
			return index
		end
	end
	return nil
end

local function replaced<T>(rows: { T }, index: number, row: T): { T }
	local changed = table.clone(rows)
	changed[index] = row
	return changed
end

local function earlier(member: Member, prior: Member?): boolean
	if prior == nil or member.joinedAt ~= prior.joinedAt then
		return prior == nil or member.joinedAt < prior.joinedAt
	end
	local id, priorId = member.characterId or member.accountId, prior.characterId or prior.accountId
	return id < priorId or (id == priorId and member.accountId < prior.accountId)
end

local function successor(members: { Member }, leaderId: string): string
	local connected: Member? = nil
	local remaining: Member? = nil
	for _, member in members do
		if earlier(member, remaining) then
			remaining = member
		end
		if member.absentSince == nil and earlier(member, connected) then
			connected = member
		end
	end
	local chosen = connected or remaining
	return if chosen ~= nil then chosen.accountId else leaderId
end

local function present(members: { Member }, accountId: string): boolean
	local index = indexOf(members, accountId)
	return index ~= nil and members[index].absentSince == nil
end

local function reply(state: State, replayed: boolean): Result
	return Value.freezeDeep({ state = state, replayed = replayed })
end

local System = {}
function System.membership(config: Config)
	config = table.clone(config)
	local party = PartyRead(config)
	local account, optionalAccount, timestamp, realm =
		party.account, party.optionalAccount, party.timestamp, party.realm

	local function amended(state: State, at: number, change: Change): State
		local changed = table.clone(state)
		changed.members = change.members or state.members
		changed.invites = change.invites or state.invites
		changed.leaderId = change.leaderId or state.leaderId
		changed.lootMode = change.lootMode or state.lootMode
		changed.lastAt = at
		changed.disbandedAt = change.disbandedAt
		local transfer = state.leaderTransfer
		if
			transfer ~= nil
			and (
				changed.disbandedAt ~= nil
				or changed.leaderId ~= transfer.by
				or at - transfer.at >= config.leaderTransferTtlSec
				or not present(changed.members, transfer.by)
				or not present(changed.members, transfer.accountId)
			)
		then
			changed.leaderTransfer = nil
		end
		return party.admit(changed)
	end

	local function advance(state: State, at: number, change: Change): Result
		return reply(amended(state, at, change), false)
	end

	local function settle(state: State, at: number): (State, boolean)
		local members: { Member } = {}
		local leaderLost = true
		for _, member in state.members do
			local absentSec = if member.absentSince == nil then -1 else at - member.absentSince
			if member.absentSince ~= nil and absentSec >= config.disconnectGraceSec then
				continue
			end
			table.insert(members, member)
			if member.accountId == state.leaderId then
				leaderLost = member.absentSince ~= nil and absentSec >= config.leaderSuccessionSec
			end
		end
		local invites: { Invite } = {}
		for _, invite in state.invites do
			if at - invite.at < config.inviteTtlSec then
				table.insert(invites, invite)
			end
		end
		if
			#members == #state.members
			and #invites == #state.invites
			and not leaderLost
			and state.leaderTransfer == nil
		then
			return state, false
		end
		local settled = amended(state, at, {
			members = members,
			invites = invites,
			leaderId = if leaderLost then successor(members, state.leaderId) else nil,
			disbandedAt = if #members == 0 then at else nil,
		})
		local changed = #members ~= #state.members
			or #invites ~= #state.invites
			or settled.leaderId ~= state.leaderId
			or settled.leaderTransfer ~= state.leaderTransfer
		return if changed then settled else state, changed
	end

	local PartyCore = {}

	function PartyCore.projectState(value: unknown): (State?, string?)
		return party.project(value)
	end

	local function command(
		stateValue: unknown,
		requestValue: unknown,
		fields: { [string]: boolean },
		run: (State, Value.Raw, number, Need, boolean) -> Result
	): (Result?, string?)
		local source = Value.record(requestValue, fields, false, false)
		return Codec.project(source, "request_shape_invalid", function(request, need): Result
			local state = party.read(stateValue, need)
			demand(need, state.disbandedAt == nil, "party_disbanded")
			local at = need(timestamp(request.at), "time_invalid")
			demand(need, at >= state.lastAt, "time_regressed")
			local settled, changed = settle(state, at)
			demand(need, settled.disbandedAt == nil or fields == SWEEP_FIELDS, "party_disbanded")
			return run(settled, request, at, need, changed)
		end)
	end

	local function readLeader(live: State, value: unknown, need: Need)
		demand(need, account(value, need) == live.leaderId, "not_leader")
	end

	local function readTarget(live: State, request: Value.Raw, actor: unknown, need: Need): string
		local accountId = account(request.accountId, need)
		readLeader(live, actor, need)
		demand(need, accountId ~= live.leaderId, "self_target")
		return accountId
	end

	local function readCharacter(request: Value.Raw, member: Member, need: Need): string?
		local characterId = optionalAccount(request.characterId, need)
		demand(
			need,
			characterId == nil or member.characterId == nil or characterId == member.characterId,
			"character_mismatch"
		)
		return characterId
	end

	function PartyCore.open(requestValue: unknown): (Result?, string?)
		local source = Value.record(requestValue, OPEN_FIELDS, false, false)
		return Codec.project(source, "request_shape_invalid", function(request, need): Result
			local partyId = need(Value.opaque(request.partyId, config.maxText), "party_id_invalid")
			local realmId = realm(request.realmId, need)
			local characterId = optionalAccount(request.founderCharacterId, need)
			return reply(
				party.build({
					partyId = partyId,
					realmId = realmId,
					leaderId = request.founderId,
					members = {
						{ accountId = request.founderId, characterId = characterId, joinedAt = request.at },
					},
					invites = {},
					lootMode = if request.lootMode == nil then config.defaultLootMode else request.lootMode,
					createdAt = request.at,
					lastAt = request.at,
				}, need),
				false
			)
		end)
	end

	function PartyCore.invite(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, INVITE_REQUEST_FIELDS, function(live, request, at, need): Result
			local accountId = readTarget(live, request, request.invitedBy, need)
			local grouped = need(Shape.boolean(request.targetGrouped), "grouped_flag_invalid")
			demand(need, realm(request.targetRealmId, need) == live.realmId, "realm_mismatch")
			demand(need, indexOf(live.members, accountId) == nil, "already_member")
			demand(need, not grouped, "already_grouped")
			if indexOf(live.invites, accountId) ~= nil then
				return reply(live, true)
			end
			demand(need, #live.members + #live.invites < config.maxMembers, "party_full")
			local invites = table.clone(live.invites)
			table.insert(invites, { accountId = accountId, invitedBy = live.leaderId, at = at })
			return advance(live, at, { invites = invites })
		end)
	end

	function PartyCore.accept(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, ACCEPT_FIELDS, function(live, request, at, need): Result
			local accountId = account(request.accountId, need)
			local characterId = optionalAccount(request.characterId, need)
			local grouped = need(Shape.boolean(request.accepterGrouped), "grouped_flag_invalid")
			demand(need, indexOf(live.members, accountId) == nil, "already_member")
			local pending = need(indexOf(live.invites, accountId), "invite_unknown")
			demand(need, not grouped, "already_grouped")
			demand(need, #live.members < config.maxMembers, "party_full")
			local members = table.clone(live.members)
			table.insert(members, { accountId = accountId, characterId = characterId, joinedAt = at })
			return advance(live, at, { members = members, invites = Ledger.without(live.invites, pending) })
		end)
	end

	function PartyCore.decline(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, ACCOUNT_FIELDS, function(live, request, at, need): Result
			local pending = indexOf(live.invites, account(request.accountId, need))
			return if pending == nil
				then reply(live, true)
				else advance(live, at, { invites = Ledger.without(live.invites, pending) })
		end)
	end

	function PartyCore.leave(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, ACCOUNT_FIELDS, function(live, request, at, need): Result
			local accountId = account(request.accountId, need)
			local members = Ledger.without(live.members, need(indexOf(live.members, accountId), "not_member"))
			if #members < config.minimumPartyMembers then
				return advance(live, at, { members = {}, invites = {}, disbandedAt = at })
			end
			local leaderId = if accountId == live.leaderId then successor(members, live.leaderId) else nil
			return advance(live, at, { members = members, leaderId = leaderId })
		end)
	end

	function PartyCore.kick(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, TARGET_FIELDS, function(live, request, at, need): Result
			local index = need(indexOf(live.members, readTarget(live, request, request.by, need)), "not_member")
			return advance(live, at, { members = Ledger.without(live.members, index) })
		end)
	end

	function PartyCore.transferLeader(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, TARGET_FIELDS, function(live, request, at, need): Result
			local accountId = readTarget(live, request, request.by, need)
			need(indexOf(live.members, accountId), "not_member")
			demand(need, present(live.members, accountId) and present(live.members, live.leaderId), "member_absent")
			if live.leaderTransfer ~= nil and live.leaderTransfer.accountId == accountId then
				return reply(live, true)
			end
			local offered = table.clone(amended(live, at, {}))
			offered.leaderTransfer = { accountId = accountId, by = live.leaderId, at = at }
			return reply(party.admit(offered), false)
		end)
	end

	function PartyCore.acceptLeaderTransfer(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, PRESENT_FIELDS, function(live, request, at, need): Result
			local accountId = account(request.accountId, need)
			local transfer = need(live.leaderTransfer, "leader_transfer_unknown")
			demand(need, accountId == transfer.accountId, "transfer_recipient_mismatch")
			readCharacter(request, live.members[assert(indexOf(live.members, accountId))], need)
			return advance(live, at, { leaderId = accountId })
		end)
	end

	function PartyCore.disband(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, DISBAND_FIELDS, function(live, request, at, need): Result
			readLeader(live, request.by, need)
			return advance(live, at, { members = {}, invites = {}, disbandedAt = at })
		end)
	end

	function PartyCore.setLootMode(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, LOOT_MODE_FIELDS, function(live, request, at, need): Result
			readLeader(live, request.by, need)
			local lootMode = need(Read.lookup(party.lootModes, request.lootMode), "loot_mode_invalid")
			return if lootMode == live.lootMode then reply(live, true) else advance(live, at, { lootMode = lootMode })
		end)
	end

	function PartyCore.markAbsent(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, ACCOUNT_FIELDS, function(live, request, at, need): Result
			local index = need(indexOf(live.members, account(request.accountId, need)), "not_member")
			local member = table.clone(live.members[index])
			if member.absentSince ~= nil then
				return reply(live, true)
			end
			member.absentSince = at
			return advance(live, at, { members = replaced(live.members, index, member) })
		end)
	end

	function PartyCore.markPresent(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, PRESENT_FIELDS, function(live, request, at, need): Result
			local index = need(indexOf(live.members, account(request.accountId, need)), "not_member")
			local member = table.clone(live.members[index])
			local characterId = readCharacter(request, member, need)
			if member.absentSince == nil and (characterId == nil or member.characterId ~= nil) then
				return reply(live, true)
			end
			member.characterId = characterId or member.characterId
			member.absentSince = nil
			return advance(live, at, { members = replaced(live.members, index, member) })
		end)
	end

	function PartyCore.sweep(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, SWEEP_FIELDS, function(live, _request, _at, _need, changed): Result
			return if changed then reply(live, false) else reply(live, true)
		end)
	end

	return Value.freezeDeep(PartyCore)
end
export type Core = {
	read projectState: (unknown) -> (State?, string?),
	read open: (unknown) -> (Result?, string?),
	read invite: (unknown, unknown) -> (Result?, string?),
	read accept: (unknown, unknown) -> (Result?, string?),
	read decline: (unknown, unknown) -> (Result?, string?),
	read leave: (unknown, unknown) -> (Result?, string?),
	read kick: (unknown, unknown) -> (Result?, string?),
	read transferLeader: (unknown, unknown) -> (Result?, string?),
	read acceptLeaderTransfer: (unknown, unknown) -> (Result?, string?),
	read disband: (unknown, unknown) -> (Result?, string?),
	read setLootMode: (unknown, unknown) -> (Result?, string?),
	read markAbsent: (unknown, unknown) -> (Result?, string?),
	read markPresent: (unknown, unknown) -> (Result?, string?),
	read sweep: (unknown, unknown) -> (Result?, string?),
}
return Value.freezeDeep(System)
