--!strict
--!native
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type Buff = { read slot: "food" | "elixir", read durationSec: number, read stats: { [string]: number } }
export type Item = {
	read resource: "hp" | "mana" | "none",
	read verb: string,
	read durationSec: number,
	read fractionPerSec: number,
	read combat: boolean?,
	read buff: Buff?,
}
export type Channel = { itemId: string, startedAt: number, tickedAt: number, endsAt: number, x: number, z: number }
export type ActiveBuff = { itemId: string, endsAt: number, stats: { [string]: number } }
export type State = {
	serial: number,
	cue: string,
	hp: Channel?,
	mana: Channel?,
	hpGained: number?,
	manaGained: number?,
	food: ActiveBuff?,
	elixir: ActiveBuff?,
}
export type Actor = {
	id: string,
	classId: string?,
	hp: number,
	maxHp: number?,
	mana: number?,
	maxMana: number?,
	pos: { x: number, y: number?, z: number },
	sustenance: State?,
	sustenanceGeneration: number?,
	fights: { [string]: number }?,
	pendingControl: unknown?,
	gcdRemainingSec: number?,
	crowdControls: { [string]: { remainingSec: number, totalSec: number? } }?,
}
export type ActorView = {
	read id: string,
	read classId: string?,
	read hp: number,
	read maxHp: number?,
	read mana: number?,
	read maxMana: number?,
	read pos: { read x: number, read y: number?, read z: number },
	read sustenance: State?,
	read sustenanceGeneration: number?,
	read fights: { read [string]: number }?,
	read pendingControl: unknown?,
	read gcdRemainingSec: number?,
	read crowdControls: { read [string]: { read remainingSec: number, read totalSec: number? } }?,
}
export type Mob = { read hp: number, read targetActorId: string?, read threat: { read [string]: number }? }
export type Config = {
	maxBuffStat: number,
	maxBuffSeconds: number,
	movementToleranceSquared: number,
	drinksMana: (ActorView) -> boolean,
	consumedCue: string,
	channelCue: string,
	finishedCue: string,
	interruptedCue: (string) -> string,
}

local SLOTS: { [string]: "food" | "elixir" } = { food = "food", elixir = "elixir" }
local ITEM_RESOURCES: { [string]: "hp" | "mana" | "none" } = { hp = "hp", mana = "mana", none = "none" }

local need, check, finite = Read.need, Read.check, Value.finite

