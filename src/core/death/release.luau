--!strict
--!native

local Value = require("../../kernel/value")

export type Point = { x: number, y: number, z: number }
export type Choice = "anchor" | "release" | "post" | "bind" | "revive"
export type DebtAction = "keep" | "restore" | "forgive"
export type Points = { anchor: Point, corpse: Point, release: Point?, post: Point?, bind: Point? }
export type Outcome = { target: Point, revive: boolean, clearsEcho: boolean, debt: DebtAction }
export type ResetState = {
	playerPresent: boolean,
	characterStatePresent: boolean,
	engineCharacterPresent: boolean,
	humanoidHealth: number?,
	actorHp: number?,
}
export type Config = { holdSec: number }

export type Release = {
	read HOLD_SEC: number,
	read delaySec: (authored: number) -> number,
	read canRecover: (hp: number?, saved: boolean, deadAt: number?, now: number, delaySec: number) -> boolean,
	read lethalForEngineDeath: (hp: number, plannedRefresh: boolean?) -> number?,
	read lethalForReset: (hp: number) -> number?,
	read acceptsReset: (state: ResetState) -> boolean,
	read nextPendingAt: (
		prevAlive: boolean?,
		alive: boolean,
		currentPendingAt: number?,
		now: number,
		actorDead: boolean?
	) -> number?,
	read zoneOrder: (tracked: { [string]: boolean }, homeZoneId: string) -> { string },
	read zoneHolding: (
		tracked: { [string]: boolean },
		homeZoneId: string,
		holds: (zoneId: string) -> boolean
	) -> string,
	read choose: (choice: Choice, points: Points) -> Outcome,
}

local finite = Value.finite

local function copy(point: Point): Point
	return { x = point.x, y = point.y, z = point.z }
end

local System = {}

function System.release(config: Config): Release
	assert(finite(config.holdSec) and config.holdSec >= 0, "holdSec must be finite and non-negative")

	local function delaySec(authored: number): number
		return math.max(config.holdSec, if finite(authored) then authored else 0)
	end

	local function canRecover(hp: number?, saved: boolean, deadAt: number?, now: number, delay: number): boolean
		return hp ~= nil and hp <= 0 and saved and deadAt ~= nil and now - deadAt >= delay
	end

	local function lethalForEngineDeath(hp: number, plannedRefresh: boolean?): number?
		return if not plannedRefresh and hp > 0 then hp else nil
	end

	local function lethalForReset(hp: number): number?
		return if hp > 0 then hp else nil
	end

	local function acceptsReset(state: ResetState): boolean
		return state.playerPresent
			and state.characterStatePresent
			and state.engineCharacterPresent
			and state.humanoidHealth ~= nil
			and state.humanoidHealth > 0
			and state.actorHp ~= nil
			and state.actorHp > 0
	end

	local function nextPendingAt(
		prevAlive: boolean?,
		alive: boolean,
		currentPendingAt: number?,
		now: number,
		actorDead: boolean?
	): number?
		if not alive and (prevAlive or currentPendingAt == nil and (actorDead == true or prevAlive == nil)) then
			return now
		end
		return if alive and prevAlive == false then nil else currentPendingAt
	end

	local function zoneOrder(tracked: { [string]: boolean }, homeZoneId: string): { string }
		local ids: { string } = { homeZoneId }
		local rest: { string } = {}
		for zoneId in tracked do
			if zoneId ~= homeZoneId then
				table.insert(rest, zoneId)
			end
		end
		table.sort(rest)
		for _, zoneId in rest do
			table.insert(ids, zoneId)
		end
		return ids
	end

	local function zoneHolding(
		tracked: { [string]: boolean },
		homeZoneId: string,
		holds: (zoneId: string) -> boolean
	): string
		for _, zoneId in zoneOrder(tracked, homeZoneId) do
			if holds(zoneId) then
				return zoneId
			end
		end
		return homeZoneId
	end

	local function choose(choice: Choice, points: Points): Outcome
		local bound = choice == "bind" and points.bind ~= nil
		local revived = choice == "revive"
		local target = if revived
			then points.corpse
			elseif choice == "post" then points.post or points.anchor
			elseif choice == "release" then points.release or points.anchor
			elseif choice == "bind" then points.bind or points.release or points.anchor
			else points.anchor
		return {
			target = copy(target),
			revive = revived,
			clearsEcho = revived or bound,
			debt = if revived then "restore" elseif bound then "forgive" else "keep",
		}
	end

	return table.freeze({
		HOLD_SEC = config.holdSec,
		delaySec = delaySec,
		canRecover = canRecover,
		lethalForEngineDeath = lethalForEngineDeath,
		lethalForReset = lethalForReset,
		acceptsReset = acceptsReset,
		nextPendingAt = nextPendingAt,
		zoneOrder = zoneOrder,
		zoneHolding = zoneHolding,
		choose = choose,
	})
end

return table.freeze(System)
