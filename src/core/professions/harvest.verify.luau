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
			expect((harvest.canAttempt(known(1), "primary", hide(1)))):toBe(true)
		end)

		it("gives one reason from an attempt and a harvest for the same refusal", function()
			local function both(state: Skills.State, row: Types.NodeKind): (string?, string?)
				local allowed, reason = harvest.canAttempt(state, row.profession, row)
				local outcome = harvest.harvestNode(state, row, fixed({}))
				expect(allowed):toBe(outcome.ok)
				return reason, outcome.reason
			end
			local absent, absentHarvest = both(known(8), node("absent", 1, 1, 1, {}))
			expect(absent):toBe("unknown_profession")
			expect(absentHarvest):toBe("unknown_profession")
			local stale: Skills.State = { skills = { absent = 8 }, recipes = {} }
			local carried, carriedHarvest = both(stale, node("absent", 1, 1, 1, {}))
			expect(carried):toBe("unknown_profession")
			expect(carriedHarvest):toBe("unknown_profession")
			local unlearned, unlearnedHarvest = both(known(8), node("fish", 1, 1, 1, {}))
			expect(unlearned):toBe("profession_not_known")
			expect(unlearnedHarvest):toBe("profession_not_known")
			local low, lowHarvest = both(known(1), node("primary", 2, 1, 1, {}))
			expect(low):toBe("skill_too_low")
			expect(lowHarvest):toBe("skill_too_low")
			local allowed, allowedHarvest = both(known(2), node("primary", 2, 1, 1, {}))
			expect(allowed):toBeNil()
			expect(allowedHarvest):toBeNil()
			local skinner: Skills.State = { skills = { other = 2 }, recipes = {} }
			local unknownSkin = Harvest.create({ core = core, skinningId = "absent" })
			expect(select(2, unknownSkin.canAttempt(skinner, "absent", hide(1)))):toBe("unknown_profession")
			expect(unknownSkin.skinCorpse(skinner, hide(1), fixed({})).reason):toBe("unknown_profession")
			expect(select(2, harvest.canAttempt(skinner, "other", hide(3)))):toBe("skill_too_low")
			expect(harvest.skinCorpse(skinner, hide(3), fixed({})).reason):toBe("skill_too_low")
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

		it("uses the single yield without a yield roll when the range is one value", function()
			local single, singleUsed = rolls({ 0.999 })
			expect(harvest.harvestNode(known(1), node("primary", 1, 2, 2, {}), single).yields[1].quantity):toBe(2)
			expect(singleUsed()):toBe(1)
		end)

		it("refuses a row whose yield is below one, reversed or not a whole number", function()
			local ranges = {
				{ 0, 0 },
				{ 0, 3 },
				{ -1, 1 },
				{ 4, 1 },
				{ 1.5, 2 },
				{ 1, 2.5 },
				{ math.nan, 2 },
				{ 1, math.nan },
				{ 1, math.huge },
				{ math.huge, math.huge },
			}
			for _, range in ranges do
				local row = node("primary", 1, range[1], range[2], {})
				local rng, used = rolls({})
				expect(function()
					harvest.harvestNode(known(1), row, rng)
				end):toThrow("yield")
				expect(function()
					harvest.canAttempt(known(1), "primary", row)
				end):toThrow("yield")
				expect(used()):toBe(0)
			end
			expect(function()
				harvest.harvestNode(known(1), node("primary", 1, 0, 0, {}), fixed({}))
			end):toThrow("invalid minimum yield")
			expect(function()
				harvest.harvestNode(known(1), node("primary", 1, 4, 1, {}), fixed({}))
			end):toThrow("invalid maximum yield")
			local skin = hide(1)
			skin.minYield = 0
			expect(function()
				harvest.skinCorpse({ skills = { other = 2 }, recipes = {} }, skin, fixed({}))
			end):toThrow("invalid minimum yield")
		end)

		it("refuses a row with an extra whose quantity is below one or not a whole number", function()
			for _, quantity in { 0, -1, 1.5, math.nan, math.huge } do
				local row = node("primary", 1, 1, 1, { { itemId = "gem", chance = 1, quantity = quantity } })
				local rng, used = rolls({})
				expect(function()
					harvest.harvestNode(known(1), row, rng)
				end):toThrow("invalid extra quantity")
				expect(function()
					harvest.canAttempt(known(1), "primary", row)
				end):toThrow("invalid extra quantity")
				expect(used()):toBe(0)
			end
		end)

		it("rejects an invalid row before it considers the profession or the skill", function()
			local row = node("absent", 9, 0, 0, {})
			expect(function()
				harvest.harvestNode(known(1), row, fixed({}))
			end):toThrow("invalid minimum yield")
			expect(function()
				harvest.canAttempt(known(1), "absent", row)
			end):toThrow("invalid minimum yield")
		end)

		it("clamps a finite yield roll below zero to the minimum", function()
			local row = node("primary", 1, 1, 3, {})
			local function quantity(roll: number): number
				return harvest.harvestNode(known(1), row, fixed({ roll })).yields[1].quantity
			end
			expect(quantity(-0.001)):toBe(1)
			expect(quantity(-0.5)):toBe(1)
			expect(quantity(-1e308)):toBe(1)
			expect(quantity(1e308)):toBe(3)
			expect(quantity(50)):toBe(3)
		end)

		it("never adds a chance-zero extra, whatever finite roll is drawn", function()
			local extras: { Types.Extra } = {
				{ itemId = "never", chance = 0, quantity = 1 },
				{ itemId = "rare", chance = 0.25, quantity = 1 },
			}
			local result = harvest.harvestNode(known(1), node("primary", 1, 1, 1, extras), fixed({ -0.5, -0.5 }))
			expect(result.yields):toEqual({
				{ itemId = "copper_ore", quantity = 1 },
				{ itemId = "rare", quantity = 1 },
			})
		end)

		it("refuses a yield or extra roll that is not finite and grants nothing", function()
			local extras: { Types.Extra } = { { itemId = "gem", chance = 1, quantity = 2 } }
			for _, value in { math.huge, -math.huge, math.nan } do
				local before = known(1)
				local yieldRolls, yieldUsed = rolls({ value, 0, 0 })
				local unrolled = harvest.harvestNode(before, node("primary", 1, 1, 3, extras), yieldRolls)
				expect(unrolled):toEqual({
					ok = false,
					reason = "invalid_sample",
					state = before,
					yields = {},
					skillUp = false,
					skill = 0,
				})
				expect(unrolled.state == before):toBe(true)
				expect(yieldUsed()):toBe(1)
				local extraRolls, extraUsed = rolls({ 0.5, value, 0 })
				local unlucky = harvest.harvestNode(before, node("primary", 1, 1, 3, extras), extraRolls)
				expect(unlucky.ok):toBe(false)
				expect(unlucky.reason):toBe("invalid_sample")
				expect(unlucky.yields):toEqual({})
				expect(unlucky.state == before):toBe(true)
				expect(unlucky.skillUp):toBe(false)
				expect(extraUsed()):toBe(2)
				local skinner: Skills.State = { skills = { other = 2 }, recipes = {} }
				local skin = hide(1)
				skin.maxYield = 2
				expect(harvest.skinCorpse(skinner, skin, fixed({ value })).reason):toBe("invalid_sample")
			end
		end)

		it("yields without a skill point when only the skill roll is not finite", function()
			for _, value in { math.huge, -math.huge, math.nan } do
				local before = known(1)
				local rng, used = rolls({ value })
				local result = harvest.harvestNode(before, node("primary", 1, 2, 2, {}), rng)
				expect(result.ok):toBe(true)
				expect(result.yields):toEqual({ { itemId = "copper_ore", quantity = 2 } })
				expect(result.skillUp):toBe(false)
				expect(result.skill):toBe(1)
				expect(result.state == before):toBe(true)
				expect(used()):toBe(1)
			end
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
