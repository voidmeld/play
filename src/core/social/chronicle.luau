--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type ActiveStatus = "Offered" | "Sworn" | "Witnessed" | "Contested"
export type TerminalStatus = "Fulfilled" | "Expired" | "Abandoned"

export type Definition = {
	id: string,
	witnessedOutcomeId: string,
	contestedOutcomeId: string,
	fulfilledOutcomeId: string,
	expiredOutcomeId: string,
	abandonedOutcomeId: string,
}

export type ActiveVow = {
	vowInstanceId: string,
	definitionId: string,
	holderCharacterId: string,
	counterpartCharacterId: string,
	status: ActiveStatus,
	offeredAtSec: number,
	swornAtSec: number?,
	expiresAtSec: number,
	witnessCharacterId: string?,
	outcomeId: string?,
}

export type Deed = {
	vowInstanceId: string,
	terminalEventId: string,
	definitionId: string,
	holderCharacterId: string,
	counterpartCharacterId: string,
	witnessCharacterId: string?,
	terminalStatus: TerminalStatus,
	outcomeId: string,
	terminalAtSec: number,
	terminalRevision: number,
	contributionReceiptId: string?,
}

export type State = {
	schemaVersion: number,
	characterId: string,
	revision: number,
	lastClockSec: number,
	active: ActiveVow?,
	chronicle: { Deed },
	receipts: { [string]: string },
}

type Fulfillment = {
	vowInstanceId: string,
	definitionId: string,
	outcomeId: string,
	contributionReceiptId: string,
	terminalRevision: number,
}
export type Applied = {
	ok: true,
	state: State,
	replayed: boolean,
	fulfillment: Fulfillment?,
}

export type Rejected = {
	ok: false,
	state: State?,
	reason: string,
}

export type Result = Applied | Rejected
export type AccessPolicy = { allows: (string, string?, string, string, string?) -> unknown }
export type ContributionAuthority = { validate: (string, string, string, string, string?, string) -> unknown }
type EventCommon = {
	eventId: string,
	expectedRevision: number,
	actorCharacterId: string?,
}
type OfferEvent = EventCommon & {
	kind: "offer",
	vowInstanceId: string,
	definitionId: string,
	verdict: nil,
	contributionReceiptId: nil,
}
type WitnessEvent = EventCommon & {
	kind: "witness",
	vowInstanceId: nil,
	definitionId: nil,
	verdict: "witnessed" | "contested",
	contributionReceiptId: nil,
}
type FulfillEvent = EventCommon & {
	kind: "fulfill",
	vowInstanceId: nil,
	definitionId: nil,
	verdict: nil,
	contributionReceiptId: string,
}
type OtherEvent = EventCommon & {
	kind: "swear" | "expire" | "abandon",
	vowInstanceId: nil,
	definitionId: nil,
	verdict: nil,
	contributionReceiptId: nil,
}
export type Event = OfferEvent | WitnessEvent | FulfillEvent | OtherEvent

export type Config = {
	offerTtlSec: number,
	swornTtlSec: number,
	chronicleLimit: number,
	maxRevision: number,
	maxTime: number,
	maxId: number,
	maxCharacterId: number,
	maxFingerprint: number,
}

type Definitions = { [string]: Definition }
type Request = {
	kind: string,
	eventId: string,
	expectedRevision: number,
	actorCharacterId: string?,
	vowInstanceId: string?,
	definitionId: string?,
	verdict: string?,
	contributionReceiptId: string?,
}

local need, check = Read.need, Read.check

local ACTIVE_STATUSES: { [string]: ActiveStatus } =
	{ Offered = "Offered", Sworn = "Sworn", Witnessed = "Witnessed", Contested = "Contested" }
local TERMINAL_STATUSES: { [string]: TerminalStatus } =
	{ Fulfilled = "Fulfilled", Expired = "Expired", Abandoned = "Abandoned" }
local VERDICTS: { [string]: string } = { witnessed = "witnessed", contested = "contested" }

local STATE_FIELDS =
	Fields.set("schemaVersion", "characterId", "revision", "lastClockSec", "active", "chronicle", "receipts")
