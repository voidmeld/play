--!strict

local Economy = require("./economy-host")
local Exchange = require("../../core/trade/exchange")
local Parties = require("./trade-parties")
local ReceiptTypes = require("../../core/trade/receipt")

type Receipt = ReceiptTypes.Projected
type Make = (Receipt?) -> Receipt?
type Expected = Exchange.State & { read characters: { [number]: string }? }

local function create<P, Surface>(config: Parties.Config<P, Surface>, deps: Parties.Dependencies<P, Surface>)
	local project = config.receipts.project

	local function read(tradeId: string): (Receipt?, string?)
		local ok, result = pcall(deps.receipts.getOutcome, config.receiptKey(tradeId))
		if not ok or result.ok ~= true then
			return nil, if ok and result.reason == "receipt_invalid" then "receipt_invalid" else "receipt_unavailable"
		end
		local receipt = project(result.value)
		return receipt, if result.value ~= nil and receipt == nil then "receipt_invalid" else nil
	end

	local function write(tradeId: string, phase: string, make: Make): Receipt?
		local key = config.receiptKey(tradeId)
		local ok, result = pcall(function()
			return deps.receipts.updateOutcome(key, function(raw: unknown): Receipt?
				local current = if raw ~= nil then project(raw) else nil
				return if raw ~= nil and current == nil then nil else make(current)
			end)
		end)
		local readback = if ok and result.ok then project(result.value) else nil
		if readback == nil or readback.phase ~= phase then
			readback = read(tradeId)
		end
		return if readback ~= nil and readback.phase == phase then readback else nil
	end

	local function enter(tradeId: string, from: string, phase: "committed" | "resolved" | "cancelled"): Receipt?
		return write(tradeId, phase, function(current: Receipt?): Receipt?
			if current == nil or current.phase ~= from then
				return nil
			end
			local entered = table.clone(current)
			entered.phase = phase
			return entered
		end)
	end

	local function valid(receipt: Receipt?, tradeId: string, state: Expected?): boolean
		if receipt == nil or receipt.tradeId ~= tradeId then
			return false
		end
		if state == nil then
			return true
		end
		for _, userId in receipt.players do
			local original = state.offers[userId]
			if
				(state.characters ~= nil and receipt.characters[userId] ~= state.characters[userId])
				or original == nil
				or not Economy.sameGoods(original, receipt.offers[userId])
			then
				return false
			end
		end
		return receipt.revision == state.revision
			and receipt.expiresAt == state.expiresAt
			and receipt.players[1] == state.players[1]
			and receipt.players[2] == state.players[2]
	end

	return { read = read, write = write, enter = enter, valid = valid }
end

return table.freeze({ create = create })
