--!strict

local Craft = require("../core/professions/crafting")
local Fish = require("../core/professions/fishing")
local Harvest = require("../core/professions/harvest")
local Read = require("../core/internal/read")
local Sessions = require("../core/professions/session")
local Skills = require("../core/professions/skills")
local Types = require("../core/professions/types")
local Value = require("../kernel/value")

type State = Skills.State
type Profession = Skills.Profession
type Recipe = Types.Recipe
type ActionSession = Sessions.Session
type Sample = Sessions.Sample
type FishingLine = Fish.Line
type Stock = { slot: number, remaining: number }
type FishingEntry = { line: FishingLine, notified: boolean, origin: ActionSession, trackReceipt: string }
type Gain = { read state: State, read skillUp: boolean, read skill: number, read color: string? }
export type Fields = {
	inventory: { [string]: number },
	gold: number,
	read faction: string,
	read bagItem: string?,
	professions: State,
}
export type CommitResult = {
	ok: boolean,
	outcome: "committed" | "replayed" | "rejected" | "not_durable",
	reason: string?,
}
export type ProfilePort<C, F> = {
	read: (C) -> F?,
	updateProfile: (C, (F) -> F) -> (),
	removeGold: (C, number) -> boolean,
	addGold: (C, number) -> (),
	requestSave: ((C) -> ())?,
	saveProfile: ((C) -> boolean)?,
}
export type SkinTarget = { key: string, mobId: string, x: number, z: number }
export type World<P> = {
	node: (string) -> { kindId: string, x: number, z: number }?,
	sample: (P) -> Sample?,
	stations: (P) -> { [string]: boolean },
	trainerGroup: (P) -> string?,
	nearWater: (P) -> boolean,
	corpse: (P) -> SkinTarget?,
}
export type WorkKind = "gather" | "skin" | "craft"
export type GatherPayload = { nodeId: string, nodeKind: Types.NodeKind }
export type SkinPayload = { corpseKey: string, skinRow: Types.SkinRow }
export type CraftPayload = { recipeId: string }
export type WorkPayload = GatherPayload | SkinPayload | CraftPayload
export type WorkMetadata = { session: ActionSession, trackReceipt: string }
export type GatherEntry = WorkMetadata & { kind: "gather", payload: GatherPayload }
export type SkinEntry = WorkMetadata & { kind: "skin", payload: SkinPayload }
export type CraftEntry = WorkMetadata & { kind: "craft", payload: CraftPayload }
export type WorkEntry = GatherEntry | SkinEntry | CraftEntry
export type RecipeView = {
	id: string,
	name: string,
	profession: string,
	requiredSkill: number,
	color: string?,
	canCraft: boolean,
	reason: string?,
	source: Types.Source,
	station: string?,
	outputItemId: string,
	outputQuantity: number,
	reagents: { Types.Reagent },
}
export type RecipeItemView = { itemId: string, name: string, canLearn: boolean, reason: string? }
export type ProfessionView = {
	id: string,
	name: string,
	kind: Skills.Kind,
	skill: number,
	cap: number,
	recipes: { RecipeView },
	recipeItems: { RecipeItemView },
}
export type ProfessionLesson = {
	id: string,
	name: string,
	known: boolean,
	canLearn: boolean,
	reason: string?,
	cost: number,
}
export type RecipeLesson = {
	id: string,
	name: string,
	profession: string,
	status: string,
	cost: number,
	requiredSkill: number,
	preview: string,
}
export type SupplyView = { itemId: string, price: number, stock: number?, canBuy: boolean, reason: string? }
export type TrainerBook = {
	group: string,
	professions: { ProfessionLesson },
	recipes: { RecipeLesson },
	supplies: { SupplyView },
}
export type Book<X> = {
	professions: { ProfessionView },
	primaryFree: number,
	trainer: TrainerBook?,
	stations: { [string]: boolean },
	chapterProgress: X?,
	repair: { price: number, requestId: string, pending: boolean, canRepair: boolean }?,
}

export type ResultExtras = {
	yields: { Harvest.Yield }?,
	produced: { itemId: string, quantity: number }?,
	quality: string?,
	skillUp: boolean?,
	skill: number?,
	profession: string?,
	color: string?,
	chapterProgressAwarded: number?,
	nodeId: string?,
	recipeId: string?,
	itemId: string?,
	price: number?,
}
export type ResultMessage = ResultExtras & { kind: "result", action: string, ok: boolean, reason: string? }
export type Message<X> =
	ResultMessage
	| { kind: "book", book: Book<X>, open: boolean? }
	| { kind: "cast", action: WorkKind | "fish", key: string, duration: number, endsAt: number }
	| { kind: "bite" }
