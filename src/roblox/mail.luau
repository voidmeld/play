--!strict

local Delivery = require("./internal/mail-delivery")
local Economy = require("./internal/economy-host")
local Fields = require("../core/internal/fields")
local HubSession = require("./internal/hub-session")
local Inboxes = require("./internal/mail-inbox")
local Ledger = require("./internal/mail-ledger")
local Letters = require("./internal/mail-letters")
local Mail = require("../core/mail/mailbox")
local RateWindow = require("../core/internal/rate-window")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")

export type Context = Transfer.Identity
export type Envelope = Mail.Envelope
export type Pointer = Mail.Pointer
export type Result = Ledger.Result
export type Outcome = Ledger.Outcome
export type Effect<P> = Ledger.Effect<P>
export type Dependencies<P, Surface> = Ledger.Dependencies<P, Surface>
export type Service = Delivery.Service
export type Config<P, Surface> = Ledger.Config<P, Surface>
export type Host<P, Surface> = {
	read create: (Dependencies<P, Surface>?) -> (Service?, string?),
	read hub: (HubDependencies<P, Surface>) -> (Hub?, string?),
	read inbox: (InboxDependencies) -> (Inbox?, string?),
	read RATE_LIMIT: number,
}
export type InboxList = Inboxes.InboxList
export type Inbox = Inboxes.Inbox
export type InboxDependencies = Inboxes.InboxDependencies
export type HubItem = Letters.HubItem
export type HubRecipient = Letters.HubRecipient
export type HubRow = Letters.HubRow
export type HubReply = Letters.HubReply
export type HubInbox = Letters.HubInbox
export type HubAccount = Letters.HubAccount
export type HubDependencies<P, Surface> = Letters.HubDependencies<P, Surface>
export type HubView = {
	available: boolean,
	rows: { HubRow },
	used: number,
	remaining: number?,
	reply: HubReply | false,
	coin: number,
	items: { HubItem },
	requestId: string,
	maxEntries: number,
	recipients: { HubRecipient },
}
export type Hub = {
	read projection: (number) -> HubView?,
	read intent: (unknown, unknown) -> Result,
	read refresh: (number) -> HubInbox,
	read forget: (number) -> (),
}

local LETTERS_PER_LOAD = 8
local OPEN_FIELDS = Fields.set("kind", "id")
local SEND_FIELDS = Fields.set("kind", "requestId", "recipientId", "recipientCharacterId", "attachments")
local LOOKUP_FIELDS = Fields.set("kind", "characterName")

