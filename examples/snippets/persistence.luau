--!strict

local Persistence = require("@play/src/core/persistence")
local Result = require("@play/src/kernel/result")

local values: { [string]: unknown } = {}
local store: Persistence.IndexedWriteStore = {
	read = function(key: string)
		return Result.ok(values[key])
	end,
	update = function(key: string, transform: (unknown) -> unknown)
		local nextValue = transform(values[key])
		if nextValue == nil then
			return Result.fail("callback_cancelled")
		end
		values[key] = nextValue
		return Result.ok(nextValue)
	end,
}
local lockedUntil = math.huge
local function holdsLock(): boolean
	return os.time() < lockedUntil
end

local writes = Persistence.indexed_write.configure({
	store = store,
	intentKey = function(recordKey: string): string
		return "intent:" .. recordKey
	end,
	maxIndexes = 4,
	maxIdBytes = 64,
	maxHistory = 8,
})
local outcome = writes.commit({
	id = "rename-1",
	owner = "player-1",
	recordKey = "card:player-1",
	found = false,
	expected = nil,
	desired = { name = "ash", revision = 1 },
	set = { { key = "name:ash", value = "player-1" } },
}, holdsLock)
assert(outcome.ok and not outcome.replayed)

assert(writes.repair("card:player-1", holdsLock).repaired == false)
local holder = assert(Result.unwrap(writes.lookup("name:ash")))
assert(holder.owner == "player-1" and holder.value == "player-1")
local replay = writes.commit({
	id = "rename-1",
	owner = "player-1",
	recordKey = "card:player-1",
	found = false,
	expected = nil,
	desired = { name = "ash", revision = 1 },
	set = { { key = "name:ash", value = "player-1" } },
}, holdsLock)
assert(replay.ok and replay.replayed)

local removed = writes.commit({
	id = "remove-1",
	owner = "player-1",
	recordKey = "card:player-1",
	found = true,
	expected = { name = "ash", revision = 1 },
	desired = nil,
	clear = { "name:ash" },
}, holdsLock)
assert(removed.ok and Result.unwrap(writes.record("card:player-1")) == nil)
assert(Persistence.indexed_write.deleted(values["card:player-1"]))

lockedUntil = 0
local lapsed = writes.commit({
	id = "rename-2",
	owner = "player-1",
	recordKey = "card:player-1",
	found = false,
	expected = nil,
	desired = { name = "birch", revision = 1 },
}, holdsLock)
assert(not lapsed.ok and lapsed.reason == "fence_lost")