export type Handle<P> = {
	read handle: (P, unknown, unknown, unknown) -> (),
	read interrupt: (P, string) -> (),
	read step: () -> (),
	read forget: (P) -> (),
	read harvestedSlots: () -> { [string]: number },
}

export type CorePort = {
	read SKILL_CAP: number,
	read catalogue: { Profession },
	read normalize: (unknown) -> State,
	read profession: (unknown) -> Profession?,
	read skillOf: (State, string) -> number,
	read colorFor: (number, Types.Thresholds) -> string?,
	read primarySlotsFree: (State) -> number,
	read canLearn: (State, unknown) -> (boolean, string?),
	read learn: (State, unknown) -> (State?, string?),
	read unlearn: (State, unknown) -> (State?, string?),
	read learnRecipe: (State, unknown, "trainer" | "item") -> (State?, string?),
	read learnFromItem: (State, unknown) -> (State?, string?, Recipe?),
	read trainerRoster: (State, string) -> { { recipe: Recipe, status: string, cost: number } },
}
export type Policy<F, X> = {
	read core: CorePort,
	read crafting: {
		read plan: (State, unknown, { [string]: number }, { [string]: boolean }) -> Craft.Plan,
		read craft: (
			State,
			unknown,
			{ [string]: number },
			{ [string]: boolean },
			number,
			number?,
			number?
		) -> Craft.Outcome,
	},
	read fishing: {
		read idle: () -> Fish.Line,
		read cast: (Fish.Line, State, number, number) -> (Fish.Line?, string?),
		read observe: (Fish.Line, number) -> Fish.Line,
		read hook: (Fish.Line, number) -> (boolean, string),
		read reel: (State, string, () -> number) -> Fish.Catch,
	},
	read gather: {
		read harvestNode: (State, Types.NodeKind, () -> number) -> Harvest.Outcome,
		read skinCorpse: (State, Types.SkinRow, () -> number) -> Harvest.Outcome,
		read canAttempt: (State, string, Types.NodeKind | Types.SkinRow) -> (boolean, string?),
	},
	read session: {
		read begin: (Sessions.Kind, string, number, Sample) -> (ActionSession?, string?),
		read check: (ActionSession, Sample) -> (string, string?),
	},
	read nodes: {
		read available: ({ [string]: number }, string, number, number) -> boolean,
		read slotAt: (number, number) -> number,
		read kind: (unknown) -> Types.NodeKind?,
		read skinFor: (unknown) -> Types.SkinRow?,
		read GATHER_RANGE_STUDS: number,
		read CORPSE_RANGE_STUDS: number,
		read CRAFT_SEC: number,
	},
	read recipes: {
		read all: { Recipe },
		read get: (unknown) -> Recipe?,
		read forProfession: (string) -> { Recipe },
		read forRecipeItem: (unknown) -> Recipe?,
	},
	read trainers: {
		read LEARN_COST: number,
		read group: (unknown) -> { professions: { string }, supplies: { { itemId: string, price: number } } }?,
		read groupOfProfession: (string) -> string?,
		read supplyPrice: (string, string) -> number?,
	},
	read inventory: {
		read capacity: (string?) -> number,
		read entries: ({ [string]: number }) -> number,
		read addToBag: ({ [string]: number }, string, number) -> { [string]: number },
		read removeFromBag: ({ [string]: number }, string, number) -> ({ [string]: number }, boolean),
	},
	read maxStack: number,
	read maxIdLength: number,
	read vendorWindow: number,
	read repairGroup: string,
	read fishingTool: string,
	read fishingId: string,
	read skinningId: string,
	read itemName: (string) -> string,
	read recipeAllowed: (F, Recipe) -> boolean,
	read recordProgress: (F, string, string, string?) -> number,
	read progress: (F) -> X?,
	read repairQuote: (F) -> number,
	read repair: (F, number) -> (F?, string?),
	read earnQuestInputs: (
		State,
		{ [string]: number },
		{ [string]: { [string]: number } }
	) -> (State, { [string]: number }, boolean),
}
export type Deps<P, C, F, X> = {
	read questCounts: ((P) -> { [string]: { [string]: number } }?)?,
	read profiles: ProfilePort<C, F>,
	read context: (P) -> C?,
	read zoneId: string,
	read clock: () -> number,
	read rng: () -> number,
	read world: World<P>,
	read send: (P, Message<X>) -> (),
	read eventId: () -> string,
	read commit: (C, string, (F) -> (F?, string?)) -> CommitResult,
}
local Service = {}
export type IntentPayload = { action: string, arg: string?, extra: string? }
function Service.decodeIntent(action: unknown, arg: unknown, extra: unknown): IntentPayload?
	if type(action) ~= "string" or type(arg) ~= "string" and arg ~= nil or type(extra) ~= "string" and extra ~= nil then
		return nil
	end
	return { action = action, arg = arg, extra = extra }
end

