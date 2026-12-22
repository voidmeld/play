--!strict
local Bdd = require("@verify/src/bdd")
local Catalog = require("../../tools/fixtures/profession-catalog")
local Host = require("./professions")
local Skills = require("../core/professions/skills")
local Stacks = require("../core/inventory/stacks")
local Verify = require("@verify/src/core")

local recipes = Catalog.recipes
local core = Catalog.core
local craft = Catalog.craft
local harvest = Catalog.harvest
local node = Catalog.node
local fish = Catalog.fish
local session = Catalog.session
local learned = Catalog.learned
type Profile = {
	inventory: { [string]: number },
	gold: number,
	faction: "team",
	bagItem: string,
	professions: Skills.State,
	retained: string,
}

local function rig()
	local profile: Profile = {
		retained = "kept",
		inventory = { ore = 4, rod = 1 },
		gold = 10,
		faction = "team",
		bagItem = "",
		professions = learned(),
	}
	local state: {
		at: number,
		x: number,
		health: number,
		saves: number,
		durable: boolean,
		observe: ((Host.Message<number>) -> ())?,
	} =
		{ at = 0, x = 0, health = 10, saves = 0, durable = false }
	local serial = 0
	local messages: { Host.Message<number> } = {}
	local function save(_context: number): boolean
		state.saves += 1
		return state.durable
	end
	local policy: Host.Policy<Profile, number> = {
		core = core,
		crafting = craft,
		fishing = fish,
		gather = harvest,
		session = session,
		nodes = {
			available = function(held, id, now, period)
				return held[id] == nil or math.floor(now / period) > held[id]
			end,
			slotAt = function(now, period)
				return math.floor(now / period)
			end,
			kind = function(id)
				return if id == "node" then node else nil
			end,
			skinFor = function(_id)
				return nil
			end,
			GATHER_RANGE_STUDS = 4,
			CORPSE_RANGE_STUDS = 4,
			CRAFT_SEC = 1,
		},
		recipes = recipes,
		trainers = {
			LEARN_COST = 2,
			group = function(_id)
				return nil
			end,
			groupOfProfession = function(_id)
				return nil
			end,
			supplyPrice = function(_group, id)
				return if id == "ore" then 2 else nil
			end,
		},
		inventory = Stacks.stacks({ maxStack = 10, baseCapacity = 5, permanentItems = {}, bagBonus = {} }),
		maxStack = 10,
		maxIdLength = 80,
		vendorWindow = 10,
		repairGroup = "repair",
		fishingTool = "rod",
		fishingId = "fish",
		skinningId = "other",
		itemName = function(id)
			return id
		end,
		recipeAllowed = function(_profile, _recipe)
			return true
		end,
		recordProgress = function(_profile, _kind, _receipt, _color)
			return 0
		end,
		progress = function(_profile)
			return 0
		end,
		repairQuote = function(_profile)
			return 0
		end,
		repair = function(current, _price)
			return current, nil
		end,
		earnQuestInputs = function(state, bag, _counts)
			return state, bag, false
		end,
	}
	local deps: Host.Deps<number, number, Profile, number> = {
		profiles = {
			read = function(_context: number): Profile?
				return profile
			end,
			updateProfile = function(_context: number, change: (Profile) -> Profile)
				profile = change(profile)
			end,
			removeGold = function(_context: number, amount: number)
				profile.gold -= amount
				return true
			end,
			addGold = function(_context: number, amount: number)
				profile.gold += amount
			end,
			saveProfile = save,
		},
		context = function(_player: number)
			return 1
		end,
		zoneId = "zone",
		clock = function()
			return state.at
		end,
		rng = function()
			return 0
		end,
		world = {
			node = function(_id)
				return { kindId = "node", x = 0, z = 0 }
			end,
			sample = function(_player)
				return { now = state.at, x = state.x, z = 0, health = state.health, alive = true, inCombat = false }
			end,
			stations = function(_player)
				return { bench = true }
			end,
			trainerGroup = function(_player)
				return "repair"
			end,
			nearWater = function(_player)
				return true
			end,
			corpse = function(_player)
				return nil
			end,
		},
		send = function(_player: number, message: Host.Message<number>)
			table.insert(messages, message)
			if state.observe then
				state.observe(message)
			end
		end,
		eventId = function()
			serial += 1
			return tostring(serial)
		end,
		commit = function(
			context: number,
			_receipt: string,
			effect: (Profile) -> (Profile?, string?)
		): Host.CommitResult
			local updated, reason = effect(profile)
			if updated == nil then
				return { ok = false, outcome = "rejected", reason = reason }
			end
			profile = updated
			return if save(context)
				then { ok = true, outcome = "committed" }
				else { ok = false, outcome = "not_durable", reason = "failed" }
		end,
	}
	local host = Host.new(deps, policy)
	return {
		host = host,
		state = state,
		messages = messages,
		profile = function()
			return profile
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("profession host", function()
		it("settles purchases through one durable profile effect", function()
			local scene = rig()
			scene.host.handle(1, "buy", "ore", nil)
			expect(scene.state.saves):toBe(1)
			expect(scene.profile().inventory.ore):toBe(5)
			expect(scene.profile().gold):toBe(8)
			scene.host.handle(1, "buy", "ore", nil)
			expect(scene.profile().gold):toBe(8)
			expect(scene.state.saves):toBe(2)
		end)

		it("preserves gold and inventory when a purchase cannot fit or be paid for", function()
			local scene = rig()
			local profile = scene.profile()
			profile.inventory.ore = 10
			scene.host.handle(1, "buy", "ore", nil)
			local rejected = scene.messages[#scene.messages]
			assert(rejected.kind == "result")
			expect(rejected.reason):toBe("inventory_full")
			expect(profile.gold):toBe(10)
			profile.gold = 1
			profile.inventory.ore = 4
			scene.host.handle(1, "buy", "ore", nil)
			local poor = scene.messages[#scene.messages]
			assert(poor.kind == "result")
			expect(poor.reason):toBe("cannot_afford")
			expect(scene.profile().inventory.ore):toBe(4)
			expect(scene.state.saves):toBe(0)
		end)

		it("holds other actions while a repair save is pending", function()
			local scene = rig()
			scene.host.handle(1, "open", nil, nil)
			local book = scene.messages[1]
			assert(book.kind == "book" and book.book.repair)
			scene.host.handle(1, "repair", book.book.repair.requestId, nil)
			scene.host.handle(1, "buy", "ore", nil)
			local last = scene.messages[#scene.messages]
			assert(last.kind == "result")
			expect(last.reason):toBe("not_saved")
			expect(scene.profile().gold):toBe(10)
		end)

		it("defers a new fishing line started during a step until the next step", function()
			local scene = rig()
			scene.state.durable = true
			local bites = 0
			scene.state.observe = function(message: Host.Message<number>)
				if message.kind == "result" and message.action == "craft" then
					scene.host.handle(1, "cast", nil, nil)
					scene.state.at += 2
				elseif message.kind == "bite" then
					bites += 1
				end
			end
			scene.host.handle(1, "craft", "recipe", nil)
			scene.state.at = 1
			scene.host.step()
			expect(bites):toBe(0)
			scene.host.step()
			expect(bites):toBe(1)
		end)

		it("reports why a fishing line was interrupted during a step", function()
			local scene = rig()
			local function interrupted(change: () -> ()): string?
				scene.state.x, scene.state.health = 0, 10
				scene.host.handle(1, "cast", nil, nil)
				local cast = scene.messages[#scene.messages]
				assert(cast.kind == "cast")
				change()
				scene.host.step()
				local last = scene.messages[#scene.messages]
				assert(last.kind == "result")
				expect(last.action):toBe("fish")
				expect(last.ok):toBe(false)
				return last.reason
			end
			expect(interrupted(function()
				scene.state.health = 9
			end)):toBe("damaged")
			expect(interrupted(function()
				scene.state.x = 100
			end)):toBe("moved")
			expect(interrupted(function()
				scene.state.x = math.nan
			end)):toBe("invalid_sample")
		end)

		it("ends work whose sample stops being finite instead of leaving it running", function()
			local scene = rig()
			scene.host.handle(1, "craft", "recipe", nil)
			scene.state.health = math.nan
			scene.state.at = 0.5
			scene.host.step()
			local ended = scene.messages[#scene.messages]
			assert(ended.kind == "result")
			expect(ended.action):toBe("craft")
			expect(ended.ok):toBe(false)
			expect(ended.reason):toBe("invalid_sample")
			scene.state.health = 10
			scene.state.at = 5
			scene.host.step()
			expect(scene.messages[#scene.messages] == ended):toBe(true)
			expect(scene.profile().inventory.bar):toBeNil()
			expect(scene.profile().inventory.ore):toBe(4)
		end)

		it("reports trainer, inventory, skinning and cancellation outcomes", function()
			local scene = rig()
			local function refused(action: string, arg: string?, reason: string)
				scene.host.handle(1, action, arg, nil)
				local last = scene.messages[#scene.messages]
				assert(last.kind == "result")
				expect(last.action):toBe(action)
				expect(last.reason):toBe(reason)
				expect(last.ok):toBe(false)
			end
			refused("learn", "other", "seek_trainer")
			refused("unlearn", "primary", "confirm_required")
			refused("train", "missing", "unknown_recipe")
			refused("recipe_item", "missing", "not_owned")
			refused("skin", nil, "no_corpse")
			scene.host.handle(1, "craft", "recipe", nil)
			scene.host.handle(1, "cancel", nil, nil)
			local cancelled = scene.messages[#scene.messages]
			assert(cancelled.kind == "result")
			expect(cancelled.reason):toBe("cancelled")
		end)

		it("keeps a failed craft save pending and settles it before another public action", function()
			local scene = rig()
			local host, state = scene.host, scene.state
			host.handle(1, "craft", "recipe", nil)
			state.at = 1
			host.step()
			expect(scene.profile().inventory.ore):toBe(2)
			expect(scene.profile().inventory.bar):toBe(1)
			host.handle(1, "craft", "recipe", nil)
			state.at = 2
			host.step()
			expect(scene.profile().inventory.bar):toBe(1)
			state.durable = true
			host.handle(1, "craft", "recipe", nil)
			state.at = 3
			host.step()
			expect(scene.profile().inventory.bar):toBe(2)
			expect(scene.profile().retained):toBe("kept")
			expect(state.saves):toBe(4)
			host.handle(1, "cast", nil, nil)
			state.at = 5
			host.step()
			host.handle(1, "hook", nil, nil)
			expect(scene.profile().inventory.catch):toBe(1)
			host.handle(1, "gather", "node", nil)
			state.at = 6
			host.step()
			expect(scene.profile().inventory.ore):toBe(2)
			expect(host.harvestedSlots().node):toBe(0)
			host.forget(1)
			expect(#scene.messages > 0):toBe(true)
		end)
	end)

	it("returns a frozen profession service", function()
		expect(table.isfrozen(rig().host)):toBe(true)
	end)
end
