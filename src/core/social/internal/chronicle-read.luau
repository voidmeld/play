--!strict
--!native

local Fields = require("../../internal/fields")
local Ledger = require("./ledger")
local Read = require("../../internal/read")
local Receipts = require("../../internal/receipts")
local SocialShape = require("../shape")
local Value = require("../../../kernel/value")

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
export type Request = {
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

return function(config: Config)
	local SCHEMA_VERSION = 1
	local MAX_REVISION, MAX_TIME = config.maxRevision, config.maxTime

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

	local function readDefinitions(value: unknown): (Definitions?, string)
		local count = SocialShape.denseLength(value)
		if count == nil or count == 0 then
			return nil, ""
		end
		local identities: { string } = {}
		local seen: { [string]: boolean } = {}
		local function identity(candidate: unknown): string
			local id = need(canonicalId(candidate))
			check(not seen[id])
			seen[id] = true
			table.insert(identities, id)
			return id
		end
		local index = Read.from(Value.raw(value), function(rows): Definitions
			local definitions: Definitions = {}
			for _, row in rows do
				local raw = need(Value.record(row, DEFINITION_FIELDS, false, false))
				local id = identity(raw.id)
				definitions[id] = {
					id = id,
					witnessedOutcomeId = identity(raw.witnessedOutcomeId),
					contestedOutcomeId = identity(raw.contestedOutcomeId),
					fulfilledOutcomeId = identity(raw.fulfilledOutcomeId),
					expiredOutcomeId = identity(raw.expiredOutcomeId),
					abandonedOutcomeId = identity(raw.abandonedOutcomeId),
				}
			end
			return definitions
		end)
		return index, table.concat(identities, " ")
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
		local expected = offeredAtSec + config.offerTtlSec
		if status ~= "Offered" then
			local since = need(Value.whole(raw.swornAtSec, offeredAtSec, clock))
			swornAtSec, expected = since, since + config.swornTtlSec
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
			local instanceIds: { [string]: boolean } = {}
			local eventIds: { [string]: boolean } = {}
			local revisions: { [number]: boolean } = {}
			if active ~= nil then
				instanceIds[active.vowInstanceId] = true
			end
			local priorAtSec, priorRevision = clock, math.huge
			local chronicle = Read.arrayOf(raw.chronicle, config.chronicleLimit, function(row: unknown)
				local deed = readDeed(row, definitions, characterId)
				local atSec, terminalRevision = deed.terminalAtSec, deed.terminalRevision
				check(
					terminalRevision <= revision
						and not instanceIds[deed.vowInstanceId]
						and not eventIds[deed.terminalEventId]
						and not revisions[terminalRevision]
						and (atSec < priorAtSec or atSec == priorAtSec and terminalRevision < priorRevision)
				)
				instanceIds[deed.vowInstanceId] = true
				eventIds[deed.terminalEventId] = true
				revisions[terminalRevision] = true
				priorAtSec, priorRevision = atSec, terminalRevision
				return deed
			end, false)
			return {
				schemaVersion = SCHEMA_VERSION,
				characterId = characterId,
				revision = revision,
				lastClockSec = clock,
				active = active,
				chronicle = need(chronicle),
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

	local function sound(state: State): boolean
		local active, newest = state.active, state.chronicle[1]
		for index, deed in state.chronicle do
			if index > 1 and deed.terminalEventId == newest.terminalEventId then
				return false
			end
		end
		return config.offerTtlSec > 0
			and config.swornTtlSec > 0
			and (active == nil or active.outcomeId == nil or active.witnessCharacterId ~= nil)
	end

	local function open(definitions: Definitions, content: string)
		local project, admit = Ledger.trust(config, function(state: unknown): State?
			return copyState(state, definitions)
		end, sound)
		local function copy(value: unknown): State?
			local state = copyState(value, definitions)
			return if state == nil then nil else admit(state)
		end
		return { definitions = definitions, content = content, copy = copy, project = project, admit = admit }
	end

	local opened = open({}, "")

	local function catalog(value: unknown): typeof(opened)?
		local definitions, content = readDefinitions(value)
		if definitions == nil then
			return nil
		elseif content ~= opened.content then
			opened = open(definitions, content)
		end
		return opened
	end

	return { catalog = catalog, request = readRequest, terminalOutcome = terminalOutcome }
end
