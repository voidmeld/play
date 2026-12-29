--!strict

local Bdd = require("@verify/src/bdd")
local Mail = require("./mail")
local MailHost = require("../../tools/fixtures/mail-host")
local Mailbox = require("../core/mail/mailbox")
local Records = require("./social-records")
local Result = require("../kernel/result")
local Scene = require("../../tools/fixtures/persistence/store")
local Spec = require("../../tools/fixtures/spec")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Profile = MailHost.Profile
type Subject = { UserId: number }
type World = {
	now: number,
	profiles: { [number]: Profile },
	contexts: { [number]: Mail.Context },
	online: { [number]: boolean? },
	subjects: { [number]: Subject },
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
local PAGE = 8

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

local function commit(w: World, context: Mail.Context, id: string, effect: Mail.Effect<Profile>): Transfer.Result
	local profile = w.profiles[context.userId]
	if profile == nil or profile.characterId ~= context.characterId then
		return { ok = false, outcome = "rejected", reason = "no_profile" }
	end
	if profile.recorded[id] then
		return { ok = true, outcome = "replayed" }
	end
	if w.failProfile then
		return { ok = false, outcome = "not_durable", reason = "save_failed" }
	end
	local updated, reason = effect(profile)
	if updated == nil then
		return { ok = false, outcome = "rejected", reason = reason }
	end
	updated = MailHost.copy(updated)
	updated.recorded[id] = true
	w.profiles[context.userId] = updated
	local hook = w.point
	if hook ~= nil then
		hook("profile", updated)
	end
	return { ok = true, outcome = "committed" }
end

local function contextFor(userId: number, characterId: string, revision: number): Mail.Context
	return Spec.context(userId, characterId, "acquisition-" .. revision, revision, "session-" .. revision)
end

local function storeFor(w: World): Records.Store
	local scene = Scene.new(function(): number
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
		point = nil,
		onRead = nil,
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

local function send(w: World, requestId: string, coin: number?, items: { Mailbox.Stack }?): Mail.Result
	return w.hub.intent(w.subjects[11], {
		kind = "send",
		requestId = requestId,
		recipientId = 20,
		recipientCharacterId = "character-20",
		attachments = { coin = coin or 8, items = items or { { itemId = "ore", count = 1 } } },
	})
end

local function act(w: World, userId: number, kind: string, id: unknown): Mail.Result
	return w.hub.intent(w.subjects[userId], { kind = kind, id = id })
end

local function lookup(w: World, userId: number, characterName: string): Mail.Result
	return w.hub.intent(w.subjects[userId], { kind = "lookup", characterName = characterName })
end

local function panel(w: World, userId: number): Mail.HubView
	return assert(w.hub.projection(userId))
end

local function replace(w: World, userId: number)
	local previous = w.contexts[userId]
	w.contexts[userId] = contextFor(userId, previous.characterId, previous.leaseRevision + 1)
end

local function rejoin(w: World, userId: number)
	replace(w, userId)
	w.online[userId] = true
	w.hub = hubFor(w)
end

local function envelope(w: World, id: string): Mail.Envelope?
	local found = w.inbox.envelopes.getOutcome("mail:" .. id)
	return if found.ok then core.read(found.value) else nil
end

local function conserved(w: World, id: string): { number }
	local sender, recipient = w.profiles[11], w.profiles[20]
	local held = sender.recorded["mail:" .. id .. ":hold"] == true
	local resolved = sender.recorded["mail:" .. id .. ":return"] == true
		or recipient.recorded["mail:" .. id .. ":claim"] == true
	local found = envelope(w, id)
	local inFlight = found ~= nil and held and not resolved
	return {
		sender.coin + recipient.coin + (if inFlight then 8 else 0),
		(sender.inventory.ore or 0) + (recipient.inventory.ore or 0) + (if inFlight then 1 else 0),
		(sender.inventory.wood or 0) + (recipient.inventory.wood or 0),
	}
end

local function prepared(w: World, id: string, coin: number, items: { Mailbox.Stack }?): Mail.Envelope
	local built = assert(core.prepare(id, 11, 20, { coin = coin, items = items or {} }, w.now, TTL))
	built.senderCharacterId, built.recipientCharacterId = "character-11", "character-20"
	return built
end

local function age(w: World, seconds: number)
	w.now += seconds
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

local function readsOf(w: World, prefix: string): number
	local count = 0
	for _, key in w.reads do
		if string.sub(key, 1, #prefix) == prefix then
			count += 1
		end
	end
	return count
end

local function claimable(view: Mail.HubView): number
	local count = 0
	for _, row in view.rows do
		if row.canClaim then
			count += 1
		end
	end
	return count
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local TOTAL = { 150, 3, 2 }

	describe("mail hub delivery", function()
		it("sends to an offline character, shows it after admission and claims coin and items exactly once", function()
			local w = world()
			expect(send(w, "offline").ok):toBe(true)
			expect(conserved(w, "11:offline")):toEqual(TOTAL)
			Spec.is(send(w, "offline").ok, true, w.profiles[11].coin, 92)
			rejoin(w, 20)
			local view = panel(w, 20)
			Spec.is(view.rows[1].canClaim, true, view.rows[1].incoming, true, view.rows[1].coin, 8)
			expect(act(w, 20, "claim", "11:offline").ok):toBe(true)
			local claimed = w.profiles[20]
			act(w, 20, "claim", "11:offline")
			expect(w.profiles[20]):toBe(claimed)
			expect(panel(w, 20).rows):toEqual({})
			Spec.is(w.profiles[20].coin, 58, w.profiles[20].inventory.ore, 1)
			expect(conserved(w, "11:offline")):toEqual(TOTAL)
			rejoin(w, 11)
			w.hub.projection(11)
			expect(next(w.profiles[11].pending)):toBeNil()
		end)

		it("recovers every send and claim write boundary through a fresh hub and keeps value conserved", function()
			local boundary = 1
			while true do
				local w = world()
				local seen = 0
				w.point = function(_kind: string, value: unknown)
					if value == nil then
						return
					end
					seen += 1
					if seen == boundary then
						w.point = nil
						w.failEnvelope, w.failProfile = true, true
						error("interrupted")
					end
				end
				send(w, "crash")
				w.online[20] = true
				act(w, 20, "claim", "11:crash")
				w.point = nil
				w.failEnvelope, w.failProfile = false, false
				rejoin(w, 11)
				w.hub.projection(11)
				rejoin(w, 20)
				w.hub.projection(20)
				local found = envelope(w, "11:crash")
				if found ~= nil and found.phase == "in_transit" then
					act(w, 20, "claim", "11:crash")
				end
				expect(assert(envelope(w, "11:crash")).phase):toBe("claimed")
				expect(conserved(w, "11:crash")):toEqual(TOTAL)
				local before = { w.profiles[11].coin, w.profiles[20].coin }
				act(w, 20, "retry", "11:crash")
				expect({ w.profiles[11].coin, w.profiles[20].coin }):toEqual(before)
				if seen < boundary then
					break
				end
				boundary += 1
			end
			expect(boundary > 6):toBe(true)
		end)

		it("offers expired mail to the sender only, as a reclaim that stays open past the return window", function()
			local w = world()
			expect(send(w, "keep").ok):toBe(true)
			age(w, TTL + 1)
			w.hub.refresh(11)
			local rows = panel(w, 11).rows
			Spec.is(#rows, 1, rows[1].phase, "expired", rows[1].canReclaim, true)
			Spec.is(rows[1].canClaim, false, rows[1].stored, false)
			w.online[20] = true
			w.hub.refresh(20)
			Spec.is(#panel(w, 20).rows, 0, act(w, 20, "return", "11:keep").ok, false)
			expect(act(w, 20, "claim", "11:keep").ok):toBe(false)
			age(w, WINDOW)
			w.hub.refresh(11)
			expect(panel(w, 11).rows[1].stored):toBe(true)
			expect(conserved(w, "11:keep")):toEqual(TOTAL)
			expect(act(w, 11, "return", "11:keep").ok):toBe(true)
			Spec.is(assert(envelope(w, "11:keep")).phase, "returned", w.profiles[11].coin, 100)
			expect(conserved(w, "11:keep")):toEqual(TOTAL)
		end)

		it("returns expired or declined attachments once and never twice through a retry", function()
			for _, expire in { true, false } do
				local w = world()
				expect(send(w, "return").ok):toBe(true)
				if expire then
					age(w, TTL + 1)
					w.hub.refresh(11)
					expect(act(w, 11, "return", "11:return").ok):toBe(true)
				else
					w.online[20] = true
					expect(act(w, 20, "return", "11:return").ok):toBe(true)
				end
				expect(conserved(w, "11:return")):toEqual(TOTAL)
				expect(w.profiles[11].coin):toBe(100)
				act(w, 11, "retry", "11:return")
				Spec.is(w.profiles[11].coin, 100, w.profiles[11].inventory.ore, 3)
			end
		end)

		it("hides mail addressed to another character on the same account and refuses its claim", function()
			local w = world()
			expect(send(w, "character").ok):toBe(true)
			w.contexts[20] = contextFor(20, "character-20b", 1)
			w.profiles[20] = MailHost.profile(0, {}, "character-20b")
			w.online[20] = true
			expect(panel(w, 20).rows):toEqual({})
			Spec.is(act(w, 20, "claim", "11:character").ok, false, w.profiles[20].coin, 0)
			expect(assert(envelope(w, "11:character")).phase):toBe("in_transit")
		end)

		it("fails closed when the sender's session is replaced during a read or the durable hold", function()
			for _, boundary in { "read", "hold" } do
				local w = world()
				local function interrupt()
					w.onRead, w.point = nil, nil
					replace(w, 11)
				end
				if boundary == "read" then
					w.onRead = interrupt
				else
					w.point = function(kind: string, value: unknown)
						local fields = Value.raw(value)
						if kind == "profile" and fields ~= nil and fields.coin == 92 then
							interrupt()
						end
					end
				end
				expect(send(w, "fence").ok):toBe(false)
				local found = envelope(w, "11:fence")
				expect(found == nil or found.phase ~= "in_transit"):toBe(true)
			end
		end)

		it("resolves a return racing a suspended claim from durable state, without crediting both players", function()
			local w = world()
			expect(send(w, "race").ok):toBe(true)
			w.online[20] = true
			w.onRead = function(_key: string, value: unknown)
				local fields = Value.raw(value)
				if fields ~= nil and fields.phase == "in_transit" then
					w.onRead = nil
					coroutine.yield("claim read")
				end
			end
			local claim = coroutine.create(function()
				return act(w, 20, "claim", "11:race")
			end)
			expect(select(2, coroutine.resume(claim))):toBe("claim read")
			expect(hubFor(w).intent(w.subjects[20], { kind = "return", id = "11:race" }).ok):toBe(true)
			local resumed, reply = coroutine.resume(claim)
			assert(resumed, reply)
			w.hub.refresh(20)
			Spec.is(assert(envelope(w, "11:race")).phase, "returned", w.profiles[20].coin, 50)
			expect(next(w.profiles[20].pending)):toBeNil()
			expect(conserved(w, "11:race")):toEqual(TOTAL)
		end)

		it("refuses bound, unaffordable and policy-blocked sends without moving value", function()
			local w = world()
			w.blocked = true
			expect(send(w, "blocked").ok):toBe(false)
			w.blocked = false
			w.profiles[11].bound = { ore = 3 }
			expect(send(w, "bound").ok):toBe(false)
			w.profiles[11].bound = {}
			expect(send(w, "rich", 101, {}).ok):toBe(false)
			Spec.is(w.profiles[11].coin, 100, w.profiles[11].inventory.ore, 3)
		end)
	end)

	describe("mail hub inbox index", function()
		it("frees index slots after a refused prepared write, reserves each id once and holds the cap", function()
			local w = world()
			w.rejectPrepare = true
			Spec.is(send(w, "prepare").ok, false, next(assert(w.inbox.list(11).entries)), nil)
			expect(next(assert(w.inbox.list(20).entries))):toBeNil()
			w.rejectPrepare = false
			w.ambiguous = true
			expect(send(w, "prepare").ok):toBe(true)
			expect(conserved(w, "11:prepare")):toEqual(TOTAL)
			for index = 1, LIMIT - 1 do
				local built = prepared(w, "11:cap" .. index, 1)
				expect((w.inbox.reserve(20, built.id, built))):toBe(true)
				expect((w.inbox.reserve(20, built.id, built))):toBe(true)
			end
			local extra = prepared(w, "11:extra", 1)
			expect((w.inbox.reserve(20, extra.id, extra))):toBe(false)
			expect(Spec.count(assert(w.inbox.list(20).entries))):toBe(LIMIT)
			age(w, 1)
			local changed = prepared(w, "11:cap1", 2)
			local reserved, reason = w.inbox.reserve(20, changed.id, changed)
			Spec.is(reserved, false, reason, "request_conflict")
			expect(assert(w.inbox.list(20).entries)["11:cap1"].attachments.coin):toBe(1)
		end)

		it("keeps the original reservation when a changed replay conflicts with it", function()
			local w = world()
			local built = prepared(w, "11:conflict", 8, { { itemId = "ore", count = 1 } })
			expect((w.inbox.reserve(20, built.id, built))):toBe(true)
			expect(send(w, "conflict", 9).reason):toBe("request_conflict")
			expect(assert(envelope(w, "11:conflict")).attachments.coin):toBe(8)
			expect(conserved(w, "11:conflict")):toEqual(TOTAL)
		end)
	end)

	describe("mail hub reads", function()
		it("shows a full mailbox at once and checks one page of letters for each load", function()
			for _, viewer in { 20, 11 } do
				local w = full()
				for page = 1, FULL / PAGE do
					if page > 1 then
						expect(w.hub.refresh(viewer).ok):toBe(true)
					end
					local view = panel(w, viewer)
					expect({ #view.rows, view.used, view.remaining }):toEqual({ FULL, FULL, FULL - page * PAGE })
					expect(claimable(view)):toBe(if viewer == 20 then page * PAGE else 0)
					expect({ readsOf(w, "index/"), readsOf(w, "envelope/") }):toEqual({ page, page * PAGE })
				end
				expect(w.named):toBe(2)
				w.hub.projection(viewer)
				expect(#w.reads):toBe(FULL + FULL / PAGE)
			end
		end)

		it("reads only the letter a command names, nothing for a lookup and one page for a refresh", function()
			local w = full()
			w.hub.projection(20)
			table.clear(w.reads)
			local id = letterId(7)
			expect(act(w, 20, "claim", id).ok):toBe(true)
			Spec.is(w.profiles[20].coin, 51, readsOf(w, "index/"), 1)
			local named = readsOf(w, "envelope/mail:" .. id)
			expect(readsOf(w, "envelope/") - named <= PAGE):toBe(true)
			local view = panel(w, 20)
			expect({ #view.rows, view.used }):toEqual({ FULL - 1, FULL - 1 })
			table.clear(w.reads)
			expect(lookup(w, 20, "Bryn").ok):toBe(true)
			expect(w.reads):toEqual({})
			expect(act(w, 20, "refresh").ok):toBe(true)
			expect({ readsOf(w, "index/"), readsOf(w, "envelope/") }):toEqual({ 1, PAGE })
		end)

		it("stops at the first failed letter read, keeps every row and goes on when reads return", function()
			local w = full()
			w.hub.projection(20)
			w.failRead = true
			table.clear(w.reads)
			expect(w.hub.refresh(20).ok):toBe(true)
			local failed = panel(w, 20)
			expect({ failed.available, #failed.rows, claimable(failed) }):toEqual({ true, FULL, PAGE })
			expect({ readsOf(w, "index/"), readsOf(w, "envelope/") }):toEqual({ 1, 1 })
			w.failRead = false
			lookup(w, 20, "Nobody")
			w.hub.refresh(20)
			expect(panel(w, 20).reply).never:toBe(false)
			expect(claimable(panel(w, 20))):toBe(PAGE * 2)
		end)

		it("finishes an interrupted claim on the first page wherever its letter sorts", function()
			local w = full()
			local id = letterId(FULL)
			local held = assert(assert(w.inbox.list(20).entries)[id])
			w.profiles[20].pending[id] = { id = id, envelope = held, intent = "claim" }
			w.hub.projection(20)
			Spec.is(next(w.profiles[20].pending), nil, readsOf(w, "envelope/mail:" .. id) > 0, true)
			expect({ assert(envelope(w, id)).phase, w.profiles[20].coin }):toEqual({ "claimed", 51 })
		end)

		it("clears the sender's pointers for one page of settled letters at a time", function()
			local w = full()
			for index = 1, FULL do
				local id = letterId(index)
				local settled = w.inbox.envelopes.updateOutcome(
					"mail:" .. id,
					function(found: Mail.Envelope?): Mail.Envelope?
						return core.advance(core.advance(found, "claim"), "deliver")
					end
				)
				local envelope = assert(core.read(settled.value))
				expect(w.inbox.release(20, id, envelope)):toBe(true)
			end
			Spec.is(panel(w, 11).remaining, FULL - PAGE, Spec.count(w.profiles[11].pending), FULL - PAGE)
			for _ = 2, FULL / PAGE do
				w.hub.refresh(11)
			end
			Spec.is(panel(w, 11).remaining, 0, next(w.profiles[11].pending), nil)
		end)

		it("settles an expired letter once and then reads it once for each refresh", function()
			local w = world()
			expect(send(w, "keep").ok):toBe(true)
			age(w, TTL + 1)
			w.hub.refresh(11)
			table.clear(w.reads)
			w.hub.refresh(11)
			expect(w.reads):toEqual({ "index/11", "envelope/mail:11:keep" })
			expect(panel(w, 11).rows[1].canReclaim):toBe(true)
		end)
	end)

	describe("mail hub viewer panel", function()
		it("projects character names, subject, remaining days and attachments, with fallbacks", function()
			local w = world()
			expect(send(w, "named").ok):toBe(true)
			w.online[20] = true
			expect(w.hub.refresh(20).ok):toBe(true)
			local row = panel(w, 20).rows[1]
			Spec.is(row.senderName, "Alden", row.recipientName, "Bryn", row.subject, "Ore")
			expect(row.daysLeft):toBe(1)
			expect(row.items):toEqual({ { itemId = "ore", label = "Ore", count = 1 } })
			w.names = {}
			Spec.is(w.hub.refresh(20).ok, true, panel(w, 20).rows[1].senderName, "Alden")
			rejoin(w, 20)
			local unnamed = panel(w, 20).rows[1]
			Spec.is(unnamed.senderName, "Unknown character", unnamed.recipientName, "Unknown character")
			Spec.is(send(w, "coin", 5, {}).ok, true, w.hub.refresh(20).ok, true)
			expect(panel(w, 20).rows[1].subject):toBe("Coin enclosed")
		end)

		it("lists tradeable unbound stacks with labels, the used count and the latest reply", function()
			local w = world()
			w.profiles[11].inventory = { ore = 3, wood = 1, bound = 1, relic = 1 }
			w.profiles[11].bound = { ore = 1 }
			local view = panel(w, 11)
			expect(view.coin):toBe(100)
			expect(view.items):toEqual({
				{ itemId = "ore", label = "Ore", count = 2 },
				{ itemId = "wood", label = "Wood", count = 1 },
			})
			Spec.is(view.maxEntries, FULL, view.reply, false)
			expect(send(w, "used").ok):toBe(true)
			local after = panel(w, 11)
			expect(after.used):toBe(1)
			expect(after.reply).never:toBe(false)
			expect(after.requestId).never:toBe(view.requestId)
			rejoin(w, 11)
			expect(panel(w, 11).reply):toBe(false)
		end)

		it("looks up recipients by character name and refuses unknown fields without a debit", function()
			local w = world()
			local before = w.profiles[11]
			expect(lookup(w, 11, "Bryn").ok):toBe(true)
			expect(panel(w, 11).recipients):toEqual({
				{ userId = 20, characterId = "character-20", displayName = "Bryn" },
			})
			expect(lookup(w, 11, "Nobody").reason):toBe("recipient_invalid")
			expect(w.hub.intent(w.subjects[11], { kind = "lookup", userId = 20 }).reason):toBe("request_invalid")
			Spec.is(act(w, 11, "claim", 5).reason, "request_invalid", w.profiles[11], before)
		end)

		it("refuses another player's subject, an offline viewer and requests past the rate limit", function()
			local w = world()
			expect(w.hub.intent({ UserId = 11 }, { kind = "refresh" }).reason):toBe("session_unavailable")
			expect(act(w, 20, "refresh").reason):toBe("session_unavailable")
			expect(w.hub.intent(w.subjects[11], "refresh").reason):toBe("session_unavailable")
			expect(w.hub.projection(20)):toBeNil()
			for _ = 1, 12 do
				expect(act(w, 11, "refresh").ok):toBe(true)
			end
			expect(act(w, 11, "refresh").reason):toBe("mail_busy")
			age(w, 60)
			expect(act(w, 11, "refresh").ok):toBe(true)
		end)
	end)
end