function Service.new<P, C, F, X>(deps: Deps<P, C, F & Fields, X>, policy: Policy<F & Fields, X>): Handle<P>
	type Profile = F & Fields
	type Context = C
	local Core, Crafting, Fishing, Gather = policy.core, policy.crafting, policy.fishing, policy.gather
	local Nodes, Recipes, Session, Trainers = policy.nodes, policy.recipes, policy.session, policy.trainers
	local InventoryRules = policy.inventory
	local MAX_ITEM_COUNT, MAX_ID_LENGTH, VENDOR_WINDOW_SEC = policy.maxStack, policy.maxIdLength, policy.vendorWindow
	local active: { [P]: WorkEntry } = {}
	local lines: { [P]: FishingEntry } = {}
	local harvested: { [string]: number } = {}
	local skinned: { [string]: boolean } = {}
	local vendorStock: { [string]: Stock } = {}
	local repairs: { [P]: { context: Context, id: string, price: number, pending: boolean } } = {}
	local pending: { [P]: Context } = {}
	local saving: { [P]: boolean } = {}

	local function replaceContents(inventory: { [string]: number }, after: { [string]: number })
		table.clear(inventory)
		for id, count in after do
			inventory[id] = count
		end
	end

	local function addToInventory(
		inventory: { [string]: number },
		itemId: string,
		quantity: number,
		bagItem: string?
	): boolean
		local held = inventory[itemId]
		if held == nil then
			if Read.count(inventory) >= InventoryRules.capacity(bagItem) then
				return false
			end
			held = 0
		end
		if held + quantity > MAX_ITEM_COUNT then
			return false
		end
		local after = InventoryRules.addToBag(inventory, itemId, quantity)
		if after[itemId] ~= held + quantity then
			return false
		end
		replaceContents(inventory, after)
		return true
	end

	local function trackReceipt(): string
		return "profession:" .. deps.eventId()
	end

	local function fail(player: P, action: string, reason: string?)
		deps.send(player, { kind = "result", action = action, ok = false, reason = reason })
	end

	local function abandonLine(player: P, reason: string?)
		lines[player] = nil
		fail(player, "fish", reason)
	end

	local function resolve(player: P): (Context?, Profile?)
		local context = deps.context(player)
		if context == nil then
			return nil, nil
		end
		local profile = deps.profiles.read(context)
		if profile == nil then
			return nil, nil
		end
		return context, profile
	end

	local function stateOf(profile: Profile): State
		return Core.normalize(profile.professions)
	end

	local function mutate(player: P, context: Context, change: (Profile) -> boolean): boolean
		local applied = false
		local ok = pcall(function()
			deps.profiles.updateProfile(context, function(current): Profile
				if deps.context(player) ~= context then
					return current
				end
				local updated = table.clone(current)
				updated.inventory = table.clone(current.inventory or {})
				if not change(updated) then
					return current
				end
				applied = true
				return updated
			end)
		end)
		if applied and type(deps.profiles.requestSave) == "function" then
			pcall(deps.profiles.requestSave, context)
		end
		return ok and applied
	end

	local function commit(
		player: P,
		context: Context,
		receipt: string,
		effect: (Profile) -> (Profile?, string?)
	): CommitResult
		if deps.profiles.saveProfile == nil then
			return { ok = false, outcome = "rejected", reason = "unavailable" }
		end
		saving[player] = true
		pending[player] = context
		local ok, outcome = pcall(deps.commit, context, receipt, function(source: Profile): (Profile?, string?)
			if deps.context(player) ~= context then
				return nil, "session_absent"
			end
			return effect(source)
		end)
		saving[player] = nil
		if not ok then
			return { ok = false, outcome = "not_durable", reason = "profile_write_failed" }
		end
		if outcome.outcome ~= "not_durable" then
			pending[player] = nil
		end
		return outcome
	end

	local function settled(player: P, action: string, stored: CommitResult): boolean
		if not stored.ok then
			fail(player, action, if stored.outcome == "not_durable" then "not_saved" else stored.reason)
		end
		return stored.ok
	end

	local function stations(player: P): { [string]: boolean }
		return deps.world.stations(player) or {}
	end

	local function earnQuestInputs(player: P): boolean
		if deps.questCounts == nil then
			return true
		end
		local counts = deps.questCounts(player)
		if counts == nil then
			return false
		end
		local context, profile = resolve(player)
		if context == nil or profile == nil then
			return false
		end
		local _, _, changed = policy.earnQuestInputs(stateOf(profile), profile.inventory, counts)
		if not changed then
			return true
		end
		return mutate(player, context, function(updated): boolean
			local state, inventory, earned = policy.earnQuestInputs(stateOf(updated), updated.inventory, counts)
			if not earned then
				return false
			end
			updated.professions, updated.inventory = state, inventory
			return true
		end)
	end

	local function nearestGroup(player: P): string?
		return deps.world.trainerGroup(player)
	end

	local function stockFor(itemId: string, at: number): Stock
		local slot = math.floor(at / VENDOR_WINDOW_SEC)
		local row = vendorStock[itemId]
		if row == nil or row.slot ~= slot then
			local recipe = Recipes.forRecipeItem(itemId)
			row = { slot = slot, remaining = if recipe ~= nil and recipe.vendor ~= nil then recipe.vendor.stock else 0 }
			vendorStock[itemId] = row
		end
		return row
	end

	local function recipeRow(
		state: State,
		recipe: Recipe,
		held: { [string]: number },
		near: { [string]: boolean }
	): RecipeView
		local skill = Core.skillOf(state, recipe.profession)
		local plan = Crafting.plan(state, recipe.id, held, near)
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
			table.insert(inputs, ("%dx %s"):format(reagent.quantity, policy.itemName(reagent.itemId)))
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

	local function professionViews(profile: Profile, state: State, near: { [string]: boolean }): { ProfessionView }
		local held = profile.inventory or {}
		local professions: { ProfessionView } = {}
		for _, row in Core.catalogue do
			local skill = state.skills[row.id]
			if skill == nil then
				continue
			end
			local recipes: { RecipeView } = {}
			local recipeItems: { RecipeItemView } = {}
			for _, recipe in Recipes.forProfession(row.id) do
				if not policy.recipeAllowed(profile, recipe) then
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

	local function trainerBook(profile: Profile, state: State, group: string): TrainerBook
		local groupRow = Trainers.group(group)
		local teachable: { ProfessionLesson } = {}
		local roster: { RecipeLesson } = {}
		local supplies: { SupplyView } = {}
		local function offer(itemId: string, price: number, stock: number?)
			local capacity = addToInventory(table.clone(profile.inventory or {}), itemId, 1, profile.bagItem)
			local reason = if stock ~= nil and stock <= 0
				then "sold_out"
				elseif (profile.gold or 0) < price then "cannot_afford"
				elseif not capacity then "inventory_full"
				else nil
			table.insert(
				supplies,
				{ itemId = itemId, price = price, stock = stock, canBuy = reason == nil, reason = reason }
			)
		end
		if groupRow ~= nil then
			for _, supply in groupRow.supplies do
				offer(supply.itemId, supply.price, nil)
			end
			for _, professionId in groupRow.professions do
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
					if not policy.recipeAllowed(profile, recipe) then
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
		end
		for _, recipe in Recipes.all do
			local vendor, itemId = recipe.vendor, recipe.recipeItemId
			if vendor ~= nil and itemId ~= nil and Trainers.groupOfProfession(recipe.profession) == group then
				offer(itemId, vendor.price, stockFor(itemId, deps.clock()).remaining)
			end
		end
		return { group = group, professions = teachable, recipes = roster, supplies = supplies }
	end

	local function book(player: P, profile: Profile): Book<X>
		local state = stateOf(profile)
		local near = stations(player)
		local professions = professionViews(profile, state, near)
		local group = nearestGroup(player)
		local trainer = if group ~= nil then trainerBook(profile, state, group) else nil
		local repair = nil
		local context = deps.context(player)
		if group == policy.repairGroup and context ~= nil then
			local price = policy.repairQuote(profile)
			local request = repairs[player]
			if request == nil or request.context ~= context or (request.price ~= price and not request.pending) then
				request = { context = context, id = trackReceipt(), price = price, pending = false }
				repairs[player] = request
			end
			repair = {
				price = request.price,
				requestId = request.id,
				pending = request.pending,
				canRepair = request.pending or (price > 0 and profile.gold >= price),
			}
		end
		return {
			professions = professions,
			primaryFree = Core.primarySlotsFree(state),
			trainer = trainer,
			stations = near,
			chapterProgress = policy.progress(profile),
			repair = repair,
		}
	end

	local function publish(player: P, open: boolean?)
		local _, profile = resolve(player)
		if profile ~= nil then
			deps.send(player, { kind = "book", book = book(player, profile), open = open })
		end
	end

	local function succeed(player: P, message: ResultMessage)
		deps.send(player, message)
		publish(player)
	end

	local function tooFar(sample: Sample?, x: number, z: number, range: number): boolean
		if sample == nil then
			return true
		end
		local dx, dz = sample.x - x, sample.z - z
		return math.sqrt(dx * dx + dz * dz) > range
	end

	local function begin(
		player: P,
		kind: WorkKind,
		key: string,
		duration: number,
		entryFor: (ActionSession, string) -> WorkEntry
	)
		local sample = deps.world.sample(player)
		if sample == nil then
			return fail(player, kind, "unavailable")
		end
		local session, reason = Session.begin(kind, key, duration, sample)
		if session == nil then
			return fail(player, kind, reason)
		end
		lines[player] = nil
		active[player] = entryFor(session, trackReceipt())
		deps.send(player, { kind = "cast", action = kind, key = key, duration = duration, endsAt = session.endsAt })
	end

	local function gain(
		player: P,
		context: Context,
		receipt: string,
		outcome: Gain,
		yields: { Harvest.Yield },
		message: ResultMessage,
		claim: (() -> ())?
	)
		local stored = mutate(player, context, function(updated): boolean
			for _, yield in yields do
				if not addToInventory(updated.inventory, yield.itemId, yield.quantity, updated.bagItem) then
					return false
				end
			end
			updated.professions = outcome.state
			message.chapterProgressAwarded = policy.recordProgress(updated, "gather", receipt, outcome.color)
			return true
		end)
		if not stored then
			return fail(player, message.action, "inventory_full")
		end
		if claim ~= nil then
			claim()
		end
		message.yields = yields
		message.skillUp, message.skill, message.color = outcome.skillUp, outcome.skill, outcome.color
		succeed(player, message)
	end

	local function finishGather(player: P, entry: GatherEntry)
		local context, profile = resolve(player)
		if context == nil or profile == nil then
			return
		end
		local nodeKind, nodeId = entry.payload.nodeKind, entry.payload.nodeId
		local at = deps.clock()
		if not Nodes.available(harvested, nodeId, at, nodeKind.respawnSec) then
			return fail(player, "gather", "already_harvested")
		end
		local outcome = Gather.harvestNode(stateOf(profile), nodeKind, deps.rng)
		if not outcome.ok then
			return fail(player, "gather", outcome.reason)
		end
		gain(player, context, entry.trackReceipt, outcome, outcome.yields, {
			kind = "result",
			action = "gather",
			ok = true,
			profession = nodeKind.profession,
			nodeId = nodeId,
		}, function()
			harvested[nodeId] = Nodes.slotAt(at, nodeKind.respawnSec)
		end)
	end

	local function finishSkin(player: P, entry: SkinEntry)
		local context, profile = resolve(player)
		if context == nil or profile == nil then
			return
		end
		local key = entry.payload.corpseKey
		if skinned[key] == true then
			return fail(player, "skin", "already_skinned")
		end
		local outcome = Gather.skinCorpse(stateOf(profile), entry.payload.skinRow, deps.rng)
		if not outcome.ok then
			return fail(player, "skin", outcome.reason)
		end
		gain(player, context, entry.trackReceipt, outcome, outcome.yields, {
			kind = "result",
			action = "skin",
			ok = true,
			profession = policy.skinningId,
		}, function()
			skinned[key] = true
		end)
	end

	local function finishCraft(player: P, entry: CraftEntry)
		local context, profile = resolve(player)
		if context == nil or profile == nil then
			return
		end
		local recipeId = entry.payload.recipeId
		local recipe = Recipes.get(recipeId)
		if recipe ~= nil and not policy.recipeAllowed(profile, recipe) then
			return fail(player, "craft", "wrong_realm")
		end
		local skillRoll, qualityRoll = deps.rng(), deps.rng()
		local message: ResultMessage? = nil
		local stored = commit(player, context, entry.trackReceipt, function(source: Profile): (Profile?, string?)
			local crafted = Crafting.craft(
				stateOf(source),
				recipeId,
				source.inventory,
				stations(player),
				skillRoll,
				qualityRoll,
				math.max(InventoryRules.capacity(source.bagItem), InventoryRules.entries(source.inventory))
			)
			if not crafted.ok then
				return nil, crafted.reason
			end
			local updated = table.clone(source)
			updated.inventory = crafted.inventory
			updated.professions = crafted.state
			message = {
				kind = "result",
				action = "craft",
				ok = true,
				produced = crafted.produced,
				quality = crafted.quality,
				skillUp = crafted.skillUp,
				skill = crafted.skill,
				color = crafted.color,
				chapterProgressAwarded = policy.recordProgress(updated, "craft", entry.trackReceipt, crafted.color),
				recipeId = recipeId,
			}
			return updated, nil
		end)
		if settled(player, "craft", stored) and message ~= nil then
			succeed(player, message)
		end
	end

	local function onId(
		action: string,
		run: (P, string, Context, Profile) -> (),
		confirmed: boolean?
	): (P, unknown, unknown) -> ()
		return function(player: P, rawId: unknown, extra: unknown)
			local id = Value.opaque(rawId, MAX_ID_LENGTH)
			if id == nil then
				return fail(player, action, "invalid_request")
			end
			if confirmed and extra ~= "confirm" then
				return fail(player, action, "confirm_required")
			end
			local context, profile = resolve(player)
			if context == nil or profile == nil then
				return fail(player, action, "session_absent")
			end
			run(player, id, context, profile)
		end
	end

	local function teach(
		player: P,
		context: Context,
		profile: Profile,
		profession: string,
		cost: number,
		learn: (State) -> (State?, string?),
		message: ResultMessage
	)
		local group = nearestGroup(player)
		if group == nil or Trainers.groupOfProfession(profession) ~= group then
			return fail(player, message.action, "seek_trainer")
		end
		local nextState, reason = learn(stateOf(profile))
		if nextState == nil then
			return fail(player, message.action, reason)
		end
		local stored = commit(player, context, trackReceipt(), function(source: Profile): (Profile?, string?)
			if nearestGroup(player) ~= group then
				return nil, "seek_trainer"
			end
			local fresh, freshReason = learn(stateOf(source))
			if fresh == nil then
				return nil, freshReason
			end
			if source.gold < cost then
				return nil, "cannot_afford"
			end
			local updated: Profile = table.clone(source)
			updated.gold = source.gold - cost
			updated.professions = fresh
			return updated, nil
		end)
		if settled(player, message.action, stored) then
			succeed(player, message)
		end
	end

	local handlers: { [string]: (P, unknown, unknown) -> () } = {}
	handlers.repair = function(player: P, rawId: unknown)
		local context, profile = resolve(player)
		local request = repairs[player]
		if context == nil or profile == nil or deps.profiles.saveProfile == nil then
			return fail(player, "repair", "unavailable")
		end
		if nearestGroup(player) ~= policy.repairGroup then
			return fail(player, "repair", "seek_trainer")
		end
		local sample = deps.world.sample(player)
		if sample == nil or not sample.alive or sample.inCombat then
			return fail(player, "repair", if sample ~= nil and sample.inCombat then "in_combat" else "dead")
		end
		if request == nil or request.context ~= context or request.id ~= rawId then
			return fail(player, "repair", "quote_changed")
		end
		local outcome = commit(player, context, "repair:" .. request.id, function(source: Profile): (Profile?, string?)
			if deps.context(player) ~= context or nearestGroup(player) ~= policy.repairGroup then
				return nil, "seek_trainer"
			end
			local repaired, reason = policy.repair(source, request.price)
			return if reason == nil then repaired else nil, reason
		end)
		request.pending = outcome.outcome == "not_durable"
		succeed(player, {
			kind = "result",
			action = "repair",
			ok = outcome.ok,
			reason = if request.pending then "not_saved" else outcome.reason,
		})
	end

	handlers.open = function(player: P)
		publish(player, true)
	end

	handlers.cancel = function(player: P)
		if active[player] ~= nil then
			active[player] = nil
			deps.send(player, { kind = "result", action = "cancel", ok = true, reason = "cancelled" })
		end
		if lines[player] ~= nil then
			abandonLine(player, "reeled_in")
		end
	end

	handlers.learn = onId("learn", function(player, professionId, context, profile)
		teach(player, context, profile, professionId, Trainers.LEARN_COST, function(state: State): (State?, string?)
			return Core.learn(state, professionId)
		end, { kind = "result", action = "learn", ok = true, profession = professionId })
	end)

	handlers.unlearn = onId("unlearn", function(player, professionId, context, profile)
		local nextState, reason = Core.unlearn(stateOf(profile), professionId)
		if nextState == nil then
			return fail(player, "unlearn", reason)
		end
		local stored = mutate(player, context, function(updated): boolean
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
		active[player] = nil
		lines[player] = nil
		succeed(player, { kind = "result", action = "unlearn", ok = true, profession = professionId })
	end, true)

	handlers.train = onId("train", function(player, recipeId, context, profile)
		local recipe = Recipes.get(recipeId)
		if recipe == nil then
			return fail(player, "train", "unknown_recipe")
		end
		if not policy.recipeAllowed(profile, recipe) then
			return fail(player, "train", "wrong_realm")
		end
		local function learn(state: State): (State?, string?)
			return Core.learnRecipe(state, recipeId, "trainer")
		end
		teach(
			player,
			context,
			profile,
			recipe.profession,
			recipe.trainerCost or 0,
			learn,
			{ kind = "result", action = "train", ok = true, recipeId = recipeId }
		)
	end)

	handlers.recipe_item = onId("recipe_item", function(player, itemId, context, profile)
		if (profile.inventory or {})[itemId] == nil then
			return fail(player, "recipe_item", "not_owned")
		end
		local nextState, reason, recipe = Core.learnFromItem(stateOf(profile), itemId)
		if nextState == nil or recipe == nil then
			return fail(player, "recipe_item", reason)
		end
		local stored = mutate(player, context, function(updated): boolean
			local fresh = Core.learnFromItem(stateOf(updated), itemId)
			if fresh == nil then
				return false
			end
			local after, removed = InventoryRules.removeFromBag(updated.inventory, itemId, 1)
			if not removed then
				return false
			end
			replaceContents(updated.inventory, after)
			updated.professions = fresh
			return true
		end)
		if not stored then
			return fail(player, "recipe_item", "not_saved")
		end
		succeed(player, { kind = "result", action = "recipe_item", ok = true, recipeId = recipe.id })
	end)

	handlers.buy = onId("buy", function(player, itemId, context, _profile)
		local group = nearestGroup(player)
		if group == nil then
			return fail(player, "buy", "seek_trainer")
		end
		local price = Trainers.supplyPrice(group, itemId)
		local stock: Stock? = nil
		if price == nil then
			local recipe = Recipes.forRecipeItem(itemId)
			if recipe ~= nil and recipe.vendor ~= nil and Trainers.groupOfProfession(recipe.profession) == group then
				price = recipe.vendor.price
				local row = stockFor(itemId, deps.clock())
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
		local receipt = trackReceipt()
		if stock then
			stock.remaining -= 1
		end
		local outcome = commit(player, context, receipt, function(source: Profile): (Profile?, string?)
			if nearestGroup(player) ~= group then
				return nil, "seek_trainer"
			end
			if source.gold < cost then
				return nil, "cannot_afford"
			end
			local inventory = table.clone(source.inventory)
			if not addToInventory(inventory, itemId, 1, source.bagItem) then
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
		if settled(player, "buy", outcome) then
			succeed(player, { kind = "result", action = "buy", ok = true, itemId = itemId, price = price })
		end
	end)

	handlers.gather = onId("gather", function(player, nodeId, _context, profile)
		local node = deps.world.node(nodeId)
		local nodeKind = if node ~= nil then Nodes.kind(node.kindId) else nil
		if node == nil or nodeKind == nil then
			return fail(player, "gather", "unknown_node")
		end
		if tooFar(deps.world.sample(player), node.x, node.z, Nodes.GATHER_RANGE_STUDS) then
			return fail(player, "gather", "too_far")
		end
		if not Nodes.available(harvested, nodeId, deps.clock(), nodeKind.respawnSec) then
			return fail(player, "gather", "already_harvested")
		end
		local ok, reason = Gather.canAttempt(stateOf(profile), nodeKind.profession, nodeKind)
		if not ok then
			return fail(player, "gather", reason)
		end
		begin(player, "gather", nodeId, nodeKind.gatherSec, function(session, receipt): GatherEntry
			local payload = { nodeId = nodeId, nodeKind = nodeKind }
			return { session = session, kind = "gather", payload = payload, trackReceipt = receipt }
		end)
	end)

	handlers.skin = function(player: P)
		local _, profile = resolve(player)
		if profile == nil then
			return fail(player, "skin", "session_absent")
		end
		local corpse = deps.world.corpse(player)
		if corpse == nil then
			return fail(player, "skin", "no_corpse")
		end
		local key = corpse.key
		local skinRow = Nodes.skinFor(corpse.mobId)
		if skinRow == nil then
			return fail(player, "skin", "not_skinnable")
		end
		if skinned[key] == true then
			return fail(player, "skin", "already_skinned")
		end
		if tooFar(deps.world.sample(player), corpse.x, corpse.z, Nodes.CORPSE_RANGE_STUDS) then
			return fail(player, "skin", "too_far")
		end
		local ok, reason = Gather.canAttempt(stateOf(profile), policy.skinningId, skinRow)
		if not ok then
			return fail(player, "skin", reason)
		end
		begin(player, "skin", key, skinRow.skinSec, function(session, receipt): SkinEntry
			local payload = { corpseKey = key, skinRow = skinRow }
			return { session = session, kind = "skin", payload = payload, trackReceipt = receipt }
		end)
	end

	handlers.craft = onId("craft", function(player, recipeId, _context, profile)
		local plan = Crafting.plan(stateOf(profile), recipeId, profile.inventory or {}, stations(player))
		if plan.recipe ~= nil and not policy.recipeAllowed(profile, plan.recipe) then
			return fail(player, "craft", "wrong_realm")
		end
		if not plan.ok then
			return fail(player, "craft", plan.reason)
		end
		begin(player, "craft", recipeId, Nodes.CRAFT_SEC, function(session, receipt): CraftEntry
			return { session = session, kind = "craft", payload = { recipeId = recipeId }, trackReceipt = receipt }
		end)
	end)

	handlers.cast = function(player: P)
		local _, profile = resolve(player)
		if profile == nil then
			return fail(player, "fish", "session_absent")
		end
		if (profile.inventory or {})[policy.fishingTool] == nil then
			return fail(player, "fish", "needs_rod")
		end
		if not deps.world.nearWater(player) then
			return fail(player, "fish", "no_water")
		end
		local sample = deps.world.sample(player)
		if sample == nil or not sample.alive or sample.inCombat then
			return fail(player, "fish", "cannot_fish_now")
		end
		local existing = lines[player]
		local line = if existing ~= nil then existing.line else Fishing.idle()
		local cast, reason = Fishing.cast(line, stateOf(profile), deps.clock(), deps.rng())
		if cast == nil then
			return fail(player, "fish", reason)
		end
		active[player] = nil
		local duration = cast.missAt - cast.castAt
		local fishSession, fishReason = Session.begin("fish", "line", duration, sample)
		if fishSession == nil then
			return fail(player, "fish", fishReason)
		end
		lines[player] = { line = cast, notified = false, origin = fishSession, trackReceipt = trackReceipt() }
		deps.send(player, { kind = "cast", action = "fish", key = "line", duration = duration, endsAt = cast.missAt })
	end

	handlers.hook = function(player: P)
		local entry = lines[player]
		if entry == nil then
			return
		end
		local sample = deps.world.sample(player)
		if sample == nil then
			return abandonLine(player, "session_absent")
		end
		local verdict, interruption = Session.check(entry.origin, sample)
		if verdict == "interrupt" then
			return abandonLine(player, interruption)
		end
		local ok, reason = Fishing.hook(entry.line, deps.clock())
		if not ok then
			return abandonLine(player, reason)
		end
		local context, profile = resolve(player)
		if context == nil or profile == nil then
			lines[player] = nil
			return
		end
		local outcome = Fishing.reel(stateOf(profile), deps.zoneId, deps.rng)
		if not outcome.ok or outcome.itemId == nil then
			return abandonLine(player, outcome.reason)
		end
		lines[player] = nil
		gain(player, context, entry.trackReceipt, outcome, { { itemId = outcome.itemId, quantity = 1 } }, {
			kind = "result",
			action = "fish",
			ok = true,
			profession = policy.fishingId,
		})
	end

	local service = {}

	function service.handle(player: P, action: unknown, arg: unknown, extra: unknown)
		if type(action) ~= "string" then
			return
		end
		local handler = handlers[action]
		if handler == nil then
			return
		end
		if saving[player] then
			return fail(player, action, "busy")
		end
		local unsettled = pending[player]
		if unsettled ~= nil then
			local save = deps.profiles.saveProfile
			if deps.context(player) == unsettled then
				saving[player] = true
				local ok, saved = pcall(function(): boolean
					return save ~= nil and save(unsettled)
				end)
				saving[player] = nil
				if not ok or not saved then
					return fail(player, action, "not_saved")
				end
			end
			pending[player] = nil
		end
		if not earnQuestInputs(player) then
			return fail(player, action, "unavailable")
		end
		if active[player] ~= nil and action ~= "cancel" and action ~= "open" then
			return fail(player, action, "busy")
		end
		handler(player, arg, extra)
	end

	function service.interrupt(player: P, reason: string)
		local entry = active[player]
		if entry ~= nil then
			active[player] = nil
			fail(player, entry.kind, reason)
		end
		if lines[player] ~= nil then
			abandonLine(player, reason)
		end
	end

	function service.step()
		local work = table.clone(active)
		local fishing = table.clone(lines)
		for player, entry in work do
			if active[player] ~= entry then
				continue
			end
			local sample = deps.world.sample(player)
			if active[player] ~= entry then
				continue
			end
			if sample == nil then
				active[player] = nil
				continue
			end
			local verdict, reason = Session.check(entry.session, sample)
			if verdict == "interrupt" then
				active[player] = nil
				fail(player, entry.kind, reason)
			elseif verdict == "complete" then
				active[player] = nil
				if entry.kind == "gather" then
					finishGather(player, entry)
				elseif entry.kind == "skin" then
					finishSkin(player, entry)
				else
					finishCraft(player, entry)
				end
			end
		end
		for player, entry in fishing do
			if lines[player] ~= entry then
				continue
			end
			local sample = deps.world.sample(player)
			if lines[player] ~= entry then
				continue
			end
			if sample == nil or not sample.alive or sample.inCombat then
				lines[player] = nil
				continue
			end
			local verdict, interruption = Session.check(entry.origin, sample)
			if verdict == "interrupt" then
				abandonLine(player, interruption)
				continue
			end
			local seen = Fishing.observe(entry.line, deps.clock())
			if seen.phase == "idle" then
				abandonLine(player, "got_away")
			elseif seen.phase == "bite" and not entry.notified then
				entry.notified = true
				deps.send(player, { kind = "bite" })
			end
		end
	end

	function service.forget(player: P)
		active[player] = nil
		lines[player] = nil
		repairs[player] = nil
		pending[player] = nil
		saving[player] = nil
	end

	function service.harvestedSlots(): { [string]: number }
		return harvested
	end

	return table.freeze(service)
end

return table.freeze(Service)
