--!strict

local Economy = require("./economy-host")
local Fields = require("../../core/internal/fields")
local Ledger = require("./mail-ledger")
local Mail = require("../../core/mail/mailbox")
local RateWindow = require("../../core/internal/rate-window")
local Transfer = require("../profile-transfer")
local Value = require("../../kernel/value")

type Envelope = Ledger.Envelope
type Context = Ledger.Context
type Result = Ledger.Result
type Release = (number, string, Envelope) -> boolean
export type Service = {
	read send: (unknown, unknown) -> Result,
	read claim: (unknown, string) -> Result,
	read returnMail: (unknown, string) -> Result,
	read expire: (string) -> Result,
	read recover: (string, number?, Context?) -> Result,
	read admit: (number, { [string]: boolean }?) -> Result,
	read status: (unknown, string) -> Result,
}

local REQUEST_FIELDS = Fields.set("requestId", "recipientId", "recipientCharacterId", "attachments")
local TERMINAL = Fields.set("claimed", "returned", "cancelled")

local sameSession, characterOf = Transfer.sameSession, Ledger.characterOf

local function refused(reason: string?, pending: boolean?): Result
	return { ok = false, pending = pending, reason = reason }
end

local function stuck(reason: string, envelope: Envelope?): Result
	return { ok = false, pending = true, reason = reason, envelope = envelope }
end

local function same(envelope: Envelope, senderId: number, recipientId: number, attachments: Mail.Attachments): boolean
	return envelope.senderId == senderId
		and envelope.recipientId == recipientId
		and Economy.sameGoods(attachments, envelope.attachments)
end

