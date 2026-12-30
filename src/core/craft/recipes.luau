--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type MaterialStack = { materialId: string, source: string, quantity: number }
export type Recipe = { id: string, rung: string, outputItemId: string, inputs: { MaterialStack } }
export type SourceRule = { min: number?, max: number? }
export type Config = { sources: { [string]: boolean }, rungs: { [string]: { [string]: SourceRule } } }
export type Catalog = { read projectRecipe: (unknown) -> Recipe? }

local STACK_FIELDS = Fields.set("materialId", "source", "quantity")
local RECIPE_FIELDS = Fields.set("id", "rung", "outputItemId", "inputs")

local need, check = Read.need, Read.check

local Recipes = {}

function Recipes.catalog(config: Config): Catalog
	local function decodeStack(value: unknown): MaterialStack
		local raw = need(Value.record(value, STACK_FIELDS, false, false))
		local source = need(Shape.string(raw.source))
		check(if config.sources[source] then true else false)
		return {
			materialId = need(Value.opaque(raw.materialId, math.huge)),
			source = source,
			quantity = need(Value.whole(raw.quantity, 1, math.huge)),
		}
	end

	return table.freeze({
		projectRecipe = function(value: unknown): Recipe?
			return Value.freezeDeep(Read.from(Value.record(value, RECIPE_FIELDS, false, false), function(raw): Recipe
				local rung = need(Shape.string(raw.rung))
				local rules = need(config.rungs[rung])
				local inputs =
					need(Read.uniqueArrayOf(raw.inputs, math.huge, decodeStack, function(stack: MaterialStack): unknown
						return stack.materialId .. "\0" .. stack.source
					end, false))
				check(#inputs > 0)
				local counts: { [string]: number } = {}
				for _, stack in inputs do
					counts[stack.source] = (counts[stack.source] or 0) + 1
				end
				for source, rule in rules do
					local count = counts[source] or 0
					check(count >= (rule.min or 0) and (rule.max == nil or count <= rule.max))
				end
				return {
					id = need(Value.opaque(raw.id, math.huge)),
					rung = rung,
					outputItemId = need(Value.opaque(raw.outputItemId, math.huge)),
					inputs = inputs,
				}
			end))
		end,
	})
end

return table.freeze(Recipes)
