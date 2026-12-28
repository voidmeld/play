--!strict

local Bdd = require("@verify/src/bdd")
local Schema = require("./schema-validator")
local Value = require("./value")
local Verify = require("@verify/src/core")

local ROW = Schema.record({
	id = Schema.text({ max = 16, pattern = "^[%w_]+$" }),
	tier = Schema.choice({ "common", "rare" }),
	level = Schema.number({ min = 1, max = 60, whole = true }),
	weight = Schema.optional(Schema.number({ above = 0 })),
	bound = Schema.optional(Schema.flag()),
	parts = Schema.list(
		Schema.record({ item = Schema.reference("items"), count = Schema.number({ min = 1, whole = true }) }),
		{ min = 1, max = 3, uniqueBy = { "item" } }
	),
	skills = Schema.optional(Schema.map(Schema.number({ min = 0 }), { max = 2 })),
}, {
	rule = function(row: Value.Raw, report: (string, string) -> ())
		if row.tier == "rare" and row.weight == nil then
			report("weight", "a rare row needs a weight")
		end
	end,
})
local KNOWN: Schema.Known = { items = { ore = true, cloth = true } }

local function row(change: ((Value.Raw) -> ())?): Value.Raw
	local value: Value.Raw = { id = "blade_1", tier = "common", level = 3, parts = { { item = "ore", count = 2 } } }
	if change ~= nil then
		change(value)
	end
	return value
end

local function found(schema: Schema.Schema, value: unknown, known: Schema.Known?): { string }
	local out: { string } = {}
	for _, problem in Schema.validate(schema, value, known).problems do
		table.insert(out, problem.path .. "=" .. problem.kind)
	end
	return out
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("schema validator", function()
		it("accepts a complete row and leaves it unchanged and unfrozen", function()
			local value = row(function(raw)
				raw.weight, raw.bound, raw.skills = 0.5, false, { mining = 3 }
			end)
			local report = Schema.validate(ROW, value, KNOWN)
			expect(report.ok):toBe(true)
			expect(#report.problems):toBe(0)
			expect(table.isfrozen(value)):toBe(false)
			expect(table.isfrozen(report.problems)):toBe(true)
		end)

		it("reports every problem with its path in one stable order", function()
			local value = {
				id = "",
				tier = "epic",
				level = 1.5,
				weight = 0,
				bound = "yes",
				parts = { { item = "ore", count = 0 }, { item = "gem" }, { item = "ore", count = 1 } },
				skills = { a = 1, b = -1, c = 1 },
				zeta = 1,
				alpha = 1,
			}
			expect(found(ROW, value, KNOWN)):toEqual({
				"bound=type",
				"id=empty",
				"level=type",
				"parts[1].count=bounds",
				"parts[2].count=missing",
				"parts[2].item=reference",
				"parts[3]=duplicate",
				"skills=bounds",
				"skills.b=bounds",
				"tier=choice",
				"weight=bounds",
				"alpha=unknown",
				"zeta=unknown",
			})
		end)

		it("refuses values that only look right", function()
			expect(found(ROW, nil)):toEqual({ "=missing" })
			expect(found(ROW, 3)):toEqual({ "=type" })
			expect(found(ROW, setmetatable({}, {}))):toEqual({ "=type" })
			expect(found(Schema.list(Schema.flag()), { [1] = true, [3] = true })):toEqual({ "=type" })
			expect(found(Schema.map(Schema.flag()), { true })):toEqual({ "=type" })
			for _, bad in { math.huge, -math.huge, math.nan } do
				expect(found(Schema.number(), bad)):toEqual({ "=bounds" })
			end
			expect(found(Schema.text({ max = 2 }), "abc")):toEqual({ "=bounds" })
			expect(found(Schema.text({ pattern = "^%d+$" }), "a1")):toEqual({ "=pattern" })
			expect(found(Schema.text({ allowEmpty = true }), "")):toEqual({})
			expect(found(Schema.reference("items"), "ore")):toEqual({ "=reference" })
		end)

		it("runs a rule only on a structurally valid row", function()
			local function rare(raw: Value.Raw)
				raw.tier = "rare"
			end
			expect(found(ROW, row(rare), KNOWN)):toEqual({ "weight=rule" })
			expect(found(
				ROW,
				row(function(raw)
					rare(raw)
					raw.level = 0
				end),
				KNOWN
			)):toEqual({ "level=bounds" })
		end)

		it("compares unique entries by value and by several fields", function()
			expect(found(Schema.list(Schema.text(), { unique = true }), { "a", "b", "a" })):toEqual({ "[3]=duplicate" })
			local spawn = Schema.record({ kind = Schema.text(), area = Schema.text() })
			local spawns = Schema.list(spawn, { uniqueBy = { "kind", "area" } })
			expect(found(spawns, { { kind = "a|b", area = "c" }, { kind = "a", area = "b|c" } })):toEqual({})
			expect(found(spawns, { { kind = "a", area = "c" }, { kind = "a", area = "c" } })):toEqual({
				"[2]=duplicate",
			})
		end)

		it("allows undeclared fields only on an open record", function()
			local fields = { id = Schema.text() }
			expect(found(Schema.record(fields), { id = "a", note = 1 })):toEqual({ "note=unknown" })
			expect(found(Schema.record(fields, { open = true }), { id = "a", note = 1 })):toEqual({})
		end)

		it("resolves references across catalogs and external ids", function()
			local catalogs: { [string]: Schema.Catalog } = {
				items = { row = Schema.record({ id = Schema.text(), zone = Schema.reference("zones") }) },
				recipes = {
					key = "name",
					row = Schema.record({ name = Schema.text(), makes = Schema.reference("items") }),
				},
			}
			local external: Schema.Known = { zones = { north = true } }
			expect(Schema.validateCatalogs(catalogs, {
				items = { { id = "ore", zone = "north" } },
				recipes = { { name = "smelt", makes = "ore" } },
			}, external).ok):toBe(true)
			local report = Schema.validateCatalogs(catalogs, {
				items = { { id = "ore", zone = "south" }, { id = "ore", zone = "north" } },
				recipes = { { name = "smelt", makes = "gem" } },
				extras = {},
			}, external)
			expect(Schema.describe(report)):toBe(table.concat({
				"extras: unknown: no catalog declares this content",
				'items[1].zone: reference: "south" is not in zones',
				"items[2]: duplicate: repeats entry 1",
				'recipes[1].makes: reference: "gem" is not in items',
			}, "\n"))
			expect(Schema.validateCatalogs(catalogs, { items = {} }, external).problems[1].path):toBe("recipes")
		end)

		it("rejects schemas that cannot be meant", function()
			expect(function()
				Schema.choice({})
			end):toThrow("a schema choice needs a value")
			expect(function()
				Schema.number({ min = math.nan })
			end):toThrow("invalid schema number bound")
			expect(function()
				Schema.list(Schema.flag(), { uniqueBy = {} })
			end):toThrow("a schema uniqueBy needs a field")
		end)
	end)
end
