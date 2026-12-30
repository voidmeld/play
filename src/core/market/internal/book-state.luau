--!strict
--!native

local Codec = require("../../../kernel/codec")
local Read = require("../../internal/read")
local Shape = require("../../internal/shape")
local Trust = require("../../internal/trust")
local Value = require("../../../kernel/value")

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
export type Turn = {
	read config: Config,
	read state: State,
	read raw: Value.Raw,
	read opId: string,
	read characterId: string?,
	read nowSec: number,
	read issued: { Receipt },
	read added: { Receipt },
	read touched: { Listing },
	read need: Codec.RequireField,
}

local SCHEMA_VERSION = 1
local PARCEL_ROWS = 256
local RECEIPT_KINDS: { [string]: ReceiptKind } = { proceeds = "proceeds", purchase = "purchase", ["return"] = "return" }

local need, check = Read.need, Read.check

local function plain(value: unknown): Value.Raw
	return need(if Value.hasMetatable(value) then nil else Value.raw(value))
end

local function closed<T>(raw: Value.Raw, built: T): T
	local extra, fields: unknown = 0, built
	for _ in raw do
		extra += 1
	end
	for _ in if type(fields) == "table" then fields else {} do
		extra -= 1
	end
	check(extra == 0)
	return built
end

local function close<K, V>(rows: { [K]: V })
	if not table.isfrozen(rows) then
		table.freeze(rows)
	end
end

local function listingIdOf(listing: Listing): unknown
	return listing.listingId
end

local function demand(turn: Turn, accepted: boolean, reason: string)
	Read.demand(turn.need, accepted, reason)
end

local function add(turn: Turn, receipt: Receipt)
	local state = turn.state
	if table.isfrozen(state.receipts) then
		state.receipts = table.clone(state.receipts)
	end
	Value.freezeDeep(receipt)
	table.insert(state.receipts, receipt)
	table.insert(turn.added, receipt)
end

