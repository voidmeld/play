--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Deletion = { characterId: string, phase: string, fence: number }
export type Retirement = { operationId: string, fingerprint: string, fence: number }
export type View = {
	characterId: string,
	rosterHolds: boolean,
	deletion: Deletion | false,
	retirement: Retirement | false,
}
export type Decision = { action: string, reason: string }

export type Config = {
	read maxFence: number,
	read characterIdLimit: number,
	read operationIdLimit: number,
	read fingerprintLimit: number,
	read phaseLimit: number,
	read retiringPhases: { [string]: boolean },
	read restoringPhases: { [string]: boolean },
}

export type API = {
	read MAX_FENCE: number,
	read view: (raw: unknown) -> (View?, string?),
	read decide: (raw: unknown) -> Decision,
}

local function create(config: Config): API
	config = table.freeze(table.clone(config))
	for _, value in
		{
			config.maxFence,
			config.characterIdLimit,
			config.operationIdLimit,
			config.fingerprintLimit,
			config.phaseLimit,
		}
	do
		assert(Value.whole(value, 1, 9007199254740991) ~= nil, "invalid retirement limit")
	end
	local Plan = { MAX_FENCE = config.maxFence }
	local VIEW_FIELDS: { [string]: boolean } = Fields.set("characterId", "rosterHolds", "deletion", "retirement")

	local DELETION_FIELDS: { [string]: boolean } = Fields.set("characterId", "phase", "fence")
	local RETIREMENT_FIELDS: { [string]: boolean } = Fields.set("operationId", "fingerprint", "fence")

	local RETIRING_PHASES = table.freeze(table.clone(config.retiringPhases))
	local RESTORING_PHASES = table.freeze(table.clone(config.restoringPhases))
	for phase, enabled in RETIRING_PHASES do
		assert(Value.opaque(phase, config.phaseLimit) ~= nil, "invalid retirement phase")
		assert(not enabled or not RESTORING_PHASES[phase], "ambiguous retirement phase")
	end
	for phase in RESTORING_PHASES do
		assert(Value.opaque(phase, config.phaseLimit) ~= nil, "invalid restoration phase")
	end

	local need, text = Read.need, Value.opaque

	local function fence(value: unknown): number
		return need(Value.whole(value, 1, Plan.MAX_FENCE))
	end

	local function readDeletion(value: unknown): Deletion?
		return Read.from(Value.record(value, DELETION_FIELDS, true), function(raw): Deletion
			return {
				characterId = need(text(raw.characterId, config.characterIdLimit)),
				phase = need(text(raw.phase, config.phaseLimit)),
				fence = fence(raw.fence),
			}
		end)
	end

	local function readRetirement(value: unknown): Retirement?
		return Read.from(Value.record(value, RETIREMENT_FIELDS, true), function(raw): Retirement
			return {
				operationId = need(text(raw.operationId, config.operationIdLimit)),
				fingerprint = need(text(raw.fingerprint, config.fingerprintLimit)),
				fence = fence(raw.fence),
			}
		end)
	end

	local function decision(action: string, reason: string): Decision
		return Shape.freezeDeep({ action = action, reason = reason })
	end

	function Plan.view(raw: unknown): (View?, string?)
		local row = Value.record(raw, VIEW_FIELDS, true)
		if row == nil then
			return nil, "view_invalid"
		end
		local characterId = text(row.characterId, config.characterIdLimit)
		local rosterHolds = row.rosterHolds
		if characterId == nil or type(rosterHolds) ~= "boolean" then
			return nil, "view_invalid"
		end
		local deletion: (Deletion | false)? = if row.deletion == false then false else readDeletion(row.deletion)
		if deletion == nil then
			return nil, "deletion_invalid"
		end
		local retirement: (Retirement | false)? = if row.retirement == false
			then false
			else readRetirement(row.retirement)
		if retirement == nil then
			return nil, "retirement_invalid"
		end
		local view: View = {
			characterId = characterId,
			rosterHolds = rosterHolds,
			deletion = deletion,
			retirement = retirement,
		}
		return Shape.freezeDeep(view), nil
	end

	function Plan.decide(raw: unknown): Decision
		local view, reason = Plan.view(raw)
		if view == nil then
			return decision("invalid", reason or "view_invalid")
		end
		local deletion: Deletion? = if view.deletion == false then nil else view.deletion
		if deletion ~= nil and deletion.characterId == view.characterId then
			if RETIRING_PHASES[deletion.phase] then
				return decision("retire", "deletion_in_progress")
			end
			if RESTORING_PHASES[deletion.phase] then
				return decision("restore", "deletion_compensating")
			end
			return decision("invalid", "phase_unknown")
		end
		if view.rosterHolds then
			if view.retirement ~= false then
				return decision("restore", "retirement_orphaned")
			end
			return decision("settled", "character_live")
		end
		if view.retirement == false then
			return decision("orphan", "roster_absent")
		end
		return decision("settled", "character_retired")
	end

	return table.freeze(Plan)
end

return table.freeze({ create = create })
