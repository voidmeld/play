--!strict

local Bdd = require("@verify/src/bdd")
local Catalog = require("../../../tools/fixtures/profession-catalog")
local Crafting = require("./crafting")
local Gathering = require("./gathering")
local Session = require("./session")
local Spec = require("../../../tools/fixtures/spec")
local Types = require("./types")
local Verify = require("@verify/src/core")

local thresholds = Catalog.thresholds
local recipe = Catalog.recipe
local recipes = Catalog.recipes
local core = Catalog.core
local craft = Catalog.craft
local harvest = Catalog.harvest
local node = Catalog.node
local fish = Catalog.fish
local session = Catalog.session
local learned = Catalog.learned

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("profession transactions", function()
		it("carries caller-defined recipe sources and activity labels through planning", function()
			local custom: Types.Recipe = {
				id = recipe.id,
				profession = recipe.profession,
				slug = recipe.slug,
				name = recipe.name,
				requiredSkill = recipe.requiredSkill,
				thresholds = recipe.thresholds,
				reagents = recipe.reagents,
				output = recipe.output,
				source = "quest_reward",
				rung = "ranked_arena",
				station = recipe.station,
				item = recipe.item,
			}
			local catalog = table.clone(recipes)
			catalog.get = function(id: unknown): Types.Recipe?
				return if id == custom.id then custom else nil
			end
			local configured = Crafting.create({ core = core, recipes = catalog, maxStack = 10 })
			local planned = configured.plan(learned(), "recipe", { ore = 2 }, { bench = true })
			expect(planned.ok):toBe(true)
			local accepted = assert(planned.recipe)
			Spec.is(accepted.source, "quest_reward", accepted.rung, "ranked_arena")
		end)
		it("admits configured skills and releases recipes without changing the prior snapshot", function()
			local first = assert(core.learn(core.default(), "primary"))
			local refused, reason = core.learn(first, "other")
			Spec.is(refused, nil, reason, "primary_slots_full")
			local second = assert(core.learnRecipe(first, "recipe", "trainer"))
			local removed = assert(core.unlearn(second, "primary"))
			Spec.is(removed.recipes.recipe, nil, second.recipes.recipe, true, first.recipes.recipe, nil)
			local normalized =
				core.normalize({ skills = { primary = 1, other = 2, fish = math.huge }, recipes = { recipe = true } })
			expect(normalized):toEqual(second)
			expect(core.normalize(false)):toEqual(core.default())
		end)
		it("preserves reagents on refusal and frees a consumed slot before admitting output", function()
			local before = { ore = 2 }
			local unavailable = craft.craft(learned(), "recipe", before, {}, 0, 0, 1)
			Spec.is(unavailable.reason, "needs_bench", unavailable.inventory, before)
			local full = craft.craft(learned(), "recipe", { ore = 2, bar = 10 }, { bench = true }, 0, 0, 2)
			expect(full.reason):toBe("inventory_full")
			local done = craft.craft(learned(), "recipe", before, { bench = true }, 0, 0, 1)
			expect(done.ok):toBe(true)
			Spec.equal(done.inventory, { bar = 1 }, before, { ore = 2 })
			expect(done.skill):toBe(2)
		end)
		it("gates harvesting and uses the supplied yield and advancement rolls", function()
			expect(harvest.harvestNode(core.default(), node, function()
				return 0
			end).reason):toBe("profession_not_known")
			local before = learned()
			local result = harvest.harvestNode(before, node, function()
				return 0
			end)
			expect(result.yields):toEqual({ { itemId = "ore", quantity = 2 }, { itemId = "extra", quantity = 1 } })
			Spec.is(result.skill, 2, before.skills.primary, 1)
			local capped = learned()
			capped.skills.primary = 8
			expect((select(2, core.rollSkillUp(capped, "primary", thresholds, 0)))):toBe(false)
		end)
		it("interrupts work on damage, movement and host policy before completion", function()
			local sample: Session.Sample = { now = 0, x = 0, z = 0, health = 10, alive = true, inCombat = false }
			local active = assert(session.begin("gather", "node", 1, sample))
			local nextSample = table.clone(sample)
			nextSample.now, nextSample.health = 2, 9
			expect(select(2, session.check(active, nextSample))):toBe("damaged")
			nextSample.health, nextSample.x = 10, 4
			expect(select(2, session.check(active, nextSample))):toBe("moved")
			nextSample.x, nextSample.arrivalProtected = 0, true
			expect(select(2, session.check(active, nextSample))):toBe("protected")
			nextSample.arrivalProtected = false
			expect((session.check(active, nextSample))):toBe("complete")
		end)
		it("retains the claimed amount on replay and refuses clock regression and missing scaling policy", function()
			local kernel = Gathering.create({
				realms = { team = true },
				minYieldMultiplier = 1,
				maxYieldMultiplier = 4,
				resolveYield = function(row, realm, multiplier): number?
					if row.spaceKind == "pve" then
						return if realm == nil and multiplier == nil then row.baseYield else nil
					end
					return if realm == "team" and type(multiplier) == "number"
						then math.floor(row.baseYield * multiplier + 0.5)
						else nil
				end,
			})
			local row: Gathering.Node = {
				id = "node",
				materialId = "ore",
				spaceKind = "contested",
				gatherDurationSec = 1,
				respawnPeriodSec = 10,
				baseYield = 2,
			}
			local before = kernel.emptyState()
			local started = assert(kernel.step(before, row, { kind = "start" }, 1))
			expect(kernel.step(started.state, row, { kind = "complete", eventId = "claim" }, 2)):toBeNil()
			local done = assert(
				kernel.step(
					started.state,
					row,
					{ kind = "complete", eventId = "claim", gatheringRealmId = "team", populationMultiplier = 2 },
					2
				)
			)
			local replay = assert(
				kernel.step(
					done.state,
					row,
					{ kind = "complete", eventId = "claim", gatheringRealmId = "team", populationMultiplier = 1 },
					12
				)
			)
			Spec.is(replay.replayed, true, replay.yieldAmount, 4, before.claims.claim, nil)
			expect(kernel.step(done.state, row, { kind = "start" }, 1)):toBeNil()
		end)
		it("admits a hook only within the bite window and gives junk no advancement", function()
			local line = assert(fish.cast(fish.idle(), learned(), 0, 0))
			Spec.is(select(2, fish.hook(line, 1)), "too_early", fish.hook(line, 2), true)
			expect(select(2, fish.hook(line, 3))):toBe("too_slow")
			local junk = fish.reel(learned(), "zone", function()
				return 0.9
			end)
			Spec.is(junk.itemId, "junk", junk.skillUp, false)
			local caught = fish.reel(learned(), "zone", function()
				return 0
			end)
			Spec.is(caught.itemId, "catch", caught.skill, 2)
		end)
	end)
end
