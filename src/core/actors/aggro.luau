--!strict
--!native

local Value = require("../../kernel/value")

export type Point = { x: number, z: number }
export type Alert = { actorId: string, remainingSec: number, totalSec: number }
export type Curve = { perLevel: number, minFraction: number, maxFraction: number }
export type Config = { curve: Curve, epsilon: number? }
export type View<T> = (member: T) -> (string, string?, Point, boolean)

export type Rules = {
	read radius: (base: number, ownLevel: number, otherLevel: number) -> number,
	read reach: (base: number) -> number,
	read alertSec: (authored: unknown) -> number,
	read alert: (actorId: string, authored: unknown) -> Alert?,
	read advance: (alert: Alert, dt: number) -> (Alert?, boolean),
	read peer: <T>(member: T, members: { [string]: T }, radius: number, view: View<T>) -> T?,
}

local finite = Value.finite

local System = {}

function System.rules(config: Config): Rules
	local curve = config.curve
	assert(type(curve) == "table", "curve must be a table")
	assert(finite(curve.perLevel) and curve.perLevel >= 0, "curve perLevel must be finite and non-negative")
	assert(finite(curve.minFraction) and curve.minFraction >= 0, "curve minFraction must be finite and non-negative")
	assert(
		finite(curve.maxFraction) and curve.maxFraction >= curve.minFraction,
		"curve maxFraction must be finite and at least minFraction"
	)
	local epsilon = config.epsilon or 1e-6
	assert(finite(epsilon) and epsilon >= 0, "epsilon must be finite and non-negative")
	local perLevel, minFraction, maxFraction = curve.perLevel, curve.minFraction, curve.maxFraction

	local function levelOf(level: number): number
		return if finite(level) then math.floor(level) else 1
	end

	local function radius(base: number, ownLevel: number, otherLevel: number): number
		if not finite(base) or base <= 0 then
			return if finite(base) then base else 0
		end
		local scaled = base + (levelOf(ownLevel) - levelOf(otherLevel)) * base * perLevel
		return math.clamp(scaled, base * minFraction, base * maxFraction)
	end

	local function reach(base: number): number
		if not finite(base) or base <= 0 then
			return 0
		end
		return base * maxFraction * (1 + 1e-9) + 1e-9
	end

	local function alertSec(authored: unknown): number
		if type(authored) ~= "number" or not finite(authored) or authored <= 0 then
			return 0
		end
		return authored
	end

	local function alert(actorId: string, authored: unknown): Alert?
		local seconds = alertSec(authored)
		if seconds <= 0 then
			return nil
		end
		return { actorId = actorId, remainingSec = seconds, totalSec = seconds }
	end

	local function advance(current: Alert, dt: number): (Alert?, boolean)
		local remaining = current.remainingSec - (if finite(dt) and dt > 0 then dt else 0)
		if remaining <= epsilon then
			return nil, true
		end
		return { actorId = current.actorId, remainingSec = remaining, totalSec = current.totalSec }, false
	end

	local function peer<T>(member: T, members: { [string]: T }, within: number, view: View<T>): T?
		local id, pack, position = view(member)
		if pack == nil then
			return nil
		end
		local ids: { string } = {}
		for key in members do
			table.insert(ids, key)
		end
		table.sort(ids)
		for _, key in ids do
			local candidate = members[key]
			local candidateId, candidatePack, candidatePosition, available = view(candidate)
			if candidateId ~= id and available and candidatePack == pack then
				local dx = candidatePosition.x - position.x
				local dz = candidatePosition.z - position.z
				if math.sqrt(dx * dx + dz * dz) <= within then
					return candidate
				end
			end
		end
		return nil
	end

	return table.freeze({
		radius = radius,
		reach = reach,
		alertSec = alertSec,
		alert = alert,
		advance = advance,
		peer = peer,
	})
end

return table.freeze(System)
