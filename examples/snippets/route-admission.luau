--!strict

local Identity = require("@play/src/core/identity")

local FIXTURE_PLACE_303 = 303
local FIXTURE_PLACE_304 = 304
local FIXTURE_PLACE_404 = 404
local FIXTURE_UNIVERSE_101 = 101

local function identifier(pattern: string): (unknown) -> string?
	return function(value: unknown): string?
		return if type(value) == "string" and #value <= 20 and string.match(value, pattern) ~= nil then value else nil
	end
end
local config: Identity.RoutingConfig = {
	realms = { side_a = "Side A" },
	structuralId = identifier("^[%w_]+$"),
	namespacedId = identifier("^[%w_]+:[%w_]+$"),
	idLimit = 20,
	refusalLineLimit = 64,
	unroutedStatusLimit = 8,
	unroutedReasonLimit = 32,
	unknownRequestId = "missing",
	invalidBinding = {
		id = "binding_invalid",
		recoverable = false,
		retryable = false,
		holdsAtDoor = true,
		line = "Choose an available route",
	},
}
local session = { sessionId = "session-a", acquisitionId = "acquisition-a", leaseRevision = 1 }
local function request(nowUnix: number)
	return {
		channel = "alpha",
		universeId = FIXTURE_UNIVERSE_101,
		sourcePlaceId = 202,
		requestId = "attempt_1",
		destinationId = "hall:entry",
		character = { characterId = "actor_a", realmId = "side_a", level = 2 },
		requestSession = session,
		heldSession = session,
		selectionAtUnix = 9,
		issuedAtUnix = 10,
		nowUnix = nowUnix,
		attempt = 1,
		resolution = {
			destination = { id = "hall:entry", zoneId = "hall", realm = "Side A" },
			characterId = "actor_a",
			realmId = "side_a",
		},
	}
end
local arrival = {
	channel = "alpha",
	universeId = FIXTURE_UNIVERSE_101,
	placeId = FIXTURE_PLACE_303,
	sourceUniverseId = 101,
	sourcePlaceId = 202,
	destinationId = "hall:entry",
	characterId = "actor_a",
}

local refusals: { Identity.RoutingRefusalRow } = {}
local content = {
	binding = {
		channel = "alpha",
		universeId = FIXTURE_UNIVERSE_101,
		sourcePlaceId = 202,
		places = { { destinationId = "hall:entry", placeId = FIXTURE_PLACE_303 } },
	},
	budget = { targetSeconds = 5, maxAttemptsPerSession = 2 },
	handoff = { freshnessSeconds = 10 },
	refusals = refusals,
	destinations = {
		{
			id = "hall:entry",
			zoneId = "hall",
			realm = "Side A",
			isStarter = true,
			requiresUnlock = false,
			unlockId = "",
			minLevel = 2,
		},
	},
	unroutedChannels = {},
}

local routing = Identity.routing.create(config)
for _, id in routing.REASON_IDS do
	table.insert(refusals, { id = id, recoverable = true, retryable = true, holdsAtDoor = true, line = id })
end
local policy = assert(routing.projectPolicy(content))
local decision = routing.decide(policy, request(11))
local route = assert(decision.route)
assert(decision.outcome == "routed" and route.destinationPlaceId == 303 and route.deadlineAtUnix == 15)
local late = routing.decide(policy, request(16))
assert(late.outcome == "refused" and assert(late.refusal).reason == "target_missed")
assert(routing.accept(policy, arrival).outcome == "accepted")
assert(routing.boundPlaceIds(policy)[1] == 303)

assert(table.isfrozen(policy) and route.carrierExpiresAtUnix == 20 and route.sessionId == "session-a")
content.binding.places[1].placeId = FIXTURE_PLACE_404
assert(policy.placeByDestinationId["hall:entry"] == 303)
arrival.placeId = FIXTURE_PLACE_304
assert(routing.accept(policy, arrival).outcome == "refused")
local fallback = assert(routing.refuse(nil, nil, "unknown", nil).refusal)
assert(fallback.reason == "binding_invalid" and fallback.line == "Choose an available route")
assert(routing.projectPolicy(setmetatable(content, {})) == nil)
