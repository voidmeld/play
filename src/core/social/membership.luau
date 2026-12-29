--!strict
--!native
local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type LootMode = "round_robin" | "need_greed"

export type Member = {
	accountId: string,
	characterId: string?,
	joinedAt: number,
	absentSince: number?,
}

export type Invite = {
	accountId: string,
	invitedBy: string,
	at: number,
}

export type LeaderTransfer = { accountId: string, by: string, at: number }

export type State = {
	partyId: string,
	realmId: string,
	leaderId: string,
	leaderTransfer: LeaderTransfer?,
	members: { Member },
	invites: { Invite },
	lootMode: LootMode,
	lootCursor: string?,
	createdAt: number,
	lastAt: number,
	disbandedAt: number?,
}

export type Result = {
	state: State,
	replayed: boolean,
}

export type Config = {
	maxMembers: number,
	minimumPartyMembers: number,
	disconnectGraceSec: number,
	leaderSuccessionSec: number,
	leaderTransferTtlSec: number,
	inviteTtlSec: number,
	maxText: number,
	maxAt: number,
	realms: { [string]: boolean },
	defaultLootMode: LootMode,
}
type Need = Codec.RequireField
type Change = {
	read members: { Member }?,
	read invites: { Invite }?,
	read leaderId: string?,
	read lootMode: LootMode?,
	read disbandedAt: number?,
}

local demand = Read.demand

local LOOT_MODES: { [string]: LootMode } = { round_robin = "round_robin", need_greed = "need_greed" }
local STATE_FIELDS = Fields.set(
	"partyId",
	"realmId",
	"leaderId",
	"leaderTransfer",
	"members",
	"invites",
	"lootMode",
	"lootCursor",
	"createdAt",
	"lastAt",
	"disbandedAt"
)
local MEMBER_FIELDS = Fields.set("accountId", "characterId", "joinedAt", "absentSince")
local INVITE_FIELDS = Fields.set("accountId", "invitedBy", "at")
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

local function without<T>(rows: { T }, index: number): { T }
	local kept = table.clone(rows)
	table.remove(kept, index)
	return kept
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

local function unchanged(state: State): Result
	return Value.freezeDeep({ state = state, replayed = true })
end

local function advanced(state: State): Result
	return Value.freezeDeep({ state = state, replayed = false })
end

