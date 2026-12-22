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
				local value = Module.exactHash("probe:" .. index)
				expect(value >= 0 and value < 1):toBe(true)
				expect(Module.exactHash("probe:" .. index)):toBe(value)
				local earlier = Module.hash("probe:" .. index)
				expect(earlier >= 0 and earlier < 1):toBe(true)
				expect(Module.hash("probe:" .. index)):toBe(earlier)
			end
			expect(Hits.roll("miss", "a") ~= Hits.roll("crit", "a")):toBe(true)
		end)

		it("hashes a key to the same whole 32-bit value on every host", function()
			local golden: { [string]: number } = {
				[""] = 2872998923,
				["a"] = 444641715,
				["miss:a"] = 1311518357,
				["crit:a"] = 3070285809,
				["crit:swing-1"] = 1693591750,
				["probe:200"] = 3943825075,
				["skill:train-1"] = 1486224097,
				["flat:\255\0\128 wide key with spaces and a long tail 0123456789"] = 2632898574,
			}
			for key, whole in golden do
				expect(Module.exactHash(key) * 4294967296):toBe(whole)
			end
		end)

		it("draws the default roll from the sine hash of the stream, a colon and the key", function()
			expect(Hits.roll("miss", "a")):toBe(Module.hash("miss:a"))
			expect(Hits.roll("crit", "swing-1")):toBe(Module.hash("crit:swing-1"))
			expect(Hits.roll("miss", "a") == Module.exactHash("miss:a")):toBe(false)
			expect(Module.rules(config(nil)).roll("flat", "swing-1")):toBe(Module.hash("flat:swing-1"))
		end)

		it("keeps the default roll at the values the previous release produced", function()
			local golden: { { stream: Module.Stream, key: string, roll: number } } = {
				{ stream = "miss", key = "a", roll = 0.79171826852507365 },
				{ stream = "crit", key = "a", roll = 0.67380440711713163 },
				{ stream = "crit", key = "swing-1", roll = 0.19601776554918615 },
				{ stream = "crit", key = "swing-13", roll = 0.11261157321132487 },
				{ stream = "crit", key = "swing-18", roll = 0.024698208406334743 },
				{ stream = "skill", key = "train-1", roll = 0.060913480192539282 },
				{ stream = "avoid", key = "swing-3", roll = 0.29197540817403933 },
				{ stream = "block", key = "swing-3", roll = 0.74757016483636107 },
				{ stream = "flat", key = "swing-1", roll = 0.22115008435503114 },
				{ stream = "miss", key = "", roll = 0.76973664372781059 },
				{
					stream = "crit",
					key = "tick=120;attacker=actor-a;target=actor-b;ability=slash;hp=311",
					roll = 0.33152985251217615,
				},
				{
					stream = "flat",
					key = "\255\0\128 wide key with spaces and a long tail 0123456789",
					roll = 0.46854955021990463,
				},
			}
			for _, probe in golden do
				expect(Hits.roll(probe.stream, probe.key)):toBeCloseTo(probe.roll)
			end
		end)

		it("keeps the crits and misses of a hundred default swings where the previous release put them", function()
			local crits: { number } = {}
			local misses: { number } = {}
			for swing = 1, 100 do
				local key = "swing-" .. swing
				if Hits.strike({ damage = 10, kind = "physical", keys = { crit = key } }).outcome == "crit" then
					table.insert(crits, swing)
				end
				local struck = Hits.strike({ damage = 10, kind = "physical", miss = 0.05, keys = { miss = key } })
				if struck.outcome == "miss" then
					table.insert(misses, swing)
				end
			end
			expect(crits):toEqual({ 18, 73 })
			expect(misses):toEqual({ 9, 15, 48, 50, 70, 71, 73, 75, 98 })
		end)

		it("keeps the sine hash at its released values", function()
			expect(Module.hash("")):toBeCloseTo(0.16558013014491735)
			expect(Module.hash("a")):toBeCloseTo(0.1861560976904002)
			expect(Module.hash("miss:a")):toBeCloseTo(0.79171826852507365)
			expect(Module.hash("crit:swing-1")):toBeCloseTo(0.19601776554918615)
			expect(Module.hash("probe:200")):toBeCloseTo(0.050770836904121097)
		end)

		it("rolls from the exact hash when a game passes the exact roll", function()
			local exact = Module.rules(config(Module.exactRoll))
			expect(exact.roll == Module.exactRoll):toBe(true)
			expect(Module.exactRoll("miss", "a")):toBe(Module.exactHash("miss:a"))
			expect(exact.roll("miss", "a")):toBe(1311518357 / 4294967296)
			expect(exact.roll("crit", "a")):toBe(3070285809 / 4294967296)
			expect(exact.roll("crit", "swing-1")):toBe(1693591750 / 4294967296)
			expect(exact.roll("miss", "a") == Hits.roll("miss", "a")):toBe(false)
			expect(exact.strike({ damage = 10, kind = "physical", keys = { crit = "swing-13" } })):toEqual({
				outcome = "crit",
				damage = 20,
			})
			expect(exact.strike({ damage = 10, kind = "physical", keys = { crit = "swing-18" } })):toEqual({
				outcome = "hit",
				damage = 10,
			})
			expect(Hits.strike({ damage = 10, kind = "physical", keys = { crit = "swing-13" } }).outcome):toBe("hit")
			expect(Hits.strike({ damage = 10, kind = "physical", keys = { crit = "swing-18" } }).outcome):toBe("crit")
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
			expect(Hits.missChance(1, 1, 5, 5)):toBeCloseTo(0.05)
			expect(Hits.missChance(1, 3, 5, 5)):toBeCloseTo(0.07)
			expect(Hits.missChance(5, 1, 1, 25)):toBeCloseTo(0.05 + 24 * 0.004)
			expect(Hits.missChance(10, 1, 50, 50)):toBeCloseTo(0.05)
			expect(Hits.missChance(1, 400, 1, 5)):toBe(0.95)
		end)

		it("subtracts hit bonus after the ceiling and never goes below zero", function()
			expect(Hits.missChance(1, 400, 1, 5, 0.1)):toBeCloseTo(0.85)
			expect(Hits.missChance(1, 1, 5, 5, 0.2)):toBe(0)
			expect(Hits.missChance(1, 1, 5, 5, math.huge)):toBeCloseTo(0.05)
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

	it("returns a frozen hit rule set", function()
		expect(table.isfrozen(Hits)):toBe(true)
	end)
end
