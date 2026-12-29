--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type Relations = {
	readAtSec: number,
	memberUserId: number,
	moderationEligible: boolean,
	blockedUserIds: { number },
	moderationDeniedUserIds: { number },
	optedOutUserIds: { number },
}

export type Admission = {
	members: { Relations },
	subject: Relations?,
}

export type Ticket = {
	userId: number,
	departedAtSec: number,
	expiresAtSec: number,
}

export type State = {
	schemaVersion: number,
	groupId: string,
	revision: number,
	lastClockSec: number,
	relationsReadAtSec: number,
	tickets: { Ticket },
	receipts: { [string]: string },
}

export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	recoveredUserId: number?,
}

export type Decision = {
	ok: boolean,
	reason: string?,
}

export type Request = { groupId: string, inviterUserId: number, candidateUserId: number }
export type Authority = { validate: (string, string, number, number, number) -> unknown }
export type MemberEvent = { kind: "depart" | "recover", eventId: string, expectedRevision: number, userId: number }
export type ReconcileEvent = { kind: "reconcile", eventId: string, expectedRevision: number, userId: nil }
export type Event = MemberEvent | ReconcileEvent
export type Config = {
	recoveryTtlSec: number,
	relationsMaxAgeSec: number,
	maxTickets: number,
	maxRoster: number,
	maxRevision: number,
	maxTime: number,
	maxId: number,
	maxFingerprint: number,
}

type UserSet = { [number]: boolean }
type Snapshot = { relations: Relations, blocked: UserSet, moderationDenied: UserSet, optedOut: UserSet }

local need, check = Read.need, Read.check
local freezeDeep = SocialShape.freezeDeep

local RELATIONS_FIELDS = Fields.set(
	"readAtSec",
	"memberUserId",
	"moderationEligible",
	"blockedUserIds",
	"moderationDeniedUserIds",
	"optedOutUserIds"
)
local TICKET_FIELDS = Fields.set("userId", "departedAtSec", "expiresAtSec")
local STATE_FIELDS =
	Fields.set("schemaVersion", "groupId", "revision", "lastClockSec", "relationsReadAtSec", "tickets", "receipts")
local REQUEST_FIELDS = Fields.set("groupId", "inviterUserId", "candidateUserId")
local ADMISSION_FIELDS = Fields.set("members", "subject")
local AUTHORITY_FIELDS = Fields.set("validate")
local MEMBER_EVENT_FIELDS = Fields.set("kind", "eventId", "expectedRevision", "userId")
local EVENT_FIELDS: { [string]: { [string]: boolean } } = {
	depart = MEMBER_EVENT_FIELDS,
	recover = MEMBER_EVENT_FIELDS,
	reconcile = Fields.set("kind", "eventId", "expectedRevision"),
}
local REASONS: { string } = {
	"invalid_state",
	"invalid_event",
	"invalid_request",
	"invalid_clock",
	"invalid_relations",
	"relations_missing",
	"relations_unread",
	"relations_stale",
	"relations_conflict",
	"relations_regressed",
	"revision_conflict",
	"revision_exhausted",
	"receipt_conflict",
	"inviter_unknown",
	"already_member",
	"self_target",
	"blocked",
	"moderation_denied",
	"privacy_denied",
	"admission_denied",
	"ticket_unknown",
}

local function answer(ok: boolean, reason: string?): Decision
	local decision: Decision = { ok = ok, reason = reason }
	return freezeDeep(decision)
end

local function ticketBefore(left: Ticket, right: Ticket): boolean
	if left.expiresAtSec ~= right.expiresAtSec then
		return left.expiresAtSec < right.expiresAtSec
	end
	return left.userId < right.userId
end

local function earliestRead(members: { Snapshot }, subject: Snapshot?, latest: number): number
	local earliest = if subject == nil then latest else math.min(latest, subject.relations.readAtSec)
	for _, member in members do
		earliest = math.min(earliest, member.relations.readAtSec)
	end
	return earliest
