--!strict
--!native

local Fields = require("../internal/fields")
local Ledger = require("./internal/ledger")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type QualificationKind = string

export type Entry = {
	allyUserId: number,
	qualificationKind: QualificationKind,
	qualificationReceiptId: string,
	lastQualifiedAtSec: number,
	expiresAtSec: number,
}

export type State = {
	schemaVersion: number,
	userId: number,
	revision: number,
	lastClockSec: number,
	policyRevision: number,
	entries: { Entry },
	receipts: { [string]: string },
}

type PolicyFlags = {
	revision: number,
	ownerOptedOut: boolean,
	ownerModerationEligible: boolean,
}

export type Policy = PolicyFlags & {
	blockedUserIds: { number },
	optedOutUserIds: { number },
	moderationDeniedUserIds: { number },
}

export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
}

export type QualifyEvent = {
	kind: "qualify",
	eventId: string,
	expectedRevision: number,
	allyUserId: number,
	qualificationKind: QualificationKind,
	qualificationReceiptId: string,
}
export type ReconcileEvent = {
	kind: "reconcile",
	eventId: string,
	expectedRevision: number,
	allyUserId: nil,
	qualificationKind: nil,
	qualificationReceiptId: nil,
}
export type Event = QualifyEvent | ReconcileEvent
export type Authority = { validate: (string, QualificationKind, number, number, number) -> unknown }
export type Config = {
	retentionSec: number,
	maxAllies: number,
	maxRevision: number,
	maxTime: number,
	maxId: number,
	maxFingerprint: number,
	qualificationKinds: { [string]: boolean },
}

type Standing = PolicyFlags & { denied: { [number]: boolean } }

local need, check = Read.need, Read.check

local STATE_FIELDS =
	Fields.set("schemaVersion", "userId", "revision", "lastClockSec", "policyRevision", "entries", "receipts")
local ENTRY_FIELDS =
	Fields.set("allyUserId", "qualificationKind", "qualificationReceiptId", "lastQualifiedAtSec", "expiresAtSec")
local POLICY_FIELDS = Fields.set(
	"revision",
	"ownerOptedOut",
	"ownerModerationEligible",
	"blockedUserIds",
	"optedOutUserIds",
	"moderationDeniedUserIds"
)
local EVENT_FIELDS: { [string]: { [string]: boolean } } = {
	qualify = Fields.set(
		"kind",
		"eventId",
		"expectedRevision",
		"allyUserId",
		"qualificationKind",
		"qualificationReceiptId"
	),
	reconcile = Fields.set("kind", "eventId", "expectedRevision"),
}
local AUTHORITY_FIELDS = Fields.set("validate")

local function entryBefore(left: Entry, right: Entry): boolean
	if left.lastQualifiedAtSec ~= right.lastQualifiedAtSec then
		return left.lastQualifiedAtSec > right.lastQualifiedAtSec
	end
	return left.allyUserId < right.allyUserId
end

local System = {}

