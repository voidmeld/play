--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Pending = {
	kind: "consign" | "buy",
	realmId: string,
	materialId: string,
	bookId: string?,
	count: number,
	hold: number,
	startedAtSec: number,
}

export type State = {
	schemaVersion: number,
	userId: number,
	coin: number,
	goods: { [string]: number },
	pending: { [string]: Pending },
	claimedOrder: { string },
}

export type Ledger = {
	schemaVersion: number,
	pending: { [string]: Pending },
	claimedOrder: { string },
}

export type Result =
	{ ok: true, state: State, replayed: boolean, reason: nil }
	| { ok: false, state: nil, replayed: false, reason: string }

export type Config = {
	claimedWindow: number,
	healRetentionSec: number,
	maxPending: number,
	maxId: number,
	maxCount: number,
	maxCoin: number,
	maxTime: number,
	realms: { [string]: boolean },
}

type Kind = "consign" | "buy"
type Action = (State, Codec.RequireField) -> boolean

local SCHEMA_VERSION = 1
local KINDS: { [string]: Kind } = { consign = "consign", buy = "buy" }
local STATE_FIELDS = Fields.set("schemaVersion", "userId", "coin", "goods", "pending", "claimedOrder")
local LEDGER_FIELDS = Fields.set("schemaVersion", "pending", "claimedOrder")
local PENDING_FIELDS = Fields.set("kind", "realmId", "materialId", "bookId", "count", "hold", "startedAtSec")
local RECEIPT_FIELDS = Fields.set("receiptId", "ownerId", "kind", "opId", "coin", "goods", "issuedAtSec")
local RECEIPT_OPTIONS = Fields.set("itemId", "ownerCharacterId")

local freezeDeep, need, demand = Value.freezeDeep, Read.need, Read.demand

local function addGoods(state: State, materialId: string, count: number)
	local total = (state.goods[materialId] or 0) + count
	state.goods[materialId] = if total > 0 then total else nil
end

local function refundPending(state: State, opId: string, pending: Pending)
	if pending.kind == "consign" then
		addGoods(state, pending.materialId, pending.count)
	else
		state.coin += pending.hold
	end
	state.pending[opId] = nil
end

local function pendingAt(state: State, opId: unknown): (Pending?, string)
	local id = if type(opId) == "string" then opId else ""
	return state.pending[id], id
end

local function ledgerFrom(state: State?): Ledger?
	if state == nil then
		return nil
	end
	return freezeDeep({
		schemaVersion = state.schemaVersion,
		pending = state.pending,
		claimedOrder = state.claimedOrder,
	})
end

local Wallets = {}

