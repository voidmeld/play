--!strict

local HubSession = require("./hub-session")
local Inboxes = require("./mail-inbox")
local Ledger = require("./mail-ledger")
local Mail = require("../../core/mail/mailbox")
local Read = require("../../core/internal/read")

type Pointers = { [string]: Mail.Pointer }
type Envelope = Ledger.Envelope
type Context = Ledger.Context
type Result = Ledger.Result
type Inbox = Inboxes.Inbox
type Entries = { [string]: Envelope }
export type HubItem = { itemId: string, label: string, count: number }
export type HubRecipient = { userId: number, characterId: string, displayName: string }
export type HubRow = {
	id: string,
	senderId: number,
	recipientId: number,
	senderCharacterId: string?,
	recipientCharacterId: string?,
	senderName: string,
	recipientName: string,
	subject: string,
	daysLeft: number,
	phase: string,
	expiresAt: number,
	coin: number,
	items: { HubItem },
	incoming: boolean,
	canClaim: boolean,
	canReclaim: boolean,
	stored: boolean,
}
export type HubReply = {
	ok: boolean,
	pending: boolean?,
	reason: string?,
	action: unknown,
	envelope: Envelope?,
	outcomes: { [string]: Result }?,
}
export type HubInbox = {
	ok: boolean,
	pending: boolean?,
	reason: string?,
	rows: { HubRow }?,
	used: number?,
	remaining: number?,
	reply: HubReply?,
}
export type HubAccount = { read coin: number, read inventory: { [string]: number } }
export type HubDependencies<P, Surface> = {
	profiles: Surface,
	inbox: Inbox,
	contextFor: (number) -> Context?,
	identity: ((unknown) -> unknown)?,
	resolveRecipient: (number, unknown, number) -> unknown,
	tradeable: (number, P, string, number) -> boolean,
	allowed: (number, number) -> boolean,
	clock: () -> number,
	ttlSec: number,
	requireSessions: boolean?,
	playerFor: (number) -> unknown,
	account: (P) -> HubAccount,
	unboundCount: ((P, string) -> number)?,
	itemFor: (string) -> { read label: string }?,
	recipients: ((unknown, number) -> { HubRecipient }?)?,
	characterName: ((number, string) -> string?)?,
	newId: () -> string,
	returnWindowSec: number,
	unknownName: string?,
	coinSubject: string?,
}
export type Delivery = {
	read recover: (string, number?, Context?) -> { read envelope: Envelope? },
	read admit: (number, { [string]: boolean }?) -> unknown,
}
type Work = {
	id: string,
	rank: number,
	last: number,
	urgent: boolean,
	claiming: boolean,
	reservation: Envelope?,
}
type Memory = {
	context: Context,
	turn: number,
	tried: { [string]: number },
	letters: Entries,
	names: { [string]: string },
	missed: { [string]: number },
}

local NAME_RETRY_LOADS = 8
local DAY = 86400

local function workBefore(left: Work, right: Work): boolean
	if left.rank ~= right.rank then
		return left.rank < right.rank
	end
	if left.last ~= right.last then
		return left.last < right.last
	end
	if left.urgent ~= right.urgent then
		return left.urgent
	end
	return left.id < right.id
end

