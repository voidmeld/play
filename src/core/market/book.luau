--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Listing = {
	listingId: string,
	itemId: string?,
	sellerId: number,
	sellerCharacterId: string?,
	count: number,
	unitPrice: number,
	listedAtSec: number,
	expiresAtSec: number,
	sold: number?,
}

export type ReceiptKind = "proceeds" | "purchase" | "return"

export type Receipt = {
	receiptId: string,
	itemId: string?,
	ownerId: number,
	ownerCharacterId: string?,
	kind: ReceiptKind,
	opId: string,
	coin: number,
	goods: number,
	issuedAtSec: number,
}

export type Parcel = { serial: number, ownerId: number, receipts: { Receipt } }

export type Operation = { fingerprint: string, atSec: number, actorId: number, awaiting: boolean? }

export type State = {
	schemaVersion: number,
	realmId: string,
	materialId: string,
	feeBps: number,
	lastClockSec: number,
	listings: { Listing },
	receipts: { Receipt },
	operations: { [string]: Operation },
	operationOrder: { string },
	burnedCoin: number,
	outbox: { Parcel }?,
	spillSerial: number?,
}

export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Receipt }?,
	fence: string?,
}

export type Command =
	{
		kind: "list",
		opId: string,
		itemId: string?,
		actorId: number,
		characterId: string?,
		actorRealmId: string,
		count: number,
		unitPrice: number,
	}
	| {
		kind: "cancel",
		opId: string,
		itemId: string?,
		actorId: number,
		characterId: string?,
		listingId: string,
	}
	| {
		kind: "fill",
		opId: string,
		itemId: string?,
		actorId: number,
		characterId: string?,
		actorRealmId: string,
		quantity: number,
		ceilingUnitPrice: number,
		holdCoin: number,
	}
	| {
		kind: "ack",
		opId: string,
		itemId: string?,
		actorId: number,
		characterId: string?,
		receiptIds: { string },
		settledOpIds: { string }?,
	}
	| { kind: "bind", opId: string, actorId: number, characterId: string, receiptIds: { string } }
	| { kind: "sweep", opId: string, itemId: string?, actorId: number? }
	| { kind: "void", opId: string, itemId: string?, actorId: number? }
	| { kind: "spill", opId: string, itemId: string?, actorId: number?, limit: number }
	| { kind: "clear", opId: string, itemId: string?, actorId: number?, serials: { number } }
export type Search = {
	limit: number?,
	sellerId: number?,
	sellerCharacterId: string?,
	itemId: string?,
	ceilingUnitPrice: number?,
}
export type Config = {
	listingTtlSec: number,
	minFeeBps: number,
	maxFeeBps: number,
	defaultFeeBps: number,
	maxListings: number,
	maxReceipts: number,
	operationRetentionSec: number,
	actorWindowSec: number,
	maxReceiptsPerOwner: number,
	maxOperations: number,
	maxOperationsPerActor: number,
	settledRetentionSec: number?,
	fenceReserve: number?,
	maxParcels: number?,
	maxListingsPerSeller: number,
	maxCount: number,
	maxPrice: number,
	maxId: number,
	maxTime: number,
	maxCoin: number,
	categoryPrefix: string,
	maxSearch: number,
	realms: { [string]: boolean },
}

type Turn = {
	read state: State,
	read raw: Value.Raw,
	read opId: string,
	read characterId: string?,
	read nowSec: number,
	read issued: { Receipt },
	read need: Codec.RequireField,
}
type Rule = {
	read required: { [string]: boolean },
	read optional: { [string]: boolean }?,
	read run: ((Turn) -> ())?,
	read retained: boolean?,
	read fenced: boolean?,
}

