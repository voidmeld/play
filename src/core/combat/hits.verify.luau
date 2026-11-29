--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./hits")
local Verify = require("@verify/src/core")

local function config(roll: Module.Roll?): Module.Config
	return {
		miss = { base = 0.05, perLevelAbove = 0.01, perSkillBelowCap = 0.004, max = 0.95 },
		skill = { perLevel = 5, upFloor = 0.1, favoredGap = 4 },
		crit = { chance = 0.05, multipliers = { physical = 2, spell = 1.5 } },
		blockFraction = 0.5,
		flatMiss = 0.05,
		roll = roll,
	}
end

local function fixed(values: { [string]: number }): (Module.Roll, { string })
	local calls: { string } = {}
	return function(stream: Module.Stream, key: string): number
		calls[#calls + 1] = stream .. "=" .. key
		return values[stream] or 0.99
	end,
		calls
end

local Hits = Module.rules(config())

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("keyed rolls", function()
		it("replays the same roll for the same key so servers, replays and tests agree", function()
			for index = 1, 200 do
				local value = Module.hash("probe:" .. index)
				expect(value >= 0 and value < 1):toBe(true)
				expect(Module.hash("probe:" .. index)):toBe(value)
			end
			expect(Hits.roll("miss", "a") ~= Hits.roll("crit", "a")):toBe(true)
			expect(Hits.roll("miss", "a")):toBe(Module.hash("miss:a"))
		end)
	end)

	describe("weapon skill", function()
		it("caps skill by level and lifts a favored weapon close to the cap", function()
			expect(Hits.skillCap(10)):toBe(50)
			expect(Hits.skillCap(nil)):toBe(5)
			expect(Hits.skillCap(0)):toBe(5)
			expect(Hits.skill(nil, 1, true)):toBe(1)
			expect(Hits.skill(nil, 5, true)):toBe(21)
			expect(Hits.skill(nil, 5, false)):toBe(1)
			expect(Hits.skill(99, 5, false)):toBe(25)
			expect(Hits.skill(7.9, 5, false)):toBe(7)
			expect(Hits.skill(math.nan, 5, false)):toBe(1)
		end)

		it("trains faster far below the cap, never past it, and never below the floor chance", function()
			expect(Hits.skillUpChance(1, 5) > Hits.skillUpChance(20, 25)):toBe(true)
			expect(Hits.skillUpChance(25, 25)):toBe(0)
			expect(Hits.skillUpChance(24, 25)):toBe(0.1)
			local low = Module.rules(config((fixed({ skill = 0.05 }))))
			expect(low.train(24, 25, "k")):toBe(25)
			expect(low.train(25, 25, "k")):toBeNil()
			local high = Module.rules(config((fixed({ skill = 0.5 }))))
			expect(high.train(24, 25, "k")):toBeNil()
			expect(high.train(1, 25, "k")):toBe(2)
		end)
	end)

	describe("miss chance", function()
		it("grows with the defender's level lead and the attacker's missing skill", function()
			expect(Hits.missChance(1, 1, 5, 5)):toBeCloseTo(0.05, 6)
			expect(Hits.missChance(1, 3, 5, 5)):toBeCloseTo(0.07, 6)
			expect(Hits.missChance(5, 1, 1, 25)):toBeCloseTo(0.05 + 24 * 0.004, 6)
			expect(Hits.missChance(10, 1, 50, 50)):toBeCloseTo(0.05, 6)
			expect(Hits.missChance(1, 400, 1, 5)):toBe(0.95)
		end)

		it("subtracts hit bonus after the ceiling and never goes below zero", function()
			expect(Hits.missChance(1, 400, 1, 5, 0.1)):toBeCloseTo(0.85, 6)
			expect(Hits.missChance(1, 1, 5, 5, 0.2)):toBe(0)
			expect(Hits.missChance(1, 1, 5, 5, math.huge)):toBeCloseTo(0.05, 6)
		end)
	end)

	describe("strike", function()
		it("rolls miss first and skips the crit roll on a miss", function()
			local roll, calls = fixed({ miss = 0.01, crit = 0 })
			local rules = Module.rules(config(roll))
			local result =
				rules.strike({ damage = 40, kind = "physical", miss = 0.05, keys = { miss = "m", crit = "c" } })
			expect(result):toEqual({ outcome = "miss", damage = 0 })
			expect(calls):toEqual({ "miss=m" })
		end)

		it("multiplies a crit by the kind's multiplier and rounds to whole damage", function()
			local rules = Module.rules(config((fixed({ miss = 0.9, crit = 0.01 }))))
			local keys: Module.StrikeKeys = { miss = "m", crit = "c" }
			expect(rules.strike({ damage = 41, kind = "physical", miss = 0.05, keys = keys })):toEqual({
				outcome = "crit",
				damage = 82,
			})
			expect(rules.strike({ damage = 41, kind = "spell", keys = keys })):toEqual({ outcome = "crit", damage = 62 })
			expect(rules.critMultiplier("spell")):toBe(1.5)
		end)

		it("adds crit bonus to the base chance and lets periodic ticks opt out of crits", function()
			local rules = Module.rules(config((fixed({ crit = 0.08 }))))
			local keys: Module.StrikeKeys = { crit = "c" }
			expect(rules.strike({ damage = 10, kind = "physical", keys = keys }).outcome):toBe("hit")
			expect(rules.strike({ damage = 10, kind = "physical", critBonus = 0.05, keys = keys }).outcome):toBe("crit")
			expect(rules.strike({ damage = 10, kind = "physical", critBonus = 0.05, crit = false, keys = keys })):toEqual({
				outcome = "hit",
				damage = 10,
			})
		end)

		it("cannot miss without a miss chance and key", function()
			local roll, calls = fixed({ miss = 0 })
			local rules = Module.rules(config(roll))
			expect(rules.strike({ damage = 5, kind = "physical", keys = {} })):toEqual({ outcome = "hit", damage = 5 })
			expect(#calls):toBe(0)
		end)
	end)

	describe("defend", function()
		it("uses one avoidance roll for dodge then parry and a second roll for block", function()
			local keys = { avoid = "a", block = "b" }
			local chances: Module.Defend = { damage = 30, dodge = 0.1, parry = 0.1, block = 0.2, keys = keys }
			local dodge = Module.rules(config((fixed({ avoid = 0.05 }))))
			expect(dodge.defend(chances)):toEqual({ damage = 0, outcome = "dodge" })
			local parry = Module.rules(config((fixed({ avoid = 0.15 }))))
			expect(parry.defend(chances)):toEqual({ damage = 0, outcome = "parry" })
			local block = Module.rules(config((fixed({ avoid = 0.5, block = 0.1 }))))
			expect(block.defend(chances)):toEqual({ damage = 15, outcome = "block" })
			local land = Module.rules(config((fixed({ avoid = 0.5, block = 0.5 }))))
			expect(land.defend(chances)):toEqual({ damage = 30 })
		end)

		it("treats missing or nonsense defensive chances as zero", function()
			local rules = Module.rules(config((fixed({ avoid = 0, block = 0 }))))
			expect(rules.defend({ damage = 9, dodge = -1, parry = math.nan, keys = { avoid = "a", block = "b" } })):toEqual({
				damage = 9,
			})
		end)

		it("misses at the flat rate for attackers without a weapon skill", function()
			expect(Module.rules(config((fixed({ flat = 0.01 })))).flatMiss("k")):toBe(true)
			expect(Module.rules(config((fixed({ flat = 0.5 })))).flatMiss("k")):toBe(false)
		end)
	end)

	describe("configuration", function()
		it("refuses malformed tuning at construction", function()
			local function accepts(change: (Module.Config) -> ()): boolean
				local settings = config()
				change(settings)
				return (pcall(Module.rules, settings))
			end
			expect(accepts(function() end)):toBe(true)
			expect(accepts(function(settings)
				settings.miss.max = 0.01
			end)):toBe(false)
			expect(accepts(function(settings)
				settings.skill.perLevel = 0
			end)):toBe(false)
			expect(accepts(function(settings)
				settings.crit.multipliers = {}
			end)):toBe(false)
			expect(accepts(function(settings)
				settings.crit.multipliers = { physical = 0.5 }
			end)):toBe(false)
			expect(accepts(function(settings)
				settings.blockFraction = 2
			end)):toBe(false)
			expect(accepts(function(settings)
				settings.flatMiss = math.nan
			end)):toBe(false)
			expect(pcall(Hits.critMultiplier, "holy")):toBe(false)
		end)
	end)
end
