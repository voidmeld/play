--!strict

local Bdd = require("@verify/src/bdd")
local Exchange = require("../core/trade/exchange")
local Receipt = require("../core/trade/receipt")
local Spec = require("../../tools/fixtures/spec")
local Trade = require("./trade")
local TradeHost = require("../../tools/fixtures/trade-host")
local Verify = require("@verify/src/core")

type Profile = TradeHost.Profile
type Surface = TradeHost.Surface
type World = {
	now: number,
	sequence: number,
	profiles: { [number]: Profile },
	durable: { [number]: Profile },
	receipts: { [string]: Receipt.Projected },
	players: { [number]: Trade.Subject? },
	positions: { [number]: { x: number, y: number, z: number } },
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

local host = TradeHost.host
local UNREAD: Trade.ReceiptOutcome = { ok = false, value = nil }

local function world(): (World, Trade.Dependencies<Profile, Surface>, Store)
	local w: World = {
		now = 100,
		sequence = 0,
		profiles = { [11] = TradeHost.profile(100, { ore = 3 }), [20] = TradeHost.profile(100, { wood = 2 }) },
		durable = {},
		receipts = {},
		players = { [11] = { UserId = 11 }, [20] = { UserId = 20 } },
		positions = { [11] = { x = 0, y = 0, z = 0 }, [20] = { x = 6, y = 0, z = 0 } },
		failSave = {},
		ambiguous = false,
		readBlocked = false,
		onSave = nil,
		onReceiptWrite = nil,
		scheduled = {},
	}
	local store: Store = {
		getOutcome = function(key: string): Trade.ReceiptOutcome
			return if w.readBlocked then UNREAD else { ok = true, value = w.receipts[key] }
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
	local deps: Trade.Dependencies<Profile, Surface> = {
		profiles = {
			profileOf = function(context: Trade.Context): Profile?
				return w.profiles[context.userId]
			end,
			update = function(context: Trade.Context, apply: (Profile) -> Profile?)
				w.profiles[context.userId] = apply(w.profiles[context.userId]) or w.profiles[context.userId]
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
		},
		receipts = store,
		contextFor = function(userId: number): Trade.Context?
			return if w.players[userId] ~= nil then Spec.context(userId) else nil
		end,
		playerFor = function(userId: number): Trade.Subject?
			return w.players[userId]
		end,
		positionFor = function(userId: number): Trade.Location?
			return w.positions[userId]
		end,
		allowed = Spec.always(true),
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

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local TOTAL = { 200, 3, 2 }

	local function scene()
		local w, deps, store = world()
		local s = { deps = deps, store = store, service = assert(host.create(deps)) }
		function s.restart(): Trade.Service
			s.service = assert(host.create(deps))
			return s.service
		end
		type Items = { Exchange.Stack }
		function s.offer(id: string, userId: number, revision: number, coin: number, items: Items): Trade.Result
			local offer = { coin = coin, items = items }
			local request = { kind = "offer", tradeId = id, revision = revision, offer = offer }
			return s.service.intent(assert(w.players[userId]), request)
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
			assert(s.act(11, "lock", id, 2).ok)
			assert(s.act(20, "lock", id, 2).ok)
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
		function s.phase(id: string): string
			return assert(s.service.state(id)).phase
		end
		function s.receipt(id: string): Receipt.Projected
			return w.receipts["trade:" .. id]
		end
		function s.onceSaved(userId: number, act: () -> ())
			w.onSave = function(saved: number)
				if saved == userId then
					w.onSave = nil
					act()
				end
			end
		end
		function s.confirmBoth(id: string): Trade.Result
			assert(s.act(11, "confirm", id, 2).ok)
			return s.act(20, "confirm", id, 2)
		end
		function s.admitBoth()
			local restarted = s.restart()
			restarted.admit(11)
			restarted.admit(20)
		end
		function s.crashAfterDecision(id: string)
			w.onReceiptWrite = function(receipt: Receipt.Projected)
				if receipt.phase == "committed" then
					w.readBlocked = true
					error("process_stopped")
				end
			end
			expect(s.confirmBoth(id).pending):toBe(true)
			w.onReceiptWrite, w.readBlocked = nil, false
		end
		return s, w
	end

	local function started()
		local s, w = scene()
		return s, w, s.ready()
	end

	describe("trade host durable two-account exchange", function()
		it("settles a reviewed revision once through two holds, one receipt and two grants", function()
			local s, w, id = started()
			w.ambiguous = true
			Spec.is(s.act(11, "confirm", id, 2).ok, true, s.act(20, "confirm", id, 2).ok, true)
			Spec.is(s.receipt(id).phase, "resolved", s.phase(id), "settled")
			Spec.is(w.profiles[11].account.coin, 115, w.profiles[20].account.coin, 85)
			expect(w.profiles[11].account.inventory):toEqual({ ore = 1, wood = 1 })
			expect(w.profiles[20].account.inventory):toEqual({ ore = 2, wood = 1 })
			expect(s.totals()):toEqual(TOTAL)
			for _, userId in { 11, 20 } do
				expect(w.durable[userId].recorded[("trade:%s:hold:%d"):format(id, userId)]):toBe(true)
				expect(w.durable[userId].recorded[("trade:%s:grant:%d"):format(id, userId)]):toBe(true)
			end
			Spec.is(s.service.recover(id, 11).ok, true, s.act(20, "confirm", id, 2).ok, false)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("keeps consent tied to the exact revision and refuses forged or unsafe offers", function()
			local s, w = scene()
			local id = assert(s.service.intent(assert(w.players[11]), { kind = "open", targetUserId = 20 }).tradeId)
			expect(s.offer(id, 11, 0, 5, { { itemId = "ore", count = 2 } }).ok):toBe(true)
			expect(s.act(11, "lock", id, 1).ok):toBe(true)
			expect(s.offer(id, 20, 1, 20, { { itemId = "wood", count = 1 } }).ok):toBe(true)
			Spec.is(next(assert(s.service.state(id)).locks), nil, s.act(11, "confirm", id, 1).ok, false)
			expect(s.offer(id, 11, 2, math.nan, {}).ok):toBe(false)
			expect(s.offer(id, 11, 2, 0, { { itemId = "bound", count = 1 } }).ok):toBe(true)
			Spec.is(s.act(11, "lock", id, 3).ok, true, s.act(20, "lock", id, 3).ok, true)
			Spec.is(s.act(11, "confirm", id, 3).ok, true, s.act(20, "confirm", id, 3).ok, false)
			expect(w.receipts["trade:" .. id]):toBeNil()
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("holds on a failed account save and recovers without a duplicate grant", function()
			local s, w, id = started()
			w.failSave[20] = true
			local pending = s.confirmBoth(id)
			Spec.is(pending.ok, false, pending.pending, true)
			expect(s.receipt(id).phase):toBe("prepared")
			w.failSave[20] = nil
			local restarted = s.restart()
			Spec.is(restarted.recover(id, 11).ok, true, restarted.recover(id, 11).ok, true)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it(
			"keeps a committed receipt pending across grant failure and disconnect, then grants once on return",
			function()
				local s, w, id = started()
				s.onceSaved(20, function()
					w.failSave[20] = true
				end)
				Spec.is(s.confirmBoth(id).pending, true, s.receipt(id).phase, "committed")
				w.players[20] = nil
				expect(s.service.recover(id, 11).pending):toBe(true)
				w.players[20] = { UserId = 20 }
				w.failSave[20] = nil
				Spec.is(s.service.recover(id, 11).ok, true, s.service.recover(id, 11).ok, true)
				expect(s.totals()):toEqual(TOTAL)
			end
		)

		it("refunds a failed second hold once after the receipt is cancelled", function()
			local s, w, id = started()
			s.onceSaved(11, function()
				local drained = table.clone(w.profiles[20].account)
				drained.coin = 0
				w.profiles[20] = { account = drained, recorded = w.profiles[20].recorded, group = "alpha" }
			end)
			Spec.is(s.confirmBoth(id).ok, false, s.receipt(id).phase, "cancelled")
			Spec.is(w.profiles[11].account.coin, 100, w.profiles[11].account.inventory.ore, 3)
			expect(s.phase(id)):toBe("cancelled")
			s.service.recover(id, 11)
			Spec.is(w.profiles[11].account.coin, 100, w.profiles[11].account.inventory.ore, 3)
		end)

		it("fails closed on an unreadable or mismatched durable decision", function()
			local s, w, id = started()
			assert(s.act(11, "confirm", id, 2).ok)
			w.readBlocked = true
			expect(s.act(20, "confirm", id, 2).pending):toBe(true)
			expect(s.totals()):toEqual(TOTAL)
			w.readBlocked = false
			w.receipts["trade:" .. id] = {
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
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("holds malformed durable receipts without replacing them or moving either account", function()
			local s, w, id = started()
			assert(s.act(11, "confirm", id, 2).ok)
			local read, update = s.store.getOutcome, s.store.updateOutcome
			local writes = 0
			local malformed: Trade.ReceiptOutcome = { ok = true, value = { phase = "prepared" } }
			s.store.getOutcome = Spec.always(malformed)
			s.store.updateOutcome = function(key: string, apply): Trade.ReceiptOutcome
				writes += 1
				return update(key, apply)
			end
			local held = s.act(20, "confirm", id, 2)
			s.store.getOutcome, s.store.updateOutcome = read, update
			Spec.is(held.ok, false, held.pending, true, held.reason, "receipt_invalid")
			expect(writes):toBe(0)
			Spec.is(w.profiles[11].account.coin, 100, w.profiles[20].account.coin, 100)
			Spec.is(w.profiles[11].account.inventory.ore, 3, w.profiles[20].account.inventory.wood, 2)
		end)

		it("refuses self, unrelated, distant, malformed, unleased and rate-flooded invitations", function()
			local s, w = scene()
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
			w.profiles[20] = TradeHost.profile(100, { wood = 2 }, "beta")
			expect(open(20)):toBe(false)
			w.profiles[20] = TradeHost.profile(100, { wood = 2 })
			w.players[20] = nil
			expect(open(20)):toBe(false)
			w.players[20] = { UserId = 20 }
			Spec.is(open("20"), false, open(20, true), false)
			for _ = 1, host.RATE_LIMIT do
				s.service.intent(first, { kind = "unknown" })
			end
			expect(open(20)):toBe(false)
		end)

		it("refuses every state change at distance and settles only once both parties are near again", function()
			local s, w, id = started()
			w.positions[20].x = 40
			expect(s.act(11, "confirm", id, 2).reason):toBe("trade_unavailable")
			Spec.is(s.offer(id, 20, 2, 1, {}).reason, "trade_unavailable", s.phase(id), "locked")
			w.positions[20].x = 6
			Spec.is(s.act(11, "confirm", id, 2).ok, true, s.act(20, "confirm", id, 2).ok, true)
			Spec.is(s.phase(id), "settled", w.profiles[11].account.inventory.wood, 1)
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("resumes each durable hold and grant boundary from an admitted account pointer", function()
			for boundary = 1, 4 do
				local s, w, id = started()
				local writes = 0
				w.onSave = function()
					writes += 1
					if writes == boundary then
						error("process_stopped")
					end
				end
				expect(s.confirmBoth(id).pending):toBe(true)
				w.onSave = nil
				for userId, profile in w.durable do
					w.profiles[userId] = profile
				end
				s.admitBoth()
				Spec.is(s.receipt(id).phase, "resolved", assert(w.durable[11].account.pending)[id], nil)
				expect(assert(w.durable[20].account.pending)[id]):toBeNil()
				expect(s.totals()):toEqual(TOTAL)
			end
		end)

		it("resumes after the committed receipt precedes both grants", function()
			local s, _, id = started()
			s.crashAfterDecision(id)
			expect(s.receipt(id).phase):toBe("committed")
			s.admitBoth()
			expect(s.receipt(id).phase):toBe("resolved")
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("grants separately admitted players on different servers after a committed crash", function()
			local s, w, id = started()
			s.crashAfterDecision(id)
			local first, second = w.players[11], w.players[20]
			w.players[20] = nil
			local serverX = s.restart()
			Spec.is(assert(serverX.admit(11).outcomes)[id].pending, true, s.receipt(id).grants[11], true)
			expect(assert(w.profiles[11].account.pending)[id]):toBeNil()
			w.players[11], w.players[20] = nil, second
			local serverY = s.restart()
			Spec.is(assert(serverY.admit(20).outcomes)[id].ok, true, s.receipt(id).phase, "resolved")
			expect(assert(w.profiles[20].account.pending)[id]):toBeNil()
			w.players[11] = first
			serverX.admit(11)
			serverY.admit(20)
			expect(s.totals()):toEqual(TOTAL)
			Spec.is(w.profiles[11].account.inventory.wood, 1, w.profiles[20].account.inventory.ore, 2)
		end)

		it("cancels without proximity, on player removal, and at the scheduled expiry", function()
			local s, w, id = started()
			w.positions[20].x = 40
			expect(s.act(11, "cancel", id, 2).ok):toBe(true)
			w.positions[20].x = 6
			local second = s.ready()
			Spec.is(s.service.playerRemoving(assert(w.players[20])).ok, true, s.phase(second), "cancelled")
			local third = s.ready()
			w.now = 100 + host.TRADE_TTL_SEC
			w.scheduled[3]()
			expect(s.phase(third)):toBe("cancelled")
			expect(s.totals()):toEqual(TOTAL)
		end)

		it("refunds a held offer when a partner leaves during the save", function()
			local s, w, id = started()
			s.onceSaved(11, function()
				s.service.playerRemoving(assert(w.players[20]))
			end)
			Spec.is(s.confirmBoth(id).ok, false, s.receipt(id).phase, "cancelled")
			expect(assert(w.durable[11].account.pending)[id]):toBeNil()
			expect(s.totals()):toEqual(TOTAL)
		end)
	end)

	describe("trade host remote mount", function()
		it("serves one intent remote, pauses with a refusal and disposes every subscription", function()
			local s, w = scene()
			local served: string? = nil
			local handle: ((Trade.Subject, unknown) -> ())? = nil
			local replies: { Trade.Result } = {}
			local paused, disposed = false, 0
			local function unsubscribe()
				disposed += 1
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
					newId = Spec.always("remote-trade"),
					schedule = schedule,
					bus = {
						serve = function(name: string, callback: (Trade.Subject, unknown) -> ()): () -> ()
							served, handle = name, callback
							return unsubscribe
						end,
					},
					result = function(_player: Trade.Subject, response: Trade.Result)
						table.insert(replies, response)
					end,
					onProfileAdmitted = Spec.always(unsubscribe),
					onPlayerRemoving = Spec.always(unsubscribe),
					paused = function(): boolean
						return paused
					end,
				}
			end
			local mounted = assert(host.mount(wire(function() end)))
			expect(served):toBe("TradeIntent")
			local serve = assert(handle)
			serve(assert(w.players[11]), { kind = "open", targetUserId = 20 })
			Spec.is(replies[1].ok, true, replies[1].tradeId, "remote-trade")
			paused = true
			serve(assert(w.players[11]), { kind = "cancel", tradeId = "remote-trade", revision = 0 })
			expect(replies[2].reason):toBe("trade_paused")
			expect(assert(mounted.service.state("remote-trade")).phase):toBe("open")
			mounted.dispose()
			Spec.is(disposed, 3, select(2, host.mount(wire(nil))), "remote_unavailable")
		end)
	end)
end
