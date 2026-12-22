--!strict

local Codec = require("../../src/kernel/codec")
local DataStore = require("../../src/roblox/data-store")
local Persistence = require("../../src/core/persistence")
local PortStore = require("../../src/roblox/persistence/store")
local ProfileStore = require("../../src/roblox/profile-store")
local Result = require("../../src/kernel/result")
local Sessions = require("../../src/roblox/profile-sessions")
local Value = require("../../src/kernel/value")

type Profile = { name: string, coins: number, revision: number }
type Timer = { at: number, run: () -> (), live: boolean }

local now = 0
local timers: { Timer } = {}
local function clock(): number
	return now
end
local function schedule(seconds: number, run: () -> ()): () -> ()
	local timer: Timer = { at = now + seconds, run = run, live = true }
	table.insert(timers, timer)
	return function()
		timer.live = false
	end
end
local function advance(seconds: number)
	local target = now + seconds
	while true do
		local due: Timer? = nil
		for _, timer in timers do
			if timer.live and timer.at <= target and (due == nil or timer.at < due.at) then
				due = timer
			end
		end
		if due == nil then
			break
		end
		due.live = false
		now = due.at
		due.run()
	end
	now = target
end
local function owner(): Sessions.Owner
	local cleanups: { [number]: () -> () } = {}
	local count = 0
	local self: Sessions.Owner
	self = {
		own = function(cleanup: () -> ()): () -> ()
			count += 1
			local id = count
			cleanups[id] = cleanup
			return function()
				if cleanups[id] ~= nil then
					cleanups[id] = nil
					cleanup()
				end
			end
		end,
		createChild = function(): Sessions.Owner
			local child = owner()
			self.own(child.dispose)
			return child
		end,
		dispose = function()
			for id, cleanup in cleanups do
				cleanups[id] = nil
				cleanup()
			end
		end,
		size = function(): number
			local total = 0
			for _ in cleanups do
				total += 1
			end
			return total
		end,
	}
	return self
end

local retry = DataStore.retryPolicy({ attempts = 1, baseDelay = 0, maxDelay = 0 })
local host = Persistence.store_host.create({
	clock = clock,
	maxKeyBytes = 128,
	maxAttempts = 1,
	backoff = retry.delay,
	retry = retry.run,
	warning = function() end,
})
local values: { [string]: unknown } = {}
local loseReplyIn = 0
local backend = host.memory({
	name = "profiles",
	get = function(key: string): unknown
		return values[key]
	end,
	set = function(key: string, value: unknown)
		values[key] = value
	end,
	update = function(key: string, transform: (unknown) -> unknown): unknown
		local value = transform(values[key])
		if value ~= nil then
			values[key] = value
		end
		return value
	end,
}, {
	fault = function(): string?
		if loseReplyIn > 0 then
			loseReplyIn -= 1
			if loseReplyIn == 0 then
				return "store_failure"
			end
		end
		return nil
	end,
}, function()
	return nil
end)
local store = PortStore.new(backend)

local migrate = Codec.migrations({
	version = 2,
	steps = {
		[1] = function(row: Value.Raw): (unknown, string?)
			row.coins = row.gold
			row.gold = nil
			return row, nil
		end,
	},
	normalize = function(_version: number, row: Value.Raw): (unknown, string?)
		if type(row.revision) ~= "number" then
			row.revision = 0
		end
		return row, nil
	end,
})

local function profiles(sessionId: string)
	return ProfileStore.create({
		store = store,
		owner = owner(),
		sessionId = sessionId,
		keyFor = function(subjectId: string): string
			return "profile:" .. subjectId
		end,
		clock = clock,
		schedule = schedule,
		spawn = function(run: () -> ()): () -> ()
			run()
			return function() end
		end,
		wait = function()
			advance(0.25)
		end,
		leaseSeconds = 30,
		renewalSeconds = 10,
		retrySeconds = 1,
		drainSeconds = 5,
		schema = {
			version = 2,
			migrate = migrate,
			import = function(_subjectId: string, stored: unknown): (ProfileStore.Imported?, string?)
				local row = Value.raw(stored)
				if row == nil or row.legacy ~= true then
					return nil, "not_a_legacy_save"
				end
				local data = { schemaVersion = row.schemaVersion, name = row.name, gold = row.gold }
				return { data = data, lock = row.lock }, nil
			end,
			create = function(subjectId: string): Profile
				return { name = subjectId, coins = 0, revision = 0 }
			end,
			decode = function(row: Value.Raw): (Profile?, string?)
				local name, coins, revision =
					row.name, Value.whole(row.coins, 0, 1e9), Value.whole(row.revision, 0, 1e9)
				if type(name) ~= "string" or coins == nil or revision == nil then
					return nil, "profile_invalid"
				end
				return { name = name, coins = coins, revision = revision }, nil
			end,
			encode = function(profile: Profile): unknown
				return { schemaVersion = 2, name = profile.name, coins = profile.coins, revision = profile.revision }
			end,
		},
	})
end

local serverA = profiles("server-a")
local serverB = profiles("server-b")

local loaded = Result.unwrap(serverA.load("player-1"))
assert(loaded.created and loaded.profile.coins == 0)
assert(Result.reason(serverB.load("player-1")) == "session_held")

