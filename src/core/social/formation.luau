--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type Founder = { userId: number, name: string }
export type State = {
	schemaVersion: number,
	formationId: string,
	fellowshipId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	initiatorId: number,
	expiresAtSec: number,
	founders: { Founder },
	invited: { number },
	feeCopper: number,
	feeState: string,
	phase: string,
	revision: number,
	lastClockSec: number,
	receipts: { [string]: string },
	receiptOrder: { string },
}
export type EventDraft = {
	kind: string,
	eventId: string?,
	expectedRevision: number?,
	actorUserId: number?,
	targetUserId: number?,
	targetRealmId: string?,
	actorRealmId: string?,
	actorName: string?,
}
export type Event = EventDraft & { eventId: string, expectedRevision: number }

export type StartRequest = {
	formationId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	initiatorId: number,
	initiatorName: string,
}

export type Result = { ok: boolean, state: State?, replayed: boolean, reason: string? }

export type Config = {
	requiredFounders: number,
	fee: number,
	formationTtlSec: number,
	maxReceipts: number,
	maxTime: number,
	maxNameLength: number,
	realms: { [string]: boolean },
	nameIds: { [string]: boolean },
	fellowshipPrefix: string,
	maxFormationId: number,
	maxId: number,
	maxRevision: number,
	maxFingerprint: number,
}

local need, check = Read.need, Read.check
local freezeDeep = SocialShape.freezeDeep

local STATE_FIELDS = Fields.set(
	"schemaVersion",
	"formationId",
	"fellowshipId",
	"nameId",
	"realmId",
	"homeSlotId",
	"initiatorId",
	"expiresAtSec",
	"founders",
	"invited",
	"feeCopper",
	"feeState",
	"phase",
	"revision",
	"lastClockSec",
	"receipts",
	"receiptOrder"
)
local FOUNDER_FIELDS = Fields.set("userId", "name")
local START_FIELDS = Fields.set("formationId", "nameId", "realmId", "homeSlotId", "initiatorId", "initiatorName")
local FEE_STATES = Fields.set("none", "held", "refunded", "consumed")
local PHASES = Fields.set("forming", "completed", "cancelled")

local SYSTEM_EVENT = Fields.set("kind", "eventId", "expectedRevision")
local ACTOR_EVENT = Fields.set("kind", "eventId", "expectedRevision", "actorUserId")
local EVENT_FIELDS: { [string]: { [string]: boolean } } = {
	invite = Fields.set("kind", "eventId", "expectedRevision", "actorUserId", "targetUserId", "targetRealmId"),
	consent = Fields.set("kind", "eventId", "expectedRevision", "actorUserId", "actorRealmId", "actorName"),
	decline = ACTOR_EVENT,
	withdraw = ACTOR_EVENT,
	cancel = ACTOR_EVENT,
	fee_held = ACTOR_EVENT,
	fee_refunded = SYSTEM_EVENT,
	complete = ACTOR_EVENT,
	sweep = SYSTEM_EVENT,
}
local MARKED = { "actorUserId", "targetUserId", "targetRealmId", "actorRealmId" }

local function isFounder(state: State, userId: number): boolean
	return Read.indexOf(state.founders, function(founder: Founder): boolean
		return founder.userId == userId
	end) ~= nil
end

local function cancel(state: State)
	state.phase = "cancelled"
	state.invited = {}
end

local function outcome(state: State?, replayed: boolean, reason: string?): Result
	local result: Result = { ok = reason == nil, state = state, replayed = replayed, reason = reason }
	return freezeDeep(result)
end

local function rejected(state: State?, reason: string): Result
	return outcome(state, false, reason)
end

local System = {}

