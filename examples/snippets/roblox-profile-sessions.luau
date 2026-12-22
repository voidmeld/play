--!strict

local Engine = require("../../tools/fixtures/engine")
local Roblox = require("@verify/src/roblox")
local Sessions = require("@play/src/roblox/profile-sessions")

type Profile = { coin: number }
type Host = { profile: Profile, stored: Profile?, writes: number, releases: number, released: boolean }

local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
local clock = Engine.clock(environment)
local owner = Engine.owner(environment)
local host: Host = { profile = { coin = 1 }, stored = nil, writes = 0, releases = 0, released = false }

local function report(_kind: string, _key: string, _reason: string?) end

local function jitter(): number
	return 0
end

local function keyFor(key: string): string
	return key
end

local function same(left: string, right: string): boolean
	return left == right
end

local function write(
	profile: Profile,
	_key: string,
	expiresAt: number,
	current: () -> boolean,
	release: boolean,
	_generation: number
): Sessions.Outcome
	assert(current())
	host.writes += 1
	host.releases += if release then 1 else 0
	host.stored = table.clone(profile)
	return { ok = true, expiresAt = expiresAt + 10 }
end

local function profile(): Profile?
	return host.profile
end

local function onReleased()
	host.released = true
end

local dependencies: Sessions.Dependencies<string, Profile> = {
	clock = clock.clock,
	schedule = clock.schedule,
	report = report,
	renewalDelay = 5,
	retryDelay = 1,
	drainBudget = 3,
	jitter = jitter,
	jitterFraction = 0,
	keyFor = keyFor,
	same = same,
	write = write,
}

local sessions = Sessions.new(owner, dependencies)
sessions.admit("profile-1", 10, profile, onReleased)
local saved = sessions.save("profile-1")
assert(saved.ok and host.writes == 1)
host.profile = { coin = 5 }
assert(sessions.requestSave("profile-1"))
clock.advance(0)
assert(host.writes == 2)
local closed = sessions.unload("profile-1")
assert(closed.ok and host.released and not sessions.isAdmitted("profile-1"))

local stored = assert(host.stored)
assert(stored.coin == 5 and host.writes == 3 and host.releases == 1)
assert(sessions.save("profile-1").reason == "not_admitted")
assert(not sessions.requestSave("profile-1"))
sessions.admit("profile-2", 10, profile, onReleased)
clock.advance(5)
assert(host.writes == 4 and host.releases == 1 and sessions.isAdmitted("profile-2"))
sessions.dispose()
assert(not sessions.isAdmitted("profile-2"))
