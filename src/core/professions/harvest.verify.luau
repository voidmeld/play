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

		it("gives an unchecked row the same refusals as any other row", function()
			local row = node("absent", 9, 0, 0, {})
			expect(harvest.harvestNode(known(1), row, fixed({})).reason):toBe("unknown_profession")
			expect(select(2, harvest.canAttempt(known(1), "absent", row))):toBe("unknown_profession")
			local low = node("primary", 9, 4, 1, {})
			expect(harvest.harvestNode(known(1), low, fixed({})).reason):toBe("skill_too_low")
			expect(select(2, harvest.canAttempt(known(1), "primary", low))):toBe("skill_too_low")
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
	end)
end
