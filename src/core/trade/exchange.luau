--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Trust = require("../internal/trust")
local Value = require("../../kernel/value")

export type Stack = { itemId: string, count: number }
export type Offer = { coin: number, items: { Stack } }
export type Phase = "open" | "locked" | "confirmed" | "settled" | "cancelled"
export type State = {
	tradeId: string,
	expiresAt: number,
	players: { number },
	phase: Phase,
	revision: number,
	offers: { [number]: Offer },
	locks: { [number]: boolean },
	confirms: { [number]: boolean },
}
export type Config = {
	maxItems: number,
	maxCount: number,
	maxCoin: number,
	maxUserId: number,
	maxRevision: number,
	idLimit: number,
}

local OFFER_FIELDS = Fields.set("coin", "items")
local STACK_FIELDS = Fields.set("itemId", "count")
local COMMAND_FIELDS = Fields.set("kind", "revision", "offer")

local need = Read.need

local function with(state: State, phase: Phase): State
	local nextState = table.clone(state)
	nextState.phase = phase
	return nextState
end

local function marked(state: State, marks: { [number]: boolean }, actorId: number): ({ [number]: boolean }, boolean)
	local nextMarks = table.clone(marks)
	nextMarks[actorId] = true
	return nextMarks, nextMarks[state.players[1]] == true and nextMarks[state.players[2]] == true
end

local Trade = {}

function Trade.exchange(config: Config)
	local function whole(value: unknown, low: number, high: number): boolean
		return Value.whole(value, low, high) ~= nil
	end
	local function id(value: unknown): string?
		return Value.identifier(value, config.idLimit)
	end
	local function decodeStack(value: unknown): Stack
		local raw = need(Value.record(value, STACK_FIELDS))
		return { itemId = need(id(raw.itemId)), count = need(Value.whole(raw.count, 1, config.maxCount)) }
	end
	local projectOffer = Trust(function(value: unknown): Offer?
		return Read.from(Value.record(value, OFFER_FIELDS), function(raw): Offer
			return {
				coin = need(Value.whole(raw.coin, 0, config.maxCoin)),
				items = need(
					Read.uniqueArrayOf(raw.items, config.maxItems, decodeStack, function(stack: Stack): unknown
						return stack.itemId
					end, false)
				),
			}
		end)
	end)
	local Core = {}
	function Core.offer(value: unknown): Offer?
		return projectOffer(value)
	end

	function Core.empty(tradeId: string, firstUserId: number, secondUserId: number): State?
		if
			id(tradeId) == nil
			or not whole(firstUserId, 1, config.maxUserId)
			or not whole(secondUserId, 1, config.maxUserId)
			or firstUserId == secondUserId
		then
			return nil
		end
		local emptyOffer = Value.freezeDeep({ coin = 0, items = {} })
		return {
			tradeId = tradeId,
			expiresAt = 0,
			players = { firstUserId, secondUserId },
			phase = "open",
			revision = 0,
			offers = { [firstUserId] = emptyOffer, [secondUserId] = emptyOffer },
			locks = {},
			confirms = {},
		}
	end

	function Core.step(state: State, actorId: number, commandValue: unknown): (State?, string?)
		local command = Value.record(commandValue, COMMAND_FIELDS)
		if type(state) ~= "table" or command == nil then
			return nil, "request_invalid"
		end
		if actorId ~= state.players[1] and actorId ~= state.players[2] then
			return nil, "not_participant"
		end
		if not whole(command.revision, 0, config.maxRevision) or command.revision ~= state.revision then
			return nil, "revision_stale"
		end
		local kind = command.kind
		if kind == "cancel" then
			if command.offer ~= nil or state.phase == "settled" or state.phase == "confirmed" then
				return nil, "trade_locked"
			end
			return with(state, "cancelled"), nil
		end
		if state.phase == "cancelled" or state.phase == "settled" or state.phase == "confirmed" then
			return nil, "trade_locked"
		end
		if kind == "offer" then
			local offer = Core.offer(command.offer)
			if offer == nil or state.revision == config.maxRevision then
				return nil, "offer_invalid"
			end
			local nextState = with(state, "open")
			nextState.offers = table.clone(state.offers)
			nextState.offers[actorId] = offer
			nextState.revision += 1
			nextState.locks, nextState.confirms = {}, {}
			return nextState, nil
		end
		if command.offer ~= nil then
			return nil, "request_invalid"
		end
		if kind == "lock" then
			local locks, complete = marked(state, state.locks, actorId)
			local nextState = with(state, if complete then "locked" else state.phase)
			nextState.locks = locks
			return nextState, nil
		end
		if kind == "confirm" then
			if state.phase ~= "locked" then
				return nil, "not_locked"
			end
			local confirms, complete = marked(state, state.confirms, actorId)
			local nextState = with(state, if complete then "confirmed" else state.phase)
			nextState.confirms = confirms
			return nextState, nil
		end
		return nil, "request_invalid"
	end

	function Core.settled(state: State): State?
		return if state.phase == "confirmed" then with(state, "settled") else nil
	end

	return table.freeze(Core)
end

return table.freeze(Trade)
