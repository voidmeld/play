--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Conservation = require("../core/market/conservation")
local Records = require("./social-records")
local Result = require("../kernel/result")
local Scene = require("../../tools/fixtures/persistence/store")
local Settlement = require("./market-settlement")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

local RETENTION = 40000
local TTL = 3600
local book = Books.book({
	listingTtlSec = TTL,
	minFeeBps = 0,
	maxFeeBps = 1000,
	defaultFeeBps = 500,
	maxListings = 200,
	maxReceipts = 400,
	operationRetentionSec = 50000,
	actorWindowSec = 5000,
	maxReceiptsPerOwner = 100,
	maxOperations = 400,
	maxOperationsPerActor = 100,
	maxListingsPerSeller = 20,
	maxCount = 1000,
	maxPrice = 100000,
	maxId = 64,
	maxTime = 100000000,
	maxCoin = 100000000,
	categoryPrefix = "category.",
	maxSearch = 10,
	realms = { north = true, south = true },
})
local wallet = Wallets.wallet({
	claimedWindow = 100,
	healRetentionSec = RETENTION,
	maxPending = 16,
	maxId = 64,
	maxCount = 1000,
	maxCoin = 100000000,
	maxTime = 100000000,
	realms = { north = true, south = true },
})
local audit = Conservation.conservation({ projectBook = book.projectState, projectWallet = wallet.projectState })
local settlement =
	Settlement.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = RETENTION })

type World = {
	values: { [string]: unknown },
	faults: { string },
	clock: number,
	sequence: number,
	wallets: { [number]: Wallets.State },
	unavailable: { [number]: boolean },
	walletFaults: { string },
	walletWrites: number,
	room: { [number]: number },
	onBookUpdate: ((string) -> ())?,
	writes: () -> number,
	store: Records.Store,
	book: Settlement.BookService,
	minted: Conservation.Totals,
	players: { [number]: Settlement.Service },
}

local function faulted(w: World, scene: Scene.Scene): Records.Store
	return {
		read = scene.store.read,
		update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
			local hook = w.onBookUpdate
			if hook ~= nil then
				hook(key)
			end
			local fault = table.remove(w.faults, 1)
			if fault == "fail_before" then
				return Result.fail("store_unavailable")
			end
			local written = scene.store.update(key, function(raw: unknown): unknown
				local value = transform(raw)
				return if fault == "retry" and value ~= nil then transform(raw) else value
			end)
			if written.ok and fault == "commit_then_fail" then
				return Result.fail("reply_lost")
			end
			return written
		end,
	}
end

local function ledger(w: World, store: Records.Store, clock: (() -> number)?): Settlement.BookService
	return assert(Settlement.bookLedger(book, {
		store = store,
		keyFor = function(realm: string, id: string): string
			return "book/" .. realm .. "/" .. id
		end,
		clock = clock or function(): number
			return w.clock
		end,
	}))
end

local function world(): World
	local w: World = {
		values = {},
		faults = {},
		clock = 1000,
		sequence = 0,
		wallets = {},
		unavailable = {},
		walletFaults = {},
		walletWrites = 0,
		room = {},
		onBookUpdate = nil,
		writes = function(): number
			return 0
		end,
		store = Scene.new(function(): number
			return 0
		end).store,
		book = {
			read = function(_realm: string, _id: string): Settlement.BookResult
				return { ok = false, replayed = false, ambiguous = true }
			end,
			apply = function(_realm: string, _id: string, _command: unknown): Settlement.BookResult
				return { ok = false, replayed = false, ambiguous = true }
			end,
		},
		minted = { coin = 0, goods = {} },
		players = {},
	}
	local scene = Scene.new(function(): number
		return w.clock
	end, nil, w.values)
	w.writes = scene.writes
	w.store = faulted(w, scene)
	w.book = ledger(w, w.store)
	local function player(userId: number, coin: number, goods: { [string]: number })
		w.wallets[userId] = assert(wallet.emptyState(userId, coin, goods))
		w.minted.coin += coin
		for id, count in goods do
			w.minted.goods[id] = (w.minted.goods[id] or 0) + count
		end
		w.players[userId] = assert(settlement.create({
			book = w.book,
			wallet = {
				read = function(): Wallets.State?
					return if w.unavailable[userId] then nil else w.wallets[userId]
				end,
				room = function(_id: string): number
					return w.room[userId] or math.huge
				end,
				write = function(state: Wallets.State): boolean
					if table.remove(w.walletFaults, 1) == "fail" then
						return false
					end
					w.wallets[userId] = state
					w.walletWrites += 1
					return true
				end,
			},
			clock = function(): number
				return w.clock
			end,
			newOpId = function(): string
				w.sequence += 1
				return "op-" .. userId .. "-" .. w.sequence
			end,
		}))
	end
	player(11, 0, { ore = 10 })
	player(12, 0, { ore = 10 })
	player(20, 1000, {})
	player(21, 100, {})
	return w