function Wallets.wallet(config: Config)
	local function identity(value: unknown): string?
		return Value.opaque(value, config.maxId)
	end

	local function decodePending(value: unknown): Pending?
		return Read.from(Value.record(value, PENDING_FIELDS), function(raw): Pending
			local kind = need(Read.lookup(KINDS, raw.kind))
			local countHigh = if kind == "consign" then config.maxCount else 0
			local holdHigh = if kind == "buy" then config.maxCoin else 0
			return {
				kind = kind,
				realmId = need(Read.known(config.realms, raw.realmId)),
				materialId = need(identity(raw.materialId)),
				bookId = Read.optional(raw.bookId, identity),
				count = need(Value.whole(raw.count, if kind == "consign" then 1 else 0, countHigh)),
				hold = need(Value.whole(raw.hold, if kind == "buy" then 1 else 0, holdHigh)),
				startedAtSec = need(Value.whole(raw.startedAtSec, 0, config.maxTime)),
			}
		end)
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS), function(raw): State
			Read.check(raw.schemaVersion == SCHEMA_VERSION)
			return {
				schemaVersion = SCHEMA_VERSION,
				userId = need(Value.whole(raw.userId, 1, config.maxTime)),
				coin = need(Value.whole(raw.coin, 0, config.maxCoin)),
				goods = need(Read.mapOf(Value.raw(raw.goods), math.huge, identity, function(count: unknown): number?
					return Value.whole(count, 1, config.maxCount)
				end)),
				pending = need(Read.mapOf(Value.raw(raw.pending), config.maxPending, identity, decodePending)),
				claimedOrder = need(Read.uniqueStrings(raw.claimedOrder, config.claimedWindow, config.maxId * 2)),
			}
		end)
	end

	local function transact(previous: unknown, act: Action): Result
		local state = copyState(previous)
		if state == nil then
			local malformed: Result = { ok = false, state = nil, replayed = false, reason = "state_invalid" }
			return freezeDeep(malformed)
		end
		local replayed, reason = Read.attempt(function(needed): boolean
			return act(state, needed)
		end)
		local result: Result = if replayed == nil
			then { ok = false, state = nil, replayed = false, reason = reason or "state_invalid" }
			else { ok = true, state = state, replayed = replayed, reason = nil }
		return freezeDeep(result)
	end

	local Wallet = {}

	function Wallet.emptyState(userId: unknown, coin: unknown, goods: unknown): State?
		return freezeDeep(copyState({
			schemaVersion = SCHEMA_VERSION,
			userId = userId,
			coin = coin,
			goods = goods,
			pending = {},
			claimedOrder = {},
		}))
	end

	function Wallet.projectState(value: unknown): State?
		return freezeDeep(copyState(value))
	end

	local function beginOperation(
		previous: unknown,
		kind: Kind,
		opValue: unknown,
		realmValue: unknown,
		materialValue: unknown,
		quantityValue: unknown,
		nowValue: unknown,
		bookValue: unknown?
	): Result
		return transact(previous, function(state, needed): boolean
			local opId = needed(identity(opValue), "request_invalid")
			local quantity = needed(
				Value.whole(quantityValue, 1, if kind == "consign" then config.maxCount else config.maxCoin),
				"request_invalid"
			)
			local entry: Pending = {
				kind = kind,
				realmId = needed(Read.known(config.realms, realmValue), "request_invalid"),
				materialId = needed(identity(materialValue), "request_invalid"),
				bookId = if bookValue ~= nil then needed(identity(bookValue), "request_invalid") else nil,
				count = if kind == "consign" then quantity else 0,
				hold = if kind == "buy" then quantity else 0,
				startedAtSec = needed(Value.whole(nowValue, 0, config.maxTime), "request_invalid"),
			}
			local existing = state.pending[opId]
			if existing ~= nil then
				demand(
					needed,
					existing.kind == kind
						and existing.realmId == entry.realmId
						and existing.materialId == entry.materialId
						and existing.bookId == entry.bookId
						and existing.count == entry.count
						and existing.hold == entry.hold,
					"operation_conflict"
				)
				return true
			end
			demand(needed, Read.count(state.pending) < config.maxPending, "pending_full")
			demand(needed, (state.goods[entry.materialId] or 0) >= entry.count, "goods_insufficient")
			demand(needed, state.coin >= entry.hold, "coin_insufficient")
			addGoods(state, entry.materialId, -entry.count)
			state.coin -= entry.hold
			state.pending[opId] = entry
			return false
		end)
	end

	function Wallet.beginConsign(
		previous: unknown,
		opId: unknown,
		realmId: unknown,
		materialId: unknown,
		count: unknown,
		nowSec: unknown,
		bookId: unknown?
	): Result
		return beginOperation(previous, "consign", opId, realmId, materialId, count, nowSec, bookId)
	end

	function Wallet.beginBuy(
		previous: unknown,
		opId: unknown,
		realmId: unknown,
		materialId: unknown,
		hold: unknown,
		nowSec: unknown,
		bookId: unknown?
	): Result
		return beginOperation(previous, "buy", opId, realmId, materialId, hold, nowSec, bookId)
	end

	function Wallet.refund(previous: unknown, opId: unknown): Result
		return transact(previous, function(state): boolean
			local pending, id = pendingAt(state, opId)
			if pending == nil then
				return true
			end
			refundPending(state, id, pending)
			return false
		end)
	end

	function Wallet.settleConsign(previous: unknown, opId: unknown): Result
		return transact(previous, function(state, needed): boolean
			local pending, id = pendingAt(state, opId)
			demand(needed, pending == nil or pending.kind == "consign", "operation_conflict")
			state.pending[id] = nil
			return pending == nil
		end)
	end

	function Wallet.claim(previous: unknown, receiptValue: unknown, materialId: unknown, characterId: unknown?): Result
		return transact(previous, function(state, needed): boolean
			local receipt = needed(Read.recordWith(receiptValue, RECEIPT_FIELDS, RECEIPT_OPTIONS), "receipt_invalid")
			local material = needed(identity(materialId), "receipt_invalid")
			local receiptId = needed(Shape.string(receipt.receiptId), "receipt_invalid")
			local ownerCharacterId = receipt.ownerCharacterId
			demand(
				needed,
				receipt.ownerId == state.userId and (ownerCharacterId == nil or ownerCharacterId == characterId),
				"receipt_not_owned"
			)
			if table.find(state.claimedOrder, receiptId) ~= nil then
				return true
			end
			demand(needed, characterId == nil or ownerCharacterId ~= nil, "receipt_unbound")
			if receipt.kind == "proceeds" then
				local coin = needed(Value.whole(receipt.coin, 0, config.maxCoin), "receipt_invalid")
				demand(needed, receipt.goods == 0, "receipt_invalid")
				state.coin += coin
			elseif receipt.kind == "return" then
				local goods = needed(Value.whole(receipt.goods, 1, config.maxCount), "receipt_invalid")
				demand(needed, receipt.coin == 0, "receipt_invalid")
				addGoods(state, material, goods)
			else
				demand(needed, receipt.kind == "purchase", "receipt_invalid")
				local held, opId = pendingAt(state, receipt.opId)
				local pending = needed(held, "purchase_unmatched")
				demand(needed, pending.kind == "buy" and pending.materialId == material, "purchase_unmatched")
				local spent = needed(Value.whole(receipt.coin, 0, pending.hold), "receipt_invalid")
				local goods = needed(Value.whole(receipt.goods, 1, config.maxCount), "receipt_invalid")
				state.coin += pending.hold - spent
				addGoods(state, material, goods)
				state.pending[opId] = nil
			end
			Receipts.push(state.claimedOrder, receiptId, config.claimedWindow)
			return false
		end)
	end

	function Wallet.heal(previous: unknown, opId: unknown, bookKnowsOperation: unknown, nowSec: unknown): Result
		return transact(previous, function(state, needed): boolean
			demand(needed, type(bookKnowsOperation) == "boolean", "request_invalid")
			local now = needed(Value.whole(nowSec, 0, config.maxTime), "request_invalid")
			local pending, id = pendingAt(state, opId)
			if pending == nil or (bookKnowsOperation and pending.kind ~= "consign") then
				return true
			end
			if bookKnowsOperation then
				state.pending[id] = nil
			else
				demand(needed, now - pending.startedAtSec < config.healRetentionSec, "heal_ambiguous")
				refundPending(state, id, pending)
			end
			return false
		end)
	end

	function Wallet.npcTrade(
		previous: unknown,
		side: unknown,
		materialId: unknown,
		count: unknown,
		unitPrice: unknown
	): Result
		return transact(previous, function(state, needed): boolean
			demand(needed, side == "sell" or side == "buy", "request_invalid")
			local material = needed(identity(materialId), "request_invalid")
			local quantity = needed(Value.whole(count, 1, config.maxCount), "request_invalid")
			local total = quantity * needed(Value.whole(unitPrice, 1, config.maxCoin), "request_invalid")
			if side == "sell" then
				demand(needed, (state.goods[material] or 0) >= quantity, "goods_insufficient")
				demand(needed, state.coin + total <= config.maxCoin, "coin_overflow")
				addGoods(state, material, -quantity)
				state.coin += total
			else
				demand(needed, state.coin >= total, "coin_insufficient")
				state.coin -= total
				addGoods(state, material, quantity)
			end
			return false
		end)
	end

	function Wallet.emptyLedger(): Ledger
		return freezeDeep({ schemaVersion = SCHEMA_VERSION, pending = {}, claimedOrder = {} })
	end

	function Wallet.compose(userId: unknown, coin: unknown, goods: unknown, ledgerValue: unknown): State?
		local ledger = Value.record(ledgerValue, LEDGER_FIELDS, true)
		if ledger == nil then
			return nil
		end
		return Wallet.projectState({
			schemaVersion = ledger.schemaVersion,
			userId = userId,
			coin = coin,
			goods = goods,
			pending = ledger.pending,
			claimedOrder = ledger.claimedOrder,
		})
	end

	function Wallet.projectLedger(userId: unknown, value: unknown): Ledger?
		return ledgerFrom(Wallet.compose(userId, 0, {}, value))
	end

	function Wallet.ledgerOf(stateValue: unknown): Ledger?
		return ledgerFrom(copyState(stateValue))
	end

	return table.freeze(Wallet)
end

return table.freeze(Wallets)
