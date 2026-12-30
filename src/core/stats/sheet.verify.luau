--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./sheet")
local Spec = require("../../../tools/fixtures/spec")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local SLOTS: { [string]: string } = { head = "head", chest = "chest", hand = "weapon", ring1 = "ring", ring2 = "ring" }

local function config(): Module.Config
	return {
		keys = { "armor", "might", "vigor", "finesse", "focus", "ward", "warding", "precision" },
		slotAccepts = function(slot: string, category: string): boolean
			return SLOTS[slot] == category
		end,
		tier = { levels = 10, soft = { might = 20, vigor = 30 }, hard = { ward = 5 }, overSoft = 0.5 },
		health = { base = 50, perLevel = 10, stat = "vigor" },
		armor = { stat = "armor", constant = 100 },
		values = {
			attack = { terms = { { stat = "might" }, { stat = "finesse", per = 2 } } },
			critical = { terms = { { stat = "precision", scale = 0.01 } }, cap = 0.5 },
			resist = { terms = { { stat = "ward" }, { stat = "warding" } }, mean = true, scale = 0.02, cap = 0.3 },
		},
		chances = {
			evade = { base = 0.05, terms = { { stat = "finesse", scale = 0.001 } }, cap = 0.25 },
			guard = { base = 0.1, terms = { { input = "skill", scale = 0.1 } }, cap = 0.4 },
		},
	}
end

local ITEMS: { [string]: unknown } = {
	cap = { slot = "head", stats = { armor = 4, vigor = 2 } },
	blade = { slot = "weapon", stats = { might = 6 } },
	band = { slot = "ring", stats = { might = 1, armor = 1 } },
	plain = { slot = "chest" },
	cursed = { slot = "chest", stats = { might = -5, armor = math.huge, vigor = "lots" } },
}

local function resolve(itemId: string): unknown
	return ITEMS[itemId]
end

local Sheet = Module.rules(config())

