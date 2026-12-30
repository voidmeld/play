--!strict
--!native

local BookState = require("./book-state")
local Value = require("../../../kernel/value")

local demand = BookState.demand

local function hashText(text: string): string
	local first = 2166136261
	local second = 5381
	for index = 1, #text do
		local byte = string.byte(text, index)
		first = bit32.bxor(first, byte)
		first = (first * 16777619) % 4294967296
		second = (second * 33 + byte) % 4294967296
	end
	return string.format("%08x%08x", first, second)
end

local Operations = {}

Operations.VOID_MARK = "voidvoidvoidvoid"

function Operations.check(command: Value.Raw)
	for _, value in command do
		assert(type(value) ~= "table" or Value.dense(value, math.huge, false) ~= nil)
	end
end

function Operations.fingerprint(command: Value.Raw): string
	local parts: { string } = {}
	for key, value in command do
		if type(value) == "table" then
			local items: { string } = {}
			for _, item in assert(Value.dense(value, math.huge, false)) do
				table.insert(items, tostring(item))
			end
			table.sort(items)
			value = table.concat(items, ",")
		end
		table.insert(parts, tostring(key) .. "=" .. tostring(value))
	end
	table.sort(parts)
	return hashText(table.concat(parts, "|"))
end

function Operations.remember(turn: BookState.Turn, mark: string, actorId: number, fenced: boolean)
	local config, state, nowSec = turn.config, turn.state, turn.nowSec
	local settledFor = config.settledRetentionSec
	local retired = if settledFor ~= nil then math.max(settledFor, config.actorWindowSec) else math.huge
	local dropped: { [string]: boolean } = {}
	local size, recent = #state.operationOrder, 0
	for opId, operation in state.operations do
		local age = nowSec - operation.atSec
		if age >= config.operationRetentionSec or (operation.awaiting == false and age >= retired) then
			dropped[opId] = true
			size -= 1
		elseif operation.actorId == actorId and age < config.actorWindowSec then
			recent += 1
		end
	end
	demand(turn, actorId == 0 or recent < config.maxOperationsPerActor, "actor_saturated")
	local room = config.maxOperations + (if fenced then 0 else config.fenceReserve or 0)
	for _, opId in if settledFor ~= nil and size >= room then state.operationOrder else {} do
		local operation = state.operations[opId]
		if operation.awaiting == false and nowSec - operation.atSec >= (settledFor or 0) and not dropped[opId] then
			dropped[opId] = true
			size -= 1
			if size < room then
				break
			end
		end
	end
	demand(turn, size < room, "book_saturated")
	local operations, order = table.clone(state.operations), table.clone(state.operationOrder)
	if size < #order then
		table.clear(order)
		for _, opId in state.operationOrder do
			if dropped[opId] then
				operations[opId] = nil
			else
				table.insert(order, opId)
			end
		end
	end
	operations[turn.opId] = Value.freezeDeep({
		fingerprint = mark,
		atSec = nowSec,
		actorId = actorId,
		awaiting = if settledFor ~= nil then fenced else nil,
	})
	table.insert(order, turn.opId)
	state.operations, state.operationOrder = operations, order
end

return table.freeze(Operations)
