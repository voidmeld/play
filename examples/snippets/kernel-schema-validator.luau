--!strict

local Schema = require("@play/src/kernel/schema-validator")

local item = Schema.record({
	id = Schema.text({ max = 32 }),
	rarity = Schema.choice({ "common", "rare" }),
	price = Schema.optional(Schema.number({ min = 0, whole = true })),
})
local recipe = Schema.record({
	id = Schema.text(),
	makes = Schema.reference("items"),
	needs = Schema.list(
		Schema.record({ item = Schema.reference("items"), count = Schema.number({ min = 1, whole = true }) }),
		{ min = 1, uniqueBy = { "item" } }
	),
})
local catalogs: { [string]: Schema.Catalog } = { items = { row = item }, recipes = { row = recipe } }
local report = Schema.validateCatalogs(catalogs, {
	items = { { id = "ore", rarity = "common" }, { id = "bar", rarity = "common", price = 5 } },
	recipes = { { id = "smelt", makes = "bar", needs = { { item = "coal", count = 1 } } } },
})
assert(not report.ok)
assert(Schema.describe(report) == 'recipes[1].needs[1].item: reference: "coal" is not in items')

assert(Schema.validate(item, { id = "ore", rarity = "common" }).ok)
assert(Schema.validate(item, { id = "ore", rarity = "epic" }).problems[1].kind == "choice")
