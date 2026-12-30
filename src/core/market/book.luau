--!strict
--!native

local BookState = require("./internal/book-state")
local Claims = require("./internal/book-claims")
local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Operations = require("./internal/book-operations")
local Ranking = require("./internal/book-ranking")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Trades = require("./internal/book-trades")
local Value = require("../../kernel/value")

export type Listing = BookState.Listing
export type ReceiptKind = BookState.ReceiptKind
export type Receipt = BookState.Receipt
export type Parcel = BookState.Parcel
export type Operation = BookState.Operation
export type State = BookState.State
export type Result = BookState.Result
export type Command = BookState.Command
export type Search = BookState.Search
export type Config = BookState.Config

type Fields = { [string]: boolean }
type Rule = { read fields: Fields, read options: Fields, read run: (BookState.Turn) -> (), read fenced: boolean? }

local NAMED, TRADED = Fields.set("characterId"), Fields.set("itemId", "characterId")
local CLAIM = Fields.set("actorId", "receiptIds")
local LIST = Fields.set("actorId", "actorRealmId", "count", "unitPrice")
local FILL = Fields.set("actorId", "actorRealmId", "quantity", "ceilingUnitPrice", "holdCoin")
local BIND = Fields.set("actorId", "characterId", "receiptIds")

local function rule(run: (BookState.Turn) -> (), fields: Fields, options: Fields?, fenced: boolean?): Rule
	return { run = run, fields = fields, options = options or {}, fenced = fenced }
end

local RULES: { [string]: Rule } = {
	list = rule(Trades.list, LIST, TRADED, true),
	cancel = rule(Trades.cancel, Fields.set("actorId", "listingId"), NAMED, false),
	fill = rule(Trades.fill, FILL, TRADED, true),
	ack = rule(Claims.ack, CLAIM, Fields.set("characterId", "settledOpIds")),
	bind = rule(Claims.bind, BIND),
	sweep = rule(function() end, {}),
	void = rule(function() end, {}),
	spill = rule(Claims.spill, Fields.set("limit")),
	clear = rule(Claims.clear, Fields.set("serials")),
}

local freezeDeep, need, demand = Value.freezeDeep, Read.need, Read.demand

local function refused(reason: string): Result
	local refusal: Result = { ok = false, replayed = false, reason = reason }
	return freezeDeep(refusal)
end

local function complete(raw: Value.Raw, shape: Rule): boolean
	for name in shape.fields do
		if raw[name] == nil then
			return false
		end
	end
	for name in raw do
		if type(name) ~= "string" then
			return false
		elseif not (shape.fields[name] or shape.options[name] or name == "kind" or name == "opId") then
			return false
		end
	end
	return true
end

local Market = {}