local PARCEL_ROWS = 256
local SCHEMA_VERSION = 1
local VOID_MARK = "voidvoidvoidvoid"
local RECEIPT_KINDS: { [string]: ReceiptKind } = { proceeds = "proceeds", purchase = "purchase", ["return"] = "return" }
local STATE_FIELDS = Fields.set(
	"schemaVersion",
	"realmId",
	"materialId",
	"feeBps",
	"lastClockSec",
	"listings",
	"receipts",
	"operations",
	"operationOrder",
	"burnedCoin",
	"outbox",
	"spillSerial"
)
local PARCEL_FIELDS = Fields.set("serial", "ownerId", "receipts")
local LISTING_FIELDS = Fields.set(
	"listingId",
	"itemId",
	"sellerId",
	"sellerCharacterId",
	"count",
	"unitPrice",
	"listedAtSec",
	"expiresAtSec",
	"sold"
)
local OPERATION_FIELDS = Fields.set("fingerprint", "atSec", "actorId", "awaiting")
local RECEIPT_FIELDS =
	Fields.set("receiptId", "itemId", "ownerId", "ownerCharacterId", "kind", "opId", "coin", "goods", "issuedAtSec")

local freezeDeep = Value.freezeDeep
local need, check = Read.need, Read.check

local function boundTo(rowCharacterId: string?, characterId: string?): boolean
	return rowCharacterId == nil or rowCharacterId == characterId
end

local function refused(reason: string): Result
	local refusal: Result = { ok = false, replayed = false, reason = reason }
	return freezeDeep(refusal)
end

local function demand(turn: Turn, accepted: boolean, reason: string)
	Read.demand(turn.need, accepted, reason)
end

local function issue(turn: Turn, receipt: Receipt)
	table.insert(turn.state.receipts, receipt)
	table.insert(turn.issued, receipt)
end

local function returned(listing: Listing, opId: string, ownerCharacterId: string?, nowSec: number): Receipt
	return {
		receiptId = "return:" .. listing.listingId,
		itemId = listing.itemId,
		ownerId = listing.sellerId,
		ownerCharacterId = ownerCharacterId,
		kind = "return",
		opId = opId,
		coin = 0,
		goods = listing.count,
		issuedAtSec = nowSec,
	}
end

local function hashText(text: string): string
	local first = 2166136261
	local second = 5381
	for index = 1, #text do
		local byte = string.byte(text, index)
		first = bit32.bxor(first, byte)
		first = (first * 16777619) % 4294967296
		second = (second * 33 + byte) % 4294967296
	end
	return string.format("%08x%08x", first, second)
end

local function fingerprint(command: Value.Raw): string
	local parts: { string } = {}
	local keys: { string } = {}
	for key in command do
		assert(type(key) == "string")
		table.insert(keys, key)
	end
	table.sort(keys)
	for _, key in keys do
		local value = command[key]
		if type(value) == "table" then
			local items: { string } = {}
			for _, item in assert(Value.dense(value, math.huge, false)) do
				table.insert(items, tostring(item))
			end
			table.sort(items)
			value = table.concat(items, ",")
		end
		table.insert(parts, key .. "=" .. tostring(value))
	end
	return hashText(table.concat(parts, "|"))
end

local function listingBefore(left: Listing, right: Listing): boolean
	if left.unitPrice ~= right.unitPrice then
		return left.unitPrice < right.unitPrice
	end
	if left.listedAtSec ~= right.listedAtSec then
		return left.listedAtSec < right.listedAtSec
	end
	return left.listingId < right.listingId
end

local function ownerReceipts(state: State, ownerId: number): number
	local count = 0
	for _, receipt in state.receipts do
		if receipt.ownerId == ownerId then
			count += 1
		end
	end
	return count
end

local function expire(state: State, nowSec: number)
	local open: { Listing } = {}
	for _, listing in state.listings do
		if listing.expiresAtSec <= nowSec then
			table.insert(state.receipts, returned(listing, listing.listingId, listing.sellerCharacterId, nowSec))
		else
			table.insert(open, listing)
		end
	end
	state.listings = open
end

local function forget(state: State, limit: number, stale: (Operation) -> boolean)
	local kept: { string } = {}
	local dropped = 0
	for _, opId in state.operationOrder do
		if dropped < limit and stale(state.operations[opId]) then
			state.operations[opId] = nil
			dropped += 1
		else
			table.insert(kept, opId)
		end
	end
	state.operationOrder = kept
end

local Market = {}

