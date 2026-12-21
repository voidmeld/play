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

local writes = Persistence.indexed_write.configure({
	store = store,
	intentKey = function(recordKey: string): string
		return "intent:" .. recordKey
	end,
	maxIndexes = 4,
	maxIdBytes = 64,
})
local outcome = writes.commit({
	id = "rename-1",
	owner = "player-1",
	recordKey = "card:player-1",
	found = false,
	expected = nil,
	desired = { name = "ash", revision = 1 },
	set = { { key = "name:ash", value = "player-1" } },
})
assert(outcome.ok and not outcome.replayed)
assert(writes.repair("card:player-1").repaired == false)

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
})
assert(replay.ok and replay.replayed)
