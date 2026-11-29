--!strict

local Bdd = require("@verify/src/bdd")
local Exchange = require("../core/trade/exchange")
local Receipt = require("../core/trade/receipt")
local Trade = require("./trade")
local Transfer = require("./profile-transfer")
local Verify = require("@verify/src/core")

type Account = Trade.Account
type Profile = { account: Account, recorded: { [string]: boolean }, group: string }
type Position = { x: number, y: number, z: number }
type Surface = {
	read update: (Trade.Context, (Profile) -> Profile?) -> boolean,
	read save: (Trade.Context) -> boolean,
}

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

local function seed(coin: number, inventory: { [string]: number }): Profile
	return { account = { coin = coin, inventory = inventory, pending = {} }, recorded = {}, group = "alpha" }
end

type World = {
	now: number,
	sequence: number,
	profiles: { [number]: Profile },
	durable: { [number]: Profile },
	receipts: { [string]: Receipt.Projected },
	players: { [number]: Trade.Subject? },
	positions: { [number]: Position },
	allowed: { [number]: boolean? },
	failSave: { [number]: boolean? },
	ambiguous: boolean,
	readBlocked: boolean,
	onSave: ((number) -> ())?,
	onReceiptWrite: ((Receipt.Projected) -> ())?,
	scheduled: { () -> () },
}
type Store = {
	getOutcome: (string) -> Trade.ReceiptOutcome,
	updateOutcome: (string, (Receipt.Projected?) -> Receipt.Projected?) -> Trade.ReceiptOutcome,
}

local function world(): (World, Trade.Dependencies<Profile, Surface>, Store)
	local w: World = {
		now = 100,
		sequence = 0,
		profiles = { [11] = seed(100, { ore = 3 }), [20] = seed(100, { wood = 2 }) },
		durable = {},
		receipts = {},
		players = { [11] = { UserId = 11 }, [20] = { UserId = 20 } },
		positions = { [11] = { x = 0, y = 0, z = 0 }, [20] = { x = 6, y = 0, z = 0 } },
		allowed = { [11] = true, [20] = true },
		failSave = {},
		ambiguous = false,
		readBlocked = false,
		onSave = nil,
		onReceiptWrite = nil,
		scheduled = {},
	}
	local surface: Surface = {
		update = function(context: Trade.Context, apply: (Profile) -> Profile?): boolean
			local profile = w.profiles[context.userId]
			if profile == nil then
				return false
			end
			local nextProfile = apply(profile)
			if nextProfile == nil then
				return false
			end
			w.profiles[context.userId] = nextProfile
			return true
		end,
		save = function(context: Trade.Context): boolean
			if w.failSave[context.userId] then
				return false
			end
			w.durable[context.userId] = w.profiles[context.userId]
			local hook = w.onSave
			if hook ~= nil then
				hook(context.userId)
			end
			return true
		end,
	}
	local store: Store = {
		getOutcome = function(key: string): Trade.ReceiptOutcome
			if w.readBlocked then
				return { ok = false, value = nil }
			end
			return { ok = true, value = w.receipts[key] }
		end,
		updateOutcome = function(key: string, apply: (Receipt.Projected?) -> Receipt.Projected?): Trade.ReceiptOutcome
			local nextValue = apply(w.receipts[key])
			if nextValue == nil then
				return { ok = false, value = nil, reason = "callback_cancelled" }
			end
			w.receipts[key] = nextValue
			local hook = w.onReceiptWrite
			if hook ~= nil then
				hook(nextValue)
			end
			if w.ambiguous then
				w.ambiguous = false
				return { ok = false, value = nil, reason = "ambiguous" }
			end
			return { ok = true, value = nextValue }
		end,
	}
	local function contextFor(userId: number): Trade.Context?
		return if w.players[userId] ~= nil
			then {
				userId = userId,
				characterId = "character-" .. userId,
				key = "profile-" .. userId,
				sessionId = "session-" .. userId,
				acquisitionId = "acquisition-" .. userId,
				leaseRevision = 1,
			}
			else nil
	end
	local deps: Trade.Dependencies<Profile, Surface> = {
		profiles = surface,
		receipts = store,
		contextFor = contextFor,
		playerFor = function(userId: number): Trade.Subject?
			return w.players[userId]
		end,
		positionFor = function(userId: number): Trade.Location?
			return w.positions[userId]
		end,
		allowed = function(userId: number): boolean
			return w.allowed[userId] == true
		end,
		tradeable = function(_userId: number, _profile: Profile, itemId: string, _count: number): boolean
			return itemId ~= "bound"
		end,
		newId = function(): string
			w.sequence += 1
			return "exchange-" .. w.sequence
		end,
		clock = function(): number
			return w.now
		end,
		schedule = function(_seconds: number, callback: () -> ())
			table.insert(w.scheduled, callback)
		end,
	}
	return w, deps, store
