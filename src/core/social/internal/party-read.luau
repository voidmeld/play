--!strict
--!native

local Codec = require("../../../kernel/codec")
local Fields = require("../../internal/fields")
local Read = require("../../internal/read")
local Value = require("../../../kernel/value")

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

local demand = Read.demand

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
local TRANSFER_FIELDS = Fields.set("accountId", "by", "at")
local LOOT_MODES: { [string]: LootMode } = { round_robin = "round_robin", need_greed = "need_greed" }

return function(limits: Config)
	local MAX_TEXT, MAX_AT = limits.maxText, limits.maxAt
	local live: { [unknown]: State } = setmetatable({}, { __mode = "kv" })

	local function admit(state: State): State
		if state.disbandedAt == nil and #state.members > 0 and #state.members + #state.invites <= limits.maxMembers then
			live[state] = state
		end
		return Value.freezeDeep(state)
	end

	local function timestamp(value: unknown): number?
		return if type(value) == "number" and value >= 0 and value <= MAX_AT and Value.finite(value) then value else nil
	end

	local function account(value: unknown, need: Need): string
		return need(Value.opaque(value, MAX_TEXT), "account_invalid")
	end

	local function optionalAccount(value: unknown, need: Need): string?
		return if value == nil then nil else account(value, need)
	end

	local function optionalTime(value: unknown, need: Need): number?
		return if value == nil then nil else need(timestamp(value), "time_invalid")
	end

	local function realm(value: unknown, need: Need): string
		return need(Read.known(limits.realms, value), "realm_unknown")
	end

	local function readMember(value: unknown, need: Need): Member
		local raw = need(Value.record(value, MEMBER_FIELDS, false, false), "member_shape_invalid")
		local accountId, characterId = account(raw.accountId, need), optionalAccount(raw.characterId, need)
		return {
			accountId = accountId,
			characterId = characterId,
			joinedAt = need(timestamp(raw.joinedAt), "time_invalid"),
			absentSince = optionalTime(raw.absentSince, need),
		}
	end

	local function readInvite(value: unknown, need: Need): Invite
		local raw = need(Value.record(value, INVITE_FIELDS, false, false), "invite_shape_invalid")
		local accountId, invitedBy = account(raw.accountId, need), account(raw.invitedBy, need)
		return { accountId = accountId, invitedBy = invitedBy, at = need(timestamp(raw.at), "time_invalid") }
	end

	local function build(raw: Value.Raw, need: Need): State
		local partyId = need(Value.opaque(raw.partyId, MAX_TEXT), "party_id_invalid")
		local realmId, leaderId = realm(raw.realmId, need), account(raw.leaderId, need)
		local lootMode = need(Read.lookup(LOOT_MODES, raw.lootMode), "loot_mode_invalid")
		local lootCursor = optionalAccount(raw.lootCursor, need)
		local createdAt = need(timestamp(raw.createdAt), "time_invalid")
		local lastAt = need(timestamp(raw.lastAt), "time_invalid")
		demand(need, lastAt >= createdAt, "time_regressed")
		local disbandedAt = optionalTime(raw.disbandedAt, need)

		local members: { Member } = {}
		local seen: { [string]: boolean } = {}
		for index, row in need(Value.dense(raw.members, math.huge, false), "state_shape_invalid") do
			local member = readMember(row, need)
			demand(need, not seen[member.accountId], "member_duplicate")
			seen[member.accountId], members[index] = true, member
		end
		local invites: { Invite } = {}
		local invited: { [string]: boolean } = {}
		for index, row in need(Value.dense(raw.invites, math.huge, false), "state_shape_invalid") do
			local invite = readInvite(row, need)
			demand(need, not invited[invite.accountId], "invite_duplicate")
			demand(need, not seen[invite.accountId], "invite_targets_member")
			invited[invite.accountId], invites[index] = true, invite
		end
		if disbandedAt ~= nil then
			demand(need, #members + #invites == 0, "state_invalid")
		else
			demand(need, #members >= 1, "members_empty")
			demand(need, #members + #invites <= limits.maxMembers, "members_overfull")
			need(seen[leaderId], "leader_not_member")
		end

		local state: State = {
			partyId = partyId,
			realmId = realmId,
			leaderId = leaderId,
			members = members,
			invites = invites,
			lootMode = lootMode,
			lootCursor = lootCursor,
			createdAt = createdAt,
			lastAt = lastAt,
			disbandedAt = disbandedAt,
		}
		if raw.leaderTransfer ~= nil then
			local invalid = "leader_transfer_invalid"
			local transfer = need(Value.record(raw.leaderTransfer, TRANSFER_FIELDS, false, false), invalid)
			local accountId = need(Value.opaque(transfer.accountId, MAX_TEXT), invalid)
			local at = need(timestamp(transfer.at), invalid)
			demand(
				need,
				at <= lastAt
					and transfer.by == leaderId
					and accountId ~= leaderId
					and seen[accountId]
					and disbandedAt == nil,
				invalid
			)
			state.leaderTransfer = { accountId = accountId, by = leaderId, at = at }
		end
		return admit(state)
	end

	return {
		lootModes = LOOT_MODES,
		timestamp = timestamp,
		account = account,
		optionalAccount = optionalAccount,
		realm = realm,
		build = build,
		admit = admit,
		read = function(value: unknown, need: Need): State
			local known = live[value]
			return if known ~= nil and limits.realms[known.realmId]
				then known
				else build(need(Value.record(value, STATE_FIELDS, false, false), "state_shape_invalid"), need)
		end,
		project = function(value: unknown): (State?, string?)
			return Codec.project(Value.record(value, STATE_FIELDS, false, false), "state_shape_invalid", build)
		end,
	}
end
