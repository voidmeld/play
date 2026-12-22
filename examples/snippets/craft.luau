--!strict

local Craft = require("@play/src/core/craft")

local catalog = Craft.recipes.catalog({
	sources = { common = true, contested = true },
	rungs = {
		basic = { contested = { max = 0 } },
		advanced = { contested = { min = 1 } },
	},
})
local authored = {
	id = "recipe.copper_blade",
	rung = "basic",
	outputItemId = "item.copper_blade",
	inputs = { { materialId = "copper_ore", source = "common", quantity = 2 } },
}
local recipe = assert(catalog.projectRecipe(authored))
assert(recipe.inputs[1].quantity == 2 and table.isfrozen(recipe.inputs))
authored.rung = "advanced"
assert(catalog.projectRecipe(authored) == nil)

assert(recipe.rung == "basic" and recipe ~= authored and not table.isfrozen(authored))
table.insert(authored.inputs, { materialId = "iron_ore", source = "contested", quantity = 1 })
local advanced = assert(catalog.projectRecipe(authored))
assert(#advanced.inputs == 2 and #recipe.inputs == 1)
authored.rung = "basic"
assert(catalog.projectRecipe(authored) == nil)
authored.rung = "master"
assert(catalog.projectRecipe(authored) == nil)
local function row(source: string, quantity: number)
	return {
		id = "recipe.test",
		rung = "basic",
		outputItemId = "item.test",
		inputs = { { materialId = "copper_ore", source = source, quantity = quantity } },
	}
end
assert(catalog.projectRecipe(row("common", 1)) ~= nil)
assert(catalog.projectRecipe(row("rare", 1)) == nil)
assert(catalog.projectRecipe(row("common", 0)) == nil)
assert(catalog.projectRecipe({ id = "recipe.test", rung = "basic", outputItemId = "item.test", inputs = {} }) == nil)
assert(catalog.projectRecipe({ id = "recipe.test", rung = "basic", outputItemId = "item.test", extra = true }) == nil)