end

local function profileFor(w: World)
	return function(_surface: Surface, resolve: (number) -> Trade.Context?, id: number): (Profile?, Trade.Context?)
		local context = resolve(id)
		return if context ~= nil then w.profiles[id] else nil, context
	end
end

local function hosted(w: World)
	return Trade.configure({
		exchange = exchange,
		receipts = receipts,
		account = function(profile: Profile): Account
			return profile.account
		end,
		withAccount = function(profile: Profile, account: Account): Profile
			return { account = account, recorded = profile.recorded, group = profile.group }
		end,
		capacity = function(_profile: Profile): number
			return 8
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
		related = function(first: Profile, second: Profile): boolean
			return first.group == second.group
		end,
		recorded = function(profile: Profile, id: string): boolean
			return profile.recorded[id] == true
		end,
		profileFor = profileFor(w),
		commit = function(
			surface: Surface,
			context: Trade.Context,
			id: string,
			effect: Trade.Effect<Profile>
		): Transfer.Result
			local outcome: Transfer.Outcome = "rejected"
			local reason: string? = "no_profile"
			local applied = surface.update(context, function(profile: Profile): Profile?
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
				return { account = nextProfile.account, recorded = recorded, group = nextProfile.group }
			end)
			if not applied and outcome ~= "replayed" then
				return { ok = false, outcome = "rejected", reason = reason }
			end
			if not surface.save(context) then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			return { ok = true, outcome = outcome }
		end,
		receiptKey = function(id: string): string
			return "receipt:" .. id
		end,
		transactionId = function(id: string, phase: string, user: number): string
			return ("%s:%s:%d"):format(id, phase, user)
		end,
		maxCoin = 1000000,
		maxUserId = 1000,
		maxStack = 9999,
		maxDistance = 12,
		idLimit = 64,
		maxRecoverySlots = 32,
		maxCompleted = 8,
		rateWindowSec = 1,
		rateLimit = 10,
		tradeTtlSec = 120,
	})
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function scene()
		local w, deps, store = world()
		local configured = hosted(w)
		local s = {
			w = w,
			deps = deps,
			store = store,
			host = configured,
			service = assert(configured.create(deps)),
		}
		function s.restart(): Trade.Service
			s.service = assert(configured.create(deps))
			return s.service
		end
		function s.offer(
			id: string,
			userId: number,
			revision: number,
			coin: number,
			items: { Exchange.Stack }
		): Trade.Result
			return s.service.intent(assert(w.players[userId]), {
				kind = "offer",
				tradeId = id,
				revision = revision,
				offer = { coin = coin, items = items },
			})
		end
		function s.act(userId: number, kind: string, id: string, revision: number): Trade.Result
			return s.service.intent(assert(w.players[userId]), { kind = kind, tradeId = id, revision = revision })
		end
		function s.ready(): string
			local opened = s.service.intent(assert(w.players[11]), { kind = "open", targetUserId = 20 })
			assert(opened.ok, opened.reason)
			local id = assert(opened.tradeId)
			assert(s.offer(id, 11, 0, 5, { { itemId = "ore", count = 2 } }).ok)
			assert(s.offer(id, 20, 1, 20, { { itemId = "wood", count = 1 } }).ok)
			for _, userId in { 11, 20 } do
				assert(s.act(userId, "lock", id, 2).ok)
			end
			return id
		end
		function s.totals(): { number }
			local coin, ore, wood = 0, 0, 0
			for _, profile in w.profiles do
				coin += profile.account.coin
				ore += profile.account.inventory.ore or 0
				wood += profile.account.inventory.wood or 0
			end
			return { coin, ore, wood }
		end
		return s
	end

	describe("trade host durable two-account exchange", function()
		it("settles a reviewed revision once through two holds, one receipt and two grants", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			w.ambiguous = true
			expect(s.act(11, "confirm", id, 2).ok):toBe(true)
			expect(s.act(20, "confirm", id, 2).ok):toBe(true)
			expect(w.receipts["receipt:" .. id].phase):toBe("resolved")
			expect(assert(s.service.state(id)).phase):toBe("settled")
			expect(w.profiles[11].account.coin):toBe(115)
			expect(w.profiles[20].account.coin):toBe(85)
			expect(w.profiles[11].account.inventory):toEqual({ ore = 1, wood = 1 })
			expect(w.profiles[20].account.inventory):toEqual({ ore = 2, wood = 1 })
			expect(s.totals()):toEqual({ 200, 3, 2 })
			for _, userId in { 11, 20 } do
				expect(w.durable[userId].recorded[("%s:hold:%d"):format(id, userId)]):toBe(true)
				expect(w.durable[userId].recorded[("%s:grant:%d"):format(id, userId)]):toBe(true)
			end
			expect(s.service.recover(id, 11).ok):toBe(true)
			expect(s.act(20, "confirm", id, 2).ok):toBe(false)
			expect(s.totals()):toEqual({ 200, 3, 2 })
		end)

		it("keeps consent tied to the exact revision and refuses forged or unsafe offers", function()
			local s = scene()
			local w = s.w
			local id = assert(s.service.intent(assert(w.players[11]), { kind = "open", targetUserId = 20 }).tradeId)
			expect(s.offer(id, 11, 0, 5, { { itemId = "ore", count = 2 } }).ok):toBe(true)
			expect(s.act(11, "lock", id, 1).ok):toBe(true)
			expect(s.offer(id, 20, 1, 20, { { itemId = "wood", count = 1 } }).ok):toBe(true)
			expect(next(assert(s.service.state(id)).locks)):toBeNil()
			expect(s.act(11, "confirm", id, 1).ok):toBe(false)
			expect(s.offer(id, 11, 2, math.nan, {}).ok):toBe(false)
			expect(s.offer(id, 11, 2, 0, { { itemId = "bound", count = 1 } }).ok):toBe(true)
			expect(s.act(11, "lock", id, 3).ok):toBe(true)
			expect(s.act(20, "lock", id, 3).ok):toBe(true)
			expect(s.act(11, "confirm", id, 3).ok):toBe(true)
			expect(s.act(20, "confirm", id, 3).ok):toBe(false)
			expect(w.receipts["receipt:" .. id]):toBeNil()
			expect(s.totals()):toEqual({ 200, 3, 2 })
		end)

		it("holds on a failed account save and recovers without a duplicate grant", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			w.failSave[20] = true
			assert(s.act(11, "confirm", id, 2).ok)
			local pending = s.act(20, "confirm", id, 2)
			expect(pending.ok):toBe(false)
			expect(pending.pending):toBe(true)
			expect(w.receipts["receipt:" .. id].phase):toBe("prepared")
			w.failSave[20] = nil
			local restarted = s.restart()
			expect(restarted.recover(id, 11).ok):toBe(true)
			expect(restarted.recover(id, 11).ok):toBe(true)
			expect(s.totals()):toEqual({ 200, 3, 2 })
		end)

		it(
			"keeps a committed receipt pending across grant failure and disconnect, then grants once on return",
			function()
				local s = scene()
				local w = s.w
				local id = s.ready()
				w.onSave = function(userId: number)
					if userId == 20 then
						w.onSave = nil
						w.failSave[20] = true
					end
				end
				assert(s.act(11, "confirm", id, 2).ok)
				expect(s.act(20, "confirm", id, 2).pending):toBe(true)
				expect(w.receipts["receipt:" .. id].phase):toBe("committed")
				w.players[20] = nil
				expect(s.service.recover(id, 11).pending):toBe(true)
				w.players[20] = { UserId = 20 }
				w.failSave[20] = nil
				expect(s.service.recover(id, 11).ok):toBe(true)
				expect(s.service.recover(id, 11).ok):toBe(true)
				expect(s.totals()):toEqual({ 200, 3, 2 })
			end
		)

		it("refunds a failed second hold once after the receipt is cancelled", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			w.onSave = function(userId: number)
				if userId == 11 then
					w.onSave = nil
					local drained = table.clone(w.profiles[20].account)
					drained.coin = 0
					w.profiles[20] = { account = drained, recorded = w.profiles[20].recorded, group = "alpha" }
				end
			end
			assert(s.act(11, "confirm", id, 2).ok)
			expect(s.act(20, "confirm", id, 2).ok):toBe(false)
			expect(w.receipts["receipt:" .. id].phase):toBe("cancelled")
			expect(w.profiles[11].account.coin):toBe(100)
			expect(w.profiles[11].account.inventory.ore):toBe(3)
			expect(assert(s.service.state(id)).phase):toBe("cancelled")
			s.service.recover(id, 11)
			expect(w.profiles[11].account.coin):toBe(100)
			expect(w.profiles[11].account.inventory.ore):toBe(3)
		end)

		it("fails closed on an unreadable or mismatched durable decision", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			assert(s.act(11, "confirm", id, 2).ok)
			w.readBlocked = true
			expect(s.act(20, "confirm", id, 2).pending):toBe(true)
			expect(s.totals()):toEqual({ 200, 3, 2 })
			w.readBlocked = false
			w.receipts["receipt:" .. id] = {
				tradeId = id,
				players = { 11, 20 },
				offers = { [11] = { coin = 1000, items = {} }, [20] = { coin = 0, items = {} } },
				revision = 2,
				phase = "committed",
				characters = { [11] = "character-11", [20] = "character-20" },
				expiresAt = w.now + 120,
				grants = {},
			}
			expect(s.service.recover(id, 11).reason):toBe("receipt_invalid")
			expect(s.totals()):toEqual({ 200, 3, 2 })
		end)

		it("holds malformed durable receipts without replacing them or moving either account", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			assert(s.act(11, "confirm", id, 2).ok)
			local read, update = s.store.getOutcome, s.store.updateOutcome
			local writes = 0
			s.store.getOutcome = function(_key: string): Trade.ReceiptOutcome
				return { ok = true, value = { phase = "prepared" } }
			end
			s.store.updateOutcome = function(key: string, apply): Trade.ReceiptOutcome
				writes += 1
				return update(key, apply)
			end
			local held = s.act(20, "confirm", id, 2)
			s.store.getOutcome, s.store.updateOutcome = read, update
			expect(held.ok):toBe(false)
			expect(held.pending):toBe(true)
			expect(held.reason):toBe("receipt_invalid")
			expect(writes):toBe(0)
			expect(w.profiles[11].account.coin):toBe(100)
			expect(w.profiles[20].account.coin):toBe(100)
			expect(w.profiles[11].account.inventory.ore):toBe(3)
			expect(w.profiles[20].account.inventory.wood):toBe(2)
		end)

		it("refuses self, unrelated, distant, malformed, unleased and rate-flooded invitations", function()
			local s = scene()
			local w = s.w
			local first = assert(w.players[11])
			local function open(target: unknown, extra: boolean?): boolean
				return s.service.intent(first, { kind = "open", targetUserId = target, extra = extra }).ok
			end
			expect(open(11)):toBe(false)
			w.positions[20].x = 20
			expect(open(20)):toBe(false)
			w.positions[20] = { x = 6, y = 20, z = 0 }
			expect(open(20)):toBe(false)
			w.positions[20] = { x = 6, y = 0, z = 0 }
			w.profiles[20] = { account = w.profiles[20].account, recorded = {}, group = "beta" }
			expect(open(20)):toBe(false)
			w.profiles[20] = { account = w.profiles[20].account, recorded = {}, group = "alpha" }
			w.players[20] = nil
			expect(open(20)):toBe(false)
			w.players[20] = { UserId = 20 }
			expect(open("20")):toBe(false)
			expect(open(20, true)):toBe(false)
			for _ = 1, s.host.RATE_LIMIT do
				s.service.intent(first, { kind = "unknown" })
			end
			expect(open(20)):toBe(false)
		end)

		it("refuses every state change at distance and settles only once both parties are near again", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			w.positions[20].x = 40
			expect(s.act(11, "confirm", id, 2).reason):toBe("trade_unavailable")
			expect(s.offer(id, 20, 2, 1, {}).reason):toBe("trade_unavailable")
			expect(assert(s.service.state(id)).phase):toBe("locked")
			w.positions[20].x = 6
			expect(s.act(11, "confirm", id, 2).ok):toBe(true)
			expect(s.act(20, "confirm", id, 2).ok):toBe(true)
			expect(assert(s.service.state(id)).phase):toBe("settled")
			expect(w.profiles[11].account.inventory.wood):toBe(1)
			expect(s.totals()):toEqual({ 200, 3, 2 })
		end)

		it("resumes each durable hold and grant boundary from an admitted account pointer", function()
			for boundary = 1, 4 do
				local s = scene()
				local w = s.w
				local id = s.ready()
				local writes = 0
				w.onSave = function()
					writes += 1
					if writes == boundary then
						error("process_stopped")
					end
				end
				assert(s.act(11, "confirm", id, 2).ok)
				expect(s.act(20, "confirm", id, 2).pending):toBe(true)
				w.onSave = nil
				for userId, profile in w.durable do
					w.profiles[userId] = profile
				end
				local restarted = s.restart()
				restarted.admit(11)
				restarted.admit(20)
				expect(w.receipts["receipt:" .. id].phase):toBe("resolved")
				expect(assert(w.durable[11].account.pending)[id]):toBeNil()
				expect(assert(w.durable[20].account.pending)[id]):toBeNil()
				expect(s.totals()):toEqual({ 200, 3, 2 })
			end
		end)

		it("resumes after the committed receipt precedes both grants", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			w.onReceiptWrite = function(receipt: Receipt.Projected)
				if receipt.phase == "committed" then
					w.readBlocked = true
					error("process_stopped")
				end
			end
			assert(s.act(11, "confirm", id, 2).ok)
			expect(s.act(20, "confirm", id, 2).pending):toBe(true)
			expect(w.receipts["receipt:" .. id].phase):toBe("committed")
			w.onReceiptWrite, w.readBlocked = nil, false
			local restarted = s.restart()
			restarted.admit(11)
			restarted.admit(20)
			expect(w.receipts["receipt:" .. id].phase):toBe("resolved")
			expect(s.totals()):toEqual({ 200, 3, 2 })
		end)

		it("grants separately admitted players on different servers after a committed crash", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			w.onReceiptWrite = function(receipt: Receipt.Projected)
				if receipt.phase == "committed" then
					w.readBlocked = true
					error("process_stopped")
				end
			end
			assert(s.act(11, "confirm", id, 2).ok)
			expect(s.act(20, "confirm", id, 2).pending):toBe(true)
			w.onReceiptWrite, w.readBlocked = nil, false
			local first, second = w.players[11], w.players[20]
			w.players[20] = nil
			local serverX = s.restart()
			expect(assert(serverX.admit(11).outcomes)[id].pending):toBe(true)
			expect(w.receipts["receipt:" .. id].grants[11]):toBe(true)
			expect(assert(w.profiles[11].account.pending)[id]):toBeNil()
			w.players[11], w.players[20] = nil, second
			local serverY = s.restart()
			expect(assert(serverY.admit(20).outcomes)[id].ok):toBe(true)
			expect(w.receipts["receipt:" .. id].phase):toBe("resolved")
			expect(assert(w.profiles[20].account.pending)[id]):toBeNil()
			w.players[11] = first
			serverX.admit(11)
			serverY.admit(20)
			expect(s.totals()):toEqual({ 200, 3, 2 })
			expect(w.profiles[11].account.inventory.wood):toBe(1)
			expect(w.profiles[20].account.inventory.ore):toBe(2)
		end)

		it("cancels without proximity, on player removal, and at the scheduled expiry", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			w.positions[20].x = 40
			expect(s.act(11, "cancel", id, 2).ok):toBe(true)
			w.positions[20].x = 6
			local second = s.ready()
			expect(s.service.playerRemoving(assert(w.players[20])).ok):toBe(true)
			expect(assert(s.service.state(second)).phase):toBe("cancelled")
			local third = s.ready()
			w.now = 100 + s.host.TRADE_TTL_SEC
			w.scheduled[3]()
			expect(assert(s.service.state(third)).phase):toBe("cancelled")
			expect(s.totals()):toEqual({ 200, 3, 2 })
		end)

		it("refunds a held offer when a partner leaves during the save", function()
			local s = scene()
			local w = s.w
			local id = s.ready()
			w.onSave = function(userId: number)
				if userId == 11 then
					w.onSave = nil
					s.service.playerRemoving(assert(w.players[20]))
				end
			end
			assert(s.act(11, "confirm", id, 2).ok)
			expect(s.act(20, "confirm", id, 2).ok):toBe(false)
			expect(w.receipts["receipt:" .. id].phase):toBe("cancelled")
			expect(assert(w.durable[11].account.pending)[id]):toBeNil()
			expect(s.totals()):toEqual({ 200, 3, 2 })
		end)
	end)

	describe("trade host remote mount", function()
		it("serves one intent remote, pauses with a refusal and disposes every subscription", function()
			local s = scene()
			local w = s.w
			local served: string? = nil
			local handle: ((Trade.Subject, unknown) -> ())? = nil
			local replies: { Trade.Result } = {}
			local paused, disposed = false, 0
			local function subscription(): () -> ()
				return function()
					disposed += 1
				end
			end
			local function wire(schedule: ((number, () -> ()) -> ())?): Trade.MountDependencies<Profile, Surface>
				return {
					profiles = s.deps.profiles,
					receipts = s.deps.receipts,
					contextFor = s.deps.contextFor,
					playerFor = s.deps.playerFor,
					positionFor = s.deps.positionFor,
					allowed = s.deps.allowed,
					tradeable = s.deps.tradeable,
					clock = s.deps.clock,
					newId = function(): string
						return "remote-trade"
					end,
					schedule = schedule,
					bus = {
						serve = function(name: string, callback: (Trade.Subject, unknown) -> ()): () -> ()
							served, handle = name, callback
							return subscription()
						end,
					},
					result = function(_player: Trade.Subject, response: Trade.Result)
						table.insert(replies, response)
					end,
					onProfileAdmitted = function(_admit: (number) -> Trade.Result): () -> ()
						return subscription()
					end,
					onPlayerRemoving = function(_remove: (Trade.Subject) -> Trade.Result): () -> ()
						return subscription()
					end,
					paused = function(): boolean
						return paused
					end,
				}
			end
			local mounted = assert(s.host.mount(wire(function() end)))
			expect(served):toBe("TradeIntent")
			local serve = assert(handle)
			serve(assert(w.players[11]), { kind = "open", targetUserId = 20 })
			expect(replies[1].ok):toBe(true)
			expect(replies[1].tradeId):toBe("remote-trade")
			paused = true
			serve(assert(w.players[11]), { kind = "cancel", tradeId = "remote-trade", revision = 0 })
			expect(replies[2].reason):toBe("trade_paused")
			expect(assert(mounted.service.state("remote-trade")).phase):toBe("open")
			mounted.dispose()
			expect(disposed):toBe(3)
			expect(select(2, s.host.mount(wire(nil)))):toBe("remote_unavailable")
		end)
	end)
end
