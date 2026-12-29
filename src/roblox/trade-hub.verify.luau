--!strict

local Bdd = require("@verify/src/bdd")
local Exchange = require("../core/trade/exchange")
local Receipt = require("../core/trade/receipt")
local Spec = require("../../tools/fixtures/spec")
local Trade = require("./trade")
local TradeHost = require("../../tools/fixtures/trade-host")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

type Profile = TradeHost.Profile
type Change = (Receipt.Projected?) -> Receipt.Projected?
type Read = (string) -> Trade.ReceiptOutcome
type Write = (string, Change) -> Trade.ReceiptOutcome
type Update = (Trade.Context, (Profile) -> Profile?) -> ()
type World = {
	now: number,
	sequence: number,
	profiles: { [number]: Profile },
	durable: { [number]: Profile },
	contexts: { [number]: Trade.Context? },
	players: { [number]: Trade.Subject? },
	receipts: { [string]: Receipt.Projected },
	fail: boolean,
	onSave: ((number) -> ())?,
	policy: (number) -> boolean,
	clock: () -> number,
	read: Read,
	write: Write,
	update: Update,
	hub: Trade.Hub,
}

local CAPACITY = TradeHost.CAPACITY
local host = TradeHost.host
local UNREAD: Trade.ReceiptOutcome = { ok = false, value = nil }

local function copy(profile: Profile): Profile
	local pending: { [string]: Receipt.Pointer } = {}
	for id, pointer in profile.account.pending or {} do
		pending[id] = pointer
	end
	return {
		account = { coin = profile.account.coin, inventory = table.clone(profile.account.inventory), pending = pending },
		recorded = table.clone(profile.recorded),
		group = profile.group,
	}
end

local function leased(w: World, context: Trade.Context): boolean
	return Transfer.sameSession(w.contexts[context.userId], context)
end

local function replaced(w: World, userId: number)
	local prior = assert(w.contexts[userId])
	w.contexts[userId] = Spec.context(userId, prior.characterId, "replacement", prior.leaseRevision + 1)
end

local function hubFor(current: () -> World): Trade.Hub
	return host.hub({
		profiles = {
			profileOf = function(target: Trade.Context): Profile?
				local w = current()
				return if leased(w, target) then w.profiles[target.userId] else nil
			end,
			update = function(target: Trade.Context, apply: (Profile) -> Profile?)
				current().update(target, apply)
			end,
			save = function(target: Trade.Context): boolean
				local w = current()
				w.durable[target.userId] = copy(w.profiles[target.userId])
				local hook = w.onSave
				if hook ~= nil then
					hook(target.userId)
				end
				return not w.fail
			end,
		},
		receipts = {
			getOutcome = function(key: string): Trade.ReceiptOutcome
				return current().read(key)
			end,
			updateOutcome = function(key: string, apply: Change): Trade.ReceiptOutcome
				return current().write(key, apply)
			end,
		},
		contextFor = function(id: number): Trade.Context?
			return current().contexts[id]
		end,
		playerFor = function(id: number): Trade.Subject?
			return current().players[id]
		end,
		positionFor = function(id: number): Trade.Location?
			return if current().players[id] ~= nil then { x = id - 11, y = 0, z = 0 } else nil
		end,
		allowed = function(id: number): boolean
			return current().policy(id)
		end,
		tradeable = function(_id: number, _profile: Profile, itemId: string, _count: number): boolean
			return itemId == "ore" or itemId == "wood"
		end,
		itemFor = function(itemId: string): { read label: string }?
			return { label = itemId }
		end,
		nameFor = function(id: number): string?
			return "Player " .. id
		end,
		clock = function(): number
			return current().clock()
		end,
		newId = function(): string
			local w = current()
			w.sequence += 1
			return "exchange-" .. w.sequence
		end,
		schedule = function() end,
	})
end

