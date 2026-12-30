--!strict

local Lease = require("../../src/core/identity/character-lease")
local Routing = require("../../src/core/identity/routing")
local Sessions = require("../../src/core/persistence/profile-session")

local LIMIT = 64
local UNIVERSE = 101
local SOURCE_PLACE = 202
local DESTINATION_PLACE = 303

local lease: Lease.Config = {
	schemaVersion = 1,
	maxRevision = 10000,
	maxTime = 10000,
	maxFence = 10000,
	characterIdLimit = LIMIT,
	zoneIdLimit = LIMIT,
	sessionIdLimit = LIMIT,
	acquisitionIdLimit = LIMIT,
	operationIdLimit = LIMIT,
	fingerprintLimit = 128,
	migrate = function(value: unknown): unknown
		return value
	end,
}

local session: Sessions.Config = {
	leaseSeconds = 20,
	renewBeforeSeconds = 5,
	coalesceSeconds = 2,
	shutdownSeconds = 5,
	ordinaryReason = "ordinary",
	immediateReasons = { payload = true },
}

local function identifier(pattern: string): (unknown) -> string?
	return function(value: unknown): string?
		return if type(value) == "string" and string.match(value, pattern) ~= nil then value else nil
	end
end

local invalidBinding =
	{ id = "binding_invalid", recoverable = false, retryable = false, holdsAtDoor = true, line = "Choose another door" }
local routing = Routing.create({
	realms = { red = "Red", green = "Green", blue = "Blue" },
	structuralId = identifier("^[a-z][a-z0-9_]*$"),
	namespacedId = identifier("^[a-z]+%.[a-z]+$"),
	idLimit = LIMIT,
	refusalLineLimit = LIMIT,
	unroutedStatusLimit = 8,
	unroutedReasonLimit = 32,
	unknownRequestId = "missing",
	invalidBinding = invalidBinding,
})

local function policy(destinationId: string, zoneId: string): Routing.Policy
	local refusals: { Routing.RefusalRow } = {}
	for _, id in routing.REASON_IDS do
		table.insert(refusals, { id = id, recoverable = true, retryable = true, holdsAtDoor = true, line = id })
	end
	return assert(routing.projectPolicy({
		binding = {
			channel = "main",
			universeId = UNIVERSE,
			sourcePlaceId = SOURCE_PLACE,
			places = { { destinationId = destinationId, placeId = DESTINATION_PLACE } },
		},
		budget = { targetSeconds = 30, maxAttemptsPerSession = 3 },
		handoff = { freshnessSeconds = 60 },
		refusals = refusals,
		destinations = {
			{
				id = destinationId,
				zoneId = zoneId,
				realm = "Red",
				isStarter = true,
				requiresUnlock = false,
				unlockId = "",
				minLevel = 1,
			},
		},
		unroutedChannels = {},
	}))
end

return table.freeze({ lease = lease, session = session, routing = routing, policy = policy })
