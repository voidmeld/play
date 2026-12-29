--!strict
--!native

local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Destination = { npcId: string, name: string }
export type Bind = { zoneId: string, npcId: string }
export type State = { bind: Bind?, hearthReadyAt: number, returningTo: Bind? }
export type BoundState = { bind: Bind, hearthReadyAt: number, returningTo: Bind? }

export type Config = {
	destinations: { [string]: { Destination } },
	homeZones: { [string]: string },
	cooldownSec: number,
	bindRange: number,
}
local System = {}
function System.hearth(config: Config)
	local Core = {}
	local DESTINATIONS = config.destinations
	local HOME_ZONES = config.homeZones
	Core.HEARTH_COOLDOWN_SEC = config.cooldownSec
	Core.BIND_RANGE_STUDS = config.bindRange

	local function nonnegative(value: unknown): number?
		local number = Read.finite(value)
		return if number ~= nil and number >= 0 then number else nil
	end

	function Core.destination(zoneId: unknown, npcId: unknown): Destination?
		local destinations = if type(zoneId) == "string" then DESTINATIONS[zoneId] else nil
		if destinations == nil then
			return nil
		end
		if npcId == nil then
			return destinations[1]
		end
		for _, destination in destinations do
			if destination.npcId == npcId then
				return destination
			end
		end
		return nil
	end

	function Core.homeZone(faction: unknown): string?
		return if type(faction) == "string" then HOME_ZONES[faction] else nil
	end

	function Core.normalize(raw: unknown): State
		local fields: Value.Raw = Value.raw(raw) or {}
		local bind: Value.Raw = Value.raw(fields.bind) or {}
		local zoneId, readyAt = Shape.string(bind.zoneId), nonnegative(fields.hearthReadyAt)
		local destination = Core.destination(zoneId, bind.npcId)
		local savedBind: Bind? = if zoneId ~= nil
				and destination ~= nil
				and bind.npcId == destination.npcId
			then { zoneId = zoneId, npcId = destination.npcId }
			else nil
		if fields.returningTo ~= nil then
			local returning = Value.raw(fields.returningTo)
			assert(
				returning ~= nil
					and savedBind ~= nil
					and returning.zoneId == savedBind.zoneId
					and returning.npcId == savedBind.npcId
					and readyAt ~= nil,
				"invalid bindstone return intent"
			)
		end
		return {
			bind = savedBind,
			hearthReadyAt = readyAt or 0,
			returningTo = if fields.returningTo ~= nil then savedBind else nil,
		}
	end

	function Core.bind(
		state: unknown,
		zoneId: unknown,
		npcId: unknown,
		distance: unknown,
		alive: boolean
	): (BoundState?, string?)
		local destination = Core.destination(zoneId, npcId)
		if destination == nil or type(zoneId) ~= "string" or type(npcId) ~= "string" then
			return nil, "destination_invalid"
		end
		if not alive then
			return nil, "not_alive"
		end
		local reach = nonnegative(distance)
		if reach == nil or reach > Core.BIND_RANGE_STUDS then
			return nil, "out_of_reach"
		end
		local current = Core.normalize(state)
		if current.returningTo ~= nil then
			return nil, "return_pending"
		end
		return { bind = { zoneId = zoneId, npcId = npcId }, hearthReadyAt = current.hearthReadyAt }, nil
	end

	function Core.hearth(state: unknown, now: unknown, alive: boolean, inCombat: boolean): (BoundState?, string?)
		local current = Core.normalize(state)
		if current.bind == nil then
			return nil, "bind_missing"
		end
		if current.returningTo ~= nil then
			return nil, "return_pending"
		end
		if not alive then
			return nil, "not_alive"
		end
		if inCombat then
			return nil, "in_combat"
		end
		local at = nonnegative(now)
		if at == nil then
			return nil, "clock_invalid"
		end
		if at < current.hearthReadyAt then
			return nil, "cooldown"
		end
		return {
			bind = current.bind,
			hearthReadyAt = at + Core.HEARTH_COOLDOWN_SEC,
			returningTo = current.bind,
		},
			nil
	end

	function Core.arrived(state: unknown): State
		local current = Core.normalize(state)
		assert(current.returningTo ~= nil, "bindstone return intent is absent")
		return { bind = current.bind, hearthReadyAt = current.hearthReadyAt }
	end

	return table.freeze(Core)
end
return table.freeze(System)