local Consumables = {}
function Consumables.create(config: Config)
	local function channel(state: State, resource: string): Channel?
		return if resource == "hp" then state.hp else state.mana
	end
	local function setChannel(state: State, resource: string, value: Channel?)
		if resource == "hp" then
			state.hp = value
		else
			state.mana = value
		end
	end
	local function buffAt(state: State, slot: string): ActiveBuff?
		return if slot == "food" then state.food else state.elixir
	end
	local function setBuff(state: State, slot: string, value: ActiveBuff)
		if slot == "food" then
			state.food = value
		else
			state.elixir = value
		end
	end
	local function amount(actor: ActorView, resource: string): number?
		return if resource == "hp" then actor.hp else actor.mana
	end
	local function addGain(state: State, resource: string, gain: number)
		if resource == "hp" then
			state.hpGained = (state.hpGained or 0) + gain
		else
			state.manaGained = (state.manaGained or 0) + gain
		end
	end
	local Core = {}
	local ITEMS: { [string]: Item } = {}
	local MAX_BUFF_STAT = config.maxBuffStat
	local MAX_BUFF_SEC = config.maxBuffSeconds
	local drinksMana = config.drinksMana
	local RESOURCES: { "hp" | "mana" } = { "hp", "mana" }

	local function readBuff(value: unknown): Buff
		local raw = need(Value.raw(value))
		local slot, seconds = need(Read.lookup(SLOTS, raw.slot)), need(Read.finite(raw.durationSec))
		check(seconds > 0 and seconds <= MAX_BUFF_SEC)
		return {
			slot = slot,
			durationSec = seconds,
			stats = need(Read.mapOf(Value.raw(raw.stats), math.huge, Shape.string, function(entry: unknown): number?
				local stat = Read.finite(entry)
				return if stat ~= nil and stat > 0 and stat <= MAX_BUFF_STAT then stat else nil
			end)),
		}
	end

	local function readItem(input: unknown): Item?
		return Value.freezeDeep(Read.from(Value.raw(input), function(raw): Item
			local resource = need(Read.lookup(ITEM_RESOURCES, raw.resource))
			local duration, fraction = need(Read.finite(raw.durationSec)), need(Read.finite(raw.fractionPerSec))
			check(duration >= 0 and (resource == "none" or (duration > 0 and fraction > 0)))
			check(resource ~= "none" or raw.buff ~= nil)
			return {
				resource = resource,
				verb = need(Shape.string(raw.verb)),
				durationSec = duration,
				fractionPerSec = fraction,
				combat = Read.optional(raw.combat, Shape.boolean),
				buff = if raw.buff ~= nil then readBuff(raw.buff) else nil,
			}
		end))
	end

	function Core.register(itemId: unknown, raw: unknown): boolean
		if type(itemId) ~= "string" or itemId == "" or ITEMS[itemId] ~= nil then
			return false
		end
		local item = readItem(raw)
		if item == nil then
			return false
		end
		ITEMS[itemId] = item
		return true
	end

	function Core.registerAll(map: unknown): number
		local added = 0
		if type(map) == "table" then
			for itemId, profile in map do
				if Core.register(itemId, profile) then
					added += 1
				end
			end
		end
		return added
	end

	function Core.item(itemId: unknown): Item?
		return if type(itemId) == "string" then ITEMS[itemId] else nil
	end

	function Core.copy(state: State?): State
		local out: State = if state == nil then { serial = 0, cue = "" } else table.clone(state)
		out.hp = if out.hp ~= nil then table.clone(out.hp) else nil
		out.mana = if out.mana ~= nil then table.clone(out.mana) else nil
		return out
	end

	local function activeItem(actor: ActorView): Item?
		local state = actor.sustenance
		if state == nil then
			return nil
		end
		for _, resource in RESOURCES do
			local channel = channel(state, resource)
			if channel ~= nil then
				return Core.item(channel.itemId)
			end
		end
		return nil
	end

	function Core.eligibility(actor: ActorView?, mobs: { read [string]: Mob }?, item: Item?): string?
		local selected = item or (if actor ~= nil then activeItem(actor) else nil)
		local allowCombat = selected ~= nil and selected.combat == true
		if actor == nil or not finite(actor.hp) or actor.hp <= 0 then
			return "recover_before_rest"
		end
		if not allowCombat then
			if actor.fights ~= nil then
				for _ in actor.fights do
					return "in_combat"
				end
			end
			if actor.pendingControl ~= nil or (actor.gcdRemainingSec or 0) > 0 then
				return "in_combat"
			end
			for _, mob in (mobs or {}) do
				if mob.hp > 0 and (mob.targetActorId == actor.id or ((mob.threat or {})[actor.id] or 0) > 0) then
					return "in_combat"
				end
			end
		end
		if actor.crowdControls ~= nil then
			for _, effect in actor.crowdControls do
				if effect.remainingSec > 0 then
					return "controlled"
				end
			end
		end
		return nil
	end

	function Core.begin(
		state: State?,
		actor: ActorView,
		mobs: { read [string]: Mob }?,
		itemId: unknown,
		rawSerial: unknown,
		rawNow: unknown
	): (State?, string?)
		local serial, now = Value.whole(rawSerial, -math.huge, 9007199254740991), Read.finite(rawNow)
		local item = Core.item(itemId)
		if item == nil or type(itemId) ~= "string" then
			return nil, "not_food_or_drink"
		end
		if now == nil or now < 0 or serial == nil or serial <= (if state then state.serial else 0) then
			return nil, "stale_use"
		end
		local reason = Core.eligibility(actor, mobs, item)
		if reason ~= nil then
			return nil, reason
		end
		local resource = item.resource
		if resource == "none" then
			local buff = assert(item.buff)
			local slot = buff.slot
			local held = if state ~= nil then buffAt(state, slot) else nil
			if held ~= nil and held.itemId == itemId and now < held.endsAt then
				return nil, "already_active"
			end
			local applied = Core.copy(state)
			applied.serial = serial
			setBuff(applied, slot, {
				itemId = itemId,
				endsAt = now + buff.durationSec,
				stats = buff.stats,
			})
			applied.cue = config.consumedCue
			return applied, nil
		end
		local maximum = Read.finite(if resource == "hp" then actor.maxHp else actor.maxMana)
		local current = Read.finite(amount(actor, resource))
		if maximum == nil or maximum <= 0 or current == nil or (current >= maximum and item.buff == nil) then
			return nil, "resource_full"
		end
		if resource == "mana" and item.buff == nil and not drinksMana(actor) then
			return nil, "no_mana_pool"
		end
		if state ~= nil and channel(state, resource) ~= nil then
			return nil, "already_resting"
		end
		local out = Core.copy(state)
		out.serial = serial
		if resource == "hp" then
			out.hpGained = 0
		else
			out.manaGained = 0
		end
		out.cue = config.channelCue
		setChannel(out, resource, {
			itemId = itemId,
			startedAt = now,
			tickedAt = now,
			endsAt = now + item.durationSec,
			x = actor.pos.x,
			z = actor.pos.z,
		})
		return out, nil
	end

	function Core.interrupt(state: State?, reason: string): State?
		if state == nil or (state.hp == nil and state.mana == nil) then
			return state
		end
		local out = Core.copy(state)
		out.hp, out.mana = nil, nil
		out.cue = config.interruptedCue(reason)
		return out
	end

	function Core.interruptActor(actor: { sustenanceGeneration: number?, sustenance: State? }, reason: string)
		actor.sustenanceGeneration = (actor.sustenanceGeneration or 0) + 1
		actor.sustenance = Core.interrupt(actor.sustenance, reason)
	end

	function Core.activeStats(state: State?, now: number): { [string]: number }
		local out: { [string]: number } = {}
		if state == nil then
			return out
		end
		for _, slot: "food" | "elixir" in { "food", "elixir" } do
			local buff = buffAt(state, slot)
			if buff ~= nil and now < buff.endsAt then
				for key, value in buff.stats do
					out[key] = (out[key] or 0) + value
				end
			end
		end
		return out
	end

	function Core.advance(
		state: State?,
		actor: ActorView,
		mobs: { read [string]: Mob }?,
		now: number
	): (State?, number, number)
		if state == nil then
			return nil, 0, 0
		end
		local reason = Core.eligibility(actor, mobs)
		if reason ~= nil then
			return Core.interrupt(state, reason), 0, 0
		end
		local out = Core.copy(state)
		local gains: { [string]: number } = { hp = 0, mana = 0 }
		for _, resource in RESOURCES do
			local channel = channel(out, resource)
			if channel ~= nil then
				local dx, dz = actor.pos.x - channel.x, actor.pos.z - channel.z
				if dx * dx + dz * dz > config.movementToleranceSquared then
					return Core.interrupt(state, "moved"), 0, 0
				end
				local item = assert(Core.item(channel.itemId))
				local maximum = assert(if resource == "hp" then actor.maxHp else actor.maxMana)
				local elapsed = math.max(0, math.min(now, channel.endsAt) - channel.tickedAt)
				if resource == "mana" and not drinksMana(actor) then
					gains[resource] = 0
				else
					gains[resource] = math.min(
						math.max(0, maximum - (amount(actor, resource) or 0)),
						maximum * item.fractionPerSec * elapsed
					)
				end
				addGain(out, resource, gains[resource])
				channel.tickedAt = math.max(channel.tickedAt, math.min(now, channel.endsAt))
				if
					now >= channel.endsAt
					or (item.buff == nil and (amount(actor, resource) or 0) + gains[resource] >= maximum)
				then
					if item.buff ~= nil then
						setBuff(out, item.buff.slot, {
							itemId = channel.itemId,
							endsAt = now + item.buff.durationSec,
							stats = item.buff.stats,
						})
					end
					setChannel(out, resource, nil)
				end
			end
		end
		if (state.hp ~= nil or state.mana ~= nil) and out.hp == nil and out.mana == nil then
			out.cue = config.finishedCue
		end
		return out, gains.hp, gains.mana
	end

	return table.freeze(Core)
end

return table.freeze(Consumables)
