--!strict
--!native

local FellowshipRead = require("./internal/fellowship-read")
local Fields = require("../internal/fields")
local Ledger = require("./internal/ledger")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type Member = FellowshipRead.Member
export type Invite = FellowshipRead.Invite
export type Creed = FellowshipRead.Creed
export type CreedDraft = FellowshipRead.CreedDraft

export type FormationRequest = {
	fellowshipId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	founders: { { userId: number, name: string } },
}
export type Event = {
	kind: string,
	eventId: string,
	expectedRevision: number,
	actorUserId: number,
	targetUserId: number,
	targetRealmId: string,
	actorRealmId: string,
	actorName: string,
	pursuits: { string }?,
	pace: string,
	welcome: string,
}
export type EventDraft = {
	kind: string,
	eventId: string,
	expectedRevision: number,
	actorUserId: number,
	targetUserId: number?,
	pursuits: unknown,
	pace: unknown,
	welcome: unknown,
}
export type Audit = FellowshipRead.Audit
export type State = FellowshipRead.State
export type FoundRequest = {
	fellowshipId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	stewardUserId: number,
	stewardName: string,
}

export type Result = { ok: boolean, state: State?, replayed: boolean, reason: string? }

export type Config = FellowshipRead.Config

local need, check = Read.need, Read.check
local freezeDeep = SocialShape.freezeDeep

local FOUNDER_FIELDS = Fields.set("userId", "name")
local FOUND_FIELDS = Fields.set("fellowshipId", "nameId", "realmId", "homeSlotId", "stewardUserId", "stewardName")
local FORMATION_FIELDS = Fields.set("fellowshipId", "nameId", "realmId", "homeSlotId", "founders")

local function eventFields(...: string): { [string]: boolean }
	return Fields.set("kind", "eventId", "expectedRevision", ...)
end

local ACTOR_FIELDS = eventFields("actorUserId")
local TARGET_FIELDS = eventFields("actorUserId", "targetUserId")
local EVENT_FIELDS: { [string]: { [string]: boolean } } = {
	creed = eventFields("actorUserId", "pursuits", "pace", "welcome"),
	promote = TARGET_FIELDS,
	demote = TARGET_FIELDS,
	claim = ACTOR_FIELDS,
	seen = ACTOR_FIELDS,
	invite = eventFields("actorUserId", "targetUserId", "targetRealmId"),
	accept = eventFields("actorUserId", "actorRealmId", "actorName"),
	decline = ACTOR_FIELDS,
	leave = ACTOR_FIELDS,
	remove = TARGET_FIELDS,
	transfer = TARGET_FIELDS,
	sweep = eventFields(),
}
local DELEGATED = Fields.set("invite", "remove", "creed")
local MARKED = { "actorUserId", "targetUserId", "targetRealmId", "actorRealmId", "pace", "welcome" }

local function indexOf(rows: { read [number]: { read userId: number } }, userId: number?): number?
	for index, row in rows do
		if row.userId == userId then
			return index
		end
	end
	return nil
end

local function isOfficer(state: State, userId: number?): boolean
	return userId ~= nil and table.find(state.officers, userId) ~= nil
end

local function dropOfficer(state: State, userId: number)
	state.officers = Ledger.without(state.officers, table.find(state.officers, userId))
end

local function install(state: State, stewardUserId: number, nowSec: number)
	dropOfficer(state, stewardUserId)
	state.stewardUserId = stewardUserId
	state.stewardSeenAtSec = nowSec
end

local function fingerprint(event: Value.Raw): string
	local parts = Receipts.labeled(event, MARKED)
	if type(event.pursuits) == "table" then
		local listed = assert(SocialShape.array(event.pursuits, SocialShape.string))
		table.sort(listed)
		table.insert(parts, "pursuits=" .. table.concat(listed, ","))
	end
	return table.concat(parts, "|")
end

local System = {}

