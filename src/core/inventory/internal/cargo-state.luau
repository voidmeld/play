--!strict
--!native

local Fields = require("../../internal/fields")
local Read = require("../../internal/read")
local Shape = require("../../internal/shape")
local Trust = require("../../internal/trust")
local Value = require("../../../kernel/value")

export type Limits = { read maxText: number, read maxCount: number, read maxAt: number }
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

local STATUSES: { [string]: Status } = { carried = "carried", dropped = "dropped", banked = "banked", lost = "lost" }
local CAUSES: { [string]: Cause } = { death = "death", disconnect = "disconnect", teleport = "teleport" }
local STATE_FIELDS = Fields.set("lastClockSec", "claims", "drops", "extractions")
local CLAIM_FIELDS = Fields.set("claimId", "materialId", "count", "originActorId", "status", "holderId")
local DROP_FIELDS =
	Fields.set("dropId", "actorId", "cause", "droppedAtSec", "expiresAtSec", "claimIds", "recoveredBy", "expired")
local TOTAL_FIELDS = Fields.set("materialId", "count")
local EXTRACTION_FIELDS = Fields.set("extractionId", "actorId", "campId", "atSec", "claimIds", "totals")

local need, check = Read.need, Read.check

local function record(value: unknown, fields: { [string]: boolean }): Value.Raw
	return need(Value.record(value, fields, false, false))
end

local function create(limits: Limits)
	local function text(value: unknown): string?
		return Value.opaque(value, limits.maxText)
	end

	local function quantity(value: unknown): number?
		return Value.whole(value, 1, limits.maxCount)
	end

	local function clock(value: unknown): number?
		return Read.finite(if type(value) == "number" and value >= 0 and value <= limits.maxAt then value else nil)
	end

	local function idList(value: unknown): { string }?
		return Read.uniqueStrings(value, math.huge, limits.maxText, false)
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
			recoveredBy = Read.optText(raw.recoveredBy, limits.maxText),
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

	local function checkCoherent(state: State)
		local claimById: { [string]: Claim } = {}
		for _, claim in state.claims do
			check(claimById[claim.claimId] == nil)
			claimById[claim.claimId] = claim
		end
		local listed: { [string]: boolean } = {}
		for _, drop in state.drops do
			check(drop.droppedAtSec <= state.lastClockSec)
			local status = if drop.expired then "lost" else "dropped"
			for _, claimId in drop.claimIds do
				local claim = need(claimById[claimId])
				local held = claim.holderId == drop.dropId
				check(if drop.recoveredBy ~= nil then not held else held and claim.status == status)
				listed[claimId] = held or listed[claimId]
			end
		end
		for _, extraction in state.extractions do
			check(extraction.atSec <= state.lastClockSec)
			local sums: { [string]: number } = {}
			for _, claimId in extraction.claimIds do
				local claim = need(claimById[claimId])
				check(claim.status == "banked" and claim.holderId == extraction.extractionId)
				sums[claim.materialId] = (sums[claim.materialId] or 0) + claim.count
				listed[claimId] = true
			end
			for _, total in extraction.totals do
				check(sums[total.materialId] == total.count)
			end
			check(Read.count(sums) == #extraction.totals)
		end
		for _, claim in state.claims do
			check(claim.status == "carried" or listed[claim.claimId] == true)
		end
	end

	local project, admit = Trust(function(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, false, false), function(raw): State
			local state: State = {
				claims = need(Read.arrayOf(raw.claims, math.huge, decodeClaim, false)),
				drops = need(Read.uniqueArrayOf(raw.drops, math.huge, decodeDrop, function(drop: Drop): unknown
					return drop.dropId
				end, false)),
				extractions = need(
					Read.uniqueArrayOf(raw.extractions, math.huge, decodeExtraction, function(row: Extraction): unknown
						return row.extractionId
					end, false)
				),
				lastClockSec = need(clock(raw.lastClockSec)),
			}
			checkCoherent(state)
			return state
		end)
	end)

	local function units(rows: { Claim }): number
		local total = 0
		for _, row in rows do
			total += row.count
		end
		return total
	end

	local function idsOf(rows: { Claim }): { string }
		local claimIds: { string } = {}
		for index, row in rows do
			claimIds[index] = row.claimId
		end
		return claimIds
	end

	local function carriedBy(state: State, actorId: string): { Claim }
		local rows: { Claim } = {}
		for _, claim in state.claims do
			if claim.status == "carried" and claim.holderId == actorId then
				table.insert(rows, claim)
			end
		end
		return rows
	end

	local function dropIndex(state: State, dropId: string): number?
		for index, drop in state.drops do
			if drop.dropId == dropId then
				return index
			end
		end
		return nil
	end

	local function move(state: State, rows: { Claim }, status: Status, holderId: string)
		local moving: { [Claim]: boolean } = {}
		for _, claim in rows do
			moving[claim] = true
		end
		state.claims = table.clone(state.claims)
		for index, claim in state.claims do
			if moving[claim] then
				local moved = table.clone(claim)
				moved.status, moved.holderId = status, holderId
				state.claims[index] = moved
			end
		end
	end

	local function resolve(state: State, index: number, status: Status, holderId: string): (Drop, number)
		local drop = table.clone(state.drops[index])
		local rows: { Claim } = {}
		for _, claim in state.claims do
			if claim.status == "dropped" and claim.holderId == drop.dropId then
				table.insert(rows, claim)
			end
		end
		move(state, rows, status, holderId)
		state.drops = table.clone(state.drops)
		state.drops[index] = drop
		return drop, units(rows)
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

	return {
		text = text,
		quantity = quantity,
		clock = clock,
		idList = idList,
		project = project,
		admit = admit,
		units = units,
		idsOf = idsOf,
		carriedBy = carriedBy,
		dropIndex = dropIndex,
		move = move,
		resolve = resolve,
		tally = tally,
	}
end

return table.freeze({ CAUSES = table.freeze(CAUSES), create = create })