local function configure<P, Surface>(config: Config<P, Surface>): Host<P, Surface>
	config = table.freeze(table.clone(config))
	Economy.bounds(
		"invalid mail bound",
		config.maxUserId,
		config.maxPointers,
		config.maxTtlSec,
		config.idLimit,
		config.rateLimit
	)
	assert(Value.finite(config.rateWindowSec) and config.rateWindowSec > 0, "invalid mail rate window")
	local lettersPerLoad = config.lettersPerLoad or math.min(LETTERS_PER_LOAD, config.maxPointers)
	assert(Value.whole(lettersPerLoad, 1, config.maxPointers) ~= nil, "invalid mail page")
	local RATE_WINDOW = config.rateWindowSec
	local RATE_LIMIT = config.rateLimit

	local refused = Delivery.refused

	local MailService = {}

	function MailService.create(depsValue: Dependencies<P, Surface>?): (Service?, string?)
		local deps = depsValue
		if
			type(deps) ~= "table"
			or type(deps.profiles) ~= "table"
			or type(deps.envelopes) ~= "table"
			or not Economy.callable(
				deps.envelopes.getOutcome,
				deps.envelopes.updateOutcome,
				deps.contextFor,
				deps.clock
			)
			or not Economy.callable(deps.resolveRecipient, deps.tradeable, deps.allowed)
			or not Economy.callable(deps.reserveInbox, deps.releaseInbox)
			or Value.whole(deps.ttlSec, 1, config.maxTtlSec) == nil
		then
			return nil, "dependencies_invalid"
		end
		return Delivery.create(config, deps), nil
	end

	function MailService.hub(depsValue: HubDependencies<P, Surface>): (Hub?, string?)
		local deps = depsValue
		if
			type(deps) ~= "table"
			or type(deps.inbox) ~= "table"
			or not Economy.callable(deps.inbox.list, deps.playerFor, deps.account, deps.itemFor, deps.newId)
			or not Value.finite(deps.returnWindowSec)
		then
			return nil, "dependencies_invalid"
		end
		local inbox = deps.inbox
		local service, reason = MailService.create({
			profiles = deps.profiles,
			envelopes = inbox.envelopes,
			contextFor = deps.contextFor,
			identity = deps.identity,
			resolveRecipient = deps.resolveRecipient,
			tradeable = deps.tradeable,
			allowed = deps.allowed,
			reserveInbox = inbox.reserve,
			releaseInbox = inbox.release,
			releaseRecipientInbox = inbox.releaseRecipient,
			clock = deps.clock,
			ttlSec = deps.ttlSec,
			requireSessions = deps.requireSessions,
		})
		if service == nil then
			return nil, reason
		end
		local mail: Service = service
		local views: { [number]: HubInbox } = {}
		local contexts: { [number]: Context } = {}
		local busy: { [number]: boolean } = {}
		local rates: RateWindow.Rates = {}
		local recipients: { [number]: { HubRecipient } } = {}

		local function current(userId: number, context: Context?): boolean
			return context ~= nil and deps.contextFor(userId) == context
		end

		local letters = Letters.create(config, deps, mail, lettersPerLoad)

		local function load(userId: number, touched: string?, sweep: boolean): HubInbox
			if busy[userId] then
				return { ok = false, pending = true, reason = "mail_busy" }
			end
			local context = deps.contextFor(userId)
			if context == nil then
				return { ok = false, reason = "session_unavailable" }
			end
			busy[userId] = true
			local ran, received = pcall(letters.read, userId, context, touched, sweep)
			busy[userId] = nil
			if not current(userId, context) then
				return { ok = false, reason = "session_replaced" }
			end
			local page: HubInbox = if ran then received else { ok = false, reason = "inbox_unavailable" }
			local previous = views[userId]
			local view: HubInbox = {
				ok = page.ok,
				reason = page.reason,
				rows = page.rows,
				used = page.used,
				remaining = page.remaining,
				reply = if previous ~= nil and contexts[userId] == context then previous.reply else nil,
			}
			views[userId], contexts[userId] = view, context
			return view
		end

		local function projection(userId: number): HubView?
			local context = deps.contextFor(userId)
			if context == nil then
				return nil
			end
			if contexts[userId] ~= context then
				recipients[userId] = nil
				load(userId, nil, false)
			end
			local profile = config.profileFor(deps.profiles, deps.contextFor, userId)
			if profile == nil or not current(userId, context) then
				return nil
			end
			local account = deps.account(profile)
			local view: HubInbox = views[userId] or { ok = false }
			return {
				available = view.ok == true,
				rows = view.rows or {},
				used = view.used or 0,
				remaining = view.remaining or 0,
				reply = view.reply or false,
				coin = account.coin,
				items = HubSession.owned(
					userId,
					profile,
					account.inventory,
					deps.itemFor,
					deps.tradeable,
					deps.unboundCount
				),
				requestId = deps.newId(),
				maxEntries = config.maxPointers,
				recipients = recipients[userId] or {},
			}
		end

		local function dispatch(player: unknown, userId: number, context: Context, command: Value.Raw): Result
			local kind = command.kind
			if kind == "lookup" then
				local resolve = deps.recipients
				local rows = if resolve ~= nil then resolve(command.characterName, userId) else nil
				if not current(userId, context) then
					return refused("session_replaced")
				end
				local list: { HubRecipient } = rows or {}
				recipients[userId] = list
				local found = #list > 0
				return { ok = found, reason = if found then nil else "recipient_invalid" }
			elseif kind == "refresh" then
				local loaded = load(userId, nil, true)
				return { ok = loaded.ok, pending = loaded.pending, reason = loaded.reason }
			elseif kind == "send" then
				local request = table.clone(command)
				request.kind = nil
				return mail.send(player, request)
			end
			local id = command.id
			if type(id) ~= "string" then
				return refused("request_invalid")
			elseif kind == "claim" then
				return mail.claim(player, id)
			elseif kind == "return" then
				return mail.returnMail(player, id)
			elseif kind == "retry" then
				local status = mail.status(player, id)
				return if status.ok then mail.recover(id, userId, context) else status
			end
			return refused("request_invalid")
		end

		local function intent(player: unknown, raw: unknown): Result
			local command = if type(raw) == "table" and getmetatable(raw) == nil then Value.raw(raw) else nil
			local userId = Economy.actor(deps.identity or config.identity, player, config.maxUserId)
			if userId == nil or command == nil then
				return refused("session_unavailable")
			end
			local context = deps.contextFor(userId)
			if context == nil or deps.playerFor(userId) ~= player then
				return refused("session_unavailable")
			end
			local now = deps.clock()
			local rate = rates[userId]
			if rate == nil or now - rate.since >= RATE_WINDOW then
				rate = { since = now, count = 0 }
				rates[userId] = rate
			end
			if rate.count >= RATE_LIMIT or busy[userId] then
				return refused("mail_busy")
			end
			rate.count += 1
			local fields = if command.kind == "send"
				then SEND_FIELDS
				elseif command.kind == "lookup" then LOOKUP_FIELDS
				else OPEN_FIELDS
			if Value.record(command, fields) == nil then
				return refused("request_invalid")
			end
			local ran, received = pcall(dispatch, player, userId, context, command)
			local result = if ran then received else refused("mail_unavailable", true)
			if not current(userId, context) then
				return refused("session_replaced")
			end
			local reply: HubReply = {
				ok = result.ok,
				pending = result.pending,
				reason = result.reason,
				action = command.kind,
				envelope = result.envelope,
				outcomes = result.outcomes,
			}
			local loadedAlready = command.kind == "refresh"
				or (command.kind == "lookup" and views[userId] ~= nil and contexts[userId] == context)
			if not loadedAlready then
				local touched = if type(command.id) == "string"
					then command.id
					elseif reply.envelope ~= nil then reply.envelope.id
					else nil
				load(userId, touched, false)
			end
			local view = views[userId]
			if current(userId, context) and view ~= nil then
				view.reply = reply
			end
			return reply
		end

		local hub: Hub = {
			projection = projection,
			intent = intent,
			refresh = function(userId: number): HubInbox
				return load(userId, nil, true)
			end,
			forget = function(userId: number)
				letters.forget(userId)
				views[userId], contexts[userId], rates[userId], recipients[userId] = nil, nil, nil, nil
			end,
		}
		return table.freeze(hub), nil
	end

	function MailService.inbox(deps: InboxDependencies): (Inbox?, string?)
		if
			type(deps) ~= "table"
			or type(deps.envelopeKey) ~= "function"
			or type(deps.indexKey) ~= "function"
			or Value.whole(deps.limit, 1, config.maxPointers) == nil
		then
			return nil, "dependencies_invalid"
		end
		return Inboxes.create(config.core, config.envelopeKey(""), deps)
	end

	MailService.RATE_LIMIT = RATE_LIMIT

	return table.freeze(MailService)
end

return table.freeze({ configure = configure })
