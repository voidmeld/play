--!strict

local Bdd = require("@verify/src/bdd")
local Host = require("./bank")
local Spec = require("../../tools/fixtures/spec")
local Transfer = require("./profile-transfer")
local Vault = require("../core/bank/vault")
local Verify = require("@verify/src/core")

type Context = Transfer.Identity
type Profile = {
	characterId: string,
	coin: number,
	inventory: Vault.Inventory,
	bank: Vault.State,
	recorded: { [string]: boolean },
}
type Surface = { read world: () -> World }
type World = {
	player: Host.Subject,
	online: boolean,
	place: string,
	now: number,
	sequence: number,
	profile: Profile,
	durable: Profile,
	context: Context,
	position: Host.Location?,
	bankerPosition: Host.Point?,
	saveFault: string?,
	saves: number,
	onSave: (() -> ())?,
	hub: Host.Hub,
}

local SLOTS = 4
local SITES: { [string]: Host.Site } = {
	harbor = { id = "keeper.harbor", label = "Harbor Keeper", placeId = "harbor" },
	ridge = { id = "keeper.ridge", label = "Ridge Keeper", placeId = "ridge" },
}
local ITEMS: { [string]: Host.Item } = {
	ore = { label = "Ore", category = "materials" },
	cloak = { label = "Cloak", category = "items" },
	token = { label = "Bound Token", category = "items" },
}

local vault = Vault.vault({
	maxStack = 99,
	maxBagSlots = 16,
	maxBankSlots = SLOTS,
	maxReceipts = 8,
	itemIdLimit = 32,
	bankerIdLimit = 32,
	requestIdLimit = 32,
	readProfile = function(profile: Profile): unknown
		return profile
	end,
	writeProfile = function(profile: Profile, inventory: Vault.Inventory, bank: Vault.State): Profile
		local updated = table.clone(profile)
		updated.inventory = inventory
		updated.bank = bank
		return updated
	end,
	permanent = function(id: string): boolean
		return id == "token"
	end,
	fits = Spec.always(true),
	transfer = function(profile: Profile, _request: Vault.Request): Profile
		return profile
	end,
})

local host = Host.configure({
	core = vault,
	read = function(surface: Surface, context: Context): Profile?
		local w = surface.world()
		return if context == w.context then w.profile else nil
	end,
	commit = function(
		surface: Surface,
		context: Context,
		id: string,
		effect: (Profile) -> (Profile?, string?)
	): Transfer.Result
		local w = surface.world()
		assert(context == w.context, "a replaced session must not receive an old write")
		local outcome: Transfer.Outcome = "replayed"
		if not w.profile.recorded[id] then
			local updated, reason = effect(w.profile)
			if updated == nil then
				return { ok = false, outcome = "rejected", reason = reason }
			end
			updated.recorded = table.clone(updated.recorded)
			updated.recorded[id] = true
			w.profile = updated
			outcome = "committed"
		end
		w.saves += 1
		local saved = w.profile
		if w.onSave ~= nil then
			w.onSave()
		end
		if w.saveFault == "before" then
			return { ok = false, outcome = "not_durable", reason = "profile_write_failed" }
		end
		w.durable = saved
		if w.saveFault == "after" then
			return { ok = false, outcome = "not_durable", reason = "profile_write_failed" }
		end
		return { ok = true, outcome = outcome }
	end,
	bank = function(profile: Profile): unknown
		return profile.bank
	end,
	transactionId = function(userId: number, request: string): string
		return ("bank:%d:%s"):format(userId, request)
	end,
	maxUserId = 1000,
	maxReach = 12,
	rateWindowSec = 1,
	rateLimit = 50,
})

local function fresh(characterId: string?): Profile
	return {
		characterId = characterId or "first",
		coin = 20,
		inventory = { ore = 5, cloak = 1, token = 1 },
		bank = vault.default(),
		recorded = {},
	}
end