local ACTIVE_FIELDS = Fields.set(
	"vowInstanceId",
	"definitionId",
	"holderCharacterId",
	"counterpartCharacterId",
	"status",
	"offeredAtSec",
	"swornAtSec",
	"expiresAtSec",
	"witnessCharacterId",
	"outcomeId"
)
local DEED_FIELDS = Fields.set(
	"vowInstanceId",
	"terminalEventId",
	"definitionId",
	"holderCharacterId",
	"counterpartCharacterId",
	"witnessCharacterId",
	"terminalStatus",
	"outcomeId",
	"terminalAtSec",
	"terminalRevision",
	"contributionReceiptId"
)
local DEFINITION_FIELDS = Fields.set(
	"id",
	"witnessedOutcomeId",
	"contestedOutcomeId",
	"fulfilledOutcomeId",
	"expiredOutcomeId",
	"abandonedOutcomeId"
)
local ALLOWS_FIELDS, VALIDATE_FIELDS = Fields.set("allows"), Fields.set("validate")

local function eventFields(...: string): { [string]: boolean }
	return Fields.set("kind", "eventId", "expectedRevision", ...)
end

local EVENT_FIELDS: { [string]: { [string]: boolean } } = {
	offer = eventFields("actorCharacterId", "vowInstanceId", "definitionId"),
	swear = eventFields("actorCharacterId"),
	witness = eventFields("actorCharacterId", "verdict"),
	fulfill = eventFields("actorCharacterId", "contributionReceiptId"),
	expire = eventFields(),
	abandon = eventFields("actorCharacterId"),
}

local function terminalOutcome(definition: Definition, status: TerminalStatus): string
	return if status == "Fulfilled"
		then definition.fulfilledOutcomeId
		elseif status == "Expired" then definition.expiredOutcomeId
		else definition.abandonedOutcomeId
end

local function deedBefore(left: Deed, right: Deed): boolean
	if left.terminalAtSec ~= right.terminalAtSec then
		return left.terminalAtSec > right.terminalAtSec
	end
	if left.terminalRevision ~= right.terminalRevision then
		return left.terminalRevision > right.terminalRevision
	end
	return left.vowInstanceId < right.vowInstanceId
end

local function fulfillmentOf(deed: Deed): Fulfillment
	return {
		vowInstanceId = deed.vowInstanceId,
		definitionId = deed.definitionId,
		outcomeId = deed.outcomeId,
		contributionReceiptId = assert(deed.contributionReceiptId),
		terminalRevision = deed.terminalRevision,
	}
end

local function policyAllows(policy: AccessPolicy?, action: string, actor: string?, active: ActiveVow): boolean
	return type(policy) == "table"
		and type(policy.allows) == "function"
		and SocialShape.onlyFields(policy, ALLOWS_FIELDS)
		and policy.allows(
				action,
				actor,
				active.holderCharacterId,
				active.counterpartCharacterId,
				active.witnessCharacterId
			)
			== true
end

local function contributionValid(
	authority: ContributionAuthority?,
	receiptId: string,
	definition: Definition,
	active: ActiveVow
): boolean
	return type(authority) == "table"
		and type(authority.validate) == "function"
		and SocialShape.onlyFields(authority, VALIDATE_FIELDS)
		and authority.validate(
				receiptId,
				definition.id,
				active.holderCharacterId,
				active.counterpartCharacterId,
				active.witnessCharacterId,
				definition.fulfilledOutcomeId
			)
			== true
end

local System = {}

