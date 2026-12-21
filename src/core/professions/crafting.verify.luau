--!strict
local Bdd = require("@verify/src/bdd")
local Catalog = require("../../../tools/fixtures/profession-catalog")
local Crafting = require("./crafting")
local Skills = require("./skills")
local Types = require("./types")
local Verify = require("@verify/src/core")

local core = Catalog.core
local thresholds = Catalog.thresholds

local function recipe(
	id: string,
	reagents: { Types.Reagent },
	output: Types.Reagent,
	station: string?,
	stack: number?,
	requiredSkill: number
): Types.Recipe
	return {
		id = id,
		profession = "primary",
		slug = id,
		name = id,
		requiredSkill = requiredSkill,
		thresholds = thresholds,
		reagents = reagents,
		output = output,
		source = "trainer",
		rung = "pve",
		station = station,
		item = { kind = "material", name = id, lore = "", rarity = "normal", levelReq = 1, stack = stack },
	}
end

local book: { [string]: Types.Recipe } = {
	bar = recipe("bar", { { itemId = "copper_ore", quantity = 2 } }, { itemId = "bar", quantity = 1 }, "forge", 10, 1),
	plate = recipe(
		"plate",
		{ { itemId = "bar", quantity = 3 }, { itemId = "coal", quantity = 1 } },
		{ itemId = "plate", quantity = 2 },
		nil,
		nil,
		3
	),
	refine = recipe("refine", { { itemId = "bar", quantity = 2 } }, { itemId = "bar", quantity = 1 }, nil, 10, 1),
	charm = recipe("charm", { { itemId = "bar", quantity = 1 } }, { itemId = "charm", quantity = 1 }, nil, 1, 1),
	blade = recipe("blade", { { itemId = "bar", quantity = 1 } }, { itemId = "blade", quantity = 1 }, nil, 10, 1),
	free = recipe("free", {}, { itemId = "token", quantity = 1 }, nil, nil, 1),
}

type Probe = { quality: { { color: string?, roll: number? } } }

local probe: Probe = { quality = {} }

local crafting = Crafting.create({
	core = core,
	maxStack = 20,
	recipes = {
		get = function(id: unknown): Types.Recipe?
			return if type(id) == "string" then book[id] else nil
		end,
		isGear = function(candidate: Types.Recipe): boolean
			return candidate.id == "blade"
		end,
		rollQuality = function(color: string?, roll: number?): string
			table.insert(probe.quality, { color = color, roll = roll })
			return if roll ~= nil and roll < 0.5 then "fine" else "normal"
		end,
		qualityItemId = function(itemId: string, quality: string): string
			return if quality == "normal" then itemId else itemId .. ":" .. quality
		end,
	},
})

local function crafter(skill: number): Skills.State
	return {
		skills = { primary = skill },
		recipes = { bar = true, plate = true, refine = true, charm = true, blade = true, free = true },
	}
end

