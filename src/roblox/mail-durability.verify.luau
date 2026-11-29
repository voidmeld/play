--!strict

local Bdd = require("@verify/src/bdd")
local Mail = require("./mail")
local Mailbox = require("../core/mail/mailbox")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Profile = {
	coin: number,
	inventory: Mailbox.Inventory,
	pending: { [string]: Mail.Pointer },
	recorded: { [string]: boolean },
}
type Surface = { read world: World }
type World = {
	now: number,
	profiles: { [number]: Profile },
	durable: { [number]: Profile },
	online: { [number]: boolean? },
	known: { [number]: boolean? },
	envelopes: { [string]: Mail.Envelope },
	inbox: { [number]: { [string]: boolean? } },
	failSave: { [number]: boolean? },
	ambiguous: boolean,
	readBlocked: boolean,
	onSave: ((number) -> ())?,
	onEnvelopeWrite: ((Mail.Envelope) -> ())?,
}

local SENDER = { UserId = 11 }
local RECIPIENT = { UserId = 20 }
local STRANGER = { UserId = 30 }

local function copy(profile: Profile): Profile
	return {
		coin = profile.coin,
		inventory = table.clone(profile.inventory),
		pending = table.clone(profile.pending),
		recorded = table.clone(profile.recorded),
	}
end

local core = Mailbox.mailbox({
	maxItems = 8,
	maxCount = 9999,
	maxCoin = 1000000,
	maxUserId = 1000,
	maxTimestamp = 10000000000,
	maxTtl = 31536000,
	itemIdLimit = 32,
	requestIdLimit = 32,
	characterIdLimit = 32,
	maxPointers = 16,
	readAccount = function(profile: Profile): unknown
		return { coin = profile.coin, inventory = profile.inventory }
	end,
	writeAccount = function(profile: Profile, account: Mailbox.Account): Profile
		local updated = copy(profile)
		updated.coin, updated.inventory = account.coin, table.clone(account.inventory)
		return updated
	end,
	capacity = function(_profile: Profile): number
		return 16
	end,
	entries = function(bag: Mailbox.Inventory): number
		local count = 0
		for _ in bag do
			count += 1
		end
		return count
	end,
})

local host = Mail.configure({
	core = core,
	identity = function(subject: unknown): unknown
		local raw = Value.raw(subject)
		return if raw ~= nil then raw.UserId else nil
	end,
	profileFor = function(surface: Surface, resolve: (number) -> Mail.Context?, id: number): (Profile?, Mail.Context?)
		local context = resolve(id)
		return if context ~= nil then surface.world.profiles[id] else nil, context
	end,
	commit = function(
		surface: Surface,
		context: Mail.Context,
		id: string,
		effect: Mail.Effect<Profile>
	): Transfer.Result
		local w = surface.world
		local profile = w.profiles[context.userId]
		if profile == nil then
			return { ok = false, outcome = "rejected", reason = "no_profile" }
		end
		local outcome: Transfer.Outcome = "replayed"
		if not profile.recorded[id] then
			local updated, reason = effect(profile)
			if updated == nil then
				return { ok = false, outcome = "rejected", reason = reason }
			end
			updated = copy(updated)
			updated.recorded[id] = true
			w.profiles[context.userId] = updated
			outcome = "committed"
		end
		if w.failSave[context.userId] then
			return { ok = false, outcome = "not_durable", reason = "save_failed" }
		end
		w.durable[context.userId] = copy(w.profiles[context.userId])
		local hook = w.onSave
		if hook ~= nil then
			hook(context.userId)
		end
		return { ok = true, outcome = outcome }
	end,
	update = function(surface: Surface, context: Mail.Context, apply: (Profile) -> Profile)
		local w = surface.world
		w.profiles[context.userId] = apply(w.profiles[context.userId])
	end,
	characterId = function(_profile: Profile): string?
		return nil
	end,
	pointers = function(profile: Profile): { [string]: Mail.Pointer }?
		return profile.pending
	end,
	withPointers = function(profile: Profile, pending: { [string]: Mail.Pointer }): Profile
		local updated = copy(profile)
		updated.pending = pending
		return updated
	end,
	envelopeKey = function(id: string): string
		return "mail:" .. id
	end,
	transactionId = function(id: string, phase: string): string
		return "mail:" .. id .. ":" .. phase
	end,
	senderId = function(id: string): number?
		return tonumber(string.match(id, "^(%d+):"))
	end,
	maxUserId = 1000,
	maxPointers = 16,
	maxTtlSec = 31536000,
	idLimit = 60,
	rateWindowSec = 60,
	rateLimit = 40,
})