local function world(): World
	local w: World
	local hub = hubFor(function(): World
		return w
	end)
	local built: World = {
		now = 100,
		sequence = 0,
		profiles = { [11] = TradeHost.profile(100, { ore = 3 }), [20] = TradeHost.profile(100, { wood = 2 }) },
		durable = {},
		contexts = { [11] = Spec.context(11), [20] = Spec.context(20) },
		players = { [11] = { UserId = 11 }, [20] = { UserId = 20 } },
		receipts = {},
		fail = false,
		onSave = nil,
		policy = Spec.always(true),
		clock = function(): number
			return w.now
		end,
		read = function(key: string): Trade.ReceiptOutcome
			return { ok = true, value = w.receipts[key] }
		end,
		write = function(key: string, apply: Change): Trade.ReceiptOutcome
			local nextValue = apply(w.receipts[key])
			if nextValue == nil then
				return { ok = false, value = nil, reason = "callback_cancelled" }
			end
			w.receipts[key] = nextValue
			return { ok = true, value = nextValue }
		end,
		update = function(target: Trade.Context, apply: (Profile) -> Profile?)
			assert(leased(w, target), "stale lease must not update")
			w.profiles[target.userId] = apply(w.profiles[target.userId]) or w.profiles[target.userId]
		end,
		hub = hub,
	}
	w = built
	return built
end

local function restart(w: World): World
	local fresh = world()
	fresh.profiles, fresh.durable, fresh.contexts = w.profiles, w.durable, w.contexts
	fresh.players, fresh.receipts, fresh.sequence = w.players, w.receipts, w.sequence
	fresh.now, fresh.read, fresh.write = w.now, w.read, w.write
	return fresh
end

local function panel(w: World, id: number): Trade.View
	return assert(w.hub.projection(id))
end

