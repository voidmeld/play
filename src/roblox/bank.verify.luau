--!strict

local Bdd = require("@verify/src/bdd")
local Economy = require("../../tools/fixtures/economy")
local Host = require("./bank")
local Spec = require("../../tools/fixtures/spec")
local Transfer = require("./profile-transfer")
local Vault = require("../core/bank/vault")
local Verify = require("@verify/src/core")

type Profile = { inventory: Vault.Inventory, bank: Vault.State, recorded: { [string]: boolean } }
type Surface = { value: Profile }
local vault = Vault.vault({
	maxStack = 10,
	maxBagSlots = 3,
	maxBankSlots = 3,
	maxReceipts = 4,
	itemIdLimit = 16,
	bankerIdLimit = 16,
	requestIdLimit = 16,
	readProfile = function(profile: Profile): unknown
		return profile
	end,
	writeProfile = function(profile: Profile, inventory: Vault.Inventory, bank: Vault.State): Profile
		return { inventory = inventory, bank = bank, recorded = profile.recorded }
	end,
	permanent = Spec.always(false),
	fits = Spec.always(true),
	transfer = function(profile: Profile, _request: Vault.Request): Profile
		return profile
	end,
})
local function rig()
	local surface: Surface = { value = { inventory = { ore = 3 }, bank = vault.default(), recorded = {} } }
	local player: Host.Subject = { UserId = 1 }
	local s = { surface = surface, player = player, x = 0, now = 100, durable = true, allowed = true }
	local configured = Host.configure({
		core = vault,
		read = function(value: Surface, _context: string): Profile?
			return value.value
		end,
		commit = function(
			value: Surface,
			_context: string,
			id: string,
			apply: (Profile) -> (Profile?, string?)
		): Transfer.Result
			if not s.durable and not value.value.recorded[id] then
				return { ok = false, outcome = "not_durable" }
			end
			return Economy.commit(value.value.recorded, id, value.value, apply, function(updated: Profile)
				value.value = updated
			end)
		end,
		bank = function(profile: Profile): unknown
			return profile.bank
		end,
		transactionId = function(id: number, request: string): string
			return id .. ":" .. request
		end,
		maxUserId = 100,
		maxReach = 5,
		rateWindowSec = 1,
		rateLimit = 3,
	})
	local service = assert(configured.create({
		profiles = surface,
		contextFor = Spec.always("session"),
		playerFor = function(_id: number): Host.Subject?
			return player
		end,
		positionFor = function(_id: number): Host.Location?
			return { placeId = "place", position = { x = s.x, y = 0, z = 0 } }
		end,
		bankerFor = function(id: string): Host.Banker?
			return { id = id, placeId = "place", position = { x = 0, y = 0, z = 0 }, enabled = true }
		end,
		canBank = function(_id: number, _profile: Profile, _item: string, _kind: string): boolean
			return s.allowed
		end,
		clock = function(): number
			return s.now
		end,
	}))
	return service, s
end
local function deposit(service: Host.Handle, player: Host.Subject, id: string): Host.Result
	return service.intent(player, { kind = "deposit", requestId = id, bankerId = "vault", itemId = "ore", count = 1 })
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("bank host", function()
		it("saves a transfer and its receipt once and checks actor identity", function()
			local service, scene = rig()
			expect(deposit(service, scene.player, "first").ok):toBe(true)
			expect(deposit(service, scene.player, "first").ok):toBe(true)
			expect(scene.surface.value.inventory.ore):toBe(2)
			expect(scene.surface.value.bank.items.ore):toBe(1)
			expect(deposit(service, { UserId = 1 }, "forged").ok):toBe(false)
		end)
		it("refuses distance, lost policy and uncertain saves without reporting success", function()
			local service, scene = rig()
			scene.x = 10
			expect(deposit(service, scene.player, "far").reason):toBe("banker_unreachable")
			local denying, denied = rig()
			denied.allowed = false
			expect(deposit(denying, denied.player, "bound").reason):toBe("item_bound")
			local failing, failed = rig()
			failed.durable = false
			expect(deposit(failing, failed.player, "save").pending):toBe(true)
			expect(failed.surface.value.inventory.ore):toBe(3)
		end)
		it("bounds request rates and releases them on lifetime reset", function()
			local service, scene = rig()
			for _ = 1, 3 do
				deposit(service, scene.player, "same")
			end
			expect(deposit(service, scene.player, "same").reason):toBe("actor_or_rate_invalid")
			service.forget(1)
			expect(deposit(service, scene.player, "same").ok):toBe(true)
		end)
	end)
end
