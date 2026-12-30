--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type Inventory = { [string]: number }
export type Request =
	{ kind: "deposit" | "withdraw", itemId: string, count: number, bankerId: string, requestId: string }
export type State = { items: Inventory, receipts: { [string]: Request }, receiptOrder: { string } }
export type Config<T> = {
	maxStack: number,
	maxBagSlots: number,
	maxBankSlots: number,
	maxReceipts: number,
	itemIdLimit: number,
	bankerIdLimit: number,
	requestIdLimit: number,
	readProfile: (T) -> unknown,
	writeProfile: (T, Inventory, State) -> T,
	permanent: (string) -> boolean,
	fits: (T, Inventory, Inventory) -> boolean,
	transfer: (T, Request) -> T,
}
export type Vault<T> = {
	read sameRequest: (Request, Request) -> boolean,
	read default: () -> State,
	read request: (unknown) -> Request?,
	read project: (unknown) -> State?,
	read apply: (T, unknown) -> (T?, string?),
}

local KINDS: { [string]: "deposit" | "withdraw" } = { deposit = "deposit", withdraw = "withdraw" }
local REQUEST_FIELDS = Fields.set("kind", "itemId", "count", "bankerId", "requestId")
local STATE_FIELDS = Fields.set("items", "receipts", "receiptOrder")

local need, check = Read.need, Read.check

local function stackCount(value: unknown, maxStack: number): number?
	return if type(value) == "number"
			and value == math.floor(value)
			and value >= 1
			and value <= maxStack
		then value
		else nil
end

local function plain(value: unknown): Value.Raw?
	return if Value.hasMetatable(value) then nil else Value.raw(value)
end

local function sameRequest(first: Request, second: Request): boolean
	return first.kind == second.kind
		and first.itemId == second.itemId
		and first.count == second.count
		and first.bankerId == second.bankerId
end

local function default(): State
	return { items = {}, receipts = {}, receiptOrder = {} }
end

local Bank = {}

function Bank.adjust(
	inventory: Inventory,
	itemId: string,
	delta: number,
	maxCount: number,
	maxEntries: number
): (Inventory?, string?)
	local current = inventory[itemId] or 0
	local total = current + delta
	if total < 0 then
		return nil, "goods_insufficient"
	end
	if total > maxCount then
		return nil, "inventory_full"
	end
	local updated = table.clone(inventory)
	updated[itemId] = if total > 0 then total else nil
	if current == 0 and total > 0 and Read.count(updated) > maxEntries then
		return nil, "inventory_full"
	end
	return updated, nil
end

function Bank.vault<T>(config: Config<T>): Vault<T>
	local function itemIdOf(value: unknown): string?
		return Value.identifier(value, config.itemIdLimit)
	end

	local function countOf(value: unknown): number?
		return stackCount(value, config.maxStack)
	end

	local function items(value: unknown, maxSlots: number): Inventory?
		return Read.mapOf(plain(value), maxSlots, itemIdOf, countOf)
	end

	local function request(value: unknown): Request?
		local found = Value.record(value, REQUEST_FIELDS)
		if found == nil then
			return nil
		end
		local kind, itemId, count = Read.lookup(KINDS, found.kind), itemIdOf(found.itemId), countOf(found.count)
		local bankerId = Value.identifier(found.bankerId, config.bankerIdLimit)
		local requestId = Value.identifier(found.requestId, config.requestIdLimit)
		if kind == nil or itemId == nil or count == nil or bankerId == nil or requestId == nil then
			return nil
		end
		return { kind = kind, itemId = itemId, count = count, bankerId = bankerId, requestId = requestId }
	end

	local function project(value: unknown): State?
		if value == nil then
			return default()
		end
		return Read.from(Value.record(value, STATE_FIELDS), function(found): State
			local inventory = need(items(found.items, config.maxBankSlots))
			local candidates = need(plain(found.receipts))
			local order: { unknown } = {}
			if found.receiptOrder ~= nil then
				order = need(Value.dense(found.receiptOrder, config.maxReceipts))
				check(Read.count(candidates) == #order)
			else
				for requestId in candidates do
					if #order == config.maxReceipts then
						break
					end
					table.insert(order, requestId)
				end
			end
			local receipts: { [string]: Request } = {}
			local receiptOrder: { string } = {}
			for index, candidate in order do
				local normalized = need(request(candidates[candidate]))
				local requestId = normalized.requestId
				check(requestId == candidate and receipts[requestId] == nil)
				receipts[requestId] = normalized
				receiptOrder[index] = requestId
			end
			return { items = inventory, receipts = receipts, receiptOrder = receiptOrder }
		end)
	end

	local function apply(profile: T, value: unknown): (T?, string?)
		local normalized, found = request(value), Value.raw(config.readProfile(profile))
		local inventory: Inventory? = if found ~= nil then items(found.inventory, config.maxBagSlots) else nil
		if normalized == nil or found == nil or inventory == nil then
			return nil, "bank_request_invalid"
		end
		local itemId, count = normalized.itemId, normalized.count
		if config.permanent(itemId) then
			return nil, "item_permanent"
		end
		local bank = if found.bank ~= nil then project(found.bank) else nil
		if bank == nil then
			return nil, "bank_state_invalid"
		end
		local previous = bank.receipts[normalized.requestId]
		if previous ~= nil then
			if sameRequest(previous, normalized) then
				return profile, nil
			end
			return nil, "request_conflict"
		end
		local deposit = normalized.kind == "deposit"
		local source: Inventory, destination: Inventory = bank.items, inventory
		if deposit then
			source, destination = inventory, bank.items
		end
		local available, held = source[itemId] or 0, destination[itemId] or 0
		if available < count then
			return nil, "item_insufficient"
		end
		if held + count > config.maxStack then
			return nil, "destination_full"
		end
		local before = if deposit then destination else table.clone(destination)
		source[itemId] = if available > count then available - count else nil
		destination[itemId] = held + count
		if
			(held == 0 and Read.count(destination) > if deposit then config.maxBankSlots else config.maxBagSlots)
			or not deposit and not config.fits(profile, before, destination)
		then
			return nil, "destination_full"
		end
		if #bank.receiptOrder == config.maxReceipts then
			bank.receipts[assert(table.remove(bank.receiptOrder, 1))] = nil
		end
		table.insert(bank.receiptOrder, normalized.requestId)
		bank.receipts[normalized.requestId] = normalized
		return config.transfer(config.writeProfile(profile, inventory, bank), normalized), nil
	end

	return table.freeze({
		sameRequest = sameRequest,
		default = default,
		request = request,
		project = project,
		apply = apply,
	})
end

return table.freeze(Bank)
