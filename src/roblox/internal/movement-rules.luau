--!strict
--!native

local Value = require("../../kernel/value")

export type Point = { x: number, z: number }
export type Observation = { x: number, z: number, hp: number }
export type Normalized = { sequence: number, intent: Point, strafe: boolean?, epoch: number? }
export type Measured = { x: number, z: number, at: number, windowX: number, windowZ: number, windowAt: number }

local MAX_SAFE_INTEGER = 9007199254740991
local MAX_STEP_DISPLACEMENT = 24
local MAX_SUSTAINED_SPEED = 48

local finite = Value.finite
local Rules = {}

local function positiveWhole(value: number?): boolean
	return Value.whole(value, 1, MAX_SAFE_INTEGER) ~= nil
end
Rules.positiveWhole = positiveWhole

local function validIntent(value: Point): boolean
	local x, z = value.x, value.z
	return finite(x) and finite(z) and x >= -1 and x <= 1 and z >= -1 and z <= 1 and x * x + z * z <= 1 + 1e-6
end
Rules.validIntent = validIntent

function Rules.unitFacing(point: Point): boolean
	return finite(point.x) and finite(point.z) and math.abs(point.x * point.x + point.z * point.z - 1) <= 1e-6
end

function Rules.validNormalized(value: Normalized): boolean
	return (value.strafe == nil or type(value.strafe) == "boolean")
		and (value.epoch == nil or positiveWhole(value.epoch))
		and Value.whole(value.sequence, 0, 2147483647) ~= nil
		and validIntent(value.intent)
end

function Rules.observationFault(value: Observation?): string?
	if value == nil then
		return "shape:nil"
	elseif not finite(value.x) then
		return "x_nonfinite:" .. tostring(value.x)
	elseif not finite(value.z) then
		return "z_nonfinite:" .. tostring(value.z)
	elseif not finite(value.hp) then
		return "hp_nonfinite:" .. tostring(value.hp)
	elseif value.hp == 0 then
		return "body_dead"
	end
	return if value.hp < 0 then "hp_not_positive:" .. tostring(value.hp) else nil
end

function Rules.measured(x: number, z: number, at: number): Measured
	return { x = x, z = z, at = at, windowX = x, windowZ = z, windowAt = at }
end

function Rules.displaced(last: Measured, x: number, z: number, at: number): (boolean, number)
	local dx, dz = x - last.x, z - last.z
	local windowDx, windowDz = x - last.windowX, z - last.windowZ
	local distance = math.sqrt(dx * dx + dz * dz)
	local allowed = MAX_STEP_DISPLACEMENT + MAX_SUSTAINED_SPEED * (at - last.windowAt)
	return distance > MAX_STEP_DISPLACEMENT or math.sqrt(windowDx * windowDx + windowDz * windowDz) > allowed, distance
end

function Rules.advance(last: Measured, x: number, z: number, at: number, renewed: boolean)
	last.x, last.z, last.at = x, z, at
	if renewed or at - last.windowAt >= 1 then
		last.windowX, last.windowZ, last.windowAt = x, z, at
	end
end

return table.freeze(Rules)
