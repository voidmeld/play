--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Trust = require("../internal/trust")
local Value = require("../../kernel/value")

export type Inventory = { [unknown]: unknown }
export type Account = { coin: number, inventory: Inventory }
export type Stack = { itemId: string, count: number }
export type Attachments = { coin: number, items: { Stack } }
export type Phase =
	"prepared"
	| "in_transit"
	| "claiming"
	| "returning"
	| "expired"
	| "claimed"
	| "returned"
	| "cancelled"
export type Envelope = {
	id: string,
	senderId: number,
	recipientId: number,
	attachments: Attachments,
	createdAt: number,
	expiresAt: number,
	phase: Phase,
	senderCharacterId: string?,
	recipientCharacterId: string?,
	returnedAt: number?,
}
export type Pointer = { id: string, envelope: Envelope, intent: "hold" | "claim" }
export type Config<T> = {
	maxItems: number,
	maxCount: number,
	maxCoin: number,
	maxUserId: number,
	maxTimestamp: number,
	maxTtl: number,
	itemIdLimit: number,
	requestIdLimit: number,
	characterIdLimit: number,
	maxPointers: number,
	readAccount: (T) -> unknown,
	writeAccount: (T, Account) -> T,
	capacity: (T) -> number,
	entries: (Inventory) -> number,
}
export type Mailbox<T> = {
	read attachments: (unknown) -> Attachments?,
	read id: (number, unknown) -> string?,
	read prepare: (string, number, number, unknown, number, number) -> Envelope?,
	read read: (unknown) -> Envelope?,
	read valid: (unknown) -> boolean,
	read pointers: (unknown) -> { [string]: Pointer }?,
	read sameRequest: (unknown, unknown) -> boolean,
	read advance: (unknown, string, number?) -> Envelope?,
	read debit: (T, Attachments) -> (T?, string?),
	read credit: (T, Attachments) -> (T?, string?),
}

local identifier = Value.identifier
local raw = Value.raw
local need = Read.need
local ATTACHMENT_FIELDS = Fields.set("coin", "items")
local STACK_FIELDS = Fields.set("itemId", "count")
local POINTER_FIELDS = Fields.set("id", "envelope", "intent")
local ENVELOPE_FIELDS = Fields.set(
	"id",
	"senderId",
	"recipientId",
	"attachments",
	"createdAt",
	"expiresAt",
	"phase",
	"senderCharacterId",
	"recipientCharacterId",
	"returnedAt"
)
local PHASES: { [string]: Phase } = {
	prepared = "prepared",
	in_transit = "in_transit",
	claiming = "claiming",
	returning = "returning",
	expired = "expired",
	claimed = "claimed",
	returned = "returned",
	cancelled = "cancelled",
}
local ACTIONS: { [string]: { [string]: Phase } } = {
	prepared = { dispatch = "in_transit", cancel = "cancelled" },
	in_transit = { claim = "claiming", ["return"] = "returning", expire = "expired" },
	expired = { ["return"] = "returning" },
	claiming = { deliver = "claimed" },
	returning = { restore = "returned" },
}

local function whole(value: unknown, low: number, high: number): number?
	return if type(value) == "number"
			and value == math.floor(value)
			and value >= low
			and value <= high
		then value
		else nil
end

local function stackId(stack: Stack): unknown
	return stack.itemId
end

local Mail = {}

