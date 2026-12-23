--!strict
--!native

local Value = require("../../kernel/value")

export type Config = { delayTicks: number, graceSec: number, epsilon: number? }
export type Grace = { actorId: string, remainingSec: number }

export type Rules = {
	read delay: (authored: unknown) -> number,
	read at: (defeatTick: number, authored: unknown) -> number,
	read due: (nowTick: number, at: number?) -> boolean,
	read grace: (killerId: string?) -> Grace?,
	read hold: (grace: Grace?, dt: number, holds: boolean) -> Grace?,
}

local finite = Value.finite

local System = {}

function System.rules(config: Config): Rules
	assert(finite(config.delayTicks) and config.delayTicks > 0, "delayTicks must be positive")
	assert(finite(config.graceSec) and config.graceSec >= 0, "graceSec must be finite and non-negative")
	local epsilon = config.epsilon or 1e-6
	assert(finite(epsilon) and epsilon >= 0, "epsilon must be finite and non-negative")
	local delayTicks, graceSec = config.delayTicks, config.graceSec

	local function delay(authored: unknown): number
		return if type(authored) == "number" and finite(authored) and authored > 0 then authored else delayTicks
	end

	local function at(defeatTick: number, authored: unknown): number
		return defeatTick + delay(authored)
	end

	local function due(nowTick: number, scheduled: number?): boolean
		return scheduled ~= nil and nowTick >= scheduled
	end

	local function grace(killerId: string?): Grace?
		if killerId == nil or killerId == "" or graceSec <= epsilon then
			return nil
		end
		return { actorId = killerId, remainingSec = graceSec }
	end

	local function hold(current: Grace?, dt: number, holds: boolean): Grace?
		if current == nil or not holds then
			return nil
		end
		local remaining = current.remainingSec - (if finite(dt) and dt > 0 then dt else 0)
		if remaining <= epsilon then
			return nil
		end
		return { actorId = current.actorId, remainingSec = remaining }
	end

	return table.freeze({
		delay = delay,
		at = at,
		due = due,
		grace = grace,
		hold = hold,
	})
end

return table.freeze(System)
