--!strict
--!native

local Fields = require("../../internal/fields")
local Read = require("../../internal/read")
local Shape = require("../../internal/shape")
local Value = require("../../../kernel/value")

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

local MAX_SAFE_INTEGER = 9007199254740991
local BINDING_FIELDS = Fields.set("channel", "universeId", "sourcePlaceId", "places")
local PLACE_FIELDS = Fields.set("destinationId", "placeId")
local BUDGET_FIELDS = Fields.set("targetSeconds", "maxAttemptsPerSession")
local HANDOFF_FIELDS = Fields.set("freshnessSeconds")
local REFUSAL_FIELDS = Fields.set("id", "recoverable", "retryable", "holdsAtDoor", "line")
local UNROUTED_FIELDS = Fields.set("channel", "routedFromGate", "reason")

local need, text = Read.need, Value.opaque

local function plainRaw(value: unknown): Value.Raw?
	return if Value.hasMetatable(value) then nil else Value.raw(value)
end

local function record<T>(value: unknown, fields: { [string]: boolean }, build: (Value.Raw) -> T): T?
	return Read.from(Value.record(value, fields, true), build)
end

local function whole(value: unknown, minimum: number): number?
	return Value.whole(value, minimum, MAX_SAFE_INTEGER)
end

local function idOf(row: { read id: string }): string
	return row.id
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

local function create(config: Config, reasonIds: { string })
	local structuralId, namespacedId = config.structuralId, config.namespacedId

	local function refusalRowOf(value: unknown)
		return record(value, REFUSAL_FIELDS, function(raw)
			return table.freeze({
				id = need(structuralId(raw.id)),
				recoverable = need(Shape.boolean(raw.recoverable)),
				retryable = need(Shape.boolean(raw.retryable)),
				holdsAtDoor = need(Shape.boolean(raw.holdsAtDoor)),
				line = need(text(raw.line, config.refusalLineLimit)),
			})
		end)
	end

	local function destinationOf(value: unknown)
		return Read.from(plainRaw(value), function(raw)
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

	local function budgetOf(value: unknown)
		return record(value, BUDGET_FIELDS, function(raw)
			return table.freeze({
				targetSeconds = need(whole(raw.targetSeconds, 1)),
				maxAttemptsPerSession = need(whole(raw.maxAttemptsPerSession, 1)),
			})
		end)
	end

	local function handoffOf(value: unknown, minimum: number)
		return record(value, HANDOFF_FIELDS, function(raw)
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
	)
		return record(source, BINDING_FIELDS, function(raw)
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

	local Policies = {}

	function Policies.project(source: unknown): Policy?
		return Read.from(plainRaw(source), function(raw)
			local destinations = need(indexed(raw.destinations, destinationOf, idOf))
			local unrouted = need(indexed(raw.unroutedChannels, unroutedChannelOf, function(channel): string
				return channel
			end))
			local refusals = need(indexed(raw.refusals, refusalRowOf, idOf))
			Read.check(next(destinations) ~= nil)
			for _, reason in reasonIds do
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

	function Policies.read(value: unknown): Policy?
		return Read.from(plainRaw(value), function(raw)
			local refusals = need(Shape.map(raw.refusals, Shape.string, refusalRowOf))
			for _, reason in reasonIds do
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

	return table.freeze(Policies)
end

return table.freeze({ create = create, plainRaw = plainRaw, record = record, whole = whole })
