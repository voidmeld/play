--!strict
--!native
local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type State = { custom: boolean, level: number, slots: { [string]: string } }
export type Context = {
	authored: { [number]: string },
	owned: { [string]: boolean },
	required: { [string]: number },
	level: number,
	carried: { [string]: boolean }?,
}
export type Layout = { [number]: string }
export type Intent = {
	op: string?,
	slot: number?,
	from: number?,
	actionId: string?,
}

export type Config = { barSize: number, barCount: number, maxActionId: number, maxLevel: number, itemPrefix: string }

local STATE_FIELDS = Fields.set("custom", "level", "slots")

local need, check = Read.need, Read.check

local function whole(value: unknown): number?
	return if type(value) == "number" and value == value and value == math.floor(value) then value else nil
end

local function within(value: unknown, low: number, high: number): number?
	local number = whole(value)
	return if number ~= nil and number >= low and number <= high then number else nil
end

local function customized(value: unknown): (Value.Raw?, unknown)
	local fields = Value.raw(value)
	if fields == nil or fields.custom ~= true then
		return nil, nil
	end
	return Value.raw(fields.slots), fields.level
end

local System = {}
function System.actionbar(config: Config)
	local BAR_SIZE = config.barSize
	local BAR_COUNT = config.barCount
	local SLOT_COUNT = BAR_SIZE * BAR_COUNT
	local MAX_ACTION_ID = config.maxActionId
	local MAX_WIRE_BYTES = SLOT_COUNT * MAX_ACTION_ID + SLOT_COUNT - 1
	local WIRE_EMPTY = "-"

	local function itemId(actionId: string): string?
		local id = if string.sub(actionId, 1, #config.itemPrefix) == config.itemPrefix
			then string.match(string.sub(actionId, #config.itemPrefix + 1), "^([%w_%.%-]+)$")
			else nil
		return if #actionId <= MAX_ACTION_ID then id else nil
	end

	local function itemAction(id: string): string
		assert(string.match(id, "^[%w_%.%-]+$") and #id + #config.itemPrefix <= MAX_ACTION_ID, "item_action_invalid")
		return config.itemPrefix .. id
	end

	local function validAction(id: unknown): boolean
		return type(id) == "string"
			and #id <= MAX_ACTION_ID
			and (itemId(id) ~= nil or string.match(id, "^[%w_%.%-]+$") ~= nil)
	end

	local function validSlot(slot: unknown): number?
		return within(slot, 1, SLOT_COUNT)
	end

	local function default(): State
		return { custom = false, level = 0, slots = {} }
	end

	local function copy(state: State): State
		return { custom = state.custom, level = state.level, slots = table.clone(state.slots) }
	end

	local function contextFor(loadout: unknown, level: unknown, items: { [string]: boolean }?): Context
		local authored: { [number]: string } = {}
		local owned: { [string]: boolean } = {}
		local required: { [string]: number } = {}
		local ctx: Context = { authored = authored, owned = owned, required = required, level = 0 }
		local fields, reached = Value.raw(loadout), whole(level)
		local rows = if fields ~= nil then Value.raw(fields.slots) else nil
		if reached == nil or rows == nil then
			return ctx
		end
		ctx.level = reached
		for _, row in rows do
			local entry: Value.Raw = Value.raw(row) or {}
			local slot, abilityId = validSlot(entry.slot), entry.abilityId
			local requiredLevel = whole(entry.requiredLevel)
			if slot ~= nil and type(abilityId) == "string" and requiredLevel ~= nil and reached >= requiredLevel then
				authored[slot] = abilityId
				owned[abilityId] = true
				required[abilityId] = requiredLevel
			end
		end
		if items ~= nil then
			local carried: { [string]: boolean } = {}
			for id, present in items do
				local action = itemAction(id)
				owned[action], required[action], carried[action] = true, 0, present
			end
			ctx.carried = carried
		end
		return ctx
	end

	local function placed(layout: Layout, abilityId: string): number?
		for slot = 1, SLOT_COUNT do
			if layout[slot] == abilityId then
				return slot
			end
		end
		return nil
	end

	local function effective(state: unknown, ctx: Context): Layout
		local layout: Layout = {}
		local stateSlots, level = customized(state)
		for slot = 1, SLOT_COUNT do
			local id = if stateSlots ~= nil then stateSlots[tostring(slot)] else nil
			if type(id) == "string" and ctx.owned[id] == true and placed(layout, id) == nil then
				layout[slot] = id
			end
		end
		local seen = whole(level) or 0
		for slot = 1, SLOT_COUNT do
			local id = ctx.authored[slot]
			if
				id ~= nil
				and ctx.owned[id] == true
				and (
					stateSlots == nil
					or (ctx.required[id] > seen and layout[slot] == nil and placed(layout, id) == nil)
				)
			then
				layout[slot] = id
			end
		end
		return layout
	end

	local function stateOf(layout: Layout, ctx: Context): State
		local slots: { [string]: string } = {}
		for slot = 1, SLOT_COUNT do
			if layout[slot] ~= nil then
				slots[tostring(slot)] = layout[slot]
			end
		end
		return { custom = true, level = ctx.level, slots = slots }
	end

	local function normalize(raw: unknown, ctx: Context): State
		local fieldSlots, rawLevel = customized(raw)
		if fieldSlots == nil then
			return default()
		end
		local layout: Layout = {}
		for slot = 1, SLOT_COUNT do
			local id = fieldSlots[tostring(slot)]
			if type(id) == "string" and validAction(id) and ctx.owned[id] == true and placed(layout, id) == nil then
				layout[slot] = id
			end
		end
		local state = stateOf(layout, ctx)
		state.level = within(rawLevel, 0, ctx.level) or ctx.level
		return state
	end

	local function project(raw: unknown): State?
		return Read.from(Value.record(raw, STATE_FIELDS), function(fields): State
			check(not Value.hasMetatable(fields.slots))
			local slots: { [string]: string } = {}
			for key, id in need(Value.raw(fields.slots)) do
				local name, action = need(Shape.string(key)), need(Shape.string(id))
				check(tostring(need(validSlot(tonumber(name)))) == name and validAction(action))
				slots[name] = action
			end
			return {
				custom = need(Shape.boolean(fields.custom)),
				level = need(within(fields.level, 0, config.maxLevel)),
				slots = slots,
			}
		end)
	end

	local function assign(state: unknown, ctx: Context, slot: unknown, abilityId: unknown): (State?, string?)
		local validIndex = validSlot(slot)
		if validIndex == nil then
			return nil, "slot_invalid"
		end
		if type(abilityId) ~= "string" or ctx.owned[abilityId] ~= true then
			return nil, "ability_not_owned"
		end
		if itemId(abilityId) ~= nil and (ctx.carried == nil or ctx.carried[abilityId] ~= true) then
			return nil, "item_not_carried"
		end
		local layout = effective(state, ctx)
		local displaced = layout[validIndex]
		local origin = placed(layout, abilityId)
		layout[validIndex] = abilityId
		if origin ~= nil and origin ~= validIndex then
			layout[origin] = displaced
		end
		return stateOf(layout, ctx), nil
	end

	local function swap(state: unknown, ctx: Context, first: unknown, second: unknown): (State?, string?)
		local fromSlot, toSlot = validSlot(first), validSlot(second)
		if fromSlot == nil or toSlot == nil then
			return nil, "slot_invalid"
		end
		local layout = effective(state, ctx)
		layout[fromSlot], layout[toSlot] = layout[toSlot], layout[fromSlot]
		return stateOf(layout, ctx), nil
	end

	local function clear(state: unknown, ctx: Context, slot: unknown): (State?, string?)
		local validIndex = validSlot(slot)
		if validIndex == nil then
			return nil, "slot_invalid"
		end
		local layout = effective(state, ctx)
		layout[validIndex] = nil
		return stateOf(layout, ctx), nil
	end

	local function apply(state: unknown, ctx: Context, intent: unknown): (State?, string?)
		local fields = Value.raw(intent)
		if fields == nil then
			return nil, "intent_invalid"
		end
		local op = fields.op
		if op == "assign" then
			return assign(state, ctx, fields.slot, fields.actionId)
		elseif op == "swap" then
			return swap(state, ctx, fields.from, fields.slot)
		elseif op == "clear" then
			return clear(state, ctx, fields.slot)
		elseif op == "reset" then
			return default(), nil
		end
		return nil, "op_invalid"
	end

	local function encodeWire(layout: Layout): string
		local out = {}
		for slot = 1, SLOT_COUNT do
			local id = layout[slot]
			assert(id == nil or validAction(id), "action_wire_invalid")
			out[slot] = id or WIRE_EMPTY
		end
		return table.concat(out, "|")
	end

	local function decodeWire(wire: unknown, ctx: Context): Layout?
		if type(wire) ~= "string" or #wire > MAX_WIRE_BYTES then
			return nil
		end
		local fields = string.split(wire, "|")
		if #fields ~= SLOT_COUNT then
			return nil
		end
		local layout: Layout = {}
		for slot = 1, SLOT_COUNT do
			local id = fields[slot]
			if id ~= WIRE_EMPTY then
				if not validAction(id) or ctx.owned[id] ~= true or placed(layout, id) ~= nil then
					return nil
				end
				layout[slot] = id
			end
		end
		return layout
	end

	local function slotFor(position: unknown, layer: unknown): number?
		local place, bar = within(position, 1, BAR_SIZE), within(layer, 1, BAR_COUNT)
		return if place ~= nil and bar ~= nil then (bar - 1) * BAR_SIZE + place else nil
	end

	local function layerEntries(
		layout: Layout,
		layer: unknown
	): { { position: number, slot: number, actionId: string } }
		local out = {}
		for position = 1, BAR_SIZE do
			local slot = slotFor(position, layer)
			local id = if slot ~= nil then layout[slot] else nil
			if slot ~= nil and id ~= nil then
				table.insert(out, { position = position, slot = slot, actionId = id })
			end
		end
		return out
	end

	local function resolvePress(layout: Layout, position: unknown, layer: unknown): string?
		local slot = slotFor(position, layer)
		return if slot ~= nil then layout[slot] else nil
	end

	return table.freeze({
		BAR_SIZE = BAR_SIZE,
		BAR_COUNT = BAR_COUNT,
		SLOT_COUNT = SLOT_COUNT,
		MAX_WIRE_BYTES = MAX_WIRE_BYTES,
		itemId = itemId,
		itemAction = itemAction,
		default = default,
		copy = copy,
		contextFor = contextFor,
		effective = effective,
		normalize = normalize,
		project = project,
		assign = assign,
		swap = swap,
		clear = clear,
		apply = apply,
		placed = placed,
		encodeWire = encodeWire,
		decodeWire = decodeWire,
		slotFor = slotFor,
		resolvePress = resolvePress,
		layerEntries = layerEntries,
	})
end
return table.freeze(System)
