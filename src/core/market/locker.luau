--!strict
--!native

local Book = require("./book")
local Value = require("../../kernel/value")

export type Row = { bookId: string, receipt: Book.Receipt }

export type State = {
	schemaVersion: number,
	realmId: string,
	ownerId: number,
	rows: { Row },
	applied: { [string]: number },
}

export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Book.Receipt }?,
	fence: string?,
}

export type Command =
	{ kind: "deliver", bookId: string, serial: number, receipts: { Book.Receipt } }
	| { kind: "ack", characterId: string?, receiptIds: { string } }
	| { kind: "bind", characterId: string, receiptIds: { string } }

export type Config = {
	projectReceipt: (unknown) -> Book.Receipt?,
	maxRows: number,
	maxBooks: number,
	maxId: number,
	maxTime: number,
	realms: { [string]: boolean },
}

local Lockers = {}

function Lockers.locker(config: Config)
	local SCHEMA_VERSION = 1
	local freezeDeep = Value.freezeDeep
	local dense = Value.dense
	local STATE_FIELDS = Value.freezeDeep({
		schemaVersion = true,
		realmId = true,
		ownerId = true,
		rows = true,
		applied = true,
	})
	local ROW_FIELDS = Value.freezeDeep({ bookId = true, receipt = true })
	local DELIVER_FIELDS = Value.freezeDeep({ kind = true, bookId = true, serial = true, receipts = true })
	local CLAIM_FIELDS = Value.freezeDeep({ kind = true, characterId = true, receiptIds = true })

	local function copyState(value: unknown): State?
		local raw = Value.record(value, STATE_FIELDS, true)
		if raw == nil then
			return nil
		end
		local realmId = raw.realmId
		local ownerId = Value.whole(raw.ownerId, 1, config.maxTime)
		local rawRows = dense(raw.rows, config.maxRows)
		local rawApplied = Value.raw(raw.applied)
		if
			raw.schemaVersion ~= SCHEMA_VERSION
			or type(realmId) ~= "string"
			or config.realms[realmId] ~= true
			or ownerId == nil
			or rawRows == nil
			or rawApplied == nil
		then
			return nil
		end
		local applied: { [string]: number } = {}
		local books = 0
		for key, entry in rawApplied do
			local bookId, serial = Value.opaque(key, config.maxId), Value.whole(entry, 1, config.maxTime)
			if bookId == nil or serial == nil then
				return nil
			end
			applied[bookId] = serial
			books += 1
		end
		if books > config.maxBooks then
			return nil
		end
		local rows: { Row } = {}
		local seen: { [string]: boolean } = {}
		for _, entry in rawRows do
			local row = Value.record(entry, ROW_FIELDS, true)
			if row == nil then
				return nil
			end
			local bookId = Value.opaque(row.bookId, config.maxId)
			local receipt = config.projectReceipt(row.receipt)
			if
				bookId == nil
				or applied[bookId] == nil
				or receipt == nil
				or receipt.ownerId ~= ownerId
				or seen[receipt.receiptId]
			then
				return nil
			end
			seen[receipt.receiptId] = true
			table.insert(rows, { bookId = bookId, receipt = receipt })
		end
		return { schemaVersion = SCHEMA_VERSION, realmId = realmId, ownerId = ownerId, rows = rows, applied = applied }
	end

	local function refused(reason: string): Result
		local result: Result = { ok = false, state = nil, replayed = false, reason = reason, receipts = nil }
		return freezeDeep(result)
	end

	local function accepted(state: State, replayed: boolean, receipts: { Book.Receipt }): Result
		local result: Result = { ok = true, state = state, replayed = replayed, reason = nil, receipts = receipts }
		return freezeDeep(result)
	end

	local function deliver(state: State, command: Value.Raw): Result
		local bookId = Value.opaque(command.bookId, config.maxId)
		local serial = Value.whole(command.serial, 1, config.maxTime)
		local parcel = dense(command.receipts, config.maxRows)
		if bookId == nil or serial == nil or parcel == nil or #parcel == 0 then
			return refused("command_invalid")
		end
		local receipts: { Book.Receipt } = {}
		for _, entry in parcel do
			local receipt = config.projectReceipt(entry)
			if receipt == nil then
				return refused("command_invalid")
			end
			if receipt.ownerId ~= state.ownerId then
				return refused("receipt_not_owned")
			end
			table.insert(receipts, receipt)
		end
		if serial <= (state.applied[bookId] or 0) then
			return accepted(state, true, {})
		end
		local books = 0
		for _ in state.applied do
			books += 1
		end
		if #state.rows + #receipts > config.maxRows or (state.applied[bookId] == nil and books >= config.maxBooks) then
			return refused("locker_full")
		end
		local held: { [string]: boolean } = {}
		for _, row in state.rows do
			held[row.receipt.receiptId] = true
		end
		for _, receipt in receipts do
			if held[receipt.receiptId] then
				return refused("receipt_conflict")
			end
			held[receipt.receiptId] = true
			table.insert(state.rows, { bookId = bookId, receipt = receipt })
		end
		state.applied[bookId] = serial
		return accepted(state, false, receipts)
	end

	local function idSet(value: unknown): { [string]: boolean }?
		local ids = dense(value, config.maxRows)
		if ids == nil then
			return nil
		end
		local set: { [string]: boolean } = {}
		for _, candidate in ids do
			local receiptId = Value.opaque(candidate, config.maxId * 2)
			if receiptId == nil then
				return nil
			end
			set[receiptId] = true
		end
		return set
	end

	local function acknowledge(state: State, command: Value.Raw): Result
		local acknowledged = idSet(command.receiptIds)
		local characterId = if command.characterId ~= nil then Value.opaque(command.characterId, config.maxId) else nil
		if acknowledged == nil or (command.characterId ~= nil and characterId == nil) then
			return refused("command_invalid")
		end
		local kept: { Row } = {}
		local removed: { Book.Receipt } = {}
		for _, row in state.rows do
			local owner = row.receipt.ownerCharacterId
			if acknowledged[row.receipt.receiptId] and (owner == nil or owner == characterId) then
				table.insert(removed, row.receipt)
			else
				table.insert(kept, row)
			end
		end
		state.rows = kept
		return accepted(state, #removed == 0, removed)
	end

	local function bind(state: State, command: Value.Raw): Result
		local wanted = idSet(command.receiptIds)
		local characterId = Value.opaque(command.characterId, config.maxId)
		if wanted == nil or characterId == nil then
			return refused("command_invalid")
		end
		local bound: { Book.Receipt } = {}
		local rows: { Row } = {}
		for _, row in state.rows do
			local owner = row.receipt.ownerCharacterId
			if wanted[row.receipt.receiptId] and (owner == nil or owner == characterId) then
				local receipt: Book.Receipt = table.clone(row.receipt)
				receipt.ownerCharacterId = characterId
				table.insert(bound, receipt)
				table.insert(rows, { bookId = row.bookId, receipt = receipt })
			else
				table.insert(rows, row)
			end
		end
		state.rows = rows
		return accepted(state, #bound == 0, bound)
	end

	local Locker = {}

	function Locker.emptyState(realmId: unknown, ownerId: unknown): State?
		local owner = Value.whole(ownerId, 1, config.maxTime)
		if type(realmId) ~= "string" or config.realms[realmId] ~= true or owner == nil then
			return nil
		end
		return freezeDeep({
			schemaVersion = SCHEMA_VERSION,
			realmId = realmId,
			ownerId = owner,
			rows = {},
			applied = {},
		})
	end

	function Locker.projectState(value: unknown): State?
		local state = copyState(value)
		return if state == nil then nil else freezeDeep(state)
	end

	function Locker.apply(previous: unknown, commandValue: unknown): Result
		local state = copyState(previous)
		if state == nil then
			return refused("state_invalid")
		end
		local deliverable = Value.record(commandValue, DELIVER_FIELDS, true)
		if deliverable ~= nil and deliverable.kind == "deliver" then
			return deliver(state, deliverable)
		end
		local claim = Value.record(commandValue, CLAIM_FIELDS)
		if claim ~= nil and claim.kind == "ack" then
			return acknowledge(state, claim)
		end
		if claim ~= nil and claim.kind == "bind" then
			return bind(state, claim)
		end
		return refused("command_invalid")
	end

	return table.freeze(Locker)
end

return table.freeze(Lockers)
