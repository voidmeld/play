--!strict

local Economy = require("../../../../tools/fixtures/economy")
local Mail = require("../../mail")
local MailHost = require("../../../../tools/fixtures/mail-host")
local Mailbox = require("../../../core/mail/mailbox")
local Records = require("../../social-records")
local Result = require("../../../kernel/result")
local Spec = require("../../../../tools/fixtures/spec")
local Store = require("../../../../tools/fixtures/persistence/store")
local Transfer = require("../../profile-transfer")
local Value = require("../../../kernel/value")

export type Profile = MailHost.Profile
export type World = {
	now: number,
	profiles: { [number]: Profile },
	contexts: { [number]: Mail.Context },
	online: { [number]: boolean? },
	subjects: { [number]: { UserId: number } },
	values: { [string]: unknown },
	failProfile: boolean,
	failEnvelope: boolean,
	failRead: boolean,
	reads: { string },
	named: number,
	rejectPrepare: boolean,
	ambiguous: boolean,
	blocked: boolean,
	point: ((string, unknown) -> ())?,
	onRead: ((string, unknown) -> ())?,
	names: { [number]: string },
	lookups: { [string]: { Mail.HubRecipient } },
	sequence: number,
	inbox: Mail.Inbox,
	hub: Mail.Hub,
}

local TTL = 200
local WINDOW = 300
local LIMIT = 6
local FULL = 40

local FAILED: Mail.Result = { ok = false }
local UNREAD: Mail.Outcome = { ok = false, value = nil }
local UNSET_INBOX: Mail.Inbox = {
	envelopes = { getOutcome = Spec.always(UNREAD), updateOutcome = Spec.always(UNREAD) },
	reserve = function(): (boolean, string?)
		return false, nil
	end,
	release = Spec.always(false),
	list = function(): Mail.InboxList
		return { ok = false }
	end,
}
local UNSET_HUB: Mail.Hub = {
	projection = Spec.none,
	intent = Spec.always(FAILED),
	refresh = function(): Mail.HubInbox
		return { ok = false }
	end,
	forget = function() end,
}

local core, host = MailHost.configure(FULL, 12)

local function record(
	profiles: { [number]: Profile },
	context: Mail.Context,
	id: string,
	effect: Mail.Effect<Profile>
): Transfer.Result
	local profile = profiles[context.userId]
	if profile == nil or (profile.characterId ~= nil and profile.characterId ~= context.characterId) then
		return { ok = false, outcome = "rejected", reason = "no_profile" }
	end
	local recorded = table.clone(profile.recorded)
	return Economy.commit(recorded, id, profile, effect, function(updated: Profile)
		local installed = MailHost.copy(updated)
		installed.recorded = recorded
		profiles[context.userId] = installed
	end)
end

type Faults = { readBlocked: boolean, ambiguous: boolean, read onEnvelopeWrite: ((Mail.Envelope) -> ())? }

local function memory(envelopes: { [string]: Mail.Envelope }, faults: Faults)
	return {
		getOutcome = function(key: string): Mail.Outcome
			return if faults.readBlocked then UNREAD else { ok = true, value = envelopes[key] }
		end,
		updateOutcome = function(key: string, apply: (Mail.Envelope?) -> Mail.Envelope?): Mail.Outcome
			local envelope = apply(envelopes[key])
			if envelope == nil then
				return UNREAD
			end
			envelopes[key] = envelope
			local hook = faults.onEnvelopeWrite
			if hook ~= nil then
				hook(envelope)
			end
			if faults.ambiguous then
				faults.ambiguous = false
				return UNREAD
			end
			return { ok = true, value = envelope }
		end,
	}
end

local function commit(w: World, context: Mail.Context, id: string, effect: Mail.Effect<Profile>): Transfer.Result
	local profile = w.profiles[context.userId]
	if w.failProfile and profile ~= nil and not profile.recorded[id] then
		return { ok = false, outcome = "not_durable", reason = "save_failed" }
	end
	local result = record(w.profiles, context, id, effect)
	local hook = w.point
	if hook ~= nil and result.outcome == "committed" then
		hook("profile", w.profiles[context.userId])
	end
	return result
end

local function contextFor(userId: number, characterId: string, revision: number): Mail.Context
	return Spec.context(userId, characterId, "acquisition-" .. revision, revision, "session-" .. revision)
end

local function storeFor(w: World): Records.Store
	local scene = Store.new(function(): number
		return w.now
	end, nil, w.values)
	return {
		read = function(key: string): Result.Result<unknown>
			table.insert(w.reads, key)
			if w.failRead and string.sub(key, 1, 9) == "envelope/" then
				return Result.fail("retry_exhausted")
			end
			local result = scene.store.read(key)
			local hook = w.onRead
			if hook ~= nil and result.ok then
				hook(key, result.value)
			end
			return result
		end,
		update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
			if w.failEnvelope then
				return Result.fail("store_unavailable")
			end
			local written = scene.store.update(key, function(raw: unknown): unknown
				local value = transform(raw)
				local fields = Value.raw(value)
				if w.rejectPrepare and fields ~= nil and fields.phase == "prepared" then
					return nil
				end
				return value
			end)
			local hook = w.point
			if hook ~= nil and written.ok then
				hook("mail", written.value)
			end
			local fields = if written.ok then Value.raw(written.value) else nil
			if w.ambiguous and fields ~= nil and fields.phase == "prepared" then
				w.ambiguous = false
				return Result.fail("reply_lost")
			end
			return written
		end,
	}
