--!strict

local Bdd = require("@verify/src/bdd")
local Economy = require("../../tools/fixtures/economy")
local Exchange = require("../core/trade/exchange")
local Receipt = require("../core/trade/receipt")
local Spec = require("../../tools/fixtures/spec")
local Trade = require("./trade")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

type Profile = { account: Trade.Account, recorded: { [string]: boolean }, group: string }
type Surface = { profiles: { [number]: Profile }, contexts: { [number]: Trade.Context }, fail: { [string]: boolean } }

local exchange =
	Exchange.exchange({ maxItems = 3, maxCount = 10, maxCoin = 100, maxUserId = 100, maxRevision = 100, idLimit = 32 })
local receipts = Receipt.receipts({
	offer = exchange.offer,
	tradeIdLimit = 32,
	characterIdLimit = 32,
	maxUserId = 100,
	maxRevision = 100,
	maxTimestamp = 10000,
	maxPointers = 8,
})
local host = Trade.configure({
	exchange = exchange,
	receipts = receipts,
	account = function(p: Profile): Trade.Account
		return p.account
	end,
	withAccount = function(p: Profile, a: Trade.Account): Profile
		return { account = a, recorded = p.recorded, group = p.group }
	end,
	capacity = Spec.always(3),
	entries = Economy.entries,
	unboundCount = function(p: Profile, id: string): number
		return p.account.inventory[id] or 0
	end,
	related = function(a: Profile, b: Profile): boolean
		return a.group == b.group
	end,
	recorded = function(p: Profile, id: string): boolean
		return p.recorded[id] == true
	end,
	profileFor = function(s: Surface, resolve: (number) -> Trade.Context?, id: number): (Profile?, Trade.Context?)
		local context = resolve(id)
		return if context ~= nil then s.profiles[id] else nil, context
	end,
	commit = function(s: Surface, context: Trade.Context, id: string, effect: Trade.Effect<Profile>): Transfer.Result
		if not Transfer.sameSession(s.contexts[context.userId], context) then
			return { ok = false, outcome = "rejected", reason = "session_replaced" }
		end
		local p = s.profiles[context.userId]
		if s.fail[id] and not p.recorded[id] then
			return { ok = false, outcome = "not_durable", reason = "save_failed" }
		end
		return Economy.commit(p.recorded, id, p, effect, function(u: Profile)
			s.profiles[context.userId] = u
		end)
	end,
	receiptKey = function(id: string): string
		return "receipt:" .. id
	end,
	transactionId = function(id: string, phase: string, user: number): string
		return id .. ":" .. phase .. ":" .. user
	end,
	maxCoin = 100,
	maxUserId = 100,
	maxStack = 10,
	maxDistance = 8,
	idLimit = 32,
	maxRecoverySlots = 8,
	maxCompleted = 4,
	rateWindowSec = 1,
	rateLimit = 20,
	tradeTtlSec = 20,
})

