--!strict

local Bdd = require("@verify/src/bdd")
local Economy = require("../../tools/fixtures/economy")
local Mail = require("./mail")
local Mailbox = require("../core/mail/mailbox")
local Spec = require("../../tools/fixtures/spec")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

type Profile = {
	character: string,
	coin: number,
	bag: Mailbox.Inventory,
	pending: { [string]: Mail.Pointer },
	recorded: { [string]: boolean },
}
type Surface = { profiles: { [number]: Profile }, fail: { [string]: boolean } }

local core = Mailbox.mailbox({
	maxItems = 2,
	maxCount = 10,
	maxCoin = 100,
	maxUserId = 100,
	maxTimestamp = 10000,
	maxTtl = 100,
	itemIdLimit = 16,
	requestIdLimit = 16,
	characterIdLimit = 16,
	maxPointers = 4,
	readAccount = function(p: Profile): unknown
		return { coin = p.coin, inventory = p.bag }
	end,
	writeAccount = function(p: Profile, a: Mailbox.Account): Profile
		local out = table.clone(p)
		out.coin, out.bag = a.coin, a.inventory
		return out
	end,
	capacity = Spec.always(3),
	entries = function(bag: Mailbox.Inventory): number
		return Spec.count(bag)
	end,
})
local host = Mail.configure({
	core = core,
	identity = function(v: unknown): unknown
		return v
	end,
	profileFor = function(s: Surface, resolve: (number) -> Mail.Context?, id: number): (Profile?, Mail.Context?)
		local context = resolve(id)
		return if context ~= nil then s.profiles[id] else nil, context
	end,
	commit = function(s: Surface, context: Mail.Context, id: string, effect: Mail.Effect<Profile>): Transfer.Result
		local p = s.profiles[context.userId]
		if s.fail[id] and not p.recorded[id] then
			return { ok = false, outcome = "not_durable", reason = "save_failed" }
		end
		return Economy.commit(p.recorded, id, p, effect, function(u: Profile)
			s.profiles[context.userId] = u
		end)
	end,
	update = function(s: Surface, context: Mail.Context, apply: (Profile) -> Profile)
		s.profiles[context.userId] = apply(s.profiles[context.userId])
	end,
	characterId = function(p: Profile): string?
		return p.character
	end,
	pointers = function(p: Profile): { [string]: Mail.Pointer }?
		return p.pending
	end,
	withPointers = function(p: Profile, pending: { [string]: Mail.Pointer }): Profile
		local out = table.clone(p)
		out.pending = pending
		return out
	end,
	envelopeKey = function(id: string): string
		return "envelope:" .. id
	end,
	transactionId = function(id: string, phase: string): string
		return id .. ":" .. phase
	end,
	senderId = function(id: string): number?
		return tonumber(string.match(id, "^(%d+):"))
	end,
	maxUserId = 100,
	maxPointers = 4,
	maxTtlSec = 100,
	idLimit = 32,
	rateWindowSec = 10,
	rateLimit = 20,
})

local function rig()
	local profiles: { [number]: Profile } = {
		[1] = { character = "first", coin = 20, bag = { ore = 3 }, pending = {}, recorded = {} },
		[2] = { character = "second", coin = 10, bag = {}, pending = {}, recorded = {} },
	}
	local contexts: { [number]: Mail.Context } = { [1] = Spec.context(1, "first"), [2] = Spec.context(2, "second") }
	local store: { [string]: Mail.Envelope }, fail: { [string]: boolean } = {}, {}
	local s = { profiles = profiles, contexts = contexts, fail = fail, blocked = false, ambiguous = false }
	local deps: Mail.Dependencies<Profile, Surface> = {
		profiles = { profiles = profiles, fail = fail },
		envelopes = {
			getOutcome = function(key: string): Mail.Outcome
				return { ok = not s.blocked, value = store[key] }
			end,
			updateOutcome = function(key: string, apply: (Mail.Envelope?) -> Mail.Envelope?): Mail.Outcome
				local env = apply(store[key])
				if env == nil then
					return { ok = false, value = nil }
				end
				store[key] = env
				if s.ambiguous then
					s.ambiguous = false
					return { ok = false, value = nil }
				end
				return { ok = true, value = env }
			end,
		},
		contextFor = function(id: number): Mail.Context?
			return contexts[id]
		end,
		resolveRecipient = function(id: number): unknown
			return profiles[id] ~= nil
		end,
		tradeable = function(_: number, _: Profile, item: string): boolean
			return item ~= "bound"
		end,
		allowed = Spec.always(true),
		reserveInbox = function(): (boolean, string?)
			return true, nil
		end,
		releaseInbox = Spec.always(true),
		clock = Spec.always(100),
		ttlSec = 50,
		requireSessions = true,
	}
	local function restart(): Mail.Service
		return assert(host.create(deps))
	end
	return restart(), s, restart
end

local ATT = { coin = 5, items = { { itemId = "ore", count = 2 } } }
local GIFT = { requestId = "gift", recipientId = 2, recipientCharacterId = "second", attachments = ATT }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("mail host", function()
		it("delivers a held attachment once across send and claim replay", function()
			local service, s = rig()
			s.ambiguous = true
			expect({ service.send(1, GIFT).ok, service.send(1, GIFT).ok, s.profiles[1].coin }):toEqual({
				true,
				true,
				15,
			})
			expect({ service.claim(2, "1:gift").ok, service.claim(2, "1:gift").ok }):toEqual({ true, false })
			expect({ service.recover("1:gift").ok, s.profiles[2].coin, s.profiles[2].bag.ore }):toEqual({ true, 15, 2 })
			expect({ s.profiles[1].pending, s.profiles[2].pending }):toEqual({ {}, {} })
		end)
		it("recovers an interrupted claim through fresh admitted pointers", function()
			local service, s, restart = rig()
			assert(service.send(1, GIFT).ok)
			s.fail["1:gift:claim"] = true
			expect({ service.claim(2, "1:gift").pending, s.profiles[2].coin }):toEqual({ true, 10 })
			s.fail["1:gift:claim"] = nil
			expect({ restart().admit(2).ok, s.profiles[2].coin }):toEqual({ true, 15 })
		end)
		it("holds unreadable decisions without removing sender funds", function()
			local service, s = rig()
			s.blocked = true
			expect({ service.send(1, GIFT).pending, s.profiles[1].coin, s.profiles[1].bag.ore }):toEqual({ true, 20, 3 })
		end)
		it("preserves the return path and fences a replacement recipient character", function()
			local service, s = rig()
			assert(service.send(1, GIFT).ok)
			local prior = s.contexts[2]
			s.contexts[2] = Spec.context(2, "replacement", prior.acquisitionId, 2, prior.sessionId)
			expect({ service.claim(2, "1:gift").ok, s.profiles[2].coin }):toEqual({ false, 10 })
			s.contexts[2] = prior
			expect({ service.returnMail(2, "1:gift").ok, s.profiles[1].coin, s.profiles[1].bag.ore }):toEqual({
				true,
				20,
				3,
			})
		end)
	end)
end