local paid = serverA.commit("player-1", function(profile: Profile): (Profile?, string?)
	profile.coins += 25
	return profile, nil
end)
assert(paid.outcome == "committed")
local refused = serverA.commit("player-1", function(profile: Profile): (Profile?, string?)
	if profile.coins < 100 then
		return nil, "too_poor"
	end
	return profile, nil
end)
assert(refused.outcome == "rejected" and refused.reason == "too_poor")

advance(10)
local envelope = assert(Value.raw(values["profile:player-1"]))
local lock = assert(Value.raw(envelope.lock))
assert(lock.sessionId == "server-a" and lock.lockExpiry == 40)

local names = Persistence.indexed_write.configure({
	store = store,
	intentKey = function(recordKey: string): string
		return "intent:" .. recordKey
	end,
	maxIndexes = 4,
	maxIdBytes = 64,
	maxHistory = 8,
})
local function holdsFirst(): boolean
	return serverA.holdsLock("player-1")
end
local function rename(id: string, revision: number, from: string?, to: string): Persistence.IndexedWriteTransaction
	return {
		id = id,
		owner = "player-1",
		recordKey = "card:player-1",
		found = from ~= nil,
		expected = if from ~= nil then { name = from, revision = revision } else nil,
		desired = { name = to, revision = revision + 1 },
		set = { { key = "name:" .. to, value = "player-1" } },
		clear = if from ~= nil then { "name:" .. from } else nil,
	}
end
assert(names.commit(rename("rename-1", 0, nil, "ash"), holdsFirst).ok)

loseReplyIn = 3
local stranded = names.commit(rename("rename-2", 1, "ash", "birch"), holdsFirst)
assert(not stranded.ok and stranded.pending)
assert(Result.unwrap(names.pending("card:player-1")) == "rename-2")
local visible = assert(Result.unwrap(names.lookup("name:ash")))
assert(visible.owner == "player-1")
assert(Result.unwrap(names.lookup("name:birch")) == nil)

local mended = names.repair("card:player-1", holdsFirst)
assert(mended.ok and mended.repaired and mended.outcome == "committed")
assert(Result.unwrap(names.lookup("name:ash")) == nil)
assert(assert(Result.unwrap(names.lookup("name:birch"))).value == "player-1")
local replay = names.commit(rename("rename-2", 1, "ash", "birch"), holdsFirst)
assert(replay.ok and replay.replayed)

assert(Result.unwrap(serverA.load("player-2")).created)
local function holdsSecond(): boolean
	return serverA.holdsLock("player-2")
end
local function claim(id: string): Persistence.IndexedWriteTransaction
	return {
		id = id,
		owner = "player-2",
		recordKey = "card:player-2",
		found = false,
		expected = nil,
		desired = { name = "birch", revision = 1 },
		set = { { key = "name:birch", value = "player-2" } },
	}
end
local taken = names.commit(claim("claim-1"), holdsSecond)
assert(not taken.ok and taken.reason == "index_taken" and not taken.pending)
assert(Result.unwrap(names.record("card:player-2")) == nil)

local removed = names.commit({
	id = "remove-1",
	owner = "player-1",
	recordKey = "card:player-1",
	found = true,
	expected = { name = "birch", revision = 2 },
	desired = nil,
	clear = { "name:birch" },
}, holdsFirst)
assert(removed.ok and removed.record == nil)
assert(Persistence.indexed_write.deleted(values["card:player-1"]))
assert(Result.unwrap(names.record("card:player-1")) == nil)
assert(names.commit(claim("claim-2"), holdsSecond).ok)
assert(assert(Result.unwrap(names.lookup("name:birch"))).owner == "player-2")

local lapsed = names.commit(rename("rename-3", 0, nil, "cedar"), function(): boolean
	return false
end)
assert(not lapsed.ok and lapsed.reason == "fence_lost")

local drained = serverA.drain()
assert(drained["player-1"].ok and drained["player-2"].ok)
assert(Result.reason(serverA.load("player-9")) == "draining")
local moved = Result.unwrap(serverB.load("player-1"))
assert(not moved.created and moved.profile.coins == 25)
assert(serverB.release("player-1").ok)

values["profile:player-3"] = {
	legacy = true,
	schemaVersion = 1,
	name = "player-3",
	gold = 12,
	lock = { sessionId = "old-server", lockExpiry = now + 20 },
}
local heldByOld = serverB.load("player-3")
assert(not heldByOld.ok and heldByOld.reason == "session_held" and heldByOld.detail == "old-server")
advance(20)
local upgraded = Result.unwrap(serverB.load("player-3"))
assert(upgraded.imported and upgraded.migratedFrom == 1 and upgraded.profile.coins == 12 and upgraded.revision == 1)
values["profile:player-4"] = { name = "player-4" }
local foreign = serverB.load("player-4")
assert(not foreign.ok and foreign.reason == "import_refused" and foreign.detail == "not_a_legacy_save")
assert(serverB.drain()["player-3"].ok)
serverA.dispose()
serverB.dispose()

print(
	"Persistence: locked load, commits, renewal, a fenced and repaired rename, a delete, drain, import and migration passed"
)
