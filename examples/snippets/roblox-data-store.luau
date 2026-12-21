--!strict

local DataStore = require("@play/src/roblox/data-store")

type Map = { name: string }
type Service = { opened: { string }, GetHashMap: (Service, string) -> Map }

local service: Service = {
	opened = {},
	GetHashMap = function(self: Service, name: string): Map
		table.insert(self.opened, name)
		return { name = name }
	end,
}
local function resolve(_name: "MemoryStoreService"): Service
	return service
end
local pages: { { string } } = { {}, {}, { "receipt-9" } }
local page = 1
local function first(): string?
	return pages[page][1]
end
local function advance(): boolean
	page += 1
	return pages[page] ~= nil
end
local writes = 0
local function write(): (boolean, string)
	writes += 1
	return writes == 3, if writes == 3 then "saved" else "throttled"
end
local sleeps: { number } = {}
local function sleep(seconds: number)
	table.insert(sleeps, seconds)
end
local function jitter(): number
	return 1
end

local open = DataStore.hashMaps(resolve)
local leases = open("leases")
assert(leases.name == "leases")
local key = DataStore.firstKey(5, first, advance)
assert(key == "receipt-9")
local retry = DataStore.retryPolicy({ attempts = 4, baseDelay = 0.5, maxDelay = 8 })
local ok, result = retry.run(write, sleep, jitter)
assert(ok and result == "saved")

assert(#service.opened == 1 and page == 3)
assert(writes == 3 and #sleeps == 2 and sleeps[1] == 0.5 and sleeps[2] == 1)
assert(retry.delay(10, 0.5) == 4)
page = 1
assert(DataStore.firstKey(2, first, advance) == nil and page == 2)