end

local function evaluate(
	members: { Snapshot },
	subject: Snapshot,
	candidateUserId: number,
	inviterUserId: number?
): string?
	if subject.relations.memberUserId ~= candidateUserId then
		return "relations_conflict"
	end
	local present, blocked, optedOut = false, false, false
	local moderationDenied = not subject.relations.moderationEligible
	for _, member in members do
		local memberUserId = member.relations.memberUserId
		if memberUserId == candidateUserId then
			return "already_member"
		end
		present = present or memberUserId == inviterUserId
		blocked = blocked or member.blocked[candidateUserId] or subject.blocked[memberUserId]
		moderationDenied = moderationDenied
			or member.moderationDenied[candidateUserId]
			or subject.moderationDenied[memberUserId]
		optedOut = optedOut or member.optedOut[candidateUserId] or subject.optedOut[memberUserId]
	end
	return if inviterUserId == candidateUserId
		then "self_target"
		elseif inviterUserId ~= nil and not present then "inviter_unknown"
		elseif blocked then "blocked"
		elseif moderationDenied then "moderation_denied"
		elseif optedOut then "privacy_denied"
		else nil
end

local function authorityValid(
	authority: Authority?,
	groupId: string,
	operation: string,
	actorUserId: number,
	subjectUserId: number,
	nowSec: number
): boolean
	local raw = Value.record(authority, AUTHORITY_FIELDS, false, false)
	if authority == nil or raw == nil or type(raw.validate) ~= "function" then
		return false
	end
	return authority.validate(groupId, operation, actorUserId, subjectUserId, nowSec) == true
end

local function denies(member: Snapshot, userId: number): boolean
	return member.blocked[userId] or member.moderationDenied[userId] or member.optedOut[userId] or false
end

local function rowsOf(value: unknown, maximum: number): Value.Raw?
	local count = SocialShape.denseLength(value)
	return if count == nil or count > maximum then nil else Value.raw(value)
end

local System = {}

function System.subjectAllows(own: Relations, candidateUserId: number, memberUserIds: { number }): Decision
	local function lists(userIds: { number }): boolean
		for _, memberUserId in memberUserIds do
			if table.find(userIds, memberUserId) ~= nil then
				return true
			end
		end
		return false
	end
	local refusal = if own.memberUserId ~= candidateUserId
		then "relations_conflict"
		elseif lists(own.blockedUserIds) then "blocked"
		elseif not own.moderationEligible or lists(own.moderationDeniedUserIds) then "moderation_denied"
		elseif lists(own.optedOutUserIds) then "privacy_denied"
		else nil
	return answer(refusal == nil, refusal)
end

