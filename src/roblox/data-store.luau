--!strict

export type RetryPolicy = { attempts: number, baseDelay: number, maxDelay: number }

local DataStore = {}

function DataStore.hashMaps<S, M>(resolve: ("MemoryStoreService") -> S & { read GetHashMap: (S, string) -> M }): (string) -> M
	return function(name: string): M
		assert(name ~= "", "expected a map name")
		local service = resolve("MemoryStoreService")
		return service:GetHashMap(name)
	end
end

function DataStore.firstKey(maxPages: number, first: () -> string?, advance: () -> boolean): string?
	assert(maxPages > 0 and maxPages % 1 == 0, "expected a positive page limit")
	for page = 1, maxPages do
		local key = first()
		if key ~= nil or page == maxPages or not advance() then
			return key
		end
	end
	return nil
end

function DataStore.retryPolicy(policy: RetryPolicy)
	local function delay(attempt: number, jitter: number): number
		return math.min(policy.baseDelay * 2 ^ attempt, policy.maxDelay) * jitter
	end
	local function run<T>(op: () -> (boolean, T), sleep: (number) -> (), jitter: () -> number): (boolean, T)
		local ok, result = op()
		local attempt = 0
		while not ok and attempt < policy.attempts - 1 do
			sleep(delay(attempt, jitter()))
			attempt += 1
			ok, result = op()
		end
		return ok, result
	end
	return table.freeze({ delay = delay, run = run })
end

return table.freeze(DataStore)