function System.fellowship(config: Config)
	config = table.clone(config)
	local SCHEMA_VERSION = 4
	local MAX_TIME = config.maxTime
	local read = FellowshipRead(config)
	local REALMS, NAME_IDS, copyState = read.realms, read.nameIds, read.state
	local readUserId, readTime, readName = read.userId, read.time, read.name

	local FellowshipCore = {
		SCHEMA_VERSION = SCHEMA_VERSION,
		INVITE_TTL_SEC = config.inviteTtlSec,
		MAX_MEMBERS = config.maxMembers,
		PURSUITS = read.pursuits,
		PACES = read.paces,
		WELCOMES = read.welcomes,
		MAX_OFFICERS = config.maxOfficers,
		STEWARD_ABSENCE_SEC = config.stewardAbsenceSec,
		MAX_NAME_LENGTH = config.maxNameLength,
		NAME_IDS = NAME_IDS,
		REALMS = REALMS,
	}

	function FellowshipCore.validCreed(pursuits: unknown, pace: unknown, welcome: unknown): Creed?
		return read.creed(pursuits, pace, welcome)
	end

	local function apply(state: State, event: Value.Raw, actor: number?, nowSec: number): string?
		local kind, invites = event.kind, state.invites
		local target = Value.whole(event.targetUserId, 1, MAX_TIME)
		local steward, officer = actor == state.stewardUserId, isOfficer(state, actor)
		if kind == "sweep" then
			return nil
		elseif kind == "accept" or kind == "decline" then
			local name, index = readName(event.actorName), indexOf(invites, actor)
			if kind == "accept" and (actor == nil or event.actorRealmId ~= state.realmId) then
				return "realm_mismatch"
			elseif kind == "accept" and name == nil then
				return "invalid_event"
			elseif index == nil then
				return "invite_unknown"
			end
			table.remove(invites, index)
			if kind == "accept" and actor ~= nil and name ~= nil then
				state.members = Ledger.with(state.members, { userId = actor, joinedAtSec = nowSec, name = name })
			end
			return nil
		elseif kind == "leave" then
			local index = indexOf(state.members, actor)
			if actor == nil or index == nil then
				return "forged_membership"
			elseif #state.members == 1 then
				return "last_member"
			end
			state.members = Ledger.without(state.members, index)
			dropOfficer(state, actor)
			if steward then
				local successor = Read.indexOf(state.members, function(member: Member): boolean
					return isOfficer(state, member.userId)
				end)
				install(state, state.members[successor or 1].userId, nowSec)
			end
			return nil
		elseif
			actor == nil
			or not (if kind == "claim" then officer else steward or officer and DELEGATED[tostring(kind)])
		then
			return "forged_membership"
		elseif kind == "claim" then
			if nowSec - state.stewardSeenAtSec < config.stewardAbsenceSec then
				return "steward_present"
			end
			state.audit = table.clone(state.audit)
			local entry: Audit = { kind = "claim", userId = actor, fromUserId = state.stewardUserId, atSec = nowSec }
			Receipts.push(state.audit, entry, config.maxAudit)
			install(state, actor, nowSec)
			return nil
		elseif kind == "creed" then
			local creed = FellowshipCore.validCreed(event.pursuits, event.pace, event.welcome)
			if creed == nil then
				return "creed_invalid"
			end
			state.creed = { pursuits = creed.pursuits, pace = creed.pace, welcome = creed.welcome }
			return nil
		elseif kind == "seen" then
			return nil
		end
		local index, ranked = indexOf(state.members, target), isOfficer(state, target)
		if kind == "invite" then
			if target == nil then
				return "forged_membership"
			elseif event.targetRealmId ~= state.realmId then
				return "realm_mismatch"
			elseif index ~= nil then
				return "already_member"
			elseif indexOf(invites, target) ~= nil then
				return nil
			elseif #invites >= config.maxInvites or #state.members >= config.maxMembers then
				return "fellowship_full"
			end
			table.insert(
				invites,
				{ userId = target, invitedByUserId = actor, expiresAtSec = nowSec + config.inviteTtlSec }
			)
			return nil
		end
		if
			target == nil
			or index == nil
			or target == state.stewardUserId
			or kind == "remove" and not steward and ranked
		then
			return "target_invalid"
		elseif kind == "promote" then
			if ranked or #state.officers >= config.maxOfficers then
				return if ranked then "already_officer" else "officers_full"
			end
			state.officers = Ledger.with(state.officers, target)
		elseif kind == "demote" then
			if not ranked then
				return "not_officer"
			end
			dropOfficer(state, target)
		elseif kind == "remove" then
			state.members = Ledger.without(state.members, index)
			dropOfficer(state, target)
		else
			install(state, target, nowSec)
		end
		return nil
	end

	local step, admit = Ledger.steps({
		limits = config,
		events = EVENT_FIELDS,
		decode = copyState,
		sound = function(state: State): boolean
			local newest = state.members[#state.members].userId
			for _, invite in state.invites do
				if invite.expiresAtSec > MAX_TIME or invite.userId == newest then
					return false
				end
			end
			return #state.members <= config.maxMembers
		end,
		head = function(state: State): Ledger.Head
			return state
		end,
		mark = fingerprint,
		apply = function(state: State, event: Value.Raw, nowSec: number): string?
			local invites: { Invite } = {}
			for _, invite in state.invites do
				if invite.expiresAtSec > nowSec then
					table.insert(invites, invite)
				end
			end
			state.invites = invites
			local kind, actor = event.kind, Value.whole(event.actorUserId, 1, MAX_TIME)
			local refusal = apply(state, event, actor, nowSec)
			if refusal == nil and kind ~= "claim" and kind ~= "leave" and actor == state.stewardUserId then
				state.stewardSeenAtSec = nowSec
			end
			return refusal
		end,
	})

	local function found(
		request: unknown,
		fields: { [string]: boolean },
		nowSec: unknown,
		readMembers: (Value.Raw, number) -> { Member }
	): Result
		local state = Read.from(Value.record(request, fields, true), function(raw): State
			local now = readTime(nowSec)
			local members = readMembers(raw, now)
			local stewardUserId = members[1].userId
			return {
				schemaVersion = SCHEMA_VERSION,
				fellowshipId = need(Value.opaque(raw.fellowshipId, config.maxId)),
				nameId = need(Read.known(NAME_IDS, raw.nameId)),
				realmId = need(Read.known(REALMS, raw.realmId)),
				homeSlotId = need(Value.opaque(raw.homeSlotId, config.maxId)),
				foundedAtSec = now,
				stewardUserId = stewardUserId,
				members = members,
				invites = {},
				officers = {},
				stewardSeenAtSec = now,
				audit = {},
				creed = {},
				revision = 0,
				lastClockSec = now,
				receipts = {},
				receiptOrder = {},
			}
		end)
		return Ledger.outcome(state, false, if state == nil then "invalid_request" else nil)
	end

	function FellowshipCore.create(request: unknown, nowSec: unknown): Result
		return found(request, FOUND_FIELDS, nowSec, function(raw, now): { Member }
			return {
				{ userId = readUserId(raw.stewardUserId), joinedAtSec = now, name = need(readName(raw.stewardName)) },
			}
		end)
	end

	function FellowshipCore.createFromFormation(request: unknown, nowSec: unknown): Result
		return found(request, FORMATION_FIELDS, nowSec, function(raw, now): { Member }
			local seen: { [number]: boolean } = {}
			local members = Read.records(raw.founders, config.requiredFounders, FOUNDER_FIELDS, function(row): Member
				local userId = readUserId(row.userId)
				check(not seen[userId])
				seen[userId] = true
				return { userId = userId, joinedAtSec = now, name = need(readName(row.name)) }
			end, false)
			check(#members == config.requiredFounders)
			return members
		end)
	end

	function FellowshipCore.projectState(value: unknown): State?
		local state = copyState(value)
		return if state == nil then nil else admit(state)
	end

	function FellowshipCore.transition(previous: unknown, eventValue: unknown, nowSecValue: unknown): Result
		return step(previous, eventValue, nowSecValue)
	end

	return freezeDeep(FellowshipCore)
end

return table.freeze(System)
