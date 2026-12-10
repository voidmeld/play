--!strict

local Crafting = require("../../src/core/professions/crafting")
local Fishing = require("../../src/core/professions/fishing")
local Harvest = require("../../src/core/professions/harvest")
local Session = require("../../src/core/professions/session")
local Skills = require("../../src/core/professions/skills")
local Types = require("../../src/core/professions/types")

local thresholds: Types.Thresholds = { orange = 1, yellow = 3, green = 5, grey = 7 }
local recipe: Types.Recipe = {
	id = "recipe",
	profession = "primary",
	slug = "recipe",
	name = "Craft",
	requiredSkill = 1,
	thresholds = thresholds,
	reagents = { { itemId = "ore", quantity = 2 } },
	output = { itemId = "bar", quantity = 1 },
	source = "trainer",
	rung = "pve",
	station = "bench",
	trainerCost = 2,
	item = { kind = "material", name = "Bar", lore = "", rarity = "normal", levelReq = 1, stack = 10 },
}
local recipes = {
	all = { recipe },
	get = function(id: unknown): Types.Recipe?
		return if id == recipe.id then recipe else nil
	end,
	forProfession = function(id: string): { Types.Recipe }
		return if id == "primary" then { recipe } else {}
	end,
	forRecipeItem = function(_id: unknown): Types.Recipe?
		return nil
	end,
	isGear = function(_recipe: Types.Recipe): boolean
		return false
	end,
	rollQuality = function(_color: string?, _roll: number?): string
		return "normal"
	end,
	qualityItemId = function(id: string, _quality: string): string
		return id
	end,
}
local core = Skills.create({
	catalogue = {
		{ id = "primary", name = "Primary", kind = "primary_craft", primary = true, order = 1 },
		{ id = "other", name = "Other", kind = "gathering", primary = true, order = 2 },
		{ id = "fish", name = "Fish", kind = "secondary", primary = false, order = 3 },
	},
	skillCap = 8,
	primarySlots = 1,
	startSkill = 1,
	skillUpChance = { orange = 1, yellow = 0.5, green = 0.1, grey = 0 },
	recipes = recipes,
	questInputs = function(_raw: unknown): { [string]: boolean }?
		return nil
	end,
})
local craft = Crafting.create({ core = core, recipes = recipes, maxStack = 10 })
local harvest = Harvest.create({ core = core, skinningId = "other" })
local node: Types.NodeKind = {
	id = "node",
	profession = "primary",
	name = "Node",
	itemId = "ore",
	requiredSkill = 1,
	thresholds = thresholds,
	minYield = 2,
	maxYield = 2,
	gatherSec = 1,
	respawnSec = 10,
	extras = { { itemId = "extra", chance = 0.5, quantity = 1 } },
}
local fish = Fishing.create({
	core = core,
	professionId = "fish",
	waitMin = 2,
	waitMax = 4,
	biteWindow = 1,
	fishTable = function(_zone: string): { Types.FishRow }
		return { { itemId = "catch", weight = 1, requiredSkill = 1, thresholds = thresholds } }
	end,
	junk = { { itemId = "junk", weight = 1, requiredSkill = 0, thresholds = thresholds } },
})
local session = Session.create({
	moveTolerance = 3,
	blocked = function(_kind, sample): string?
		return if sample.arrivalProtected then "protected" else nil
	end,
})
local function learned(): Skills.State
	return { skills = { primary = 1, fish = 1 }, recipes = { recipe = true } }
end

return {
	thresholds = thresholds,
	recipe = recipe,
	recipes = recipes,
	core = core,
	craft = craft,
	harvest = harvest,
	node = node,
	fish = fish,
	session = session,
	learned = learned,
}
