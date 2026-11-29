--!strict

local Bdd = require("@verify/src/bdd")
local Exchange = require("../core/trade/exchange")
local Receipt = require("../core/trade/receipt")
local Trade = require("./trade")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

type Account = Trade.Account
type Profile = { account: Account, recorded: { [string]: boolean } }
type Surface = { read world: World }
type Read = (string) -> Trade.ReceiptOutcome
type Write = (string, (Receipt.Projected?) -> Receipt.Projected?) -> Trade.ReceiptOutcome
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
	hub: Trade.Hub?,
}

local CAPACITY = 8

local exchange = Exchange.exchange({
	maxItems = 8,
	maxCount = 9999,
	maxCoin = 1000000,
	maxUserId = 1000,
	maxRevision = 1000,
	idLimit = 64,
})
local receipts = Receipt.receipts({
	offer = exchange.offer,
	tradeIdLimit = 64,
	characterIdLimit = 64,
	maxUserId = 1000,
	maxRevision = 1000,
	maxTimestamp = 10000000000,
	maxPointers = 1,
})

local function copy(profile: Profile): Profile
	local pending: { [string]: Receipt.Pointer } = {}
	for id, pointer in profile.account.pending or {} do
		pending[id] = pointer
	end
	return {
		account = { coin = profile.account.coin, inventory = table.clone(profile.account.inventory), pending = pending },
		recorded = table.clone(profile.recorded),
	}
end

local function current(w: World, context: Trade.Context): boolean
	return Transfer.sameSession(w.contexts[context.userId], context)
end

local host = Trade.configure({
	exchange = exchange,
	receipts = receipts,
	account = function(profile: Profile): Account
		return profile.account
	end,
	withAccount = function(profile: Profile, account: Account): Profile
		return { account = account, recorded = profile.recorded }
	end,
	capacity = function(_profile: Profile): number
		return CAPACITY
	end,
	entries = function(bag: { [string]: number }): number
		local count = 0
		for _ in bag do
			count += 1
		end
		return count
	end,
	unboundCount = function(profile: Profile, id: string): number
		return profile.account.inventory[id] or 0
	end,
	related = function(_first: Profile, _second: Profile): boolean
		return true
	end,
	recorded = function(profile: Profile, id: string): boolean
		return profile.recorded[id] == true
	end,
	profileFor = function(
		surface: Surface,
		resolve: (number) -> Trade.Context?,
		id: number
	): (Profile?, Trade.Context?)
		local context = resolve(id)
		if context == nil or not current(surface.world, context) then
			return nil, context
		end
		return surface.world.profiles[id], context
	end,
	commit = function(
		surface: Surface,
		context: Trade.Context,
		id: string,
		effect: Trade.Effect<Profile>
	): Transfer.Result
		local w = surface.world
		if not current(w, context) then
			return { ok = false, outcome = "rejected", reason = "session_replaced" }
		end
		local outcome: Transfer.Outcome = "rejected"
		local reason: string? = "no_profile"
		w.update(context, function(profile: Profile): Profile?
			if profile.recorded[id] then
				outcome, reason = "replayed", nil
				return nil
			end
			local nextProfile, refusal = effect(profile)
			if nextProfile == nil then
				reason = refusal
				return nil
			end
			local recorded = table.clone(nextProfile.recorded)
			recorded[id] = true
			outcome, reason = "committed", nil
			return { account = nextProfile.account, recorded = recorded }
		end)
		if outcome == "rejected" then
			return { ok = false, outcome = "rejected", reason = reason }
		end
		w.durable[context.userId] = copy(w.profiles[context.userId])
		local hook = w.onSave
		if hook ~= nil then
			hook(context.userId)
		end
		if w.fail then
			return { ok = false, outcome = "not_durable", reason = "save_failed" }
		end
		return { ok = true, outcome = outcome }
	end,
	receiptKey = function(id: string): string
		return "trade:" .. id
	end,
	transactionId = function(id: string, phase: string, user: number): string
		return ("trade:%s:%s:%d"):format(id, phase, user)
	end,
	maxCoin = 1000000,
	maxUserId = 1000,
	maxStack = 9999,
	maxDistance = 12,
	idLimit = 64,
	maxRecoverySlots = 32,
	maxCompleted = 8,
	rateWindowSec = 1,
	rateLimit = 20,
	tradeTtlSec = 120,
})