local function hubFor(current: () -> World, slotCap: number): (Host.Hub?, string?)
	return host.hub({
		profiles = { world = current },
		contextFor = function(userId: number): Context?
			return if userId == 11 and current().online then current().context else nil
		end,
		playerFor = function(userId: number): Host.Subject?
			return if userId == 11 and current().online then current().player else nil
		end,
		positionFor = function(_userId: number): Host.Location?
			return current().position
		end,
		banker = function(): Host.Site?
			return SITES[current().place]
		end,
		bankerPositionFor = function(_id: string): Host.Point?
			return current().bankerPosition
		end,
		itemFor = function(id: string): Host.Item?
			return ITEMS[id]
		end,
		bankable = function(id: string): boolean
			return id ~= "token"
		end,
		carried = function(profile: Profile): { [string]: number }
			return profile.inventory
		end,
		owns = function(profile: Profile, context: Context): boolean
			return profile.characterId == context.characterId
		end,
		sameSession = Transfer.sameSession,
		slotCap = slotCap,
		clock = function(): number
			return current().now
		end,
		newRequestId = function(): string
			local w = current()
			w.sequence += 1
			return "request-" .. w.sequence
		end,
	})
end

local function world(): World
	local w: World
	local hub = assert(hubFor(function(): World
		return w
	end, SLOTS))
	local profile = fresh()
	local built: World = {
		player = { UserId = 11 },
		online = true,
		place = "harbor",
		now = 100,
		sequence = 0,
		profile = profile,
		durable = profile,
		context = Spec.context(11, "first"),
		position = { placeId = "harbor", position = { x = 0, y = 0, z = 0 } },
		bankerPosition = { x = 12, y = 0, z = 0 },
		saveFault = nil,
		saves = 0,
		onSave = nil,
		hub = hub,
	}
	w = built
	return built
end

local function panel(w: World): Host.View
	return assert(w.hub.projection(11))
end

local function request(w: World, kind: "deposit" | "withdraw", id: string, count: number): Vault.Request
	local view = panel(w)
	return { kind = kind, itemId = id, count = count, bankerId = view.bankerId, requestId = view.requestId }
end

local function restarted(from: World, sequence: number): World
	local w = world()
	w.profile = from.durable
	w.durable = from.durable
	w.sequence = sequence
	return w
end

local function deposit(w: World): Vault.Request
	return request(w, "deposit", "ore", 1)
end

