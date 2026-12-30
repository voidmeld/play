--!strict

local Accounts = require("../../../../tools/fixtures/character-accounts")
local Lobby = require("../../roster-lobby")
local Spec = require("../../../../tools/fixtures/spec")
local Value = require("../../../kernel/value")

type State = Accounts.State

local HARBOR = "door.harbor"

local function fields<T>(payload: unknown, read: (unknown) -> T?, names: { string }): { [string]: T }?
	local raw = Value.raw(payload)
	local out: { [string]: T } = {}
	for _, name in names do
		local value = if raw ~= nil then read(raw[name]) else nil
		if value == nil then
			return nil
		end
		out[name] = value
	end
	return out
end

local function strings(payload: unknown, ...: string): { [string]: string }?
	return fields(payload, function(value: unknown): string?
		return if type(value) == "string" then value else nil
	end, { ... })
end

local function numbers(payload: unknown, ...: string): { [string]: number }?
	return fields(payload, function(value: unknown): number?
		return if type(value) == "number" then value else nil
	end, { ... })
end

local function refused(requestId: string, reason: string): unknown
	return { kind = "refused", requestId = requestId, reason = reason }
end

local function cardOf(account: State, characterId: unknown): Lobby.Card?
	for _, card in account.roster.characters do
		if card.characterId == characterId then
			return card
		end
	end
	return nil
end

local selection: Lobby.Selection<State> = {
	initial = Spec.always({ phase = "unloaded" }),
	load = function(_state: unknown, account: State, userId: number): unknown
		if account.userId ~= userId or account.activeCreation ~= false then
			return { phase = "refused", reason = "account_unsettled" }
		end
		local ids: { string } = {}
		for _, card in account.roster.characters do
			table.insert(ids, card.characterId)
		end
		return { phase = "ready", projection = { revision = account.revision, characters = ids } }
	end,
	select = function(_state: unknown, account: State, userId: number, intent: unknown): unknown
		local fields = Value.raw(intent)
		if fields == nil or fields.accountRevision ~= account.revision then
			return { phase = "refused", reason = "revision_stale" }
		end
		if cardOf(account, fields.characterId) == nil then
			return { phase = "refused", reason = "character_unowned" }
		end
		return {
			phase = "selected",
			selection = { userId = userId, accountRevision = account.revision, characterId = fields.characterId },
		}
	end,
	revalidate = function(state: unknown, account: State, _userId: number, projected: unknown): Lobby.Selected?
		local fields = Value.raw(state)
		local chosen = if fields ~= nil then Value.raw(fields.selection) else nil
		local profile = Value.raw(projected)
		if chosen == nil or profile == nil or chosen.characterId ~= profile.characterId then
			return nil
		end
		local card = cardOf(account, profile.characterId)
		return if card ~= nil then { characterId = card.characterId, realmId = card.realmId, level = 1 } else nil
	end,
}

local wire: Lobby.Wire = {
	decodeProjection = function(payload: unknown): Lobby.ProjectionRequest?
		local raw = strings(payload, "requestId")
		return if raw ~= nil then { requestId = raw.requestId } else nil
	end,
	projected = function(requestId: string, projection: unknown): unknown
		return { kind = "projected", requestId = requestId, projection = projection }
	end,
	projectionRefused = refused,
	decodeSelection = function(payload: unknown): Lobby.SelectionRequest?
		local raw, counted = strings(payload, "requestId", "characterId"), numbers(payload, "accountRevision")
		if raw == nil or counted == nil then
			return nil
		end
		return { requestId = raw.requestId, characterId = raw.characterId, accountRevision = counted.accountRevision }
	end,
	selectionAccepted = function(requestId: string, characterId: string): unknown
		return { kind = "accepted", requestId = requestId, characterId = characterId }
	end,
	selectionRefused = function(requestId: string, reason: string, retry: number?): unknown
		return { kind = "refused", requestId = requestId, reason = reason, retry = retry }
	end,
	decodeDeparture = function(payload: unknown): Lobby.DepartureRequest?
		local raw = strings(payload, "requestId", "destinationId")
		return if raw ~= nil then { requestId = raw.requestId, destinationId = raw.destinationId } else nil
	end,
	departureAccepted = function(requestId: string, destinationId: string): unknown
		return { kind = "departed", requestId = requestId, destinationId = destinationId }
	end,
	departureRefused = refused,
}

local destinations: Lobby.Destinations = {
	choose = function(_selected, _card, _profile, requested: string): string?
		return if requested == HARBOR then requested else nil
	end,
	resolve = function(selected: Lobby.Selected, _card: Lobby.Card?, destinationId: string): unknown
		return {
			destination = { id = destinationId, zoneId = "harbor", realm = "Red" },
			characterId = selected.characterId,
			realmId = selected.realmId,
		}
	end,
}

local function handoff(subject: unknown): Lobby.Carrier?
	local named = strings(subject, "characterId", "routeId")
	local counted = numbers(subject, "userId", "fence", "destinationPlaceId", "expiresAtUnix")
	if named == nil or counted == nil then
		return nil
	end
	return table.freeze({
		userId = counted.userId,
		characterId = named.characterId,
		routeId = named.routeId,
		fence = counted.fence,
		destinationPlaceId = counted.destinationPlaceId,
		expiresAtUnix = counted.expiresAtUnix,
	})
end

local function decodeCreation(payload: unknown): Lobby.CreationRequest?
	local raw, placed = strings(payload, "requestId", "displayName"), strings(payload, "realmId")
	if raw == nil then
		return nil
	end
	return {
		requestId = raw.requestId,
		displayName = raw.displayName,
		realmId = if placed ~= nil then placed.realmId else "red",
		peopleId = "first",
		classId = "fighter",
		appearancePresetId = "preset.first",
	}
end

local function chooseCreation(request: Lobby.CreationRequest): (Lobby.Choice?, string?)
	local offered = request.displayName ~= "Unoffered"
	return if offered then request else nil, if offered then nil else "class_unoffered"
end

local function decodeDeletion(payload: unknown): Lobby.DeletionRequest?
	local raw, named = strings(payload, "requestId", "kind"), strings(payload, "characterId")
	local characterId = if named ~= nil then named.characterId else nil
	return if raw ~= nil then { requestId = raw.requestId, kind = raw.kind, characterId = characterId } else nil
end

return table.freeze({
	HARBOR = HARBOR,
	decodeCreation = decodeCreation,
	chooseCreation = chooseCreation,
	decodeDeletion = decodeDeletion,
	strings = strings,
	refused = refused,
	selection = selection,
	wire = wire,
	destinations = destinations,
	handoff = handoff,
})
