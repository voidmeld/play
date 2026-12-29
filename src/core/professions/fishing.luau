--!strict
--!native
local Read = require("../internal/read")
local Value = require("../../kernel/value")

local Skills = require("./skills")
local Types = require("./types")

type State = Skills.State
type FishRow = Types.FishRow

export type Phase = "idle" | "waiting" | "bite"

export type Line = {
	phase: Phase,
	castAt: number,
	biteAt: number,
	missAt: number,
}

export type Catch = {
	ok: boolean,
	reason: string?,
	state: State,
	itemId: string?,
	isFish: boolean,
	skillUp: boolean,
	color: string?,
	skill: number,
}

export type Config = {
	core: {
		read knows: (State, string) -> boolean,
		read skillOf: (State, string) -> number,
		read colorFor: (number, Types.Thresholds) -> string?,
		read rollSkillUp: (State, string, Types.Thresholds, number) -> (State, boolean, string?),
	},
	professionId: string,
	waitMin: number,
	waitMax: number,
	biteWindow: number,
	fishTable: (string) -> { FishRow },
	junk: { FishRow },
}

local System = {}

function System.create(config: Config)
	local Core = config.core
	local WAIT_MIN, WAIT_MAX, BITE_WINDOW = config.waitMin, config.waitMax, config.biteWindow
	assert(Value.finite(WAIT_MIN) and WAIT_MIN >= 0, "invalid minimum wait")
	assert(Value.finite(WAIT_MAX) and WAIT_MAX >= 0, "invalid maximum wait")
	assert(Value.finite(BITE_WINDOW) and BITE_WINDOW > 0, "invalid bite window")
	local Fishing = {}

	local function refuse(state: State, reason: string, skill: number): Catch
		return {
			ok = false,
			reason = reason,
			state = state,
			itemId = nil,
			isFish = false,
			skillUp = false,
			color = nil,
			skill = skill,
		}
	end

	function Fishing.idle(): Line
		return { phase = "idle", castAt = 0, biteAt = 0, missAt = 0 }
	end

	function Fishing.cast(line: Line, state: State, now: number, waitRoll: number): (Line?, string?)
		if not Value.finite(now) or not Value.finite(waitRoll) then
			return nil, "invalid_sample"
		elseif line.phase ~= "idle" then
			return nil, "line_in_water"
		elseif not Core.knows(state, config.professionId) then
			return nil, "profession_not_known"
		end
		local wait = WAIT_MIN + math.clamp(waitRoll, 0, 1) * (WAIT_MAX - WAIT_MIN)
		local biteAt, missAt = now + wait, now + wait + BITE_WINDOW
		if not Value.finite(missAt) or missAt <= biteAt then
			return nil, "invalid_sample"
		end
		return { phase = "waiting", castAt = now, biteAt = biteAt, missAt = missAt }, nil
	end

	function Fishing.observe(line: Line, now: number): Line
		if not Value.finite(now) then
			return line
		end
		local waiting = line.phase == "waiting" and now >= line.biteAt
		if (waiting or line.phase == "bite") and now >= line.missAt then
			return Fishing.idle()
		end
		return if waiting
			then { phase = "bite", castAt = line.castAt, biteAt = line.biteAt, missAt = line.missAt }
			else line
	end

	function Fishing.hook(line: Line, now: number): (boolean, string)
		if not Value.finite(now) then
			return false, "invalid_sample"
		elseif line.phase == "idle" then
			return false, "not_cast"
		end
		local seen = Fishing.observe(line, now)
		if seen.phase == "bite" then
			return true, "bite"
		elseif seen.phase == "idle" then
			return false, "too_slow"
		end
		return false, "too_early"
	end

	function Fishing.pick(zoneId: string, skill: number, roll: number): FishRow?
		if not Value.finite(roll) then
			return nil
		end
		local rows: { FishRow } = {}
		local total = 0
		for _, row in config.fishTable(zoneId) do
			if row.requiredSkill <= skill then
				table.insert(rows, row)
				total += row.weight
			end
		end
		for _, row in config.junk do
			table.insert(rows, row)
			total += row.weight
		end
		if total <= 0 then
			return nil
		end
		local target = math.clamp(roll, 0, 0.999999) * total
		local running = 0
		for _, row in rows do
			running += row.weight
			if target < running then
				return row
			end
		end
		return rows[#rows]
	end

	function Fishing.isJunk(itemId: string): boolean
		return Read.indexOf(config.junk, function(row: FishRow): boolean
			return row.itemId == itemId
		end) ~= nil
	end

	function Fishing.reel(state: State, zoneId: string, rng: () -> number): Catch
		if not Core.knows(state, config.professionId) then
			return refuse(state, "profession_not_known", 0)
		end
		local skill = Core.skillOf(state, config.professionId)
		local roll = rng()
		if not Value.finite(roll) then
			return refuse(state, "invalid_sample", skill)
		end
		local row = Fishing.pick(zoneId, skill, roll)
		if row == nil then
			return refuse(state, "nothing_biting", skill)
		end
		local junk = Fishing.isJunk(row.itemId)
		local nextState, gained, color = state, false, nil
		if not junk then
			nextState, gained, color = Core.rollSkillUp(state, config.professionId, row.thresholds, rng())
		end
		return {
			ok = true,
			reason = nil,
			state = nextState,
			itemId = row.itemId,
			isFish = not junk,
			skillUp = gained,
			color = color,
			skill = Core.skillOf(nextState, config.professionId),
		}
	end

	return Value.freezeDeep(Fishing)
end

return Value.freezeDeep(System)
