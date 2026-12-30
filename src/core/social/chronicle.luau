--!strict
--!native

local ChronicleRead = require("./internal/chronicle-read")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")

export type ActiveStatus = ChronicleRead.ActiveStatus
export type TerminalStatus = ChronicleRead.TerminalStatus
export type Definition = ChronicleRead.Definition
export type ActiveVow = ChronicleRead.ActiveVow
export type Deed = ChronicleRead.Deed
export type State = ChronicleRead.State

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

export type Config = ChronicleRead.Config

type Definitions = { [string]: Definition }
type Request = ChronicleRead.Request

local ALLOWS_FIELDS, VALIDATE_FIELDS = Fields.set("allows"), Fields.set("validate")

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
	local read = ChronicleRead(config)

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
			outcomeId = read.terminalOutcome(definition, status),
			terminalAtSec = nowSec,
			terminalRevision = state.revision + 1,
			contributionReceiptId = by.contributionReceiptId,
		}
		state.chronicle = table.clone(state.chronicle)
		table.insert(state.chronicle, 1, deed)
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

	local VowChronicleCore = {
		SCHEMA_VERSION = SCHEMA_VERSION,
		OFFER_TTL_SEC = OFFER_TTL_SEC,
		SWORN_TTL_SEC = SWORN_TTL_SEC,
		CHRONICLE_LIMIT = CHRONICLE_LIMIT,
		MAX_REVISION = MAX_REVISION,
		MAX_TIME = MAX_TIME,
	}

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
		local catalog = read.catalog(definitionsValue)
		return if catalog == nil then nil else catalog.copy(value)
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
		local catalog = read.catalog(definitionsValue)
		if catalog == nil then
			return rejected(nil, "invalid_catalog")
		end
		local current = catalog.project(previousStateValue)
		if current == nil then
			return rejected(nil, "invalid_state")
		end
		local event = read.request(eventValue)
		if event == nil then
			return rejected(current, "invalid_event")
		end
		local nowSec = Value.whole(nowSecValue, current.lastClockSec, MAX_TIME)
		if nowSec == nil then
			return rejected(current, "invalid_clock")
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
		local function applied(state: State, replayed: boolean, deed: Deed?): Applied
			local fulfillment = if deed ~= nil and event.kind == "fulfill" then fulfillmentOf(deed) else nil
			return freezeDeep({ ok = true, state = state, replayed = replayed, fulfillment = fulfillment })
		end
		local prior = current.receipts[event.eventId]
		if prior ~= nil then
			if prior ~= mark then
				return rejected(current, "receipt_conflict")
			end
			local index = Read.indexOf(current.chronicle, function(deed: Deed): boolean
				return deed.terminalEventId == event.eventId and deed.terminalStatus == "Fulfilled"
			end)
			if event.kind == "fulfill" and index == nil then
				return rejected(current, "receipt_state_mismatch")
			end
			return applied(current, true, if index == nil then nil else current.chronicle[index])
		end
		if event.expectedRevision ~= current.revision then
			return rejected(current, "revision_conflict")
		end
		if current.revision >= MAX_REVISION then
			return rejected(current, "revision_exhausted")
		end
		local state = table.clone(current)
		local active = if state.active ~= nil then table.clone(state.active) else nil
		state.active = active
		if active ~= nil and nowSec >= active.expiresAtSec and event.kind ~= "expire" then
			return rejected(current, "expiry_due")
		end
		local function settle(refusal: string?, deed: Deed?): Result
			if refusal ~= nil then
				return rejected(state, refusal)
			end
			state.revision += 1
			state.lastClockSec = nowSec
			state.receipts = table.clone(state.receipts)
			state.receipts[event.eventId] = mark
			if #mark <= config.maxFingerprint then
				catalog.admit(state)
			end
			return applied(state, false, deed)
		end
		if event.kind == "offer" then
			return settle(offer(state, catalog.definitions, event, nowSec, accessPolicy))
		elseif active == nil then
			return rejected(state, "active_vow_missing")
		end
		local definition = catalog.definitions[active.definitionId]
		return settle(advance(state, active, definition, event, nowSec, accessPolicy, contributionAuthority))
	end

	return freezeDeep(VowChronicleCore)
end

return table.freeze(System)
