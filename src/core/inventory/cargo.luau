--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Stored = require("./internal/cargo-state")
local Value = require("../../kernel/value")

export type Status = Stored.Status

export type Cause = Stored.Cause

export type Claim = Stored.Claim

export type Drop = Stored.Drop

export type Total = Stored.Total

export type Extraction = Stored.Extraction

export type State = Stored.State

export type Intent = {
	eventId: string,
	kind: string,
	materialId: string,
	count: number,
	actorId: string,
	at: number,
}

export type CommandKind = "carry" | "release" | "recover" | "expire" | "extract"

export type Command = {
	claimIds: { string }?,
	kind: CommandKind,
	claimId: string?,
	actorId: string?,
	materialId: string?,
	count: number?,
	dropId: string?,
	cause: Cause?,
	expiresAtSec: number?,
	extractionId: string?,
	campId: string?,
}

export type Result = {
	state: State,
	replayed: boolean,
	carriedCount: number,
	droppedCount: number,
	recoveredCount: number,
	expiredCount: number,
	bankedCount: number,
	dropId: string?,
	extractionId: string?,
	intents: { Intent },
}

export type CensusRow = {
	materialId: string,
	carried: number,
	dropped: number,
	banked: number,
	lost: number,
}

export type Config = {
	maxText: number,
	maxCount: number,
	maxAt: number,
	ledgerEventKind: string,
	intentPrefix: string,
	intentSeparator: string,
}

local COMMAND_FIELDS = Fields.set(
	"claimIds",
	"kind",
	"claimId",
	"actorId",
	"materialId",
	"count",
	"dropId",
	"cause",
	"expiresAtSec",
	"extractionId",
	"campId"
)

local demand = Read.demand

local Cargo = {}