local function create<P, Surface>(config: Ledger.Config<P, Surface>, deps: Ledger.Dependencies<P, Surface>): Service
	local core = config.core
	local ledger = Ledger.create(config, deps)
	local profileFor, commit, advance = ledger.profileFor, ledger.commit, ledger.advance
	local inFlight: { [string]: boolean } = {}

	local function now(): number
		return deps.clock()
	end
	local rate = RateWindow.create({}, now, config.rateWindowSec, config.rateLimit)

	local function actorOf(player: unknown): number?
		return Economy.actor(deps.identity or config.identity, player, config.maxUserId)
	end

	local function release(port: Release, envelope: Envelope): boolean
		local ok, released = pcall(port, envelope.recipientId, envelope.id, envelope)
		return ok and released == true
	end

	local function opened(id: string): (Envelope?, Result?)
		local envelope, readable = ledger.read(id)
		return envelope, if readable then nil else refused("envelope_unavailable", true)
	end

	local function letter(id: string, participant: number?): (Envelope?, Result)
		if type(id) ~= "string" or #id > config.idLimit then
			return nil, refused("request_invalid")
		end
		local envelope, refusal = opened(id)
		local hidden = envelope ~= nil
			and participant ~= nil
			and participant ~= envelope.senderId
			and participant ~= envelope.recipientId
		return if hidden then nil else envelope, refusal or refused("mail_unknown")
	end

	local function hold(envelope: Envelope, context: Context?): (Envelope?, Result)
		local id = envelope.id
		local held = commit(envelope.senderId, envelope, "hold", context, function(profile): (P?, string?)
			for _, stack in envelope.attachments.items do
				if not deps.tradeable(envelope.senderId, profile, stack.itemId, stack.count) then
					return nil, "item_bound"
				end
			end
			local debited, reason = core.debit(profile, envelope.attachments)
			if debited == nil then
				return nil, reason
			end
			return ledger.withPointer(debited, envelope, "hold")
		end)
		if held.ok then
			return advance(id, "in_transit", "dispatch"), stuck("dispatch_pending")
		end
		local cancelled = if held.outcome == "rejected" then advance(id, "cancelled", "cancel") else nil
		if cancelled == nil then
			return nil, stuck("hold_pending", envelope)
		end
		local released = release(deps.releaseInbox, cancelled)
		return nil, { ok = false, pending = not released, reason = "hold_rejected", envelope = cancelled }
	end

	local function decided(envelope: Envelope): Envelope?
		if deps.clock() >= envelope.expiresAt then
			return advance(envelope.id, "expired", "expire", now)
		end
		local pointers = ledger.pointersOf((profileFor(envelope.recipientId)))
		local pointer = if pointers ~= nil then pointers[envelope.id] else nil
		if type(pointer) == "table" and pointer.intent == "claim" then
			return advance(envelope.id, "claiming", "claim", now)
		end
		return envelope
	end

	local function deliver(envelope: Envelope, claiming: boolean, context: Context?): (Envelope?, Result)
		local userId = if claiming then envelope.recipientId else envelope.senderId
		local marker = if claiming then "claim" else "return"
		local credited = commit(userId, envelope, marker, context, function(profile): (P?, string?)
			return core.credit(profile, envelope.attachments)
		end)
		if not credited.ok then
			return nil, stuck("delivery_pending", envelope)
		end
		local phase, action = if claiming then "claimed" else "returned", if claiming then "deliver" else "restore"
		return advance(envelope.id, phase, action), stuck("resolution_pending")
	end

	local function recoverInner(id: string, callerId: number?, callerContext: Context?): Result
		local senderId = config.senderId(id)
		local senderContext = if senderId ~= nil then deps.contextFor(senderId) else nil
		local observed, refusal = opened(id)
		if observed == nil then
			return refusal or refused("mail_unknown")
		end
		local envelope: Envelope = observed
		local contexts =
			{ [envelope.senderId] = senderContext, [envelope.recipientId] = deps.contextFor(envelope.recipientId) }
		if callerId ~= nil then
			contexts[callerId] = callerContext
		end
		local function clear(userId: number): boolean
			return ledger.clearPointer(userId, envelope, contexts[userId])
		end
		if deps.requireSessions then
			local latest = ledger.read(id)
			if latest == nil then
				return stuck("envelope_unavailable")
			end
			for userId, context in contexts do
				if not sameSession(context, deps.contextFor(userId)) then
					return stuck("session_replaced", latest)
				end
			end
			envelope = latest
		end
		if envelope.phase == "prepared" then
			local dispatched, pending = hold(envelope, contexts[envelope.senderId])
			if dispatched == nil then
				return pending
			end
			envelope = dispatched
		end
		if envelope.phase == "in_transit" then
			local current = decided(envelope)
			if current == nil then
				return stuck("decision_pending")
			end
			envelope = current
		end
		if envelope.phase == "expired" then
			local port = if type(deps.releaseRecipientInbox) == "function"
				then deps.releaseRecipientInbox
				else deps.releaseInbox
			if not release(port, envelope) then
				return stuck("inbox_release_pending", envelope)
			end
			if not clear(envelope.recipientId) then
				return stuck("pointer_clear_pending", envelope)
			end
			return { ok = true, pending = false, envelope = envelope }
		end
		local claiming = envelope.phase == "claiming"
		if claiming or envelope.phase == "returning" then
			local context = contexts[if claiming then envelope.recipientId else envelope.senderId]
			local resolved, pending = deliver(envelope, claiming, context)
			if resolved == nil then
				return pending
			end
			envelope = resolved
		end
		if TERMINAL[envelope.phase] then
			if not release(deps.releaseInbox, envelope) then
				return stuck("inbox_release_pending", envelope)
			end
			local senderCleared, recipientCleared = clear(envelope.senderId), clear(envelope.recipientId)
			if not senderCleared or not recipientCleared then
				return stuck("pointer_clear_pending", envelope)
			end
		end
		return { ok = true, pending = false, envelope = envelope }
	end

	local function recover(id: string, callerId: number?, callerContext: Context?): Result
		if inFlight[id] then
			return refused("mail_busy", true)
		end
		inFlight[id] = true
		local ran, result = pcall(recoverInner, id, callerId, callerContext)
		inFlight[id] = nil
		return if ran then result else refused("mail_unavailable", true)
	end

	local function reserve(prepared: Envelope): Result?
		local reserved, available, reason = pcall(deps.reserveInbox, prepared.recipientId, prepared.id, prepared)
		if reserved and available == true then
			return nil
		elseif reason == "request_conflict" then
			return refused("request_conflict")
		end
		local cancelled = ledger.write(prepared.id, "cancelled", function(current: Envelope?): Envelope?
			return if current == nil then core.advance(prepared, "cancel") else nil
		end)
		return refused("inbox_full", cancelled == nil or not release(deps.releaseInbox, cancelled))
	end

	local function send(player: unknown, request: unknown): Result
		local senderId = actorOf(player)
		if senderId == nil or not rate(senderId) then
			return refused("rate_or_actor_invalid")
		end
		local senderContext = deps.contextFor(senderId)
		local raw = Value.record(request, REQUEST_FIELDS)
		if raw == nil then
			return refused("request_invalid")
		end
		local recipientId, characterId = Value.whole(raw.recipientId, 1, config.maxUserId), raw.recipientCharacterId
		local id, attachments = core.id(senderId, raw.requestId), core.attachments(raw.attachments)
		if id == nil or recipientId == nil or recipientId == senderId or attachments == nil then
			return refused("request_invalid")
		end
		local existing, refusal = opened(id)
		if refusal ~= nil then
			return refusal
		end
		if existing ~= nil then
			if
				not same(existing, senderId, recipientId, attachments)
				or (
					deps.requireSessions
					and (
						senderContext == nil
						or existing.senderCharacterId ~= senderContext.characterId
						or existing.recipientCharacterId ~= characterId
					)
				)
			then
				return refused("request_conflict")
			end
			return recover(id, senderId, senderContext)
		end
		local profile = profileFor(senderId)
		if
			profile == nil
			or not deps.allowed(senderId, recipientId)
			or deps.resolveRecipient(recipientId, characterId, senderId) ~= true
		then
			return refused("mail_unavailable")
		end
		local debited, reason = core.debit(profile, attachments)
		if debited == nil then
			return refused(reason)
		end
		for _, stack in attachments.items do
			if not deps.tradeable(senderId, profile, stack.itemId, stack.count) then
				return refused("item_bound")
			end
		end
		local prepared = core.prepare(id, senderId, recipientId, attachments, deps.clock(), deps.ttlSec)
		if prepared == nil then
			return refused("mail_invalid")
		end
		if deps.requireSessions then
			if senderContext == nil or not sameSession(senderContext, deps.contextFor(senderId)) then
				return refused("session_replaced")
			end
			prepared.senderCharacterId = senderContext.characterId
			if type(characterId) ~= "string" then
				return refused("recipient_invalid")
			end
			prepared.recipientCharacterId = characterId
			if not core.valid(prepared) then
				return refused("recipient_invalid")
			end
		end
		local unreserved = reserve(prepared)
		if unreserved ~= nil then
			return unreserved
		end
		local created = ledger.write(id, "prepared", function(current: Envelope?): Envelope?
			return if current == nil then prepared else nil
		end)
		if created == nil then
			local after, confirmed = ledger.read(id)
			if confirmed and after == nil and release(deps.releaseInbox, prepared) then
				return refused("prepare_failed")
			end
			return refused("prepare_pending", true)
		end
		if not same(created, senderId, recipientId, attachments) then
			return refused("request_conflict")
		end
		return recover(id, senderId, senderContext)
	end

	local function authorized(player: unknown, id: string): (Envelope?, Result, number, Context?)
		local userId = actorOf(player)
		if userId == nil then
			return nil, refused("request_invalid"), 0, nil
		end
		local context = deps.contextFor(userId)
		local envelope, refusal = letter(id, userId)
		if
			envelope ~= nil
			and deps.requireSessions
			and (
				context == nil
				or not sameSession(context, deps.contextFor(userId))
				or context.characterId ~= characterOf(envelope, userId)
			)
		then
			return nil, refused("session_replaced"), userId, context
		end
		return envelope, refusal, userId, context
	end

	local function claim(player: unknown, id: string): Result
		local envelope, refusal, userId, context = authorized(player, id)
		if envelope == nil then
			return refusal
		end
		if userId ~= envelope.recipientId or deps.clock() >= envelope.expiresAt then
			return refused("claim_unavailable")
		end
		if envelope.phase == "claiming" then
			return recover(id, userId, context)
		end
		if envelope.phase ~= "in_transit" then
			return refused("mail_decided")
		end
		local accepted = commit(userId, envelope, "accept", context, function(profile): (P?, string?)
			return ledger.withPointer(profile, envelope, "claim")
		end)
		if not accepted.ok then
			return refused("accept_pending", true)
		end
		if advance(id, "claiming", "claim") == nil then
			return refused("decision_pending", true)
		end
		return recover(id, userId, context)
	end

	local function returnMail(player: unknown, id: string): Result
		local envelope, refusal, userId, context = authorized(player, id)
		if envelope == nil then
			return refusal
		end
		if envelope.phase ~= "returning" then
			local declining = envelope.phase == "in_transit" and userId == envelope.recipientId
			local reclaiming = envelope.phase == "expired" and userId == envelope.senderId
			if not declining and not reclaiming then
				return refused(if envelope.phase == "in_transit" then "return_unavailable" else "mail_decided")
			end
			if advance(id, "returning", "return") == nil then
				return refused("decision_pending", true)
			end
		end
		return recover(id, userId, context)
	end

	local function expire(id: string): Result
		local envelope, refusal = letter(id)
		if envelope == nil then
			return refusal
		end
		if deps.clock() < envelope.expiresAt then
			return refused("not_expired")
		end
		if envelope.phase == "in_transit" and advance(id, "expired", "expire", now) == nil then
			return refused("decision_pending", true)
		end
		return recover(id)
	end

	local function status(player: unknown, id: string): Result
		local userId = actorOf(player)
		if userId == nil then
			return refused("request_invalid")
		end
		local envelope, refusal = letter(id, userId)
		return if envelope ~= nil then { ok = true, envelope = envelope } else refusal
	end

	local function admit(userId: number, only: { [string]: boolean }?): Result
		local context = deps.contextFor(userId)
		local profile = profileFor(userId)
		if profile == nil then
			return refused("session_unavailable", true)
		end
		local pointers = config.pointers(profile) or {}
		if type(pointers) ~= "table" then
			return refused("pending_mail_invalid", true)
		end
		local outcomes: { [string]: Result } = {}
		for id, pointer in pointers do
			if only ~= nil and only[id] ~= true then
				continue
			end
			if
				type(id) ~= "string"
				or type(pointer) ~= "table"
				or pointer.id ~= id
				or not core.valid(pointer.envelope)
				or pointer.envelope.id ~= id
				or (pointer.intent ~= "hold" and pointer.intent ~= "claim")
				or (pointer.intent == "hold" and pointer.envelope.senderId ~= userId)
				or (pointer.intent == "claim" and pointer.envelope.recipientId ~= userId)
			then
				return refused("pending_mail_invalid", true)
			end
			outcomes[id] = recover(id, userId, context)
		end
		return { ok = true, outcomes = outcomes }
	end

	return table.freeze({
		send = send,
		claim = claim,
		returnMail = returnMail,
		expire = expire,
		recover = recover,
		admit = admit,
		status = status,
	})
end

return table.freeze({ refused = refused, create = create })