function System.group(config: Config)
	local SCHEMA_VERSION = 1
	local RECOVERY_TTL_SEC = config.recoveryTtlSec
	local RELATIONS_MAX_AGE_SEC = config.relationsMaxAgeSec
	local MAX_TICKETS = config.maxTickets
	local MAX_ROSTER = config.maxRoster
	local MAX_REVISION = config.maxRevision
	local MAX_TIME = config.maxTime

	local function readUserId(value: unknown): number
		return need(Value.whole(value, 1, MAX_TIME))
	end

	local function readUserIds(value: unknown): ({ number }, UserSet)
		local listed: { number } = {}
		local index: UserSet = {}
		for position, row in need(Value.dense(value, math.huge, false)) do
			local userId = readUserId(row)
			check(position == 1 or userId > listed[position - 1])
			listed[position], index[userId] = userId, true
		end
		return listed, index
	end

	local function copyRelations(value: unknown, nowSec: number): (Snapshot?, string?)
		local snapshot = Read.from(Value.record(value, RELATIONS_FIELDS, false, false), function(raw): Snapshot
			local blockedUserIds, blocked = readUserIds(raw.blockedUserIds)
			local moderationDeniedUserIds, moderationDenied = readUserIds(raw.moderationDeniedUserIds)
			local optedOutUserIds, optedOut = readUserIds(raw.optedOutUserIds)
			return {
				relations = {
					readAtSec = need(Value.whole(raw.readAtSec, 0, MAX_TIME)),
					memberUserId = readUserId(raw.memberUserId),
					moderationEligible = need(SocialShape.boolean(raw.moderationEligible)),
					blockedUserIds = blockedUserIds,
					moderationDeniedUserIds = moderationDeniedUserIds,
					optedOutUserIds = optedOutUserIds,
				},
				blocked = blocked,
				moderationDenied = moderationDenied,
				optedOut = optedOut,
			}
		end)
		if snapshot == nil then
			return nil, "invalid_relations"
		end
		local age = nowSec - snapshot.relations.readAtSec
		if age < 0 or age > RELATIONS_MAX_AGE_SEC then
			return nil, if age < 0 then "relations_unread" else "relations_stale"
		end
		return snapshot, nil
	end

	local function copyAdmission(value: unknown, nowSec: number): ({ Snapshot }?, Snapshot?, string)
		local raw = Value.record(value, ADMISSION_FIELDS, false, false)
		local rows = if raw == nil then nil else rowsOf(raw.members, MAX_ROSTER)
		if raw == nil or rows == nil then
			return nil, nil, "invalid_relations"
		end
		if next(rows) == nil then
			return nil, nil, "relations_missing"
		end
		local members: { Snapshot } = {}
		local seen: UserSet = {}
		for _, candidate in rows do
			local snapshot, reason = copyRelations(candidate, nowSec)
			if snapshot == nil or seen[snapshot.relations.memberUserId] then
				return nil, nil, reason or "relations_conflict"
			end
			seen[snapshot.relations.memberUserId] = true
			table.insert(members, snapshot)
		end
		if raw.subject == nil then
			return members, nil, "relations_missing"
		end
		local subject, reason = copyRelations(raw.subject, nowSec)
		return if subject == nil then nil else members, subject, reason or ""
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, false, false), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local clock = need(Value.whole(raw.lastClockSec, 0, MAX_TIME))
			local tickets: { Ticket } = {}
			local seen: UserSet = {}
			for index, row in need(Value.dense(raw.tickets, MAX_TICKETS, false)) do
				local fields = need(Value.record(row, TICKET_FIELDS, false, false))
				local ticket: Ticket = {
					userId = readUserId(fields.userId),
					departedAtSec = need(Value.whole(fields.departedAtSec, 0, clock)),
					expiresAtSec = need(Value.whole(fields.expiresAtSec, 0, MAX_TIME)),
				}
				check(
					ticket.expiresAtSec == ticket.departedAtSec + RECOVERY_TTL_SEC
						and not seen[ticket.userId]
						and (index == 1 or ticketBefore(tickets[index - 1], ticket))
				)
				seen[ticket.userId], tickets[index] = true, ticket
			end
			return {
				schemaVersion = SCHEMA_VERSION,
				groupId = need(Value.opaque(raw.groupId, config.maxId)),
				revision = need(Value.whole(raw.revision, 0, MAX_REVISION)),
				lastClockSec = clock,
				relationsReadAtSec = need(Value.whole(raw.relationsReadAtSec, 0, MAX_TIME)),
				tickets = tickets,
				receipts = need(Receipts.marks(raw.receipts, config.maxId, config.maxFingerprint)),
			}
		end)
	end

	local function readRequest(value: unknown): Request?
		return Read.from(Value.record(value, REQUEST_FIELDS, false, false), function(raw): Request
			return {
				groupId = need(Value.opaque(raw.groupId, config.maxId)),
				inviterUserId = readUserId(raw.inviterUserId),
				candidateUserId = readUserId(raw.candidateUserId),
			}
		end)
	end

	local function readEvent(value: unknown): Event?
		return Read.from(Value.raw(value), function(raw): Event
			local kind = raw.kind
			check(SocialShape.onlyFields(raw, need(Read.lookup(EVENT_FIELDS, kind))))
			local eventId = need(Value.opaque(raw.eventId, config.maxId))
			local expectedRevision = need(Value.whole(raw.expectedRevision, 0, MAX_REVISION))
			if kind ~= "depart" and kind ~= "recover" then
				return { kind = "reconcile", eventId = eventId, expectedRevision = expectedRevision, userId = nil }
			end
			return {
				kind = kind,
				eventId = eventId,
				expectedRevision = expectedRevision,
				userId = readUserId(raw.userId),
			}
		end)
	end

	local function prune(state: State, nowSec: number, members: { Snapshot })
		local tickets: { Ticket } = {}
		for _, ticket in state.tickets do
			local denied = Read.indexOf(members, function(member: Snapshot): boolean
				return denies(member, ticket.userId)
			end)
			if nowSec < ticket.expiresAtSec and denied == nil then
				table.insert(tickets, ticket)
			end
		end
		state.tickets = tickets
	end

	local function ticketIndex(state: State, userId: number): number?
		return Read.indexOf(state.tickets, function(ticket: Ticket): boolean
			return ticket.userId == userId
		end)
	end

	local function outcome(state: State?, replayed: boolean, reason: string?, recoveredUserId: number?): Result
		local result: Result = {
			ok = reason == nil,
			state = state,
			replayed = replayed,
			reason = reason,
			recoveredUserId = recoveredUserId,
		}
		return freezeDeep(result)
	end

	local function rejected(state: State?, reason: string): Result
		return outcome(state, false, reason)
	end

	local GroupCore = {}

	function GroupCore.emptyState(groupId: unknown): State?
		local id = Value.opaque(groupId, config.maxId)
		if id == nil then
			return nil
		end
		return freezeDeep({
			schemaVersion = SCHEMA_VERSION,
			groupId = id,
			revision = 0,
			lastClockSec = 0,
			relationsReadAtSec = 0,
			tickets = {},
			receipts = {},
		})
	end

	function GroupCore.projectState(value: unknown): State?
		return freezeDeep(copyState(value))
	end

	function GroupCore.projectRelations(value: unknown, nowSecValue: unknown): Relations?
		local nowSec = Value.whole(nowSecValue, 0, MAX_TIME)
		local snapshot = if nowSec == nil then nil else copyRelations(value, nowSec)
		return if snapshot == nil then nil else freezeDeep(snapshot.relations)
	end

	function GroupCore.admit(
		admissionValue: unknown,
		requestValue: unknown,
		nowSecValue: unknown,
		groupAuthority: Authority?
	): Decision
		local nowSec = Value.whole(nowSecValue, 0, MAX_TIME)
		if nowSec == nil then
			return answer(false, "invalid_clock")
		end
		local request = readRequest(requestValue)
		if request == nil then
			return answer(false, "invalid_request")
		end
		local members, subject, reason = copyAdmission(admissionValue, nowSec)
		if members == nil or subject == nil then
			return answer(false, reason)
		end
		local inviterUserId, candidateUserId = request.inviterUserId, request.candidateUserId
		local refusal = evaluate(members, subject, candidateUserId, inviterUserId)
		if refusal ~= nil then
			return answer(false, refusal)
		end
		local admitted =
			authorityValid(groupAuthority, request.groupId, "admit", inviterUserId, candidateUserId, nowSec)
		return answer(admitted, if admitted then nil else "admission_denied")
	end

	function GroupCore.visibleRoster(relationsValue: unknown, rosterValue: unknown, nowSecValue: unknown): { number }?
		local nowSec = Value.whole(nowSecValue, 0, MAX_TIME)
		local viewer = if nowSec == nil then nil else copyRelations(relationsValue, nowSec)
		if viewer == nil then
			return nil
		end
		local visible: { number } = {}
		local seen: UserSet = {}
		return freezeDeep(Read.from(rowsOf(rosterValue, MAX_ROSTER), function(rows): { number }
			for _, row in rows do
				local userId = readUserId(row)
				check(not seen[userId])
				seen[userId] = true
				if
					viewer.relations.moderationEligible
					and (userId == viewer.relations.memberUserId or not denies(viewer, userId))
				then
					table.insert(visible, userId)
				end
			end
			return visible
		end))
	end

	function GroupCore.transition(
		previousStateValue: unknown,
		eventValue: unknown,
		nowSecValue: unknown,
		admissionValue: unknown,
		groupAuthority: Authority?
	): Result
		local state = copyState(previousStateValue)
		if state == nil then
			return rejected(nil, "invalid_state")
		end
		local event = readEvent(eventValue)
		if event == nil then
			return rejected(state, "invalid_event")
		end
		local nowSec = Value.whole(nowSecValue, state.lastClockSec, MAX_TIME)
		if nowSec == nil then
			return rejected(state, "invalid_clock")
		end
		local members, subject, reason = copyAdmission(admissionValue, nowSec)
		if members == nil then
			return rejected(state, reason)
		end
		local readAtSec = earliestRead(members, subject, MAX_TIME)
		if readAtSec < state.relationsReadAtSec then
			return rejected(state, "relations_regressed")
		end
		local kind, userId = event.kind, event.userId
		local mark = Receipts.fingerprint(kind, event.expectedRevision, userId)
		local prior = state.receipts[event.eventId]
		if prior ~= nil then
			return if prior ~= mark then rejected(state, "receipt_conflict") else outcome(state, true)
		end
		if event.expectedRevision ~= state.revision then
			return rejected(state, "revision_conflict")
		end
		if state.revision >= MAX_REVISION then
			return rejected(state, "revision_exhausted")
		end

		if userId == nil then
			prune(state, nowSec, members)
		elseif subject == nil then
			return rejected(state, "relations_missing")
		elseif kind == "depart" then
			if subject.relations.memberUserId ~= userId then
				return rejected(state, "relations_conflict")
			end
			if not authorityValid(groupAuthority, state.groupId, kind, userId, userId, nowSec) then
				return rejected(state, "admission_denied")
			end
			if nowSec + RECOVERY_TTL_SEC > MAX_TIME then
				return rejected(state, "invalid_clock")
			end
			state.tickets[ticketIndex(state, userId) or #state.tickets + 1] =
				{ userId = userId, departedAtSec = nowSec, expiresAtSec = nowSec + RECOVERY_TTL_SEC }
			prune(state, nowSec, members)
			table.sort(state.tickets, ticketBefore)
			if #state.tickets > MAX_TICKETS then
				table.remove(state.tickets, 1)
			end
		else
			local refusal = evaluate(members, subject, userId, nil)
			if refusal ~= nil then
				return rejected(state, refusal)
			end
			prune(state, nowSec, members)
			local index = ticketIndex(state, userId)
			if index == nil then
				return rejected(state, "ticket_unknown")
			end
			if not authorityValid(groupAuthority, state.groupId, kind, userId, userId, nowSec) then
				return rejected(state, "admission_denied")
			end
			table.remove(state.tickets, index)
		end

		state.revision += 1
		state.lastClockSec = nowSec
		state.relationsReadAtSec = readAtSec
		state.receipts[event.eventId] = mark
		return outcome(state, false, nil, if kind == "recover" then userId else nil)
	end

	GroupCore.SCHEMA_VERSION = SCHEMA_VERSION
	GroupCore.RECOVERY_TTL_SEC = RECOVERY_TTL_SEC
	GroupCore.RELATIONS_MAX_AGE_SEC = RELATIONS_MAX_AGE_SEC
	GroupCore.MAX_TICKETS = MAX_TICKETS
	GroupCore.MAX_ROSTER = MAX_ROSTER
	GroupCore.MAX_REVISION = MAX_REVISION
	GroupCore.MAX_TIME = MAX_TIME
	GroupCore.REASONS = freezeDeep(table.clone(REASONS))

	return freezeDeep(GroupCore)
end

return table.freeze(System)