function Market.book(config: Config)
	local function identity(value: unknown): string?
		return Value.opaque(value, config.maxId)
	end

	local function receiptId(value: unknown): string?
		return Value.opaque(value, config.maxId * 2)
	end

	local function time(value: unknown): number?
		return Value.whole(value, 0, config.maxTime)
	end

	local function actor(value: unknown): number?
		return Value.whole(value, 1, config.maxTime)
	end

	local function fee(value: unknown): number?
		return Value.whole(value, config.minFeeBps, config.maxFeeBps)
	end

	local function decodeListing(value: unknown): Listing
		local raw = need(Value.record(value, LISTING_FIELDS))
		local listing: Listing = {
			listingId = need(identity(raw.listingId)),
			itemId = Read.optional(raw.itemId, identity),
			sellerId = need(actor(raw.sellerId)),
			sellerCharacterId = Read.optional(raw.sellerCharacterId, identity),
			count = need(Value.whole(raw.count, 1, config.maxCount)),
			unitPrice = need(Value.whole(raw.unitPrice, 1, config.maxPrice)),
			listedAtSec = need(time(raw.listedAtSec)),
			expiresAtSec = need(time(raw.expiresAtSec)),
			sold = Read.optWhole(raw.sold, 1, config.maxCount),
		}
		check(listing.expiresAtSec >= listing.listedAtSec)
		return listing
	end

	local function decodeReceipt(raw: Value.Raw): Receipt
		return {
			receiptId = need(receiptId(raw.receiptId)),
			itemId = Read.optional(raw.itemId, identity),
			ownerId = need(actor(raw.ownerId)),
			ownerCharacterId = Read.optional(raw.ownerCharacterId, identity),
			kind = need(Read.lookup(RECEIPT_KINDS, raw.kind)),
			opId = need(identity(raw.opId)),
			coin = need(Value.whole(raw.coin, 0, config.maxCoin)),
			goods = need(Value.whole(raw.goods, 0, config.maxCount * config.maxListings)),
			issuedAtSec = need(time(raw.issuedAtSec)),
		}
	end

	local function decodeReceipts(value: unknown, maximum: number, seen: { [string]: boolean }): { Receipt }
		return need(Read.arrayOf(value, maximum, function(row: unknown): Receipt
			local receipt = decodeReceipt(need(Value.record(row, RECEIPT_FIELDS)))
			check(not seen[receipt.receiptId])
			seen[receipt.receiptId] = true
			return receipt
		end))
	end

	local function decodeOperation(value: unknown): Operation
		local raw = need(Value.record(value, OPERATION_FIELDS))
		return {
			fingerprint = need(Value.opaque(raw.fingerprint, 16)),
			atSec = need(time(raw.atSec)),
			actorId = need(time(raw.actorId)),
			awaiting = Read.optional(raw.awaiting, Shape.boolean),
		}
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local seenReceipts: { [string]: boolean } = {}
			local operationRows = need(Value.raw(raw.operations))
			local operationOrder = need(
				Read.uniqueStrings(raw.operationOrder, config.maxOperations + (config.fenceReserve or 0), config.maxId)
			)
			local operations: { [string]: Operation } = {}
			for _, opId in operationOrder do
				operations[opId] = decodeOperation(operationRows[opId])
			end
			check(Read.count(operationRows) == #operationOrder)
			local spillSerial = Read.optWhole(raw.spillSerial, 1, config.maxTime)
			return {
				schemaVersion = SCHEMA_VERSION,
				realmId = need(Read.known(config.realms, raw.realmId)),
				materialId = need(identity(raw.materialId)),
				feeBps = need(fee(raw.feeBps)),
				lastClockSec = need(time(raw.lastClockSec)),
				listings = need(
					Read.uniqueArrayOf(
						raw.listings,
						config.maxListings,
						decodeListing,
						function(listing: Listing): unknown
							return listing.listingId
						end
					)
				),
				receipts = decodeReceipts(raw.receipts, config.maxReceipts + config.maxListings, seenReceipts),
				operations = operations,
				operationOrder = operationOrder,
				burnedCoin = need(Value.whole(raw.burnedCoin, 0, config.maxCoin)),
				outbox = Read.optional(raw.outbox, function(rows: unknown): { Parcel }?
					local lastSerial = need(spillSerial)
					return Read.uniqueArrayOf(rows, config.maxParcels or 0, function(row: unknown): Parcel
						local parcel = need(Value.record(row, PARCEL_FIELDS, true))
						local ownerId = need(actor(parcel.ownerId))
						local receipts = decodeReceipts(parcel.receipts, PARCEL_ROWS, seenReceipts)
						check(#receipts > 0)
						for _, receipt in receipts do
							check(receipt.ownerId == ownerId)
						end
						return {
							serial = need(Value.whole(parcel.serial, 1, lastSerial)),
							ownerId = ownerId,
							receipts = receipts,
						}
					end, function(parcel: Parcel): unknown
						return parcel.ownerId
					end)
				end),
				spillSerial = spillSerial,
			}
		end)
	end

	local function feeFor(gross: number, feeBps: number): number
		return math.ceil(gross * feeBps / 10000)
	end

	local function remember(turn: Turn, mark: string, actorId: number, fenced: boolean)
		local state, nowSec = turn.state, turn.nowSec
		local settledFor = config.settledRetentionSec
		forget(state, math.huge, function(operation: Operation): boolean
			local age = nowSec - operation.atSec
			return age >= config.operationRetentionSec
				or (
					settledFor ~= nil
					and operation.awaiting == false
					and age >= math.max(settledFor, config.actorWindowSec)
				)
		end)
		if actorId ~= 0 then
			local recent = 0
			for _, operation in state.operations do
				if operation.actorId == actorId and nowSec - operation.atSec < config.actorWindowSec then
					recent += 1
				end
			end
			demand(turn, recent < config.maxOperationsPerActor, "actor_saturated")
		end
		local room = config.maxOperations + (if fenced then 0 else config.fenceReserve or 0)
		if settledFor ~= nil and #state.operationOrder >= room then
			forget(state, #state.operationOrder + 1 - room, function(operation: Operation): boolean
				return operation.awaiting == false and nowSec - operation.atSec >= settledFor
			end)
		end
		demand(turn, #state.operationOrder < room, "book_saturated")
		state.operations[turn.opId] = {
			fingerprint = mark,
			atSec = nowSec,
			actorId = actorId,
			awaiting = if settledFor ~= nil then fenced else nil,
		}
		table.insert(state.operationOrder, turn.opId)
	end

	local function pack(state: State, limit: number)
		local parcels: { Parcel } = state.outbox or {}
		local waiting: { [number]: boolean } = {}
		for _, parcel in parcels do
			waiting[parcel.ownerId] = true
		end
		local counts: { [number]: number } = {}
		local owners: { number } = {}
		for _, receipt in state.receipts do
			local ownerId = receipt.ownerId
			if not waiting[ownerId] then
				if counts[ownerId] == nil then
					table.insert(owners, ownerId)
				end
				counts[ownerId] = (counts[ownerId] or 0) + 1
			end
		end
		table.sort(owners, function(left: number, right: number): boolean
			if counts[left] ~= counts[right] then
				return counts[left] > counts[right]
			end
			return left < right
		end)
		for index = 1, math.min(limit, #owners, (config.maxParcels or 0) - #parcels) do
			local ownerId = owners[index]
			local rows: { Receipt } = {}
			local kept: { Receipt } = {}
			for _, receipt in state.receipts do
				table.insert(if receipt.ownerId == ownerId and #rows < PARCEL_ROWS then rows else kept, receipt)
			end
			local serial = (state.spillSerial or 0) + 1
			state.receipts = kept
			state.spillSerial = serial
			table.insert(parcels, { serial = serial, ownerId = ownerId, receipts = rows })
		end
		state.outbox = if #parcels > 0 then parcels else nil
	end

	local function tradedItem(turn: Turn): string?
		local materialId, itemId = turn.state.materialId, identity(turn.raw.itemId)
		demand(turn, turn.raw.actorRealmId == turn.state.realmId, "realm_foreign")
		local categorized = string.sub(materialId, 1, #config.categoryPrefix) == config.categoryPrefix
		demand(turn, categorized == (turn.raw.itemId ~= nil) and categorized == (itemId ~= nil), "command_invalid")
		return itemId
	end

	local function list(turn: Turn)
		local state, raw = turn.state, turn.raw
		local actorId = turn.need(actor(raw.actorId), "command_invalid")
		local count = turn.need(Value.whole(raw.count, 1, config.maxCount), "command_invalid")
		local unitPrice = turn.need(Value.whole(raw.unitPrice, 1, config.maxPrice), "command_invalid")
		local itemId = tradedItem(turn)
		demand(turn, #state.listings < config.maxListings, "book_full")
		demand(turn, ownerReceipts(state, actorId) < config.maxReceiptsPerOwner, "receipts_unclaimed")
		local held = 0
		for _, listing in state.listings do
			if listing.sellerId == actorId then
				held += 1
			end
		end
		demand(turn, held < config.maxListingsPerSeller, "seller_listing_cap")
		table.insert(state.listings, {
			listingId = turn.opId,
			itemId = itemId,
			sellerId = actorId,
			sellerCharacterId = turn.characterId,
			count = count,
			unitPrice = unitPrice,
			listedAtSec = turn.nowSec,
			expiresAtSec = turn.nowSec + config.listingTtlSec,
		})
	end

	local function cancel(turn: Turn)
		local listings, raw = turn.state.listings, turn.raw
		local index = turn.need(
			Read.indexOf(listings, function(listing: Listing): boolean
				return listing.listingId == raw.listingId
			end),
			"listing_closed"
		)
		local listing = listings[index]
		demand(
			turn,
			listing.sellerId == raw.actorId and boundTo(listing.sellerCharacterId, turn.characterId),
			"listing_not_owned"
		)
		table.remove(listings, index)
		issue(turn, returned(listing, turn.opId, listing.sellerCharacterId or turn.characterId, turn.nowSec))
	end

	local function fill(turn: Turn)
		local state, raw, opId = turn.state, turn.raw, turn.opId
		local actorId = turn.need(actor(raw.actorId), "command_invalid")
		local quantity = turn.need(Value.whole(raw.quantity, 1, config.maxCount), "command_invalid")
		local ceiling = turn.need(Value.whole(raw.ceilingUnitPrice, 1, config.maxPrice), "command_invalid")
		local holdCoin = turn.need(Value.whole(raw.holdCoin, 1, config.maxCoin), "command_invalid")
		local itemId = tradedItem(turn)
		demand(turn, ownerReceipts(state, actorId) < config.maxReceiptsPerOwner, "receipts_unclaimed")
		local eligible: { Listing } = {}
		for _, listing in state.listings do
			if
				listing.sellerId ~= actorId
				and listing.itemId == itemId
				and listing.unitPrice <= ceiling
				and ownerReceipts(state, listing.sellerId) < config.maxReceiptsPerOwner
			then
				table.insert(eligible, listing)
			end
		end
		table.sort(eligible, listingBefore)
		local remaining, spent = quantity, 0
		for index, listing in eligible do
			if remaining == 0 then
				break
			end
			local take, sold = math.min(remaining, listing.count), listing.sold or 0
			local gross = take * listing.unitPrice
			local burned = feeFor((sold + take) * listing.unitPrice, state.feeBps)
				- feeFor(sold * listing.unitPrice, state.feeBps)
			remaining -= take
			spent += gross
			state.burnedCoin += burned
			listing.count -= take
			listing.sold = sold + take
			issue(turn, {
				receiptId = ("%s:proceeds:%d"):format(opId, index),
				ownerId = listing.sellerId,
				ownerCharacterId = listing.sellerCharacterId,
				kind = "proceeds",
				opId = opId,
				coin = gross - burned,
				goods = 0,
				issuedAtSec = turn.nowSec,
			})
		end
		demand(turn, remaining < quantity, "no_supply")
		demand(turn, spent <= holdCoin, "hold_insufficient")
		local open: { Listing } = {}
		for _, listing in state.listings do
			if listing.count > 0 then
				table.insert(open, listing)
			end
		end
		state.listings = open
		issue(turn, {
			receiptId = opId .. ":purchase",
			itemId = itemId,
			ownerId = actorId,
			ownerCharacterId = turn.characterId,
			kind = "purchase",
			opId = opId,
			coin = spent,
			goods = quantity - remaining,
			issuedAtSec = turn.nowSec,
		})
	end

	local function claimed(turn: Turn): (Receipt) -> boolean
		turn.need(actor(turn.raw.actorId), "command_invalid")
		local wanted: { [string]: boolean } = {}
		for _, id in turn.need(Read.arrayOf(turn.raw.receiptIds, config.maxReceipts, receiptId), "command_invalid") do
			wanted[id] = true
		end
		return function(receipt: Receipt): boolean
			return wanted[receipt.receiptId] == true
				and receipt.ownerId == turn.raw.actorId
				and boundTo(receipt.ownerCharacterId, turn.characterId)
		end
	end

	local function ack(turn: Turn)
		local state, raw = turn.state, turn.raw
		local acknowledged = claimed(turn)
		local kept: { Receipt } = {}
		for _, receipt in state.receipts do
			table.insert(if acknowledged(receipt) then turn.issued else kept, receipt)
		end
		state.receipts = kept
		if raw.settledOpIds == nil then
			return
		end
		for _, id in turn.need(Read.arrayOf(raw.settledOpIds, config.maxOperations, identity), "command_invalid") do
			local operation = state.operations[id]
			if operation ~= nil and operation.actorId == raw.actorId and config.settledRetentionSec ~= nil then
				operation.awaiting = false
			end
		end
	end

	local function bind(turn: Turn)
		local bindable = claimed(turn)
		for _, receipt in turn.state.receipts do
			if bindable(receipt) then
				receipt.ownerCharacterId = turn.characterId
				table.insert(turn.issued, receipt)
			end
		end
	end

	local function spill(turn: Turn)
		pack(turn.state, turn.need(Value.whole(turn.raw.limit, 1, config.maxParcels or 0), "command_invalid"))
	end

	local function clear(turn: Turn)
		local delivered: { [number]: boolean } = {}
		for _, serial in turn.need(Read.arrayOf(turn.raw.serials, config.maxParcels or 0, actor), "command_invalid") do
			delivered[serial] = true
		end
		local waiting: { Parcel } = {}
		for _, parcel in turn.state.outbox or {} do
			if not delivered[parcel.serial] then
				table.insert(waiting, parcel)
			end
		end
		turn.state.outbox = if #waiting > 0 then waiting else nil
	end

	local RULES: { [string]: Rule } = {
		list = {
			required = Fields.set("kind", "opId", "actorId", "actorRealmId", "count", "unitPrice"),
			optional = Fields.set("itemId", "characterId"),
			run = list,
			retained = true,
			fenced = true,
		},
		cancel = {
			required = Fields.set("kind", "opId", "actorId", "listingId"),
			optional = Fields.set("characterId"),
			run = cancel,
			retained = true,
		},
		fill = {
			required = Fields.set(
				"kind",
				"opId",
				"actorId",
				"actorRealmId",
				"quantity",
				"ceilingUnitPrice",
				"holdCoin"
			),
			optional = Fields.set("itemId", "characterId"),
			run = fill,
			retained = true,
			fenced = true,
		},
		ack = {
			required = Fields.set("kind", "opId", "actorId", "receiptIds"),
			optional = Fields.set("characterId", "settledOpIds"),
			run = ack,
		},
		bind = { required = Fields.set("kind", "opId", "actorId", "characterId", "receiptIds"), run = bind },
		sweep = { required = Fields.set("kind", "opId") },
		void = { required = Fields.set("kind", "opId") },
		spill = { required = Fields.set("kind", "opId", "limit"), run = spill },
		clear = { required = Fields.set("kind", "opId", "serials"), run = clear },
	}

	local Book = {}

	function Book.emptyState(realmId: unknown, materialId: unknown, feeBps: unknown): State?
		local feeRate = fee(if feeBps == nil then config.defaultFeeBps else feeBps)
		local realmName, material = Read.known(config.realms, realmId), identity(materialId)
		if realmName == nil or material == nil or feeRate == nil then
			return nil
		end
		local empty: State = {
			schemaVersion = SCHEMA_VERSION,
			realmId = realmName,
			materialId = material,
			feeBps = feeRate,
			lastClockSec = 0,
			listings = {},
			receipts = {},
			operations = {},
			operationOrder = {},
			burnedCoin = 0,
		}
		return freezeDeep(empty)
	end

	function Book.projectState(value: unknown): State?
		return freezeDeep(copyState(value))
	end

	function Book.knowsOperation(value: unknown, opId: unknown): boolean
		local state = copyState(value)
		return state ~= nil and type(opId) == "string" and state.operations[opId] ~= nil
	end

	function Book.apply(previous: unknown, commandValue: unknown, nowSecValue: unknown): Result
		local state = copyState(previous)
		if state == nil then
			return refused("state_invalid")
		end
		local applied, reason = Codec.project(Value.raw(commandValue), "command_invalid", function(raw, needed): Result
			local rule = needed(Read.lookup(RULES, raw.kind), "command_invalid")
			needed(Read.recordWith(commandValue, rule.required, rule.optional), "command_invalid")
			local turn: Turn = {
				state = state,
				raw = raw,
				opId = needed(identity(raw.opId), "command_invalid"),
				characterId = if raw.characterId ~= nil
					then needed(identity(raw.characterId), "command_invalid")
					else nil,
				nowSec = needed(time(nowSecValue), "clock_invalid"),
				issued = {},
				need = needed,
			}
			local void, mark = raw.kind == "void", fingerprint(raw)
			local prior = state.operations[turn.opId]
			if prior ~= nil then
				local voided = prior.fingerprint == VOID_MARK
				demand(
					turn,
					void or prior.fingerprint == mark,
					if voided then "operation_void" else "operation_conflict"
				)
				return {
					ok = true,
					state = state,
					replayed = true,
					reason = nil,
					receipts = {},
					fence = if not void then nil elseif voided then "voided" else "known",
				}
			end
			demand(turn, turn.nowSec >= state.lastClockSec, "clock_regressed")
			expire(state, turn.nowSec)
			if rule.run ~= nil then
				rule.run(turn)
			end
			if rule.retained then
				demand(turn, #state.receipts <= config.maxReceipts, "book_saturated")
				remember(turn, mark, needed(actor(raw.actorId), "command_invalid"), rule.fenced == true)
			elseif void then
				remember(turn, VOID_MARK, 0, false)
			end
			state.lastClockSec = turn.nowSec
			return {
				ok = true,
				state = state,
				replayed = false,
				reason = nil,
				receipts = turn.issued,
				fence = if void then "voided" else nil,
			}
		end)
		return if applied ~= nil then freezeDeep(applied) else refused(reason or "command_invalid")
	end

	function Book.search(value: unknown, query: unknown, nowSecValue: unknown): { Listing }?
		local state = copyState(value)
		return Read.from(Value.raw(query), function(raw): { Listing }
			local listings, now = need(state).listings, need(time(nowSecValue))
			local limit =
				need(Value.whole(if raw.limit == nil then config.maxSearch else raw.limit, 1, config.maxSearch))
			local ceiling = Read.optional(raw.ceilingUnitPrice, Shape.number)
			local sellerCharacterId = Read.optional(raw.sellerCharacterId, identity)
			local rows: { Listing } = {}
			for _, listing in listings do
				if
					listing.expiresAtSec > now
					and (raw.sellerId == nil or listing.sellerId == raw.sellerId)
					and (sellerCharacterId == nil or boundTo(listing.sellerCharacterId, sellerCharacterId))
					and (raw.itemId == nil or listing.itemId == raw.itemId)
					and (ceiling == nil or listing.unitPrice <= ceiling)
				then
					table.insert(rows, listing)
				end
			end
			table.sort(rows, listingBefore)
			local page: { Listing } = {}
			return freezeDeep(table.move(rows, 1, math.min(limit, #rows), 1, page))
		end)
	end

	function Book.receiptsFor(value: unknown, ownerId: unknown, characterValue: unknown?): { Receipt }?
		local state = copyState(value)
		local characterId = identity(characterValue)
		if state == nil or (characterValue ~= nil and characterId == nil) then
			return nil
		end
		local rows: { Receipt } = {}
		for _, receipt in state.receipts do
			if
				receipt.ownerId == ownerId and (characterId == nil or boundTo(receipt.ownerCharacterId, characterId))
			then
				table.insert(rows, receipt)
			end
		end
		return freezeDeep(rows)
	end

	function Book.projectReceipt(value: unknown): Receipt?
		return freezeDeep(Read.from(Value.record(value, RECEIPT_FIELDS), decodeReceipt))
	end

	Book.feeFor = feeFor
	return table.freeze(Book)
end

return table.freeze(Market)
