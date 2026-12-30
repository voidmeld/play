--!strict

local Value = require("../../kernel/value")

export type Point = { read x: number, read y: number, read z: number }
export type Stack = { itemId: string, count: number }
export type Goods = { coin: number, items: { Stack } }

local Economy = {}

function Economy.bounds(message: string, ...: number)
	for _, bound in { ... } do
		assert(Value.whole(bound, 1, 9007199254740991) ~= nil, message)
	end
end

function Economy.callable(...: unknown): boolean
	for index = 1, select("#", ...) do
		if type((select(index, ...))) ~= "function" then
			return false
		end
	end
	return true
end

function Economy.actor<S>(identify: (S) -> unknown, subject: S, maxUserId: number): number?
	local ok, userId = pcall(identify, subject)
	return if ok then Value.whole(userId, 1, maxUserId) else nil
end

function Economy.within(first: Point, second: Point, reach: number): boolean
	local dx, dy, dz = first.x - second.x, first.y - second.y, first.z - second.z
	return dx * dx + dy * dy + dz * dz <= reach * reach
end

function Economy.sameGoods(left: Goods, right: Goods): boolean
	if left.coin ~= right.coin or #left.items ~= #right.items then
		return false
	end
	for index, stack in left.items do
		local other = right.items[index]
		if stack.itemId ~= other.itemId or stack.count ~= other.count then
			return false
		end
	end
	return true
end

return table.freeze(Economy)
