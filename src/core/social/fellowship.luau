--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type Member = { userId: number, joinedAtSec: number, name: string }
export type Invite = { userId: number, invitedByUserId: number, expiresAtSec: number }
export type Creed = { pursuits: { string }, pace: string, welcome: string }
export type CreedDraft = { pursuits: { string }?, pace: string?, welcome: string? }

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
export type Audit = { kind: string, userId: number, fromUserId: number, atSec: number }
export type State = {
	schemaVersion: number,
	fellowshipId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	foundedAtSec: number,
	stewardUserId: number,
	members: { Member },
	invites: { Invite },
	officers: { number },
	stewardSeenAtSec: number,
	audit: { Audit },
	creed: CreedDraft,
	revision: number,
	lastClockSec: number,
	receipts: { [string]: string },
	receiptOrder: { string },
}
export type FoundRequest = {
	fellowshipId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	stewardUserId: number,
	stewardName: string,
}

export type Result = { ok: boolean, state: State?, replayed: boolean, reason: string? }

export type Config = {
	inviteTtlSec: number,
	maxMembers: number,
	maxOfficers: number,
	maxAudit: number,
	stewardAbsenceSec: number,
	maxInvites: number,
	maxReceipts: number,
	maxTime: number,
	maxNameLength: number,
	realms: { [string]: boolean },
	nameIds: { [string]: boolean },
	pursuits: { [string]: boolean },
	paces: { [string]: boolean },
	welcomes: { [string]: boolean },
	maxId: number,
	maxRevision: number,
	maxFingerprint: number,
	maxPursuits: number,
	requiredFounders: number,
}

local need, check = Read.need, Read.check
local freezeDeep = SocialShape.freezeDeep

local STATE_FIELDS = Fields.set(
	"schemaVersion",
	"fellowshipId",
	"nameId",
	"realmId",
	"homeSlotId",
	"foundedAtSec",
	"stewardUserId",
	"members",
	"invites",
	"officers",
	"stewardSeenAtSec",
	"audit",
	"creed",
	"revision",
	"lastClockSec",
	"receipts",
	"receiptOrder"
)
local MEMBER_FIELDS = Fields.set("userId", "joinedAtSec", "name")
local INVITE_FIELDS = Fields.set("userId", "invitedByUserId", "expiresAtSec")
local AUDIT_FIELDS = Fields.set("kind", "userId", "fromUserId", "atSec")
local CREED_FIELDS = Fields.set("pursuits", "pace", "welcome")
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
	local index = table.find(state.officers, userId)
	if index ~= nil then
		table.remove(state.officers, index)
	end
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

local function outcome(state: State?, replayed: boolean, reason: string?): Result
	local result: Result = { ok = reason == nil, state = state, replayed = replayed, reason = reason }
	return freezeDeep(result)
end

local function rejected(state: State?, reason: string): Result
	return outcome(state, false, reason)
end

local System = {}

