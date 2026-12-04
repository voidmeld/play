--!strict

local Engagement = {}

export type Policy<T> = {
	side: (T) -> string,
	eligible: (T, T) -> boolean,
	resolve: (T, T) -> (),
}

function Engagement.step<T>(groups: { T }, policy: Policy<T>): number
	local matched: { [number]: boolean } = {}
	local pairsFound: { { T } } = {}
	for index, left in groups do
		if matched[index] then
			continue
		end
		for other = index + 1, #groups do
			local right = groups[other]
			if not matched[other] and policy.side(left) ~= policy.side(right) and policy.eligible(left, right) then
				matched[other] = true
				table.insert(pairsFound, { left, right })
				break
			end
		end
	end
	for _, pair in pairsFound do
		policy.resolve(pair[1], pair[2])
	end
	return #pairsFound
end

return table.freeze(Engagement)
