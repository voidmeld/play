--!strict

local Desk = require("./internal/professions-desk")
local Lessons = require("./internal/professions-lessons")
local Types = require("./internal/professions-types")
local Work = require("./internal/professions-work")

export type Fields = Types.Fields
export type CommitResult = Types.CommitResult
export type ProfilePort<C, F> = Types.ProfilePort<C, F>
export type SkinTarget = Types.SkinTarget
export type World<P> = Types.World<P>
export type WorkKind = Types.WorkKind
export type GatherPayload = Types.GatherPayload
export type SkinPayload = Types.SkinPayload
export type CraftPayload = Types.CraftPayload
export type WorkPayload = Types.WorkPayload
export type WorkMetadata = Types.WorkMetadata
export type GatherEntry = Types.GatherEntry
export type SkinEntry = Types.SkinEntry
export type CraftEntry = Types.CraftEntry
export type WorkEntry = Types.WorkEntry
export type RecipeView = Types.RecipeView
export type RecipeItemView = Types.RecipeItemView
export type ProfessionView = Types.ProfessionView
export type ProfessionLesson = Types.ProfessionLesson
export type RecipeLesson = Types.RecipeLesson
export type SupplyView = Types.SupplyView
export type TrainerBook = Types.TrainerBook
export type Book<X> = Types.Book<X>
export type ResultExtras = Types.ResultExtras
export type ResultMessage = Types.ResultMessage
export type Message<X> = Types.Message<X>
export type Handle<P> = Types.Handle<P>
export type CorePort = Types.CorePort
export type Policy<F, X> = Types.Policy<F, X>
export type Deps<P, C, F, X> = Types.Deps<P, C, F, X>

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
	local repairs: { [P]: { context: C, id: string, price: number, pending: boolean } } = {}
	local handlers: { [string]: (P, unknown, unknown) -> () } = {}
	local publish: (P, boolean?) -> ()
	local desk = Desk<<P, C, F, X>>(deps, policy, function(player: P)
		publish(player)
	end)
	local work = Work<<P, C, F, X>>(deps, policy, desk, handlers)
	local lessons = Lessons<<P, C, F, X>>(deps.clock, policy, desk, handlers, work.stop)
	local fail, resolve, stateOf = desk.fail, desk.resolve, desk.stateOf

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
		return desk.mutate(player, context, function(updated): boolean
			local state, inventory, earned = policy.earnQuestInputs(stateOf(updated), updated.inventory, counts)
			if not earned then
				return false
			end
			updated.professions, updated.inventory = state, inventory
			return true
		end)
	end

	local function book(player: P, profile: Profile): Book<X>
		local state = stateOf(profile)
		local near = desk.stations(player)
		local professions = lessons.professions(profile, state, near)
		local group = desk.group(player)
		local trainer = if group ~= nil then lessons.trainer(profile, state, group) else nil
		local repair = nil
		local context = deps.context(player)
		if group == policy.repairGroup and context ~= nil then
			local price = policy.repairQuote(profile)
			local request = repairs[player]
			if request == nil or request.context ~= context or (request.price ~= price and not request.pending) then
				request = { context = context, id = desk.receipt(), price = price, pending = false }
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
			primaryFree = policy.core.primarySlotsFree(state),
			trainer = trainer,
			stations = near,
			chapterProgress = policy.progress(profile),
			repair = repair,
		}
	end

	publish = function(player: P, open: boolean?)
		local _, profile = resolve(player)
		if profile ~= nil then
			deps.send(player, { kind = "book", book = book(player, profile), open = open })
		end
	end

	handlers.repair = function(player: P, rawId: unknown)
		local context, profile = resolve(player)
		local request = repairs[player]
		if context == nil or profile == nil or deps.profiles.saveProfile == nil then
			return fail(player, "repair", "unavailable")
		elseif desk.group(player) ~= policy.repairGroup then
			return fail(player, "repair", "seek_trainer")
		end
		local sample = deps.world.sample(player)
		if sample == nil or not sample.alive or sample.inCombat then
			return fail(player, "repair", if sample ~= nil and sample.inCombat then "in_combat" else "dead")
		elseif request == nil or request.context ~= context or request.id ~= rawId then
			return fail(player, "repair", "quote_changed")
		end
		local outcome = desk.commit(
			player,
			context,
			"repair:" .. request.id,
			function(source: Profile): (Profile?, string?)
				if deps.context(player) ~= context or desk.group(player) ~= policy.repairGroup then
					return nil, "seek_trainer"
				end
				local repaired, reason = policy.repair(source, request.price)
				return if reason == nil then repaired else nil, reason
			end
		)
		request.pending = outcome.outcome == "not_durable"
		desk.succeed(player, {
			kind = "result",
			action = "repair",
			ok = outcome.ok,
			reason = if request.pending then "not_saved" else outcome.reason,
		})
	end

	handlers.open = function(player: P)
		publish(player, true)
	end

	local service = {}

	function service.handle(player: P, action: unknown, arg: unknown, extra: unknown)
		local handler = if type(action) == "string" then handlers[action] else nil
		if type(action) ~= "string" or handler == nil then
			return
		end
		local refusal = desk.ready(player)
		if refusal ~= nil then
			return fail(player, action, refusal)
		elseif not earnQuestInputs(player) then
			return fail(player, action, "unavailable")
		elseif work.busy(player) and action ~= "cancel" and action ~= "open" then
			return fail(player, action, "busy")
		end
		handler(player, arg, extra)
	end

	service.interrupt = work.interrupt
	service.step = work.step

	function service.forget(player: P)
		work.stop(player)
		repairs[player] = nil
		desk.forget(player)
	end

	function service.harvestedSlots(): { [string]: number }
		return work.harvested
	end

	return table.freeze(service)
end

return table.freeze(Service)
