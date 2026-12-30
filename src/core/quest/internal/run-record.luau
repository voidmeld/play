--!strict
--!native

local Fields = require("../../internal/fields")
local Read = require("../../internal/read")
local Receipts = require("../../internal/receipts")
local Shape = require("../../internal/shape")
local Value = require("../../../kernel/value")

export type RunStatus = "active" | "completed"
export type Member = {
	id: string,
	connected: boolean,
	disconnectedAtSec: number?,
	departed: boolean,
}
export type RunState = {
	schemaVersion: number,
	expeditionId: string,
	runId: string,
	revision: number,
	startedAtSec: number,
	lastClockSec: number,
	status: RunStatus,
	phaseIndex: number,
	checkpointId: string?,
	attempt: number,
	leaderId: string,
	members: { Member },
	receipts: { [string]: string },
}
export type Command = {
	kind: string,
	eventId: string,
	expectedRevision: number,
	runId: string,
	leaderId: string,
	phaseId: string,
	memberId: string,
	replacementId: string,
	memberIds: { string },
}

local SCHEMA_VERSION = 1
local MEMBER_EVENT_FIELDS = Fields.set("kind", "eventId", "expectedRevision", "memberId")
local EVENT_FIELDS: { [string]: { [string]: boolean } } = {
	start = Fields.set("kind", "eventId", "runId", "leaderId", "memberIds"),
	complete_phase = Fields.set("kind", "eventId", "expectedRevision", "phaseId"),
	wipe = Fields.set("kind", "eventId", "expectedRevision", "memberIds"),
	replace = Fields.set("kind", "eventId", "expectedRevision", "memberId", "replacementId"),
	disconnect = MEMBER_EVENT_FIELDS,
	reconnect = MEMBER_EVENT_FIELDS,
	leader_departure = MEMBER_EVENT_FIELDS,
	depart = MEMBER_EVENT_FIELDS,
}
local MEMBER_FIELDS = Fields.set("id", "connected", "disconnectedAtSec", "departed")
local RUN_FIELDS = Fields.set(
	"schemaVersion",
	"expeditionId",
	"runId",
	"revision",
	"startedAtSec",
	"lastClockSec",
	"status",
	"phaseIndex",
	"checkpointId",
	"attempt",
	"leaderId",
	"members",
	"receipts"
)
local STATUSES: { [string]: RunStatus } = { active = "active", completed = "completed" }
local need, check = Read.need, Read.check

local Record = { SCHEMA_VERSION = SCHEMA_VERSION }

local function text(value: unknown): string?
	return Value.opaque(value, math.huge)
end

function Record.instant(value: unknown, low: number, high: number): number?
	local at = Read.finite(value)
	return if at ~= nil and at >= low and at <= high then at else nil
end

function Record.event(value: unknown, maxMembers: number): Command?
	local source = Value.raw(value)
	local known = if source ~= nil then Read.lookup(EVENT_FIELDS, source.kind) else nil
	if known == nil then
		return nil
	end
	local fields: { [string]: boolean } = known
	return Read.from(Value.record(source, fields), function(raw): Command
		local function named(field: string): string
			return if fields[field] then need(text(raw[field])) else ""
		end
		local event: Command = {
			kind = named("kind"),
			eventId = named("eventId"),
			expectedRevision = if fields.expectedRevision
				then need(Value.whole(raw.expectedRevision, 0, math.huge))
				else 0,
			runId = named("runId"),
			leaderId = named("leaderId"),
			phaseId = named("phaseId"),
			memberId = named("memberId"),
			replacementId = named("replacementId"),
			memberIds = if fields.memberIds
				then need(Read.sortedUniqueStrings(raw.memberIds, math.huge, math.huge, false))
				else {},
		}
		check(not fields.memberIds or #event.memberIds >= 1)
		check(
			event.kind ~= "start"
				or not (#event.memberIds > maxMembers) and table.find(event.memberIds, event.leaderId) ~= nil
		)
		return event
	end)
end

function Record.fingerprint(event: Command): string
	local kind = event.kind
	if kind == "complete_phase" then
		return Receipts.fingerprint(kind, event.phaseId)
	elseif kind == "replace" then
		return Receipts.fingerprint(kind, event.memberId, event.replacementId)
	elseif kind ~= "start" and kind ~= "wipe" then
		return Receipts.fingerprint(kind, event.memberId)
	end
	local parts = {
		if kind == "start" then Receipts.fingerprint(kind, event.runId, event.leaderId) else Receipts.segment(kind),
		Receipts.segment(#event.memberIds),
	}
	for _, memberId in event.memberIds do
		table.insert(parts, Receipts.segment(memberId))
	end
	return table.concat(parts)
end

function Record.state(value: unknown): RunState?
	return Read.from(Value.record(value, RUN_FIELDS, false, false), function(source): RunState
		check(source.schemaVersion == SCHEMA_VERSION)
		local revision = need(Value.whole(source.revision, 1, math.huge))
		local started = need(Record.instant(source.startedAtSec, 0, math.huge))
		local clock = need(Record.instant(source.lastClockSec, started, math.huge))
		local leader = need(text(source.leaderId))
		local members: { Member } = {}
		local priorId, leaderConnected = "", false
		for index, raw in need(Value.dense(source.members, math.huge, false)) do
			local row = need(Value.record(raw, MEMBER_FIELDS, false, false))
			local id, connected, departed =
				need(text(row.id)), need(Shape.boolean(row.connected)), need(Shape.boolean(row.departed))
			check(id > priorId and not (connected and (departed or row.disconnectedAtSec ~= nil)))
			priorId = id
			leaderConnected = leaderConnected or connected and id == leader
			members[index] = {
				id = id,
				connected = connected,
				departed = departed,
				disconnectedAtSec = if connected
					then nil
					else need(Record.instant(row.disconnectedAtSec, started, clock)),
			}
		end
		local receipts = need(Read.mapOf(Value.raw(source.receipts), revision, text, text))
		check(leaderConnected and Read.count(receipts) == revision)
		return {
			schemaVersion = SCHEMA_VERSION,
			expeditionId = need(Shape.string(source.expeditionId)),
			runId = need(text(source.runId)),
			revision = revision,
			startedAtSec = started,
			lastClockSec = clock,
			status = need(Read.lookup(STATUSES, source.status)),
			phaseIndex = need(Shape.number(source.phaseIndex)),
			checkpointId = Read.optional(source.checkpointId, Shape.string),
			attempt = need(Value.whole(source.attempt, 1, math.huge)),
			leaderId = leader,
			members = members,
			receipts = receipts,
		}
	end)
end

return table.freeze(Record)