function System.allies(config: Config)
	local SCHEMA_VERSION = 1
	config = table.clone(config)
	local RETENTION_SEC, MAX_REVISION, MAX_TIME = config.retentionSec, config.maxRevision, config.maxTime
	local QUALIFICATION_KINDS = table.freeze(table.clone(config.qualificationKinds))

	local freezeDeep = SocialShape.freezeDeep

	local function userId(value: unknown): number?
		return Value.whole(value, 1, MAX_TIME)
	end

	local function readEntry(value: unknown): Entry
		local raw = need(Value.record(value, ENTRY_FIELDS, false, false))
		local qualifiedAtSec = need(Value.whole(raw.lastQualifiedAtSec, 0, MAX_TIME))
		local expiresAtSec = need(Value.whole(raw.expiresAtSec, 0, MAX_TIME))
		check(expiresAtSec == qualifiedAtSec + RETENTION_SEC)
		return {
			allyUserId = need(userId(raw.allyUserId)),
			qualificationKind = need(Read.known(QUALIFICATION_KINDS, raw.qualificationKind)),
			qualificationReceiptId = need(Value.opaque(raw.qualificationReceiptId, config.maxId)),
			lastQualifiedAtSec = qualifiedAtSec,
			expiresAtSec = expiresAtSec,
		}
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, false, false), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local ownerId, clock = need(userId(raw.userId)), need(Value.whole(raw.lastClockSec, 0, MAX_TIME))
			local entries: { Entry } = {}
			local seen: { [number]: boolean } = {}
			for index, row in need(Value.dense(raw.entries, config.maxAllies, false)) do
				local entry, prior = readEntry(row), entries[index - 1]
				check(
					entry.allyUserId ~= ownerId
						and entry.lastQualifiedAtSec <= clock
						and not seen[entry.allyUserId]
						and (prior == nil or entryBefore(prior, entry))
				)
				seen[entry.allyUserId], entries[index] = true, entry
			end
			return {
				schemaVersion = SCHEMA_VERSION,
				userId = ownerId,
				revision = need(Value.whole(raw.revision, 0, MAX_REVISION)),
				lastClockSec = clock,
				policyRevision = need(Value.whole(raw.policyRevision, 0, MAX_REVISION)),
				entries = entries,
				receipts = need(Receipts.marks(raw.receipts, config.maxId, config.maxFingerprint)),
			}
		end)
	end

	local function readPolicy(value: unknown): Standing?
		return Read.from(Value.record(value, POLICY_FIELDS, false, false), function(raw): Standing
			local denied: { [number]: boolean } = {}
			local function deny(listed: unknown)
				local previous = 0
				for _, row in need(Value.dense(listed, math.huge, false)) do
					local id = need(userId(row))
					check(id > previous)
					denied[id], previous = true, id
				end
			end
			deny(raw.blockedUserIds)
			deny(raw.optedOutUserIds)
			deny(raw.moderationDeniedUserIds)
			return {
				revision = need(Value.whole(raw.revision, 0, MAX_REVISION)),
				ownerOptedOut = need(SocialShape.boolean(raw.ownerOptedOut)),
				ownerModerationEligible = need(SocialShape.boolean(raw.ownerModerationEligible)),
				denied = denied,
			}
		end)
	end

	local function readEvent(value: unknown): Event?
		return Read.from(Value.raw(value), function(raw): Event
			check(SocialShape.onlyFields(raw, need(Read.lookup(EVENT_FIELDS, raw.kind))))
			local eventId = need(Value.opaque(raw.eventId, config.maxId))
			local expectedRevision = need(Value.whole(raw.expectedRevision, 0, MAX_REVISION))
			if raw.kind == "reconcile" then
				return { kind = "reconcile", eventId = eventId, expectedRevision = expectedRevision }
			end
			return {
				kind = "qualify",
				eventId = eventId,
				expectedRevision = expectedRevision,
				allyUserId = need(userId(raw.allyUserId)),
				qualificationKind = need(Read.known(QUALIFICATION_KINDS, raw.qualificationKind)),
				qualificationReceiptId = need(Value.opaque(raw.qualificationReceiptId, config.maxId)),
			}
		end)
	end

	local function pruned(state: State, nowSec: number, policy: Standing): { Entry }
		local entries: { Entry } = {}
		if not policy.ownerOptedOut and policy.ownerModerationEligible then
			for _, entry in state.entries do
				if nowSec < entry.expiresAtSec and not policy.denied[entry.allyUserId] then
					table.insert(entries, entry)
				end
			end
		end
		return entries
	end

	local function authorityValid(authority: Authority?, event: QualifyEvent, ownerId: number, nowSec: number): boolean
		local raw = Value.record(authority, AUTHORITY_FIELDS, false, false)
		if authority == nil or raw == nil or type(raw.validate) ~= "function" then
			return false
		end
		return authority.validate(
			event.qualificationReceiptId,
			event.qualificationKind,
			ownerId,
			event.allyUserId,
			nowSec
		) == true
	end

	local function rejected(state: State?, reason: string): Result
		return Ledger.outcome(state, false, reason)
	end

	local project, admit = Ledger.trust(config, copyState)

	local RecentAlliesCore = {
		SCHEMA_VERSION = SCHEMA_VERSION,
		RETENTION_SEC = RETENTION_SEC,
		MAX_ALLIES = config.maxAllies,
		MAX_REVISION = MAX_REVISION,
		MAX_TIME = MAX_TIME,
		QUALIFICATION_KINDS = QUALIFICATION_KINDS,
	}

	function RecentAlliesCore.emptyState(userId: unknown): State?
		local ownerId = Value.whole(userId, 1, MAX_TIME)
		if ownerId == nil then
			return nil
		end
		return freezeDeep({
			schemaVersion = SCHEMA_VERSION,
			userId = ownerId,
			revision = 0,
			lastClockSec = 0,
			policyRevision = 0,
			entries = {},
			receipts = {},
		})
	end

	function RecentAlliesCore.projectState(value: unknown): State?
		local state = copyState(value)
		return if state == nil then nil else admit(state)
	end

	function RecentAlliesCore.projectPrivate(
		value: unknown,
		policyValue: unknown,
		requesterUserId: unknown,
		nowSecValue: unknown
	): { Entry }?
		local state, policy = project(value), readPolicy(policyValue)
		if state == nil or policy == nil then
			return nil
		end
		local nowSec = Value.whole(nowSecValue, state.lastClockSec, MAX_TIME)
		if nowSec == nil or requesterUserId ~= state.userId or policy.revision < state.policyRevision then
			return nil
		end
		return freezeDeep(pruned(state, nowSec, policy))
	end

	function RecentAlliesCore.transition(
		previousStateValue: unknown,
		eventValue: unknown,
		nowSecValue: unknown,
		policyValue: unknown,
		qualificationAuthority: Authority?
	): Result
		local current = project(previousStateValue)
		if current == nil then
			return rejected(nil, "invalid_state")
		end
		local event = readEvent(eventValue)
		if event == nil then
			return rejected(current, "invalid_event")
		end
		local policy = readPolicy(policyValue)
		if policy == nil then
			return rejected(current, "invalid_policy")
		end
		if policy.revision < current.policyRevision then
			return rejected(current, "stale_policy")
		end
		local nowSec = Value.whole(nowSecValue, current.lastClockSec, MAX_TIME)
		if nowSec == nil then
			return rejected(current, "invalid_clock")
		end
		local mark = Receipts.fingerprint(
			event.kind,
			event.expectedRevision,
			event.allyUserId,
			event.qualificationKind,
			event.qualificationReceiptId
		)
		local prior = current.receipts[event.eventId]
		if prior ~= nil then
			return if prior ~= mark then rejected(current, "receipt_conflict") else Ledger.outcome(current, true)
		end
		if event.expectedRevision ~= current.revision then
			return rejected(current, "revision_conflict")
		end
		if current.revision >= MAX_REVISION then
			return rejected(current, "revision_exhausted")
		end
		local state = table.clone(current)
		state.policyRevision = policy.revision
		if event.kind == "qualify" then
			local qualified: QualifyEvent = event
			local allyUserId = qualified.allyUserId
			if
				policy.ownerOptedOut
				or not policy.ownerModerationEligible
				or allyUserId == state.userId
				or policy.denied[allyUserId]
			then
				return rejected(current, "privacy_denied")
			end
			if not authorityValid(qualificationAuthority, qualified, state.userId, nowSec) then
				return rejected(current, "qualification_denied")
			end
			if nowSec + RETENTION_SEC > MAX_TIME then
				return rejected(current, "invalid_clock")
			end
			state.entries = pruned(state, nowSec, policy)
			local index = Read.indexOf(state.entries, function(entry: Entry): boolean
				return entry.allyUserId == allyUserId
			end)
			state.entries[index or #state.entries + 1] = {
				allyUserId = allyUserId,
				qualificationKind = qualified.qualificationKind,
				qualificationReceiptId = qualified.qualificationReceiptId,
				lastQualifiedAtSec = nowSec,
				expiresAtSec = nowSec + RETENTION_SEC,
			}
			table.sort(state.entries, entryBefore)
			if #state.entries > config.maxAllies then
				table.remove(state.entries)
			end
		else
			state.entries = pruned(state, nowSec, policy)
		end
		state.revision += 1
		state.lastClockSec = nowSec
		state.receipts = table.clone(state.receipts)
		state.receipts[event.eventId] = mark
		return Ledger.outcome(if #mark <= config.maxFingerprint then admit(state) else state, false)
	end

	return freezeDeep(RecentAlliesCore)
end

return table.freeze(System)