function Mail.mailbox<T>(config: Config<T>): Mailbox<T>
	local function readStack(value: unknown): Stack?
		local stack = Value.record(value, STACK_FIELDS)
		if stack == nil then
			return nil
		end
		local itemId, count = identifier(stack.itemId, config.itemIdLimit), whole(stack.count, 1, config.maxCount)
		return if itemId ~= nil and count ~= nil then { itemId = itemId, count = count } else nil
	end

	local readItems = Trust(function(value: unknown): { Stack }?
		return Read.uniqueArrayOf(value, config.maxItems, readStack, stackId, false)
	end)

	local function attachments(value: unknown): Attachments?
		return Read.from(Value.record(value, ATTACHMENT_FIELDS), function(found): Attachments
			local coin = need(whole(found.coin, 0, config.maxCoin))
			local items = need(readItems(found.items))
			Read.check(coin ~= 0 or #items > 0)
			return Value.freezeDeep({ coin = coin, items = items })
		end)
	end

	local function id(senderId: number, requestId: unknown): string?
		local request = identifier(requestId, config.requestIdLimit)
		if whole(senderId, 1, config.maxUserId) == nil or request == nil then
			return nil
		end
		return ("%d:%s"):format(senderId, request)
	end

	local function named(mailId: string, senderId: number): boolean
		return id(senderId, string.match(mailId, "^[^:]+:(.+)$") or "") == mailId
	end

	local function envelope(value: unknown): Envelope?
		return Read.from(Value.record(value, ENVELOPE_FIELDS), function(found): Envelope
			local mailId = need(if type(found.id) == "string" then found.id else nil)
			local senderId = need(whole(found.senderId, 1, config.maxUserId))
			local recipientId = need(whole(found.recipientId, 1, config.maxUserId))
			local createdAt = need(whole(found.createdAt, 0, config.maxTimestamp))
			local returnedAt = whole(found.returnedAt, 0, config.maxTimestamp)
			local senderCharacterId = identifier(found.senderCharacterId, config.characterIdLimit)
			local recipientCharacterId = identifier(found.recipientCharacterId, config.characterIdLimit)
			local anonymous = found.senderCharacterId == nil and found.recipientCharacterId == nil
			Read.check(
				senderId ~= recipientId
					and named(mailId, senderId)
					and (found.returnedAt == nil or returnedAt ~= nil)
					and (anonymous or (senderCharacterId ~= nil and recipientCharacterId ~= nil))
			)
			return {
				id = mailId,
				senderId = senderId,
				recipientId = recipientId,
				attachments = need(attachments(found.attachments)),
				createdAt = createdAt,
				expiresAt = need(whole(found.expiresAt, createdAt + 1, createdAt + config.maxTtl)),
				phase = need(Read.lookup(PHASES, found.phase)),
				senderCharacterId = senderCharacterId,
				recipientCharacterId = recipientCharacterId,
				returnedAt = returnedAt,
			}
		end)
	end

	local function readPointer(value: unknown): Pointer?
		return Read.from(Value.record(value, POINTER_FIELDS), function(pointer): Pointer
			local mail, intent = need(envelope(pointer.envelope)), pointer.intent
			Read.check(pointer.id == mail.id and (intent == "hold" or intent == "claim"))
			return { id = mail.id, envelope = mail, intent = if intent == "hold" then "hold" else "claim" }
		end)
	end

	local function account(profile: T): Account?
		local found = raw(config.readAccount(profile))
		if found == nil then
			return nil
		end
		local coin = whole(found.coin, 0, config.maxCoin)
		local inventory = raw(found.inventory)
		if coin == nil or inventory == nil then
			return nil
		end
		return { coin = coin, inventory = inventory }
	end

	return table.freeze({
		attachments = attachments,
		read = envelope,
		id = id,
		prepare = function(
			mailId: string,
			senderId: number,
			recipientId: number,
			value: unknown,
			now: number,
			ttl: number
		): Envelope?
			local normalized = attachments(value)
			if
				not named(mailId, senderId)
				or whole(recipientId, 1, config.maxUserId) == nil
				or senderId == recipientId
				or normalized == nil
				or whole(now, 0, config.maxTimestamp) == nil
				or whole(ttl, 1, config.maxTtl) == nil
			then
				return nil
			end
			return {
				id = mailId,
				senderId = senderId,
				recipientId = recipientId,
				attachments = normalized,
				createdAt = now,
				expiresAt = now + ttl,
				phase = "prepared",
			}
		end,
		valid = function(value: unknown): boolean
			return envelope(value) ~= nil
		end,
		pointers = function(value: unknown): { [string]: Pointer }?
			local found = if Value.hasMetatable(value) then nil else raw(value)
			local out = Read.mapOf(found, config.maxPointers, function(key: unknown): string?
				return if type(key) == "string" then key else nil
			end, readPointer)
			for mailId, pointer in out or {} do
				if pointer.id ~= mailId then
					return nil
				end
			end
			return out
		end,
		sameRequest = function(first: unknown, second: unknown): boolean
			local a, b = envelope(first), envelope(second)
			if
				a == nil
				or b == nil
				or a.id ~= b.id
				or a.senderId ~= b.senderId
				or a.recipientId ~= b.recipientId
				or a.senderCharacterId ~= b.senderCharacterId
				or a.recipientCharacterId ~= b.recipientCharacterId
				or a.attachments.coin ~= b.attachments.coin
				or #a.attachments.items ~= #b.attachments.items
			then
				return false
			end
			for index, stack in a.attachments.items do
				local other = b.attachments.items[index]
				if stack.itemId ~= other.itemId or stack.count ~= other.count then
					return false
				end
			end
			return true
		end,
		advance = function(value: unknown, action: string, at: number?): Envelope?
			local mail = envelope(value)
			if mail == nil then
				return nil
			end
			local steps = ACTIONS[mail.phase]
			local nextPhase: Phase? = if steps ~= nil then steps[action] else nil
			if nextPhase == nil or (nextPhase == "expired" and whole(at, 0, config.maxTimestamp) == nil) then
				return nil
			end
			mail.phase = nextPhase
			if nextPhase == "expired" then
				mail.returnedAt = at
			end
			return mail
		end,
		debit = function(profile: T, value: Attachments): (T?, string?)
			local before = account(profile)
			if before == nil then
				return nil, "profile_invalid"
			end
			if before.coin < value.coin then
				return nil, "coin_insufficient"
			end
			local inventory = before.inventory
			for _, stack in value.items do
				local count = whole(inventory[stack.itemId] or 0, 0, config.maxCount)
				if count == nil or count < stack.count then
					return nil, "goods_insufficient"
				end
				inventory[stack.itemId] = if count == stack.count then nil else count - stack.count
			end
			return config.writeAccount(profile, { coin = before.coin - value.coin, inventory = inventory }), nil
		end,
		credit = function(profile: T, value: Attachments): (T?, string?)
			local before = account(profile)
			if before == nil then
				return nil, "profile_invalid"
			end
			if before.coin + value.coin > config.maxCoin then
				return nil, "coin_overflow"
			end
			local inventory = table.clone(before.inventory)
			local entries = 0
			for itemId, count in inventory do
				if type(itemId) ~= "string" or whole(count, 1, config.maxCount) == nil then
					return nil, "inventory_invalid"
				end
				entries += 1
			end
			for _, stack in value.items do
				local count = whole(inventory[stack.itemId] or 0, 0, config.maxCount)
				if count == nil or count + stack.count > config.maxCount then
					return nil, "stack_full"
				end
				if count == 0 then
					entries += 1
				end
				inventory[stack.itemId] = count + stack.count
			end
			if entries > math.max(config.entries(before.inventory), config.capacity(profile)) then
				return nil, "inventory_full"
			end
			return config.writeAccount(profile, { coin = before.coin + value.coin, inventory = inventory }), nil
		end,
	})
end

return table.freeze(Mail)
