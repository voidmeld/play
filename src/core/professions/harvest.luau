--!strict
local Value = require("../../kernel/value")

local Skills = require("./skills")
local Types = require("./types")

type State = Skills.State
type NodeKind = Types.NodeKind
type SkinRow = Types.SkinRow

export type Yield = { itemId: string, quantity: number }

export type Outcome = {
	ok: boolean,
	reason: string?,
	state: State,
	yields: { Yield },
	skillUp: boolean,
	color: string?,
	skill: number,
}

export type Config = {
	core: {
		read profession: (unknown) -> Skills.Profession?,
		read knows: (State, string) -> boolean,
		read skillOf: (State, string) -> number,
		read colorFor: (number, Types.Thresholds) -> string?,
		read rollSkillUp: (State, string, Types.Thresholds, number) -> (State, boolean, string?),
	},
	skinningId: string,
}

local MAX_WHOLE = 9007199254740991

local function rowFault(row: NodeKind | SkinRow): string?
	if Value.whole(row.minYield, 0, MAX_WHOLE) == nil then
		return "invalid minimum yield"
	end
	if Value.whole(row.maxYield, row.minYield, MAX_WHOLE) == nil then
		return "invalid maximum yield"
	end
	local extras: { Types.Extra } = row.extras
	for _, extra in extras do
		if Value.whole(extra.quantity, 1, MAX_WHOLE) == nil then
			return "invalid extra quantity"
		end
	end
	return nil
end

local System = {}

function System.checkNode(nodeKind: NodeKind)
	local fault = rowFault(nodeKind)
	if fault ~= nil then
		error(fault .. ": " .. tostring(nodeKind.id), 2)
	end
end

function System.checkSkin(skinRow: SkinRow)
	local fault = rowFault(skinRow)
	if fault ~= nil then
		error(fault .. ": " .. tostring(skinRow.mobId), 2)
	end
end

function System.create(config: Config)
	local Core = config.core
	local Gather = {}

	local function refuse(state: State, reason: string): Outcome
		return { ok = false, reason = reason, state = state, yields = {}, skillUp = false, color = nil, skill = 0 }
	end

	local function refusal(state: State, professionId: string, row: NodeKind | SkinRow): string?
		if Core.profession(professionId) == nil then
			return "unknown_profession"
		end
		if not Core.knows(state, professionId) then
			return "profession_not_known"
		end
		if Core.skillOf(state, professionId) < row.requiredSkill then
			return "skill_too_low"
		end
		return nil
	end

	local function resolve(state: State, professionId: string, row: NodeKind | SkinRow, rng: () -> number): Outcome
		local reason = refusal(state, professionId, row)
		if reason ~= nil then
			return refuse(state, reason)
		end
		local quantity = row.minYield
		local span = row.maxYield - row.minYield
		if span > 0 then
			local roll = rng()
			if not Value.finite(roll) then
				return refuse(state, "invalid_sample")
			end
			quantity += math.clamp(math.floor(roll * (span + 1)), 0, span)
		end
		local yields: { Yield } = { { itemId = row.itemId, quantity = quantity } }
		local extras: { Types.Extra } = row.extras
		for _, extra in extras do
			local roll = rng()
			if not Value.finite(roll) then
				return refuse(state, "invalid_sample")
			end
			if math.max(roll, 0) < extra.chance then
				table.insert(yields, { itemId = extra.itemId, quantity = extra.quantity })
			end
		end
		local nextState, gained, color = Core.rollSkillUp(state, professionId, row.thresholds, rng())
		return {
			ok = true,
			reason = nil,
			state = nextState,
			yields = yields,
			skillUp = gained,
			color = color,
			skill = Core.skillOf(nextState, professionId),
		}
	end

	function Gather.canAttempt(state: State, professionId: string, row: NodeKind | SkinRow): (boolean, string?)
		local reason = refusal(state, professionId, row)
		return reason == nil, reason
	end

	function Gather.harvestNode(state: State, nodeKind: NodeKind, rng: () -> number): Outcome
		return resolve(state, nodeKind.profession, nodeKind, rng)
	end

	function Gather.skinCorpse(state: State, skinRow: SkinRow, rng: () -> number): Outcome
		return resolve(state, config.skinningId, skinRow, rng)
	end

	return Value.freezeDeep(Gather)
end

return Value.freezeDeep(System)