function Market.book(config: Config)
	local codec = BookState.codec(config)
	local project = codec.project

	local Book = {}

	function Book.emptyState(realmId: unknown, materialId: unknown, feeBps: unknown): State?
		return project({
			schemaVersion = BookState.SCHEMA_VERSION,
			realmId = realmId,
			materialId = materialId,
			feeBps = if feeBps == nil then config.defaultFeeBps else feeBps,
			lastClockSec = 0,
			listings = {},
			receipts = {},
			operations = {},
			operationOrder = {},
			burnedCoin = 0,
		})
	end

	function Book.projectState(value: unknown): State?
		return project(value)
	end

	function Book.knowsOperation(value: unknown, opId: unknown): boolean
		local known = codec.view(value)
		return known ~= nil and type(opId) == "string" and known.operations[opId] ~= nil
	end

	function Book.apply(previous: unknown, commandValue: unknown, nowSecValue: unknown): Result
		local known = project(previous)
		if known == nil then
			return refused("state_invalid")
		end
		local applied, reason = Codec.project(commandValue, "command_invalid", function(raw, needed): Result
			local shape = needed(Read.lookup(RULES, raw.kind), "command_invalid")
			demand(needed, complete(raw, shape), "command_invalid")
			local opId = needed(Value.opaque(raw.opId, config.maxId), "command_invalid")
			local characterId = Value.opaque(raw.characterId, config.maxId)
			demand(needed, raw.characterId == nil or characterId ~= nil, "command_invalid")
			local nowSec = needed(Value.whole(nowSecValue, 0, config.maxTime), "clock_invalid")
			local void, prior = raw.kind == "void", known.operations[opId]
			Operations.check(raw)
			if prior ~= nil then
				local voided = prior.fingerprint == Operations.VOID_MARK
				demand(
					needed,
					void or prior.fingerprint == Operations.fingerprint(raw),
					if voided then "operation_void" else "operation_conflict"
				)
				return {
					ok = true,
					state = known,
					replayed = true,
					receipts = {},
					fence = if not void then nil elseif voided then "voided" else "known",
				}
			end
			demand(needed, nowSec >= known.lastClockSec, "clock_regressed")
			local turn: BookState.Turn = {
				config = config,
				state = table.clone(known),
				raw = raw,
				opId = opId,
				characterId = characterId,
				nowSec = nowSec,
				issued = {},
				added = {},
				touched = {},
				need = needed,
			}
			Trades.expire(turn)
			shape.run(turn)
			if shape.fenced ~= nil then
				demand(needed, #turn.state.receipts <= config.maxReceipts, "book_saturated")
				local actorId = needed(Value.whole(raw.actorId, 1, config.maxTime), "command_invalid")
				Operations.remember(turn, Operations.fingerprint(raw), actorId, shape.fenced)
			elseif void then
				Operations.remember(turn, Operations.VOID_MARK, 0, false)
			end
			turn.state.lastClockSec = nowSec
			return {
				ok = true,
				state = codec.seal(turn),
				replayed = false,
				receipts = turn.issued,
				fence = if void then "voided" else nil,
			}
		end)
		return if applied ~= nil then freezeDeep(applied) else refused(reason or "command_invalid")
	end

	function Book.search(value: unknown, query: unknown, nowSecValue: unknown): { Listing }?
		local known = codec.view(value)
		return Read.from(Value.raw(query), function(raw): { Listing }
			local listings, now = need(known).listings, need(Value.whole(nowSecValue, 0, config.maxTime))
			local limit =
				need(Value.whole(if raw.limit == nil then config.maxSearch else raw.limit, 1, config.maxSearch))
			local ceiling = Read.optional(raw.ceilingUnitPrice, Shape.number)
			local characterId = Read.optText(raw.sellerCharacterId, config.maxId)
			local rows: { Listing } = {}
			for _, listing in Ranking.of(listings) do
				local owner = listing.sellerCharacterId
				if #rows == limit or not (ceiling == nil or listing.unitPrice <= ceiling) then
					break
				elseif
					listing.expiresAtSec > now
					and (raw.sellerId == nil or listing.sellerId == raw.sellerId)
					and (characterId == nil or owner == nil or owner == characterId)
					and (raw.itemId == nil or listing.itemId == raw.itemId)
				then
					table.insert(rows, listing)
				end
			end
			return freezeDeep(rows)
		end)
	end

	function Book.receiptsFor(value: unknown, ownerId: unknown, characterValue: unknown?): { Receipt }?
		local known = codec.view(value)
		local characterId = Value.opaque(characterValue, config.maxId)
		if known == nil or (characterValue ~= nil and characterId == nil) then
			return nil
		end
		local rows: { Receipt } = {}
		for _, receipt in known.receipts do
			local owner = receipt.ownerCharacterId
			if receipt.ownerId == ownerId and (characterId == nil or owner == nil or owner == characterId) then
				table.insert(rows, receipt)
			end
		end
		return freezeDeep(rows)
	end

	function Book.projectReceipt(value: unknown): Receipt?
		return codec.receipt(value)
	end

	Book.feeFor = Trades.feeFor
	return table.freeze(Book)
end

return table.freeze(Market)