function System.chronicle(config: Config)
	local SCHEMA_VERSION = 1
	local OFFER_TTL_SEC = config.offerTtlSec
	local SWORN_TTL_SEC = config.swornTtlSec
	local CHRONICLE_LIMIT = config.chronicleLimit
	local MAX_REVISION = config.maxRevision
	local MAX_TIME = config.maxTime

	local freezeDeep = SocialShape.freezeDeep

	local function canonicalId(value: unknown): string?
		local id = Value.opaque(value, config.maxId)
		if id == nil or string.sub(id, 1, 1) == "." or string.sub(id, -1) == "." or string.find(id, "..", 1, true) then
			return nil
		end
		for segment in string.gmatch(id, "[^.]+") do
			if string.match(segment, "^[a-z][a-z0-9_-]*$") == nil then
				return nil
			end
		end
		return id
	end

	local function definitionIndex(value: unknown): Definitions?
		local count = SocialShape.denseLength(value)
		if count == nil or count == 0 then
			return nil
		end
		return Read.from(Value.raw(value), function(rows): Definitions
			local index: Definitions = {}
			local identities: { [string]: boolean } = {}
			local function identity(candidate: unknown): string
				local id = need(canonicalId(candidate))
				check(not identities[id])
				identities[id] = true
				return id
			end
			for _, row in rows do
				local raw = need(Value.record(row, DEFINITION_FIELDS, false, false))
				local id = identity(raw.id)
				index[id] = {
					id = id,
					witnessedOutcomeId = identity(raw.witnessedOutcomeId),
					contestedOutcomeId = identity(raw.contestedOutcomeId),
					fulfilledOutcomeId = identity(raw.fulfilledOutcomeId),
					expiredOutcomeId = identity(raw.expiredOutcomeId),
					abandonedOutcomeId = identity(raw.abandonedOutcomeId),
				}
			end
			return index
		end)
	end

	local function readOther(value: unknown, characterId: string, counterpartId: string?): string
		local id = need(Value.opaque(value, config.maxCharacterId))
		check(id ~= characterId and id ~= counterpartId)
		return id
	end

	local function readActive(value: unknown, definitions: Definitions, characterId: string, clock: number): ActiveVow
		local raw = need(Value.record(value, ACTIVE_FIELDS, false, false))
		local definition = need(Read.lookup(definitions, raw.definitionId))
		local status = need(Read.lookup(ACTIVE_STATUSES, raw.status))
		local counterpartId = readOther(raw.counterpartCharacterId, characterId)
		local offeredAtSec = need(Value.whole(raw.offeredAtSec, 0, clock))
		local expiresAtSec = need(Value.whole(raw.expiresAtSec, 0, MAX_TIME))
		local swornAtSec: number? = nil
		local expected = offeredAtSec + OFFER_TTL_SEC
		if status ~= "Offered" then
			local since = need(Value.whole(raw.swornAtSec, offeredAtSec, clock))
			swornAtSec, expected = since, since + SWORN_TTL_SEC
		end
		local witnessId: string?, outcomeId: string? = nil, nil
		if status == "Witnessed" or status == "Contested" then
			witnessId = readOther(raw.witnessCharacterId, characterId, counterpartId)
			outcomeId = if status == "Witnessed" then definition.witnessedOutcomeId else definition.contestedOutcomeId
		end
		check(
			raw.holderCharacterId == characterId
				and raw.swornAtSec == swornAtSec
				and raw.witnessCharacterId == witnessId
				and raw.outcomeId == outcomeId
				and expiresAtSec == expected
				and expiresAtSec > offeredAtSec
		)
		return {
			vowInstanceId = need(Value.opaque(raw.vowInstanceId, config.maxId)),
			definitionId = definition.id,
			holderCharacterId = characterId,
			counterpartCharacterId = counterpartId,
			status = status,
			offeredAtSec = offeredAtSec,
			swornAtSec = swornAtSec,
			expiresAtSec = expiresAtSec,
			witnessCharacterId = witnessId,
			outcomeId = outcomeId,
		}
	end

	local function readDeed(value: unknown, definitions: Definitions, characterId: string): Deed
		local raw = need(Value.record(value, DEED_FIELDS, false, false))
		local definition = need(Read.lookup(definitions, raw.definitionId))
		local status = need(Read.lookup(TERMINAL_STATUSES, raw.terminalStatus))
		local fulfilled, outcomeId = status == "Fulfilled", terminalOutcome(definition, status)
		local counterpartId = readOther(raw.counterpartCharacterId, characterId)
		local receiptId = if fulfilled then need(Value.opaque(raw.contributionReceiptId, config.maxId)) else nil
		check(
			raw.holderCharacterId == characterId
				and raw.outcomeId == outcomeId
				and raw.contributionReceiptId == receiptId
		)
		return {
			vowInstanceId = need(Value.opaque(raw.vowInstanceId, config.maxId)),
			terminalEventId = need(SocialShape.string(raw.terminalEventId)),
			definitionId = definition.id,
			holderCharacterId = characterId,
			counterpartCharacterId = counterpartId,
			witnessCharacterId = if raw.witnessCharacterId == nil and not fulfilled
				then nil
				else readOther(raw.witnessCharacterId, characterId, counterpartId),
			terminalStatus = status,
			outcomeId = outcomeId,
			terminalAtSec = need(Value.whole(raw.terminalAtSec, 0, MAX_TIME)),
			terminalRevision = need(Value.whole(raw.terminalRevision, 1, MAX_REVISION)),
			contributionReceiptId = receiptId,
		}
	end

	local function copyState(value: unknown, definitions: Definitions): State?
		return Read.from(Value.record(value, STATE_FIELDS, false, false), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local characterId = need(Value.opaque(raw.characterId, config.maxCharacterId))
			local revision = need(Value.whole(raw.revision, 0, MAX_REVISION))
			local clock = need(Value.whole(raw.lastClockSec, 0, MAX_TIME))
			local active = if raw.active == nil then nil else readActive(raw.active, definitions, characterId, clock)
			local chronicle: { Deed } = {}
			local instanceIds: { [string]: boolean } = {}
			local eventIds: { [string]: boolean } = {}
			local revisions: { [number]: boolean } = {}
			if active ~= nil then
				instanceIds[active.vowInstanceId] = true
			end
			for index, row in need(Value.dense(raw.chronicle, CHRONICLE_LIMIT, false)) do
				local deed, prior = readDeed(row, definitions, characterId), chronicle[index - 1]
				check(
					deed.terminalAtSec <= clock
						and deed.terminalRevision <= revision
						and not instanceIds[deed.vowInstanceId]
						and not eventIds[deed.terminalEventId]
						and not revisions[deed.terminalRevision]
						and (prior == nil or deedBefore(prior, deed))
				)
				instanceIds[deed.vowInstanceId] = true
				eventIds[deed.terminalEventId] = true
				revisions[deed.terminalRevision] = true
				chronicle[index] = deed
			end
			return {
				schemaVersion = SCHEMA_VERSION,
				characterId = characterId,
				revision = revision,
				lastClockSec = clock,
				active = active,
				chronicle = chronicle,
				receipts = need(Receipts.marks(raw.receipts, config.maxId, config.maxFingerprint)),
			}
		end)
	end

	local function readRequest(value: unknown): Request?
		return Read.from(Value.raw(value), function(raw): Request
			local kind = need(SocialShape.string(raw.kind))
			check(SocialShape.onlyFields(raw, need(EVENT_FIELDS[kind])))
			return {
				kind = kind,
				eventId = need(Value.opaque(raw.eventId, config.maxId)),
				expectedRevision = need(Value.whole(raw.expectedRevision, 0, MAX_REVISION)),
				actorCharacterId = Read.optText(raw.actorCharacterId, config.maxCharacterId),
				vowInstanceId = if kind == "offer" then need(Value.opaque(raw.vowInstanceId, config.maxId)) else nil,
				definitionId = if kind == "offer" then need(canonicalId(raw.definitionId)) else nil,
				verdict = if kind == "witness" then need(Read.lookup(VERDICTS, raw.verdict)) else nil,
				contributionReceiptId = if kind == "fulfill"
					then need(Value.opaque(raw.contributionReceiptId, config.maxId))
					else nil,
			}
		end)
	end

	local function rejected(state: State?, reason: string): Rejected
		return freezeDeep({ ok = false, state = state, reason = reason })
	end

	local function terminalize(
		state: State,
		definition: Definition,
		status: TerminalStatus,
		nowSec: number,
		by: Request
	): Deed
		local active = assert(state.active)
		local deed: Deed = {
			vowInstanceId = active.vowInstanceId,
			terminalEventId = by.eventId,
			definitionId = active.definitionId,
			holderCharacterId = active.holderCharacterId,
			counterpartCharacterId = active.counterpartCharacterId,
			witnessCharacterId = active.witnessCharacterId,
			terminalStatus = status,
			outcomeId = terminalOutcome(definition, status),
			terminalAtSec = nowSec,
			terminalRevision = state.revision + 1,
			contributionReceiptId = by.contributionReceiptId,
		}
		table.insert(state.chronicle, deed)
		table.sort(state.chronicle, deedBefore)
		if #state.chronicle > CHRONICLE_LIMIT then
			table.remove(state.chronicle)
		end
		state.active = nil
		return deed
	end

	local function offer(
		state: State,
		definitions: Definitions,
		event: Request,
		nowSec: number,
		accessPolicy: AccessPolicy?
	): string?
		local actorId = event.actorCharacterId
		local definition = Read.lookup(definitions, event.definitionId)
		if state.active ~= nil then
			return "active_vow_exists"
		elseif definition == nil or actorId == state.characterId then
			return "invalid_offer"
		end
		for _, deed in state.chronicle do
			if deed.vowInstanceId == event.vowInstanceId then
				return "vow_instance_reused"
			end
		end
		if nowSec + OFFER_TTL_SEC > MAX_TIME then
			return "invalid_clock"
		end
		local offered: ActiveVow = {
			vowInstanceId = assert(event.vowInstanceId),
			definitionId = definition.id,
			holderCharacterId = state.characterId,
			counterpartCharacterId = assert(actorId),
			status = "Offered",
			offeredAtSec = nowSec,
			expiresAtSec = nowSec + OFFER_TTL_SEC,
		}
		if not policyAllows(accessPolicy, "offer", actorId, offered) then
			return "access_denied"
		end
		state.active = offered
		return nil
	end

	local function advance(
		state: State,
		active: ActiveVow,
		definition: Definition,
		event: Request,
		nowSec: number,
		accessPolicy: AccessPolicy?,
		contributionAuthority: ContributionAuthority?
	): (string?, Deed?)
		local kind, actorId, status = event.kind, event.actorCharacterId, active.status
		if kind == "expire" then
			if nowSec < active.expiresAtSec then
				return "expiry_not_due", nil
			end
			return nil, terminalize(state, definition, "Expired", nowSec, event)
		elseif kind == "witness" then
			if status ~= "Sworn" or actorId == state.characterId or actorId == active.counterpartCharacterId then
				return "invalid_witness", nil
			end
		elseif
			actorId ~= state.characterId
			or kind == "swear" and status ~= "Offered"
			or kind == "fulfill" and status ~= "Witnessed" and status ~= "Contested"
		then
			return "invalid_transition", nil
		end
		if not policyAllows(accessPolicy, kind, actorId, active) then
			return "access_denied", nil
		end
		if kind == "abandon" then
			return nil, terminalize(state, definition, "Abandoned", nowSec, event)
		elseif kind == "fulfill" then
			if
				not contributionValid(contributionAuthority, assert(event.contributionReceiptId), definition, active)
			then
				return "contribution_denied", nil
			end
			return nil, terminalize(state, definition, "Fulfilled", nowSec, event)
		elseif kind == "swear" then
			if nowSec + SWORN_TTL_SEC > MAX_TIME then
				return "invalid_clock", nil
			end
			active.status, active.swornAtSec, active.expiresAtSec = "Sworn", nowSec, nowSec + SWORN_TTL_SEC
			return nil, nil
		end
		active.witnessCharacterId = actorId
		if event.verdict == "witnessed" then
			active.status, active.outcomeId = "Witnessed", definition.witnessedOutcomeId
		else
			active.status, active.outcomeId = "Contested", definition.contestedOutcomeId
		end
		return nil, nil
	end

	local VowChronicleCore = {}

	function VowChronicleCore.emptyState(characterId: unknown): State?
		local id = Value.opaque(characterId, config.maxCharacterId)
		if id == nil then
			return nil
		end
		local state: State = {
			schemaVersion = SCHEMA_VERSION,
			characterId = id,
			revision = 0,
			lastClockSec = 0,
			active = nil,
			chronicle = {},
			receipts = {},
		}
		return freezeDeep(state)
	end

	function VowChronicleCore.projectState(value: unknown, definitionsValue: unknown): State?
		local definitions = definitionIndex(definitionsValue)
		return if definitions == nil then nil else freezeDeep(copyState(value, definitions))
	end

	function VowChronicleCore.projectChronicle(
		value: unknown,
		definitionsValue: unknown,
		requesterCharacterId: unknown
	): { Deed }?
		local state = VowChronicleCore.projectState(value, definitionsValue)
		return if state == nil or requesterCharacterId ~= state.characterId then nil else state.chronicle
	end

	function VowChronicleCore.transition(
		previousStateValue: unknown,
		definitionsValue: unknown,
		eventValue: unknown,
		nowSecValue: unknown,
		accessPolicy: AccessPolicy?,
		contributionAuthority: ContributionAuthority?
	): Result
		local definitions = definitionIndex(definitionsValue)
		if definitions == nil then
			return rejected(nil, "invalid_catalog")
		end
		local state = copyState(previousStateValue, definitions)
		if state == nil then
			return rejected(nil, "invalid_state")
		end
		local event = readRequest(eventValue)
		if event == nil then
			return rejected(state, "invalid_event")
		end
		local nowSec = Value.whole(nowSecValue, state.lastClockSec, MAX_TIME)
		if nowSec == nil then
			return rejected(state, "invalid_clock")
		end
		local mark = Receipts.fingerprint(
			event.kind,
			event.expectedRevision,
			event.vowInstanceId,
			event.definitionId,
			event.actorCharacterId,
			event.verdict,
			event.contributionReceiptId
		)
		local function applied(replayed: boolean, deed: Deed?): Applied
			local fulfillment = if deed ~= nil and event.kind == "fulfill" then fulfillmentOf(deed) else nil
			return freezeDeep({ ok = true, state = state, replayed = replayed, fulfillment = fulfillment })
		end
		local prior = state.receipts[event.eventId]
		if prior ~= nil then
			if prior ~= mark then
				return rejected(state, "receipt_conflict")
			end
			local index = Read.indexOf(state.chronicle, function(deed: Deed): boolean
				return deed.terminalEventId == event.eventId and deed.terminalStatus == "Fulfilled"
			end)
			if event.kind == "fulfill" and index == nil then
				return rejected(state, "receipt_state_mismatch")
			end
			return applied(true, if index == nil then nil else state.chronicle[index])
		end
		if event.expectedRevision ~= state.revision then
			return rejected(state, "revision_conflict")
		end
		if state.revision >= MAX_REVISION then
			return rejected(state, "revision_exhausted")
		end
		local active = state.active
		if active ~= nil and nowSec >= active.expiresAtSec and event.kind ~= "expire" then
			return rejected(state, "expiry_due")
		end
		local function settle(refusal: string?, deed: Deed?): Result
			if refusal ~= nil then
				return rejected(state, refusal)
			end
			state.revision += 1
			state.lastClockSec = nowSec
			state.receipts[event.eventId] = mark
			return applied(false, deed)
		end
		if event.kind == "offer" then
			return settle(offer(state, definitions, event, nowSec, accessPolicy))
		elseif active == nil then
			return rejected(state, "active_vow_missing")
		end
		local definition = definitions[active.definitionId]
		return settle(advance(state, active, definition, event, nowSec, accessPolicy, contributionAuthority))
	end

	VowChronicleCore.SCHEMA_VERSION = SCHEMA_VERSION
	VowChronicleCore.OFFER_TTL_SEC = OFFER_TTL_SEC
	VowChronicleCore.SWORN_TTL_SEC = SWORN_TTL_SEC
	VowChronicleCore.CHRONICLE_LIMIT = CHRONICLE_LIMIT
	VowChronicleCore.MAX_REVISION = MAX_REVISION
	VowChronicleCore.MAX_TIME = MAX_TIME

	return freezeDeep(VowChronicleCore)
end

return table.freeze(System)
