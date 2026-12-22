--!strict
local Bdd = require("@verify/src/bdd")
local Skills = require("./skills")
local Types = require("./types")
local Verify = require("@verify/src/core")

local thresholds: Types.Thresholds = { orange = 2, yellow = 4, green = 6, grey = 8 }

local function recipe(
	id: string,
	profession: string,
	requiredSkill: number,
	source: string,
	trainerCost: number?,
	recipeItemId: string?
): Types.Recipe
	return {
		id = id,
		profession = profession,
		slug = id,
		name = id,
		requiredSkill = requiredSkill,
		thresholds = thresholds,
		reagents = {},
		output = { itemId = id, quantity = 1 },
		source = source,
		rung = "pve",
		recipeItemId = recipeItemId,
		trainerCost = trainerCost,
		item = { kind = "material", name = id, lore = "", rarity = "normal", levelReq = 1 },
	}
end

local book: { Types.Recipe } = {
	recipe("basic", "smith", 1, "trainer", 2, nil),
	recipe("advanced", "smith", 5, "trainer", 9, nil),
	recipe("scroll", "smith", 3, "drop", nil, "scroll_item"),
	recipe("stew", "cook", 1, "trainer", 0, nil),
	recipe("weave", "tailor", 1, "trainer", 1, nil),
}

local byId: { [string]: Types.Recipe } = {}
for _, entry in book do
	byId[entry.id] = entry
end

local function config(): Skills.Config
	return {
		catalogue = {
			{ id = "smith", name = "Smith", kind = "primary_craft", primary = true, order = 1 },
			{ id = "tailor", name = "Tailor", kind = "primary_craft", primary = true, order = 2 },
			{ id = "miner", name = "Miner", kind = "gathering", primary = true, order = 3 },
			{ id = "cook", name = "Cook", kind = "secondary", primary = false, order = 4 },
		},
		skillCap = 10,
		primarySlots = 2,
		startSkill = 1,
		skillUpChance = { orange = 1, yellow = 0.5, green = 0.25 },
		questInputs = function(raw: unknown): { [string]: boolean }?
			return if type(raw) == "table" then { seen = true } else nil
		end,
		recipes = {
			get = function(id: unknown): Types.Recipe?
				return if type(id) == "string" then byId[id] else nil
			end,
			forProfession = function(professionId: string): { Types.Recipe }
				local out: { Types.Recipe } = {}
				for _, entry in book do
					if entry.profession == professionId then
						table.insert(out, entry)
					end
				end
				return out
			end,
			forRecipeItem = function(itemId: unknown): Types.Recipe?
				return if itemId == "scroll_item" then byId.scroll else nil
			end,
		},
	}
end

