--!strict

local Codec = require("@play/src/kernel/codec")
local Result = require("@play/src/kernel/result")
local Value = require("@play/src/kernel/value")
local ZoneStore = require("@play/src/roblox/zone-store-host")

type Tally = { total: number }
type Add = { read amount: number }

local data: { [string]: unknown } = {}
local clock = { now = 0 }
local function copyTally(raw: unknown): (Tally?, string?)
	local row = Value.record(raw, { total = true }, true)
	local total = if row ~= nil then Value.whole(row.total, 0, 100) else nil
	if total == nil then
		return nil, "tally_invalid"
	end
	return { total = total }, nil
end
local port = {
	read = function(key: string): Result.Result<unknown>
		return Codec.copyData(data[key])
	end,
	update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
		local nextValue = transform(Result.unwrap(Codec.copyData(data[key])))
		if nextValue == nil then
			return Result.fail("callback_cancelled")
		end
		data[key] = nextValue
		return Codec.copyData(nextValue)
	end,
}

local service = ZoneStore.configure<<Tally, Add>>({
	state = {
		copy = copyTally,
		equal = function(left: Tally, right: Tally): boolean
			return left.total == right.total
		end,
	},
	empty = function(): Tally
		return { total = 0 }
	end,
	apply = function(state: Tally, event: Add): (Tally?, string?)
		local total = state.total + event.amount
		if total > 100 then
			return nil, "tally_full"
		end
		return { total = total }, nil
	end,
	idLimit = 128,
	pendingLimit = 32,
	journalLimit = 256,
	flushDelay = 5,
	flushesPerStep = 4,
	maxAttempts = 3,
	backoff = function(failures: number): number
		return math.min(60, 2 ^ failures)
	end,
})
local zones = service.new({
	store = port,
	keyFor = function(zoneId: string, subjectId: string): string
		return zoneId .. ":" .. subjectId
	end,
	clock = function(): number
		return clock.now
	end,
	wait = function(seconds: number)
		clock.now += seconds
	end,
	dropped = function(event: ZoneStore.Dropped<Add>)
		print(event.eventId, event.reason)
	end,
})
assert(zones.load("zone-a", "actor-a").ok)
assert(zones.submit("zone-a", "actor-a", "defeat:17", { amount = 3 }).status == "accepted")
assert(zones.submit("zone-a", "actor-a", "defeat:17", { amount = 3 }).status == "replayed")
clock.now += 5
assert(zones.step() == 1 and zones.committed("zone-a", "actor-a", "defeat:17"))
assert(zones.drain(clock.now + 20).ok)

assert(assert(zones.read("zone-a", "actor-a")).total == 3)
assert(zones.submit("zone-a", "actor-a", "defeat:18", { amount = 1 }).reason == "draining")
