--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Policies = require("./internal/routing-policy")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Trust = require("../internal/trust")
local Value = require("../../kernel/value")

export type DestinationProjection = Policies.DestinationProjection

export type PlaceBinding = Policies.PlaceBinding

export type Binding = Policies.Binding

export type Budget = Policies.Budget

export type RefusalRow = Policies.RefusalRow

export type Handoff = Policies.Handoff

export type Policy = Policies.Policy

export type Session = {
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}

export type Character = {
	read characterId: string,
	read realmId: string,
	read level: number,
}

export type Request = {
	read channel: string,
	read universeId: number,
	read sourcePlaceId: number,
	read requestId: string,
	read destinationId: string,
	read character: Character,
	read requestSession: Session,
	read heldSession: Session,
	read selectionAtUnix: number,
	read issuedAtUnix: number,
	read nowUnix: number,
	read attempt: number,
	read resolution: unknown,
}

export type Route = {
	read requestId: string,
	read destinationId: string,
	read zoneId: string,
	read realm: string,
	read characterId: string,
	read realmId: string,
	read universeId: number,
	read sourcePlaceId: number,
	read destinationPlaceId: number,
	read sessionId: string,
	read acquisitionId: string,
	read issuedAtUnix: number,
	read deadlineAtUnix: number,
	read carrierExpiresAtUnix: number,
	read attempt: number,
}

export type Refusal = {
	read requestId: string,
	read reason: string,
	read recoverable: boolean,
	read retryable: boolean,
	read holdsAtDoor: boolean,
	read attempt: number,
	read line: string,
}

export type Decision = {
	read outcome: string,
	read route: Route?,
	read refusal: Refusal?,
}

export type Arrival = {
	read channel: string,
	read universeId: number,
	read placeId: number,
	read sourceUniverseId: number,
	read sourcePlaceId: number,
	read destinationId: string,
	read characterId: string,
}

export type Config = Policies.Config
export type API = {
	read projectPolicy: (unknown) -> Policy?,
	read refuse: (unknown, unknown, unknown, unknown) -> Decision,
	read decide: (unknown, unknown) -> Decision,
	read accept: (unknown, unknown) -> Decision,
	read boundPlaceIds: (unknown) -> { number },
	read REASON_IDS: { string },
	read REALMS: { [string]: string },
}

