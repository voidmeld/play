--!strict

export type Rates = { [number]: { since: number, count: number } }

local function create(rates: Rates, clock: () -> number, windowSec: number, limit: number): (userId: number) -> boolean
	return function(userId: number): boolean
		local now = clock()
		local previous = rates[userId]
		if previous == nil or now - previous.since >= windowSec then
			rates[userId] = { since = now, count = 1 }
			return true
		end
		if previous.count >= limit then
			return false
		end
		previous.count += 1
		return true
	end
end

return table.freeze({ create = create })