local function create<P, Surface>(
	config: Ledger.Config<P, Surface>,
	deps: HubDependencies<P, Surface>,
	mail: Delivery,
	perLoad: number
)
	local inbox = deps.inbox
	local unknownName = deps.unknownName or "Unknown character"
	local coinSubject = deps.coinSubject or "Coin enclosed"
	local memories: { [number]: Memory } = {}

	local function current(userId: number, context: Context): boolean
		return deps.contextFor(userId) == context
	end

	local function row(userId: number, id: string, envelope: Envelope, nameOf: (number, string?) -> string): HubRow
		local now = deps.clock()
		local items = HubSession.stacks(envelope.attachments.items, deps.itemFor)
		return {
			id = id,
			senderId = envelope.senderId,
			recipientId = envelope.recipientId,
			senderCharacterId = envelope.senderCharacterId,
			recipientCharacterId = envelope.recipientCharacterId,
			senderName = nameOf(envelope.senderId, envelope.senderCharacterId),
			recipientName = nameOf(envelope.recipientId, envelope.recipientCharacterId),
			subject = if #items > 0 then items[1].label else coinSubject,
			daysLeft = math.max(0, math.ceil((envelope.expiresAt - now) / DAY)),
			phase = envelope.phase,
			expiresAt = envelope.expiresAt,
			coin = envelope.attachments.coin,
			items = items,
			incoming = envelope.recipientId == userId,
			canClaim = envelope.recipientId == userId and envelope.phase == "in_transit" and now < envelope.expiresAt,
			canReclaim = envelope.senderId == userId and envelope.phase == "expired",
			stored = envelope.phase == "expired"
				and now >= (envelope.returnedAt or envelope.expiresAt) + deps.returnWindowSec,
		}
	end

	local function visible(userId: number, envelope: Envelope?): boolean
		return envelope ~= nil
			and envelope.phase ~= "claimed"
			and envelope.phase ~= "returned"
			and envelope.phase ~= "cancelled"
			and (envelope.phase ~= "expired" or envelope.senderId == userId)
	end

	local function memoryFor(userId: number, context: Context): Memory
		local found = memories[userId]
		if found ~= nil and found.context == context then
			return found
		end
		local fresh: Memory = { context = context, turn = 0, tried = {}, letters = {}, names = {}, missed = {} }
		memories[userId] = fresh
		return fresh
	end

	local function unsettled(userId: number, envelope: Envelope, claiming: boolean): boolean
		if claiming then
			return true
		end
		if envelope.phase == "in_transit" then
			return deps.clock() >= envelope.expiresAt
		end
		return envelope.phase ~= "expired" or envelope.recipientId == userId
	end

	local function open(
		userId: number,
		context: Context,
		id: string,
		reservation: Envelope,
		claiming: boolean
	): (Envelope?, string?)
		local key = config.envelopeKey(id)
		local observed = inbox.envelopes.getOutcome(key)
		if not current(userId, context) then
			return nil, "session_replaced"
		end
		if not observed.ok then
			return nil, "inbox_unavailable"
		end
		local envelope = config.core.read(observed.value)
		if observed.value == nil then
			local reserved = inbox.reserve(reservation.recipientId, id, reservation)
			if not current(userId, context) then
				return nil, "session_replaced"
			end
			inbox.envelopes.updateOutcome(key, function(found: Envelope?): Envelope?
				return if found == nil
					then (if reserved then reservation else config.core.advance(reservation, "cancel"))
					else nil
			end)
		end
		if envelope ~= nil and not unsettled(userId, envelope, claiming) then
			return envelope, nil
		end
		local settled = mail.recover(id, userId, context)
		if not current(userId, context) then
			return nil, "session_replaced"
		end
		return settled.envelope or envelope, nil
	end

	local function plan(
		userId: number,
		context: Context,
		memory: Memory,
		entries: Entries,
		touched: string?,
		sweep: boolean
	): ({ Work }, { string })
		local profile = config.profileFor(deps.profiles, deps.contextFor, userId)
		local held = if profile ~= nil then config.pointers(profile) else nil
		local pointers: Pointers = if type(held) == "table" then held else {}
		local work: { Work } = {}
		local own: { string } = {}
		local function queue(id: string, due: boolean, urgent: boolean, claiming: boolean, reservation: Envelope?)
			table.insert(work, {
				id = id,
				rank = if id == touched then 0 elseif due then 1 else 2,
				last = memory.tried[id] or 0,
				urgent = urgent,
				claiming = claiming,
				reservation = reservation,
			})
		end
		for id, reservation in entries do
			if Ledger.characterOf(reservation, userId) ~= context.characterId then
				continue
			end
			own[#own + 1] = id
			local pointer = pointers[id]
			local claiming = type(pointer) == "table" and pointer.intent == "claim"
			local known = memory.letters[id]
			local due = known == nil or unsettled(userId, known, claiming)
			if due or sweep or id == touched then
				queue(id, due, claiming, claiming, reservation)
			end
		end
		for id in pointers do
			if type(id) == "string" and entries[id] == nil then
				queue(id, true, true, false, nil)
			end
		end
		for id in memory.letters do
			if entries[id] == nil then
				memory.letters[id] = nil
			end
		end
		for id in memory.tried do
			if entries[id] == nil and pointers[id] == nil then
				memory.tried[id] = nil
			end
		end
		table.sort(work, workBefore)
		table.sort(own)
		return work, own
	end

	local function read(userId: number, context: Context, touched: string?, sweep: boolean): HubInbox
		local listed = inbox.list(userId)
		if not listed.ok or not current(userId, context) then
			return { ok = false, reason = "inbox_unavailable" }
		end
		local entries: Entries = listed.entries or {}
		local memory = memoryFor(userId, context)
		memory.turn += 1
		local turn = memory.turn
		local work, own = plan(userId, context, memory, entries, touched, sweep)
		local remaining = 0
		local stopped = false
		for index, item in work do
			if stopped or index > perLoad then
				if memory.tried[item.id] == nil then
					remaining += 1
				end
				continue
			end
			memory.tried[item.id] = turn
			local reservation = item.reservation
			if reservation == nil then
				mail.admit(userId, { [item.id] = true })
			else
				local envelope, reason = open(userId, context, item.id, reservation, item.claiming)
				if reason == "inbox_unavailable" then
					stopped = true
				elseif envelope ~= nil then
					memory.letters[item.id] = envelope
				end
			end
			if not current(userId, context) then
				return { ok = false, reason = "session_replaced" }
			end
		end
		local lookups = 0
		local function nameOf(id: number, characterId: string?): string
			local lookup = deps.characterName
			if characterId == nil or lookup == nil then
				return unknownName
			end
			local key = id .. ":" .. characterId
			local known = memory.names[key]
			if known ~= nil then
				return known
			end
			local missed = memory.missed[key]
			if lookups > perLoad or (missed ~= nil and turn - missed < NAME_RETRY_LOADS) then
				return unknownName
			end
			lookups += 1
			local name = lookup(id, characterId)
			if name == nil then
				memory.missed[key] = turn
				return unknownName
			end
			memory.names[key] = name
			return name
		end
		local rows: { HubRow } = {}
		for _, id in own do
			local envelope = memory.letters[id] or entries[id]
			if visible(userId, envelope) then
				rows[#rows + 1] = row(userId, id, envelope, nameOf)
			end
		end
		if not current(userId, context) then
			return { ok = false, reason = "session_replaced" }
		end
		return { ok = true, rows = rows, used = #rows - #own + Read.count(entries), remaining = remaining }
	end

	return {
		read = read,
		forget = function(userId: number)
			memories[userId] = nil
		end,
	}
end

return table.freeze({ create = create })
