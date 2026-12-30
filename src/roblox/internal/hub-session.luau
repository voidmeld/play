--!strict

export type Item = { itemId: string, label: string, count: number }
export type Label = { read label: string }
export type Stack = { itemId: string, count: number }

local HubSession = {}

function HubSession.stacks(stacks: { Stack }, itemFor: (string) -> Label?, unknownItem: string?): { Item }
	local rows: { Item } = {}
	for _, stack in stacks do
		local item = itemFor(stack.itemId)
		table.insert(rows, {
			itemId = stack.itemId,
			count = stack.count,
			label = if item ~= nil then item.label else unknownItem or stack.itemId,
		})
	end
	return rows
end

function HubSession.owned<P>(
	userId: number,
	profile: P,
	inventory: { [string]: number },
	itemFor: (string) -> Label?,
	tradeable: (number, P, string, number) -> boolean,
	unbound: ((P, string) -> number)?
): { Item }
	local rows: { Item } = {}
	for itemId, count in inventory do
		local item = itemFor(itemId)
		if item ~= nil and tradeable(userId, profile, itemId, 1) then
			table.insert(rows, {
				itemId = itemId,
				count = if unbound ~= nil then math.min(count, unbound(profile, itemId)) else count,
				label = item.label,
			})
		end
	end
	table.sort(rows, function(left: Item, right: Item): boolean
		return left.itemId < right.itemId
	end)
	return rows
end

return table.freeze(HubSession)