local function create(config: Config): API
	config = table.freeze(table.clone(config))
	for _, limit in { config.idLimit, config.refusalLineLimit, config.unroutedStatusLimit, config.unroutedReasonLimit } do
		assert(limit >= 1 and limit < math.huge and limit % 1 == 0, "invalid routing text limit")
	end
	assert(
		#config.unknownRequestId > 0 and #config.unknownRequestId <= config.idLimit,
		"invalid unknown request identity"
	)
	assert(
		config.invalidBinding.id == "binding_invalid"
			and #config.invalidBinding.line > 0
			and #config.invalidBinding.line <= config.refusalLineLimit,
		"invalid binding refusal"
	)

	local UNKNOWN_REQUEST_ID = config.unknownRequestId

	local REASON_IDS: { string } = {
		"channel_unrouted",
		"binding_invalid",
		"intent_malformed",
		"attempts_exhausted",
		"intent_stale",
		"target_missed",
		"session_split",
		"destination_unknown",
		"destination_unbound",
		"destination_locked",
		"realm_mismatch",
		"below_min_level",
		"handoff_refused",
		"travel_paused",
		"released_recoverable",
	}

	local BINDING_INVALID = table.freeze(table.clone(config.invalidBinding))

	local SESSION_FIELDS: { [string]: boolean } = Fields.set("sessionId", "acquisitionId", "leaseRevision")
	local CHARACTER_FIELDS: { [string]: boolean } = Fields.set("characterId", "realmId", "level")
	local REQUEST_FIELDS: { [string]: boolean } = Fields.set(
		"channel",
		"universeId",
		"sourcePlaceId",
		"requestId",
		"destinationId",
		"character",
		"requestSession",
		"heldSession",
		"selectionAtUnix",
		"issuedAtUnix",
		"nowUnix",
		"attempt",
		"resolution"
	)

	local ARRIVAL_FIELDS: { [string]: boolean } = Fields.set(
		"channel",
		"universeId",
		"placeId",
		"sourceUniverseId",
		"sourcePlaceId",
		"destinationId",
		"characterId"
	)

	local REALMS = table.freeze(table.clone(config.realms))

	local need, text = Read.need, Value.opaque
	local plainRaw, record, whole = Policies.plainRaw, Policies.record, Policies.whole
	local structuralId, namespacedId = config.structuralId, config.namespacedId

	local function sessionOf(value: unknown): Session?
		return record(value, SESSION_FIELDS, function(raw): Session
			return {
				sessionId = need(text(raw.sessionId, config.idLimit)),
				acquisitionId = need(text(raw.acquisitionId, config.idLimit)),
				leaseRevision = need(whole(raw.leaseRevision, 1)),
			}
		end)
	end

	local function sameSession(left: Session, right: Session): boolean
		return left.sessionId == right.sessionId
			and left.acquisitionId == right.acquisitionId
			and left.leaseRevision == right.leaseRevision
	end

	local function characterOf(value: unknown): Character?
		return record(value, CHARACTER_FIELDS, function(raw): Character
			local realmId = need(Shape.string(raw.realmId))
			Read.check(REALMS[realmId] ~= nil)
			return {
				characterId = need(text(raw.characterId, config.idLimit)),
				realmId = realmId,
				level = need(whole(raw.level, 1)),
			}
		end)
	end

	local policies = Policies.create(config, REASON_IDS)
	local policyOf, admit = Trust(policies.read)

	local Routing = {}

	function Routing.projectPolicy(source: unknown): Policy?
		local policy = policies.project(source)
		return if policy ~= nil and Codec.equalData(policy, policies.read(policy)) then admit(policy) else policy
	end

	local function refused(policy: Policy?, requestId: unknown, reason: string, attempt: unknown): Decision
		local row = if policy ~= nil then policy.refusals[reason] or BINDING_INVALID else BINDING_INVALID
		return table.freeze({
			outcome = "refused",
			route = nil,
			refusal = table.freeze({
				requestId = text(requestId, config.idLimit) or UNKNOWN_REQUEST_ID,
				reason = row.id,
				recoverable = row.recoverable,
				retryable = row.retryable,
				holdsAtDoor = row.holdsAtDoor,
				attempt = whole(attempt, 1) or 1,
				line = row.line,
			}),
		})
	end

	function Routing.refuse(policy: unknown, requestId: unknown, reason: unknown, attempt: unknown): Decision
		local resolved = if policy ~= nil then policyOf(policy) else nil
		if type(reason) ~= "string" or (policy ~= nil and resolved == nil) or table.find(REASON_IDS, reason) == nil then
			return refused(nil, requestId, "binding_invalid", attempt)
		end
		return refused(resolved, requestId, reason, attempt)
	end

	local function classifyUnroutable(policy: Policy, request: Request): string
		local destination = policy.destinations[request.destinationId]
		if destination == nil then
			return "destination_unknown"
		end
		if destination.isStarter and destination.realm ~= REALMS[request.character.realmId] then
			return "realm_mismatch"
		end
		if request.character.level < destination.minLevel then
			return "below_min_level"
		end
		if destination.requiresUnlock then
			return "destination_locked"
		end
		return "destination_unknown"
	end

	local function requestOf(value: unknown): Request?
		return Read.from(Value.record(value, REQUEST_FIELDS), function(raw): Request
			Read.check(raw.channel ~= nil and raw.destinationId ~= nil)
			return {
				channel = need(structuralId(raw.channel)),
				universeId = need(whole(raw.universeId, 1)),
				sourcePlaceId = need(whole(raw.sourcePlaceId, 1)),
				requestId = need(text(raw.requestId, config.idLimit)),
				destinationId = need(namespacedId(raw.destinationId)),
				character = need(characterOf(raw.character)),
				requestSession = need(sessionOf(raw.requestSession)),
				heldSession = need(sessionOf(raw.heldSession)),
				selectionAtUnix = need(whole(raw.selectionAtUnix, 0)),
				issuedAtUnix = need(whole(raw.issuedAtUnix, 0)),
				nowUnix = need(whole(raw.nowUnix, 0)),
				attempt = need(whole(raw.attempt, 1)),
				resolution = raw.resolution,
			}
		end)
	end

	local function requestIdOf(request: unknown): unknown
		local raw = plainRaw(request)
		return if raw ~= nil then raw.requestId else nil
	end

	function Routing.decide(policy: unknown, request: unknown): Decision
		local resolved = policyOf(policy)
		if resolved == nil then
			return refused(nil, requestIdOf(request), "binding_invalid", nil)
		end
		local fields = requestOf(request)
		if fields == nil then
			return refused(resolved, requestIdOf(request), "intent_malformed", nil)
		end
		local function refuse(reason: string): Decision
			return refused(resolved, fields.requestId, reason, fields.attempt)
		end
		local binding = resolved.binding
		if
			fields.channel ~= binding.channel
			or fields.universeId ~= binding.universeId
			or fields.sourcePlaceId ~= binding.sourcePlaceId
		then
			return refuse("channel_unrouted")
		end
		if fields.attempt > resolved.budget.maxAttemptsPerSession then
			return refuse("attempts_exhausted")
		end
		if fields.nowUnix < fields.issuedAtUnix or fields.issuedAtUnix < fields.selectionAtUnix then
			return refuse("intent_stale")
		end
		local deadlineAtUnix = fields.issuedAtUnix + resolved.budget.targetSeconds
		if fields.nowUnix > deadlineAtUnix then
			return refuse("target_missed")
		end
		if not sameSession(fields.requestSession, fields.heldSession) then
			return refuse("session_split")
		end
		if fields.resolution == nil then
			return refuse(classifyUnroutable(resolved, fields))
		end
		local destination = resolved.destinations[fields.destinationId]
		local resolution = plainRaw(fields.resolution)
		local resolvedDestination = if resolution ~= nil then plainRaw(resolution.destination) else nil
		if
			resolution == nil
			or resolvedDestination == nil
			or destination == nil
			or resolvedDestination.id ~= fields.destinationId
			or resolvedDestination.zoneId ~= destination.zoneId
			or resolvedDestination.realm ~= destination.realm
			or resolution.characterId ~= fields.character.characterId
			or resolution.realmId ~= fields.character.realmId
		then
			return refuse("intent_malformed")
		end
		local destinationPlaceId = resolved.placeByDestinationId[fields.destinationId]
		if destinationPlaceId == nil then
			return refuse("destination_unbound")
		end
		return table.freeze({
			outcome = "routed",
			refusal = nil,
			route = table.freeze({
				requestId = fields.requestId,
				destinationId = fields.destinationId,
				zoneId = destination.zoneId,
				realm = destination.realm,
				characterId = fields.character.characterId,
				realmId = fields.character.realmId,
				universeId = binding.universeId,
				sourcePlaceId = binding.sourcePlaceId,
				destinationPlaceId = destinationPlaceId,
				sessionId = fields.heldSession.sessionId,
				acquisitionId = fields.heldSession.acquisitionId,
				issuedAtUnix = fields.issuedAtUnix,
				deadlineAtUnix = deadlineAtUnix,
				carrierExpiresAtUnix = fields.issuedAtUnix + resolved.handoff.freshnessSeconds,
				attempt = fields.attempt,
			}),
		})
	end

	local function arrivalOf(value: unknown): Arrival?
		return record(value, ARRIVAL_FIELDS, function(raw): Arrival
			return {
				channel = need(structuralId(raw.channel)),
				universeId = need(whole(raw.universeId, 1)),
				placeId = need(whole(raw.placeId, 1)),
				sourceUniverseId = need(whole(raw.sourceUniverseId, 1)),
				sourcePlaceId = need(whole(raw.sourcePlaceId, 1)),
				destinationId = need(namespacedId(raw.destinationId)),
				characterId = need(text(raw.characterId, config.idLimit)),
			}
		end)
	end

	function Routing.accept(policy: unknown, arrival: unknown): Decision
		local resolved = policyOf(policy)
		if resolved == nil then
			return refused(nil, nil, "binding_invalid", nil)
		end
		local arrivalFields = arrivalOf(arrival)
		if arrivalFields == nil then
			return refused(resolved, nil, "intent_malformed", nil)
		end
		local function refuse(reason: string): Decision
			return refused(resolved, nil, reason, nil)
		end
		local binding = resolved.binding
		if
			arrivalFields.channel ~= binding.channel
			or arrivalFields.universeId ~= binding.universeId
			or arrivalFields.sourceUniverseId ~= binding.universeId
			or arrivalFields.sourcePlaceId ~= binding.sourcePlaceId
		then
			return refuse("channel_unrouted")
		end
		local destinationPlaceId = resolved.placeByDestinationId[arrivalFields.destinationId]
		if destinationPlaceId == nil then
			local known = resolved.destinations[arrivalFields.destinationId] ~= nil
			return refuse(if known then "destination_unbound" else "destination_unknown")
		end
		if destinationPlaceId ~= arrivalFields.placeId then
			return refuse("destination_unknown")
		end
		local destination = resolved.destinations[arrivalFields.destinationId]
		return table.freeze({
			outcome = "accepted",
			refusal = nil,
			route = table.freeze({
				requestId = UNKNOWN_REQUEST_ID,
				destinationId = arrivalFields.destinationId,
				zoneId = destination.zoneId,
				realm = destination.realm,
				characterId = arrivalFields.characterId,
				realmId = "",
				universeId = binding.universeId,
				sourcePlaceId = binding.sourcePlaceId,
				destinationPlaceId = destinationPlaceId,
				sessionId = "",
				acquisitionId = "",
				issuedAtUnix = 0,
				deadlineAtUnix = 0,
				carrierExpiresAtUnix = 0,
				attempt = 1,
			}),
		})
	end

	function Routing.boundPlaceIds(policy: unknown): { number }
		local resolved = policyOf(policy)
		local ids: { number } = {}
		for index, place in if resolved ~= nil then resolved.binding.places else {} do
			ids[index] = place.placeId
		end
		return table.freeze(ids)
	end

	Routing.REASON_IDS = table.freeze(REASON_IDS)
	Routing.REALMS = REALMS

	return table.freeze(Routing)
end

return table.freeze({ create = create })
