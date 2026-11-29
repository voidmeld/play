--!strict

local Banks = require("../core/social/guildbank")
local Bdd = require("@verify/src/bdd")
local Host = require("./guild-bank")
local Ledgers = require("../core/social/guildledger")
local Records = require("./social-records")
local Result = require("../kernel/result")
local Scene = require("../../tools/fixtures/persistence/store")
local Verify = require("@verify/src/core")

type Profile = { inventory: { [string]: number }, ledger: Ledgers.Ledger }
type Role = "member" | "steward"
type Member = { fellowshipId: string, role: Role }

local DAY = 86400
local GUILD = "guild-1"
local ROOM = 12
local bank = Banks.guildbank({
	maxKinds = 8,
	maxStack = 9999,
	maxReceipts = 64,
	maxReceiptsPerOwner = 16,
	maxLog = 20,
	maxWithdrawals = 128,
	daySec = DAY,
	memberDailyWithdrawal = 20,
	healRetentionSec = 41 * DAY,
	receiptTtlSec = 30 * DAY,
	maxOperations = 512,
	maxOperationsPerActor = 128,
	maxId = 64,
	maxTime = 1000000000000,
	maxMembers = 16,
	roles = { member = true, steward = true },
	privilegedRoles = { steward = true },
})
local ledger = Ledgers.guildledger({
	readProfile = function(profile: Profile): Ledgers.ProfileInput
		return { inventory = profile.inventory, guildBank = profile.ledger }
	end,
	writeProfile = function(profile: Profile, inventory: { [string]: number }?, value: Ledgers.Ledger): Profile
		return { inventory = inventory or profile.inventory, ledger = value }
	end,
	maxUnacked = 16,
	withdrawRoom = ROOM,
	maxPending = 8,
	maxId = 64,
	maxCount = 9999,
	maxTime = 1000000000000,
	healRetentionSec = 40 * DAY,
})
local host = Host.configure({
	ledger = ledger,
	copy = function(profile: Profile): Profile
		return { inventory = table.clone(profile.inventory), ledger = profile.ledger }
	end,
	profileLedger = function(profile: Profile): unknown
		return profile.ledger
	end,
	inventory = function(profile: Profile): { [string]: number }
		return profile.inventory
	end,
	capacity = function(_profile: Profile?): number
		return 8
	end,
	receiptsFor = bank.receiptsFor,
	maxItemCount = 9999,
	maxMove = 100,
	joinRetrySec = 30,
	healRetentionSec = 40 * DAY,
	receiptTtlSec = 30 * DAY,
	memberDailyWithdrawal = 20,
	logRows = 5,
})

type World = {
	values: { [string]: unknown },
	profiles: { [number]: Profile },
	members: { [number]: Member },
	cached: { [number]: Member },
	clock: number,
	sequence: number,
	faults: { string },
	saveFails: { boolean },
	freshReads: { boolean },
	freshFails: boolean,
	bank: Host.Bank?,
	service: Host.Handle?,
}

local function storeFor(w: World): Records.Store
	local scene = Scene.new(function(): number
		return w.clock
	end, nil, w.values)
	return {
		read = scene.store.read,
		update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
			local fault = table.remove(w.faults, 1)
			if fault == "fail_before" then
				return Result.fail("store_unavailable")
			end
			local written = scene.store.update(key, transform)
			if written.ok and fault == "commit_then_fail" then
				return Result.fail("reply_lost")
			end
			return written
		end,
	}
end

local function mount(w: World)
	local ledgerPort = assert(Host.bankLedger(bank, {
		store = storeFor(w),
		keyFor = function(fellowshipId: string): string
			return "bank/" .. fellowshipId
		end,
		clock = function(): number
			return w.clock
		end,
	}))
	w.bank = ledgerPort
	w.service = assert(host.mount({
		bank = ledgerPort,
		materials = { { id = "ore", label = "Ore" } },
		profileFor = function(userId: number): Host.ProfileAccess<Profile>?
			if w.profiles[userId] == nil then
				return nil
			end
			return {
				read = function(): Profile?
					return w.profiles[userId]
				end,
				update = function(apply: (Profile) -> Profile)
					w.profiles[userId] = apply(w.profiles[userId])
				end,
				save = function(): boolean
					return table.remove(w.saveFails, 1) ~= true
				end,
			}
		end,
		membershipFor = function(userId: number, fresh: boolean): (Host.Membership?, string?)
			table.insert(w.freshReads, fresh)
			if fresh and w.freshFails then
				return nil, "guild_bank_unavailable"
			end
			local member = if not fresh and w.cached[userId] ~= nil then w.cached[userId] else w.members[userId]
			if member == nil then
				return nil, "fellowship_unknown"
			end
			local ids: { number } = {}
			for id, entry in w.members do
				if entry.fellowshipId == member.fellowshipId then
					table.insert(ids, id)
				end
			end
			table.sort(ids)
			return { fellowshipId = member.fellowshipId, role = member.role, memberIds = ids }, nil
		end,
		clock = function(): number
			return w.clock
		end,
		newOpId = function(): string
			w.sequence += 1
			return "op-" .. w.sequence
		end,
	}))
