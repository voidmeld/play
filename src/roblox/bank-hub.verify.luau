--!strict

local Bdd = require("@verify/src/bdd")
local Host = require("./bank")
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
	fits = function(_profile: Profile, _before: Vault.Inventory, _after: Vault.Inventory): boolean
		return true
	end,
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

local function world(): World
	local w: World
	local surface: Surface = {
		world = function(): World
			return w
		end,
	}
	local hub = assert(host.hub({
		profiles = surface,
		contextFor = function(userId: number): Context?
			return if userId == 11 and w.online then w.context else nil
		end,
		playerFor = function(userId: number): Host.Subject?
			return if userId == 11 and w.online then w.player else nil
		end,
		positionFor = function(_userId: number): Host.Location?
			return w.position
		end,
		banker = function(): Host.Site?
			return SITES[w.place]
		end,
		bankerPositionFor = function(_id: string): Host.Point?
			return w.bankerPosition
		end,
		itemFor = function(id: string): Host.Item?
			return ITEMS[id]
		end,
		bankable = function(id: string): boolean
			return id ~= "token"
		end,
		carried = function(current: Profile): { [string]: number }
			return current.inventory
		end,
		owns = function(current: Profile, context: Context): boolean
			return current.characterId == context.characterId
		end,
		sameSession = Transfer.sameSession,
		slotCap = SLOTS,
		clock = function(): number
			return w.now
		end,
		newRequestId = function(): string
			w.sequence += 1
			return "request-" .. w.sequence
		end,
	}))
	local profile = fresh()
	local built: World = {
		player = { UserId = 11 },
		online = true,
		place = "harbor",
		now = 100,
		sequence = 0,
		profile = profile,
		durable = profile,
		context = table.freeze({
			userId = 11,
			characterId = "first",
			key = "profile/first",
			sessionId = "session/first",
			acquisitionId = "acquisition/first",
			leaseRevision = 1,
		}),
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

local function request(w: World, kind: "deposit" | "withdraw", id: string, count: number): Vault.Request
	local view = assert(w.hub.projection(11))
	return { kind = kind, itemId = id, count = count, bankerId = view.bankerId, requestId = view.requestId }
end

local function restarted(from: World, sequence: number): World
	local w = world()
	w.profile = from.durable
	w.durable = from.durable
	w.sequence = sequence
	return w
end

local function replaced(w: World, field: "characterId" | "sessionId" | "acquisitionId" | "leaseRevision")
	local context = w.context
	w.context = table.freeze({
		userId = context.userId,
		characterId = if field == "characterId" then "second" else context.characterId,
		key = context.key,
		sessionId = if field == "sessionId" then "session/second" else context.sessionId,
		acquisitionId = if field == "acquisitionId" then "acquisition/second" else context.acquisitionId,
		leaseRevision = if field == "leaseRevision" then context.leaseRevision + 1 else context.leaseRevision,
	})
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function conserve(w: World)
		expect((w.profile.inventory.ore or 0) + (w.profile.bank.items.ore or 0)):toBe(5)
		expect((w.profile.inventory.cloak or 0) + (w.profile.bank.items.cloak or 0)):toBe(1)
		expect(w.profile.inventory.token):toBe(1)
		expect(w.profile.coin):toBe(20)
	end

	describe("roblox bank hub", function()
		it("shows the local banker panel and moves stacks both ways under fresh server tokens", function()
			local w = world()
			local first = assert(w.hub.projection(11))
			expect(first.bankerId):toBe("keeper.harbor")
			expect(first.bankerLabel):toBe("Harbor Keeper")
			expect(first.available):toBe(true)
			expect(first.slotCap):toBe(SLOTS)
			expect(first.items):toEqual({
				{ itemId = "cloak", label = "Cloak", category = "items", carried = 1, stored = 0 },
				{ itemId = "ore", label = "Ore", category = "materials", carried = 5, stored = 0 },
			})
			local deposit = request(w, "deposit", "ore", 5)
			expect(w.hub.intent(w.player, deposit).ok):toBe(true)
			conserve(w)
			expect(w.durable.bank.items.ore):toBe(5)
			local after = assert(w.hub.projection(11))
			expect(after.slotsUsed):toBe(1)
			expect(after.reply):toEqual({ ok = true, reason = nil, kind = "deposit", count = 5, label = "Ore" })
			expect(after.requestId == deposit.requestId):toBe(false)
			expect(w.hub.intent(w.player, deposit).reason):toBe("request_stale")
			expect(w.saves):toBe(1)
			expect(w.hub.intent(w.player, request(w, "withdraw", "ore", 5)).ok):toBe(true)
			conserve(w)
			expect(w.durable.inventory.ore):toBe(5)
		end)

		it("keeps deposits through server restarts and returns them from a fresh hub", function()
			local first = world()
			expect(first.hub.intent(first.player, request(first, "deposit", "ore", 5)).ok):toBe(true)
			expect(first.hub.intent(first.player, request(first, "deposit", "cloak", 1)).ok):toBe(true)
			local second = restarted(first, 100)
			conserve(second)
			expect(assert(second.hub.projection(11)).slotsUsed):toBe(2)
			expect(second.hub.intent(second.player, request(second, "withdraw", "ore", 5)).ok):toBe(true)
			local third = restarted(second, 200)
			conserve(third)
			expect(third.profile.inventory.ore):toBe(5)
			expect(third.hub.intent(third.player, request(third, "withdraw", "cloak", 1)).ok):toBe(true)
			expect(third.durable.inventory.cloak):toBe(1)
		end)

		it("refuses forged players, other bankers, distance, absence and other places without saving", function()
			local w = world()
			local transfer = request(w, "deposit", "ore", 1)
			expect(w.hub.intent({ UserId = 11 }, transfer).reason):toBe("actor_or_rate_invalid")
			local forged = table.clone(transfer)
			forged.bankerId = SITES.ridge.id
			expect(w.hub.intent(w.player, forged).reason):toBe("banker_unreachable")
			local position = assert(w.position)
			w.position = { placeId = "harbor", position = { x = -0.01, y = 0, z = 0 } }
			expect(assert(w.hub.projection(11)).available):toBe(false)
			expect(w.hub.intent(w.player, transfer).reason):toBe("banker_unreachable")
			w.position = position
			w.bankerPosition = nil
			expect(w.hub.intent(w.player, transfer).reason):toBe("banker_unreachable")
			w.bankerPosition = { x = 0, y = 0, z = 0 }
			w.position = nil
			expect(w.hub.intent(w.player, transfer).reason):toBe("banker_unreachable")
			w.position = { placeId = "ridge", position = { x = 0, y = 0, z = 0 } }
			expect(w.hub.intent(w.player, transfer).reason):toBe("banker_unreachable")
			w.place = "nowhere"
			expect(w.hub.projection(11)):toBeNil()
			w.online = false
			expect(w.hub.intent(w.player, transfer).reason):toBe("actor_or_rate_invalid")
			expect(w.saves):toBe(0)
			conserve(w)
		end)

		it("keeps the exact pending transfer through refused and ambiguous saves for one replay", function()
			for _, fault in { "before", "after" } do
				local w = world()
				local transfer = request(w, "deposit", "ore", 1)
				w.saveFault = fault
				expect(w.hub.intent(w.player, transfer).pending):toBe(true)
				conserve(w)
				local view = assert(w.hub.projection(11))
				expect(view.pending):toEqual(transfer)
				expect(view.requestId):toBe(transfer.requestId)
				local changed = table.clone(transfer)
				changed.count = 2
				expect(w.hub.intent(w.player, changed).reason):toBe("request_conflict")
				w.saveFault = nil
				expect(w.hub.intent(w.player, transfer).outcome):toBe("replayed")
				conserve(w)
				expect(w.durable.bank.items.ore):toBe(1)
				expect(assert(w.hub.projection(11)).pending):toBe(false)
				expect(w.hub.intent(w.player, transfer).reason):toBe("request_stale")
			end
		end)

		it("reports a full bank and unbankable or unknown items without moving or saving anything", function()
			local w = world()
			for index = 1, SLOTS do
				w.profile.bank.items["stored-" .. index] = 1
			end
			expect(assert(w.hub.projection(11)).slotsUsed):toBe(SLOTS)
			expect(w.hub.intent(w.player, request(w, "deposit", "ore", 1)).reason):toBe("destination_full")
			expect(w.hub.intent(w.player, request(w, "deposit", "token", 1)).reason):toBe("item_bound")
			expect(w.hub.intent(w.player, request(w, "deposit", "unknown", 1)).reason):toBe("item_bound")
			expect(w.saves):toBe(0)
			conserve(w)
		end)

		it("drops a late completion when the player departs mid-save", function()
			local w = world()
			local transfer = request(w, "deposit", "ore", 1)
			w.onSave = function()
				w.online = false
				w.hub.forget(11)
			end
			expect(w.hub.intent(w.player, transfer).ok):toBe(true)
			w.online = true
			local view = assert(w.hub.projection(11))
			expect(view.reply):toBe(false)
			expect(view.requestId == transfer.requestId):toBe(false)
			conserve(w)
		end)

		it("refuses a second transfer while the first save is in flight", function()
			local w = world()
			local transfer = request(w, "deposit", "ore", 1)
			w.onSave = function()
				expect(w.hub.intent(w.player, transfer).reason):toBe("bank_busy")
			end
			expect(w.hub.intent(w.player, transfer).ok):toBe(true)
			expect(w.saves):toBe(1)
			conserve(w)
		end)

		it("does not carry a pending transfer, reply or token into another character", function()
			local w = world()
			local transfer = request(w, "deposit", "ore", 1)
			w.saveFault = "before"
			expect(w.hub.intent(w.player, transfer).pending):toBe(true)
			local old = w.profile
			w.profile = fresh("second")
			replaced(w, "characterId")
			local view = assert(w.hub.projection(11))
			expect(view.pending):toBe(false)
			expect(view.reply):toBe(false)
			expect(w.hub.intent(w.player, transfer).reason):toBe("request_stale")
			expect(old.bank.items.ore):toBe(1)
			expect(w.profile.bank.items.ore):toBeNil()
		end)

		it("keeps an ambiguous yielding transfer for an exact retry in its own session", function()
			local w = world()
			local transfer = request(w, "deposit", "ore", 1)
			w.saveFault = "after"
			w.onSave = function()
				coroutine.yield("saving")
			end
			local job = coroutine.create(function(): Host.Result
				return w.hub.intent(w.player, transfer)
			end)
			local started, status = coroutine.resume(job)
			expect({ started, status }):toEqual({ true, "saving" })
			expect(assert(w.hub.projection(11)).requestId):toBe(transfer.requestId)
			local completed, result = coroutine.resume(job)
			expect(completed):toBe(true)
			expect(result.pending):toBe(true)
			expect(assert(w.hub.projection(11)).pending):toEqual(transfer)
			w.onSave = nil
			w.saveFault = nil
			expect(w.hub.intent(w.player, transfer).outcome):toBe("replayed")
			expect(w.saves):toBe(2)
			expect(w.durable.bank.items.ore):toBe(1)
			conserve(w)
		end)

		it("refuses a pending retry once the same character's session identity changes", function()
			for _, field in { "sessionId", "acquisitionId", "leaseRevision" } do
				local w = world()
				local transfer = request(w, "deposit", "ore", 1)
				w.saveFault = "before"
				expect(w.hub.intent(w.player, transfer).pending):toBe(true)
				if field == "sessionId" then
					replaced(w, "sessionId")
				elseif field == "acquisitionId" then
					replaced(w, "acquisitionId")
				else
					replaced(w, "leaseRevision")
				end
				local before = w.profile
				expect(w.hub.intent(w.player, transfer).reason):toBe("request_stale")
				expect(w.profile):toBe(before)
				expect(w.saves):toBe(1)
				local view = assert(w.hub.projection(11))
				expect(view.pending):toBe(false)
				expect(view.reply):toBe(false)
				expect(view.requestId == transfer.requestId):toBe(false)
			end
		end)

		it("discards yielding completion feedback when a replacement session takes over", function()
			for _, fault in { "before", "after" } do
				for _, refreshWhileSaving in { false, true } do
					local w = world()
					local replacement = w.profile
					local transfer = request(w, "deposit", "ore", 1)
					w.saveFault = fault
					w.onSave = function()
						coroutine.yield("saving")
					end
					local job = coroutine.create(function(): Host.Result
						return w.hub.intent(w.player, transfer)
					end)
					expect(select(2, coroutine.resume(job))):toBe("saving")
					local old = w.profile
					replaced(w, "acquisitionId")
					w.profile = replacement
					local token = if refreshWhileSaving then assert(w.hub.projection(11)).requestId else nil
					expect(coroutine.resume(job)):toBe(true)
					expect(coroutine.status(job)):toBe("dead")
					local view = assert(w.hub.projection(11))
					expect(view.pending):toBe(false)
					expect(view.reply):toBe(false)
					expect(view.requestId == transfer.requestId):toBe(false)
					if token ~= nil then
						expect(view.requestId):toBe(token)
					end
					expect(w.hub.intent(w.player, transfer).reason):toBe("request_stale")
					expect(old.bank.items.ore):toBe(1)
					w.saveFault = nil
					w.onSave = nil
					expect(w.hub.intent(w.player, request(w, "deposit", "ore", 1)).ok):toBe(true)
					conserve(w)
				end
			end
		end)

		it("refuses a hub whose panel collaborators are missing", function()
			local w = world()
			local surface: Surface = {
				world = function(): World
					return w
				end,
			}
			local hub, reason = host.hub({
				profiles = surface,
				contextFor = function(_userId: number): Context?
					return nil
				end,
				playerFor = function(_userId: number): Host.Subject?
					return nil
				end,
				positionFor = function(_userId: number): Host.Location?
					return nil
				end,
				banker = function(): Host.Site?
					return nil
				end,
				bankerPositionFor = function(_id: string): Host.Point?
					return nil
				end,
				itemFor = function(_id: string): Host.Item?
					return nil
				end,
				carried = function(current: Profile): { [string]: number }
					return current.inventory
				end,
				owns = function(_current: Profile, _context: Context): boolean
					return true
				end,
				sameSession = Transfer.sameSession,
				slotCap = -1,
				clock = os.clock,
				newRequestId = function(): string
					return "x"
				end,
			})
			expect(hub):toBeNil()
			expect(reason):toBe("dependencies_invalid")
		end)
	end)
end
