--!strict

local Read = require("../../core/internal/read")
local Skills = require("../../core/professions/skills")
local Types = require("./professions-types")
local Value = require("../../kernel/value")

type State = Skills.State
type Bag = { [string]: number }
type Fields = Types.Fields
type Result = Types.ResultMessage
type Commit = Types.CommitResult
export type Handler<P> = (P, unknown, unknown) -> ()
export type Desk<P, C, F> = {
	read fail: (P, string, string?) -> (),
	read succeed: (P, Result) -> (),
	read resolve: (P) -> (C?, F?),
	read stateOf: (F) -> State,
	read mutate: (P, C, (F) -> boolean) -> boolean,
	read commit: (P, C, string, (F) -> (F?, string?)) -> Commit,
	read settled: (P, string, Commit) -> boolean,
	read receipt: () -> string,
	read group: (P) -> string?,
	read stations: (P) -> { [string]: boolean },
	read add: (Bag, string, number, string?) -> boolean,
	read replace: (Bag, Bag) -> (),
	read onId: (string, (P, string, C, F) -> (), boolean?) -> Handler<P>,
	read ready: (P) -> string?,
	read forget: (P) -> (),
}

local function replace(inventory: Bag, after: Bag)
	table.clear(inventory)
	for id, count in after do
		inventory[id] = count
	end
end

return function<P, C, F, X>(
	deps: Types.Deps<P, C, F & Fields, X>,
	rules: Types.Policy<F & Fields, X>,
	publish: (P) -> ()
): Desk<P, C, F & Fields>
	type Profile = F & Fields
	local pending: { [P]: C } = {}
	local saving: { [P]: boolean } = {}

	local function fail(player: P, action: string, reason: string?)
		deps.send(player, { kind = "result", action = action, ok = false, reason = reason })
	end

	local function resolve(player: P): (C?, Profile?)
		local context = deps.context(player)
		local profile = if context ~= nil then deps.profiles.read(context) else nil
		if context == nil or profile == nil then
			return nil, nil
		end
		return context, profile
	end

	return {
		fail = fail,
		resolve = resolve,
		replace = replace,
		succeed = function(player: P, message: Result)
			deps.send(player, message)
			publish(player)
		end,
		stateOf = function(profile: Profile): State
			return rules.core.normalize(profile.professions)
		end,
		receipt = function(): string
			return "profession:" .. deps.eventId()
		end,
		group = function(player: P): string?
			return deps.world.trainerGroup(player)
		end,
		stations = function(player: P): { [string]: boolean }
			return deps.world.stations(player) or {}
		end,
		add = function(inventory: Bag, itemId: string, quantity: number, bagItem: string?): boolean
			local held = inventory[itemId]
			if held == nil then
				if Read.count(inventory) >= rules.inventory.capacity(bagItem) then
					return false
				end
				held = 0
			end
			if held + quantity > rules.maxStack then
				return false
			end
			local after = rules.inventory.addToBag(inventory, itemId, quantity)
			if after[itemId] ~= held + quantity then
				return false
			end
			replace(inventory, after)
			return true
		end,
		mutate = function(player: P, context: C, change: (Profile) -> boolean): boolean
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
		end,
		commit = function(player: P, context: C, receipt: string, effect: (Profile) -> (Profile?, string?)): Commit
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
			elseif outcome.outcome ~= "not_durable" then
				pending[player] = nil
			end
			return outcome
		end,
		settled = function(player: P, action: string, stored: Commit): boolean
			if not stored.ok then
				fail(player, action, if stored.outcome == "not_durable" then "not_saved" else stored.reason)
			end
			return stored.ok
		end,
		onId = function(action: string, run: (P, string, C, Profile) -> (), confirmed: boolean?): Handler<P>
			return function(player: P, rawId: unknown, extra: unknown)
				local id = Value.opaque(rawId, rules.maxIdLength)
				if id == nil then
					return fail(player, action, "invalid_request")
				elseif confirmed and extra ~= "confirm" then
					return fail(player, action, "confirm_required")
				end
				local context, profile = resolve(player)
				if context == nil or profile == nil then
					return fail(player, action, "session_absent")
				end
				run(player, id, context, profile)
			end
		end,
		ready = function(player: P): string?
			if saving[player] then
				return "busy"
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
						return "not_saved"
					end
				end
				pending[player] = nil
			end
			return nil
		end,
		forget = function(player: P)
			pending[player] = nil
			saving[player] = nil
		end,
	}
end