function System.formation(config: Config)
	local SCHEMA_VERSION = 1
	local REQUIRED_FOUNDERS = config.requiredFounders
	local FEE_COPPER = config.fee
	local FORMATION_TTL_SEC = config.formationTtlSec
	local MAX_RECEIPTS = config.maxReceipts
	local MAX_TIME = config.maxTime
	local MAX_NAME_LENGTH = config.maxNameLength
	local REALMS = config.realms
	local NAME_IDS = config.nameIds

	local function readUserId(value: unknown): number?
		return Value.whole(value, 1, MAX_TIME)
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, true), function(raw): State
			local initiatorId = need(readUserId(raw.initiatorId))
			local seen: { [number]: boolean } = {}
			local function claim(userId: unknown): number
				local id = need(readUserId(userId))
				check(not seen[id])
				seen[id] = true
				return id
			end
			local founders = Read.records(raw.founders, REQUIRED_FOUNDERS, FOUNDER_FIELDS, function(row): Founder
				return { userId = claim(row.userId), name = need(Value.opaque(row.name, MAX_NAME_LENGTH)) }
			end, false)
			local invited = need(Read.arrayOf(raw.invited, REQUIRED_FOUNDERS - #founders, claim, false))
			local feeState, phase = need(Read.known(FEE_STATES, raw.feeState)), need(Read.known(PHASES, raw.phase))
			check(
				raw.schemaVersion == SCHEMA_VERSION
					and raw.feeCopper == FEE_COPPER
					and #founders > 0
					and founders[1].userId == initiatorId
					and (phase ~= "completed" or #founders == REQUIRED_FOUNDERS and feeState == "consumed")
			)
			local order = Value.dense(raw.receiptOrder, MAX_RECEIPTS, false)
			local ring = need(Receipts.ring(raw.receipts, order, MAX_RECEIPTS, config.maxId, config.maxFingerprint))
			return {
				schemaVersion = SCHEMA_VERSION,
				formationId = need(Value.opaque(raw.formationId, config.maxId)),
				fellowshipId = need(Value.opaque(raw.fellowshipId, config.maxId)),
				nameId = need(Read.known(NAME_IDS, raw.nameId)),
				realmId = need(Read.known(REALMS, raw.realmId)),
				homeSlotId = need(Value.opaque(raw.homeSlotId, config.maxId)),
				initiatorId = initiatorId,
				expiresAtSec = need(Value.whole(raw.expiresAtSec, 0, MAX_TIME)),
				founders = founders,
				invited = invited,
				feeCopper = FEE_COPPER,
				feeState = feeState,
				phase = phase,
				revision = need(Value.whole(raw.revision, 0, config.maxRevision)),
				lastClockSec = need(Value.whole(raw.lastClockSec, 0, MAX_TIME)),
				receipts = ring.receipts,
				receiptOrder = ring.receiptOrder,
			}
		end)
	end

	local FellowshipFormationCore = {}

	function FellowshipFormationCore.start(request: unknown, nowSec: unknown): Result
		local state = Read.from(Value.record(request, START_FIELDS, true), function(raw): State
			local now, initiatorId = need(Value.whole(nowSec, 0, MAX_TIME)), need(readUserId(raw.initiatorId))
			local formationId = need(Value.opaque(raw.formationId, config.maxFormationId))
			return {
				schemaVersion = SCHEMA_VERSION,
				formationId = formationId,
				fellowshipId = config.fellowshipPrefix .. formationId,
				nameId = need(Read.known(NAME_IDS, raw.nameId)),
				realmId = need(Read.known(REALMS, raw.realmId)),
				homeSlotId = need(Value.opaque(raw.homeSlotId, config.maxId)),
				initiatorId = initiatorId,
				expiresAtSec = now + FORMATION_TTL_SEC,
				founders = { { userId = initiatorId, name = need(Value.opaque(raw.initiatorName, MAX_NAME_LENGTH)) } },
				invited = {},
				feeCopper = FEE_COPPER,
				feeState = "none",
				phase = "forming",
				revision = 0,
				lastClockSec = now,
				receipts = {},
				receiptOrder = {},
			}
		end)
		return if state == nil then rejected(nil, "invalid_request") else outcome(state, false)
	end

	function FellowshipFormationCore.projectState(value: unknown): State?
		return freezeDeep(copyState(value))
	end

	local function apply(state: State, event: Value.Raw, nowSec: number): string?
		local kind, actor = event.kind, readUserId(event.actorUserId)
		if kind == "fee_refunded" then
			if state.phase ~= "cancelled" or state.feeState ~= "held" then
				return "nothing_to_refund"
			end
			state.feeState = "refunded"
		elseif state.phase ~= "forming" then
			return "formation_closed"
		elseif nowSec >= state.expiresAtSec then
			cancel(state)
		elseif kind == "sweep" then
			return nil
		elseif kind == "consent" then
			local name = Value.opaque(event.actorName, MAX_NAME_LENGTH)
			if actor == nil or event.actorRealmId ~= state.realmId then
				return "realm_mismatch"
			elseif name == nil then
				return "invalid_event"
			elseif isFounder(state, actor) then
				return "already_consented"
			end
			local index = table.find(state.invited, actor)
			if index == nil then
				return "invite_unknown"
			end
			table.remove(state.invited, index)
			table.insert(state.founders, { userId = actor, name = name })
		elseif kind == "decline" then
			if actor == nil or table.find(state.invited, actor) == nil then
				return "invite_unknown"
			end
			cancel(state)
		elseif kind == "withdraw" then
			if actor == nil or not isFounder(state, actor) then
				return "forged_membership"
			end
			cancel(state)
		elseif actor ~= state.initiatorId then
			return "forged_membership"
		elseif kind == "invite" then
			local target = readUserId(event.targetUserId)
			if event.targetRealmId ~= state.realmId then
				return "realm_mismatch"
			elseif target == nil then
				return "invalid_event"
			elseif isFounder(state, target) or table.find(state.invited, target) ~= nil then
				return "already_listed"
			elseif #state.founders + #state.invited >= REQUIRED_FOUNDERS then
				return "formation_full"
			end
			table.insert(state.invited, target)
		elseif kind == "cancel" then
			cancel(state)
		elseif kind == "fee_held" then
			if state.feeState ~= "none" then
				return "fee_already_held"
			end
			state.feeState = "held"
		else
			if #state.founders ~= REQUIRED_FOUNDERS then
				return "founders_missing"
			elseif state.feeState ~= "held" then
				return "fee_unpaid"
			end
			state.phase = "completed"
			state.feeState = "consumed"
		end
		return nil
	end

	function FellowshipFormationCore.transition(previous: unknown, eventValue: unknown, nowSecValue: unknown): Result
		local state = copyState(previous)
		if state == nil then
			return rejected(nil, "invalid_state")
		end
		local candidate = Value.raw(eventValue)
		local fields = if candidate == nil then nil else Read.lookup(EVENT_FIELDS, candidate.kind)
		local event = if fields == nil then nil else Value.record(candidate, fields, true)
		local eventId: string? = if event == nil then nil else Value.opaque(event.eventId, config.maxId)
		local nowSec = Value.whole(nowSecValue, state.lastClockSec, MAX_TIME)
		if
			event == nil
			or eventId == nil
			or nowSec == nil
			or Value.whole(event.expectedRevision, 0, config.maxRevision) == nil
		then
			return rejected(state, "invalid_event")
		end
		local mark = table.concat(Receipts.labeled(event, MARKED), "|")
		local prior = state.receipts[eventId]
		if prior ~= nil then
			return if prior == mark then outcome(state, true) else rejected(state, "receipt_conflict")
		end
		if event.expectedRevision ~= state.revision then
			return rejected(state, "revision_conflict")
		end
		local refusal = apply(state, event, nowSec)
		if refusal ~= nil then
			return rejected(state, refusal)
		end
		state.revision += 1
		state.lastClockSec = nowSec
		Receipts.remember(state, eventId, mark, MAX_RECEIPTS)
		return outcome(state, false)
	end

	FellowshipFormationCore.REQUIRED_FOUNDERS = REQUIRED_FOUNDERS
	FellowshipFormationCore.FEE_COPPER = FEE_COPPER
	FellowshipFormationCore.FORMATION_TTL_SEC = FORMATION_TTL_SEC

	return freezeDeep(FellowshipFormationCore)
end

return table.freeze(System)
