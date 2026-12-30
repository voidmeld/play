--!strict

local Desk = require("./professions-desk")
local Skills = require("../../core/professions/skills")
local Trade = require("../../core/professions/types")
local Types = require("./professions-types")

type State = Skills.State
type Bag = { [string]: number }
type Flags = { [string]: boolean }
type Recipe = Trade.Recipe
type Stock = { slot: number, remaining: number }

return function<P, C, F, X>(
	clock: () -> number,
	rules: Types.Policy<F & Types.Fields, X>,
	desk: Desk.Desk<P, C, F & Types.Fields>,
	handlers: { [string]: Desk.Handler<P> },
	stop: (P) -> ()
)
	type Profile = F & Types.Fields
	local Core, Recipes, Trainers = rules.core, rules.recipes, rules.trainers
	local fail, stateOf = desk.fail, desk.stateOf
	local vendorStock: { [string]: Stock } = {}

	local function stockFor(itemId: string, at: number): Stock
		local slot = math.floor(at / rules.vendorWindow)
		local row = vendorStock[itemId]
		if row == nil or row.slot ~= slot then
			local recipe = Recipes.forRecipeItem(itemId)
			row = { slot = slot, remaining = if recipe ~= nil and recipe.vendor ~= nil then recipe.vendor.stock else 0 }
			vendorStock[itemId] = row
		end
		return row
	end

	local function recipeRow(state: State, recipe: Recipe, held: Bag, near: Flags): Types.RecipeView
		local skill = Core.skillOf(state, recipe.profession)
		local plan = rules.crafting.plan(state, recipe.id, held, near)
		return {
			id = recipe.id,
			name = recipe.name,
			profession = recipe.profession,
			requiredSkill = recipe.requiredSkill,
			color = Core.colorFor(skill, recipe.thresholds),
			canCraft = plan.ok,
			reason = plan.reason,
			source = recipe.source,
			station = recipe.station,
			outputItemId = recipe.output.itemId,
			outputQuantity = recipe.output.quantity,
			reagents = recipe.reagents,
		}
	end

	local function lessonPreview(recipe: Recipe): string
		local inputs: { string } = {}
		for _, reagent in recipe.reagents do
			table.insert(inputs, ("%dx %s"):format(reagent.quantity, rules.itemName(reagent.itemId)))
		end
		local station = recipe.station
		local profession = Core.profession(recipe.profession)
		return ("%s %d | %s | %s -> %dx %s"):format(
			if profession ~= nil then profession.name else recipe.profession,
			recipe.requiredSkill,
			if station ~= nil then string.upper(string.sub(station, 1, 1)) .. string.sub(station, 2) else "No station",
			table.concat(inputs, ", "),
			recipe.output.quantity,
			recipe.name
		)
	end

	local function professionViews(profile: Profile, state: State, near: Flags): { Types.ProfessionView }
		local held = profile.inventory or {}
		local professions: { Types.ProfessionView } = {}
		for _, row in Core.catalogue do
			local skill = state.skills[row.id]
			if skill == nil then
				continue
			end
			local recipes: { Types.RecipeView } = {}
			local recipeItems: { Types.RecipeItemView } = {}
			for _, recipe in Recipes.forProfession(row.id) do
				if not rules.recipeAllowed(profile, recipe) then
					continue
				end
				local itemId = recipe.recipeItemId
				if state.recipes[recipe.id] == true then
					table.insert(recipes, recipeRow(state, recipe, held, near))
				elseif itemId ~= nil and (held[itemId] or 0) > 0 then
					local learned, reason = Core.learnFromItem(state, itemId)
					table.insert(
						recipeItems,
						{ itemId = itemId, name = recipe.name, canLearn = learned ~= nil, reason = reason }
					)
				end
			end
			table.insert(professions, {
				id = row.id,
				name = row.name,
				kind = row.kind,
				skill = skill,
				cap = Core.SKILL_CAP,
				recipes = recipes,
				recipeItems = recipeItems,
			})
		end
		return professions
	end

	local function trainerBook(profile: Profile, state: State, group: string): Types.TrainerBook
		local groupRow = Trainers.group(group)
		local teachable: { Types.ProfessionLesson } = {}
		local roster: { Types.RecipeLesson } = {}
		local supplies: { Types.SupplyView } = {}
		local function offer(itemId: string, price: number, stock: number?)
			local capacity = desk.add(table.clone(profile.inventory or {}), itemId, 1, profile.bagItem)
			local reason: string? = if stock ~= nil and stock <= 0
				then "sold_out"
				elseif (profile.gold or 0) < price then "cannot_afford"
				elseif not capacity then "inventory_full"
				else nil
			table.insert(
				supplies,
				{ itemId = itemId, price = price, stock = stock, canBuy = reason == nil, reason = reason }
			)
		end
		for _, supply in if groupRow ~= nil then groupRow.supplies else {} do
			offer(supply.itemId, supply.price, nil)
		end
		for _, professionId in if groupRow ~= nil then groupRow.professions else {} do
			local profession = Core.profession(professionId)
			if profession == nil then
				continue
			end
			local canLearn, reason = Core.canLearn(state, professionId)
			if canLearn and profile.gold < Trainers.LEARN_COST then
				canLearn, reason = false, "cannot_afford"
			end
			local known = state.skills[professionId] ~= nil
			table.insert(teachable, {
				id = professionId,
				name = profession.name,
				known = known,
				canLearn = canLearn,
				reason = reason,
				cost = Trainers.LEARN_COST,
			})
			for _, entry in if known then Core.trainerRoster(state, professionId) else {} do
				local recipe = entry.recipe
				if not rules.recipeAllowed(profile, recipe) then
					continue
				end
				local broke = entry.status == "learnable" and profile.gold < entry.cost
				table.insert(roster, {
					id = recipe.id,
					name = recipe.name,
					profession = professionId,
					status = if broke then "cannot_afford" else entry.status,
					cost = entry.cost,
					requiredSkill = recipe.requiredSkill,
					preview = lessonPreview(recipe),
				})
			end
		end
		for _, recipe in Recipes.all do
			local vendor, itemId = recipe.vendor, recipe.recipeItemId
			if vendor ~= nil and itemId ~= nil and Trainers.groupOfProfession(recipe.profession) == group then
				offer(itemId, vendor.price, stockFor(itemId, clock()).remaining)
			end
		end
		return { group = group, professions = teachable, recipes = roster, supplies = supplies }
	end

	local function teach(
		player: P,
		context: C,
		profile: Profile,
		profession: string,
		cost: number,
		learn: (State) -> (State?, string?),
		message: Types.ResultMessage
	)
		local group = desk.group(player)
		if group == nil or Trainers.groupOfProfession(profession) ~= group then
			return fail(player, message.action, "seek_trainer")
		end
		local nextState, reason = learn(stateOf(profile))
		if nextState == nil then
			return fail(player, message.action, reason)
		end
		local stored = desk.commit(player, context, desk.receipt(), function(source: Profile): (Profile?, string?)
			if desk.group(player) ~= group then
				return nil, "seek_trainer"
			end
			local fresh, freshReason = learn(stateOf(source))
			if fresh == nil then
				return nil, freshReason
			elseif source.gold < cost then
				return nil, "cannot_afford"
			end
			local updated: Profile = table.clone(source)
			updated.gold = source.gold - cost
			updated.professions = fresh
			return updated, nil
		end)
		if desk.settled(player, message.action, stored) then
			desk.succeed(player, message)
		end
	end

	handlers.learn = desk.onId("learn", function(player, professionId, context, profile)
		teach(player, context, profile, professionId, Trainers.LEARN_COST, function(state: State): (State?, string?)
			return Core.learn(state, professionId)
		end, { kind = "result", action = "learn", ok = true, profession = professionId })
	end)

	handlers.unlearn = desk.onId("unlearn", function(player, professionId, context, profile)
		local nextState, reason = Core.unlearn(stateOf(profile), professionId)
		if nextState == nil then
			return fail(player, "unlearn", reason)
		end
		local stored = desk.mutate(player, context, function(updated): boolean
			local fresh = Core.unlearn(stateOf(updated), professionId)
			if fresh == nil then
				return false
			end
			updated.professions = fresh
			return true
		end)
		if not stored then
			return fail(player, "unlearn", "not_saved")
		end
		stop(player)
		desk.succeed(player, { kind = "result", action = "unlearn", ok = true, profession = professionId })
	end, true)

	handlers.train = desk.onId("train", function(player, recipeId, context, profile)
		local recipe = Recipes.get(recipeId)
		if recipe == nil then
			return fail(player, "train", "unknown_recipe")
		elseif not rules.recipeAllowed(profile, recipe) then
			return fail(player, "train", "wrong_realm")
		end
		local function learn(state: State): (State?, string?)
			return Core.learnRecipe(state, recipeId, "trainer")
		end
		local message: Types.ResultMessage = { kind = "result", action = "train", ok = true, recipeId = recipeId }
		teach(player, context, profile, recipe.profession, recipe.trainerCost or 0, learn, message)
	end)

	handlers.recipe_item = desk.onId("recipe_item", function(player, itemId, context, profile)
		if (profile.inventory or {})[itemId] == nil then
			return fail(player, "recipe_item", "not_owned")
		end
		local nextState, reason, recipe = Core.learnFromItem(stateOf(profile), itemId)
		if nextState == nil or recipe == nil then
			return fail(player, "recipe_item", reason)
		end
		local stored = desk.mutate(player, context, function(updated): boolean
			local fresh = Core.learnFromItem(stateOf(updated), itemId)
			if fresh == nil then
				return false
			end
			local after, removed = rules.inventory.removeFromBag(updated.inventory, itemId, 1)
			if not removed then
				return false
			end
			desk.replace(updated.inventory, after)
			updated.professions = fresh
			return true
		end)
		if not stored then
			return fail(player, "recipe_item", "not_saved")
		end
		desk.succeed(player, { kind = "result", action = "recipe_item", ok = true, recipeId = recipe.id })
	end)

	handlers.buy = desk.onId("buy", function(player, itemId, context, _profile)
		local group = desk.group(player)
		if group == nil then
			return fail(player, "buy", "seek_trainer")
		end
		local price = Trainers.supplyPrice(group, itemId)
		local stock: Stock? = nil
		if price == nil then
			local recipe = Recipes.forRecipeItem(itemId)
			if recipe ~= nil and recipe.vendor ~= nil and Trainers.groupOfProfession(recipe.profession) == group then
				price = recipe.vendor.price
				local row = stockFor(itemId, clock())
				if row.remaining <= 0 then
					return fail(player, "buy", "sold_out")
				end
				stock = row
			end
		end
		if price == nil then
			return fail(player, "buy", "not_sold_here")
		end
		local cost: number = price
		local receipt = desk.receipt()
		if stock then
			stock.remaining -= 1
		end
		local outcome = desk.commit(player, context, receipt, function(source: Profile): (Profile?, string?)
			if desk.group(player) ~= group then
				return nil, "seek_trainer"
			elseif source.gold < cost then
				return nil, "cannot_afford"
			end
			local inventory = table.clone(source.inventory)
			if not desk.add(inventory, itemId, 1, source.bagItem) then
				return nil, "inventory_full"
			end
			local updated: Profile = table.clone(source)
			updated.gold = source.gold - cost
			updated.inventory = inventory
			return updated, nil
		end)
		if stock and (outcome.outcome == "rejected" or outcome.outcome == "replayed") then
			stock.remaining += 1
		end
		if desk.settled(player, "buy", outcome) then
			desk.succeed(player, { kind = "result", action = "buy", ok = true, itemId = itemId, price = price })
		end
	end)

	return { professions = professionViews, trainer = trainerBook }
end
