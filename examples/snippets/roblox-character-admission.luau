--!strict

local Admission = require("@play/src/roblox/character-admission")
local Routing = require("@play/src/core/identity/routing")

local FIXTURE_PLACE_303 = 303
local FIXTURE_UNIVERSE_101 = 101

type Profile = { account: number, subject: string, generation: number }

local trace: { string } = {}
local subject: Admission.Subject = { UserId = 41, Name = "player-1", Character = false }
local profile: Profile = { account = 41, subject = "character-1", generation = 7 }
local function did(name: string): (...unknown) -> boolean
	return function(...: unknown): boolean
		table.insert(trace, name)
		return true
	end
end
local function installed(name: string): (...unknown) -> (boolean, string?)
	return function(...: unknown): (boolean, string?)
		table.insert(trace, name)
		return true, nil
	end
end
local function subscribed(...: unknown): () -> ()
	return function() end
end
local policy: Routing.Policy = table.freeze({
	binding = table.freeze({ channel = "alpha", universeId = FIXTURE_UNIVERSE_101, sourcePlaceId = 202, places = {} }),
	budget = { targetSeconds = 5, maxAttemptsPerSession = 2 },
	handoff = { freshnessSeconds = 10 },
	refusals = {},
	destinations = {},
	placeByDestinationId = {},
})
local route: Routing.Route = {
	requestId = "request-1",
	destinationId = "hall:entry",
	zoneId = "hall",
	realm = "Realm A",
	characterId = "character-1",
	realmId = "realm_a",
	universeId = FIXTURE_UNIVERSE_101,
	sourcePlaceId = 202,
	destinationPlaceId = 303,
	sessionId = "session-1",
	acquisitionId = "attempt-1",
	issuedAtUnix = 0,
	deadlineAtUnix = 5,
	carrierExpiresAtUnix = 10,
	attempt = 1,
}
local config: Admission.Config<Profile> = {
	profileFacts = function(model: Profile): Admission.ProfileFacts
		return { userId = model.account, characterId = model.subject, version = model.generation }
	end,
	projectProfile = function(_subject: Admission.Subject, _model: Profile, _name: string?)
		table.insert(trace, "project")
	end,
	sameIdentity = function(left: unknown, right: unknown): boolean
		return left == right
	end,
	leaseFailure = function() end,
	idLimit = 32,
	timingRecordLimit = 500,
	timingOperationLimit = 8,
	timingReasonLimit = 32,
	reclaimReason = "held",
	actorRetryReasons = { busy = true },
	cleanupSeconds = 2,
	retrySeconds = 1,
	renewSeconds = 5,
	leaseSeconds = 20,
}
local dependencies: Admission.Dependencies<Admission.Subject, Profile> = {
	zoneKey = "hall",
	placeId = FIXTURE_PLACE_303,
	sessionId = "session-1",
	routing = {
		projectPolicy = function(_raw: unknown): Routing.Policy?
			return policy
		end,
		accept = function(_policy: unknown, _arrival: unknown): Routing.Decision
			return { outcome = "accepted", route = route }
		end,
	},
	routingContent = {},
	catalog = {},
	clear = did("clear"),
	preflight = did("preflight"),
	refuse = did("refuse"),
	clock = function(): number
		return 0
	end,
	acquisitionId = function(_userId: number, serial: number): string
		return "attempt-" .. serial
	end,
	scheduleLeaseRenewal = function(_seconds: number, _callback: () -> ()) end,
	character = {
		admit = function(_request: unknown): Admission.CharacterOutcome<Profile>
			table.insert(trace, "lease")
			return {
				ok = true,
				profile = profile,
				lease = { revision = 1 },
				context = table.freeze({
					userId = 41,
					characterId = "character-1",
					key = "record:character-1",
					sessionId = "session-1",
					acquisitionId = "attempt-1",
					leaseRevision = 1,
				}),
			}
		end,
		release = function(...: unknown): { read ok: boolean, read reason: string? }
			table.insert(trace, "release")
			return { ok = true }
		end,
	},
	fence = function(_request: unknown): { read ok: boolean }
		return { ok = true }
	end,
	profile = {
		load = function(_context: Admission.Context?): Profile?
			table.insert(trace, "load")
			return profile
		end,
		unload = did("unload"),
		level = function(_context: Admission.Context?): number?
			return 7
		end,
	},
	session = { bind = installed("bind"), release = did("unbind") },
	actor = { admitPlayer = installed("actor"), removePlayer = did("removeActor") },
	body = { admitPlayer = installed("body"), removePlayer = did("removeBody") },
	movement = { admitPlayer = installed("movement"), removePlayer = did("removeMovement") },
	players = {
		present = function(_player: Admission.Subject): boolean
			return true
		end,
		getJoinData = function(_player: Admission.Subject): unknown
			return {}
		end,
		getPlayers = function(): { Admission.Subject }
			return { subject }
		end,
		connectRemoving = subscribed,
		connectAdded = subscribed,
	},
	route = {
		arrive = function(_carrier: unknown, _expectation: unknown): Admission.Route?
			return {
				userId = 41,
				characterId = "character-1",
				destinationId = "hall:entry",
				routeId = "route-1",
				fence = 1,
			}
		end,
	},
	roster = {
		owns = function(_userId: number, _characterId: string): (boolean, unknown)
			return true, {}
		end,
		markDeparted = function(...: unknown): (boolean, unknown)
			return true, {}
		end,
		markLevel = did("level"),
		markPlayed = did("played"),
	},
	receipt = installed("receipt"),
}

local runtime = Admission.start(config, dependencies)
assert(runtime.phase == "character_admission_started")
assert(runtime.isAdmitted(subject))
local departure = assert(runtime.previewDeparture(subject))
assert(departure.characterId == "character-1" and departure.fence == 1)
assert(runtime.cleanup(subject) and not runtime.isAdmitted(subject))
assert(runtime.dispose())

local order = table.concat(trace, ",")
assert(string.find(order, "lease,load,bind,project,actor,body,movement,receipt", 1, true) ~= nil)
assert(string.find(order, "removeMovement,removeBody,removeActor,unbind,unload,level,played,release", 1, true) ~= nil)
assert(runtime.previewDeparture(subject) == nil and runtime.dispose())
