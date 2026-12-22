--!strict

local Engine = require("./engine")
local Result = require("../../src/kernel/result")
local Server = require("./server")
local Value = require("../../src/kernel/value")

local UNLOADED = "Your saved data could not be loaded. Rejoin in a moment."
local TAKEN = "Your saved data is in use on another server. Rejoin in a moment."

local world = Engine.world()

local function part(key: string, name: string): Value.Raw
	local envelope = assert(world.stored(key), key .. " is not stored")
	return assert(Value.raw(envelope[name]), key .. " has no " .. name)
end

local first = world.server("")
local early = first.seat(1)
local a = Server.start(world.DataStoreService, world.HttpService, first.Players, first.game, world.Instance, world.task)
assert(a.profiles.isLoaded("1") and first.kicked(1) == nil)
assert(part("profile:1", "lock").sessionId == "generated-1")
assert(part("profile:1", "data").coins == 0)

local second = world.server("job-b")
local b =
	Server.start(world.DataStoreService, world.HttpService, second.Players, second.game, world.Instance, world.task)

local guest = first.join(2)
assert(a.profiles.isLoaded("2") and a.addCoins(guest, 5))
assert(part("profile:2", "data").coins == 5 and world.uncachedReads() > 0)
assert(not a.addCoins(second.seat(9), 1))

second.join(2)
assert(second.kicked(2) == UNLOADED and not b.profiles.isLoaded("2"))
assert(Result.reason(b.profiles.load("2")) == "session_held")

first.leave(guest)
assert(not a.profiles.isLoaded("2") and part("profile:2", "lock").sessionId == nil)
second.join(2)
assert(second.kicked(2) == nil and part("profile:2", "lock").sessionId == "job-b")
assert(assert(b.profiles.read("2")).coins == 5)

world.slow(true)
local hasty = first.join(3)
first.leave(hasty)
world.slow(false)
world.settle()
assert(not a.profiles.isLoaded("3") and part("profile:3", "lock").sessionId == nil)

world.fail(8)
first.join(4)
world.fail(0)
assert(first.kicked(4) == UNLOADED and not a.profiles.isLoaded("4"))

world.put("probe", "kept")
local cancelled = a.store.update("probe", function(): unknown
	return nil
end)
assert(not cancelled.ok and cancelled.reason == "callback_cancelled")
local absent = a.store.update("absent", function(): unknown
	return nil
end)
assert(not absent.ok and absent.reason == "callback_cancelled")
world.fail(1)
local refused = a.store.update("probe", function(): unknown
	return "lost"
end)
assert(not refused.ok and refused.reason == "store_failure")
world.fail(1)
local unread = a.store.read("probe")
assert(not unread.ok and unread.reason == "read_failed")
local kept = a.store.read("probe")
assert(kept.ok and kept.value == "kept")

world.tag("profile:1", { 1 }, { region = "eu" })
local revision = assert(a.profiles.revision("1"))
world.advance(40)
assert(a.profiles.revision("1") == revision + 1)
local userIds, metadata = world.tagged("profile:1")
assert(userIds[1] == 1 and metadata.region == "eu")

local taken = assert(world.stored("profile:1"))
taken.lock = { sessionId = "another-server", lockExpiry = os.time() + 500 }
world.put("profile:1", taken)
world.advance(40)
assert(not a.profiles.isLoaded("1") and first.kicked(1) == TAKEN and early.Parent == nil)

first.join(5)
assert(a.profiles.isLoaded("5"))
world.slow(true)
first.join(6)
local waited = world.waits()
first.close()
world.slow(false)
world.settle()
assert(world.waits() > waited)
assert(not a.profiles.isLoaded("5") and part("profile:5", "lock").sessionId == nil)
assert(not a.profiles.isLoaded("6"))
assert(world.stored("profile:6") == nil or part("profile:6", "lock").sessionId == nil)
assert(Result.reason(a.profiles.load("7")) == "draining")
first.join(8)
assert(first.kicked(8) == UNLOADED)

second.join(5)
assert(b.profiles.isLoaded("5") and part("profile:5", "lock").sessionId == "job-b")
second.close()
assert(part("profile:5", "lock").sessionId == nil and part("profile:2", "lock").sessionId == nil)

print(
	"Data store bootstrap: two servers on one store, load, commit, held-lock refusal, release on leave, renewal with key tags, lost lock and shutdown drain passed"
)
