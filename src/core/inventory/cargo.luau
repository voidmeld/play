--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Status = "carried" | "dropped" | "banked" | "lost"

export type Cause = "death" | "disconnect" | "teleport"

export type Claim = {
	claimId: string,
	materialId: string,
	count: number,
	originActorId: string,
	status: Status,
	holderId: string,
}

export type Drop = {
	dropId: string,
	actorId: string,
	cause: Cause,
	droppedAtSec: number,
	expiresAtSec: number,
	claimIds: { string },
	recoveredBy: string?,
	expired: boolean,
}

export type Total = {
	materialId: string,
	count: number,
}

export type Extraction = {
	extractionId: string,
	actorId: string,
	campId: string,
	atSec: number,
	claimIds: { string },
	totals: { Total },
}

export type State = {
	lastClockSec: number,
	claims: { Claim },
	drops: { Drop },
	extractions: { Extraction },
}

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

local Cargo = {}

function Cargo.create(config: Config)
	local MAX_TEXT = config.maxText
	local MAX_COUNT = config.maxCount
	local MAX_AT = config.maxAt
	local LEDGER_EVENT_KIND = config.ledgerEventKind
	local INTENT_PREFIX = config.intentPrefix
	local INTENT_SEPARATOR = config.intentSeparator

	local STATUSES: { [string]: Status } =
		{ carried = "carried", dropped = "dropped", banked = "banked", lost = "lost" }
	local CAUSES: { [string]: Cause } = { death = "death", disconnect = "disconnect", teleport = "teleport" }
	local STATE_FIELDS = Fields.set("lastClockSec", "claims", "drops", "extractions")
	local CLAIM_FIELDS = Fields.set("claimId", "materialId", "count", "originActorId", "status", "holderId")
	local DROP_FIELDS =
		Fields.set("dropId", "actorId", "cause", "droppedAtSec", "expiresAtSec", "claimIds", "recoveredBy", "expired")
	local TOTAL_FIELDS = Fields.set("materialId", "count")
	local EXTRACTION_FIELDS = Fields.set("extractionId", "actorId", "campId", "atSec", "claimIds", "totals")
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

	type Context = {
		lastClockSec: number,
		claims: { Claim },
		claimById: { [string]: Claim },
		drops: { Drop },
		dropById: { [string]: Drop },
		extractions: { Extraction },
		extractionById: { [string]: Extraction },
	}
	type Step = (Context, Value.Raw, number, Codec.RequireField) -> Result

	local need, check, demand = Read.need, Read.check, Read.demand

	local function text(value: unknown): string?
		return Value.opaque(value, MAX_TEXT)
	end

	local function quantity(value: unknown): number?
		return Value.whole(value, 1, MAX_COUNT)
	end

	local function clock(value: unknown): number?
		return if type(value) == "number" and Value.finite(value) and value >= 0 and value <= MAX_AT then value else nil
	end

	local function idList(value: unknown): { string }?
		return Read.uniqueStrings(value, math.huge, MAX_TEXT, false)
	end

	local function record(value: unknown, fields: { [string]: boolean }): Value.Raw
		return need(Value.record(value, fields, false, false))
	end

	local function decodeClaim(value: unknown): Claim
		local raw = record(value, CLAIM_FIELDS)
		return {
			claimId = need(text(raw.claimId)),
			materialId = need(text(raw.materialId)),
			count = need(quantity(raw.count)),
			originActorId = need(text(raw.originActorId)),
			status = need(Read.lookup(STATUSES, raw.status)),
			holderId = need(text(raw.holderId)),
		}
	end

	local function decodeDrop(value: unknown): Drop
		local raw = record(value, DROP_FIELDS)
		local drop: Drop = {
			dropId = need(text(raw.dropId)),
			actorId = need(text(raw.actorId)),
			cause = need(Read.lookup(CAUSES, raw.cause)),
			droppedAtSec = need(clock(raw.droppedAtSec)),
			expiresAtSec = need(clock(raw.expiresAtSec)),
			claimIds = need(idList(raw.claimIds)),
			recoveredBy = Read.optText(raw.recoveredBy, MAX_TEXT),
			expired = need(Shape.boolean(raw.expired)),
		}
		check(drop.expiresAtSec > drop.droppedAtSec and not (drop.expired and drop.recoveredBy ~= nil))
		return drop
	end

	local function decodeTotal(value: unknown): Total
		local raw = record(value, TOTAL_FIELDS)
		return { materialId = need(text(raw.materialId)), count = need(quantity(raw.count)) }
	end

	local function decodeExtraction(value: unknown): Extraction
		local raw = record(value, EXTRACTION_FIELDS)
		local extraction: Extraction = {
			extractionId = need(text(raw.extractionId)),
			actorId = need(text(raw.actorId)),
			campId = need(text(raw.campId)),
			atSec = need(clock(raw.atSec)),
			claimIds = need(idList(raw.claimIds)),
			totals = need(Read.arrayOf(raw.totals, math.huge, decodeTotal, false)),
		}
		check(#extraction.claimIds > 0 and #extraction.totals > 0)
		for index = 2, #extraction.totals do
			check(extraction.totals[index].materialId > extraction.totals[index - 1].materialId)
		end
		return extraction
	end

	local function indexed<T>(value: unknown, decode: (unknown) -> T, keyOf: (T) -> string): ({ T }, { [string]: T })
		local rows = need(Read.arrayOf(value, math.huge, decode, false))
		local byId: { [string]: T } = {}
		for _, row in rows do
			local id = keyOf(row)
			check(byId[id] == nil)
			byId[id] = row
		end
		return rows, byId
	end

	local function checkCoherent(ctx: Context)
		local membership: { [string]: boolean } = {}
		for _, drop in ctx.drops do
			check(drop.droppedAtSec <= ctx.lastClockSec)
			for _, claimId in drop.claimIds do
				local claim = need(ctx.claimById[claimId])
				if drop.recoveredBy ~= nil then
					check(claim.holderId ~= drop.dropId)
				else
					check(
						claim.status == (if drop.expired then "lost" else "dropped") and claim.holderId == drop.dropId
					)
				end
				membership[drop.dropId .. "\0" .. claimId] = true
			end
		end
		for _, extraction in ctx.extractions do
			check(extraction.atSec <= ctx.lastClockSec)
			local sums: { [string]: number } = {}
			for _, claimId in extraction.claimIds do
				local claim = need(ctx.claimById[claimId])
				check(claim.status == "banked" and claim.holderId == extraction.extractionId)
				sums[claim.materialId] = (sums[claim.materialId] or 0) + claim.count
				membership[extraction.extractionId .. "\0" .. claimId] = true
			end
			for _, total in extraction.totals do
				check(sums[total.materialId] == total.count)
			end
			check(Read.count(sums) == #extraction.totals)
		end
		for _, claim in ctx.claims do
			if claim.status == "carried" then
				continue
			end
			if claim.status == "banked" then
				need(ctx.extractionById[claim.holderId])
			else
				local drop = need(ctx.dropById[claim.holderId])
				check(if claim.status == "lost" then drop.expired else not drop.expired and drop.recoveredBy == nil)
			end
			check(membership[claim.holderId .. "\0" .. claim.claimId] == true)
		end
	end

	local function project(value: unknown): (Context?, string?)
		local ctx = Read.from(Value.record(value, STATE_FIELDS, false, false), function(raw): Context
			local claims, claimById = indexed(raw.claims, decodeClaim, function(claim: Claim): string
				return claim.claimId
			end)
			local drops, dropById = indexed(raw.drops, decodeDrop, function(drop: Drop): string
				return drop.dropId
			end)
			local extractions, extractionById = indexed(
				raw.extractions,
				decodeExtraction,
				function(extraction: Extraction): string
					return extraction.extractionId
				end
			)
			local decoded: Context = {
				lastClockSec = need(clock(raw.lastClockSec)),
				claims = claims,
				claimById = claimById,
				drops = drops,
				dropById = dropById,
				extractions = extractions,
				extractionById = extractionById,
			}
			checkCoherent(decoded)
			return decoded
		end)
		return ctx, if ctx == nil then "state_invalid" else nil
	end

	local function snapshot(ctx: Context): State
		return Value.freezeDeep({
			lastClockSec = ctx.lastClockSec,
			claims = ctx.claims,
			drops = ctx.drops,
			extractions = ctx.extractions,
		})
	end

	local function carriedBy(ctx: Context, actorId: string): { Claim }
		local rows: { Claim } = {}
		for _, claim in ctx.claims do
			if claim.status == "carried" and claim.holderId == actorId then
				table.insert(rows, claim)
			end
		end
		return rows
	end

	local function units(rows: { Claim }): number
		local total = 0
		for _, row in rows do
			total += row.count
		end
		return total
	end

	local function conclude(ctx: Context, replayed: boolean, actorId: string?): Result
		return {
			state = snapshot(ctx),
			replayed = replayed,
			carriedCount = if actorId ~= nil then units(carriedBy(ctx, actorId)) else 0,
			droppedCount = 0,
			recoveredCount = 0,
			expiredCount = 0,
			bankedCount = 0,
			dropId = nil,
			extractionId = nil,
			intents = Value.freezeDeep({}),
		}
	end

	local function claimsOf(ctx: Context, claimIds: { string }): { Claim }
		local rows: { Claim } = {}
		for index, claimId in claimIds do
			rows[index] = ctx.claimById[claimId]
		end
		return rows
	end

	local function move(claims: { Claim }, status: Status, holderId: string): { string }
		local claimIds: { string } = {}
		for index, claim in claims do
			claim.status, claim.holderId = status, holderId
			claimIds[index] = claim.claimId
		end
		return claimIds
	end

	local function tally(claims: { Claim }): { Total }
		local byMaterial: { [string]: Total } = {}
		local totals: { Total } = {}
		for _, claim in claims do
			local total = byMaterial[claim.materialId]
			if total == nil then
				total = { materialId = claim.materialId, count = 0 }
				byMaterial[claim.materialId] = total
				table.insert(totals, total)
			end
			total.count += claim.count
		end
		table.sort(totals, function(left: Total, right: Total): boolean
			return left.materialId < right.materialId
		end)
		return totals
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

	local function stepCarry(ctx: Context, raw: Value.Raw, _nowSec: number, needed: Codec.RequireField): Result
		local claimId = needed(text(raw.claimId), "claim_invalid")
		local actorId = needed(text(raw.actorId), "actor_invalid")
		local materialId = needed(text(raw.materialId), "material_invalid")
		local count = needed(quantity(raw.count), "count_invalid")

		local existing = ctx.claimById[claimId]
		if existing ~= nil then
			demand(
				needed,
				existing.materialId == materialId and existing.count == count and existing.originActorId == actorId,
				"claim_conflict"
			)
		else
			local claim: Claim = {
				claimId = claimId,
				materialId = materialId,
				count = count,
				originActorId = actorId,
				status = "carried",
				holderId = actorId,
			}
			table.insert(ctx.claims, claim)
		end
		return conclude(ctx, existing ~= nil, actorId)
	end

	local function stepRelease(ctx: Context, raw: Value.Raw, nowSec: number, needed: Codec.RequireField): Result
		local dropId = needed(text(raw.dropId), "drop_invalid")
		local actorId = needed(text(raw.actorId), "actor_invalid")
		local cause = needed(Read.lookup(CAUSES, raw.cause), "cause_invalid")
		local expiresAtSec = needed(clock(raw.expiresAtSec), "expiry_invalid")
		demand(needed, expiresAtSec > nowSec, "expiry_invalid")

		local existing = ctx.dropById[dropId]
		local claims = if existing == nil then carriedBy(ctx, actorId) else {}
		if existing ~= nil then
			demand(
				needed,
				existing.actorId == actorId and existing.cause == cause and existing.expiresAtSec == expiresAtSec,
				"drop_conflict"
			)
		else
			table.insert(ctx.drops, {
				dropId = dropId,
				actorId = actorId,
				cause = cause,
				droppedAtSec = nowSec,
				expiresAtSec = expiresAtSec,
				claimIds = move(claims, "dropped", dropId),
				recoveredBy = nil,
				expired = false,
			})
		end
		local result = conclude(ctx, existing ~= nil, actorId)
		result.dropId = dropId
		result.droppedCount = units(claims)
		return result
	end

	local function stepRecover(ctx: Context, raw: Value.Raw, nowSec: number, needed: Codec.RequireField): Result
		local dropId = needed(text(raw.dropId), "drop_invalid")
		local actorId = needed(text(raw.actorId), "actor_invalid")
		local drop = needed(ctx.dropById[dropId], "unknown_drop")
		demand(needed, not drop.expired, "drop_expired")
		local replayed = drop.recoveredBy ~= nil
		demand(needed, not replayed or drop.recoveredBy == actorId, "drop_taken")
		demand(needed, replayed or nowSec < drop.expiresAtSec, "drop_expired")

		local claims = if replayed then {} else claimsOf(ctx, drop.claimIds)
		move(claims, "carried", actorId)
		drop.recoveredBy = actorId
		local result = conclude(ctx, replayed, actorId)
		result.dropId = dropId
		result.recoveredCount = units(claims)
		return result
	end

	local function stepExpire(ctx: Context, raw: Value.Raw, nowSec: number, needed: Codec.RequireField): Result
		local dropId = needed(text(raw.dropId), "drop_invalid")
		local drop = needed(ctx.dropById[dropId], "unknown_drop")
		demand(needed, drop.recoveredBy == nil, "drop_taken")
		local replayed = drop.expired
		demand(needed, replayed or nowSec >= drop.expiresAtSec, "drop_live")

		local claims = if replayed then {} else claimsOf(ctx, drop.claimIds)
		move(claims, "lost", dropId)
		drop.expired = true
		local result = conclude(ctx, replayed)
		result.dropId = dropId
		result.expiredCount = units(claims)
		return result
	end

	local function selectClaims(carried: { Claim }, value: unknown): { Claim }?
		local selected = idList(value)
		if selected == nil or #selected == 0 then
			return nil
		end
		local wanted: { [string]: boolean } = {}
		for _, claimId in selected do
			wanted[claimId] = true
		end
		local claims: { Claim } = {}
		for _, claim in carried do
			if wanted[claim.claimId] then
				table.insert(claims, claim)
			end
		end
		return if #claims == #selected then claims else nil
	end

	local function stepExtract(ctx: Context, raw: Value.Raw, nowSec: number, needed: Codec.RequireField): Result
		local extractionId = needed(text(raw.extractionId), "extraction_invalid")
		local actorId = needed(text(raw.actorId), "actor_invalid")
		local campId = needed(text(raw.campId), "camp_invalid")

		local existing = ctx.extractionById[extractionId]
		local extraction: Extraction
		local banked = 0
		if existing ~= nil then
			demand(needed, existing.actorId == actorId and existing.campId == campId, "extraction_conflict")
			extraction = existing
			for _, total in existing.totals do
				banked += total.count
			end
		else
			local claims = carriedBy(ctx, actorId)
			if raw.claimIds ~= nil then
				claims = needed(selectClaims(claims, raw.claimIds), "claim_invalid")
			end
			demand(needed, #claims > 0, "nothing_carried")
			banked = units(claims)
			local totals = tally(claims)
			for _, total in totals do
				demand(needed, total.count <= MAX_COUNT, "count_invalid")
			end
			extraction = {
				extractionId = extractionId,
				actorId = actorId,
				campId = campId,
				atSec = nowSec,
				claimIds = move(claims, "banked", extractionId),
				totals = totals,
			}
			table.insert(ctx.extractions, extraction)
		end
		local intents = intentsOf(extraction, needed)
		local result = conclude(ctx, existing ~= nil, actorId)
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
		local ctx, reason = project(value)
		if ctx == nil then
			return nil, reason
		end
		return snapshot(ctx), nil
	end

	function Claims.retireTransient(stateValue: unknown): (State?, string?)
		local ctx, reason = project(stateValue)
		if ctx == nil then
			return nil, reason
		end
		local claims: { Claim } = {}
		for _, claim in ctx.claims do
			if claim.status == "carried" or claim.status == "dropped" then
				table.insert(claims, claim)
			end
		end
		local drops: { Drop } = {}
		for _, drop in ctx.drops do
			if not drop.expired and drop.recoveredBy == nil then
				table.insert(drops, drop)
			end
		end
		ctx.claims, ctx.drops, ctx.extractions = claims, drops, {}
		return snapshot(ctx), nil
	end

	function Claims.step(stateValue: unknown, commandValue: unknown, nowSecValue: unknown): (Result?, string?)
		local ctx, stateReason = project(stateValue)
		if ctx == nil then
			return nil, stateReason
		end
		local command = Value.record(commandValue, COMMAND_FIELDS, false, false)
		return Codec.project(command, "command_shape_invalid", function(raw, needed): Result
			local rule = needed(Read.lookup(RULES, raw.kind), "command_kind_invalid")
			needed(Value.record(raw, rule.fields), "command_shape_invalid")
			local nowSec = needed(clock(nowSecValue), "clock_invalid")
			demand(needed, nowSec >= ctx.lastClockSec, "clock_regressed")
			ctx.lastClockSec = nowSec
			return rule.step(ctx, raw, nowSec, needed)
		end)
	end

	function Claims.carriedOf(stateValue: unknown, actorIdValue: unknown): ({ Total }?, string?)
		local ctx, reason = project(stateValue)
		if ctx == nil then
			return nil, reason
		end
		local actorId = text(actorIdValue)
		if actorId == nil then
			return nil, "actor_invalid"
		end
		return Value.freezeDeep(tally(carriedBy(ctx, actorId))), nil
	end

	function Claims.census(stateValue: unknown): ({ CensusRow }?, string?)
		local ctx, reason = project(stateValue)
		if ctx == nil then
			return nil, reason
		end
		local byMaterial: { [string]: CensusRow } = {}
		local rows: { CensusRow } = {}
		for _, total in tally(ctx.claims) do
			local row = { materialId = total.materialId, carried = 0, dropped = 0, banked = 0, lost = 0 }
			byMaterial[total.materialId] = row
			table.insert(rows, row)
		end
		for _, claim in ctx.claims do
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
		local ctx, reason = project(stateValue)
		if ctx == nil then
			return nil, reason
		end
		local nowSec = clock(nowSecValue)
		if nowSec == nil then
			return nil, "clock_invalid"
		end
		local rows: { Drop } = {}
		for _, drop in ctx.drops do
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
	Claims.MAX_AT = MAX_AT

	return Value.freezeDeep(Claims)
end
return Value.freezeDeep(Cargo)
