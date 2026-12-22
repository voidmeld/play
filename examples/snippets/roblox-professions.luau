--!strict

local Catalog = require("../../tools/fixtures/profession-catalog")
local Professions = require("@play/src/roblox/professions")
local Skills = require("@play/src/core/professions/skills")
local Stacks = require("@play/src/core/inventory/stacks")

type Profile = {
	inventory: { [string]: number },
	gold: number,
	faction: "team",
	bagItem: string,
	professions: Skills.State,
}
type Host = {
	at: number,
	serial: number,
	saves: number,
	profile: Profile,
	results: { Professions.ResultMessage },
}

local host: Host = {
	at = 0,
	serial = 0,
	saves = 0,
	profile = {
		inventory = { ore = 4, rod = 1 },
		gold = 10,
		faction = "team",
		bagItem = "",
		professions = Catalog.learned(),
	},
	results = {},
}

local policy: Professions.Policy<Profile, number> = {
	core = Catalog.core,
	crafting = Catalog.craft,
	fishing = Catalog.fish,
	gather = Catalog.harvest,
	session = Catalog.session,
	nodes = {
		available = function(held, id, now, period)
			return held[id] == nil or math.floor(now / period) > held[id]
		end,
		slotAt = function(now, period)
			return math.floor(now / period)
		end,
		kind = function(id)
			return if id == "node" then Catalog.node else nil
		end,
		skinFor = function(_id)
			return nil
		end,
		GATHER_RANGE_STUDS = 4,
		CORPSE_RANGE_STUDS = 4,
		CRAFT_SEC = 1,
	},
	recipes = Catalog.recipes,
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

local function save(_context: number): boolean
	host.saves += 1
	return true
end

local deps: Professions.Deps<number, number, Profile, number> = {
	profiles = {
		read = function(_context: number): Profile?
			return host.profile
		end,
		updateProfile = function(_context: number, change: (Profile) -> Profile)
			host.profile = change(host.profile)
		end,
		removeGold = function(_context: number, amount: number)
			host.profile.gold -= amount
			return true
		end,
		addGold = function(_context: number, amount: number)
			host.profile.gold += amount
		end,
		saveProfile = save,
	},
	context = function(player: number)
		return player
	end,
	zoneId = "hall",
	clock = function()
		return host.at
	end,
	rng = function()
		return 0
	end,
	world = {
		node = function(_id)
			return { kindId = "node", x = 0, z = 0 }
		end,
		sample = function(_player)
			return { now = host.at, x = 0, z = 0, health = 10, alive = true, inCombat = false }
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
	send = function(_player: number, message: Professions.Message<number>)
		if message.kind == "result" then
			table.insert(host.results, message)
		end
	end,
	eventId = function()
		host.serial += 1
		return tostring(host.serial)
	end,
	commit = function(
		context: number,
		_receipt: string,
		effect: (Profile) -> (Profile?, string?)
	): Professions.CommitResult
		local updated, reason = effect(host.profile)
		if updated == nil then
			return { ok = false, outcome = "rejected", reason = reason }
		end
		host.profile = updated
		return if save(context)
			then { ok = true, outcome = "committed" }
			else { ok = false, outcome = "not_durable", reason = "failed" }
	end,
}

local professions = Professions.new(deps, policy)
local intent = assert(Professions.decodeIntent("craft", "recipe", nil))
professions.handle(1, intent.action, intent.arg, intent.extra)
host.at = 1
professions.step()
local crafted = host.results[#host.results]
assert(crafted.ok and crafted.action == "craft" and crafted.recipeId == "recipe")
assert(host.profile.inventory.bar == 1 and host.profile.inventory.ore == 2)
professions.handle(1, "skin", nil, nil)
local refused = host.results[#host.results]
assert(not refused.ok and refused.reason == "no_corpse")

assert(host.saves == 1)
assert(Professions.decodeIntent(1, nil, nil) == nil)
professions.handle(1, "gather", "node", nil)
host.at = 2
professions.step()
assert(host.profile.inventory.ore == 4 and professions.harvestedSlots().node == 0)
professions.forget(1)