function System.fellowship(config: Config)
	local SCHEMA_VERSION = 4
	local INVITE_TTL_SEC = config.inviteTtlSec
	local MAX_MEMBERS = config.maxMembers
	local MAX_OFFICERS = config.maxOfficers
	local MAX_AUDIT = config.maxAudit
	local STEWARD_ABSENCE_SEC = config.stewardAbsenceSec
	local MAX_INVITES = config.maxInvites
	local MAX_RECEIPTS = config.maxReceipts
	local MAX_TIME = config.maxTime
	local MAX_NAME_LENGTH = config.maxNameLength
	local REALMS = table.freeze(table.clone(config.realms))
	local NAME_IDS = table.freeze(table.clone(config.nameIds))
	local PURSUITS = table.freeze(table.clone(config.pursuits))
	local PACES = table.freeze(table.clone(config.paces))
	local WELCOMES = table.freeze(table.clone(config.welcomes))

	local FellowshipCore = {}

	function FellowshipCore.validCreed(pursuits: unknown, pace: unknown, welcome: unknown): Creed?
		local chosen = Read.uniqueArrayOf(pursuits, config.maxPursuits, function(id: unknown): string?
			return Read.known(PURSUITS, id)
		end, function(id: string): unknown
			return id
		end)
		local paceId, welcomeId = Read.known(PACES, pace), Read.known(WELCOMES, welcome)
		if chosen == nil or #chosen < 1 or paceId == nil or welcomeId == nil then
			return nil
		end
		table.sort(chosen)
		return { pursuits = chosen, pace = paceId, welcome = welcomeId }
	end

	local function creedDraft(value: Creed): CreedDraft
		return { pursuits = value.pursuits, pace = value.pace, welcome = value.welcome }
	end

	local function readUserId(value: unknown): number
		return need(Value.whole(value, 1, MAX_TIME))
	end

	local function readTime(value: unknown): number
		return need(Value.whole(value, 0, MAX_TIME))
	end

	local function readName(value: unknown): string
		return need(Value.opaque(value, MAX_NAME_LENGTH))
	end

	local function readCreed(value: unknown): CreedDraft
		local raw = need(Value.record(value, CREED_FIELDS, false, false))
		if next(raw) == nil then
			return {}
		end
		local pursuits = Value.dense(raw.pursuits, config.maxPursuits, false)
		return creedDraft(need(FellowshipCore.validCreed(pursuits, raw.pace, raw.welcome)))
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, true), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local stewardUserId = readUserId(raw.stewardUserId)
			local joined: { [number]: boolean } = {}
			local members = Read.records(raw.members, MAX_MEMBERS, MEMBER_FIELDS, function(row): Member
				local member: Member = {
					userId = readUserId(row.userId),
					joinedAtSec = readTime(row.joinedAtSec),
					name = readName(row.name),
				}
				check(not joined[member.userId])
				joined[member.userId] = true
				return member
			end, false)
			check(joined[stewardUserId] == true)
			local officers: { number } = {}
			for index, row in need(Value.dense(raw.officers, MAX_OFFICERS, false)) do
				local userId = readUserId(row)
				check(joined[userId] and userId ~= stewardUserId and table.find(officers, userId) == nil)
				officers[index] = userId
			end
			local ring = need(
				Receipts.ring(
					raw.receipts,
					Value.dense(raw.receiptOrder, MAX_RECEIPTS, false),
					MAX_RECEIPTS,
					config.maxId,
					config.maxFingerprint
				)
			)
			return {
				schemaVersion = SCHEMA_VERSION,
				fellowshipId = need(Value.opaque(raw.fellowshipId, config.maxId)),
				nameId = need(Read.known(NAME_IDS, raw.nameId)),
				realmId = need(Read.known(REALMS, raw.realmId)),
				homeSlotId = need(Value.opaque(raw.homeSlotId, config.maxId)),
				foundedAtSec = readTime(raw.foundedAtSec),
				stewardUserId = stewardUserId,
				members = members,
				invites = Read.records(raw.invites, MAX_INVITES, INVITE_FIELDS, function(row): Invite
					local invite: Invite = {
						userId = readUserId(row.userId),
						invitedByUserId = readUserId(row.invitedByUserId),
						expiresAtSec = readTime(row.expiresAtSec),
					}
					check(not joined[invite.userId] and invite.userId ~= invite.invitedByUserId)
					return invite
				end, false),
				officers = officers,
				stewardSeenAtSec = readTime(raw.stewardSeenAtSec),
				audit = Read.records(raw.audit, MAX_AUDIT, AUDIT_FIELDS, function(row): Audit
					check(row.kind == "claim")
					return {
						kind = "claim",
						userId = readUserId(row.userId),
						fromUserId = readUserId(row.fromUserId),
						atSec = readTime(row.atSec),
					}
				end, false),
				creed = readCreed(raw.creed),
				revision = need(Value.whole(raw.revision, 0, config.maxRevision)),
				lastClockSec = readTime(raw.lastClockSec),
				receipts = ring.receipts,
				receiptOrder = ring.receiptOrder,
			}
		end)
	end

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
		return if state == nil then rejected(nil, "invalid_request") else outcome(state, false)
	end

	function FellowshipCore.create(request: unknown, nowSec: unknown): Result
		return found(request, FOUND_FIELDS, nowSec, function(raw, now): { Member }
			return { { userId = readUserId(raw.stewardUserId), joinedAtSec = now, name = readName(raw.stewardName) } }
		end)
	end

	function FellowshipCore.createFromFormation(request: unknown, nowSec: unknown): Result
		return found(request, FORMATION_FIELDS, nowSec, function(raw, now): { Member }
			local seen: { [number]: boolean } = {}
			local members = Read.records(raw.founders, config.requiredFounders, FOUNDER_FIELDS, function(row): Member
				local userId = readUserId(row.userId)
				check(not seen[userId])
				seen[userId] = true
				return { userId = userId, joinedAtSec = now, name = readName(row.name) }
			end, false)
			check(#members == config.requiredFounders)
			return members
		end)
	end

	function FellowshipCore.projectState(value: unknown): State?
		return freezeDeep(copyState(value))
	end

	local function apply(state: State, event: Value.Raw, actor: number?, nowSec: number): string?
		local kind = event.kind
		local target = Value.whole(event.targetUserId, 1, MAX_TIME)
		local steward, officer = actor == state.stewardUserId, isOfficer(state, actor)
		if kind == "sweep" then
			return nil
		elseif kind == "accept" then
			local name = Value.opaque(event.actorName, MAX_NAME_LENGTH)
			local index = indexOf(state.invites, actor)
			if actor == nil or event.actorRealmId ~= state.realmId then
				return "realm_mismatch"
			elseif name == nil then
				return "invalid_event"
			elseif index == nil then
				return "invite_unknown"
			end
			table.remove(state.invites, index)
			table.insert(state.members, { userId = actor, joinedAtSec = nowSec, name = name })
			return nil
		elseif kind == "decline" then
			local index = indexOf(state.invites, actor)
			if index == nil then
				return "invite_unknown"
			end
			table.remove(state.invites, index)
			return nil
		elseif kind == "leave" then
			local index = indexOf(state.members, actor)
			if actor == nil or index == nil then
				return "forged_membership"
			elseif #state.members == 1 then
				return "last_member"
			end
			table.remove(state.members, index)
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
			if nowSec - state.stewardSeenAtSec < STEWARD_ABSENCE_SEC then
				return "steward_present"
			end
			table.insert(
				state.audit,
				{ kind = "claim", userId = actor, fromUserId = state.stewardUserId, atSec = nowSec }
			)
			install(state, actor, nowSec)
			if #state.audit > MAX_AUDIT then
				table.remove(state.audit, 1)
			end
			return nil
		elseif kind == "creed" then
			local creed = FellowshipCore.validCreed(event.pursuits, event.pace, event.welcome)
			if creed == nil then
				return "creed_invalid"
			end
			state.creed = creedDraft(creed)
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
			elseif indexOf(state.invites, target) ~= nil then
				return nil
			elseif #state.invites >= MAX_INVITES or #state.members >= MAX_MEMBERS then
				return "fellowship_full"
			end
			table.insert(
				state.invites,
				{ userId = target, invitedByUserId = actor, expiresAtSec = nowSec + INVITE_TTL_SEC }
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
			if ranked or #state.officers >= MAX_OFFICERS then
				return if ranked then "already_officer" else "officers_full"
			end
			table.insert(state.officers, target)
		elseif kind == "demote" then
			if not ranked then
				return "not_officer"
			end
			dropOfficer(state, target)
		elseif kind == "remove" then
			table.remove(state.members, index)
			dropOfficer(state, target)
		else
			install(state, target, nowSec)
		end
		return nil
	end

	function FellowshipCore.transition(previous: unknown, eventValue: unknown, nowSecValue: unknown): Result
		local state = copyState(previous)
		if state == nil then
			return rejected(nil, "invalid_state")
		end
		local candidate = Value.raw(eventValue)
		local fields = if candidate == nil then nil else Read.lookup(EVENT_FIELDS, candidate.kind)
		local event = if fields == nil then nil else Value.record(candidate, fields, true)
		local nowSec = Value.whole(nowSecValue, state.lastClockSec, MAX_TIME)
		local eventId: string? = if event == nil then nil else Value.opaque(event.eventId, config.maxId)
		if
			event == nil
			or nowSec == nil
			or eventId == nil
			or Value.whole(event.expectedRevision, 0, config.maxRevision) == nil
		then
			return rejected(state, "invalid_event")
		end
		local mark = fingerprint(event)
		local prior = state.receipts[eventId]
		if prior ~= nil then
			return if prior == mark then outcome(state, true) else rejected(state, "receipt_conflict")
		end
		if event.expectedRevision ~= state.revision then
			return rejected(state, "revision_conflict")
		end
		local invites: { Invite } = {}
		for _, invite in state.invites do
			if invite.expiresAtSec > nowSec then
				table.insert(invites, invite)
			end
		end
		state.invites = invites
		local kind, actor = event.kind, Value.whole(event.actorUserId, 1, MAX_TIME)
		local refusal = apply(state, event, actor, nowSec)
		if refusal ~= nil then
			return rejected(state, refusal)
		end
		if kind ~= "claim" and kind ~= "leave" and actor == state.stewardUserId then
			state.stewardSeenAtSec = nowSec
		end
		state.revision += 1
		state.lastClockSec = nowSec
		Receipts.remember(state, eventId, mark, MAX_RECEIPTS)
		return outcome(state, false)
	end

	FellowshipCore.SCHEMA_VERSION = SCHEMA_VERSION
	FellowshipCore.INVITE_TTL_SEC = INVITE_TTL_SEC
	FellowshipCore.MAX_MEMBERS = MAX_MEMBERS
	FellowshipCore.PURSUITS = PURSUITS
	FellowshipCore.PACES = PACES
	FellowshipCore.WELCOMES = WELCOMES
	FellowshipCore.MAX_OFFICERS = MAX_OFFICERS
	FellowshipCore.STEWARD_ABSENCE_SEC = STEWARD_ABSENCE_SEC
	FellowshipCore.MAX_NAME_LENGTH = MAX_NAME_LENGTH
	FellowshipCore.NAME_IDS = NAME_IDS
	FellowshipCore.REALMS = REALMS

	return freezeDeep(FellowshipCore)
end

return table.freeze(System)
