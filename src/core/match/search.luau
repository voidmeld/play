--!strict
--!native

export type Ticket = { id: string, userId: number, rating: number, createdAt: number, expiresAt: number }
export type Config<Entry> = {
	maximumCandidates: number,
	initialWindow: number,
	step: number,
	interval: number,
	unrestrictedAfter: number,
	ticket: (entry: Entry) -> Ticket,
	samePool: (a: Entry, b: Entry) -> boolean,
}

local Search = {}

local function whole(n: number, minimum: number)
	assert(n >= minimum and n < math.huge and n % 1 == 0, "invalid search limit")
end

local function active(ticket: Ticket, at: number): boolean
	return at >= ticket.createdAt and at < ticket.expiresAt
end

local function better(origin: Ticket, a: Ticket, b: Ticket): boolean
	local left, right = math.abs(origin.rating - a.rating), math.abs(origin.rating - b.rating)
	if left ~= right then
		return left < right
	end
	if a.createdAt ~= b.createdAt then
		return a.createdAt < b.createdAt
	end
	if a.userId ~= b.userId then
		return a.userId < b.userId
	end
	return a.id < b.id
end

function Search.rules<Entry>(config: Config<Entry>)
	whole(config.maximumCandidates, 1)
	whole(config.initialWindow, 0)
	whole(config.step, 0)
	whole(config.interval, 1)
	whole(config.unrestrictedAfter, 0)

	local function window(waited: number): number
		if waited >= config.unrestrictedAfter then
			return math.huge
		end
		return config.initialWindow + config.step * math.floor(math.max(0, waited) / config.interval)
	end

	local function accepts(a: Ticket, b: Ticket, at: number): boolean
		return a.userId ~= b.userId
			and a.id ~= b.id
			and active(a, at)
			and active(b, at)
			and math.abs(a.rating - b.rating) <= window(at - math.min(a.createdAt, b.createdAt))
	end

	local function compatible(a: Entry, b: Entry, at: number): boolean
		return accepts(config.ticket(a), config.ticket(b), at) and config.samePool(a, b)
	end

	local function choose(origin: Entry, candidates: { Entry }, at: number, excluded: { [number]: boolean }): Entry?
		assert(#candidates <= config.maximumCandidates, "search page too large")
		local a = config.ticket(origin)
		local selected: Entry? = nil
		local best: Ticket? = nil
		for _, candidate in candidates do
			local b = config.ticket(candidate)
			if
				not excluded[b.userId]
				and accepts(a, b, at)
				and config.samePool(origin, candidate)
				and (not best or better(a, b, best))
			then
				best = b
				selected = candidate
			end
		end
		return selected
	end

	return table.freeze({
		active = function(entry: Entry, at: number): boolean
			return active(config.ticket(entry), at)
		end,
		window = window,
		compatible = compatible,
		choose = choose,
	})
end

return table.freeze(Search)
