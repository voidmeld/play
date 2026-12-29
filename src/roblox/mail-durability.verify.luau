--!strict

local Bdd = require("@verify/src/bdd")
local Mail = require("./mail")
local MailHost = require("../../tools/fixtures/mail-host")
local Mailbox = require("../core/mail/mailbox")
local Spec = require("../../tools/fixtures/spec")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

type Profile = MailHost.Profile
type Surface = MailHost.Surface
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
local FAILED: Mail.Outcome = { ok = false, value = nil }

local copy = MailHost.copy
local _core, host = MailHost.configure(16, 40)

local function oreStack(count: number): { Mailbox.Stack }
	return { { itemId = "ore", count = count } }
end

local function commit(w: World, context: Mail.Context, id: string, effect: Mail.Effect<Profile>): Transfer.Result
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
end

local function world(): (World, Mail.Dependencies<Profile, Surface>)
	local w: World = {
		now = 100,
		profiles = {
			[11] = MailHost.profile(100, { ore = 3 }),
			[20] = MailHost.profile(50, { wood = 2 }),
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
		profiles = {
			profiles = w.profiles,
			commit = function(context: Mail.Context, id: string, effect: Mail.Effect<Profile>): Transfer.Result
				return commit(w, context, id, effect)
			end,
		},
		envelopes = {
			getOutcome = function(key: string): Mail.Outcome
				if w.readBlocked then
					return FAILED
				end
				return { ok = true, value = w.envelopes[key] }
			end,
			updateOutcome = function(key: string, apply: (Mail.Envelope?) -> Mail.Envelope?): Mail.Outcome
				local envelope = apply(w.envelopes[key])
				if envelope == nil then
					return FAILED
				end
				w.envelopes[key] = envelope
				local hook = w.onEnvelopeWrite
				if hook ~= nil then
					hook(envelope)
				end
				if w.ambiguous then
					w.ambiguous = false
					return FAILED
				end
				return { ok = true, value = envelope }
			end,
		},
		contextFor = function(userId: number): Mail.Context?
			return if w.online[userId] then Spec.context(userId) else nil
		end,
		resolveRecipient = function(userId: number, _character: unknown, _sender: number): unknown
			return w.known[userId] == true
		end,
		tradeable = function(_userId: number, _profile: Profile, itemId: string, _count: number): boolean
			return itemId ~= "bound"
		end,
		allowed = Spec.always(true),
		reserveInbox = function(userId: number, id: string, _envelope: Mail.Envelope): (boolean, string?)
			local slots = w.inbox[userId]
			if slots == nil then
				slots = {}
				w.inbox[userId] = slots
			end
			if slots[id] then
				return true, nil
			end
			if Spec.count(slots) >= 2 then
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
	local TOTAL = { 150, 3, 2 }

	local function scene()
		local w, deps = world()
		local s = { deps = deps, service = assert(host.create(deps)) }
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
				ore += profile.inventory.ore or 0
				wood += profile.inventory.wood or 0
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
		function s.phase(requestId: string): string
			return w.envelopes["mail:11:" .. requestId].phase
		end
		function s.stopSaving(userId: number, nth: number)
			local saves = 0
			w.onSave = function(saved: number)
				if saved == userId then
					saves += 1
					if saves == nth then
						error("process_stopped")
					end
				end
			end
		end
		function s.failNextSave(userId: number)
			w.onSave = function(saved: number)
				if saved == userId then
					w.onSave = nil
					w.failSave[userId] = true
				end
			end
		end
		return s, w
	end

	describe("mail host durable item and coin delivery", function()
		it("reports missing coin and goods before reserving an inbox or changing either holding", function()
			local s, w = scene()
			local before = w.profiles[11]
			expect(s.send("missing-coin", 20, 101, {}).reason):toBe("coin_insufficient")
			expect(s.send("missing-goods", 20, 0, oreStack(4)).reason):toBe("goods_insufficient")
			Spec.is(w.profiles[11], before, w.durable[11].coin, 100, w.durable[11].inventory.ore, 3)
			Spec.is(next(w.inbox[20]), nil, next(w.envelopes), nil)
			s.deps.allowed = Spec.always(false)
			expect(s.send("policy-first", 20, 101, {}).reason):toBe("mail_unavailable")
		end)

		it("persists offline recipient mail and claims each attachment once", function()
			local s, w = scene()
			w.ambiguous = true
			local sent = s.send("one", 20, 7, oreStack(2))
			Spec.is(sent.ok, true, assert(sent.envelope).phase, "in_transit")
			Spec.is(w.durable[11].coin, 93, w.durable[20].coin, 50)
			expect(s.totals()):toEqual(TOTAL)
			local service = s.restart()
			w.online[20] = true
			local claimed = service.claim(RECIPIENT, "11:one")
			Spec.is(claimed.ok, true, assert(claimed.envelope).phase, "claimed")
			Spec.is(w.durable[20].coin, 57, w.durable[20].inventory.ore, 2)
			Spec.is(service.recover("11:one").ok, true, service.claim(RECIPIENT, "11:one").ok, false)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("replays a send id without a second hold and rejects changed or forged requests", function()
			local s, w = scene()
			Spec.is(s.send("one", 20, 10, oreStack(1)).ok, true, s.send("one", 20, 10, oreStack(1)).ok, true)
			Spec.is(w.durable[11].coin, 90, w.durable[11].inventory.ore, 2)
			Spec.is(s.send("one", 20, 11, {}).ok, false, s.send("self", 11, 1, {}).ok, false)
			expect(s.send("unknown", 30, 1, {}).ok):toBe(false)
			expect(s.send("bound", 20, 0, { { itemId = "bound", count = 1 } }).ok):toBe(false)
			local text =
				{ requestId = "text", recipientId = 20, attachments = { coin = 1, items = {} }, body = "hello" }
			Spec.is(s.service.send(SENDER, text).ok, false, s.service.claim(STRANGER, "11:one").ok, false)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("returns declined mail once and keeps expired mail for its sender through every window", function()
			local s, w = scene()
			assert(s.send("declined", 20, 4, oreStack(1)).ok)
			expect(s.service.returnMail(SENDER, "11:declined").reason):toBe("return_unavailable")
			w.online[20] = true
			expect(assert(s.service.returnMail(RECIPIENT, "11:declined").envelope).phase):toBe("returned")
			Spec.is(w.durable[11].coin, 100, w.durable[11].inventory.ore, 3)
			expect(s.service.recover("11:declined").ok):toBe(true)
			assert(s.send("expired", 20, 8, oreStack(2)).ok)
			w.now = 160
			expect(s.service.claim(RECIPIENT, "11:expired").ok):toBe(false)
			w.online[11] = false
			Spec.is(s.service.expire("11:expired").ok, true, s.phase("expired"), "expired")
			Spec.is(w.envelopes["mail:11:expired"].returnedAt, 160, w.durable[11].coin, 92)
			expect(s.totals()):toEqual(TOTAL)
			expect(s.service.expire("11:expired").ok):toBe(true)
			expect(s.service.returnMail(RECIPIENT, "11:expired").ok):toBe(false)
			expect(s.service.claim(RECIPIENT, "11:expired").ok):toBe(false)
			w.now = 160 + 31 * 86400
			s.service.expire("11:expired")
			expect(s.phase("expired")):toBe("expired")
			expect(s.totals()):toEqual(TOTAL)
			w.online[11] = true
			w.profiles[11].inventory.ore = 9999
			w.durable[11].inventory.ore = 9999
			local full = s.service.returnMail(SENDER, "11:expired")
			Spec.is(full.ok, false, full.pending, true)
			Spec.is(s.phase("expired"), "returning", w.durable[11].coin, 92)
			w.profiles[11].inventory.ore = 1
			w.durable[11].inventory.ore = 1
			Spec.is(s.service.recover("11:expired").ok, true, s.phase("expired"), "returned")
			Spec.is(w.durable[11].coin, 100, w.durable[11].inventory.ore, 3)
			expect(s.service.recover("11:expired").ok):toBe(true)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("never returns or reclaims a claimed envelope and never claims a returned one", function()
			local s, w = scene()
			assert(s.send("taken", 20, 6, oreStack(1)).ok)
			assert(s.send("refused", 20, 5, oreStack(1)).ok)
			w.online[20] = true
			expect(s.service.claim(RECIPIENT, "11:taken").ok):toBe(true)
			expect(s.service.returnMail(RECIPIENT, "11:refused").ok):toBe(true)
			expect(s.service.claim(RECIPIENT, "11:refused").ok):toBe(false)
			expect(s.service.returnMail(RECIPIENT, "11:taken").ok):toBe(false)
			w.now = 10000
			s.service.expire("11:taken")
			s.service.expire("11:refused")
			Spec.is(s.phase("taken"), "claimed", s.phase("refused"), "returned")
			expect(s.service.claim(RECIPIENT, "11:taken").ok):toBe(false)
			expect(s.totals()):toEqual(TOTAL)
			Spec.is(w.durable[20].inventory.ore, 1, w.durable[11].inventory.ore, 2)
		end)

		it("recovers a failed hold save and a failed claim save without duplication", function()
			local s, w = scene()
			w.failSave[11] = true
			expect(s.send("interrupted", 20, 5, oreStack(1)).pending):toBe(true)
			expect(s.phase("interrupted")):toBe("prepared")
			expect(s.totals()):toEqual(TOTAL)
			w.failSave[11] = nil
			expect(s.service.recover("11:interrupted").ok):toBe(true)
			w.online[20] = true
			s.failNextSave(20)
			expect(s.service.claim(RECIPIENT, "11:interrupted").pending):toBe(true)
			expect(s.phase("interrupted")):toBe("claiming")
			expect(s.totals()):toEqual(TOTAL)
			w.failSave[20] = nil
			local service = s.restart()
			Spec.is(service.recover("11:interrupted").ok, true, service.recover("11:interrupted").ok, true)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("caps the inbox and holds the claim decision against an expiry race", function()
			local s, w = scene()
			assert(s.send("first", 20, 1, {}).ok)
			assert(s.send("second", 20, 1, {}).ok)
			expect(s.send("third", 20, 1, {}).ok):toBe(false)
			w.online[20] = true
			s.failNextSave(20)
			expect(s.service.claim(RECIPIENT, "11:first").pending):toBe(true)
			w.now = 160
			Spec.is(s.service.expire("11:first").pending, true, s.phase("first"), "claiming")
			w.failSave[20] = nil
			Spec.is(s.service.recover("11:first").ok, true, s.send("third", 20, 1, {}).ok, true)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("releases the inbox slot of a failed prepared write so the same id can send again", function()
			local s, w = scene()
			local working = s.deps.envelopes
			s.deps.envelopes = { getOutcome = working.getOutcome, updateOutcome = Spec.always(FAILED) }
			local service = s.restart()
			Spec.is(s.send("retry", 20, 1, {}).reason, "prepare_failed", w.inbox[20]["11:retry"], nil)
			s.deps.envelopes = working
			service = s.restart()
			Spec.is(s.send("retry", 20, 1, {}).ok, true, s.send("second", 20, 1, {}).ok, true)
			Spec.is(s.send("third", 20, 1, {}).ok, false, service.status(SENDER, "11:retry").ok, true)
		end)

		it("resumes each hold, accept, grant and terminal boundary from profile admission", function()
			for boundary = 1, 4 do
				local s, w = scene()
				local id = "11:crash"
				if boundary == 1 then
					s.stopSaving(11, 1)
					expect(s.send("crash", 20, 7, oreStack(2)).pending):toBe(true)
				else
					assert(s.send("crash", 20, 7, oreStack(2)).ok)
					w.online[20] = true
					if boundary == 2 or boundary == 3 then
						s.stopSaving(20, boundary - 1)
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
				Spec.is(s.phase("crash"), "claimed", w.durable[11].pending[id], nil)
				expect(w.durable[20].pending[id]):toBeNil()
				expect(s.totals()):toEqual(TOTAL)
			end
		end)

		it("reports a failed terminal cleanup save and durably retries without another refund", function()
			local s, w = scene()
			assert(s.send("cleanup-save", 20, 8, oreStack(1)).ok)
			w.onEnvelopeWrite = function(envelope: Mail.Envelope)
				if envelope.phase == "returned" then
					w.failSave[11] = true
				end
			end
			w.online[20] = true
			local result = s.service.returnMail(RECIPIENT, "11:cleanup-save")
			Spec.is(result.ok, false, result.pending, true, result.reason, "pointer_clear_pending")
			expect(w.durable[11].pending["11:cleanup-save"]).never:toBeNil()
			w.failSave[11] = false
			assert(s.service.recover("11:cleanup-save").ok)
			expect(w.durable[11].pending["11:cleanup-save"]):toBeNil()
			assert(s.service.recover("11:cleanup-save").ok)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("refunds after an interrupted return save from the sender pointer", function()
			local s, w = scene()
			assert(s.send("refund", 20, 8, oreStack(1)).ok)
			w.now = 160
			Spec.is(s.service.expire("11:refund").ok, true, s.phase("refund"), "expired")
			s.stopSaving(11, 1)
			Spec.is(s.service.returnMail(SENDER, "11:refund").pending, true, s.phase("refund"), "returning")
			w.onSave = nil
			s.restore()
			s.restart().admit(11)
			Spec.is(s.phase("refund"), "returned", w.durable[11].pending["11:refund"], nil)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("refuses a newly bound attachment after reservation without debiting the sender", function()
			local s, w = scene()
			local bound = false
			s.deps.tradeable = function(): boolean
				return not bound
			end
			local reserve = s.deps.reserveInbox
			s.deps.reserveInbox = function(userId: number, id: string, envelope: Mail.Envelope): (boolean, string?)
				bound = true
				return reserve(userId, id, envelope)
			end
			local result = s.send("bind-race", 20, 10, oreStack(1))
			Spec.is(result.ok, false, result.reason, "hold_rejected")
			Spec.is(w.profiles[11].coin, 100, w.profiles[11].inventory.ore, 3)
		end)
	end)
end
