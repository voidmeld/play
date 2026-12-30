--!strict
--!native

local BookState = require("./book-state")
local Read = require("../../internal/read")
local Value = require("../../../kernel/value")

type Parcel = BookState.Parcel
type Receipt = BookState.Receipt
type Turn = BookState.Turn

local Claims = {}

local function setOf<T>(turn: Turn, name: string, maximum: number, decode: Read.Decode<T>): { [T]: boolean }
	local wanted: { [T]: boolean } = {}
	for _, id in turn.need(Read.arrayOf(turn.raw[name], maximum, decode), "command_invalid") do
		wanted[id] = true
	end
	return wanted
end

local function claim(turn: Turn, bind: string?)
	local config, state, raw = turn.config, turn.state, turn.raw
	turn.need(Value.whole(raw.actorId, 1, config.maxTime), "command_invalid")
	local wanted = setOf(turn, "receiptIds", config.maxReceipts, function(id: unknown): string?
		return Value.opaque(id, config.maxId * 2)
	end)
	local kept: { Receipt } = {}
	for _, receipt in state.receipts do
		local owner = receipt.ownerCharacterId
		if
			not wanted[receipt.receiptId]
			or receipt.ownerId ~= raw.actorId
			or (owner ~= nil and owner ~= turn.characterId)
		then
			table.insert(kept, receipt)
			continue
		end
		if bind ~= nil then
			receipt = table.clone(receipt)
			receipt.ownerCharacterId = bind
			Value.freezeDeep(receipt)
			table.insert(kept, receipt)
		end
		table.insert(turn.issued, receipt)
	end
	state.receipts = if #turn.issued > 0 then kept else state.receipts
end

function Claims.bind(turn: Turn)
	claim(turn, turn.characterId)
end

function Claims.ack(turn: Turn)
	local config, state, raw = turn.config, turn.state, turn.raw
	claim(turn)
	if raw.settledOpIds == nil then
		return
	end
	local settled = setOf(turn, "settledOpIds", config.maxOperations, function(id: unknown): string?
		return Value.opaque(id, config.maxId)
	end)
	for id in if config.settledRetentionSec ~= nil then settled else {} do
		local operation = state.operations[id]
		if operation ~= nil and operation.actorId == raw.actorId and operation.awaiting ~= false then
			if table.isfrozen(state.operations) then
				state.operations = table.clone(state.operations)
			end
			local done = table.clone(operation)
			done.awaiting = false
			state.operations[id] = Value.freezeDeep(done)
		end
	end
end

function Claims.spill(turn: Turn)
	local state, maximum = turn.state, turn.config.maxParcels or 0
	local limit = turn.need(Value.whole(turn.raw.limit, 1, maximum), "command_invalid")
	local parcels = table.clone(state.outbox or {})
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
	local chosen: { [number]: { Receipt } } = {}
	for index = 1, math.min(limit, #owners, maximum - #parcels) do
		local rows: { Receipt } = {}
		local serial = (state.spillSerial or 0) + 1
		chosen[owners[index]], state.spillSerial = rows, serial
		table.insert(parcels, { serial = serial, ownerId = owners[index], receipts = rows })
	end
	if next(chosen) ~= nil then
		local kept: { Receipt } = {}
		for _, receipt in state.receipts do
			local rows = chosen[receipt.ownerId]
			table.insert(if rows ~= nil and #rows < BookState.PARCEL_ROWS then rows else kept, receipt)
		end
		state.receipts = kept
	end
	state.outbox = if #parcels > 0 then parcels else nil
end

function Claims.clear(turn: Turn)
	local config = turn.config
	local delivered = setOf(turn, "serials", config.maxParcels or 0, function(serial: unknown): number?
		return Value.whole(serial, 1, config.maxTime)
	end)
	local waiting: { Parcel } = {}
	for _, parcel in turn.state.outbox or {} do
		if not delivered[parcel.serial] then
			table.insert(waiting, parcel)
		end
	end
	turn.state.outbox = if #waiting > 0 then waiting else nil
end

return table.freeze(Claims)
