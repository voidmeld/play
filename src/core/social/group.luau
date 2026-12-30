--!strict
--!native

local Fields = require("../internal/fields")
local Ledger = require("./internal/ledger")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local RelationsReader = require("./internal/relations")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type Relations = RelationsReader.Relations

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
export type Config = RelationsReader.Config

local need, check = Read.need, Read.check
local freezeDeep = SocialShape.freezeDeep

local TICKET_FIELDS = Fields.set("userId", "departedAtSec", "expiresAtSec")
local STATE_FIELDS =
	Fields.set("schemaVersion", "groupId", "revision", "lastClockSec", "relationsReadAtSec", "tickets", "receipts")
local REQUEST_FIELDS = Fields.set("groupId", "inviterUserId", "candidateUserId")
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

local System = {}

function System.subjectAllows(own: Relations, candidateUserId: number, memberUserIds: { number }): Decision
	local function lists(userIds: { number }): boolean
		for _, userId in userIds do
			if table.find(memberUserIds, userId) ~= nil then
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
	config = table.clone(config)
	local SCHEMA_VERSION = 1
	local RECOVERY_TTL_SEC = config.recoveryTtlSec
	local MAX_REVISION = config.maxRevision
	local MAX_TIME = config.maxTime
	local relations = RelationsReader(config)

	local function readUserId(value: unknown): number
		return need(Value.whole(value, 1, MAX_TIME))
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, false, false), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local clock = need(Value.whole(raw.lastClockSec, 0, MAX_TIME))
			local tickets: { Ticket } = {}
			local seen: { [number]: boolean } = {}
			for index, row in need(Value.dense(raw.tickets, config.maxTickets, false)) do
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

	local project, admit = Ledger.trust(config, copyState)

	local function unexpired(tickets: { Ticket }, nowSec: number, members: { Relations }): { Ticket }
		local kept: { Ticket } = {}
		for _, ticket in tickets do
			local denied = nowSec >= ticket.expiresAtSec
			for _, member in members do
				denied = denied or relations.denies(member, ticket.userId)
			end
			if not denied then
				table.insert(kept, ticket)
			end
		end
		return kept
	end

	local function ticketIndex(tickets: { Ticket }, userId: number): number?
		return Read.indexOf(tickets, function(ticket: Ticket): boolean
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

	local GroupCore = {
		SCHEMA_VERSION = SCHEMA_VERSION,
		RECOVERY_TTL_SEC = RECOVERY_TTL_SEC,
		RELATIONS_MAX_AGE_SEC = config.relationsMaxAgeSec,
		MAX_TICKETS = config.maxTickets,
		MAX_ROSTER = config.maxRoster,
		MAX_REVISION = MAX_REVISION,
		MAX_TIME = MAX_TIME,
		REASONS = freezeDeep(REASONS),
	}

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
		local state = copyState(value)
		return if state == nil then nil else admit(state)
	end

	function GroupCore.projectRelations(value: unknown, nowSecValue: unknown): Relations?
		local nowSec = Value.whole(nowSecValue, 0, MAX_TIME)
		return if nowSec == nil then nil else freezeDeep((relations.read(value, nowSec)))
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
		local members, subject, reason = relations.admission(admissionValue, nowSec)
		if members == nil or subject == nil then
			return answer(false, reason)
		end
		local inviterUserId, candidateUserId = request.inviterUserId, request.candidateUserId
		local refusal = relations.evaluate(members, subject, candidateUserId, inviterUserId)
		if refusal ~= nil then
			return answer(false, refusal)
		end
		local admitted =
			authorityValid(groupAuthority, request.groupId, "admit", inviterUserId, candidateUserId, nowSec)
		return answer(admitted, if admitted then nil else "admission_denied")
	end

	function GroupCore.visibleRoster(relationsValue: unknown, rosterValue: unknown, nowSecValue: unknown): { number }?
		local nowSec = Value.whole(nowSecValue, 0, MAX_TIME)
		local viewer = if nowSec == nil then nil else relations.read(relationsValue, nowSec)
		if viewer == nil then
			return nil
		end
		local visible: { number } = {}
		local seen: { [number]: boolean } = {}
		return freezeDeep(Read.from(relations.rowsOf(rosterValue), function(rows): { number }
			for _, row in rows do
				local userId = readUserId(row)
				check(not seen[userId])
				seen[userId] = true
				if
					viewer.moderationEligible
					and (userId == viewer.memberUserId or not relations.denies(viewer, userId))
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
		local current = project(previousStateValue)
		if current == nil then
			return rejected(nil, "invalid_state")
		end
		local event = readEvent(eventValue)
		if event == nil then
			return rejected(current, "invalid_event")
		end
		local nowSec = Value.whole(nowSecValue, current.lastClockSec, MAX_TIME)
		if nowSec == nil then
			return rejected(current, "invalid_clock")
		end
		local members, subject, reason = relations.admission(admissionValue, nowSec)
		if members == nil then
			return rejected(current, reason)
		end
		local readAtSec = if subject == nil then MAX_TIME else subject.readAtSec
		for _, member in members do
			readAtSec = math.min(readAtSec, member.readAtSec)
		end
		if readAtSec < current.relationsReadAtSec then
			return rejected(current, "relations_regressed")
		end
		local kind, userId = event.kind, event.userId
		local mark = Receipts.fingerprint(kind, event.expectedRevision, userId)
		local prior = current.receipts[event.eventId]
		if prior ~= nil then
			return if prior ~= mark then rejected(current, "receipt_conflict") else outcome(current, true)
		end
		if event.expectedRevision ~= current.revision then
			return rejected(current, "revision_conflict")
		end
		if current.revision >= MAX_REVISION then
			return rejected(current, "revision_exhausted")
		end

		local state = table.clone(current)
		if userId == nil then
			state.tickets = unexpired(state.tickets, nowSec, members)
		elseif subject == nil then
			return rejected(state, "relations_missing")
		elseif kind == "depart" then
			if subject.memberUserId ~= userId then
				return rejected(state, "relations_conflict")
			end
			if not authorityValid(groupAuthority, state.groupId, kind, userId, userId, nowSec) then
				return rejected(state, "admission_denied")
			end
			if nowSec + RECOVERY_TTL_SEC > MAX_TIME then
				return rejected(state, "invalid_clock")
			end
			state.tickets = table.clone(state.tickets)
			state.tickets[ticketIndex(state.tickets, userId) or #state.tickets + 1] =
				{ userId = userId, departedAtSec = nowSec, expiresAtSec = nowSec + RECOVERY_TTL_SEC }
			state.tickets = unexpired(state.tickets, nowSec, members)
			table.sort(state.tickets, ticketBefore)
			if #state.tickets > config.maxTickets then
				table.remove(state.tickets, 1)
			end
		else
			local refusal = relations.evaluate(members, subject, userId, nil)
			if refusal ~= nil then
				return rejected(state, refusal)
			end
			state.tickets = unexpired(state.tickets, nowSec, members)
			local index = ticketIndex(state.tickets, userId)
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
		state.receipts = table.clone(state.receipts)
		state.receipts[event.eventId] = mark
		if #mark <= config.maxFingerprint then
			admit(state)
		end
		return outcome(state, false, nil, if kind == "recover" then userId else nil)
	end

	return freezeDeep(GroupCore)
end

return table.freeze(System)
