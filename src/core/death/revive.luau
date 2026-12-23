--!strict
--!native

export type Point = { x: number, y: number, z: number }
export type Ally = { partyId: unknown, alive: boolean, position: Point? }
export type Refusal = "self" | "not_defeated" | "no_window" | "reviver_down" | "not_allied" | "out_of_reach"
export type Window = { generation: number, untilAt: number }

export type Claim = {
	reviverIsTarget: boolean,
	reviverAlive: boolean,
	reviverPartyId: unknown,
	targetPartyId: unknown,
	reviverPosition: Point?,
	echo: Point,
	targetDefeated: boolean,
	windowOpen: boolean,
}

export type Config = { windowSec: number, nearbyRange: number, reach: number, healthFraction: number }

export type Revive = {
	read WINDOW_SEC: number,
	read NEARBY_RANGE: number,
	read REACH: number,
	read HEALTH_FRACTION: number,
	read sameParty: (a: unknown, b: unknown) -> boolean,
	read allyNearby: (partyId: unknown, echo: Point, allies: { Ally }) -> boolean,
	read refusal: (claim: Claim) -> Refusal?,
	read open: (generation: number, now: number) -> Window,
	read isOpen: (window: Window?, generation: number?, now: number) -> boolean,
	read remainingSec: (untilAt: unknown, now: number) -> number,
	read health: (maxHp: number) -> number,
}

local function finite(value: unknown): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function distance(a: Point, b: Point): number
	local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z
	return math.sqrt(x * x + y * y + z * z)
end

local System = {}

function System.revive(config: Config): Revive
	assert(finite(config.windowSec) and config.windowSec > 0, "windowSec must be positive")
	assert(finite(config.nearbyRange) and config.nearbyRange >= 0, "nearbyRange must be finite")
	assert(finite(config.reach) and config.reach >= 0, "reach must be finite")
	assert(
		finite(config.healthFraction) and config.healthFraction > 0 and config.healthFraction <= 1,
		"healthFraction must be within 0 and 1"
	)

	local function sameParty(a: unknown, b: unknown): boolean
		return type(a) == "string" and a ~= "" and a == b
	end

	local function allyNearby(partyId: unknown, echo: Point, allies: { Ally }): boolean
		for _, ally in allies do
			if
				ally.alive
				and ally.position ~= nil
				and sameParty(partyId, ally.partyId)
				and distance(ally.position, echo) <= config.nearbyRange
			then
				return true
			end
		end
		return false
	end

	local function refusal(claim: Claim): Refusal?
		if claim.reviverIsTarget then
			return "self"
		end
		if not claim.targetDefeated then
			return "not_defeated"
		end
		if not claim.windowOpen then
			return "no_window"
		end
		if not claim.reviverAlive then
			return "reviver_down"
		end
		if not sameParty(claim.reviverPartyId, claim.targetPartyId) then
			return "not_allied"
		end
		if claim.reviverPosition == nil or distance(claim.reviverPosition, claim.echo) > config.reach then
			return "out_of_reach"
		end
		return nil
	end

	local function open(generation: number, now: number): Window
		return { generation = generation, untilAt = now + config.windowSec }
	end

	local function isOpen(window: Window?, generation: number?, now: number): boolean
		return window ~= nil and generation ~= nil and window.generation == generation and now < window.untilAt
	end

	local function remainingSec(untilAt: unknown, now: number): number
		if type(untilAt) ~= "number" or not finite(untilAt) then
			return 0
		end
		return math.max(0, untilAt - now)
	end

	local function health(maxHp: number): number
		return math.max(1, math.floor(maxHp * config.healthFraction))
	end

	return table.freeze({
		WINDOW_SEC = config.windowSec,
		NEARBY_RANGE = config.nearbyRange,
		REACH = config.reach,
		HEALTH_FRACTION = config.healthFraction,
		sameParty = sameParty,
		allyNearby = allyNearby,
		refusal = refusal,
		open = open,
		isOpen = isOpen,
		remainingSec = remainingSec,
		health = health,
	})
end

return table.freeze(System)
