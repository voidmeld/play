--!strict
local Bdd = require("@verify/src/bdd")
local Catalog = require("../../../tools/fixtures/profession-catalog")
local Harvest = require("./harvest")
local Skills = require("./skills")
local Types = require("./types")
local Verify = require("@verify/src/core")

local core = Catalog.core
local thresholds = Catalog.thresholds
local harvest = Harvest.create({ core = core, skinningId = "other" })

local function node(
	profession: string,
	requiredSkill: number,
	minYield: number,
	maxYield: number,
	extras: { Types.Extra }
): Types.NodeKind
	return {
		id = "node-a",
		profession = profession,
		name = "Node",
		itemId = "copper_ore",
		requiredSkill = requiredSkill,
		thresholds = thresholds,
		minYield = minYield,
		maxYield = maxYield,
		gatherSec = 1,
		respawnSec = 10,
		extras = extras,
	}
end

local function hide(requiredSkill: number): Types.SkinRow
	return {
		mobId = "beast-a",
		itemId = "hide",
		requiredSkill = requiredSkill,
		thresholds = thresholds,
		minYield = 1,
		maxYield = 1,
		skinSec = 1,
		extras = {},
	}
end

local function known(skill: number): Skills.State
	return { skills = { primary = skill }, recipes = {} }
end

local function rolls(values: { number }): (() -> number, () -> number)
	local used = 0
	return function(): number
		used += 1
		return values[used] or 0.999
	end, function(): number
		return used
	end
end