end

local function world(): World
	local w: World = {
		values = {},
		profiles = {},
		members = {},
		cached = {},
		clock = 1800000000,
		sequence = 0,
		faults = {},
		saveFails = {},
		freshReads = {},
		freshFails = false,
		bank = nil,
		service = nil,
	}
	mount(w)
	return w
end

local function service(w: World): Host.Handle
	return assert(w.service)
end

local function restart(w: World)
	for userId, profile in w.profiles do
		w.profiles[userId] = { inventory = table.clone(profile.inventory), ledger = profile.ledger }
	end
	w.cached, w.faults = {}, {}
	mount(w)
end

local function add(w: World, userId: number, ore: number, role: Role?)
	w.profiles[userId] = { inventory = { ore = ore }, ledger = ledger.emptyLedger() }
	w.members[userId] = { fellowshipId = GUILD, role = role or "member" }
end

local function state(w: World): Banks.State?
	return bank.projectState(w.values["bank/" .. GUILD])
end

local function stock(w: World): number
	local current = state(w)
	return if current == nil then 0 else current.stock.ore or 0
end

local function receipts(w: World): number
	local current = state(w)
	return if current == nil then 0 else #current.receipts
end

local function total(w: World): number
	local current = state(w)
	local sum = stock(w)
	for _, profile in w.profiles do
		sum += profile.inventory.ore or 0
		for opId, pending in profile.ledger.pending do
			if current == nil or current.operations[opId] == nil then
				sum += pending.count
			end
		end
	end
	if current ~= nil then
		for _, receipt in current.receipts do
			local owner = w.profiles[receipt.ownerId]
			if owner == nil or not ledger.claimed(owner, receipt.receiptId) then
				sum += receipt.count
			end
		end
	end
	return sum
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("guild bank durability: deposits and withdrawals", function()
		it("deposits into the bank and lets another member take them out, conserving every unit", function()
			local w = world()
			add(w, 11, 10)
			add(w, 12, 0)
			expect(service(w).deposit(11, "ore", 6)):toEqual({ ok = true, pending = false })
			expect(w.profiles[11].inventory.ore):toBe(4)
			expect(stock(w)):toBe(6)
			expect(next(w.profiles[11].ledger.pending)):toBeNil()
			w.freshReads = {}
			expect(service(w).withdraw(12, "ore", 5)):toEqual({ ok = true, pending = false })
			expect(table.find(w.freshReads, true)).never:toBeNil()
			expect(w.profiles[12].inventory.ore):toBe(5)
			expect(stock(w)):toBe(1)
			expect(receipts(w)):toBe(0)
			expect(total(w)):toBe(10)
			local view = service(w).projection(12)
			assert(view)
			expect(view.materials[1]):toEqual({ materialId = "ore", label = "Ore", held = 5, stock = 1 })
			expect(view.log[1]):toEqual({ kind = "withdraw", actorId = 12, materialId = "ore", count = 5 })
		end)

		it("completes a deposit and a withdrawal across server restarts without losing a unit", function()
			local w = world()
			add(w, 11, 10, "steward")
			add(w, 12, 0)
			expect(service(w).deposit(11, "ore", 7).ok):toBe(true)
			restart(w)
			expect(service(w).join(11).ok):toBe(true)
			expect(service(w).join(12).ok):toBe(true)
			expect(stock(w)):toBe(7)
			expect(service(w).withdraw(12, "ore", 4).ok):toBe(true)
			restart(w)
			expect(service(w).join(12).ok):toBe(true)
			expect(w.profiles[12].inventory.ore):toBe(4)
			expect(w.profiles[11].inventory.ore):toBe(3)
			expect(stock(w)):toBe(3)
			expect(total(w)):toBe(10)
		end)

		it("heals a withdrawal whose acknowledgement was lost when the server restarts before the join", function()
			local w = world()
			add(w, 11, 10, "steward")
			add(w, 12, 0)
			expect(service(w).deposit(11, "ore", 10).ok):toBe(true)
			table.insert(w.faults, "ok")
			table.insert(w.faults, "fail_before")
			expect(service(w).withdraw(12, "ore", 6).pending):toBe(true)
			restart(w)
			expect(service(w).join(12).ok):toBe(true)
			expect(w.profiles[12].inventory.ore):toBe(6)
			expect(stock(w)):toBe(4)
			expect(total(w)):toBe(10)
		end)

		it("lets only one of two members take the last stock and leaves the other untouched", function()
			local w = world()
			add(w, 11, 10, "steward")
			add(w, 12, 0)
			add(w, 13, 0)
			expect(service(w).deposit(11, "ore", 6).ok):toBe(true)
			expect(service(w).withdraw(12, "ore", 5).ok):toBe(true)
			expect(service(w).withdraw(13, "ore", 5).reason):toBe("stock_insufficient")
			expect(w.profiles[13].inventory.ore):toBe(0)
			expect(stock(w)):toBe(1)
			expect(total(w)):toBe(10)
		end)

		it("keeps a second member's draw exact while the first member's acknowledgement is lost", function()
			local w = world()
			add(w, 11, 10, "steward")
			add(w, 12, 0)
			add(w, 13, 0)
			expect(service(w).deposit(11, "ore", 10).ok):toBe(true)
			table.insert(w.faults, "ok")
			table.insert(w.faults, "fail_before")
			expect(service(w).withdraw(12, "ore", 6).pending):toBe(true)
			expect(service(w).withdraw(13, "ore", 6).reason):toBe("stock_insufficient")
			expect(service(w).withdraw(13, "ore", 4).ok):toBe(true)
			service(w).forget(12)
			expect(service(w).join(12).ok):toBe(true)
			expect(w.profiles[12].inventory.ore):toBe(6)
			expect(w.profiles[13].inventory.ore):toBe(4)
			expect(stock(w)):toBe(0)
			expect(receipts(w)):toBe(0)
			expect(total(w)):toBe(10)
		end)
	end)

	describe("guild bank durability: refusals and recovery", function()
		it("refuses a non-member, an unknown material and a move over the limit", function()
			local w = world()
			add(w, 11, 10)
			w.members[11] = nil
			expect(service(w).deposit(11, "ore", 1).reason):toBe("fellowship_unknown")
			w.members[11] = { fellowshipId = GUILD, role = "member" }
			expect(service(w).deposit(11, "gem", 1).reason):toBe("material_unknown")
			expect(service(w).deposit(11, "ore", 101).reason):toBe("guild_bank_request_invalid")
			expect(service(w).projection(99)):toBe(false)
			expect(w.profiles[11].inventory.ore):toBe(10)
		end)

		it("refunds a deposit the bank refuses definitively", function()
			local w = world()
			add(w, 11, 10000)
			for _ = 1, 99 do
				service(w).deposit(11, "ore", 100)
			end
			expect(stock(w)):toBe(9900)
			local refused = service(w).deposit(11, "ore", 100)
			expect({ refused.reason, stock(w) }):toEqual({ "bank_full", 9900 })
			expect(w.profiles[11].inventory.ore):toBe(100)
			expect(next(w.profiles[11].ledger.pending)):toBeNil()
		end)

		it("keeps an ambiguous deposit pending and heals it at the next join, whichever way the write went", function()
			local w = world()
			add(w, 11, 10)
			table.insert(w.faults, "commit_then_fail")
			expect(service(w).deposit(11, "ore", 4).pending):toBe(true)
			table.insert(w.faults, "fail_before")
			expect(service(w).deposit(11, "ore", 2).pending):toBe(true)
			expect(total(w)):toBe(10)
			service(w).forget(11)
			table.insert(w.faults, "fail_before")
			table.insert(w.faults, "fail_before")
			expect(service(w).join(11).ok):toBe(false)
			expect(w.profiles[11].inventory.ore):toBe(4)
			expect(service(w).join(11).reason):toBe("guild_bank_settling")
			w.clock += 30
			expect(service(w).join(11).ok):toBe(true)
			expect(next(w.profiles[11].ledger.pending)):toBeNil()
			expect(stock(w)):toBe(4)
			expect(w.profiles[11].inventory.ore):toBe(6)
			expect(total(w)):toBe(10)
			expect(service(w).deposit(11, "ore", 1).ok):toBe(true)
		end)

		it("never writes to the bank when the pending deposit could not be saved first", function()
			local w = world()
			add(w, 11, 10)
			table.insert(w.saveFails, true)
			expect(service(w).deposit(11, "ore", 3).reason):toBe("guild_bank_not_durable")
			expect(stock(w)):toBe(0)
		end)

		it("refuses a withdrawal the bags cannot hold, the member's daily limit and a full receipt ledger", function()
			local w = world()
			add(w, 11, 30, "steward")
			add(w, 12, 9998)
			service(w).deposit(11, "ore", 30)
			expect(service(w).withdraw(12, "ore", 2).reason):toBe("inventory_full")
			expect(stock(w)):toBe(30)
			w.profiles[12].inventory.ore = 0
			expect(service(w).withdraw(12, "ore", 20).ok):toBe(true)
			expect(service(w).withdraw(12, "ore", 1).reason):toBe("withdrawal_limit")
			expect(service(w).withdraw(11, "ore", 10).ok):toBe(true)
			local crowded = table.clone(w.profiles[12].ledger)
			crowded.unacked = {}
			for index = 1, ROOM do
				crowded.unacked["old-" .. index] = "guild-9"
			end
			w.profiles[12] = { inventory = w.profiles[12].inventory, ledger = crowded }
			expect(service(w).withdraw(12, "ore", 1).reason):toBe("receipts_unacked")
		end)

		it("rereads membership before each move and conserves goods when it changes", function()
			for _, operation in { "deposit", "withdraw" } do
				local w = world()
				add(w, 11, 10, "steward")
				add(w, 12, 10)
				if operation == "withdraw" then
					service(w).deposit(11, "ore", 10)
				end
				local before = stock(w)
				local move = if operation == "deposit" then service(w).deposit else service(w).withdraw
				w.freshReads, w.freshFails = {}, true
				expect(move(12, "ore", 1).reason):toBe("guild_bank_unavailable")
				expect(table.find(w.freshReads, true)).never:toBeNil()
				w.freshFails = false
				w.cached[12] = w.members[12]
				w.members[12] = nil
				expect(move(12, "ore", 1).reason):toBe("fellowship_unknown")
				expect(w.freshReads[#w.freshReads]):toBe(true)
				expect(w.profiles[12].inventory.ore):toBe(10)
				expect(stock(w)):toBe(before)
			end
		end)

		it("returns a departed member's unclaimed receipt to the bank after its window at a member's join", function()
			local w = world()
			add(w, 11, 10, "steward")
			add(w, 12, 0)
			service(w).deposit(11, "ore", 10)
			local applied = assert(w.bank).apply(GUILD, {
				kind = "withdraw",
				opId = "stray",
				actorId = 12,
				role = "member",
				materialId = "ore",
				count = 5,
			})
			expect(applied.ok):toBe(true)
			w.members[12], w.profiles[12] = nil, nil
			w.clock += 30 * DAY
			service(w).forget(11)
			expect(service(w).join(11).ok):toBe(true)
			expect(stock(w)):toBe(10)
			expect(receipts(w)):toBe(0)
		end)

		it(
			"settles lost or committed acknowledgements and a former guild's receipt once through repeated joins",
			function()
				for _, row in
					{
						{ userId = 11, count = 3, ack = "fail_before", move = false },
						{ userId = 12, count = 4, ack = "fail_before", move = true },
						{ userId = 11, count = 3, ack = "commit_then_fail", move = false },
					}
				do
					local w = world()
					add(w, 11, 10, "steward")
					add(w, 12, 0)
					expect(service(w).deposit(11, "ore", 10).ok):toBe(true)
					table.insert(w.faults, "ok")
					table.insert(w.faults, row.ack)
					expect(service(w).withdraw(row.userId, "ore", row.count).pending):toBe(true)
					expect(w.profiles[row.userId].inventory.ore):toBe(row.count)
					expect(next(w.profiles[row.userId].ledger.unacked)).never:toBeNil()
					if row.move then
						w.members[row.userId] = { fellowshipId = "guild-2", role = "steward" }
					end
					for _, elapsed in { 0, 40 * DAY } do
						w.clock += elapsed
						service(w).forget(row.userId)
						expect(service(w).join(row.userId).ok):toBe(true)
						expect(w.profiles[row.userId].inventory.ore):toBe(row.count)
						expect(receipts(w)):toBe(0)
						expect(next(w.profiles[row.userId].ledger.unacked)):toBeNil()
						expect(total(w)):toBe(10)
					end
				end
			end
		)
	end)
end
