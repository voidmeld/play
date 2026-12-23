--!strict
--!native

local Value = require("../../kernel/value")

export type Point = { x: number, z: number }
export type Pursuit = { idleSec: number?, unreachableSec: number?, anchor: Point? }
export type Watch = {
	origin: Point?,
	radius: number?,
	position: Point,
	aggroRadius: number,
	target: Point?,
	unreachable: boolean,
	fleeing: boolean,
}
export type Verdict = "hold" | "leash" | "unreachable" | "timeout"
export type Config = {
	pursuitTimeoutSec: number,
	strayMultiplier: number,
	unreachableSec: number,
	evadeSpeedMultiplier: number,
	epsilon: number?,
}

export type Rules = {
	read radius: (authored: unknown) -> number?,
	read distance: (a: Point, b: Point) -> number,
	read inside: (origin: Point?, radius: number?, point: Point) -> boolean,
	read engage: (at: Point?) -> Pursuit,
	read pursue: (state: Pursuit, watch: Watch, dt: number) -> (Pursuit, Verdict),
	read evade: (position: Point, origin: Point, moveSpeed: number, dt: number) -> (Point, boolean),
}

local finite = Value.finite

local function distance(a: Point, b: Point): number
	local dx = a.x - b.x
	local dz = a.z - b.z
	return math.sqrt(dx * dx + dz * dz)
end

local System = {}

function System.rules(config: Config): Rules
	assert(finite(config.pursuitTimeoutSec) and config.pursuitTimeoutSec > 0, "pursuitTimeoutSec must be positive")
	assert(finite(config.strayMultiplier) and config.strayMultiplier > 0, "strayMultiplier must be positive")
	assert(finite(config.unreachableSec) and config.unreachableSec > 0, "unreachableSec must be positive")
	assert(
		finite(config.evadeSpeedMultiplier) and config.evadeSpeedMultiplier > 0,
		"evadeSpeedMultiplier must be positive"
	)
	local epsilon = config.epsilon or 1e-6
	assert(finite(epsilon) and epsilon >= 0, "epsilon must be finite and non-negative")
	local timeout = config.pursuitTimeoutSec
	local stray = config.strayMultiplier
	local unreachableLimit = config.unreachableSec
	local evadeMultiplier = config.evadeSpeedMultiplier

	local function radius(authored: unknown): number?
		if type(authored) ~= "number" or not finite(authored) or authored <= 0 then
			return nil
		end
		return authored
	end

	local function inside(origin: Point?, leash: number?, point: Point): boolean
		return origin == nil or leash == nil or distance(origin, point) <= leash + epsilon
	end

	local function engage(at: Point?): Pursuit
		return { idleSec = 0, anchor = if at == nil then nil else { x = at.x, z = at.z } }
	end

	local function pursue(state: Pursuit, watch: Watch, dt: number): (Pursuit, Verdict)
		local step = if finite(dt) and dt > 0 then dt else 0
		local unreachableSec = if watch.unreachable then (state.unreachableSec or 0) + step else nil
		local nextState: Pursuit = { idleSec = state.idleSec, unreachableSec = unreachableSec, anchor = state.anchor }
		local origin, leash = watch.origin, radius(watch.radius)
		if origin ~= nil and leash ~= nil and distance(origin, watch.position) > leash + epsilon then
			return nextState, "leash"
		end
		if unreachableSec ~= nil and unreachableSec >= unreachableLimit - epsilon then
			return nextState, "unreachable"
		end
		if watch.fleeing then
			return nextState, "hold"
		end
		local idleSec = (state.idleSec or 0) + step
		nextState.idleSec = idleSec
		local target, anchor = watch.target, state.anchor
		local strayed = target ~= nil
			and anchor ~= nil
			and distance(anchor, target) > math.max(0, watch.aggroRadius) * stray + epsilon
		if strayed and idleSec >= timeout - epsilon then
			return nextState, "timeout"
		end
		return nextState, "hold"
	end

	local function evade(position: Point, origin: Point, moveSpeed: number, dt: number): (Point, boolean)
		local dx = origin.x - position.x
		local dz = origin.z - position.z
		local remaining = math.sqrt(dx * dx + dz * dz)
		local reach = if finite(moveSpeed) and finite(dt)
			then math.max(0, moveSpeed) * evadeMultiplier * math.max(0, dt)
			else 0
		if remaining <= epsilon then
			return { x = position.x, z = position.z }, true
		end
		if reach <= 0 then
			return { x = position.x, z = position.z }, false
		end
		local scale = math.min(reach, remaining) / remaining
		local nextPoint = { x = position.x + dx * scale, z = position.z + dz * scale }
		return nextPoint, distance(nextPoint, origin) <= epsilon
	end

	return table.freeze({
		radius = radius,
		distance = distance,
		inside = inside,
		engage = engage,
		pursue = pursue,
		evade = evade,
	})
end

return table.freeze(System)