local function codec(config: Config)
	local function identity(value: unknown): string?
		return Value.opaque(value, config.maxId)
	end

	local function time(value: unknown): number?
		return Value.whole(value, 0, config.maxTime)
	end

	local function actor(value: unknown): number?
		return Value.whole(value, 1, config.maxTime)
	end

	local function decodeListing(value: unknown): Listing
		local raw = plain(value)
		local listing: Listing = closed(raw, {
			listingId = need(identity(raw.listingId)),
			itemId = Read.optional(raw.itemId, identity),
			sellerId = need(actor(raw.sellerId)),
			sellerCharacterId = Read.optional(raw.sellerCharacterId, identity),
			count = need(Value.whole(raw.count, 1, config.maxCount)),
			unitPrice = need(Value.whole(raw.unitPrice, 1, config.maxPrice)),
			listedAtSec = need(time(raw.listedAtSec)),
			expiresAtSec = need(time(raw.expiresAtSec)),
			sold = Read.optWhole(raw.sold, 1, config.maxCount),
		})
		check(listing.expiresAtSec >= listing.listedAtSec)
		return listing
	end

	local function decodeReceipt(value: unknown): Receipt
		local raw = plain(value)
		return closed(raw, {
			receiptId = need(Value.opaque(raw.receiptId, config.maxId * 2)),
			itemId = Read.optional(raw.itemId, identity),
			ownerId = need(actor(raw.ownerId)),
			ownerCharacterId = Read.optional(raw.ownerCharacterId, identity),
			kind = need(Read.lookup(RECEIPT_KINDS, raw.kind)),
			opId = need(identity(raw.opId)),
			coin = need(Value.whole(raw.coin, 0, config.maxCoin)),
			goods = need(Value.whole(raw.goods, 0, config.maxCount * config.maxListings)),
			issuedAtSec = need(time(raw.issuedAtSec)),
		})
	end

	local function decodeReceipts(value: unknown, maximum: number, seen: { [string]: boolean }): { Receipt }
		local receipts = need(Read.arrayOf(value, maximum, decodeReceipt))
		for _, receipt in receipts do
			check(not seen[receipt.receiptId])
			seen[receipt.receiptId] = true
		end
		return receipts
	end

	local function decodeOperation(value: unknown): Operation
		local raw = plain(value)
		return closed(raw, {
			fingerprint = need(Value.opaque(raw.fingerprint, 16)),
			atSec = need(time(raw.atSec)),
			actorId = need(time(raw.actorId)),
			awaiting = Read.optional(raw.awaiting, Shape.boolean),
		})
	end

	local function copyState(value: unknown): State?
		return Read.from({}, function(): State
			local raw = plain(value)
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
			return closed(raw, {
				schemaVersion = SCHEMA_VERSION,
				realmId = need(Read.known(config.realms, raw.realmId)),
				materialId = need(identity(raw.materialId)),
				feeBps = need(Value.whole(raw.feeBps, config.minFeeBps, config.maxFeeBps)),
				lastClockSec = need(time(raw.lastClockSec)),
				listings = need(Read.uniqueArrayOf(raw.listings, config.maxListings, decodeListing, listingIdOf)),
				receipts = decodeReceipts(raw.receipts, config.maxReceipts + config.maxListings, seenReceipts),
				operations = operations,
				operationOrder = operationOrder,
				burnedCoin = need(Value.whole(raw.burnedCoin, 0, config.maxCoin)),
				outbox = Read.optional(raw.outbox, function(rows: unknown): { Parcel }?
					local lastSerial = need(spillSerial)
					return Read.uniqueArrayOf(rows, config.maxParcels or 0, function(row: unknown): Parcel
						local parcel = plain(row)
						local ownerId = need(actor(parcel.ownerId))
						local receipts = decodeReceipts(parcel.receipts, PARCEL_ROWS, seenReceipts)
						check(#receipts > 0)
						for _, receipt in receipts do
							check(receipt.ownerId == ownerId)
						end
						return closed(parcel, {
							serial = need(Value.whole(parcel.serial, 1, lastSerial)),
							ownerId = ownerId,
							receipts = receipts,
						})
					end, function(parcel: Parcel): unknown
						return parcel.ownerId
					end)
				end),
				spillSerial = spillSerial,
			})
		end)
	end

	local project, admit, view = Trust(copyState)

	local function verify(turn: Turn)
		local state, touched, added = turn.state, turn.touched, turn.added
		check(#state.receipts <= config.maxReceipts + config.maxListings)
		check(#state.operationOrder <= config.maxOperations + (config.fenceReserve or 0))
		check(state.burnedCoin <= config.maxCoin and (state.spillSerial or 0) <= config.maxTime)
		local fresh: { [string]: boolean } = {}
		for _, listing in touched do
			fresh[decodeListing(listing).listingId] = true
		end
		for _, receipt in added do
			check(not fresh[decodeReceipt(receipt).receiptId])
			fresh[receipt.receiptId] = true
		end
		if next(fresh) == nil then
			return
		end
		local seen = 0
		for _, listing in state.listings do
			seen += if fresh[listing.listingId] then 1 else 0
		end
		local function tally(receipts: { Receipt })
			for _, receipt in receipts do
				seen += if fresh[receipt.receiptId] then 1 else 0
			end
		end
		tally(state.receipts)
		for _, parcel in state.outbox or {} do
			tally(parcel.receipts)
		end
		check(seen == #touched + #added)
	end

	local function seal(turn: Turn): State
		local state = turn.state
		close(state.receipts)
		close(state.operations)
		close(state.operationOrder)
		local storable = Read.from({}, function(): boolean
			verify(turn)
			return true
		end)
		if storable then
			admit(state)
		end
		return Value.freezeDeep(state)
	end

	local function projectReceipt(value: unknown): Receipt?
		return Value.freezeDeep(Read.from({}, function(): Receipt
			return decodeReceipt(value)
		end))
	end

	return { project = project, view = view, seal = seal, receipt = projectReceipt }
end

return table.freeze({
	SCHEMA_VERSION = SCHEMA_VERSION,
	PARCEL_ROWS = PARCEL_ROWS,
	codec = codec,
	demand = demand,
	add = add,
})
