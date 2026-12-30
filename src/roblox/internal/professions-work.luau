--!strict

local Desk = require("./professions-desk")
local Fish = require("../../core/professions/fishing")
local Harvest = require("../../core/professions/harvest")
local Sessions = require("../../core/professions/session")
local Skills = require("../../core/professions/skills")
local Trade = require("../../core/professions/types")
local Types = require("./professions-types")

type State = Skills.State
type Kind = Types.WorkKind
type Work<C, F> = { kind: Kind, session: Sessions.Session, finish: (C, F) -> () }
type Line = { line: Fish.Line, notified: boolean, origin: Sessions.Session, receipt: string }
type Gain = { read state: State, read skillUp: boolean, read skill: number, read color: string? }
type Source = {
	kind: "gather" | "skin",
	key: string,
	seconds: number,
	profession: string,
	row: Trade.NodeKind | Trade.SkinRow,
	nodeId: string?,
	spent: () -> string?,
	harvest: (State) -> Harvest.Outcome,
	claim: () -> (),
}

local function tooFar(sample: Sessions.Sample?, x: number, z: number, range: number): boolean
	if sample == nil then
		return true
	end
	local dx, dz = sample.x - x, sample.z - z
	return math.sqrt(dx * dx + dz * dz) > range
end

return function<P, C, F, X>(
	deps: Types.Deps<P, C, F & Types.Fields, X>,
	rules: Types.Policy<F & Types.Fields, X>,
	desk: Desk.Desk<P, C, F & Types.Fields>,
	handlers: { [string]: Desk.Handler<P> }
)
	type Profile = F & Types.Fields
	local Nodes, Session, Fishing = rules.nodes, rules.session, rules.fishing
	local fail, stateOf = desk.fail, desk.stateOf
	local active: { [P]: Work<C, Profile> } = {}
	local lines: { [P]: Line } = {}
	local harvested: { [string]: number } = {}
	local skinned: { [string]: boolean } = {}

	local function abandonLine(player: P, reason: string?)
		lines[player] = nil
		fail(player, "fish", reason)
	end

	local function begin(player: P, kind: Kind, key: string, duration: number, finish: (string, C, Profile) -> ())
		local sample = deps.world.sample(player)
		if sample == nil then
			return fail(player, kind, "unavailable")
		end
		local session, reason = Session.begin(kind, key, duration, sample)
		if session == nil then
			return fail(player, kind, reason)
		end
		lines[player] = nil
		local receipt = desk.receipt()
		active[player] = {
			session = session,
			kind = kind,
			finish = function(context: C, profile: Profile)
				finish(receipt, context, profile)
			end,
		}
		deps.send(player, { kind = "cast", action = kind, key = key, duration = duration, endsAt = session.endsAt })
	end

	local function gain(
		player: P,
		context: C,
		receipt: string,
		outcome: Gain,
		yields: { Harvest.Yield },
		message: Types.ResultMessage
	): boolean
		local stored = desk.mutate(player, context, function(updated): boolean
			for _, yield in yields do
				if not desk.add(updated.inventory, yield.itemId, yield.quantity, updated.bagItem) then
					return false
				end
			end
			updated.professions = outcome.state
			message.chapterProgressAwarded = rules.recordProgress(updated, "gather", receipt, outcome.color)
			return true
		end)
		if not stored then
			fail(player, message.action, "inventory_full")
			return false
		end
		message.yields = yields
		message.skillUp, message.skill, message.color = outcome.skillUp, outcome.skill, outcome.color
		return true
	end

	local function extract(player: P, profile: Profile, source: Source)
		local kind = source.kind
		local ok, reason = rules.gather.canAttempt(stateOf(profile), source.profession, source.row)
		if not ok then
			return fail(player, kind, reason)
		end
		begin(player, kind, source.key, source.seconds, function(receipt, context, current)
			local spent = source.spent()
			if spent ~= nil then
				return fail(player, kind, spent)
			end
			local outcome = source.harvest(stateOf(current))
			if not outcome.ok then
				return fail(player, kind, outcome.reason)
			end
			local message: Types.ResultMessage =
				{ kind = "result", action = kind, ok = true, profession = source.profession, nodeId = source.nodeId }
			if gain(player, context, receipt, outcome, outcome.yields, message) then
				source.claim()
				desk.succeed(player, message)
			end
		end)
	end

	handlers.gather = desk.onId("gather", function(player, nodeId, _context, profile)
		local node = deps.world.node(nodeId)
		local nodeKind = if node ~= nil then Nodes.kind(node.kindId) else nil
		if node == nil or nodeKind == nil then
			return fail(player, "gather", "unknown_node")
		elseif tooFar(deps.world.sample(player), node.x, node.z, Nodes.GATHER_RANGE_STUDS) then
			return fail(player, "gather", "too_far")
		end
		local at = 0
		local function spent(): string?
			at = deps.clock()
			local free = Nodes.available(harvested, nodeId, at, nodeKind.respawnSec)
			return if free then nil else "already_harvested"
		end
		local reason = spent()
		if reason ~= nil then
			return fail(player, "gather", reason)
		end
		extract(player, profile, {
			kind = "gather",
			key = nodeId,
			seconds = nodeKind.gatherSec,
			profession = nodeKind.profession,
			row = nodeKind,
			nodeId = nodeId,
			spent = spent,
			harvest = function(state: State): Harvest.Outcome
				return rules.gather.harvestNode(state, nodeKind, deps.rng)
			end,
			claim = function()
				harvested[nodeId] = Nodes.slotAt(at, nodeKind.respawnSec)
			end,
		})
	end)

	handlers.skin = function(player: P)
		local _, profile = desk.resolve(player)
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
		elseif skinned[key] == true then
			return fail(player, "skin", "already_skinned")
		elseif tooFar(deps.world.sample(player), corpse.x, corpse.z, Nodes.CORPSE_RANGE_STUDS) then
			return fail(player, "skin", "too_far")
		end
		extract(player, profile, {
			kind = "skin",
			key = key,
			seconds = skinRow.skinSec,
			profession = rules.skinningId,
			row = skinRow,
			spent = function(): string?
				return if skinned[key] == true then "already_skinned" else nil
			end,
			harvest = function(state: State): Harvest.Outcome
				return rules.gather.skinCorpse(state, skinRow, deps.rng)
			end,
			claim = function()
				skinned[key] = true
			end,
		})
	end

	local function finishCraft(player: P, recipeId: string, receipt: string, context: C, profile: Profile)
		local recipe = rules.recipes.get(recipeId)
		if recipe ~= nil and not rules.recipeAllowed(profile, recipe) then
			return fail(player, "craft", "wrong_realm")
		end
		local skillRoll, qualityRoll = deps.rng(), deps.rng()
		local message: Types.ResultMessage? = nil
		local stored = desk.commit(player, context, receipt, function(source: Profile): (Profile?, string?)
			local crafted = rules.crafting.craft(
				stateOf(source),
				recipeId,
				source.inventory,
				desk.stations(player),
				skillRoll,
				qualityRoll,
				math.max(rules.inventory.capacity(source.bagItem), rules.inventory.entries(source.inventory))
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
				chapterProgressAwarded = rules.recordProgress(updated, "craft", receipt, crafted.color),
				recipeId = recipeId,
			}
			return updated, nil
		end)
		if desk.settled(player, "craft", stored) and message ~= nil then
			desk.succeed(player, message)
		end
	end

	handlers.craft = desk.onId("craft", function(player, recipeId, _context, profile)
		local plan = rules.crafting.plan(stateOf(profile), recipeId, profile.inventory or {}, desk.stations(player))
		if plan.recipe ~= nil and not rules.recipeAllowed(profile, plan.recipe) then
			return fail(player, "craft", "wrong_realm")
		elseif not plan.ok then
			return fail(player, "craft", plan.reason)
		end
		begin(player, "craft", recipeId, Nodes.CRAFT_SEC, function(receipt, context, current)
			finishCraft(player, recipeId, receipt, context, current)
		end)
	end)

	handlers.cast = function(player: P)
		local _, profile = desk.resolve(player)
		if profile == nil then
			return fail(player, "fish", "session_absent")
		elseif (profile.inventory or {})[rules.fishingTool] == nil then
			return fail(player, "fish", "needs_rod")
		elseif not deps.world.nearWater(player) then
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
		local origin, refusal = Session.begin("fish", "line", duration, sample)
		if origin == nil then
			return fail(player, "fish", refusal)
		end
		lines[player] = { line = cast, notified = false, origin = origin, receipt = desk.receipt() }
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
		local context, profile = desk.resolve(player)
		if context == nil or profile == nil then
			lines[player] = nil
			return
		end
		local outcome = Fishing.reel(stateOf(profile), deps.zoneId, deps.rng)
		if not outcome.ok or outcome.itemId == nil then
			return abandonLine(player, outcome.reason)
		end
		lines[player] = nil
		local message: Types.ResultMessage =
			{ kind = "result", action = "fish", ok = true, profession = rules.fishingId }
		if gain(player, context, entry.receipt, outcome, { { itemId = outcome.itemId, quantity = 1 } }, message) then
			desk.succeed(player, message)
		end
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

	local function stepLine(player: P, entry: Line)
		local sample = deps.world.sample(player)
		if lines[player] ~= entry then
			return
		elseif sample == nil or not sample.alive or sample.inCombat then
			lines[player] = nil
			return
		end
		local verdict, interruption = Session.check(entry.origin, sample)
		if verdict == "interrupt" then
			return abandonLine(player, interruption)
		end
		local seen = Fishing.observe(entry.line, deps.clock())
		if seen.phase == "idle" then
			abandonLine(player, "got_away")
		elseif seen.phase == "bite" and not entry.notified then
			entry.notified = true
			deps.send(player, { kind = "bite" })
		end
	end

	local function stop(player: P)
		active[player] = nil
		lines[player] = nil
	end

	return {
		stop = stop,
		harvested = harvested,
		busy = function(player: P): boolean
			return active[player] ~= nil
		end,
		interrupt = function(player: P, reason: string)
			local entry = active[player]
			if entry ~= nil then
				active[player] = nil
				fail(player, entry.kind, reason)
			end
			if lines[player] ~= nil then
				abandonLine(player, reason)
			end
		end,
		step = function()
			local work, fishing = table.clone(active), table.clone(lines)
			for player, entry in work do
				if active[player] ~= entry then
					continue
				end
				local sample = deps.world.sample(player)
				if active[player] ~= entry then
					continue
				elseif sample == nil then
					active[player] = nil
					continue
				end
				local verdict, reason = Session.check(entry.session, sample)
				if verdict == "interrupt" then
					active[player] = nil
					fail(player, entry.kind, reason)
				elseif verdict == "complete" then
					active[player] = nil
					local context, profile = desk.resolve(player)
					if context ~= nil and profile ~= nil then
						entry.finish(context, profile)
					end
				end
			end
			for player, entry in fishing do
				if lines[player] == entry then
					stepLine(player, entry)
				end
			end
		end,
	}
end