local core = Skills.create(config())

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profession skills", function()
		it("copies the catalogue and chance tables and leaves the configured tables untouched", function()
			local supplied = config()
			local configured = Skills.create(supplied)
			expect(table.isfrozen(supplied)):toBe(false)
			expect(table.isfrozen(supplied.catalogue)):toBe(false)
			expect(table.isfrozen(supplied.skillUpChance)):toBe(false)
			for _, row in supplied.catalogue do
				expect(table.isfrozen(row)):toBe(false)
			end
			expect(configured.catalogue == supplied.catalogue):toBe(false)
			expect(configured.SKILL_UP_CHANCE == supplied.skillUpChance):toBe(false)
			expect(configured.catalogue):toEqual(supplied.catalogue)
			expect(configured.SKILL_UP_CHANCE):toEqual(supplied.skillUpChance)
			expect(table.isfrozen(configured.SKILL_UP_CHANCE)):toBe(true)
			for index, row in configured.catalogue do
				expect(row == supplied.catalogue[index]):toBe(false)
				expect(table.isfrozen(row)):toBe(true)
				expect(configured.byId[row.id] == row):toBe(true)
			end
		end)

		it("keeps its rules when the configured tables change afterwards", function()
			local supplied = config()
			local configured = Skills.create(supplied)
			supplied.catalogue[1].name = "Changed"
			supplied.catalogue[4].primary = true
			supplied.skillUpChance.orange = 0
			table.remove(supplied.catalogue, 1)
			expect(#configured.catalogue):toBe(4)
			expect(assert(configured.profession("smith")).name):toBe("Smith")
			expect(configured.byId.cook.primary):toBe(false)
			expect(configured.skillUpChance("orange")):toBe(1)
			expect(configured.SKILL_UP_CHANCE.orange):toBe(1)
			expect(configured.normalize({ skills = { smith = 1, tailor = 1, cook = 1 } }).skills):toEqual({
				smith = 1,
				tailor = 1,
				cook = 1,
			})
		end)

		it("drops an infinite skill even when the cap is unbounded", function()
			local supplied = config()
			supplied.skillCap = math.huge
			local open = Skills.create(supplied)
			local normalized = open.normalize({ skills = { smith = math.huge, tailor = -math.huge, cook = 5000 } })
			expect(normalized.skills):toEqual({ cook = 5000 })
		end)

		it("reports a difference in quest inputs and tells an absent table from an empty one", function()
			local function tagged(questInputs: { [string]: boolean }?): Skills.State
				return { skills = { smith = 3 }, recipes = { basic = true }, questInputs = questInputs }
			end
			expect(core.sameState(tagged({ a = true }), tagged({ a = true }))):toBe(true)
			expect(core.sameState(tagged({ a = true, b = false }), tagged({ b = false, a = true }))):toBe(true)
			expect(core.sameState(tagged(nil), tagged(nil))):toBe(true)
			expect(core.sameState(tagged({}), tagged({}))):toBe(true)
			expect(core.sameState(tagged(nil), tagged({ a = true }))):toBe(false)
			expect(core.sameState(tagged({ a = true }), tagged(nil))):toBe(false)
			expect(core.sameState(tagged(nil), tagged({}))):toBe(false)
			expect(core.sameState(tagged({}), tagged(nil))):toBe(false)
			expect(core.sameState(tagged({ a = true }), tagged({ a = false }))):toBe(false)
			expect(core.sameState(tagged({ a = true }), tagged({ b = true }))):toBe(false)
			expect(core.sameState(tagged({ a = true }), tagged({ a = true, b = true }))):toBe(false)
			expect(core.sameState(tagged({ a = true, b = true }), tagged({ a = true }))):toBe(false)
			expect(core.sameState(tagged({ a = true }), tagged({}))):toBe(false)
			local different = tagged({ a = true })
			different.skills.smith = 4
			expect(core.sameState(tagged({ a = true }), different)):toBe(false)
		end)

		it("finds a state the same as its own copy whatever flags it holds", function()
			local odd: Skills.State = {
				skills = { smith = 3, absent = 7 },
				recipes = { basic = true, scroll = false },
				questInputs = { a = false },
			}
			expect(core.sameState(odd, odd)):toBe(true)
			expect(core.sameState(odd, core.copy(odd))):toBe(true)
			expect(core.sameState(core.copy(odd), odd)):toBe(true)
			expect(core.sameState(odd, core.freezeState(odd))):toBe(true)
		end)

		it("freezes a deep copy of skills, recipes and quest inputs and leaves the source mutable", function()
			local source: Skills.State =
				{ skills = { smith = 3 }, recipes = { basic = true }, questInputs = { a = true } }
			local frozen = core.freezeState(source)
			expect(frozen):toEqual({ skills = { smith = 3 }, recipes = { basic = true }, questInputs = { a = true } })
			expect(table.isfrozen(frozen)):toBe(true)
			expect(table.isfrozen(frozen.skills)):toBe(true)
			expect(table.isfrozen(frozen.recipes)):toBe(true)
			expect(table.isfrozen(assert(frozen.questInputs))):toBe(true)
			expect(frozen.questInputs == source.questInputs):toBe(false)
			expect(core.sameState(frozen, source)):toBe(true)
			expect(table.isfrozen(source)):toBe(false)
			expect(table.isfrozen(source.skills)):toBe(false)
			expect(table.isfrozen(source.recipes)):toBe(false)
			expect(table.isfrozen(assert(source.questInputs))):toBe(false)
			source.skills.smith = 4
			assert(source.questInputs).b = true
			expect(frozen.skills.smith):toBe(3)
			expect(frozen.questInputs):toEqual({ a = true })
			expect(core.sameState(frozen, source)):toBe(false)
			expect(core.sameState(core.freezeState(frozen), frozen)):toBe(true)
		end)
	end)
end