local function full(partial: { [string]: number }): Module.Values
	local out: Module.Values = {}
	for _, key in Sheet.keys do
		out[key] = partial[key] or 0
	end
	return out
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("gear contribution", function()
		it("adds each worn item's stats when its slot accepts the item's category", function()
			expect(Sheet.fromDefinitions({ head = "cap", hand = "blade" }, resolve)):toEqual(
				full({ armor = 4, vigor = 2, might = 6 })
			)
			expect(Sheet.fromDefinitions({ ring2 = "band" }, resolve)):toEqual(full({ armor = 1, might = 1 }))
		end)

		it("ignores items parked in the wrong slot, worn twice, unknown or without stats", function()
			expect(Sheet.fromDefinitions({ chest = "cap" }, resolve)):toEqual(full({}))
			expect(Sheet.fromDefinitions({ ring1 = "band", ring2 = "band" }, resolve)):toEqual(full({}))
			expect(Sheet.fromDefinitions({ head = "missing", chest = "plain" }, resolve)):toEqual(full({}))
			expect(Sheet.fromDefinitions(nil, resolve)):toEqual(full({}))
		end)

		it("drops negative, non-finite and non-numeric amounts so bad content cannot poison totals", function()
			expect(Sheet.fromDefinitions({ chest = "cursed" }, resolve)):toEqual(full({}))
		end)

		it("aggregates contributions from any source the game already keeps", function()
			local rows: { [string]: Module.Contribution } = { blade = { slot = "weapon", stats = { might = 6 } } }
			expect(Sheet.aggregate({ hand = "blade" }, function(itemId: string): Module.Contribution?
				return rows[itemId]
			end)):toEqual(full({ might = 6 }))
		end)
	end)

	describe("level tiers", function()
		it("halves what stacks past the soft cap of the level tier and clips hard-capped stats", function()
			local total = full({ might = 30, vigor = 10, ward = 9 })
			local early = Sheet.effective(total, 8)
			Spec.is(early.might, 25, early.vigor, 10, early.ward, 5)
			local later = Sheet.effective(total, 15)
			Spec.is(later.might, 30, later.ward, 9, Sheet.tierOf(1), 1)
			Spec.is(Sheet.tierOf(10), 1, Sheet.tierOf(11), 2)
		end)

		it("reads a missing or nonsense level as the first level", function()
			Spec.is(Sheet.level(nil), 1, Sheet.level(math.nan), 1, Sheet.level(-4), 1)
			expect(Sheet.level(7.9)):toBe(7)
		end)
	end)

	describe("health and armor", function()
		it("grows health with level and with the configured health stat", function()
			Spec.is(Sheet.maxHealth(1, 0), 50, Sheet.maxHealth(5, 0), 90, Sheet.maxHealth(5, 12.7), 102)
			expect(Sheet.maxHealth(math.nan, -3)):toBe(50)
		end)

		it("turns armor into a diminishing mitigation fraction and whole mitigated damage", function()
			Spec.is(Sheet.mitigation(100), 0.5, Sheet.mitigation(-1), 0, Sheet.mitigate(100, 100), 50)
			Spec.is(Sheet.mitigate(10, 0), 10, Sheet.mitigate(1, 900), 1, Sheet.mitigate(0, 10), 0)
		end)
	end)

	describe("derived values", function()
		it("evaluates configured formulas with floored divisions, scales, means and caps", function()
			local stats = full({ might = 4, finesse = 5, precision = 80, ward = 3, warding = 6 })
			Spec.is(Sheet.value("attack", stats), 6, Sheet.value("critical", stats), 0.5)
			expect(Sheet.value("resist", stats)):toBeCloseTo(0.09, 6)
			expect(pcall(function()
				return Sheet.value("unknown", stats)
			end)):toBe(false)
		end)

		it("lets the game gate each chance and feed it inputs such as weapon skill", function()
			local stats = full({ finesse = 50 })
			local ungated = Sheet.chances(stats, nil, resolve)
			expect(ungated.evade):toBeCloseTo(0.1, 6)
			expect(ungated.guard):toBeCloseTo(0.1, 6)
			local settings = config()
			settings.chanceInputs = function(subject: unknown): Module.ChanceInputs
				if subject == "shielded" then
					return { evade = {}, guard = { skill = 0.5 } }
				end
				return { evade = {} }
			end
			local gated = Module.rules(settings)
			expect(gated.chances(stats, "shielded", resolve).guard):toBeCloseTo(0.15, 6)
			expect(gated.chances(stats, "bare", resolve).guard):toBe(0)
			expect(gated.chances(full({ finesse = 9000 }), "bare", resolve).evade):toBe(0.25)
		end)
	end)

	describe("whole sheet", function()
		it("projects a subject's level, gear, effects, caps, health, mitigation and chances", function()
			local settings = config()
			settings.base = function(level: number): Module.Values
				return { vigor = level }
			end
			settings.effects = function(_level: number, subject: unknown): Module.Values
				local row = Value.raw(subject)
				return { might = if row ~= nil and row.blessed == true then 20 else 0 }
			end
			local rules = Module.rules(settings)
			local sheet = rules.forSubject(
				{ level = 3, blessed = true, equipment = { head = "cap", hand = "blade", [1] = "skip" } },
				resolve
			)
			expect(sheet.level):toBe(3)
			expect(sheet.base):toEqual(full({ vigor = 3 }))
			expect(sheet.gear):toEqual(full({ armor = 4, vigor = 2, might = 6 }))
			expect(sheet.effects):toEqual(full({ might = 20 }))
			expect(sheet.total):toEqual(full({ armor = 4, vigor = 5, might = 26 }))
			Spec.is(sheet.effective.might, 23, sheet.maxHealth, 75)
			expect(sheet.mitigation):toBeCloseTo(4 / 104, 6)
			expect(sheet.chances.evade):toBeCloseTo(0.05, 6)
		end)

		it("projects a first-level empty sheet before any profile is bound", function()
			local sheet = Sheet.forSubject(nil, resolve)
			expect(sheet.level):toBe(1)
			expect(sheet.total):toEqual(full({}))
			Spec.is(sheet.maxHealth, 50, sheet.mitigation, 0)
		end)

		it("refuses malformed configuration at construction", function()
			local function broken(change: (Module.Config) -> ()): boolean
				local settings = config()
				change(settings)
				return (pcall(Module.rules, settings))
			end
			expect(broken(function(s)
				s.keys = {}
			end)):toBe(false)
			expect(broken(function(s)
				s.keys = { "armor", "armor" }
			end)):toBe(false)
			expect(broken(function(s)
				s.tier = { levels = 0, overSoft = 0.5 }
			end)):toBe(false)
			expect(broken(function(s)
				s.tier = { levels = 10, soft = { unknown = 1 }, overSoft = 0.5 }
			end)):toBe(false)
			expect(broken(function(s)
				s.health = { base = 0, perLevel = 1 }
			end)):toBe(false)
			expect(broken(function(s)
				s.armor = { stat = "armor", constant = 0 }
			end)):toBe(false)
			expect(broken(function(s)
				s.values = { bad = { terms = { { stat = "missing" } } } }
			end)):toBe(false)
			expect(broken(function(s)
				s.chances = { bad = { terms = { { stat = "might", input = "skill" } } } }
			end)):toBe(false)
			expect(broken(function(s)
				s.values = { bad = { terms = { { stat = "might", per = 0 } } } }
			end)):toBe(false)
			expect(broken(function() end)):toBe(true)
		end)
	end)
end
