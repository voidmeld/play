--!strict

local Bdd = require("@verify/src/bdd")
local Books = require("../core/market/book")
local Economy = require("../../tools/fixtures/economy")
local Host = require("./market-settlement")
local Spec = require("../../tools/fixtures/spec")
local Verify = require("@verify/src/core")
local Wallets = require("../core/market/wallet")

local bookConfig = table.clone(Economy.book)
bookConfig.settledRetentionSec, bookConfig.fenceReserve = 10, 4
local book, wallet = Books.book(bookConfig), Wallets.wallet(Economy.wallet)
local coordinator = Host.configure({ wallet = wallet, receiptsFor = book.receiptsFor, healRetentionSec = 500 })

local function rig()
	local faults: { [number]: boolean } = {}
	local s = { now = 100, down = false, faults = faults }
	local function clock(): number
		return s.now
	end
	local fs = Spec.faultStore(nil, clock)
	fs.hooks.before = function(): string?
		return if s.down then "store_unavailable" else nil
	end
	local account: { [number]: Wallets.State } = {
		[1] = assert(wallet.emptyState(1, 100, { ore = 5 })),
		[2] = assert(wallet.emptyState(2, 100, {})),
	}
	local bookPort = assert(Host.bookLedger(book, {
		store = fs.store,
		keyFor = function(r: string, m: string): string
			return r .. "/" .. m
		end,
		clock = clock,
	}))
	local nextId = Spec.serial("operation-")
	local function connect(id: number): Host.Service
		return assert(coordinator.create({
			book = bookPort,
			wallet = {
				read = function(): Wallets.State?
					return account[id]
				end,
				write = function(u: Wallets.State): boolean
					if faults[id] then
						return false
					end
					account[id] = u
					return true
				end,
				room = Spec.always(100),
			},
			clock = clock,
			newOpId = nextId,
		}))
	end
	local function state(): Books.State
		return assert(book.projectState(fs.values["north/ore"] or book.emptyState("north", "ore")))
	end
	return s, account, fs, connect(1), connect(2), connect, state
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("market settlement host", function()
		it("conserves goods and coin through listing, purchase and receipt acknowledgment", function()
			local _, account, _, a, b, _, st = rig()
			expect({ a.consign("north", "ore", 2, 5).ok, b.buy("north", "ore", 2, 5).ok }):toEqual({ true, true })
			expect({ a.claimAll("north", "ore").ok, b.claimAll("north", "ore").ok }):toEqual({ true, true })
			expect({ account[1].goods.ore, account[2].goods.ore, account[1].coin + account[2].coin + st().burnedCoin }):toEqual({
				3,
				2,
				200,
			})
			local before = account[1]
			expect({ a.claimAll("north", "ore").ok, account[1] == before }):toEqual({ true, true })
		end)
		it("reconciles a lost listing reply with a durable known fence", function()
			local _, account, fs, a, _, connect = rig()
			table.insert(fs.faults, "commit_then_fail")
			expect({ a.consign("north", "ore", 2, 5).pending, account[1].goods.ore }):toEqual({ true, 3 })
			expect({ connect(1).heal().ok, account[1].goods.ore }):toEqual({ true, 3 })
			expect(account[1].pending):toEqual({})
		end)
		it("keeps an ambiguous absent operation held until a void fence commits", function()
			local s, account, _, a = rig()
			s.down = true
			expect({ a.consign("north", "ore", 2, 5).pending, a.heal().pending, account[1].goods.ore }):toEqual({
				true,
				true,
				3,
			})
			s.down = false
			expect({ a.heal().ok, account[1].goods.ore, a.heal().ok, account[1].goods.ore }):toEqual({
				true,
				5,
				true,
				5,
			})
		end)
		it("reports each listing and purchase as settled once its own wallet is saved", function()
			local _, _, _, a, b, _, st = rig()
			local l, p = a.consign("north", "ore", 2, 5), b.buy("north", "ore", 2, 5)
			local ops = st().operations
			expect({ ops[assert(l.opId)].awaiting, ops[assert(p.opId)].awaiting }):toEqual({ false, false })
		end)
		it("keeps a held listing known while another character of the same owner trades", function()
			local _, account, fs, a, b, connect, st = rig()
			table.insert(fs.faults, "commit_then_fail")
			local listed, held = a.consign("north", "ore", 2, 5), account[1]
			expect({ listed.pending, b.buy("north", "ore", 2, 5).ok }):toEqual({ true, true })
			account[1] = assert(wallet.emptyState(1, 0, {}))
			expect({ connect(1).claimAll("north", "ore").ok, account[1].coin }):toEqual({ true, 9 })
			expect(st().operations[assert(listed.opId)].awaiting):toBe(true)
			account[1] = held
			expect({ connect(1).heal().ok, account[1].goods.ore, st().operations[assert(listed.opId)].awaiting }):toEqual({
				true,
				3,
				false,
			})
			expect(account[1].pending):toEqual({})
		end)
		it("leaves old ambiguous holds for audit and refuses an undurable initial debit", function()
			local s, account, _, a, _, _, st = rig()
			s.faults[1] = true
			expect({ a.consign("north", "ore", 2, 5).ok, #st().listings }):toEqual({ false, 0 })
			s.faults[1], s.down = nil, true
			expect(a.consign("north", "ore", 2, 5).pending):toBe(true)
			s.now, s.down = s.now + 501, false
			expect({ a.heal().ok, account[1].goods.ore, next(account[1].pending) ~= nil }):toEqual({ true, 3, true })
		end)
	end)
end