end

local function balanced(w: World): Conservation.Audit
	local accounts = {}
	for _, state in w.wallets do
		table.insert(accounts, state)
	end
	local states = {}
	for _, value in w.values do
		table.insert(states, value)
	end
	return audit.audit(accounts, states, w.minted)
end

local function settleEveryone(w: World)
	for _, userId in { 11, 12, 20, 21 } do
		w.players[userId].heal()
		w.players[userId].claimAll("north", "ore")
	end
end

local LIST = { kind = "list", opId = "l1", actorId = 11, actorRealmId = "north", count = 2, unitPrice = 5 }
local function fill(opId: string, actorId: number)
	return {
		kind = "fill",
		opId = opId,
		actorId = actorId,
		actorRealmId = "north",
		quantity = 2,
		ceilingUnitPrice = 5,
		holdCoin = 10,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("market recovery: settlement conserves value", function()
		it("consigns, fills a bundle across sellers, claims every receipt and balances the burned fee", function()
			local w = world()
			expect(w.players[11].consign("north", "ore", 5, 10).ok):toBe(true)
			expect(w.players[12].consign("north", "ore", 5, 8).ok):toBe(true)
			w.clock += 5
			expect(w.players[20].buy("north", "ore", 7, 10).ok):toBe(true)
			expect(balanced(w).ok):toBe(true)
			settleEveryone(w)
			expect(balanced(w).ok):toBe(true)
			expect(w.wallets[20].goods.ore):toBe(7)
			expect(w.wallets[20].coin):toBe(1000 - (5 * 8 + 2 * 10))
			expect(w.wallets[12].coin):toBe(38)
			expect(w.wallets[11].coin):toBe(19)
			expect(next(w.wallets[20].pending)):toBeNil()
		end)

		it("returns unsold goods once after the listing window and on cancel", function()
			local w = world()
			local listed = w.players[11].consign("north", "ore", 4, 10)
			w.players[12].consign("north", "ore", 3, 10)
			expect(w.players[11].cancel("north", "ore", assert(listed.opId)).ok):toBe(true)
			expect(w.wallets[11].goods.ore):toBe(10)
			w.clock += TTL + 1
			w.players[12].claimAll("north", "ore")
			w.players[12].claimAll("north", "ore")
			expect(w.wallets[12].goods.ore):toBe(10)
			expect(balanced(w).ok):toBe(true)
		end)

		it("lets the second of two racing buyers find no supply and refunds its hold", function()
			local w = world()
			w.players[11].consign("north", "ore", 2, 10)
			local second: Settlement.Outcome? = nil
			w.onBookUpdate = function(_key: string)
				if second == nil then
					w.onBookUpdate = nil
					second = w.players[21].buy("north", "ore", 2, 10)
				end
			end
			local first = w.players[20].buy("north", "ore", 2, 10)
			expect(assert(second).ok):toBe(true)
			expect(first.reason):toBe("no_supply")
			expect(first.pending):toBe(false)
			expect(w.wallets[20].coin):toBe(1000)
			expect(w.wallets[21].coin):toBe(80)
			expect(balanced(w).ok):toBe(true)
		end)

		it("detects a coin or a unit of goods that appears from nowhere", function()
			local w = world()
			w.players[11].consign("north", "ore", 5, 10)
			w.wallets[20] = assert(wallet.emptyState(20, 1001, {}))
			expect(balanced(w).reason):toBe("coin_unbalanced")
			w.wallets[20] = assert(wallet.emptyState(20, 1000, { ore = 1 }))
			expect(balanced(w).reason):toBe("goods_unbalanced:ore")
		end)
	end)

	describe("market recovery: every single-point interruption heals exactly once", function()
		it("holds a committed listing when its wallet disappears and heals when it returns", function()
			local w = world()
			w.onBookUpdate = function()
				w.unavailable[11] = true
			end
			local listed = w.players[11].consign("north", "ore", 4, 10)
			expect(listed.ok):toBe(false)
			expect(listed.pending):toBe(true)
			expect(listed.reason):toBe("wallet_unavailable")
			expect(w.wallets[11].goods.ore):toBe(6)
			expect(w.players[11].heal().reason):toBe("wallet_unavailable")
			w.onBookUpdate = nil
			w.unavailable[11] = false
			expect(w.players[11].heal().ok):toBe(true)
			expect(next(w.wallets[11].pending)):toBeNil()
			expect(w.players[11].heal().ok):toBe(true)
			expect(w.wallets[11].goods.ore):toBe(6)
			expect(balanced(w).ok):toBe(true)
		end)

		local function buyAfter(fault: string?, walletFault: string?): (World, Settlement.Outcome)
			local w = world()
			w.players[11].consign("north", "ore", 5, 10)
			if fault ~= nil then
				table.insert(w.faults, fault)
			end
			if walletFault ~= nil then
				table.insert(w.walletFaults, "ok")
				table.insert(w.walletFaults, walletFault)
			end
			local result = w.players[20].buy("north", "ore", 3, 10)
			expect(balanced(w).ok):toBe(true)
			w.walletFaults, w.faults = {}, {}
			settleEveryone(w)
			expect(balanced(w).ok):toBe(true)
			return w, result
		end

		it("keeps a buy pending when the book write committed but its reply was lost, then settles it", function()
			local w, result = buyAfter("commit_then_fail")
			expect(result.ok):toBe(false)
			expect(result.pending):toBe(true)
			expect(w.wallets[20].goods.ore):toBe(3)
			expect(w.wallets[20].coin):toBe(970)
			expect(next(w.wallets[20].pending)):toBeNil()
		end)

		it("refunds a buy whose book write never landed", function()
			local w, result = buyAfter("fail_before")
			expect(result.pending):toBe(true)
			expect(w.wallets[20].coin):toBe(1000)
			expect(w.wallets[20].goods.ore):toBeNil()
		end)

		it("settles a fill whose transform ran twice under a write conflict", function()
			local w, result = buyAfter("retry")
			expect(result.ok):toBe(true)
			expect(w.wallets[20].goods.ore):toBe(3)
			expect(w.wallets[20].coin):toBe(970)
		end)

		it("recovers a purchase whose wallet claim failed after the book committed", function()
			local w, result = buyAfter(nil, "fail")
			expect(result.ok):toBe(false)
			expect(w.wallets[20].goods.ore):toBe(3)
			expect(w.wallets[20].coin):toBe(970)
		end)

		it("claims once and re-acknowledges when the acknowledgement failed", function()
			local w = world()
			w.players[11].consign("north", "ore", 5, 10)
			w.players[20].buy("north", "ore", 2, 10)
			table.insert(w.faults, "fail_before")
			w.players[11].claimAll("north", "ore")
			expect(w.wallets[11].coin):toBe(19)
			w.players[11].claimAll("north", "ore")
			expect(w.wallets[11].coin):toBe(19)
			expect(balanced(w).ok):toBe(true)
		end)

		it("settles a consign whose listing committed but whose reply was lost", function()
			local w = world()
			table.insert(w.faults, "commit_then_fail")
			expect(w.players[11].consign("north", "ore", 5, 10).pending):toBe(true)
			expect(balanced(w).ok):toBe(true)
			w.players[11].heal()
			expect(next(w.wallets[11].pending)):toBeNil()
			expect(w.wallets[11].goods.ore):toBe(5)
			expect(balanced(w).ok):toBe(true)
		end)

		it("never credits a pending operation past the fence window and never lets it block the heal", function()
			local w = world()
			table.insert(w.faults, "fail_before")
			w.players[11].consign("north", "ore", 5, 10)
			w.clock += RETENTION
			local writes = w.writes()
			expect(w.players[11].heal().ok):toBe(true)
			expect(w.writes()):toBe(writes)
			expect(w.wallets[11].goods.ore):toBe(5)
			expect(next(w.wallets[11].pending)).never:toBeNil()
			expect(balanced(w).ok):toBe(true)
		end)

		it("leaves a receipt whose goods exceed the free room unclaimed and claims the rest", function()
			local w = world()
			w.players[11].consign("north", "ore", 3, 10)
			local second = w.players[11].consign("north", "ore", 4, 12)
			w.players[20].buy("north", "ore", 1, 10)
			w.room[11] = 2
			w.players[11].cancel("north", "ore", assert(second.opId))
			expect(w.players[11].claimAll("north", "ore").ok):toBe(true)
			expect(w.wallets[11].coin):toBe(9)
			expect(w.wallets[11].goods.ore):toBe(3)
			w.room[11] = nil
			w.players[11].claimAll("north", "ore")
			expect(w.wallets[11].goods.ore):toBe(7)
			expect(balanced(w).ok):toBe(true)
		end)

		it("refuses a market call that arrives while the same player's call is in flight", function()
			local w = world()
			local nested: Settlement.Outcome? = nil
			w.onBookUpdate = function(_key: string)
				if nested == nil then
					nested = w.players[11].consign("north", "ore", 1, 10)
				end
			end
			expect(w.players[11].consign("north", "ore", 5, 10).ok):toBe(true)
			expect(assert(nested).reason):toBe("market_busy")
			expect(balanced(w).ok):toBe(true)
		end)
	end)

	describe("market recovery: heal only through a committed void fence", function()
		it("refunds a consign whose write never landed and refuses that write if it lands later", function()
			local w = world()
			table.insert(w.faults, "fail_before")
			local listed = w.players[11].consign("north", "ore", 5, 10)
			expect(listed.pending):toBe(true)
			expect(w.players[11].heal().ok):toBe(true)
			expect(w.wallets[11].goods.ore):toBe(10)
			local late = w.book.apply("north", "ore", {
				kind = "list",
				opId = listed.opId,
				actorId = 11,
				actorRealmId = "north",
				count = 5,
				unitPrice = 10,
			})
			expect(late.reason):toBe("operation_void")
			expect(balanced(w).ok):toBe(true)
		end)

		it("keeps an operation pending when the fence itself cannot be written", function()
			local w = world()
			table.insert(w.faults, "fail_before")
			w.players[11].consign("north", "ore", 5, 10)
			table.insert(w.faults, "fail_before")
			expect(w.players[11].heal().ok):toBe(false)
			expect(w.wallets[11].goods.ore):toBe(5)
			expect(next(w.wallets[11].pending)).never:toBeNil()
			expect(balanced(w).ok):toBe(true)
		end)
	end)

	describe("market recovery: receipts claim in one saved batch", function()
		it("credits every claimable receipt in one wallet write, then acknowledges them", function()
			local w = world()
			w.players[11].consign("north", "ore", 5, 10)
			w.players[20].buy("north", "ore", 1, 10)
			w.clock += 1
			w.players[21].buy("north", "ore", 1, 10)
			local writes = w.walletWrites
			expect(w.players[11].claimAll("north", "ore").ok):toBe(true)
			expect(w.walletWrites):toBe(writes + 1)
			expect(w.wallets[11].coin):toBe(18)
			expect(balanced(w).ok):toBe(true)
		end)

		it("skips a receipt it cannot claim and still claims the rest", function()
			local w = world()
			w.players[11].consign("north", "ore", 5, 10)
			w.players[20].buy("north", "ore", 1, 10)
			local key = "book/north/ore"
			local state = assert(book.projectState(w.values[key]))
			local receipts = table.clone(state.receipts)
			local stray: Books.Receipt = {
				receiptId = "stray:purchase",
				ownerId = 11,
				kind = "purchase",
				opId = "stray",
				coin = 0,
				goods = 1,
				issuedAtSec = w.clock,
			}
			table.insert(receipts, stray)
			local forged = table.clone(state)
			forged.receipts = receipts
			w.values[key] = forged
			w.players[11].claimAll("north", "ore")
			expect(w.wallets[11].coin):toBe(9)
		end)

		it("claims what the book shows even when the expiry sweep fails", function()
			local w = world()
			w.players[11].consign("north", "ore", 5, 10)
			w.players[12].consign("north", "ore", 5, 10)
			w.players[20].buy("north", "ore", 1, 10)
			w.clock += TTL + 1
			table.insert(w.faults, "fail_before")
			w.players[11].claimAll("north", "ore")
			expect(w.wallets[11].coin):toBe(9)
			expect(balanced(w).ok):toBe(true)
		end)
	end)

	describe("market recovery: the book ledger commits each command once", function()
		it("writes a new command and answers its exact replay without writing", function()
			local w = world()
			local before = w.writes()
			expect(w.book.apply("north", "ore", LIST).ok):toBe(true)
			local replay = w.book.apply("north", "ore", LIST)
			expect(replay.ok):toBe(true)
			expect(replay.replayed):toBe(true)
			expect(w.writes()):toBe(before + 1)
		end)

		it("reports a book refusal as definitive and writes nothing", function()
			local w = world()
			local before = w.writes()
			local refused = w.book.apply("north", "ore", fill("b1", 20))
			expect(refused.ok):toBe(false)
			expect(refused.reason):toBe("no_supply")
			expect(refused.ambiguous):toBe(false)
			expect(w.writes()):toBe(before)
		end)

		it("reports a storage failure as ambiguous whether or not the write landed", function()
			for _, fault in { "fail_before", "commit_then_fail" } do
				local w = world()
				table.insert(w.faults, fault)
				local result = w.book.apply("north", "ore", LIST)
				expect(result.ok):toBe(false)
				expect(result.ambiguous):toBe(true)
			end
		end)

		it("reads an empty book for a realm and material never written", function()
			local w = world()
			local read = w.book.read("south", "hide")
			expect(read.ok):toBe(true)
			expect(assert(read.state).realmId):toBe("south")
			expect(#assert(read.state).listings):toBe(0)
		end)

		it("reports ambiguous when a retried transform refuses after an earlier attempt produced a state", function()
			local w = world()
			local scene = Scene.new(function(): number
				return 0
			end, nil, w.values)
			local seed = ledger(w, scene.store, function(): number
				return 999
			end)
			seed.apply("north", "ore", LIST)
			local rival = ledger(w, scene.store, function(): number
				return 1001
			end)
			local racing = ledger(w, {
				read = scene.store.read,
				update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
					expect(transform(w.values[key]) ~= nil):toBe(true)
					rival.apply("north", "ore", fill("rival", 30))
					local second = transform(w.values[key])
					if second == nil then
						return Result.fail("callback_cancelled")
					end
					w.values[key] = second
					return Result.ok(second)
				end,
			}, function(): number
				return 1000
			end)
			local result = racing.apply("north", "ore", fill("b1", 20))
			expect(result.ok):toBe(false)
			expect(result.reason):toBe("clock_regressed")
			expect(result.ambiguous):toBe(true)
		end)
	end)
end
