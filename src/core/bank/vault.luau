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

	local function requestIdOf(value: unknown): string?
		return Value.identifier(value, config.requestIdLimit)
	end

	local function countOf(value: unknown): number?
		return stackCount(value, config.maxStack)
	end

	local function items(value: unknown, maxSlots: number): Inventory?
		return Read.mapOf(plain(value), maxSlots, itemIdOf, countOf)
	end

	local function request(value: unknown): Request?
		return Read.from(Value.record(value, REQUEST_FIELDS), function(found): Request
			return {
				kind = need(Read.lookup(KINDS, found.kind)),
				itemId = need(itemIdOf(found.itemId)),
				count = need(countOf(found.count)),
				bankerId = need(Value.identifier(found.bankerId, config.bankerIdLimit)),
				requestId = need(requestIdOf(found.requestId)),
			}
		end)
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
				local requestId = need(requestIdOf(candidate))
				local normalized = need(request(candidates[requestId]))
				check(normalized.requestId == requestId and receipts[requestId] == nil)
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
		if (source[itemId] or 0) < count then
			return nil, "item_insufficient"
		end
		if (destination[itemId] or 0) + count > config.maxStack then
			return nil, "destination_full"
		end
		local remaining = assert(Bank.adjust(source, itemId, -count, config.maxStack, math.huge))
		local received = assert(Bank.adjust(destination, itemId, count, config.maxStack, math.huge))
		if
			items(received, if deposit then config.maxBankSlots else config.maxBagSlots) == nil
			or not deposit and not config.fits(profile, destination, received)
		then
			return nil, "destination_full"
		end
		bank.items = if deposit then received else remaining
		if #bank.receiptOrder == config.maxReceipts then
			bank.receipts[assert(table.remove(bank.receiptOrder, 1))] = nil
		end
		table.insert(bank.receiptOrder, normalized.requestId)
		bank.receipts[normalized.requestId] = normalized
		return config.transfer(config.writeProfile(profile, if deposit then remaining else received, bank), normalized),
			nil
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
