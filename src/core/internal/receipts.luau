--!strict
--!native

local Value = require("../../kernel/value")

export type Marks = { [string]: string }
export type Ring = { receipts: Marks, receiptOrder: { string } }

local Receipts = {}

function Receipts.segment(value: unknown): string
	local text = if value == nil then "" else tostring(value)
	return #text .. ":" .. text
end

function Receipts.fingerprint(...: unknown): string
	local parts: { string } = {}
	for index = 1, select("#", ...) do
		parts[index] = Receipts.segment((select(index, ...)))
	end
	return table.concat(parts)
end

function Receipts.labeled(event: Value.Raw, keys: { string }): { string }
	local parts = { tostring(event.kind), tostring(event.expectedRevision) }
	for _, key in keys do
		if event[key] ~= nil then
			table.insert(parts, key .. "=" .. tostring(event[key]))
		end
	end
	return parts
end

function Receipts.marks(value: unknown, idLimit: number, markLimit: number): Marks?
	local raw = Value.raw(value)
	if raw == nil then
		return nil
	end
	local marks: Marks = {}
	for key, entry in raw do
		local id, mark = Value.opaque(key, idLimit), Value.opaque(entry, markLimit)
		if id == nil or mark == nil then
			return nil
		end
		marks[id] = mark
	end
	return marks
end

function Receipts.ring(
	marksValue: unknown,
	orderValue: unknown,
	maximum: number,
	idLimit: number,
	markLimit: number
): Ring?
	local receipts, rows = Receipts.marks(marksValue, idLimit, markLimit), Value.dense(orderValue, maximum)
	if receipts == nil or rows == nil then
		return nil
	end
	local receiptOrder: { string } = {}
	local seen: { [string]: boolean } = {}
	for index, row in rows do
		if type(row) ~= "string" or seen[row] or receipts[row] == nil then
			return nil
		end
		seen[row], receiptOrder[index] = true, row
	end
	for id in receipts do
		if not seen[id] then
			return nil
		end
	end
	return { receipts = receipts, receiptOrder = receiptOrder }
end

function Receipts.push<T>(order: { T }, entry: T, maximum: number): T?
	table.insert(order, entry)
	return if #order > maximum then table.remove(order, 1) else nil
end

function Receipts.remember(ring: Ring, id: string, mark: string, maximum: number)
	ring.receipts[id] = mark
	local evicted = Receipts.push(ring.receiptOrder, id, maximum)
	if evicted ~= nil then
		ring.receipts[evicted] = nil
	end
end

return table.freeze(Receipts)