end

local function hubFor(w: World): Mail.Hub
	return assert(host.hub({
		profiles = {
			profiles = w.profiles,
			commit = function(context: Mail.Context, id: string, effect: Mail.Effect<Profile>): Transfer.Result
				return commit(w, context, id, effect)
			end,
		},
		inbox = w.inbox,
		requireSessions = true,
		contextFor = function(userId: number): Mail.Context?
			return if w.online[userId] then w.contexts[userId] else nil
		end,
		playerFor = function(userId: number): unknown
			return if w.online[userId] then w.subjects[userId] else nil
		end,
		resolveRecipient = function(userId: number, characterId: unknown, _sender: number): unknown
			return w.contexts[userId] ~= nil and w.contexts[userId].characterId == characterId
		end,
		recipients = function(name: unknown, _sender: number): { Mail.HubRecipient }?
			return if type(name) == "string" then w.lookups[name] else nil
		end,
		characterName = function(userId: number, characterId: string): string?
			w.named += 1
			local context = w.contexts[userId]
			return if context ~= nil and context.characterId == characterId then w.names[userId] else nil
		end,
		allowed = function(_sender: number, _recipient: number): boolean
			return not w.blocked
		end,
		tradeable = function(_userId: number, profile: Profile, itemId: string, count: number): boolean
			return itemId ~= "bound" and (profile.inventory[itemId] or 0) - (profile.bound[itemId] or 0) >= count
		end,
		account = function(profile: Profile): Mail.HubAccount
			return { coin = profile.coin, inventory = profile.inventory }
		end,
		unboundCount = function(profile: Profile, itemId: string): number
			return (profile.inventory[itemId] or 0) - (profile.bound[itemId] or 0)
		end,
		itemFor = function(id: string): { read label: string }?
			return if id == "ore" then { label = "Ore" } elseif id == "wood" then { label = "Wood" } else nil
		end,
		clock = function(): number
			return w.now
		end,
		ttlSec = TTL,
		newId = function(): string
			w.sequence += 1
			return "request-" .. w.sequence
		end,
		returnWindowSec = WINDOW,
	}))
end

local function world(limit: number?): World
	local w: World = {
		now = 1000,
		profiles = {
			[11] = MailHost.profile(100, { ore = 3 }, "character-11"),
			[20] = MailHost.profile(50, { wood = 2 }, "character-20"),
		},
		contexts = { [11] = contextFor(11, "character-11", 1), [20] = contextFor(20, "character-20", 1) },
		online = { [11] = true },
		subjects = { [11] = { UserId = 11 }, [20] = { UserId = 20 } },
		values = {},
		failProfile = false,
		failEnvelope = false,
		failRead = false,
		reads = {},
		named = 0,
		rejectPrepare = false,
		ambiguous = false,
		blocked = false,
		names = { [11] = "Alden", [20] = "Bryn" },
		lookups = { Bryn = { { userId = 20, characterId = "character-20", displayName = "Bryn" } } },
		sequence = 0,
		inbox = UNSET_INBOX,
		hub = UNSET_HUB,
	}
	w.inbox = assert(host.inbox({
		store = storeFor(w),
		envelopeKey = function(id: string): string
			return "envelope/" .. id
		end,
		indexKey = function(userId: number): string
			return "index/" .. userId
		end,
		limit = limit or LIMIT,
	}))
	w.hub = hubFor(w)
	return w
end

local function prepared(w: World, id: string, coin: number, items: { Mailbox.Stack }?): Mail.Envelope
	local built = assert(core.prepare(id, 11, 20, { coin = coin, items = items or {} }, w.now, TTL))
	built.senderCharacterId, built.recipientCharacterId = "character-11", "character-20"
	return built
end

local function letterId(index: number): string
	return ("11:letter-%02d"):format(index)
end

local function full(): World
	local w = world(FULL)
	w.online[20] = true
	for index = 1, FULL do
		local id = letterId(index)
		local built = prepared(w, id, 1)
		assert((w.inbox.reserve(20, id, built)))
		local sent = w.inbox.envelopes.updateOutcome("mail:" .. id, function(_found: Mail.Envelope?): Mail.Envelope?
			return core.advance(built, "dispatch")
		end)
		assert(sent.ok, sent.reason)
		w.profiles[11].pending[id] = { id = id, envelope = built, intent = "hold" }
	end
	table.clear(w.reads)
	return w
end

return table.freeze({
	LIMIT = LIMIT,
	TTL = TTL,
	WINDOW = WINDOW,
	FULL = FULL,
	core = core,
	record = record,
	memory = memory,
	contextFor = contextFor,
	hubFor = hubFor,
	world = world,
	prepared = prepared,
	letterId = letterId,
	full = full,
})
