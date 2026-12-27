--!strict
--!native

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

type Raw = Value.Raw
type Fields = { [string]: boolean }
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

local PARCEL_ROWS = 256

local Market = {}

function Market.book(config: Config)
	local SCHEMA_VERSION = 1
	local freezeDeep = Value.freezeDeep
	local function whole(value: unknown, low: number, high: number): boolean
		return Value.whole(value, low, high) ~= nil
	end
	local function opaque(value: unknown, limit: number): boolean
		return Value.opaque(value, limit) ~= nil
	end
	local function exact(value: unknown, fields: { [string]: boolean }): boolean
		return Value.record(value, fields, true) ~= nil
	end
	local dense = Value.dense

	local STATE_FIELDS = Value.freezeDeep({
		schemaVersion = true,
		realmId = true,
		materialId = true,
		feeBps = true,
		lastClockSec = true,
		listings = true,
		receipts = true,
		operations = true,
		operationOrder = true,
		burnedCoin = true,
		outbox = true,
		spillSerial = true,
	})
	local PARCEL_FIELDS = Value.freezeDeep({ serial = true, ownerId = true, receipts = true })
	local LISTING_FIELDS = Value.freezeDeep({
		listingId = true,
		itemId = true,
		sellerId = true,
		sellerCharacterId = true,
		count = true,
		unitPrice = true,
		listedAtSec = true,
		expiresAtSec = true,
		sold = true,
	})
	local OPERATION_FIELDS = Value.freezeDeep({
		fingerprint = true,
		atSec = true,
		actorId = true,
		awaiting = true,
	})
	local RECEIPT_FIELDS = Value.freezeDeep({
		receiptId = true,
		itemId = true,
		ownerId = true,
		ownerCharacterId = true,
		kind = true,
		opId = true,
		coin = true,
		goods = true,
		issuedAtSec = true,
	})
	local COMMAND_FIELDS: { [string]: Fields } = Value.freezeDeep({
		list = Value.freezeDeep({
			kind = true,
			opId = true,
			actorId = true,
			actorRealmId = true,
			count = true,
			unitPrice = true,
		}),
		cancel = Value.freezeDeep({ kind = true, opId = true, actorId = true, listingId = true }),
		fill = Value.freezeDeep({
			kind = true,
			opId = true,
			actorId = true,
			actorRealmId = true,
			quantity = true,
			ceilingUnitPrice = true,
			holdCoin = true,
		}),
		ack = Value.freezeDeep({ kind = true, opId = true, actorId = true, receiptIds = true }),
		bind = Value.freezeDeep({ kind = true, opId = true, actorId = true, characterId = true, receiptIds = true }),
		sweep = Value.freezeDeep({ kind = true, opId = true }),
		void = Value.freezeDeep({ kind = true, opId = true }),
		spill = Value.freezeDeep({ kind = true, opId = true, limit = true }),
		clear = Value.freezeDeep({ kind = true, opId = true, serials = true }),
	})
	local OPTIONAL_FIELDS: { [string]: Fields } = Value.freezeDeep({
		list = Value.freezeDeep({ itemId = true, characterId = true }),
		cancel = Value.freezeDeep({ characterId = true }),
		fill = Value.freezeDeep({ itemId = true, characterId = true }),
		ack = Value.freezeDeep({ characterId = true, settledOpIds = true }),
	})

	local function commandFields(command: Raw, kind: string): Fields?
		local required: Fields? = COMMAND_FIELDS[kind]
		local optional: Fields? = OPTIONAL_FIELDS[kind]
		if required == nil or optional == nil then
			return required
		end
		local fields: Fields = table.clone(required)
		for name in optional do
			if command[name] ~= nil then
				fields[name] = true
			end
		end
		return fields
	end

	local function boundTo(rowCharacterId: string?, characterId: string?): boolean
		return rowCharacterId == nil or rowCharacterId == characterId
	end

	local function copyListing(value: unknown): Listing?
		local raw = Value.record(value, LISTING_FIELDS)
		if raw == nil then
			return nil
		end
		local listingId = Value.opaque(raw.listingId, config.maxId)
		local sellerId = Value.whole(raw.sellerId, 1, config.maxTime)
		local count = Value.whole(raw.count, 1, config.maxCount)
		local unitPrice = Value.whole(raw.unitPrice, 1, config.maxPrice)
		local listedAtSec = Value.whole(raw.listedAtSec, 0, config.maxTime)
		local expiresAtSec = Value.whole(raw.expiresAtSec, 0, config.maxTime)
		local sold = if raw.sold ~= nil then Value.whole(raw.sold, 1, config.maxCount) else nil
		local itemId = if raw.itemId ~= nil then Value.opaque(raw.itemId, config.maxId) else nil
		local sellerCharacterId = if raw.sellerCharacterId ~= nil
			then Value.opaque(raw.sellerCharacterId, config.maxId)
			else nil
		if
			listingId == nil
			or sellerId == nil
			or count == nil
			or unitPrice == nil
			or listedAtSec == nil
			or expiresAtSec == nil
			or (raw.itemId ~= nil and itemId == nil)
			or (raw.sold ~= nil and sold == nil)
			or (raw.sellerCharacterId ~= nil and sellerCharacterId == nil)
			or expiresAtSec < listedAtSec
		then
			return nil
		end
		return {
			listingId = listingId,
			sellerId = sellerId,
			sellerCharacterId = sellerCharacterId,
			count = count,
			unitPrice = unitPrice,
			listedAtSec = listedAtSec,
			expiresAtSec = expiresAtSec,
			itemId = itemId,
			sold = sold,
		}
	end

	local function copyReceipt(value: unknown): Receipt?
		local raw = Value.record(value, RECEIPT_FIELDS)
		if raw == nil then
			return nil
		end
		local receiptId = Value.opaque(raw.receiptId, config.maxId * 2)
		local ownerId = Value.whole(raw.ownerId, 1, config.maxTime)
		local kind = raw.kind
		local opId = Value.opaque(raw.opId, config.maxId)
		local coin = Value.whole(raw.coin, 0, config.maxCoin)
		local goods = Value.whole(raw.goods, 0, config.maxCount * config.maxListings)
		local issuedAtSec = Value.whole(raw.issuedAtSec, 0, config.maxTime)
		local itemId = if raw.itemId ~= nil then Value.opaque(raw.itemId, config.maxId) else nil
		local ownerCharacterId = if raw.ownerCharacterId ~= nil
			then Value.opaque(raw.ownerCharacterId, config.maxId)
			else nil
		if
			receiptId == nil
			or ownerId == nil
			or (kind ~= "proceeds" and kind ~= "purchase" and kind ~= "return")
			or opId == nil
			or coin == nil
			or goods == nil
			or issuedAtSec == nil
			or (raw.itemId ~= nil and itemId == nil)
			or (raw.ownerCharacterId ~= nil and ownerCharacterId == nil)
		then
			return nil
		end
		return {
			receiptId = receiptId,
			ownerId = ownerId,
			ownerCharacterId = ownerCharacterId,
			kind = kind,
			opId = opId,
			coin = coin,
			goods = goods,
			issuedAtSec = issuedAtSec,
			itemId = itemId,
		}
	end

	local function copyParcel(value: unknown, lastSerial: number, seenReceipts: { [string]: boolean }): Parcel?
		local raw = Value.record(value, PARCEL_FIELDS, true)
		if raw == nil then
			return nil
		end
		local serial = Value.whole(raw.serial, 1, lastSerial)
		local ownerId = Value.whole(raw.ownerId, 1, config.maxTime)
		local rows = dense(raw.receipts, PARCEL_ROWS)
		if serial == nil or ownerId == nil or rows == nil or #rows == 0 then
			return nil
		end
		local receipts: { Receipt } = {}
		for _, entry in rows do
			local receipt = copyReceipt(entry)
			if receipt == nil or receipt.ownerId ~= ownerId or seenReceipts[receipt.receiptId] then
				return nil
			end
			seenReceipts[receipt.receiptId] = true
			table.insert(receipts, receipt)
		end
		return { serial = serial, ownerId = ownerId, receipts = receipts }
	end

	local function copyState(value: unknown): State?
		local raw = Value.record(value, STATE_FIELDS)
		if raw == nil then
			return nil
		end
		local realmId = raw.realmId
		local materialId = Value.opaque(raw.materialId, config.maxId)
		local feeBps = Value.whole(raw.feeBps, config.minFeeBps, config.maxFeeBps)
		local lastClockSec = Value.whole(raw.lastClockSec, 0, config.maxTime)
		local burnedCoin = Value.whole(raw.burnedCoin, 0, config.maxCoin)
		local listingRows = dense(raw.listings, config.maxListings)
		local receiptRows = dense(raw.receipts, config.maxReceipts + config.maxListings)
		local orderRows = dense(raw.operationOrder, config.maxOperations + (config.fenceReserve or 0))
		local operationRows = Value.raw(raw.operations)
		local spillSerial = if raw.spillSerial ~= nil then Value.whole(raw.spillSerial, 1, config.maxTime) else nil
		local parcelRows = if raw.outbox ~= nil then dense(raw.outbox, config.maxParcels or 0) else nil
		if
			raw.schemaVersion ~= SCHEMA_VERSION
			or type(realmId) ~= "string"
			or config.realms[realmId] ~= true
			or materialId == nil
			or feeBps == nil
			or lastClockSec == nil
			or burnedCoin == nil
			or listingRows == nil
			or receiptRows == nil
			or orderRows == nil
			or operationRows == nil
			or (raw.spillSerial ~= nil and spillSerial == nil)
			or (raw.outbox ~= nil and (parcelRows == nil or spillSerial == nil))
		then
			return nil
		end
		local listings: { Listing } = {}
		local seenListings: { [string]: boolean } = {}
		for _, entry in listingRows do
			local listing = copyListing(entry)
			if listing == nil or seenListings[listing.listingId] then
				return nil
			end
			seenListings[listing.listingId] = true
			table.insert(listings, listing)
		end
		local receipts: { Receipt } = {}
		local seenReceipts: { [string]: boolean } = {}
		for _, entry in receiptRows do
			local receipt = copyReceipt(entry)
			if receipt == nil or seenReceipts[receipt.receiptId] then
				return nil
			end
			seenReceipts[receipt.receiptId] = true
			table.insert(receipts, receipt)
		end
		local outbox: { Parcel }? = nil
		if parcelRows ~= nil and spillSerial ~= nil then
			local parcels: { Parcel } = {}
			local seenOwners: { [number]: boolean } = {}
			for _, entry in parcelRows do
				local parcel = copyParcel(entry, spillSerial, seenReceipts)
				if parcel == nil or seenOwners[parcel.ownerId] then
					return nil
				end
				seenOwners[parcel.ownerId] = true
				table.insert(parcels, parcel)
			end
			outbox = parcels
		end
		local operations: { [string]: Operation } = {}
		local operationOrder: { string } = {}
		for _, candidate in orderRows do
			local opId = Value.opaque(candidate, config.maxId)
			if opId == nil or operations[opId] ~= nil then
				return nil
			end
			local operation = Value.record(operationRows[opId], OPERATION_FIELDS)
			if operation == nil then
				return nil
			end
			local awaiting = if type(operation.awaiting) == "boolean" then operation.awaiting else nil
			local fingerprint = Value.opaque(operation.fingerprint, 16)
			local actorId = Value.whole(operation.actorId, 0, config.maxTime)
			local atSec = Value.whole(operation.atSec, 0, config.maxTime)
			if
				fingerprint == nil
				or actorId == nil
				or atSec == nil
				or (operation.awaiting ~= nil and awaiting == nil)
			then
				return nil
			end
			operations[opId] = { fingerprint = fingerprint, actorId = actorId, atSec = atSec, awaiting = awaiting }
			table.insert(operationOrder, opId)
		end
		for opId in operationRows do
			if type(opId) ~= "string" or operations[opId] == nil then
				return nil
			end
		end
		return {
			schemaVersion = SCHEMA_VERSION,
			realmId = realmId,
			materialId = materialId,
			feeBps = feeBps,
			lastClockSec = lastClockSec,
			listings = listings,
			receipts = receipts,
			operations = operations,
			operationOrder = operationOrder,
			burnedCoin = burnedCoin,
			outbox = outbox,
			spillSerial = spillSerial,
		}
	end

	local function result(value: Result): Result
		return freezeDeep(value)
	end

	local function refused(reason: string): Result
		return result({ ok = false, state = nil, replayed = false, reason = reason, receipts = nil })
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

	local VOID_MARK = "voidvoidvoidvoid"

	local function fingerprint(command: Raw): string
		local keys: { string } = {}
		for key in command do
			assert(type(key) == "string")
			keys[#keys + 1] = key
		end
		table.sort(keys)
		local parts: { string } = {}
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
			parts[#parts + 1] = key .. "=" .. tostring(value)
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

	local function feeFor(gross: number, feeBps: number): number
		return math.ceil(gross * feeBps / 10000)
	end

	local function feeForTake(listing: Listing, take: number, feeBps: number): number
		local sold = listing.sold or 0
		return feeFor((sold + take) * listing.unitPrice, feeBps) - feeFor(sold * listing.unitPrice, feeBps)
	end

	local function categoryBook(materialId: string): boolean
		return string.sub(materialId, 1, #config.categoryPrefix) == config.categoryPrefix
	end

	local function expire(state: State, nowSec: number)
		local open: { Listing } = {}
		for _, listing in state.listings do
			if listing.expiresAtSec <= nowSec then
				state.receipts[#state.receipts + 1] = {
					receiptId = "return:" .. listing.listingId,
					itemId = listing.itemId,
					ownerId = listing.sellerId,
					ownerCharacterId = listing.sellerCharacterId,
					kind = "return",
					opId = listing.listingId,
					coin = 0,
					goods = listing.count,
					issuedAtSec = nowSec,
				}
			else
				open[#open + 1] = listing
			end
		end
		state.listings = open
	end

	local function actorOperations(state: State, actorId: number, nowSec: number): number
		local count = 0
		for _, operation in state.operations do
			if operation.actorId == actorId and nowSec - operation.atSec < config.actorWindowSec then
				count += 1
			end
		end
		return count
	end

	local function forget(state: State, limit: number, stale: (Operation) -> boolean)
		local kept: { string } = {}
		local dropped = 0
		for _, opId in state.operationOrder do
			if dropped < limit and stale(state.operations[opId]) then
				state.operations[opId] = nil
				dropped += 1
			else
				kept[#kept + 1] = opId
			end
		end
		state.operationOrder = kept
	end

	local function remember(
		state: State,
		opId: string,
		mark: string,
		nowSec: number,
		actorId: number,
		fenced: boolean
	): string?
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
		if actorId ~= 0 and actorOperations(state, actorId, nowSec) >= config.maxOperationsPerActor then
			return "actor_saturated"
		end
		local room = config.maxOperations + (if fenced then 0 else config.fenceReserve or 0)
		if settledFor ~= nil and #state.operationOrder >= room then
			local keptFor: number = settledFor
			forget(state, #state.operationOrder + 1 - room, function(operation: Operation): boolean
				return operation.awaiting == false and nowSec - operation.atSec >= keptFor
			end)
		end
		if #state.operationOrder >= room then
			return "book_saturated"
		end
		state.operations[opId] = {
			fingerprint = mark,
			atSec = nowSec,
			actorId = actorId,
			awaiting = if settledFor ~= nil then fenced else nil,
		}
		state.operationOrder[#state.operationOrder + 1] = opId
		return nil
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

	local Book = {}

	function Book.emptyState(realmId: unknown, materialId: unknown, feeBps: unknown): State?
		local fee =
			Value.whole(if feeBps == nil then config.defaultFeeBps else feeBps, config.minFeeBps, config.maxFeeBps)
		local material = Value.opaque(materialId, config.maxId)
		if type(realmId) ~= "string" or config.realms[realmId] ~= true or material == nil or fee == nil then
			return nil
		end
		local empty: State = {
			schemaVersion = SCHEMA_VERSION,
			realmId = realmId,
			materialId = material,
			feeBps = fee,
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
		local state = copyState(value)
		return if state == nil then nil else freezeDeep(state)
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
		local command = Value.raw(commandValue)
		if command == nil or type(command.kind) ~= "string" then
			return refused("command_invalid")
		end
		local fields = commandFields(command, command.kind)
		local opId = Value.opaque(command.opId, config.maxId)
		local characterId = if command.characterId ~= nil then Value.opaque(command.characterId, config.maxId) else nil
		if
			fields == nil
			or not exact(commandValue, fields)
			or opId == nil
			or (command.characterId ~= nil and characterId == nil)
		then
			return refused("command_invalid")
		end
		local nowSec = Value.whole(nowSecValue, 0, config.maxTime)
		if nowSec == nil then
			return refused("clock_invalid")
		end
		local mark = fingerprint(command)
		local prior = state.operations[opId]
		if command.kind == "void" then
			if prior ~= nil then
				return result({
					ok = true,
					state = state,
					replayed = true,
					reason = nil,
					receipts = {},
					fence = if prior.fingerprint == VOID_MARK then "voided" else "known",
				})
			end
		elseif prior ~= nil then
			if prior.fingerprint == mark then
				return result({ ok = true, state = state, replayed = true, reason = nil, receipts = {} })
			end
			return refused(if prior.fingerprint == VOID_MARK then "operation_void" else "operation_conflict")
		end
		if nowSec < state.lastClockSec then
			return refused("clock_regressed")
		end
		expire(state, nowSec)
		local issued: { Receipt } = {}
		local function issue(receipt: Receipt)
			state.receipts[#state.receipts + 1] = receipt
			issued[#issued + 1] = receipt
		end

		if command.kind == "list" then
			local actorId = Value.whole(command.actorId, 1, config.maxTime)
			local count = Value.whole(command.count, 1, config.maxCount)
			local unitPrice = Value.whole(command.unitPrice, 1, config.maxPrice)
			if actorId == nil or count == nil or unitPrice == nil then
				return refused("command_invalid")
			end
			if command.actorRealmId ~= state.realmId then
				return refused("realm_foreign")
			end
			if
				categoryBook(state.materialId) ~= (command.itemId ~= nil)
				or (command.itemId ~= nil and not opaque(command.itemId, config.maxId))
			then
				return refused("command_invalid")
			end
			if #state.listings >= config.maxListings then
				return refused("book_full")
			end
			if ownerReceipts(state, actorId) >= config.maxReceiptsPerOwner then
				return refused("receipts_unclaimed")
			end
			local held = 0
			for _, listing in state.listings do
				if listing.sellerId == actorId then
					held += 1
				end
			end
			if held >= config.maxListingsPerSeller then
				return refused("seller_listing_cap")
			end
			state.listings[#state.listings + 1] = {
				listingId = opId,
				itemId = if type(command.itemId) == "string" then command.itemId else nil,
				sellerId = actorId,
				sellerCharacterId = characterId,
				count = count,
				unitPrice = unitPrice,
				listedAtSec = nowSec,
				expiresAtSec = nowSec + config.listingTtlSec,
			}
		elseif command.kind == "cancel" then
			local index: number? = nil
			for position, listing in state.listings do
				if listing.listingId == command.listingId then
					index = position
				end
			end
			if index == nil then
				return refused("listing_closed")
			end
			local listing = state.listings[index]
			if listing.sellerId ~= command.actorId or not boundTo(listing.sellerCharacterId, characterId) then
				return refused("listing_not_owned")
			end
			table.remove(state.listings, index)
			issue({
				receiptId = "return:" .. listing.listingId,
				itemId = listing.itemId,
				ownerId = listing.sellerId,
				ownerCharacterId = listing.sellerCharacterId or characterId,
				kind = "return",
				opId = opId,
				coin = 0,
				goods = listing.count,
				issuedAtSec = nowSec,
			})
		elseif command.kind == "fill" then
			local actorId = Value.whole(command.actorId, 1, config.maxTime)
			local quantity = Value.whole(command.quantity, 1, config.maxCount)
			local ceilingUnitPrice = Value.whole(command.ceilingUnitPrice, 1, config.maxPrice)
			local holdCoin = Value.whole(command.holdCoin, 1, config.maxCoin)
			if actorId == nil or quantity == nil or ceilingUnitPrice == nil or holdCoin == nil then
				return refused("command_invalid")
			end
			if command.actorRealmId ~= state.realmId then
				return refused("realm_foreign")
			end
			if
				categoryBook(state.materialId) ~= (command.itemId ~= nil)
				or (command.itemId ~= nil and not opaque(command.itemId, config.maxId))
			then
				return refused("command_invalid")
			end
			if ownerReceipts(state, actorId) >= config.maxReceiptsPerOwner then
				return refused("receipts_unclaimed")
			end
			local eligible: { Listing } = {}
			for _, listing in state.listings do
				if
					listing.sellerId ~= actorId
					and listing.itemId == command.itemId
					and listing.unitPrice <= ceilingUnitPrice
					and ownerReceipts(state, listing.sellerId) < config.maxReceiptsPerOwner
				then
					eligible[#eligible + 1] = listing
				end
			end
			table.sort(eligible, listingBefore)
			local remaining = quantity
			local takes: { { listing: Listing, count: number } } = {}
			local spent = 0
			for _, listing in eligible do
				if remaining == 0 then
					break
				end
				local take = math.min(remaining, listing.count)
				takes[#takes + 1] = { listing = listing, count = take }
				spent += take * listing.unitPrice
				remaining -= take
			end
			local filled = quantity - remaining
			if filled == 0 then
				return refused("no_supply")
			end
			if spent > holdCoin then
				return refused("hold_insufficient")
			end
			for index, take in takes do
				local gross = take.count * take.listing.unitPrice
				local fee = feeForTake(take.listing, take.count, state.feeBps)
				state.burnedCoin += fee
				take.listing.count -= take.count
				take.listing.sold = (take.listing.sold or 0) + take.count
				issue({
					receiptId = ("%s:proceeds:%d"):format(opId, index),
					ownerId = take.listing.sellerId,
					ownerCharacterId = take.listing.sellerCharacterId,
					kind = "proceeds",
					opId = opId,
					coin = gross - fee,
					goods = 0,
					issuedAtSec = nowSec,
				})
			end
			local open: { Listing } = {}
			for _, listing in state.listings do
				if listing.count > 0 then
					open[#open + 1] = listing
				end
			end
			state.listings = open
			issue({
				receiptId = opId .. ":purchase",
				itemId = if type(command.itemId) == "string" then command.itemId else nil,
				ownerId = actorId,
				ownerCharacterId = characterId,
				kind = "purchase",
				opId = opId,
				coin = spent,
				goods = filled,
				issuedAtSec = nowSec,
			})
		elseif command.kind == "ack" then
			if
				not whole(command.actorId, 1, config.maxTime)
				or dense(command.receiptIds, config.maxReceipts) == nil
			then
				return refused("command_invalid")
			end
			local acknowledged: { [string]: boolean } = {}
			for _, candidate in assert(dense(command.receiptIds, config.maxReceipts)) do
				local receiptId = Value.opaque(candidate, config.maxId * 2)
				if receiptId == nil then
					return refused("command_invalid")
				end
				acknowledged[receiptId] = true
			end
			local kept: { Receipt } = {}
			for _, receipt in state.receipts do
				if
					acknowledged[receipt.receiptId]
					and receipt.ownerId == command.actorId
					and boundTo(receipt.ownerCharacterId, characterId)
				then
					issued[#issued + 1] = receipt
				else
					kept[#kept + 1] = receipt
				end
			end
			state.receipts = kept
			if command.settledOpIds ~= nil then
				local settledRows = dense(command.settledOpIds, config.maxOperations)
				if settledRows == nil then
					return refused("command_invalid")
				end
				for _, candidate in settledRows do
					local settledOpId = Value.opaque(candidate, config.maxId)
					if settledOpId == nil then
						return refused("command_invalid")
					end
					local operation = state.operations[settledOpId]
					if
						operation ~= nil
						and operation.actorId == command.actorId
						and config.settledRetentionSec ~= nil
					then
						operation.awaiting = false
					end
				end
			end
		elseif command.kind == "bind" then
			local candidates = dense(command.receiptIds, config.maxReceipts)
			local bindCharacterId = characterId
			if
				not whole(command.actorId, 1, config.maxTime)
				or type(bindCharacterId) ~= "string"
				or candidates == nil
			then
				return refused("command_invalid")
			end
			local wanted: { [string]: boolean } = {}
			for _, candidate in candidates do
				local receiptId = Value.opaque(candidate, config.maxId * 2)
				if receiptId == nil then
					return refused("command_invalid")
				end
				wanted[receiptId] = true
			end
			for _, receipt in state.receipts do
				if
					wanted[receipt.receiptId]
					and receipt.ownerId == command.actorId
					and boundTo(receipt.ownerCharacterId, bindCharacterId)
				then
					receipt.ownerCharacterId = bindCharacterId
					issued[#issued + 1] = receipt
				end
			end
		elseif command.kind == "spill" then
			local limit = Value.whole(command.limit, 1, config.maxParcels or 0)
			if limit == nil then
				return refused("command_invalid")
			end
			pack(state, limit)
		elseif command.kind == "clear" then
			local serialRows = dense(command.serials, config.maxParcels or 0)
			if serialRows == nil then
				return refused("command_invalid")
			end
			local delivered: { [number]: boolean } = {}
			for _, candidate in serialRows do
				local serial = Value.whole(candidate, 1, config.maxTime)
				if serial == nil then
					return refused("command_invalid")
				end
				delivered[serial] = true
			end
			local waiting: { Parcel } = {}
			for _, parcel in state.outbox or {} do
				if not delivered[parcel.serial] then
					table.insert(waiting, parcel)
				end
			end
			state.outbox = if #waiting > 0 then waiting else nil
		end
		local retained = command.kind == "list"
			or command.kind == "cancel"
			or command.kind == "fill"
			or command.kind == "void"
		if retained and command.kind ~= "void" and #state.receipts > config.maxReceipts then
			return refused("book_saturated")
		end
		if retained then
			local actorId = if command.kind == "void"
				then 0
				else assert(Value.whole(command.actorId, 1, config.maxTime))
			local saturated = remember(
				state,
				opId,
				if command.kind == "void" then VOID_MARK else mark,
				nowSec,
				actorId,
				command.kind == "list" or command.kind == "fill"
			)
			if saturated ~= nil then
				return refused(saturated)
			end
		end
		state.lastClockSec = nowSec
		return result({
			ok = true,
			state = state,
			replayed = false,
			reason = nil,
			receipts = issued,
			fence = if command.kind == "void" then "voided" else nil,
		})
	end

	function Book.search(value: unknown, query: unknown, nowSecValue: unknown): { Listing }?
		local state = copyState(value)
		local raw = Value.raw(query)
		local now = Value.whole(nowSecValue, 0, config.maxTime)
		if state == nil or raw == nil or now == nil then
			return nil
		end
		local limit = Value.whole(if raw.limit == nil then config.maxSearch else raw.limit, 1, config.maxSearch)
		if limit == nil then
			return nil
		end
		local ceiling = if type(raw.ceilingUnitPrice) == "number" then raw.ceilingUnitPrice else nil
		if raw.ceilingUnitPrice ~= nil and ceiling == nil then
			return nil
		end
		local sellerCharacterId = if raw.sellerCharacterId ~= nil
			then Value.opaque(raw.sellerCharacterId, config.maxId)
			else nil
		if raw.sellerCharacterId ~= nil and sellerCharacterId == nil then
			return nil
		end
		local rows: { Listing } = {}
		for _, listing in state.listings do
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
		for index = 1, math.min(limit, #rows) do
			page[index] = rows[index]
		end
		return freezeDeep(page)
	end

	function Book.receiptsFor(value: unknown, ownerId: unknown, characterValue: unknown?): { Receipt }?
		local state = copyState(value)
		local characterId = if characterValue ~= nil then Value.opaque(characterValue, config.maxId) else nil
		if state == nil or (characterValue ~= nil and characterId == nil) then
			return nil
		end
		local rows: { Receipt } = {}
		for _, receipt in state.receipts do
			if
				receipt.ownerId == ownerId and (characterId == nil or boundTo(receipt.ownerCharacterId, characterId))
			then
				rows[#rows + 1] = receipt
			end
		end
		return freezeDeep(rows)
	end

	function Book.projectReceipt(value: unknown): Receipt?
		local receipt = copyReceipt(value)
		return if receipt == nil then nil else freezeDeep(receipt)
	end

	Book.feeFor = feeFor
	return table.freeze(Book)
end

return table.freeze(Market)