local function context(userId: number, characterId: string, acquisitionId: string, revision: number): Trade.Context
	return table.freeze({
		userId = userId,
		characterId = characterId,
		key = "profile-" .. characterId,
		sessionId = "session-" .. userId,
		acquisitionId = acquisitionId,
		leaseRevision = revision,
	})
end

local function replaced(w: World, userId: number)
	local prior = assert(w.contexts[userId])
	w.contexts[userId] = context(userId, prior.characterId, "replacement", prior.leaseRevision + 1)
end

local function world(): World
	local function seed(coin: number, inventory: { [string]: number }): Profile
		return { account = { coin = coin, inventory = inventory, pending = {} }, recorded = {} }
	end
	local w: World = {
		now = 100,
		sequence = 0,
		profiles = { [11] = seed(100, { ore = 3 }), [20] = seed(100, { wood = 2 }) },
		durable = {},
		contexts = {
			[11] = context(11, "character-11", "admission-11", 1),
			[20] = context(20, "character-20", "admission-20", 1),
		},
		players = { [11] = { UserId = 11 }, [20] = { UserId = 20 } },
		receipts = {},
		fail = false,
		onSave = nil,
		policy = function(_userId: number): boolean
			return true
		end,
		clock = function(): number
			return 0
		end,
		read = function(_key: string): Trade.ReceiptOutcome
			return { ok = false, value = nil }
		end,
		write = function(_key: string, _apply: (Receipt.Projected?) -> Receipt.Projected?): Trade.ReceiptOutcome
			return { ok = false, value = nil }
		end,
		update = function(_target: Trade.Context, _apply: (Profile) -> Profile?) end,
		hub = nil,
	}
	w.clock = function(): number
		return w.now
	end
	w.read = function(key: string): Trade.ReceiptOutcome
		return { ok = true, value = w.receipts[key] }
	end
	w.write = function(key: string, apply: (Receipt.Projected?) -> Receipt.Projected?): Trade.ReceiptOutcome
		local nextValue = apply(w.receipts[key])
		if nextValue == nil then
			return { ok = false, value = nil, reason = "callback_cancelled" }
		end
		w.receipts[key] = nextValue
		return { ok = true, value = nextValue }
	end
	w.update = function(target: Trade.Context, apply: (Profile) -> Profile?)
		assert(current(w, target), "stale lease must not update")
		local nextProfile = apply(w.profiles[target.userId])
		if nextProfile ~= nil then
			w.profiles[target.userId] = nextProfile
		end
	end
	local deps: Trade.HubDependencies<Profile, Surface> = {
		profiles = { world = w },
		receipts = {
			getOutcome = function(key: string): Trade.ReceiptOutcome
				return w.read(key)
			end,
			updateOutcome = function(
				key: string,
				apply: (Receipt.Projected?) -> Receipt.Projected?
			): Trade.ReceiptOutcome
				return w.write(key, apply)
			end,
		},
		contextFor = function(id: number): Trade.Context?
			return w.contexts[id]
		end,
		playerFor = function(id: number): Trade.Subject?
			return w.players[id]
		end,
		positionFor = function(id: number): Trade.Location?
			return if w.players[id] ~= nil then { x = id - 11, y = 0, z = 0 } else nil
		end,
		allowed = function(id: number): boolean
			return w.policy(id)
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
			return w.clock()
		end,
		newId = function(): string
			w.sequence += 1
			return "exchange-" .. w.sequence
		end,
		schedule = function() end,
	}
	w.hub = host.hub(deps)
	return w