local function submit(w: World, transfer: unknown): Host.Result
	return w.hub.intent(w.player, transfer)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function conserve(w: World)
		expect((w.profile.inventory.ore or 0) + (w.profile.bank.items.ore or 0)):toBe(5)
		expect((w.profile.inventory.cloak or 0) + (w.profile.bank.items.cloak or 0)):toBe(1)
		Spec.is(w.profile.inventory.token, 1, w.profile.coin, 20)
	end

	local function suspended(w: World, transfer: Vault.Request): thread
		w.onSave = function()
			coroutine.yield("saving")
		end
		local job = coroutine.create(function(): Host.Result
			return submit(w, transfer)
		end)
		local started, status = coroutine.resume(job)
		expect({ started, status }):toEqual({ true, "saving" })
		return job
	end

	describe("roblox bank hub", function()
		it("shows the local banker panel and moves stacks both ways under fresh server tokens", function()
			local w = world()
			local first = panel(w)
			Spec.is(first.bankerId, "keeper.harbor", first.bankerLabel, "Harbor Keeper", first.available, true)
			expect(first.slotCap):toBe(SLOTS)
			expect(first.items):toEqual({
				{ itemId = "cloak", label = "Cloak", category = "items", carried = 1, stored = 0 },
				{ itemId = "ore", label = "Ore", category = "materials", carried = 5, stored = 0 },
			})
			local stored = request(w, "deposit", "ore", 5)
			expect(submit(w, stored).ok):toBe(true)
			conserve(w)
			expect(w.durable.bank.items.ore):toBe(5)
			local after = panel(w)
			expect(after.slotsUsed):toBe(1)
			expect(after.reply):toEqual({ ok = true, reason = nil, kind = "deposit", count = 5, label = "Ore" })
			Spec.is(after.requestId == stored.requestId, false, submit(w, stored).reason, "request_stale")
			Spec.is(w.saves, 1, submit(w, request(w, "withdraw", "ore", 5)).ok, true)
			conserve(w)
			expect(w.durable.inventory.ore):toBe(5)
		end)

		it("keeps deposits through server restarts and returns them from a fresh hub", function()
			local first = world()
			expect(submit(first, request(first, "deposit", "ore", 5)).ok):toBe(true)
			expect(submit(first, request(first, "deposit", "cloak", 1)).ok):toBe(true)
			local second = restarted(first, 100)
			conserve(second)
			expect(panel(second).slotsUsed):toBe(2)
			expect(submit(second, request(second, "withdraw", "ore", 5)).ok):toBe(true)
			local third = restarted(second, 200)
			conserve(third)
			expect(third.profile.inventory.ore):toBe(5)
			expect(submit(third, request(third, "withdraw", "cloak", 1)).ok):toBe(true)
			expect(third.durable.inventory.cloak):toBe(1)
		end)

		it("refuses forged players, other bankers, distance, absence and other places without saving", function()
			local w = world()
			local transfer = deposit(w)
			expect(w.hub.intent({ UserId = 11 }, transfer).reason):toBe("actor_or_rate_invalid")
			local forged = table.clone(transfer)
			forged.bankerId = SITES.ridge.id
			expect(submit(w, forged).reason):toBe("banker_unreachable")
			local position = assert(w.position)
			w.position = { placeId = "harbor", position = { x = -0.01, y = 0, z = 0 } }
			Spec.is(panel(w).available, false, submit(w, transfer).reason, "banker_unreachable")
			w.position = position
			w.bankerPosition = nil
			expect(submit(w, transfer).reason):toBe("banker_unreachable")
			w.bankerPosition = { x = 0, y = 0, z = 0 }
			w.position = nil
			expect(submit(w, transfer).reason):toBe("banker_unreachable")
			w.position = { placeId = "ridge", position = { x = 0, y = 0, z = 0 } }
			expect(submit(w, transfer).reason):toBe("banker_unreachable")
			w.place = "nowhere"
			expect(w.hub.projection(11)):toBeNil()
			w.online = false
			Spec.is(submit(w, transfer).reason, "actor_or_rate_invalid", w.saves, 0)
			conserve(w)
		end)

		it("keeps the exact pending transfer through refused and ambiguous saves for one replay", function()
			for _, fault in { "before", "after" } do
				local w = world()
				local transfer = deposit(w)
				w.saveFault = fault
				expect(submit(w, transfer).pending):toBe(true)
				conserve(w)
				local view = panel(w)
				expect(view.pending):toEqual(transfer)
				expect(view.requestId):toBe(transfer.requestId)
				local changed = table.clone(transfer)
				changed.count = 2
				expect(submit(w, changed).reason):toBe("request_conflict")
				w.saveFault = nil
				expect(submit(w, transfer).outcome):toBe("replayed")
				conserve(w)
				Spec.is(w.durable.bank.items.ore, 1, panel(w).pending, false)
				expect(submit(w, transfer).reason):toBe("request_stale")
			end
		end)

		it("reports a full bank and unbankable or unknown items without moving or saving anything", function()
			local w = world()
			for index = 1, SLOTS do
				w.profile.bank.items["stored-" .. index] = 1
			end
			Spec.is(panel(w).slotsUsed, SLOTS, submit(w, deposit(w)).reason, "destination_full")
			expect(submit(w, request(w, "deposit", "token", 1)).reason):toBe("item_bound")
			Spec.is(submit(w, request(w, "deposit", "unknown", 1)).reason, "item_bound", w.saves, 0)
			conserve(w)
		end)

		it("drops a late completion when the player departs mid-save", function()
			local w = world()
			local transfer = deposit(w)
			w.onSave = function()
				w.online = false
				w.hub.forget(11)
			end
			expect(submit(w, transfer).ok):toBe(true)
			w.online = true
			local view = panel(w)
			Spec.is(view.reply, false, view.requestId == transfer.requestId, false)
			conserve(w)
		end)

		it("refuses a second transfer while the first save is in flight", function()
			local w = world()
			local transfer = deposit(w)
			w.onSave = function()
				expect(submit(w, transfer).reason):toBe("bank_busy")
			end
			Spec.is(submit(w, transfer).ok, true, w.saves, 1)
			conserve(w)
		end)

		it("does not carry a pending transfer, reply or token into another character", function()
			local w = world()
			local transfer = deposit(w)
			w.saveFault = "before"
			expect(submit(w, transfer).pending):toBe(true)
			local old = w.profile
			w.profile = fresh("second")
			w.context = {
				userId = 11,
				characterId = "second",
				key = w.context.key,
				sessionId = w.context.sessionId,
				acquisitionId = w.context.acquisitionId,
				leaseRevision = w.context.leaseRevision,
			}
			local view = panel(w)
			Spec.is(view.pending, false, view.reply, false)
			Spec.is(submit(w, transfer).reason, "request_stale", old.bank.items.ore, 1)
			expect(w.profile.bank.items.ore):toBeNil()
		end)

		it("keeps an ambiguous yielding transfer for an exact retry in its own session", function()
			local w = world()
			local transfer = deposit(w)
			w.saveFault = "after"
			local job = suspended(w, transfer)
			expect(panel(w).requestId):toBe(transfer.requestId)
			local completed, result = coroutine.resume(job)
			Spec.is(completed, true, result.pending, true)
			expect(panel(w).pending):toEqual(transfer)
			w.onSave = nil
			w.saveFault = nil
			expect(submit(w, transfer).outcome):toBe("replayed")
			Spec.is(w.saves, 2, w.durable.bank.items.ore, 1)
			conserve(w)
		end)

		it("refuses a pending retry once the same character's session identity changes", function()
			for _, replacement in
				{
					Spec.context(11, "first", nil, nil, "session/second"),
					Spec.context(11, "first", "acquisition/second"),
					Spec.context(11, "first", nil, 2),
				}
			do
				local w = world()
				local transfer = deposit(w)
				w.saveFault = "before"
				expect(submit(w, transfer).pending):toBe(true)
				w.context = replacement
				local before = w.profile
				expect(submit(w, transfer).reason):toBe("request_stale")
				Spec.is(w.profile, before, w.saves, 1)
				local view = panel(w)
				Spec.is(view.pending, false, view.reply, false, view.requestId == transfer.requestId, false)
			end
		end)

		it("discards yielding completion feedback when a replacement session takes over", function()
			for _, fault in { "before", "after" } do
				for _, refreshWhileSaving in { false, true } do
					local w = world()
					local replacement = w.profile
					local transfer = deposit(w)
					w.saveFault = fault
					local job = suspended(w, transfer)
					local old = w.profile
					w.context = Spec.context(11, "first", "acquisition/second")
					w.profile = replacement
					local token = if refreshWhileSaving then panel(w).requestId else nil
					Spec.is(coroutine.resume(job), true, coroutine.status(job), "dead")
					local view = panel(w)
					Spec.is(view.pending, false, view.reply, false, view.requestId == transfer.requestId, false)
					if token ~= nil then
						expect(view.requestId):toBe(token)
					end
					Spec.is(submit(w, transfer).reason, "request_stale", old.bank.items.ore, 1)
					w.saveFault = nil
					w.onSave = nil
					expect(submit(w, deposit(w)).ok):toBe(true)
					conserve(w)
				end
			end
		end)

		it("refuses a hub whose panel collaborators are missing", function()
			local w = world()
			local hub, reason = hubFor(function(): World
				return w
			end, -1)
			Spec.is(hub, nil, reason, "dependencies_invalid")
		end)
	end)
end