local function snapshot(w: World): { Profile }
	return { copy(w.profiles[11]), copy(w.profiles[20]) }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function stateOf(w: World, id: number): Trade.HubState
		local state = panel(w, id).state
		assert(state ~= false, "trade state expected")
		return state
	end

	local function call(w: World, id: number, kind: string, offer: unknown?): Trade.Result
		local state = stateOf(w, id)
		local request = { kind = kind, tradeId = state.tradeId, revision = state.revision, offer = offer }
		return w.hub.intent(assert(w.players[id]), request)
	end

	local function replyOf(w: World, id: number): Trade.HubReply
		local reply = panel(w, id).reply
		assert(reply ~= false, "trade reply expected")
		return reply
	end

	local function act(w: World, id: number, kind: string, tradeId: string?, revision: number?): Trade.Result
		return w.hub.intent(assert(w.players[id]), { kind = kind, tradeId = tradeId, revision = revision })
	end

	local function open(w: World, id: number, target: number): Trade.Result
		return w.hub.intent(assert(w.players[id]), { kind = "open", targetUserId = target })
	end

	local function goods(coin: number, itemId: string, count: number): Exchange.Offer
		return { coin = coin, items = { { itemId = itemId, count = count } } }
	end

	local function review(w: World)
		Spec.is(call(w, 11, "lock").ok, true, call(w, 20, "lock").ok, true, call(w, 11, "confirm").ok, true)
	end

	local function ready(w: World): string
		local opened = open(w, 11, 20)
		Spec.is(opened.ok, true, call(w, 11, "offer", goods(10, "ore", 1)).ok, true)
		expect(call(w, 20, "offer", goods(20, "wood", 1)).ok):toBe(true)
		review(w)
		return assert(opened.tradeId)
	end

	local function started(): (World, string)
		local w = world()
		return w, ready(w)
	end

	local function holdUnsaved(w: World)
		w.fail = true
		expect(call(w, 20, "confirm").pending):toBe(true)
		w.fail = false
	end

	local function conserved(w: World)
		local first, second = w.profiles[11].account, w.profiles[20].account
		Spec.is(first.coin + second.coin, 200, (first.inventory.ore or 0) + (second.inventory.ore or 0), 3)
		expect((first.inventory.wood or 0) + (second.inventory.wood or 0)):toBe(2)
	end

	local function suspended(w: World, tradeId: string): () -> ()
		local actor, revision = assert(w.players[20]), stateOf(w, 20).revision
		local waiting = true
		w.policy = function(_id: number): boolean
			if waiting then
				waiting = false
				coroutine.yield("policy check")
			end
			return true
		end
		local confirm = coroutine.create(function(): Trade.Result
			return w.hub.intent(actor, { kind = "confirm", tradeId = tradeId, revision = revision })
		end)
		expect(select(2, coroutine.resume(confirm))):toBe("policy check")
		return function()
			local resumed, result = coroutine.resume(confirm)
			Spec.is(resumed, true, result.ok, false)
		end
	end

	describe("trade hub viewer projection", function()
		it("projects settlement to the first confirmer without hiding a later refusal", function()
			local w = started()
			expect(call(w, 20, "confirm").ok):toBe(true)
			local completed = panel(w, 11)
			expect(completed.state):toBe(false)
			local reply = replyOf(w, 11)
			Spec.is(reply.phase, "settled", reply.pending, false)
			expect(completed.coin):toBe(110)
			expect(completed.items):toEqual({
				{ itemId = "ore", label = "ore", count = 2 },
				{ itemId = "wood", label = "wood", count = 1 },
			})
			conserved(w)
			Spec.is(open(w, 11, 11).ok, false, replyOf(w, 11).ok, false)
		end)

		it("names both participants and labels each offered stack", function()
			local w = started()
			local state = stateOf(w, 20)
			expect(state.players):toEqual({
				{ userId = 11, displayName = "Player 11" },
				{ userId = 20, displayName = "Player 20" },
			})
			expect(state.offers["11"]):toEqual({ coin = 10, items = { { itemId = "ore", count = 1, label = "ore" } } })
			Spec.is(state.confirms["11"], true, state.confirms["20"], false)
		end)

		it("projects cancellation to the remaining participant after the peer disconnects", function()
			local w = started()
			local before = snapshot(w)
			w.hub.forget(20, assert(w.players[20]))
			w.players[20] = nil
			Spec.is(panel(w, 11).state, false, replyOf(w, 11).phase, "cancelled")
			expect(snapshot(w)):toEqual(before)
		end)

		it("refuses an old-session confirm and clears old feedback after same-character replacement", function()
			local w, id = started()
			local revision = stateOf(w, 20).revision
			replaced(w, 11)
			expect(act(w, 20, "confirm", id, revision).reason):toBe("session_replaced")
			conserved(w)
			Spec.is(w.receipts["trade:" .. id], nil, panel(w, 11).reply, false)
		end)

		it("rejects retries for trades the viewer is not part of", function()
			local w, id = started()
			local viewer = assert(w.players[20])
			expect(act(w, 20, "retry", "elsewhere").reason):toBe("trade_unknown")
			expect(w.hub.intent(viewer, { kind = "retry", tradeId = id, extra = true }).reason):toBe("request_invalid")
			expect(w.hub.intent({ UserId = 20 }, { kind = "retry", tradeId = id }).reason):toBe("session_unavailable")
		end)
	end)

	describe("trade hub yielding policy checks", function()
		it("cannot confirm an unseen offer revision after a yielding policy check", function()
			local w, id = started()
			local revision = stateOf(w, 20).revision
			local before = snapshot(w)
			local resume = suspended(w, id)
			expect(call(w, 11, "offer", goods(30, "ore", 2)).ok):toBe(true)
			resume()
			local state = stateOf(w, 11)
			Spec.is(state.revision, revision + 1, state.phase, "open", state.offers["11"].coin, 30)
			Spec.is(state.confirms["11"], false, state.confirms["20"], false)
			expect(w.receipts["trade:" .. id]):toBeNil()
			expect(snapshot(w)):toEqual(before)
		end)

		it("refuses an old participant instance or lease after confirmation yields in policy", function()
			for _, replaceLease in { false, true } do
				local w, id = started()
				local before = snapshot(w)
				local resume = suspended(w, id)
				if replaceLease then
					replaced(w, 20)
				else
					w.players[20] = { UserId = 20 }
				end
				resume()
				expect(w.receipts["trade:" .. id]):toBeNil()
				expect(snapshot(w)):toEqual(before)
			end
		end)

		it("does not revive a cancelled trade after confirmation yields in the policy check", function()
			local w, id = started()
			local before = snapshot(w)
			local resume = suspended(w, id)
			expect(call(w, 11, "cancel").ok):toBe(true)
			resume()
			Spec.is(panel(w, 11).state, false, panel(w, 20).state, false, w.receipts["trade:" .. id], nil)
			expect(snapshot(w)):toEqual(before)
		end)

		it("leaves accounts unchanged when disconnect or expiry interrupts the policy check", function()
			for _, disconnect in { false, true } do
				local w, id = started()
				local state = stateOf(w, 20)
				local actor = assert(w.players[20])
				local before = snapshot(w)
				local resume = suspended(w, id)
				if disconnect then
					w.hub.forget(20, actor)
					w.players[20], w.contexts[20] = nil, nil
				else
					w.now = assert(state.expiresAt)
				end
				resume()
				Spec.is(panel(w, 11).state, false, w.receipts["trade:" .. id], nil)
				expect(snapshot(w)):toEqual(before)
			end
		end)
	end)

	describe("trade hub capacity and session fences", function()
		it("refuses a full recipient inventory without holds and admits an exchange that frees its slot", function()
			for _, freesSlot in { false, true } do
				local w, id = started()
				local fillers = CAPACITY - 1
				for index = 1, fillers do
					w.profiles[20].account.inventory["filler_" .. index] = 1
				end
				if freesSlot then
					expect(call(w, 20, "offer", goods(20, "wood", 2)).ok):toBe(true)
					review(w)
				end
				local before = snapshot(w)
				local result = call(w, 20, "confirm")
				expect(result.ok):toBe(freesSlot)
				if not freesSlot then
					Spec.is(result.reason, "capacity_or_ownership", w.receipts["trade:" .. id], nil)
					expect(snapshot(w)):toEqual(before)
				end
				for index = 1, fillers do
					expect(w.profiles[20].account.inventory["filler_" .. index]):toBe(1)
				end
				conserved(w)
			end
		end)

		it("cancels once when a session changes during the first held account save", function()
			local w, id = started()
			local revision = stateOf(w, 20).revision
			w.onSave = function(userId: number)
				if userId == 11 then
					w.onSave = nil
					replaced(w, 20)
				end
			end
			expect(act(w, 20, "confirm", id, revision).ok):toBe(false)
			conserved(w)
			expect(w.receipts["trade:" .. id].phase):toBe("cancelled")
			expect(w.profiles[11].recorded[("trade:%s:refund:11"):format(id)]):toBe(true)
		end)

		it("reserves both participants before a yielding receipt lookup and refuses a concurrent invite", function()
			local w = world()
			local read = w.read
			local first = true
			w.read = function(key: string): Trade.ReceiptOutcome
				if first then
					first = false
					coroutine.yield("receipt read")
				end
				return read(key)
			end
			local job = coroutine.create(function(): Trade.Result
				return open(w, 11, 20)
			end)
			Spec.is(select(2, coroutine.resume(job)), "receipt read", open(w, 20, 11).ok, false)
			local resumed, result = coroutine.resume(job)
			Spec.is(resumed, true, result.ok, true, stateOf(w, 11).tradeId, stateOf(w, 20).tradeId)
			Spec.is(call(w, 20, "cancel").ok, true, act(w, 11, "cancel", result.tradeId, 0).ok, false)
			conserved(w)
		end)

		it("never delivers a committed offer into the other character on the same account", function()
			local w = world()
			local read, write = w.read, w.write
			local crashed = false
			w.read = function(key: string): Trade.ReceiptOutcome
				return if crashed then UNREAD else read(key)
			end
			w.write = function(key: string, apply: Change): Trade.ReceiptOutcome
				local result = write(key, apply)
				local value = TradeHost.receipts.project(result.value)
				if result.ok and value ~= nil and value.phase == "committed" then
					crashed = true
					error("crash after decision")
				end
				return result
			end
			local id = ready(w)
			expect(call(w, 20, "confirm").pending):toBe(true)
			local original, held = assert(w.contexts[20]), w.profiles[20]
			w.contexts[20] = Spec.context(20, "character-20-alt", "other-character")
			local unrelated = TradeHost.profile(0, {})
			w.profiles[20] = unrelated
			w.read, w.write = read, write
			w = restart(w)
			w.hub.projection(11)
			Spec.is(w.profiles[20], unrelated, w.profiles[20].account.inventory.ore, nil)
			w.contexts[20], w.profiles[20] = original, held
			w.hub.projection(20)
			conserved(w)
			expect(w.receipts["trade:" .. id].phase):toBe("resolved")
		end)
	end)

	describe("trade hub recovery", function()
		it("recovers an interrupted hold from an admitted pointer and never grants twice", function()
			local w, id = started()
			holdUnsaved(w)
			expect(assert(w.durable[11].account.pending)[id]).never:toBeNil()
			for userId, profile in w.durable do
				w.profiles[userId] = copy(profile)
			end
			w = restart(w)
			w.hub.projection(11)
			conserved(w)
			local before = snapshot(w)
			expect(act(w, 20, "retry", id).ok):toBe(false)
			expect(snapshot(w)):toEqual(before)
		end)

		it("releases recovery ownership after unavailable reads and unexpected account failures", function()
			local w, id = started()
			holdUnsaved(w)
			local read = w.read
			local unavailable = true
			w.read = function(key: string): Trade.ReceiptOutcome
				return if unavailable then UNREAD else read(key)
			end
			w = restart(w)
			w.hub.projection(11)
			local function retry(): Trade.Result
				return act(w, 11, "retry", id)
			end
			expect(retry().reason):toBe("receipt_unavailable")
			unavailable = false
			local update = w.update
			w.update = function(): ()
				error("profile update failed")
			end
			expect(retry().reason):toBe("hold_pending")
			w.update = update
			local clock = w.clock
			w.clock = function(): number
				error("clock failed")
			end
			expect(retry().reason):toBe("recovery_pending")
			w.clock = clock
			expect(retry().ok):toBe(true)
			conserved(w)
		end)

		it("serializes cancellation before its read and refunds a prepared hold once", function()
			local w, id = started()
			holdUnsaved(w)
			local read = w.read
			local suspend = true
			w.read = function(key: string): Trade.ReceiptOutcome
				local result = read(key)
				if suspend then
					suspend = false
					coroutine.yield("cancel read")
				end
				return result
			end
			local reader = coroutine.create(function(): Trade.Result
				return call(w, 20, "cancel")
			end)
			expect(select(2, coroutine.resume(reader))):toBe("cancel read")
			expect(act(w, 11, "retry", id).reason):toBe("trade_busy")
			local resumed, result = coroutine.resume(reader)
			assert(resumed, result)
			expect(result.reason):toBe("trade_cancelled")
			Spec.is(w.receipts["trade:" .. id].phase, "cancelled", w.profiles[11].account.coin, 100)
			Spec.is(w.profiles[20].account.coin, 100, act(w, 11, "retry", id).reason, "trade_unknown")
			conserved(w)
		end)
	end)
end