local function world(): (World, Mail.Dependencies<Profile, Surface>)
	local w: World = {
		now = 100,
		profiles = {
			[11] = { coin = 100, inventory = { ore = 3 }, pending = {}, recorded = {} },
			[20] = { coin = 50, inventory = { wood = 2 }, pending = {}, recorded = {} },
		},
		durable = {},
		online = { [11] = true, [20] = false },
		known = { [11] = true, [20] = true },
		envelopes = {},
		inbox = { [20] = {} },
		failSave = {},
		ambiguous = false,
		readBlocked = false,
		onSave = nil,
		onEnvelopeWrite = nil,
	}
	for userId, profile in w.profiles do
		w.durable[userId] = copy(profile)
	end
	local deps: Mail.Dependencies<Profile, Surface> = {
		profiles = { world = w },
		envelopes = {
			getOutcome = function(key: string): Mail.Outcome
				if w.readBlocked then
					return { ok = false, value = nil }
				end
				return { ok = true, value = w.envelopes[key] }
			end,
			updateOutcome = function(key: string, apply: (Mail.Envelope?) -> Mail.Envelope?): Mail.Outcome
				local envelope = apply(w.envelopes[key])
				if envelope == nil then
					return { ok = false, value = nil }
				end
				w.envelopes[key] = envelope
				local hook = w.onEnvelopeWrite
				if hook ~= nil then
					hook(envelope)
				end
				if w.ambiguous then
					w.ambiguous = false
					return { ok = false, value = nil }
				end
				return { ok = true, value = envelope }
			end,
		},
		contextFor = function(userId: number): Mail.Context?
			return if w.online[userId]
				then {
					userId = userId,
					characterId = "character-" .. userId,
					key = "profile-" .. userId,
					sessionId = "session-" .. userId,
					acquisitionId = "acquisition-" .. userId,
					leaseRevision = 1,
				}
				else nil
		end,
		resolveRecipient = function(userId: number, _character: unknown, _sender: number): unknown
			return w.known[userId] == true
		end,
		tradeable = function(_userId: number, _profile: Profile, itemId: string, _count: number): boolean
			return itemId ~= "bound"
		end,
		allowed = function(_sender: number, _recipient: number): boolean
			return true
		end,
		reserveInbox = function(userId: number, id: string, _envelope: Mail.Envelope): (boolean, string?)
			local slots = w.inbox[userId]
			if slots == nil then
				slots = {}
				w.inbox[userId] = slots
			end
			if slots[id] then
				return true, nil
			end
			local count = 0
			for _ in slots do
				count += 1
			end
			if count >= 2 then
				return false, "inbox_full"
			end
			slots[id] = true
			return true, nil
		end,
		releaseInbox = function(userId: number, id: string, _envelope: Mail.Envelope): boolean
			w.inbox[userId][id] = nil
			return true
		end,
		clock = function(): number
			return w.now
		end,
		ttlSec = 60,
	}
	return w, deps
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function count(profile: Profile, itemId: string): number
		local held = profile.inventory[itemId]
		return if type(held) == "number" then held else 0
	end

	local function scene()
		local w, deps = world()
		local s = { w = w, deps = deps, service = assert(host.create(deps)) }
		function s.restart(): Mail.Service
			s.service = assert(host.create(deps))
			return s.service
		end
		function s.send(requestId: string, recipientId: number, coin: number, items: { Mailbox.Stack }): Mail.Result
			return s.service.send(SENDER, {
				requestId = requestId,
				recipientId = recipientId,
				attachments = { coin = coin, items = items },
			})
		end
		function s.totals(): { number }
			local coin, ore, wood = 0, 0, 0
			for _, profile in w.durable do
				coin += profile.coin
				ore += count(profile, "ore")
				wood += count(profile, "wood")
			end
			for _, envelope in w.envelopes do
				local source = w.durable[envelope.senderId]
				local destination = w.durable[envelope.recipientId]
				local held = source.recorded["mail:" .. envelope.id .. ":hold"] == true
				local claimed = destination ~= nil and destination.recorded["mail:" .. envelope.id .. ":claim"] == true
				local returned = source.recorded["mail:" .. envelope.id .. ":return"] == true
				if held and not claimed and not returned then
					coin += envelope.attachments.coin
					for _, stack in envelope.attachments.items do
						if stack.itemId == "ore" then
							ore += stack.count
						elseif stack.itemId == "wood" then
							wood += stack.count
						end
					end
				end
			end
			return { coin, ore, wood }
		end
		function s.restore()
			for userId, profile in w.durable do
				w.profiles[userId] = copy(profile)
			end
		end
		return s
	end

	describe("mail host durable item and coin delivery", function()
		it("reports missing coin and goods before reserving an inbox or changing either holding", function()
			local s = scene()
			local w = s.w
			local before = w.profiles[11]
			expect(s.send("missing-coin", 20, 101, {}).reason):toBe("coin_insufficient")
			expect(s.send("missing-goods", 20, 0, { { itemId = "ore", count = 4 } }).reason):toBe("goods_insufficient")
			expect(w.profiles[11]):toBe(before)
			expect(w.durable[11].coin):toBe(100)
			expect(w.durable[11].inventory.ore):toBe(3)
			expect(next(w.inbox[20])):toBeNil()
			expect(next(w.envelopes)):toBeNil()
			s.deps.allowed = function(_sender: number, _recipient: number): boolean
				return false
			end
			expect(s.send("policy-first", 20, 101, {}).reason):toBe("mail_unavailable")
		end)

		it("persists offline recipient mail and claims each attachment once", function()
			local s = scene()
			local w = s.w
			w.ambiguous = true
			local sent = s.send("one", 20, 7, { { itemId = "ore", count = 2 } })
			expect(sent.ok):toBe(true)
			expect(assert(sent.envelope).phase):toBe("in_transit")
			expect(w.durable[11].coin):toBe(93)
			expect(w.durable[20].coin):toBe(50)
			expect(s.totals()):toEqual({ 150, 3, 2 })
			local service = s.restart()
			w.online[20] = true
			local claimed = service.claim(RECIPIENT, "11:one")
			expect(claimed.ok):toBe(true)
			expect(assert(claimed.envelope).phase):toBe("claimed")
			expect(w.durable[20].coin):toBe(57)
			expect(w.durable[20].inventory.ore):toBe(2)
			expect(service.recover("11:one").ok):toBe(true)
			expect(service.claim(RECIPIENT, "11:one").ok):toBe(false)
			expect(s.totals()):toEqual({ 150, 3, 2 })
		end)

		it("replays a send id without a second hold and rejects changed or forged requests", function()
			local s = scene()
			local w = s.w
			expect(s.send("one", 20, 10, { { itemId = "ore", count = 1 } }).ok):toBe(true)
			expect(s.send("one", 20, 10, { { itemId = "ore", count = 1 } }).ok):toBe(true)
			expect(w.durable[11].coin):toBe(90)
			expect(w.durable[11].inventory.ore):toBe(2)
			expect(s.send("one", 20, 11, {}).ok):toBe(false)
			expect(s.send("self", 11, 1, {}).ok):toBe(false)
			expect(s.send("unknown", 30, 1, {}).ok):toBe(false)
			expect(s.send("bound", 20, 0, { { itemId = "bound", count = 1 } }).ok):toBe(false)
			local text =
				{ requestId = "text", recipientId = 20, attachments = { coin = 1, items = {} }, body = "hello" }
			expect(s.service.send(SENDER, text).ok):toBe(false)
			expect(s.service.claim(STRANGER, "11:one").ok):toBe(false)
			expect(s.totals()):toEqual({ 150, 3, 2 })
		end)

		it("returns declined mail once and keeps expired mail for its sender through every window", function()
			local s = scene()
			local w = s.w
			assert(s.send("declined", 20, 4, { { itemId = "ore", count = 1 } }).ok)
			expect(s.service.returnMail(SENDER, "11:declined").reason):toBe("return_unavailable")
			w.online[20] = true
			expect(assert(s.service.returnMail(RECIPIENT, "11:declined").envelope).phase):toBe("returned")
			expect(w.durable[11].coin):toBe(100)
			expect(w.durable[11].inventory.ore):toBe(3)
			expect(s.service.recover("11:declined").ok):toBe(true)
			assert(s.send("expired", 20, 8, { { itemId = "ore", count = 2 } }).ok)
			w.now = 160
			expect(s.service.claim(RECIPIENT, "11:expired").ok):toBe(false)
			w.online[11] = false
			expect(s.service.expire("11:expired").ok):toBe(true)
			expect(w.envelopes["mail:11:expired"].phase):toBe("expired")
			expect(w.envelopes["mail:11:expired"].returnedAt):toBe(160)
			expect(w.durable[11].coin):toBe(92)
			expect(s.totals()):toEqual({ 150, 3, 2 })
			expect(s.service.expire("11:expired").ok):toBe(true)
			expect(s.service.returnMail(RECIPIENT, "11:expired").ok):toBe(false)
			expect(s.service.claim(RECIPIENT, "11:expired").ok):toBe(false)
			w.now = 160 + 31 * 86400
			s.service.expire("11:expired")
			expect(w.envelopes["mail:11:expired"].phase):toBe("expired")
			expect(s.totals()):toEqual({ 150, 3, 2 })
			w.online[11] = true
			w.profiles[11].inventory.ore = 9999
			w.durable[11].inventory.ore = 9999
			local full = s.service.returnMail(SENDER, "11:expired")
			expect(full.ok):toBe(false)
			expect(full.pending):toBe(true)
			expect(w.envelopes["mail:11:expired"].phase):toBe("returning")
			expect(w.durable[11].coin):toBe(92)
			w.profiles[11].inventory.ore = 1
			w.durable[11].inventory.ore = 1
			expect(s.service.recover("11:expired").ok):toBe(true)
			expect(w.envelopes["mail:11:expired"].phase):toBe("returned")
			expect(w.durable[11].coin):toBe(100)
			expect(w.durable[11].inventory.ore):toBe(3)
			expect(s.service.recover("11:expired").ok):toBe(true)
			expect(s.totals()):toEqual({ 150, 3, 2 })
		end)

		it("never returns or reclaims a claimed envelope and never claims a returned one", function()
			local s = scene()
			local w = s.w
			assert(s.send("taken", 20, 6, { { itemId = "ore", count = 1 } }).ok)
			assert(s.send("refused", 20, 5, { { itemId = "ore", count = 1 } }).ok)
			w.online[20] = true
			expect(s.service.claim(RECIPIENT, "11:taken").ok):toBe(true)
			expect(s.service.returnMail(RECIPIENT, "11:refused").ok):toBe(true)
			expect(s.service.claim(RECIPIENT, "11:refused").ok):toBe(false)
			expect(s.service.returnMail(RECIPIENT, "11:taken").ok):toBe(false)
			w.now = 10000
			s.service.expire("11:taken")
			s.service.expire("11:refused")
			expect(w.envelopes["mail:11:taken"].phase):toBe("claimed")
			expect(w.envelopes["mail:11:refused"].phase):toBe("returned")
			expect(s.service.claim(RECIPIENT, "11:taken").ok):toBe(false)
			expect(s.totals()):toEqual({ 150, 3, 2 })
			expect(w.durable[20].inventory.ore):toBe(1)
			expect(w.durable[11].inventory.ore):toBe(2)
		end)

		it("recovers a failed hold save and a failed claim save without duplication", function()
			local s = scene()
			local w = s.w
			w.failSave[11] = true
			expect(s.send("interrupted", 20, 5, { { itemId = "ore", count = 1 } }).pending):toBe(true)
			expect(w.envelopes["mail:11:interrupted"].phase):toBe("prepared")
			expect(s.totals()):toEqual({ 150, 3, 2 })
			w.failSave[11] = nil
			expect(s.service.recover("11:interrupted").ok):toBe(true)
			w.online[20] = true
			w.onSave = function(userId: number)
				if userId == 20 then
					w.onSave = nil
					w.failSave[20] = true
				end
			end
			expect(s.service.claim(RECIPIENT, "11:interrupted").pending):toBe(true)
			expect(w.envelopes["mail:11:interrupted"].phase):toBe("claiming")
			expect(s.totals()):toEqual({ 150, 3, 2 })
			w.failSave[20] = nil
			local service = s.restart()
			expect(service.recover("11:interrupted").ok):toBe(true)
			expect(service.recover("11:interrupted").ok):toBe(true)
			expect(s.totals()):toEqual({ 150, 3, 2 })
		end)

		it("caps the inbox and holds the claim decision against an expiry race", function()
			local s = scene()
			local w = s.w
			assert(s.send("first", 20, 1, {}).ok)
			assert(s.send("second", 20, 1, {}).ok)
			expect(s.send("third", 20, 1, {}).ok):toBe(false)
			w.online[20] = true
			w.onSave = function(userId: number)
				if userId == 20 then
					w.onSave = nil
					w.failSave[20] = true
				end
			end
			expect(s.service.claim(RECIPIENT, "11:first").pending):toBe(true)
			w.now = 160
			expect(s.service.expire("11:first").pending):toBe(true)
			expect(w.envelopes["mail:11:first"].phase):toBe("claiming")
			w.failSave[20] = nil
			expect(s.service.recover("11:first").ok):toBe(true)
			expect(s.send("third", 20, 1, {}).ok):toBe(true)
			expect(s.totals()):toEqual({ 150, 3, 2 })
		end)

		it("releases the inbox slot of a failed prepared write so the same id can send again", function()
			local s = scene()
			local w = s.w
			local update = s.deps.envelopes.updateOutcome
			s.deps.envelopes = {
				getOutcome = s.deps.envelopes.getOutcome,
				updateOutcome = function(_key: string, _apply: (Mail.Envelope?) -> Mail.Envelope?): Mail.Outcome
					return { ok = false, value = nil }
				end,
			}
			local service = s.restart()
			expect(s.send("retry", 20, 1, {}).reason):toBe("prepare_failed")
			expect(w.inbox[20]["11:retry"]):toBeNil()
			s.deps.envelopes = { getOutcome = s.deps.envelopes.getOutcome, updateOutcome = update }
			service = s.restart()
			expect(s.send("retry", 20, 1, {}).ok):toBe(true)
			expect(s.send("second", 20, 1, {}).ok):toBe(true)
			expect(s.send("third", 20, 1, {}).ok):toBe(false)
			expect(service.status(SENDER, "11:retry").ok):toBe(true)
		end)

		it("resumes each hold, accept, grant and terminal boundary from profile admission", function()
			for boundary = 1, 4 do
				local s = scene()
				local w = s.w
				local id = "11:crash"
				if boundary == 1 then
					w.onSave = function(userId: number)
						if userId == 11 then
							error("process_stopped")
						end
					end
					expect(s.send("crash", 20, 7, { { itemId = "ore", count = 2 } }).pending):toBe(true)
				else
					assert(s.send("crash", 20, 7, { { itemId = "ore", count = 2 } }).ok)
					w.online[20] = true
					if boundary == 2 or boundary == 3 then
						local saves = 0
						w.onSave = function(userId: number)
							if userId == 20 then
								saves += 1
								if saves == boundary - 1 then
									error("process_stopped")
								end
							end
						end
					else
						w.onEnvelopeWrite = function(envelope: Mail.Envelope)
							if envelope.phase == "claimed" then
								w.readBlocked = true
								error("process_stopped")
							end
						end
					end
					expect(s.service.claim(RECIPIENT, id).pending):toBe(true)
				end
				w.onSave, w.onEnvelopeWrite, w.readBlocked = nil, nil, false
				s.restore()
				local service = s.restart()
				service.admit(11)
				if boundary == 1 then
					w.online[20] = true
					assert(service.claim(RECIPIENT, id).ok)
				else
					service.admit(20)
				end
				expect(w.envelopes["mail:" .. id].phase):toBe("claimed")
				expect(w.durable[11].pending[id]):toBeNil()
				expect(w.durable[20].pending[id]):toBeNil()
				expect(s.totals()):toEqual({ 150, 3, 2 })
			end
		end)

		it("reports a failed terminal cleanup save and durably retries without another refund", function()
			local s = scene()
			local w = s.w
			assert(s.send("cleanup-save", 20, 8, { { itemId = "ore", count = 1 } }).ok)
			w.onEnvelopeWrite = function(envelope: Mail.Envelope)
				if envelope.phase == "returned" then
					w.failSave[11] = true
				end
			end
			w.online[20] = true
			local result = s.service.returnMail(RECIPIENT, "11:cleanup-save")
			expect(result.ok):toBe(false)
			expect(result.pending):toBe(true)
			expect(result.reason):toBe("pointer_clear_pending")
			expect(w.durable[11].pending["11:cleanup-save"]).never:toBeNil()
			w.failSave[11] = false
			assert(s.service.recover("11:cleanup-save").ok)
			expect(w.durable[11].pending["11:cleanup-save"]):toBeNil()
			assert(s.service.recover("11:cleanup-save").ok)
			expect(s.totals()):toEqual({ 150, 3, 2 })
		end)

		it("refunds after an interrupted return save from the sender pointer", function()
			local s = scene()
			local w = s.w
			assert(s.send("refund", 20, 8, { { itemId = "ore", count = 1 } }).ok)
			w.now = 160
			expect(s.service.expire("11:refund").ok):toBe(true)
			expect(w.envelopes["mail:11:refund"].phase):toBe("expired")
			w.onSave = function(userId: number)
				if userId == 11 then
					error("process_stopped")
				end
			end
			expect(s.service.returnMail(SENDER, "11:refund").pending):toBe(true)
			expect(w.envelopes["mail:11:refund"].phase):toBe("returning")
			w.onSave = nil
			s.restore()
			s.restart().admit(11)
			expect(w.envelopes["mail:11:refund"].phase):toBe("returned")
			expect(w.durable[11].pending["11:refund"]):toBeNil()
			expect(s.totals()):toEqual({ 150, 3, 2 })
		end)

		it("refuses a newly bound attachment after reservation without debiting the sender", function()
			local s = scene()
			local w = s.w
			local bound = false
			s.deps.tradeable = function(_userId: number, _profile: Profile, _itemId: string, _count: number): boolean
				return not bound
			end
			local reserve = s.deps.reserveInbox
			s.deps.reserveInbox = function(userId: number, id: string, envelope: Mail.Envelope): (boolean, string?)
				bound = true
				return reserve(userId, id, envelope)
			end
			local result = s.send("bind-race", 20, 10, { { itemId = "ore", count = 1 } })
			expect(result.ok):toBe(false)
			expect(result.reason):toBe("hold_rejected")
			expect(w.profiles[11].coin):toBe(100)
			expect(w.profiles[11].inventory.ore):toBe(3)
		end)
	end)
end