local function rig()
	local profiles: { [number]: Profile } = {
		[1] = { account = { coin = 20, inventory = { ore = 3 }, pending = {} }, recorded = {}, group = "alpha" },
		[2] = { account = { coin = 20, inventory = { wood = 2 }, pending = {} }, recorded = {}, group = "alpha" },
	}
	local contexts: { [number]: Trade.Context } = { [1] = Spec.context(1), [2] = Spec.context(2) }
	local players: { [number]: Trade.Subject } = { [1] = { UserId = 1 }, [2] = { UserId = 2 } }
	local store: { [string]: Receipt.Projected }, fail: { [string]: boolean } = {}, {}
	local state = { now = 100, blocked = false, ambiguous = false }
	local deps: Trade.Dependencies<Profile, Surface> = {
		profiles = { profiles = profiles, contexts = contexts, fail = fail },
		receipts = {
			getOutcome = function(key: string): Trade.ReceiptOutcome
				return { ok = not state.blocked, value = store[key] }
			end,
			updateOutcome = function(key: string, fn: (Receipt.Projected?) -> Receipt.Projected?): Trade.ReceiptOutcome
				local following = fn(store[key])
				if following == nil then
					return { ok = false, value = nil }
				end
				store[key] = following
				if state.ambiguous then
					state.ambiguous = false
					return { ok = false, value = nil }
				end
				return { ok = true, value = following }
			end,
		},
		contextFor = function(id: number): Trade.Context?
			return contexts[id]
		end,
		playerFor = function(id: number): Trade.Subject?
			return players[id]
		end,
		positionFor = Spec.always({ x = 0, y = 0, z = 0 }),
		allowed = Spec.always(true),
		tradeable = function(_: number, _: Profile, item: string): boolean
			return item ~= "bound"
		end,
		newId = Spec.serial("exchange-"),
		clock = function(): number
			return state.now
		end,
	}
	local service = assert(host.create(deps))
	local opened = service.intent(players[1], { kind = "open", targetUserId = 2 })
	local id = assert(opened.tradeId)
	local function act(u: number, kind: string, rev: number, offer: unknown?): Trade.Result
		return service.intent(players[u], { kind = kind, tradeId = id, revision = rev, offer = offer })
	end
	assert(act(1, "offer", 0, { coin = 5, items = { { itemId = "ore", count = 2 } } }).ok)
	assert(act(2, "offer", 1, { coin = 2, items = { { itemId = "wood", count = 1 } } }).ok)
	assert(act(1, "lock", 2).ok and act(2, "lock", 2).ok and act(1, "confirm", 2).ok)
	return service,
		profiles,
		contexts,
		store,
		fail,
		state,
		id,
		act,
		function(): Trade.Service
			return assert(host.create(deps))
		end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("trade host", function()
		it("conserves both accounts and makes recovery replay safe", function()
			local service, p, _, _, _, _, id, act = rig()
			expect({ act(2, "confirm", 2).ok, p[1].account.coin, p[2].account.coin }):toEqual({ true, 17, 23 })
			expect(p[1].account.inventory):toEqual({ ore = 1, wood = 1 })
			expect(p[2].account.inventory):toEqual({ ore = 2, wood = 1 })
			local first = p[1]
			expect({ service.recover(id).ok, p[1] == first }):toEqual({ true, true })
		end)
		it("retains a committed decision across grant failure and fresh admission", function()
			local _, p, _, store, fail, _, id, act, restart = rig()
			fail[id .. ":grant:2"] = true
			expect({ act(2, "confirm", 2).pending, store["receipt:" .. id].phase }):toEqual({ true, "committed" })
			fail[id .. ":grant:2"] = nil
			local r = restart()
			expect({ r.admit(2).ok, p[2].account.coin, r.admit(2).ok, p[2].account.coin }):toEqual({
				true,
				23,
				true,
				23,
			})
		end)
		it("fails closed while the receipt cannot be read then reconciles an uncertain write", function()
			local service, p, _, _, _, state, id, act = rig()
			state.blocked = true
			expect({ act(2, "confirm", 2).ok, p[1].account.coin }):toEqual({ false, 20 })
			state.blocked, state.ambiguous = false, true
			expect({ service.recover(id).ok, p[1].account.coin + p[2].account.coin }):toEqual({ true, 40 })
		end)
		it("cancels reviewed consent when the captured session changes", function()
			local _, p, context, _, _, _, _, act = rig()
			context[1] = Spec.context(1, nil, nil, 2)
			expect({ act(2, "confirm", 2).reason, p[1].account.coin }):toEqual({ "session_replaced", 20 })
		end)
		it("expires active offers without transferring either account", function()
			local service, p, _, _, _, state = rig()
			state.now += 21
			expect({ service.sweepExpired(), p[1].account.coin }):toEqual({ 1, 20 })
			expect(service.stateFor(1)):toBeNil()
		end)
	end)
end