local function fixed(values: { number }): () -> number
	return (rolls(values))
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profession harvest", function()
		it("yields the node item, advances the skill and reports the difficulty colour", function()
			local rng = rolls({ 0.999 })
			local result = harvest.harvestNode(known(1), node("primary", 1, 3, 3, {}), rng)
			expect(result.ok):toBe(true)
			expect(result.reason):toBeNil()
			expect(result.yields):toEqual({ { itemId = "copper_ore", quantity = 3 } })
			expect(result.skillUp):toBe(true)
			expect(result.color):toBe("orange")
			expect(result.skill):toBe(2)
			expect(result.state.skills.primary):toBe(2)
			expect(table.isfrozen(harvest)):toBe(true)
		end)

		it("refuses a node whose profession is not in the catalogue or not learned", function()
			local before = known(1)
			local rng, used = rolls({})
			local unknown = harvest.harvestNode(before, node("absent", 1, 1, 1, {}), rng)
			expect(unknown.ok):toBe(false)
			expect(unknown.reason):toBe("unknown_profession")
			local unlearned = harvest.harvestNode(before, node("fish", 1, 1, 1, {}), rng)
			expect(unlearned.reason):toBe("profession_not_known")
			expect(unlearned.state == before):toBe(true)
			expect(unlearned.yields):toEqual({})
			expect(unlearned.skillUp):toBe(false)
			expect(unlearned.color):toBeNil()
			expect(unlearned.skill):toBe(0)
			expect(used()):toBe(0)
		end)

		it("refuses a node one point above the skill and admits one exactly at it", function()
			local rng, used = rolls({})
			local refused = harvest.harvestNode(known(4), node("primary", 5, 1, 1, {}), rng)
			expect(refused.ok):toBe(false)
			expect(refused.reason):toBe("skill_too_low")
			expect(refused.skill):toBe(0)
			expect(used()):toBe(0)
			expect(harvest.harvestNode(known(5), node("primary", 5, 1, 1, {}), rng).ok):toBe(true)
		end)

		it("answers whether an attempt may start without rolling anything", function()
			local allowed, none = harvest.canAttempt(known(2), "primary", node("primary", 2, 1, 1, {}))
			expect(allowed):toBe(true)
			expect(none):toBeNil()
			local low, lowReason = harvest.canAttempt(known(1), "primary", node("primary", 2, 1, 1, {}))
			expect(low):toBe(false)
			expect(lowReason):toBe("skill_too_low")
			local unlearned, unlearnedReason = harvest.canAttempt(known(8), "fish", node("fish", 1, 1, 1, {}))
			expect(unlearned):toBe(false)
			expect(unlearnedReason):toBe("profession_not_known")
			expect(select(2, harvest.canAttempt(known(8), "absent", node("absent", 1, 1, 1, {})))):toBe(
				"profession_not_known"
			)
			expect((harvest.canAttempt(known(1), "primary", hide(1)))):toBe(true)
		end)

		it("spreads the yield roll evenly across the inclusive range and caps a roll of one", function()
			local row = node("primary", 1, 1, 3, {})
			local function quantity(roll: number): number
				return harvest.harvestNode(known(1), row, fixed({ roll })).yields[1].quantity
			end
			expect(quantity(0)):toBe(1)
			expect(quantity(0.33)):toBe(1)
			expect(quantity(0.34)):toBe(2)
			expect(quantity(0.67)):toBe(3)
			expect(quantity(0.999)):toBe(3)
			expect(quantity(1)):toBe(3)
		end)

		it("uses the minimum without a yield roll when the range is empty or inverted", function()
			local single, singleUsed = rolls({ 0.999 })
			expect(harvest.harvestNode(known(1), node("primary", 1, 2, 2, {}), single).yields[1].quantity):toBe(2)
			expect(singleUsed()):toBe(1)
			local inverted, invertedUsed = rolls({ 0.999 })
			expect(harvest.harvestNode(known(1), node("primary", 1, 4, 1, {}), inverted).yields[1].quantity):toBe(4)
			expect(invertedUsed()):toBe(1)
			local zero = harvest.harvestNode(known(1), node("primary", 1, 0, 0, {}), fixed({}))
			expect(zero.yields):toEqual({ { itemId = "copper_ore", quantity = 0 } })
		end)

		it("adds an extra only when its roll is strictly below its chance", function()
			local extras: { Types.Extra } = {
				{ itemId = "gem", chance = 0.5, quantity = 2 },
				{ itemId = "dust", chance = 0.5, quantity = 1 },
				{ itemId = "never", chance = 0, quantity = 1 },
				{ itemId = "always", chance = 1, quantity = 4 },
			}
			local rng, used = rolls({ 0.5, 0.49, 0, 0.999, 0.999 })
			local result = harvest.harvestNode(known(1), node("primary", 1, 1, 1, extras), rng)
			expect(result.yields):toEqual({
				{ itemId = "copper_ore", quantity = 1 },
				{ itemId = "dust", quantity = 1 },
				{ itemId = "always", quantity = 4 },
			})
			expect(used()):toBe(5)
		end)

		it("draws the yield, then each extra, then the skill roll, in that order", function()
			local extras: { Types.Extra } = { { itemId = "gem", chance = 0.5, quantity = 1 } }
			local rng, used = rolls({ 0.999, 0, 0.6 })
			local result = harvest.harvestNode(known(3), node("primary", 1, 1, 2, extras), rng)
			expect(result.yields):toEqual({ { itemId = "copper_ore", quantity = 2 }, { itemId = "gem", quantity = 1 } })
			expect(result.color):toBe("yellow")
			expect(result.skillUp):toBe(false)
			expect(result.skill):toBe(3)
			expect(used()):toBe(3)
			local gained = harvest.harvestNode(known(3), node("primary", 1, 1, 2, extras), fixed({ 0.999, 0, 0.49 }))
			expect(gained.skillUp):toBe(true)
			expect(gained.skill):toBe(4)
		end)

		it("still yields at the skill cap and on a trivial node without advancing", function()
			local capped = harvest.harvestNode(known(8), node("primary", 1, 1, 1, {}), fixed({ 0 }))
			expect(capped.ok):toBe(true)
			expect(capped.skillUp):toBe(false)
			expect(capped.color):toBe("grey")
			expect(capped.skill):toBe(8)
			local trivial = harvest.harvestNode(known(7), node("primary", 1, 1, 1, {}), fixed({ 0 }))
			expect(trivial.skillUp):toBe(false)
			expect(trivial.color):toBe("grey")
			expect(trivial.yields):toEqual({ { itemId = "copper_ore", quantity = 1 } })
		end)

		it("resolves a corpse against the configured skinning profession", function()
			local unlearned = harvest.skinCorpse(known(8), hide(1), fixed({}))
			expect(unlearned.ok):toBe(false)
			expect(unlearned.reason):toBe("profession_not_known")
			local skinner: Skills.State = { skills = { other = 2 }, recipes = {} }
			expect(harvest.skinCorpse(skinner, hide(3), fixed({})).reason):toBe("skill_too_low")
			local skinned = harvest.skinCorpse(skinner, hide(2), fixed({ 0 }))
			expect(skinned.yields):toEqual({ { itemId = "hide", quantity = 1 } })
			expect(skinned.skill):toBe(3)
			local absent = Harvest.create({ core = core, skinningId = "absent" })
			expect(absent.skinCorpse(skinner, hide(1), fixed({})).reason):toBe("unknown_profession")
		end)

		it("leaves the state and the row unchanged and repeats the outcome for the same rolls", function()
			local before = known(1)
			local extras: { Types.Extra } = { { itemId = "gem", chance = 0.5, quantity = 1 } }
			local row = node("primary", 1, 1, 5, extras)
			local first = harvest.harvestNode(before, row, fixed({ 0.5, 0.1, 0.2 }))
			local second = harvest.harvestNode(before, row, fixed({ 0.5, 0.1, 0.2 }))
			expect(first):toEqual(second)
			expect(first.state == before):toBe(false)
			expect(before):toEqual(known(1))
			expect(row):toEqual(node("primary", 1, 1, 5, { { itemId = "gem", chance = 0.5, quantity = 1 } }))
			expect(first.yields[1].quantity):toBe(3)
		end)
	end)
end