function Cargo.create(config: Config)
	local MAX_TEXT = config.maxText
	local MAX_COUNT = config.maxCount
	local LEDGER_EVENT_KIND = config.ledgerEventKind
	local INTENT_PREFIX = config.intentPrefix
	local INTENT_SEPARATOR = config.intentSeparator
	local stored = Stored.create({ maxText = MAX_TEXT, maxCount = MAX_COUNT, maxAt = config.maxAt })
	local text, quantity, clock = stored.text, stored.quantity, stored.clock
	local units, idsOf, carriedBy, dropIndex = stored.units, stored.idsOf, stored.carriedBy, stored.dropIndex
	local move, resolve, tally = stored.move, stored.resolve, stored.tally

	type Step = (State, Value.Raw, number, Codec.RequireField) -> Result

	local function project(value: unknown): (State?, string?)
		local state = stored.project(value)
		return state, if state == nil then "state_invalid" else nil
	end

	local function conclude(state: State, replayed: boolean, actorId: string?, untrusted: boolean?): Result
		return {
			state = if untrusted then Value.freezeDeep(state) else stored.admit(state),
			replayed = replayed,
			carriedCount = if actorId ~= nil then units(carriedBy(state, actorId)) else 0,
			droppedCount = 0,
			recoveredCount = 0,
			expiredCount = 0,
			bankedCount = 0,
			intents = Value.freezeDeep({}),
		}
	end

	local function intentsOf(extraction: Extraction, needed: Codec.RequireField): { Intent }
		local rows: { Intent } = {}
		for index, total in extraction.totals do
			local eventId = table.concat({ INTENT_PREFIX, extraction.extractionId, total.materialId }, INTENT_SEPARATOR)
			demand(needed, #eventId <= MAX_TEXT, "intent_id_too_long")
			rows[index] = {
				eventId = eventId,
				kind = LEDGER_EVENT_KIND,
				materialId = total.materialId,
				count = total.count,
				actorId = extraction.actorId,
				at = extraction.atSec,
			}
		end
		return Value.freezeDeep(rows)
	end

	local function stepCarry(state: State, raw: Value.Raw, _nowSec: number, needed: Codec.RequireField): Result
		local claimId = needed(text(raw.claimId), "claim_invalid")
		local actorId = needed(text(raw.actorId), "actor_invalid")
		local materialId = needed(text(raw.materialId), "material_invalid")
		local count = needed(quantity(raw.count), "count_invalid")

		for _, claim in state.claims do
			if claim.claimId == claimId then
				demand(
					needed,
					claim.materialId == materialId and claim.count == count and claim.originActorId == actorId,
					"claim_conflict"
				)
				return conclude(state, true, actorId)
			end
		end
		local claim: Claim = {
			claimId = claimId,
			materialId = materialId,
			count = count,
			originActorId = actorId,
			status = "carried",
			holderId = actorId,
		}
		state.claims = table.clone(state.claims)
		table.insert(state.claims, claim)
		return conclude(state, false, actorId)
	end

	local function stepRelease(state: State, raw: Value.Raw, nowSec: number, needed: Codec.RequireField): Result
		local dropId = needed(text(raw.dropId), "drop_invalid")
		local actorId = needed(text(raw.actorId), "actor_invalid")
		local cause = needed(Read.lookup(Stored.CAUSES, raw.cause), "cause_invalid")
		local expiresAtSec = needed(clock(raw.expiresAtSec), "expiry_invalid")
		demand(needed, expiresAtSec > nowSec, "expiry_invalid")

		local index = dropIndex(state, dropId)
		local claims = if index == nil then carriedBy(state, actorId) else {}
		if index ~= nil then
			local existing = state.drops[index]
			demand(
				needed,
				existing.actorId == actorId and existing.cause == cause and existing.expiresAtSec == expiresAtSec,
				"drop_conflict"
			)
		else
			move(state, claims, "dropped", dropId)
			state.drops = table.clone(state.drops)
			table.insert(state.drops, {
				dropId = dropId,
				actorId = actorId,
				cause = cause,
				droppedAtSec = nowSec,
				expiresAtSec = expiresAtSec,
				claimIds = idsOf(claims),
				recoveredBy = nil,
				expired = false,
			})
		end
		local result = conclude(state, index ~= nil, actorId)
		result.dropId = dropId
		result.droppedCount = units(claims)
		return result
	end

	local function stepRecover(state: State, raw: Value.Raw, nowSec: number, needed: Codec.RequireField): Result
		local dropId = needed(text(raw.dropId), "drop_invalid")
		local actorId = needed(text(raw.actorId), "actor_invalid")
		local index = needed(dropIndex(state, dropId), "unknown_drop")
		local drop = state.drops[index]
		demand(needed, not drop.expired, "drop_expired")
		local replayed, recovered = drop.recoveredBy ~= nil, 0
		demand(needed, not replayed or drop.recoveredBy == actorId, "drop_taken")
		demand(needed, replayed or nowSec < drop.expiresAtSec, "drop_expired")
		if not replayed then
			drop, recovered = resolve(state, index, "carried", actorId)
			drop.recoveredBy = actorId
		end
		local result = conclude(state, replayed, actorId, dropIndex(state, actorId) ~= nil)
		result.dropId = dropId
		result.recoveredCount = recovered
		return result
	end

	local function stepExpire(state: State, raw: Value.Raw, nowSec: number, needed: Codec.RequireField): Result
		local dropId = needed(text(raw.dropId), "drop_invalid")
		local index = needed(dropIndex(state, dropId), "unknown_drop")
		local drop = state.drops[index]
		demand(needed, drop.recoveredBy == nil, "drop_taken")
		local replayed, lost = drop.expired, 0
		demand(needed, replayed or nowSec >= drop.expiresAtSec, "drop_live")
		if not replayed then
			drop, lost = resolve(state, index, "lost", dropId)
			drop.expired = true
		end
		local result = conclude(state, replayed)
		result.dropId = dropId
		result.expiredCount = lost
		return result
	end

	local function selectClaims(carried: { Claim }, value: unknown): { Claim }?
		local wanted: { [string]: boolean } = {}
		local selected = stored.idList(value) or {}
		for _, claimId in selected do
			wanted[claimId] = true
		end
		local claims: { Claim } = {}
		for _, claim in carried do
			if wanted[claim.claimId] then
				table.insert(claims, claim)
			end
		end
		return if #claims > 0 and #claims == #selected then claims else nil
	end

	local function stepExtract(state: State, raw: Value.Raw, nowSec: number, needed: Codec.RequireField): Result
		local extractionId = needed(text(raw.extractionId), "extraction_invalid")
		local actorId = needed(text(raw.actorId), "actor_invalid")
		local campId = needed(text(raw.campId), "camp_invalid")

		local existing: Extraction? = nil
		for _, row in state.extractions do
			if row.extractionId == extractionId then
				demand(needed, row.actorId == actorId and row.campId == campId, "extraction_conflict")
				existing = row
			end
		end
		local extraction: Extraction
		if existing ~= nil then
			extraction = existing
		else
			local claims = carriedBy(state, actorId)
			if raw.claimIds ~= nil then
				claims = needed(selectClaims(claims, raw.claimIds), "claim_invalid")
			end
			demand(needed, #claims > 0, "nothing_carried")
			local totals = tally(claims)
			for _, total in totals do
				demand(needed, total.count <= MAX_COUNT, "count_invalid")
			end
			extraction = {
				extractionId = extractionId,
				actorId = actorId,
				campId = campId,
				atSec = nowSec,
				claimIds = idsOf(claims),
				totals = totals,
			}
			move(state, claims, "banked", extractionId)
			state.extractions = table.clone(state.extractions)
			table.insert(state.extractions, extraction)
		end
		local intents = intentsOf(extraction, needed)
		local banked = 0
		for _, total in extraction.totals do
			banked += total.count
		end
		local untrusted = banked == math.huge or dropIndex(state, extractionId) ~= nil
		local result = conclude(state, existing ~= nil, actorId, untrusted)
		result.extractionId = extractionId
		result.bankedCount = banked
		result.intents = intents
		return result
	end

	local RULES: { [string]: { read fields: { [string]: boolean }, read step: Step } } = {
		carry = { fields = Fields.set("kind", "claimId", "actorId", "materialId", "count"), step = stepCarry },
		release = { fields = Fields.set("kind", "dropId", "actorId", "cause", "expiresAtSec"), step = stepRelease },
		recover = { fields = Fields.set("kind", "dropId", "actorId"), step = stepRecover },
		expire = { fields = Fields.set("kind", "dropId"), step = stepExpire },
		extract = { fields = Fields.set("claimIds", "kind", "extractionId", "actorId", "campId"), step = stepExtract },
	}

	local Claims = {}

	function Claims.emptyState(): State
		return Value.freezeDeep({ lastClockSec = 0, claims = {}, drops = {}, extractions = {} })
	end

	function Claims.projectState(value: unknown): (State?, string?)
		local state, reason = project(value)
		return if state ~= nil then stored.admit(table.clone(state)) else nil, reason
	end

	function Claims.retireTransient(stateValue: unknown): (State?, string?)
		local state, reason = project(stateValue)
		if state == nil then
			return nil, reason
		end
		local claims: { Claim } = {}
		for _, claim in state.claims do
			if claim.status == "carried" or claim.status == "dropped" then
				table.insert(claims, claim)
			end
		end
		local drops: { Drop } = {}
		for _, drop in state.drops do
			if not drop.expired and drop.recoveredBy == nil then
				table.insert(drops, drop)
			end
		end
		return stored.admit({ lastClockSec = state.lastClockSec, claims = claims, drops = drops, extractions = {} }),
			nil
	end

	function Claims.step(stateValue: unknown, commandValue: unknown, nowSecValue: unknown): (Result?, string?)
		local state, stateReason = project(stateValue)
		if state == nil then
			return nil, stateReason
		end
		local command = Value.record(commandValue, COMMAND_FIELDS, false, false)
		return Codec.project(command, "command_shape_invalid", function(raw, needed): Result
			local rule = needed(Read.lookup(RULES, raw.kind), "command_kind_invalid")
			needed(Value.record(raw, rule.fields), "command_shape_invalid")
			local nowSec = needed(clock(nowSecValue), "clock_invalid")
			demand(needed, nowSec >= state.lastClockSec, "clock_regressed")
			local draft = table.clone(state)
			draft.lastClockSec = nowSec
			return rule.step(draft, raw, nowSec, needed)
		end)
	end

	function Claims.carriedOf(stateValue: unknown, actorIdValue: unknown): ({ Total }?, string?)
		local state, reason = project(stateValue)
		if state == nil then
			return nil, reason
		end
		local actorId = text(actorIdValue)
		if actorId == nil then
			return nil, "actor_invalid"
		end
		return Value.freezeDeep(tally(carriedBy(state, actorId))), nil
	end

	function Claims.census(stateValue: unknown): ({ CensusRow }?, string?)
		local state, reason = project(stateValue)
		if state == nil then
			return nil, reason
		end
		local byMaterial: { [string]: CensusRow } = {}
		local rows: { CensusRow } = {}
		for index, total in tally(state.claims) do
			rows[index] = { materialId = total.materialId, carried = 0, dropped = 0, banked = 0, lost = 0 }
			byMaterial[total.materialId] = rows[index]
		end
		for _, claim in state.claims do
			local row = byMaterial[claim.materialId]
			if claim.status == "carried" then
				row.carried += claim.count
			elseif claim.status == "dropped" then
				row.dropped += claim.count
			elseif claim.status == "banked" then
				row.banked += claim.count
			else
				row.lost += claim.count
			end
		end
		return Value.freezeDeep(rows), nil
	end

	function Claims.openDrops(stateValue: unknown, nowSecValue: unknown): ({ Drop }?, string?)
		local state, reason = project(stateValue)
		if state == nil then
			return nil, reason
		end
		local nowSec = clock(nowSecValue)
		if nowSec == nil then
			return nil, "clock_invalid"
		end
		local rows: { Drop } = {}
		for _, drop in state.drops do
			if drop.recoveredBy == nil and not drop.expired and nowSec < drop.expiresAtSec then
				table.insert(rows, drop)
			end
		end
		return Value.freezeDeep(rows), nil
	end

	Claims.REASONS = Value.freezeDeep({
		"state_invalid",
		"command_shape_invalid",
		"command_kind_invalid",
		"clock_invalid",
		"clock_regressed",
		"actor_invalid",
		"claim_invalid",
		"material_invalid",
		"count_invalid",
		"drop_invalid",
		"cause_invalid",
		"expiry_invalid",
		"camp_invalid",
		"extraction_invalid",
		"intent_id_too_long",
		"claim_conflict",
		"drop_conflict",
		"extraction_conflict",
		"unknown_drop",
		"drop_taken",
		"drop_expired",
		"drop_live",
		"nothing_carried",
	})
	Claims.STATUSES = Value.freezeDeep(Fields.set("carried", "dropped", "banked", "lost"))
	Claims.CAUSES = Value.freezeDeep(Fields.set("death", "disconnect", "teleport"))
	Claims.COMMAND_KINDS = Value.freezeDeep(Fields.set("carry", "release", "recover", "expire", "extract"))
	Claims.LEDGER_EVENT_KIND = LEDGER_EVENT_KIND
	Claims.INTENT_PREFIX = INTENT_PREFIX
	Claims.MAX_TEXT = MAX_TEXT
	Claims.MAX_COUNT = MAX_COUNT
	Claims.MAX_AT = config.maxAt

	return Value.freezeDeep(Claims)
end
return Value.freezeDeep(Cargo)