end

local function restart(w: World): World
	local fresh = world()
	fresh.profiles, fresh.durable, fresh.contexts = w.profiles, w.durable, w.contexts
	fresh.players, fresh.receipts, fresh.sequence = w.players, w.receipts, w.sequence
	fresh.now, fresh.read, fresh.write = w.now, w.read, w.write
	return fresh
end

local function hub(w: World): Trade.Hub
	return assert(w.hub)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function stateOf(w: World, id: number): Trade.HubState
		local state = assert(hub(w).projection(id)).state
		assert(state ~= false, "trade state expected")
		return state
	end

	local function call(w: World, id: number, kind: string, offer: unknown?): Trade.Result
		local state = stateOf(w, id)
		return hub(w).intent(
			assert(w.players[id]),
			{ kind = kind, tradeId = state.tradeId, revision = state.revision, offer = offer }
		)
	end

	local function ready(w: World): string
		local opened = hub(w).intent(assert(w.players[11]), { kind = "open", targetUserId = 20 })
		expect(opened.ok):toBe(true)
		expect(call(w, 11, "offer", { coin = 10, items = { { itemId = "ore", count = 1 } } }).ok):toBe(true)
		expect(call(w, 20, "offer", { coin = 20, items = { { itemId = "wood", count = 1 } } }).ok):toBe(true)
		expect(call(w, 11, "lock").ok):toBe(true)
		expect(call(w, 20, "lock").ok):toBe(true)
		expect(call(w, 11, "confirm").ok):toBe(true)
		return assert(opened.tradeId)
	end

	local function conserved(w: World)
		local first, second = w.profiles[11].account, w.profiles[20].account
		expect(first.coin + second.coin):toBe(200)
		expect((first.inventory.ore or 0) + (second.inventory.ore or 0)):toBe(3)
		expect((first.inventory.wood or 0) + (second.inventory.wood or 0)):toBe(2)
	end

	local function snapshot(w: World): { Profile }
		return { copy(w.profiles[11]), copy(w.profiles[20]) }
	end

	local function suspendPolicy(w: World, label: string)
		local waiting = true
		w.policy = function(_id: number): boolean
			if waiting then
				waiting = false
				coroutine.yield(label)
			end
			return true
		end
	end

	local function confirming(w: World, actor: Trade.Subject, id: string, revision: number): thread
		return coroutine.create(function(): Trade.Result
			return hub(w).intent(actor, { kind = "confirm", tradeId = id, revision = revision })
		end)
	end

	describe("trade hub viewer projection", function()
		it("projects settlement to the first confirmer without hiding a later refusal", function()
			local w = world()
			ready(w)
			expect(call(w, 20, "confirm").ok):toBe(true)
			local completed = assert(hub(w).projection(11))
			expect(completed.state):toBe(false)
			local reply = completed.reply
			assert(reply ~= false, "terminal reply expected")
			expect(reply.phase):toBe("settled")
			expect(reply.pending):toBe(false)
			expect(completed.coin):toBe(110)
			expect(completed.items):toEqual({
				{ itemId = "ore", label = "ore", count = 2 },
				{ itemId = "wood", label = "wood", count = 1 },
			})
			conserved(w)
			expect(hub(w).intent(assert(w.players[11]), { kind = "open", targetUserId = 11 }).ok):toBe(false)
			local refused = assert(hub(w).projection(11)).reply
			assert(refused ~= false, "refusal reply expected")
			expect(refused.ok):toBe(false)
		end)

		it("names both participants and labels each offered stack", function()
			local w = world()
			ready(w)
			local state = stateOf(w, 20)
			expect(state.players):toEqual({
				{ userId = 11, displayName = "Player 11" },
				{ userId = 20, displayName = "Player 20" },
			})
			expect(state.offers["11"]):toEqual({ coin = 10, items = { { itemId = "ore", count = 1, label = "ore" } } })
			expect(state.confirms["11"]):toBe(true)
			expect(state.confirms["20"]):toBe(false)
		end)

		it("projects cancellation to the remaining participant after the peer disconnects", function()
			local w = world()
			ready(w)
			local before = snapshot(w)
			hub(w).forget(20, assert(w.players[20]))
			w.players[20] = nil
			local cancelled = assert(hub(w).projection(11))
			expect(cancelled.state):toBe(false)
			local reply = cancelled.reply
			assert(reply ~= false, "terminal reply expected")
			expect(reply.phase):toBe("cancelled")
			expect(snapshot(w)):toEqual(before)
		end)

		it("refuses an old-session confirm and clears old feedback after same-character replacement", function()
			local w = world()
			local id = ready(w)
			local revision = stateOf(w, 20).revision
			replaced(w, 11)
			local result = hub(w).intent(assert(w.players[20]), { kind = "confirm", tradeId = id, revision = revision })
			expect(result.reason):toBe("session_replaced")
			conserved(w)
			expect(w.receipts["trade:" .. id]):toBeNil()
			expect(assert(hub(w).projection(11)).reply):toBe(false)
		end)

		it("rejects retries for trades the viewer is not part of", function()
			local w = world()
			local id = ready(w)
			local viewer = assert(w.players[20])
			expect(hub(w).intent(viewer, { kind = "retry", tradeId = "elsewhere" }).reason):toBe("trade_unknown")
			expect(hub(w).intent(viewer, { kind = "retry", tradeId = id, extra = true }).reason):toBe("request_invalid")
			expect(hub(w).intent({ UserId = 20 }, { kind = "retry", tradeId = id }).reason):toBe("session_unavailable")
		end)
	end)

	describe("trade hub yielding policy checks", function()
		it("cannot confirm an unseen offer revision after a yielding policy check", function()
			local w = world()
			local id = ready(w)
			local revision = stateOf(w, 20).revision
			local before = snapshot(w)
			suspendPolicy(w, "policy check")
			local confirm = confirming(w, assert(w.players[20]), id, revision)
			expect(select(2, coroutine.resume(confirm))):toBe("policy check")
			expect(call(w, 11, "offer", { coin = 30, items = { { itemId = "ore", count = 2 } } }).ok):toBe(true)
			local resumed, result = coroutine.resume(confirm)
			expect(resumed):toBe(true)
			expect(result.ok):toBe(false)
			local state = stateOf(w, 11)
			expect(state.revision):toBe(revision + 1)
			expect(state.phase):toBe("open")
			expect(state.offers["11"].coin):toBe(30)
			expect(state.confirms["11"]):toBe(false)
			expect(state.confirms["20"]):toBe(false)
			expect(w.receipts["trade:" .. id]):toBeNil()
			expect(snapshot(w)):toEqual(before)
		end)

		it("refuses an old participant instance or lease after confirmation yields in policy", function()
			for _, replaceLease in { false, true } do
				local w = world()
				local id = ready(w)
				local revision = stateOf(w, 20).revision
				local actor = assert(w.players[20])
				local before = snapshot(w)
				suspendPolicy(w, "policy check")
				local confirm = confirming(w, actor, id, revision)
				expect(select(2, coroutine.resume(confirm))):toBe("policy check")
				if replaceLease then
					replaced(w, 20)
				else
					w.players[20] = { UserId = 20 }
				end
				local resumed, result = coroutine.resume(confirm)
				expect(resumed):toBe(true)
				expect(result.ok):toBe(false)
				expect(w.receipts["trade:" .. id]):toBeNil()
				expect(snapshot(w)):toEqual(before)
			end
		end)

		it("does not revive a cancelled trade after confirmation yields in the policy check", function()
			local w = world()
			local id = ready(w)
			local revision = stateOf(w, 20).revision
			local before = snapshot(w)
			suspendPolicy(w, "policy check")
			local confirm = confirming(w, assert(w.players[20]), id, revision)
			expect(select(2, coroutine.resume(confirm))):toBe("policy check")
			expect(call(w, 11, "cancel").ok):toBe(true)
			local resumed, result = coroutine.resume(confirm)
			expect(resumed):toBe(true)
			expect(result.ok):toBe(false)
			expect(assert(hub(w).projection(11)).state):toBe(false)
			expect(assert(hub(w).projection(20)).state):toBe(false)
			expect(w.receipts["trade:" .. id]):toBeNil()
			expect(snapshot(w)):toEqual(before)
		end)

		it("leaves accounts unchanged when disconnect or expiry interrupts the policy check", function()
			for _, disconnect in { false, true } do
				local w = world()
				local id = ready(w)
				local state = stateOf(w, 20)
				local actor = assert(w.players[20])
				local before = snapshot(w)
				suspendPolicy(w, "policy check")
				local confirm = confirming(w, actor, id, state.revision)
				expect(select(2, coroutine.resume(confirm))):toBe("policy check")
				if disconnect then
					hub(w).forget(20, actor)
					w.players[20], w.contexts[20] = nil, nil
				else
					w.now = assert(state.expiresAt)
				end
				local resumed, result = coroutine.resume(confirm)
				expect(resumed):toBe(true)
				expect(result.ok):toBe(false)
				expect(assert(hub(w).projection(11)).state):toBe(false)
				expect(w.receipts["trade:" .. id]):toBeNil()
				expect(snapshot(w)):toEqual(before)
			end
		end)
	end)

	describe("trade hub capacity and session fences", function()
		it("refuses a full recipient inventory without holds and admits an exchange that frees its slot", function()
			for _, freesSlot in { false, true } do
				local w = world()
				local id = ready(w)
				local fillers = CAPACITY - 1
				for index = 1, fillers do
					w.profiles[20].account.inventory["filler_" .. index] = 1
				end
				if freesSlot then
					expect(call(w, 20, "offer", { coin = 20, items = { { itemId = "wood", count = 2 } } }).ok):toBe(
						true
					)
					expect(call(w, 11, "lock").ok):toBe(true)
					expect(call(w, 20, "lock").ok):toBe(true)
					expect(call(w, 11, "confirm").ok):toBe(true)
				end
				local before = snapshot(w)
				local result = call(w, 20, "confirm")
				expect(result.ok):toBe(freesSlot)
				if not freesSlot then
					expect(result.reason):toBe("capacity_or_ownership")
					expect(w.receipts["trade:" .. id]):toBeNil()
					expect(snapshot(w)):toEqual(before)
				end
				for index = 1, fillers do
					expect(w.profiles[20].account.inventory["filler_" .. index]):toBe(1)
				end
				conserved(w)
			end
		end)

		it("cancels once when a session changes during the first held account save", function()
			local w = world()
			local id = ready(w)
			local revision = stateOf(w, 20).revision
			w.onSave = function(userId: number)
				if userId == 11 then
					w.onSave = nil
					replaced(w, 20)
				end
			end
			local result = hub(w).intent(assert(w.players[20]), { kind = "confirm", tradeId = id, revision = revision })
			expect(result.ok):toBe(false)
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
				return hub(w).intent(assert(w.players[11]), { kind = "open", targetUserId = 20 })
			end)
			expect(select(2, coroutine.resume(job))):toBe("receipt read")
			expect(hub(w).intent(assert(w.players[20]), { kind = "open", targetUserId = 11 }).ok):toBe(false)
			local resumed, result = coroutine.resume(job)
			expect(resumed):toBe(true)
			expect(result.ok):toBe(true)
			expect(stateOf(w, 11).tradeId):toBe(stateOf(w, 20).tradeId)
			expect(call(w, 20, "cancel").ok):toBe(true)
			local stale = { kind = "cancel", tradeId = result.tradeId, revision = 0 }
			expect(hub(w).intent(assert(w.players[11]), stale).ok):toBe(false)
			conserved(w)
		end)

		it("never delivers a committed offer into the other character on the same account", function()
			local w = world()
			local read, write = w.read, w.write
			local crashed = false
			w.read = function(key: string): Trade.ReceiptOutcome
				return if crashed then { ok = false, value = nil } else read(key)
			end
			w.write = function(key: string, apply: (Receipt.Projected?) -> Receipt.Projected?): Trade.ReceiptOutcome
				local result = write(key, apply)
				local value = receipts.project(result.value)
				if result.ok and value ~= nil and value.phase == "committed" then
					crashed = true
					error("crash after decision")
				end
				return result
			end
			local id = ready(w)
			expect(call(w, 20, "confirm").pending):toBe(true)
			local original, held = assert(w.contexts[20]), w.profiles[20]
			w.contexts[20] = context(20, "character-20-alt", "other-character", 1)
			local unrelated: Profile = { account = { coin = 0, inventory = {}, pending = {} }, recorded = {} }
			w.profiles[20] = unrelated
			w.read, w.write = read, write
			w = restart(w)
			hub(w).projection(11)
			expect(w.profiles[20]):toBe(unrelated)
			expect(w.profiles[20].account.inventory.ore):toBeNil()
			w.contexts[20], w.profiles[20] = original, held
			hub(w).projection(20)
			conserved(w)
			expect(w.receipts["trade:" .. id].phase):toBe("resolved")
		end)
	end)

	describe("trade hub recovery", function()
		it("recovers an interrupted hold from an admitted pointer and never grants twice", function()
			local w = world()
			local id = ready(w)
			w.fail = true
			expect(call(w, 20, "confirm").pending):toBe(true)
			expect(assert(w.durable[11].account.pending)[id]).never:toBeNil()
			for userId, profile in w.durable do
				w.profiles[userId] = copy(profile)
			end
			w.fail = false
			w = restart(w)
			hub(w).projection(11)
			conserved(w)
			local before = snapshot(w)
			expect(hub(w).intent(assert(w.players[20]), { kind = "retry", tradeId = id }).ok):toBe(false)
			expect(snapshot(w)):toEqual(before)
		end)

		it("releases recovery ownership after unavailable reads and unexpected account failures", function()
			local w = world()
			local id = ready(w)
			w.fail = true
			expect(call(w, 20, "confirm").pending):toBe(true)
			w.fail = false
			local read = w.read
			local unavailable = true
			w.read = function(key: string): Trade.ReceiptOutcome
				return if unavailable then { ok = false, value = nil } else read(key)
			end
			w = restart(w)
			hub(w).projection(11)
			local viewer = assert(w.players[11])
			local function retry(): Trade.Result
				return hub(w).intent(viewer, { kind = "retry", tradeId = id })
			end
			expect(retry().reason):toBe("receipt_unavailable")
			unavailable = false
			local update = w.update
			w.update = function(_target: Trade.Context, _apply: (Profile) -> Profile?): ()
				local failure: string? = "profile update failed"
				if failure ~= nil then
					error(failure)
				end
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
			local w = world()
			local id = ready(w)
			w.fail = true
			expect(call(w, 20, "confirm").pending):toBe(true)
			w.fail = false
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
			local viewer = assert(w.players[11])
			expect(hub(w).intent(viewer, { kind = "retry", tradeId = id }).reason):toBe("trade_busy")
			local resumed, result = coroutine.resume(reader)
			assert(resumed, result)
			expect(result.reason):toBe("trade_cancelled")
			expect(w.receipts["trade:" .. id].phase):toBe("cancelled")
			expect(w.profiles[11].account.coin):toBe(100)
			expect(w.profiles[20].account.coin):toBe(100)
			expect(hub(w).intent(viewer, { kind = "retry", tradeId = id }).reason):toBe("trade_unknown")
			conserved(w)
		end)
	end)
end