local forge = { forge = true }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profession crafting", function()
		it("plans a known recipe with its difficulty colour", function()
			local plan = crafting.plan(crafter(1), "bar", { copper_ore = 2 }, forge)
			expect(plan.ok):toBe(true)
			expect(plan.reason):toBeNil()
			expect(plan.recipe == book.bar):toBe(true)
			expect(plan.color):toBe("orange")
			expect(crafting.plan(crafter(8), "bar", { copper_ore = 2 }, forge).color):toBe("grey")
			expect(crafting.MAX_STACK):toBe(20)
			expect(table.isfrozen(crafting)):toBe(true)
		end)

		it("refuses an unknown recipe id of any type without naming a recipe", function()
			for _, id in { "absent", "", 7, true } do
				local plan = crafting.plan(crafter(8), id, {}, forge)
				expect(plan.ok):toBe(false)
				expect(plan.reason):toBe("unknown_recipe")
				expect(plan.recipe):toBeNil()
			end
			expect(crafting.plan(crafter(8), nil, {}, forge).reason):toBe("unknown_recipe")
		end)

		it("refuses in order: profession, recipe knowledge, skill, station, reagents, space", function()
			local inventory = { copper_ore = 1, bar = 20 }
			local state: Skills.State = { skills = {}, recipes = {} }
			local function reason(recipeId: string, stations: { [string]: boolean }): string?
				local plan = crafting.plan(state, recipeId, inventory, stations)
				expect(plan.ok):toBe(false)
				expect(plan.recipe == book[recipeId]):toBe(true)
				expect(plan.color):toBeNil()
				return plan.reason
			end
			expect(reason("plate", {})):toBe("profession_not_known")
			state.skills.primary = 2
			expect(reason("plate", {})):toBe("recipe_not_known")
			state.recipes.plate = true
			expect(reason("plate", {})):toBe("skill_too_low")
			state.recipes.bar = true
			expect(reason("bar", {})):toBe("needs_forge")
			expect(reason("bar", { forge = false })):toBe("needs_forge")
			expect(reason("bar", forge)):toBe("missing_reagents")
			inventory.copper_ore = 2
			expect(reason("bar", forge)):toBe("inventory_full")
			inventory.bar = 9
			expect(crafting.plan(state, "bar", inventory, forge).ok):toBe(true)
		end)

		it("admits a recipe exactly at its required skill and ignores stations it does not need", function()
			local inventory = { bar = 3, coal = 1 }
			expect(crafting.plan(crafter(2), "plate", inventory, {}).reason):toBe("skill_too_low")
			expect(crafting.plan(crafter(3), "plate", inventory, {}).ok):toBe(true)
			expect(crafting.plan(crafter(3), "plate", { bar = 3 }, {}).reason):toBe("missing_reagents")
			expect(crafting.plan(crafter(3), "plate", { bar = 2, coal = 5 }, {}).reason):toBe("missing_reagents")
			expect(crafting.plan(crafter(1), "free", {}, {}).ok):toBe(true)
		end)

		it("limits output by the smaller of the configured stack and the item stack", function()
			expect(crafting.plan(crafter(1), "charm", { bar = 1 }, {}).ok):toBe(true)
			expect(crafting.plan(crafter(1), "charm", { bar = 1, charm = 1 }, {}).reason):toBe("inventory_full")
			expect(crafting.plan(crafter(1), "bar", { copper_ore = 2, bar = 9 }, forge).ok):toBe(true)
			expect(crafting.plan(crafter(1), "bar", { copper_ore = 2, bar = 10 }, forge).reason):toBe("inventory_full")
			expect(crafting.plan(crafter(3), "plate", { bar = 3, coal = 1, plate = 18 }, {}).ok):toBe(true)
			expect(crafting.plan(crafter(3), "plate", { bar = 3, coal = 1, plate = 19 }, {}).reason):toBe(
				"inventory_full"
			)
		end)

		it("counts reagents of the output item as freed space", function()
			expect(crafting.plan(crafter(1), "refine", { bar = 10 }, {}).ok):toBe(true)
			local done = crafting.craft(crafter(1), "refine", { bar = 10 }, {}, 0.999)
			expect(done.ok):toBe(true)
			expect(done.inventory):toEqual({ bar = 9 })
			expect(done.produced):toEqual({ itemId = "bar", quantity = 1 })
			local last = crafting.craft(crafter(1), "refine", { bar = 2 }, {}, 0.999)
			expect(last.inventory):toEqual({ bar = 1 })
		end)

		it("consumes every reagent, produces the output and advances the skill on a low roll", function()
			local done = crafting.craft(crafter(3), "plate", { bar = 5, coal = 1, copper_ore = 4 }, {}, 0.49)
			expect(done.ok):toBe(true)
			expect(done.reason):toBeNil()
			expect(done.inventory):toEqual({ bar = 2, plate = 2, copper_ore = 4 })
			expect(done.produced):toEqual({ itemId = "plate", quantity = 2 })
			expect(done.quality):toBe("normal")
			expect(done.color):toBe("yellow")
			expect(done.skillUp):toBe(true)
			expect(done.skill):toBe(4)
			expect(done.state.skills.primary):toBe(4)
		end)

		it("crafts without advancing when the roll misses, is negative or the skill is capped", function()
			local missed = crafting.craft(crafter(3), "plate", { bar = 3, coal = 1 }, {}, 0.5)
			expect(missed.ok):toBe(true)
			expect(missed.skillUp):toBe(false)
			expect(missed.skill):toBe(3)
			expect(missed.color):toBe("yellow")
			expect(crafting.craft(crafter(3), "plate", { bar = 3, coal = 1 }, {}, -0.1).skillUp):toBe(false)
			expect(crafting.craft(crafter(3), "plate", { bar = 3, coal = 1 }, {}, math.nan).skillUp):toBe(false)
			local capped = crafting.craft(crafter(8), "plate", { bar = 3, coal = 1 }, {}, 0)
			expect(capped.ok):toBe(true)
			expect(capped.skillUp):toBe(false)
			expect(capped.skill):toBe(8)
		end)

		it("returns the caller's state and inventory untouched on every refusal", function()
			local state = crafter(1)
			local inventory = { copper_ore = 1 }
			for _, recipeId in { "absent", "bar", "plate" } do
				local refused = crafting.craft(state, recipeId, inventory, forge, 0, 0, 10)
				expect(refused.ok):toBe(false)
				expect(refused.state == state):toBe(true)
				expect(refused.inventory == inventory):toBe(true)
				expect(refused.skillUp):toBe(false)
				expect(refused.color):toBeNil()
				expect(refused.skill):toBe(0)
				expect(refused.quality):toBeNil()
				expect(refused.produced):toBeNil()
			end
			expect(crafting.craft(state, "absent", inventory, forge, 0).reason):toBe("unknown_recipe")
			expect(crafting.craft(state, "bar", inventory, forge, 0).reason):toBe("missing_reagents")
			expect(crafting.craft(state, "plate", inventory, forge, 0).reason):toBe("skill_too_low")
			expect(inventory):toEqual({ copper_ore = 1 })
			expect(state):toEqual(crafter(1))
		end)

		it("rolls quality only for gear and stores the result under the quality item id", function()
			table.clear(probe.quality)
			local fine = crafting.craft(crafter(3), "blade", { bar = 1 }, {}, 0.999, 0.1)
			expect(fine.quality):toBe("fine")
			expect(fine.produced):toEqual({ itemId = "blade:fine", quantity = 1 })
			expect(fine.inventory):toEqual({ ["blade:fine"] = 1 })
			local plain = crafting.craft(crafter(3), "blade", { bar = 1 }, {}, 0.999)
			expect(plain.quality):toBe("normal")
			expect(plain.produced):toEqual({ itemId = "blade", quantity = 1 })
			expect(probe.quality):toEqual({ { color = "yellow", roll = 0.1 }, { color = "yellow" } })
			crafting.craft(crafter(3), "plate", { bar = 3, coal = 1 }, {}, 0.999, 0.1)
			expect(#probe.quality):toBe(2)
		end)

		it("refuses when the quality variant's own stack is already full", function()
			local inventory = { bar = 1, ["blade:fine"] = 10 }
			expect(crafting.plan(crafter(1), "blade", inventory, {}).ok):toBe(true)
			local refused = crafting.craft(crafter(1), "blade", inventory, {}, 0, 0.1)
			expect(refused.ok):toBe(false)
			expect(refused.reason):toBe("inventory_full")
			expect(refused.inventory == inventory):toBe(true)
			expect(crafting.craft(crafter(1), "blade", inventory, {}, 0, 0.9).ok):toBe(true)
			inventory["blade:fine"] = 9
			expect(crafting.craft(crafter(1), "blade", inventory, {}, 0, 0.1).inventory):toEqual({ ["blade:fine"] = 10 })
		end)

		it("refuses when the result would exceed the caller's inventory entry limit", function()
			local inventory = { bar = 2 }
			expect(crafting.craft(crafter(1), "charm", inventory, {}, 0, nil, 1).reason):toBe("inventory_full")
			expect(crafting.craft(crafter(1), "charm", inventory, {}, 0, nil, 2).ok):toBe(true)
			expect(crafting.craft(crafter(1), "charm", { bar = 1 }, {}, 0, nil, 1).inventory):toEqual({ charm = 1 })
			expect(crafting.craft(crafter(1), "charm", { bar = 1 }, {}, 0, nil, 0).reason):toBe("inventory_full")
			expect(crafting.craft(crafter(1), "charm", { bar = 1 }, {}, 0, nil, -1).reason):toBe("inventory_full")
			expect(crafting.craft(crafter(1), "charm", inventory, {}, 0).ok):toBe(true)
			expect(inventory):toEqual({ bar = 2 })
		end)

		it("leaves its inputs unchanged and repeats the outcome for the same rolls", function()
			local state = crafter(3)
			local inventory = { bar = 4, coal = 2 }
			local stations = { forge = true }
			local first = crafting.craft(state, "plate", inventory, stations, 0.2, 0.3, 5)
			local second = crafting.craft(state, "plate", inventory, stations, 0.2, 0.3, 5)
			expect(first):toEqual(second)
			expect(first.inventory == inventory):toBe(false)
			expect(first.state == state):toBe(false)
			expect(state):toEqual(crafter(3))
			expect(inventory):toEqual({ bar = 4, coal = 2 })
			expect(stations):toEqual({ forge = true })
			expect(first.inventory):toEqual({ bar = 1, coal = 1, plate = 2 })
		end)
	end)
end