local System = {}
function System.membership(config: Config)
	local MAX_MEMBERS = config.maxMembers
	local MINIMUM_PARTY_MEMBERS = config.minimumPartyMembers
	local DISCONNECT_GRACE_SEC = config.disconnectGraceSec
	local LEADER_SUCCESSION_SEC = config.leaderSuccessionSec
	local LEADER_TRANSFER_TTL_SEC = config.leaderTransferTtlSec
	local INVITE_TTL_SEC = config.inviteTtlSec
	local MAX_TEXT = config.maxText
	local MAX_AT = config.maxAt
	local REALMS = config.realms
	local DEFAULT_LOOT_MODE = config.defaultLootMode

	local function account(value: unknown, need: Need): string
		return need(Value.opaque(value, MAX_TEXT), "account_invalid")
	end

	local function optionalAccount(value: unknown, need: Need): string?
		return if value == nil then nil else account(value, need)
	end

	local function timestamp(value: unknown): number?
		return if type(value) == "number" and value >= 0 and value <= MAX_AT and Value.finite(value) then value else nil
	end

	local function realm(value: unknown, need: Need): string
		return need(Read.known(REALMS, value), "realm_unknown")
	end

	local function projectMember(value: unknown, need: Need): Member
		local raw = need(Value.record(value, MEMBER_FIELDS, false, false), "member_shape_invalid")
		local accountId, characterId = account(raw.accountId, need), optionalAccount(raw.characterId, need)
		return {
			accountId = accountId,
			characterId = characterId,
			joinedAt = need(timestamp(raw.joinedAt), "time_invalid"),
			absentSince = if raw.absentSince == nil then nil else need(timestamp(raw.absentSince), "time_invalid"),
		}
	end

	local function projectInvite(value: unknown, need: Need): Invite
		local raw = need(Value.record(value, INVITE_FIELDS, false, false), "invite_shape_invalid")
		local accountId, invitedBy = account(raw.accountId, need), account(raw.invitedBy, need)
		return { accountId = accountId, invitedBy = invitedBy, at = need(timestamp(raw.at), "time_invalid") }
	end

	local function projectTransfer(value: unknown): LeaderTransfer?
		return Read.from(Value.record(value, TARGET_FIELDS, false, false), function(raw): LeaderTransfer
			return {
				accountId = Read.need(Value.opaque(raw.accountId, MAX_TEXT)),
				by = Read.need(Value.opaque(raw.by, MAX_TEXT)),
				at = Read.need(timestamp(raw.at)),
			}
		end)
	end

	local function buildState(raw: Value.Raw, need: Need): State
		local partyId = need(Value.opaque(raw.partyId, MAX_TEXT), "party_id_invalid")
		local realmId, leaderId = realm(raw.realmId, need), account(raw.leaderId, need)
		local lootMode = need(Read.lookup(LOOT_MODES, raw.lootMode), "loot_mode_invalid")
		local lootCursor = optionalAccount(raw.lootCursor, need)
		local createdAt = need(timestamp(raw.createdAt), "time_invalid")
		local lastAt = need(timestamp(raw.lastAt), "time_invalid")
		demand(need, lastAt >= createdAt, "time_regressed")
		local disbandedAt = if raw.disbandedAt == nil then nil else need(timestamp(raw.disbandedAt), "time_invalid")

		local members: { Member } = {}
		local seen: { [string]: boolean } = {}
		for index, row in need(Value.dense(raw.members, math.huge, false), "state_shape_invalid") do
			local member = projectMember(row, need)
			demand(need, not seen[member.accountId], "member_duplicate")
			seen[member.accountId], members[index] = true, member
		end
		local invites: { Invite } = {}
		local invited: { [string]: boolean } = {}
		for index, row in need(Value.dense(raw.invites, math.huge, false), "state_shape_invalid") do
			local invite = projectInvite(row, need)
			demand(need, not invited[invite.accountId], "invite_duplicate")
			demand(need, not seen[invite.accountId], "invite_targets_member")
			invited[invite.accountId], invites[index] = true, invite
		end
		if disbandedAt ~= nil then
			demand(need, #members + #invites == 0, "state_invalid")
		else
			demand(need, #members >= 1, "members_empty")
			demand(need, #members + #invites <= MAX_MEMBERS, "members_overfull")
			need(seen[leaderId], "leader_not_member")
		end

		local transfer: LeaderTransfer? = nil
		if raw.leaderTransfer ~= nil then
			transfer = need(projectTransfer(raw.leaderTransfer), "leader_transfer_invalid")
			demand(
				need,
				transfer.at <= lastAt
					and transfer.by == leaderId
					and transfer.accountId ~= leaderId
					and seen[transfer.accountId]
					and disbandedAt == nil,
				"leader_transfer_invalid"
			)
		end
		return Value.freezeDeep({
			partyId = partyId,
			realmId = realmId,
			leaderId = leaderId,
			leaderTransfer = transfer,
			members = members,
			invites = invites,
			lootMode = lootMode,
			lootCursor = lootCursor,
			createdAt = createdAt,
			lastAt = lastAt,
			disbandedAt = disbandedAt,
		})
	end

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
				or at - transfer.at >= LEADER_TRANSFER_TTL_SEC
				or not present(changed.members, transfer.by)
				or not present(changed.members, transfer.accountId)
			)
		then
			changed.leaderTransfer = nil
		end
		return Value.freezeDeep(changed)
	end

	local function settle(state: State, at: number): (State, boolean)
		local members: { Member } = {}
		local leaderLost = true
		for _, member in state.members do
			local absentSec = if member.absentSince == nil then -1 else at - member.absentSince
			if member.absentSince ~= nil and absentSec >= DISCONNECT_GRACE_SEC then
				continue
			end
			table.insert(members, member)
			if member.accountId == state.leaderId then
				leaderLost = member.absentSince ~= nil and absentSec >= LEADER_SUCCESSION_SEC
			end
		end
		local invites: { Invite } = {}
		for _, invite in state.invites do
			if at - invite.at < INVITE_TTL_SEC then
				table.insert(invites, invite)
			end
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
		return Codec.project(Value.record(value, STATE_FIELDS, false, false), "state_shape_invalid", buildState)
	end

	local function command(
		stateValue: unknown,
		requestValue: unknown,
		fields: { [string]: boolean },
		run: (State, Value.Raw, number, Need, boolean) -> Result
	): (Result?, string?)
		local source = Value.record(requestValue, fields, false, false)
		return Codec.project(source, "request_shape_invalid", function(request, need): Result
			local raw = need(Value.record(stateValue, STATE_FIELDS, false, false), "state_shape_invalid")
			local state = buildState(raw, need)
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
			local partyId = need(Value.opaque(request.partyId, MAX_TEXT), "party_id_invalid")
			local realmId = realm(request.realmId, need)
			local characterId = optionalAccount(request.founderCharacterId, need)
			return advanced(buildState({
				partyId = partyId,
				realmId = realmId,
				leaderId = request.founderId,
				members = {
					{ accountId = request.founderId, characterId = characterId, joinedAt = request.at },
				},
				invites = {},
				lootMode = if request.lootMode == nil then DEFAULT_LOOT_MODE else request.lootMode,
				createdAt = request.at,
				lastAt = request.at,
			}, need))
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
				return unchanged(live)
			end
			demand(need, #live.members + #live.invites < MAX_MEMBERS, "party_full")
			local invites = table.clone(live.invites)
			table.insert(invites, { accountId = accountId, invitedBy = live.leaderId, at = at })
			return advanced(amended(live, at, { invites = invites }))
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
			demand(need, #live.members < MAX_MEMBERS, "party_full")
			local members = table.clone(live.members)
			table.insert(members, { accountId = accountId, characterId = characterId, joinedAt = at })
			return advanced(amended(live, at, { members = members, invites = without(live.invites, pending) }))
		end)
	end

	function PartyCore.decline(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, ACCOUNT_FIELDS, function(live, request, at, need): Result
			local pending = indexOf(live.invites, account(request.accountId, need))
			return if pending == nil
				then unchanged(live)
				else advanced(amended(live, at, { invites = without(live.invites, pending) }))
		end)
	end

	function PartyCore.leave(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, ACCOUNT_FIELDS, function(live, request, at, need): Result
			local accountId = account(request.accountId, need)
			local members = without(live.members, need(indexOf(live.members, accountId), "not_member"))
			if #members < MINIMUM_PARTY_MEMBERS then
				return advanced(amended(live, at, { members = {}, invites = {}, disbandedAt = at }))
			end
			local leaderId = if accountId == live.leaderId then successor(members, live.leaderId) else nil
			return advanced(amended(live, at, { members = members, leaderId = leaderId }))
		end)
	end

	function PartyCore.kick(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, TARGET_FIELDS, function(live, request, at, need): Result
			local index = need(indexOf(live.members, readTarget(live, request, request.by, need)), "not_member")
			return advanced(amended(live, at, { members = without(live.members, index) }))
		end)
	end

	function PartyCore.transferLeader(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, TARGET_FIELDS, function(live, request, at, need): Result
			local accountId = readTarget(live, request, request.by, need)
			need(indexOf(live.members, accountId), "not_member")
			demand(need, present(live.members, accountId) and present(live.members, live.leaderId), "member_absent")
			if live.leaderTransfer ~= nil and live.leaderTransfer.accountId == accountId then
				return unchanged(live)
			end
			local offered = table.clone(amended(live, at, {}))
			offered.leaderTransfer = { accountId = accountId, by = live.leaderId, at = at }
			return advanced(offered)
		end)
	end

	function PartyCore.acceptLeaderTransfer(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, PRESENT_FIELDS, function(live, request, at, need): Result
			local accountId = account(request.accountId, need)
			local transfer = need(live.leaderTransfer, "leader_transfer_unknown")
			demand(need, accountId == transfer.accountId, "transfer_recipient_mismatch")
			readCharacter(request, live.members[assert(indexOf(live.members, accountId))], need)
			return advanced(amended(live, at, { leaderId = accountId }))
		end)
	end

	function PartyCore.disband(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, DISBAND_FIELDS, function(live, request, at, need): Result
			readLeader(live, request.by, need)
			return advanced(amended(live, at, { members = {}, invites = {}, disbandedAt = at }))
		end)
	end

	function PartyCore.setLootMode(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, LOOT_MODE_FIELDS, function(live, request, at, need): Result
			readLeader(live, request.by, need)
			local lootMode = need(Read.lookup(LOOT_MODES, request.lootMode), "loot_mode_invalid")
			return if lootMode == live.lootMode
				then unchanged(live)
				else advanced(amended(live, at, { lootMode = lootMode }))
		end)
	end

	function PartyCore.markAbsent(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, ACCOUNT_FIELDS, function(live, request, at, need): Result
			local index = need(indexOf(live.members, account(request.accountId, need)), "not_member")
			local member = table.clone(live.members[index])
			if member.absentSince ~= nil then
				return unchanged(live)
			end
			member.absentSince = at
			return advanced(amended(live, at, { members = replaced(live.members, index, member) }))
		end)
	end

	function PartyCore.markPresent(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, PRESENT_FIELDS, function(live, request, at, need): Result
			local index = need(indexOf(live.members, account(request.accountId, need)), "not_member")
			local member = table.clone(live.members[index])
			local characterId = readCharacter(request, member, need)
			if member.absentSince == nil and (characterId == nil or member.characterId ~= nil) then
				return unchanged(live)
			end
			member.characterId = characterId or member.characterId
			member.absentSince = nil
			return advanced(amended(live, at, { members = replaced(live.members, index, member) }))
		end)
	end

	function PartyCore.sweep(stateValue: unknown, requestValue: unknown): (Result?, string?)
		return command(stateValue, requestValue, SWEEP_FIELDS, function(live, _request, _at, _need, changed): Result
			return if changed then advanced(live) else unchanged(live)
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
