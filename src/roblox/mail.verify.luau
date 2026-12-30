--!strict

local Bdd = require("@verify/src/bdd")
local Mail = require("./mail")
local MailHost = require("../../tools/fixtures/mail-host")
local Scene = require("./internal/specs/mail-scene")
local Spec = require("../../tools/fixtures/spec")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

type Profile = MailHost.Profile

local _core, host = MailHost.configure(4, 20)

local function rig()
	local profiles: { [number]: Profile } = {
		[1] = MailHost.profile(20, { ore = 3 }, "first"),
		[2] = MailHost.profile(10, {}, "second"),
	}
	local contexts: { [number]: Mail.Context } = { [1] = Spec.context(1, "first"), [2] = Spec.context(2, "second") }
	local fail: { [string]: boolean } = {}
	local s = {
		profiles = profiles,
		contexts = contexts,
		fail = fail,
		readBlocked = false,
		ambiguous = false,
		onEnvelopeWrite = nil,
	}
	local deps: Mail.Dependencies<Profile, MailHost.Surface> = {
		profiles = {
			profiles = profiles,
			commit = function(context: Mail.Context, id: string, effect: Mail.Effect<Profile>): Transfer.Result
				if fail[id] and not profiles[context.userId].recorded[id] then
					return { ok = false, outcome = "not_durable", reason = "save_failed" }
				end
				return Scene.record(profiles, context, id, effect)
			end,
		},
		identity = function(userId: unknown): unknown
			return userId
		end,
		envelopes = Scene.memory({}, s),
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
			expect({ service.recover("1:gift").ok, s.profiles[2].coin, s.profiles[2].inventory.ore }):toEqual({
				true,
				15,
				2,
			})
			expect({ s.profiles[1].pending, s.profiles[2].pending }):toEqual({ {}, {} })
		end)
		it("recovers an interrupted claim through fresh admitted pointers", function()
			local service, s, restart = rig()
			assert(service.send(1, GIFT).ok)
			s.fail["mail:1:gift:claim"] = true
			expect({ service.claim(2, "1:gift").pending, s.profiles[2].coin }):toEqual({ true, 10 })
			s.fail["mail:1:gift:claim"] = nil
			expect({ restart().admit(2).ok, s.profiles[2].coin }):toEqual({ true, 15 })
		end)
		it("holds unreadable decisions without removing sender funds", function()
			local service, s = rig()
			s.readBlocked = true
			expect({ service.send(1, GIFT).pending, s.profiles[1].coin, s.profiles[1].inventory.ore }):toEqual({
				true,
				20,
				3,
			})
		end)
		it("preserves the return path and fences a replacement recipient character", function()
			local service, s = rig()
			assert(service.send(1, GIFT).ok)
			local prior = s.contexts[2]
			s.contexts[2] = Spec.context(2, "replacement", prior.acquisitionId, 2, prior.sessionId)
			expect({ service.claim(2, "1:gift").ok, s.profiles[2].coin }):toEqual({ false, 10 })
			s.contexts[2] = prior
			expect({ service.returnMail(2, "1:gift").ok, s.profiles[1].coin, s.profiles[1].inventory.ore }):toEqual({
				true,
				20,
				3,
			})
		end)
	end)
end
