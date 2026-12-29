--!strict
--!native

local Fields = require("../internal/fields")
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")

export type DestinationProjection = {
	read id: string,
	read zoneId: string,
	read realm: string,
	read isStarter: boolean,
	read requiresUnlock: boolean,
	read unlockId: string,
	read minLevel: number,
}

export type PlaceBinding = {
	read destinationId: string,
	read placeId: number,
}

export type Binding = {
	read channel: string,
	read universeId: number,
	read sourcePlaceId: number,
	read places: { PlaceBinding },
}

export type Budget = {
	read targetSeconds: number,
	read maxAttemptsPerSession: number,
}

export type RefusalRow = {
	read id: string,
	read recoverable: boolean,
	read retryable: boolean,
	read holdsAtDoor: boolean,
	read line: string,
}

export type Handoff = {
	read freshnessSeconds: number,
}

export type Policy = {
	read binding: Binding,
	read budget: Budget,
	read handoff: Handoff,
	read refusals: { [string]: RefusalRow },
	read destinations: { [string]: DestinationProjection },
	read placeByDestinationId: { [string]: number },
}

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

export type Config = {
	read realms: { [string]: string },
	read structuralId: (unknown) -> string?,
	read namespacedId: (unknown) -> string?,
	read idLimit: number,
	read refusalLineLimit: number,
	read unroutedStatusLimit: number,
	read unroutedReasonLimit: number,
	read unknownRequestId: string,
	read invalidBinding: RefusalRow,
}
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

	local MAX_SAFE_INTEGER = 9007199254740991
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

	local BINDING_FIELDS: { [string]: boolean } = Fields.set("channel", "universeId", "sourcePlaceId", "places")

	local PLACE_FIELDS: { [string]: boolean } = Fields.set("destinationId", "placeId")

	local BUDGET_FIELDS: { [string]: boolean } = Fields.set("targetSeconds", "maxAttemptsPerSession")

	local HANDOFF_FIELDS: { [string]: boolean } = Fields.set("freshnessSeconds")

	local REFUSAL_FIELDS: { [string]: boolean } = Fields.set("id", "recoverable", "retryable", "holdsAtDoor", "line")

	local UNROUTED_FIELDS: { [string]: boolean } = Fields.set("channel", "routedFromGate", "reason")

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
	local structuralId, namespacedId = config.structuralId, config.namespacedId

	local function plainRaw(value: unknown): Value.Raw?
		return if Value.hasMetatable(value) then nil else Value.raw(value)
	end

	local function record<T>(value: unknown, fields: { [string]: boolean }, build: (Value.Raw) -> T): T?
		return Read.from(Value.record(value, fields, true), build)
	end

	local function whole(value: unknown, minimum: number): number?
		return Value.whole(value, minimum, MAX_SAFE_INTEGER)
	end

	local function indexed<T>(source: unknown, decode: Read.Decode<T>, keyOf: (T) -> string): { [string]: T }?
		local rows = Read.arrayOf(source, MAX_SAFE_INTEGER, decode)
		if rows == nil then
			return nil
		end
		local out: { [string]: T } = {}
		for _, row in rows do
			local key = keyOf(row)
			if out[key] ~= nil then
				return nil
			end
			out[key] = row
		end
		return table.freeze(out)
	end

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

	local function refusalRowOf(value: unknown): RefusalRow?
		return record(value, REFUSAL_FIELDS, function(raw): RefusalRow
			return table.freeze({
				id = need(structuralId(raw.id)),
				recoverable = need(Shape.boolean(raw.recoverable)),
				retryable = need(Shape.boolean(raw.retryable)),
				holdsAtDoor = need(Shape.boolean(raw.holdsAtDoor)),
				line = need(text(raw.line, config.refusalLineLimit)),
			})
		end)
	end

	local function destinationOf(value: unknown): DestinationProjection?
		return Read.from(plainRaw(value), function(raw): DestinationProjection
			return table.freeze({
				id = need(namespacedId(raw.id)),
				zoneId = need(structuralId(raw.zoneId)),
				realm = need(Shape.string(raw.realm)),
				isStarter = need(Shape.boolean(raw.isStarter)),
				requiresUnlock = need(Shape.boolean(raw.requiresUnlock)),
				unlockId = need(Shape.string(raw.unlockId)),
				minLevel = need(whole(raw.minLevel, 1)),
			})
		end)
	end

	local function unroutedChannelOf(value: unknown): string?
		return record(value, UNROUTED_FIELDS, function(raw): string
			need(text(raw.routedFromGate, config.unroutedStatusLimit))
			need(text(raw.reason, config.unroutedReasonLimit))
			return need(structuralId(raw.channel))
		end)
	end

	local function budgetOf(value: unknown): Budget?
		return record(value, BUDGET_FIELDS, function(raw): Budget
			return table.freeze({
				targetSeconds = need(whole(raw.targetSeconds, 1)),
				maxAttemptsPerSession = need(whole(raw.maxAttemptsPerSession, 1)),
			})
		end)
	end

	local function handoffOf(value: unknown, minimum: number): Handoff?
		return record(value, HANDOFF_FIELDS, function(raw): Handoff
			return table.freeze({ freshnessSeconds = need(whole(raw.freshnessSeconds, minimum)) })
		end)
	end

	local function placeOf(value: unknown): PlaceBinding?
		return record(value, PLACE_FIELDS, function(raw): PlaceBinding
			return table.freeze({
				destinationId = need(namespacedId(raw.destinationId)),
				placeId = need(whole(raw.placeId, 1)),
			})
		end)
	end

	local function projectBinding(
		source: unknown,
		destinations: { [string]: DestinationProjection },
		unrouted: { [string]: string }
	): Binding?
		return record(source, BINDING_FIELDS, function(raw): Binding
			local channel = need(structuralId(raw.channel))
			local universeId, sourcePlaceId = need(whole(raw.universeId, 1)), need(whole(raw.sourcePlaceId, 1))
			local places = need(Read.arrayOf(raw.places, MAX_SAFE_INTEGER, placeOf))
			Read.check(unrouted[channel] == nil and #places > 0)
			local seen: { [string | number]: boolean } = { [sourcePlaceId] = true }
			for _, place in places do
				local destinationId, placeId = place.destinationId, place.placeId
				Read.check(destinations[destinationId] ~= nil and not seen[destinationId] and not seen[placeId])
				seen[destinationId], seen[placeId] = true, true
			end
			return table.freeze({
				channel = channel,
				universeId = universeId,
				sourcePlaceId = sourcePlaceId,
				places = table.freeze(places),
			})
		end)
	end

	local Routing = {}

	function Routing.projectPolicy(source: unknown): Policy?
		return Read.from(plainRaw(source), function(raw): Policy
			local destinations = need(indexed(raw.destinations, destinationOf, function(row): string
				return row.id
			end))
			local unrouted = need(indexed(raw.unroutedChannels, unroutedChannelOf, function(channel): string
				return channel
			end))
			local refusals = need(indexed(raw.refusals, refusalRowOf, function(row): string
				return row.id
			end))
			Read.check(next(destinations) ~= nil)
			for _, reason in REASON_IDS do
				need(refusals[reason])
			end
			local budget = need(budgetOf(raw.budget))
			local handoff = need(handoffOf(raw.handoff, budget.targetSeconds))
			local binding = need(projectBinding(raw.binding, destinations, unrouted))
			local placeByDestinationId: { [string]: number } = {}
			for _, place in binding.places do
				placeByDestinationId[place.destinationId] = place.placeId
			end
			return table.freeze({
				binding = binding,
				budget = budget,
				handoff = handoff,
				refusals = refusals,
				destinations = destinations,
				placeByDestinationId = table.freeze(placeByDestinationId),
			})
		end)
	end

	local function policyOf(value: unknown): Policy?
		return Read.from(plainRaw(value), function(raw): Policy
			local refusals = need(Shape.map(raw.refusals, Shape.string, refusalRowOf))
			for _, reason in REASON_IDS do
				Read.check(need(refusals[reason]).id == reason)
			end
			local binding = need(plainRaw(raw.binding))
			return {
				binding = {
					channel = need(Shape.string(binding.channel)),
					universeId = need(Shape.number(binding.universeId)),
					sourcePlaceId = need(Shape.number(binding.sourcePlaceId)),
					places = need(Shape.array(binding.places, placeOf)),
				},
				budget = need(budgetOf(raw.budget)),
				handoff = need(handoffOf(raw.handoff, 1)),
				refusals = refusals,
				destinations = need(Shape.map(raw.destinations, Shape.string, destinationOf)),
				placeByDestinationId = need(Shape.map(raw.placeByDestinationId, Shape.string, Shape.number)),
			}
		end)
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
		local binding = resolved.binding
		if
			arrivalFields.channel ~= binding.channel
			or arrivalFields.universeId ~= binding.universeId
			or arrivalFields.sourceUniverseId ~= binding.universeId
			or arrivalFields.sourcePlaceId ~= binding.sourcePlaceId
		then
			return refused(resolved, nil, "channel_unrouted", nil)
		end
		local destinationPlaceId = resolved.placeByDestinationId[arrivalFields.destinationId]
		if destinationPlaceId == nil then
			return refused(
				resolved,
				nil,
				if resolved.destinations[arrivalFields.destinationId] == nil
					then "destination_unknown"
					else "destination_unbound",
				nil
			)
		end
		if destinationPlaceId ~= arrivalFields.placeId then
			return refused(resolved, nil, "destination_unknown", nil)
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
