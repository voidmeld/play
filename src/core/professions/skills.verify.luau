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

local function state(skills: { [string]: number }, recipes: { [string]: boolean }): Skills.State
	return { skills = skills, recipes = recipes }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profession skills", function()
		it("exposes the configured limits and a frozen catalogue indexed by id", function()
			expect(core.SKILL_CAP):toBe(10)
			expect(core.PRIMARY_SLOTS):toBe(2)
			expect(core.START_SKILL):toBe(1)
			expect(core.SKILL_UP_CHANCE):toEqual({ orange = 1, yellow = 0.5, green = 0.25 })
			expect(#core.catalogue):toBe(4)
			expect(core.byId.cook.primary):toBe(false)
			expect(table.isfrozen(core)):toBe(true)
			expect(table.isfrozen(core.catalogue)):toBe(true)
			expect(table.isfrozen(core.byId)):toBe(true)
			expect(assert(core.profession("miner")).kind):toBe("gathering")
			expect(core.profession("absent")):toBeNil()
			expect(core.profession("")):toBeNil()
			expect(core.profession(1)):toBeNil()
			expect(core.profession(nil)):toBeNil()
		end)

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

		it("starts from a fresh empty state", function()
			expect(core.default()):toEqual({ skills = {}, recipes = {} })
			expect(core.default() == core.default()):toBe(false)
			expect(core.default().skills == core.default().skills):toBe(false)
		end)

		it("normalizes skills within the start and cap bounds and drops everything else", function()
			local function skills(raw: unknown): { [string]: number }
				return core.normalize({ skills = raw }).skills
			end
			expect(skills({ smith = 1, cook = 10 })):toEqual({ smith = 1, cook = 10 })
			expect(skills({ smith = 0, cook = 11 })):toEqual({})
			expect(skills({ smith = 1.5, cook = -1 })):toEqual({})
			expect(skills({ smith = math.nan, cook = math.huge })):toEqual({})
			expect(skills({ smith = "3", cook = true })):toEqual({})
			expect(skills({ absent = 3, cook = 2 })):toEqual({ cook = 2 })
			expect(skills("skills")):toEqual({})
			expect(skills(nil)):toEqual({})
		end)

		it("drops an infinite skill even when the cap is unbounded", function()
			local supplied = config()
			supplied.skillCap = math.huge
			local open = Skills.create(supplied)
			local normalized = open.normalize({ skills = { smith = math.huge, tailor = -math.huge, cook = 5000 } })
			expect(normalized.skills):toEqual({ cook = 5000 })
		end)

		it("keeps only the first primaries in catalogue order up to the slot limit", function()
			local normalized = core.normalize({ skills = { miner = 3, tailor = 2, smith = 1, cook = 4 } })
			expect(normalized.skills):toEqual({ smith = 1, tailor = 2, cook = 4 })
			expect(core.normalize({ skills = { miner = 3, smith = 0, tailor = 2 } }).skills):toEqual({
				tailor = 2,
				miner = 3,
			})
		end)

		it("keeps only recipes flagged true whose profession survived, and adds the host quest inputs", function()
			local raw = {
				skills = { smith = 1, miner = 1, tailor = 1 },
				recipes = { basic = true, advanced = false, scroll = 1, stew = true, weave = true, absent = true },
			}
			local normalized = core.normalize(raw)
			expect(normalized.recipes):toEqual({ basic = true, weave = true })
			expect(
				core.normalize({ skills = { smith = 1, tailor = 1, miner = 1 }, recipes = { weave = true } }).recipes
			):toEqual({
				weave = true,
			})
			expect(
				core.normalize({ skills = { miner = 1, cook = 1 }, recipes = { weave = true, stew = true } }).recipes
			):toEqual({
				stew = true,
			})
			expect(normalized.questInputs):toEqual({ seen = true })
			expect(core.normalize(nil).questInputs):toBeNil()
			expect(core.normalize(7)):toEqual({ skills = {}, recipes = {} })
			expect(core.normalize({ recipes = { basic = true } }).recipes):toEqual({})
			expect(raw.recipes.absent):toBe(true)
			expect(raw.skills.miner):toBe(1)
		end)

		it("copies a state so the copy can change without touching the original", function()
			local before: Skills.State =
				{ skills = { smith = 2 }, recipes = { basic = true }, questInputs = { a = true } }
			local copied = core.copy(before)
			expect(copied):toEqual(before)
			expect(copied.skills == before.skills):toBe(false)
			expect(copied.recipes == before.recipes):toBe(false)
			expect(copied.questInputs == before.questInputs):toBe(false)
			copied.skills.smith = 9
			copied.recipes.basic = nil
			expect(before.skills.smith):toBe(2)
			expect(before.recipes.basic):toBe(true)
			expect(core.copy(state({}, {})).questInputs):toBeNil()
		end)

		it("answers what a state knows and how many primary slots remain", function()
			local current = state({ smith = 4, cook = 2, absent = 3 }, {})
			expect(core.knows(current, "smith")):toBe(true)
			expect(core.knows(current, "tailor")):toBe(false)
			expect(core.skillOf(current, "smith")):toBe(4)
			expect(core.skillOf(current, "tailor")):toBe(0)
			expect(core.primaryCount(current)):toBe(1)
			expect(core.primarySlotsFree(current)):toBe(1)
			expect(core.primaryCount(core.default())):toBe(0)
			expect(core.primarySlotsFree(state({ smith = 1, tailor = 1 }, {}))):toBe(0)
			expect(core.primarySlotsFree(state({ smith = 1, tailor = 1, miner = 1 }, {}))):toBe(-1)
		end)

		it("learns a profession at the start skill and refuses unknown, repeated and over-limit ones", function()
			local learned, none = core.learn(core.default(), "smith")
			expect(none):toBeNil()
			expect(learned):toEqual({ skills = { smith = 1 }, recipes = {} })
			local full = state({ smith = 5, tailor = 1 }, {})
			local allowed, absent = core.canLearn(full, "absent")
			expect(allowed):toBe(false)
			expect(absent):toBe("unknown_profession")
			expect(select(2, core.canLearn(full, 7))):toBe("unknown_profession")
			expect(select(2, core.canLearn(full, "smith"))):toBe("already_known")
			expect(select(2, core.canLearn(full, "miner"))):toBe("primary_slots_full")
			expect((core.canLearn(full, "cook"))):toBe(true)
			expect(select(2, core.canLearn(full, "cook"))):toBeNil()
			local refused, reason = core.learn(full, "miner")
			expect(refused):toBeNil()
			expect(reason):toBe("primary_slots_full")
			expect(assert(core.learn(full, "cook")).skills):toEqual({ smith = 5, tailor = 1, cook = 1 })
			expect(full):toEqual(state({ smith = 5, tailor = 1 }, {}))
		end)

		it("unlearns a primary with its recipes and any stale recipe, and refuses the rest", function()
			local before = state(
				{ smith = 5, tailor = 2, cook = 3 },
				{ basic = true, weave = true, stew = true, gone = true }
			)
			local after = assert(core.unlearn(before, "smith"))
			expect(after):toEqual(state({ tailor = 2, cook = 3 }, { weave = true, stew = true }))
			expect(before.skills.smith):toBe(5)
			expect(before.recipes.basic):toBe(true)
			expect(before.recipes.gone):toBe(true)
			local none, absent = core.unlearn(before, "absent")
			expect(none):toBeNil()
			expect(absent):toBe("unknown_profession")
			expect(select(2, core.unlearn(before, nil))):toBe("unknown_profession")
			expect(select(2, core.unlearn(before, "miner"))):toBe("not_known")
			expect(select(2, core.unlearn(before, "cook"))):toBe("secondary_cannot_unlearn")
			expect(select(2, core.unlearn(core.default(), "cook"))):toBe("not_known")
		end)

		it("colours difficulty by the threshold the skill has reached", function()
			expect(core.colorFor(1, thresholds)):toBeNil()
			expect(core.colorFor(2, thresholds)):toBe("orange")
			expect(core.colorFor(3, thresholds)):toBe("orange")
			expect(core.colorFor(4, thresholds)):toBe("yellow")
			expect(core.colorFor(6, thresholds)):toBe("green")
			expect(core.colorFor(7, thresholds)):toBe("green")
			expect(core.colorFor(8, thresholds)):toBe("grey")
			expect(core.colorFor(1000, thresholds)):toBe("grey")
			expect(core.colorFor(-5, thresholds)):toBeNil()
			expect(core.colorFor(0, { orange = 0, yellow = 0, green = 0, grey = 0 })):toBe("grey")
			expect(core.skillUpChance("orange")):toBe(1)
			expect(core.skillUpChance("yellow")):toBe(0.5)
			expect(core.skillUpChance("green")):toBe(0.25)
			expect(core.skillUpChance("grey")):toBe(0)
			expect(core.skillUpChance(nil)):toBe(0)
		end)

		it("advances one point only when the roll is below the colour's chance", function()
			local before = state({ smith = 4 }, {})
			local after, gained, color = core.rollSkillUp(before, "smith", thresholds, 0.499)
			expect(gained):toBe(true)
			expect(color):toBe("yellow")
			expect(after.skills.smith):toBe(5)
			expect(after == before):toBe(false)
			expect(before.skills.smith):toBe(4)
			local held, missed = core.rollSkillUp(before, "smith", thresholds, 0.5)
			expect(missed):toBe(false)
			expect(held == before):toBe(true)
			expect((select(2, core.rollSkillUp(state({ smith = 2 }, {}), "smith", thresholds, 0.999)))):toBe(true)
			expect((select(2, core.rollSkillUp(state({ smith = 2 }, {}), "smith", thresholds, 1)))):toBe(false)
			expect((select(2, core.rollSkillUp(state({ smith = 6 }, {}), "smith", thresholds, 0.249)))):toBe(true)
			expect((select(2, core.rollSkillUp(state({ smith = 6 }, {}), "smith", thresholds, 0.25)))):toBe(false)
			expect((select(2, core.rollSkillUp(before, "smith", thresholds, 0)))):toBe(true)
		end)

		it("never advances below the first threshold, at grey, at the cap, unlearned or on an invalid roll", function()
			local function outcome(skill: number?, roll: number): (boolean, Skills.Color?)
				local before = state({ smith = skill }, {})
				local after, gained, color = core.rollSkillUp(before, "smith", thresholds, roll)
				expect(after == before):toBe(true)
				return gained, color
			end
			local low, lowColor = outcome(1, 0)
			expect(low):toBe(false)
			expect(lowColor):toBeNil()
			local grey, greyColor = outcome(8, 0)
			expect(grey):toBe(false)
			expect(greyColor):toBe("grey")
			local unlearned, unlearnedColor = outcome(nil, 0)
			expect(unlearned):toBe(false)
			expect(unlearnedColor):toBeNil()
			expect((outcome(4, -0.001))):toBe(false)
			expect((outcome(4, math.nan))):toBe(false)
			expect((outcome(4, math.huge))):toBe(false)
			local easy: Types.Thresholds = { orange = 1, yellow = 20, green = 30, grey = 40 }
			local capped = state({ smith = 10 }, {})
			local after, gained, color = core.rollSkillUp(capped, "smith", easy, 0)
			expect(after == capped):toBe(true)
			expect(gained):toBe(false)
			expect(color):toBe("orange")
			expect((select(2, core.rollSkillUp(state({ smith = 9 }, {}), "smith", easy, 0)))):toBe(true)
		end)

		it("gates learning a recipe by profession, repetition, source and skill", function()
			local smith = state({ smith = 3 }, { basic = true })
			local allowed, none = core.canLearnRecipe(smith, "scroll", "item")
			expect(allowed):toBe(true)
			expect(none):toBeNil()
			expect(select(2, core.canLearnRecipe(smith, "absent", "trainer"))):toBe("unknown_recipe")
			expect(select(2, core.canLearnRecipe(smith, nil, "trainer"))):toBe("unknown_recipe")
			expect(select(2, core.canLearnRecipe(smith, "stew", "trainer"))):toBe("profession_not_known")
			expect(select(2, core.canLearnRecipe(smith, "basic", "trainer"))):toBe("already_known")
			expect(select(2, core.canLearnRecipe(smith, "scroll", "trainer"))):toBe("not_taught_by_trainer")
			expect(select(2, core.canLearnRecipe(smith, "advanced", "item"))):toBe("no_recipe_item")
			expect(select(2, core.canLearnRecipe(smith, "advanced", "trainer"))):toBe("skill_too_low")
			expect(select(2, core.canLearnRecipe(state({ smith = 2 }, {}), "scroll", "item"))):toBe("skill_too_low")
			expect((core.canLearnRecipe(state({ smith = 5 }, {}), "advanced", "trainer"))):toBe(true)
			expect((core.canLearnRecipe(state({ cook = 1 }, {}), "stew", "trainer"))):toBe(true)
		end)

		it("learns a recipe from a trainer or an item without changing the prior state", function()
			local smith = state({ smith = 3 }, {})
			local taught = assert(core.learnRecipe(smith, "basic", "trainer"))
			expect(taught.recipes):toEqual({ basic = true })
			expect(smith.recipes):toEqual({})
			local refused, reason = core.learnRecipe(taught, "basic", "trainer")
			expect(refused):toBeNil()
			expect(reason):toBe("already_known")
			local read, none, source = core.learnFromItem(taught, "scroll_item")
			expect(none):toBeNil()
			expect(assert(read).recipes):toEqual({ basic = true, scroll = true })
			expect(assert(source).id):toBe("scroll")
			local again, known, same = core.learnFromItem(assert(read), "scroll_item")
			expect(again):toBeNil()
			expect(known):toBe("already_known")
			expect(assert(same).id):toBe("scroll")
			local nothing, unusable, absent = core.learnFromItem(taught, "basic")
			expect(nothing):toBeNil()
			expect(unusable):toBe("not_a_recipe_item")
			expect(absent):toBeNil()
			expect(select(2, core.learnFromItem(taught, nil))):toBe("not_a_recipe_item")
		end)

		it("lists known recipes and the trainer roster with a status per recipe", function()
			local smith = state({ smith = 3 }, { basic = true, scroll = true })
			local known = core.knownRecipes(smith, "smith")
			expect(#known):toBe(2)
			expect(known[1].id):toBe("basic")
			expect(known[2].id):toBe("scroll")
			expect(core.knownRecipes(smith, "cook")):toEqual({})
			expect(core.knownRecipes(smith, "absent")):toEqual({})
			local roster = core.trainerRoster(smith, "smith")
			expect(#roster):toBe(2)
			expect(roster[1].recipe.id):toBe("basic")
			expect(roster[1].status):toBe("known")
			expect(roster[1].cost):toBe(2)
			expect(roster[2].recipe.id):toBe("advanced")
			expect(roster[2].status):toBe("skill_too_low")
			expect(roster[2].cost):toBe(9)
			expect(core.trainerRoster(state({ smith = 5 }, {}), "smith")[2].status):toBe("learnable")
			local stranger = core.trainerRoster(smith, "cook")
			expect(#stranger):toBe(1)
			expect(stranger[1].status):toBe("profession_not_known")
			expect(stranger[1].cost):toBe(0)
			expect(core.trainerRoster(smith, "absent")):toEqual({})
		end)

		it("compares states by skills, recipes and quest inputs", function()
			local left = state({ smith = 3, cook = 1 }, { basic = true })
			expect(core.sameState(left, state({ smith = 3, cook = 1 }, { basic = true }))):toBe(true)
			expect(core.sameState(left, state({ smith = 4, cook = 1 }, { basic = true }))):toBe(false)
			expect(core.sameState(left, state({ smith = 3 }, { basic = true }))):toBe(false)
			expect(core.sameState(left, state({ smith = 3, cook = 1, miner = 1 }, { basic = true }))):toBe(false)
			expect(core.sameState(left, state({ smith = 3, cook = 1 }, {}))):toBe(false)
			expect(core.sameState(left, state({ smith = 3, cook = 1 }, { basic = true, scroll = true }))):toBe(false)
			expect(core.sameState(left, state({ smith = 3, cook = 1 }, { basic = true, scroll = false }))):toBe(false)
			expect(core.sameState(state({ smith = 3, cook = 1 }, { basic = true, scroll = true }), left)):toBe(false)
			expect(core.sameState(left, state({ smith = 3, cook = 1 }, { basic = false }))):toBe(false)
			expect(core.sameState(core.default(), core.default())):toBe(true)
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

		it("freezes a state without quest inputs without inventing them", function()
			local frozen = core.freezeState(state({ smith = 3 }, { basic = true }))
			expect(frozen):toEqual({ skills = { smith = 3 }, recipes = { basic = true } })
			expect(frozen.questInputs):toBeNil()
			expect(table.isfrozen(frozen)):toBe(true)
		end)
	end)

	it("returns a frozen profession skill rule set", function()
		expect(table.isfrozen(core)):toBe(true)
	end)
end
