--!strict
--!native

export type Config = { startLevel: number, slice: number }
export type Debt = {
	read START_LEVEL: number,
	read SLICE: number,
	read amount: (level: number, xp: number, xpForLevel: (number) -> number) -> number,
	read floor: (level: number, xp: number, delta: number, xpForLevel: (number) -> number) -> number,
	read settles: (alive: boolean, distance: number?, reach: number) -> boolean,
}

local function finite(value: unknown): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local System = {}

function System.debt(config: Config): Debt
	assert(finite(config.startLevel) and config.startLevel >= 1, "startLevel must be a finite level")
	assert(finite(config.slice) and config.slice >= 0 and config.slice <= 1, "slice must be within 0 and 1")

	local function amount(level: number, xp: number, xpForLevel: (number) -> number): number
		if not finite(level) or not finite(xp) or level < config.startLevel then
			return 0
		end
		local floorXp = xpForLevel(level)
		local ceilingXp = xpForLevel(level + 1)
		local span = if ceilingXp > floorXp then ceilingXp - floorXp else floorXp - xpForLevel(level - 1)
		local slice = math.floor(span * config.slice + 0.5)
		return math.max(0, math.min(slice, xp - floorXp))
	end

	local function floor(level: number, xp: number, delta: number, xpForLevel: (number) -> number): number
		return math.max(xpForLevel(level), xp + delta)
	end

	local function settles(alive: boolean, distance: number?, reach: number): boolean
		return alive and distance ~= nil and finite(distance) and distance <= reach
	end

	return table.freeze({
		START_LEVEL = config.startLevel,
		SLICE = config.slice,
		amount = amount,
		floor = floor,
		settles = settles,
	})
end

return table.freeze(System)
