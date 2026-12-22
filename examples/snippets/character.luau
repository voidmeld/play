--!strict

local Character = require("@play/src/core/character")

type Owner = { disposed: boolean, closes: { () -> () } }
type Job = { at: number, run: () -> (), cancelled: boolean }
local root: Owner = { disposed = false, closes = {} }
local now, respawns, context, body = 0, 0, "session-1", "body-1"
local jobs: { Job } = {}
local records: { string } = {}
local notify: ((Character.RespawnHostObservation<string>) -> ())? = nil
local observation: Character.RespawnHostObservation<string> = {
	characterPresent = true,
	engineCharacter = "body-1",
	liveBody = true,
	actorPresent = true,
	alive = true,
	hp = 100,
	zoneId = "hall",
}
local function own(owner: Owner, close: () -> ())
	table.insert(owner.closes, close)
end
local function dispose(owner: Owner)
	if not owner.disposed then
		owner.disposed = true
		for _, close in owner.closes do
			close()
		end
	end
end
local function schedule(delay: number, callback: () -> ()): () -> ()
	local job = { at = now + delay, run = callback, cancelled = false }
	table.insert(jobs, job)
	return function()
		job.cancelled = true
	end
end
local function advance(at: number)
	now = at
	for _, job in table.clone(jobs) do
		if not job.cancelled and job.at <= at then
			job.cancelled = true
			job.run()
		end
	end
end
local deps: Character.RespawnHostDependencies<string, string, string, Owner, string> = {
	owner = root,
	child = function(parent: Owner): Owner
		local child: Owner = { disposed = false, closes = {} }
		own(parent, function()
			dispose(child)
		end)
		return child
	end,
	dispose = dispose,
	own = own,
	clock = function(): number
		return now
	end,
	schedule = schedule,
	spawn = function(callback: () -> ()): () -> ()
		return schedule(0, callback)
	end,
	pollSec = 1,
	observe = function(owner: Owner, _player: string, callback: (Character.RespawnHostObservation<string>) -> ())
		notify = callback
		own(owner, function()
			notify = nil
		end)
		callback(observation)
	end,
	sample = function(): Character.RespawnHostObservation<string>
		return observation
	end,
	stamp = function(): boolean
		return true
	end,
	record = function(_player: string, detail: string)
		table.insert(records, detail)
	end,
	error = function(_player: string, reason: unknown)
		error(reason)
	end,
	characterChanged = function() end,
	rememberBody = function() end,
	nextPending = function(_previous: boolean?, alive: boolean, prior: number?, at: number): number?
		return if alive then nil else prior or at
	end,
	recordDeath = function() end,
	onCancel = function() end,
	onUntrack = function() end,
	canSchedule = function(): boolean
		return true
	end,
	delaySec = function(): number
		return 5
	end,
	automatic = function(): boolean
		return true
	end,
	respawn = function(): boolean
		respawns += 1
		return true
	end,
	ready = function() end,
	isNative = function(): boolean
		return true
	end,
	currentCharacter = function(): string?
		return body
	end,
	observeCharacter = function() end,
	findHumanoid = function(character: string): string?
		return character .. "-humanoid"
	end,
	waitHumanoid = function(character: string): string?
		return character .. "-humanoid"
	end,
	prepareHumanoid = function() end,
	observeDeath = function() end,
	isDead = function(): boolean
		return false
	end,
	engineDeath = function() end,
	context = function(): string?
		return context
	end,
	present = function(): boolean
		return true
	end,
	refreshPending = function() end,
}
local function died()
	observation.alive, observation.hp = false, 0
	assert(notify)(observation)
end
local restored: string? = nil

local host = Character.respawn_host.create(deps)
host.track("player-1")
died()
host.schedulePending("player-1")
assert(host.pendingAt["player-1"] == 0 and respawns == 0)
advance(5)
assert(respawns == 1 and host.pendingAt["player-1"] == nil)
local replaced = host.refresh("player-1", function(): (unknown, string?, string?)
	body = "body-2"
	return true, nil, "hall"
end, function(): boolean
	return body == "body-2"
end, function() end, function(destination: string?)
	restored = destination
end)
assert(replaced and restored == "hall")

assert(records[#records] == "respawned")
died()
host.schedulePending("player-1")
observation.alive, observation.hp = true, 100
assert(notify)(observation)
advance(20)
assert(respawns == 1 and table.find(records, "cancelled:alive") ~= nil)
context = "session-2"
local stale = host.refresh("player-1", function(current: () -> boolean): (unknown, string?, string?)
	context = "session-3"
	return current(), "spawn_cancelled", nil
end, function(): boolean
	return true
end, function() end, function() end)
assert(not stale)
host.dispose()
assert(root.closes[1] ~= nil and host.watchers["player-1"] == nil and notify == nil)
local ok, reason = Character.respawn_host.completeSpawn(function(): (unknown, string?, string?)
	return false, "spawn_refused", nil
end, function(): boolean
	return true
end, function(): boolean
	return true
end, function() end, function() end)
assert(not ok and reason == "spawn_refused")
