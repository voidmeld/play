--!strict
--!native

local Book = require("./book")
local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Trust = require("../internal/trust")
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

type Change = { replayed: boolean, receipts: { Book.Receipt }, storable: boolean }

local SCHEMA_VERSION = 1
local STATE_FIELDS = Fields.set("schemaVersion", "realmId", "ownerId", "rows", "applied")
local ROW_FIELDS = Fields.set("bookId", "receipt")
local DELIVER_FIELDS = Fields.set("kind", "bookId", "serial", "receipts")
local CLAIM_FIELDS = Fields.set("kind", "characterId", "receiptIds")

local freezeDeep, need, check, demand = Value.freezeDeep, Read.need, Read.check, Read.demand

local Lockers = {}

function Lockers.locker(config: Config)
	local function identity(value: unknown): string?
		return Value.opaque(value, config.maxId)
	end

	local function serialOf(value: unknown): number?
		return Value.whole(value, 1, config.maxTime)
	end

	local project, admit = Trust(function(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local realmId, ownerId = need(Read.known(config.realms, raw.realmId)), need(serialOf(raw.ownerId))
			local rows = need(Value.dense(raw.rows, config.maxRows))
			local applied = need(Read.mapOf(Value.raw(raw.applied), config.maxBooks, identity, serialOf))
			return {
				schemaVersion = SCHEMA_VERSION,
				realmId = realmId,
				ownerId = ownerId,
				rows = need(Read.uniqueArrayOf(rows, config.maxRows, function(entry: unknown): Row
					local row = need(Value.record(entry, ROW_FIELDS, true))
					local bookId, receipt = identity(row.bookId), need(config.projectReceipt(row.receipt))
					check(receipt.ownerId == ownerId and applied[need(bookId)] ~= nil)
					return { bookId = need(bookId), receipt = receipt }
				end, function(row: Row): unknown
					return row.receipt.receiptId
				end)),
				applied = applied,
			}
		end)
	end)

	local function deliver(state: State, command: Value.Raw, needed: Codec.RequireField): Change
		local bookId = needed(identity(command.bookId), "command_invalid")
		local serial = needed(serialOf(command.serial), "command_invalid")
		local parcel = needed(Value.dense(command.receipts, config.maxRows), "command_invalid")
		demand(needed, #parcel > 0, "command_invalid")
		local receipts: { Book.Receipt } = {}
		for index, entry in parcel do
			local receipt = needed(config.projectReceipt(entry), "command_invalid")
			demand(needed, receipt.ownerId == state.ownerId, "receipt_not_owned")
			receipts[index] = receipt
		end
		if serial <= (state.applied[bookId] or 0) then
			return { replayed = true, receipts = {}, storable = false }
		end
		demand(
			needed,
			#state.rows + #receipts <= config.maxRows
				and (state.applied[bookId] ~= nil or Read.count(state.applied) < config.maxBooks),
			"locker_full"
		)
		local held: { [string]: boolean } = {}
		for _, row in state.rows do
			held[row.receipt.receiptId] = true
		end
		state.rows, state.applied = table.clone(state.rows), table.clone(state.applied)
		for _, receipt in receipts do
			demand(needed, not held[receipt.receiptId], "receipt_conflict")
			held[receipt.receiptId] = true
			table.insert(state.rows, { bookId = bookId, receipt = receipt })
		end
		state.applied[bookId] = serial
		return { replayed = false, receipts = receipts, storable = true }
	end

	local function claim(state: State, command: Value.Raw, needed: Codec.RequireField): Change
		local binding = command.kind == "bind"
		demand(needed, binding or command.kind == "ack", "command_invalid")
		local characterId = identity(command.characterId)
		demand(needed, characterId ~= nil or (command.characterId == nil and not binding), "command_invalid")
		local wanted: { [string]: boolean } = {}
		local ids = Read.arrayOf(command.receiptIds, config.maxRows, function(id: unknown): string?
			return Value.opaque(id, config.maxId * 2)
		end)
		for _, id in needed(ids, "command_invalid") do
			wanted[id] = true
		end
		local claimed: { Book.Receipt }, rows: { Row }, storable = {}, {}, true
		for _, row in state.rows do
			local receipt = row.receipt
			local owner = receipt.ownerCharacterId
			if not wanted[receipt.receiptId] or (owner ~= nil and owner ~= characterId) then
				table.insert(rows, row)
				continue
			end
			if binding then
				receipt = table.clone(receipt)
				receipt.ownerCharacterId = characterId
				storable = storable and config.projectReceipt(receipt) ~= nil
				table.insert(rows, { bookId = row.bookId, receipt = receipt })
			end
			table.insert(claimed, receipt)
		end
		state.rows = if #claimed > 0 then rows else state.rows
		return { replayed = #claimed == 0, receipts = claimed, storable = storable }
	end

	local Locker = {}

	function Locker.emptyState(realmId: unknown, ownerId: unknown): State?
		return project({ schemaVersion = SCHEMA_VERSION, realmId = realmId, ownerId = ownerId, rows = {}, applied = {} })
	end

	function Locker.projectState(value: unknown): State?
		return project(value)
	end

	function Locker.apply(previous: unknown, commandValue: unknown): Result
		local state: State? = nil
		local change, reason = Read.attempt(function(needed): Change
			local opened = table.clone(needed(project(previous), "state_invalid"))
			state = opened
			local deliverable = Value.record(commandValue, DELIVER_FIELDS, true)
			if deliverable ~= nil and deliverable.kind == "deliver" then
				return deliver(opened, deliverable, needed)
			end
			return claim(opened, needed(Value.record(commandValue, CLAIM_FIELDS), "command_invalid"), needed)
		end)
		if state ~= nil and change ~= nil and change.storable then
			admit(state)
		end
		local result: Result = if change == nil
			then { ok = false, state = nil, replayed = false, reason = reason, receipts = nil }
			else { ok = true, state = state, replayed = change.replayed, reason = nil, receipts = change.receipts }
		return freezeDeep(result)
	end

	return table.freeze(Locker)
end

return table.freeze(Lockers)
