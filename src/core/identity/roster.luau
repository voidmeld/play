--!strict
--!native

local Fields = require("../internal/fields")
local Policy = require("./policy")
local Value = require("../../kernel/value")

export type CharacterIdentity = {
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	createdAtUnix: number,
	lastPlayedAtUnix: number,
	level: number,
	lastDestinationId: string | false,
}
export type Roster = {
	schemaVersion: number,
	userId: number,
	characters: { CharacterIdentity },
}
type Seats = { ids: { [string]: boolean }, names: { [string]: boolean }, realms: { [string]: number } }

local function create(policy: Policy.Policy)
	local SCHEMA_VERSION = 1
	local ACCOUNT_LIMIT = policy.accountLimit
	local REALM_LIMIT = policy.realmLimit
	local MIN_LEVEL = policy.minLevel
	local MAX_LEVEL = policy.maxLevel
	local NEVER_DEPARTED: false = false
	local REALMS = policy.realms
	local PLAYABLE_PEOPLE_IDS = policy.peoples
	local KNOWN_ROSTER_FIELDS: { [string]: boolean } = Fields.set("schemaVersion", "userId", "characters")
	local KNOWN_CHARACTER_FIELDS: { [string]: boolean } = Fields.set(
		"characterId",
		"displayName",
		"realmId",
		"peopleId",
		"classId",
		"appearancePresetId",
		"createdAtUnix",
		"lastPlayedAtUnix",
		"level",
		"lastDestinationId"
	)

	local LEVEL_REFUSAL = ("level must be a whole number within %d..%d"):format(MIN_LEVEL, MAX_LEVEL)

	local function check(accepted: boolean, message: string, detail: string?)
		if not accepted then
			error("RosterKernel: " .. message .. (detail or ""), 3)
		end
	end

	local function expect<T>(value: T?, message: string): T
		if value == nil then
			error("RosterKernel: " .. message, 3)
		end
		return value
	end

	local function readKnown(candidate: unknown, known: { [string]: boolean }, kind: string): Value.Raw
		local raw = Value.raw(candidate)
		if raw == nil then
			error("RosterKernel: " .. kind .. " must be a table", 3)
		end
		for key in raw do
			if type(key) ~= "string" or not known[key] then
				error("RosterKernel: unknown " .. kind .. " field " .. tostring(key), 3)
			end
		end
		return raw
	end

	local function nonempty(value: unknown, field: string): string
		if type(value) ~= "string" or #value == 0 or #value > 64 then
			error("RosterKernel: " .. (field .. " must be a non-empty string of at most 64 bytes"), 2)
		end
		return value
	end

	local validDestination = policy.validDestination

	local function validateCharacter(candidate: unknown, stored: boolean?): CharacterIdentity
		local raw = readKnown(candidate, KNOWN_CHARACTER_FIELDS, "character")
		local characterId = nonempty(raw.characterId, "characterId")
		local nameOk, displayName = policy.validateName(raw.displayName)
		if not nameOk or type(displayName) ~= "string" or displayName ~= raw.displayName then
			error("RosterKernel: displayName is invalid or noncanonical", 2)
		end
		check(characterId ~= displayName, "displayName must not be reused as identity")
		local realmId = nonempty(raw.realmId, "realmId")
		check(stored == true or REALMS[realmId], "unknown realm ", realmId)
		local peopleId = nonempty(raw.peopleId, "peopleId")
		check(stored == true or PLAYABLE_PEOPLE_IDS[peopleId], "unknown peopleId ", peopleId)
		local classId = nonempty(raw.classId, "classId")
		local appearance = nonempty(raw.appearancePresetId, "appearancePresetId")
		local created =
			expect(Value.whole(raw.createdAtUnix, 0, math.huge), "createdAtUnix must be a non-negative whole number")
		local played = expect(
			Value.whole(raw.lastPlayedAtUnix, created, math.huge),
			"lastPlayedAtUnix must be a whole number no earlier than creation"
		)
		local level = expect(Value.whole(raw.level, MIN_LEVEL, MAX_LEVEL), LEVEL_REFUSAL)
		local destination = raw.lastDestinationId
		if destination ~= false and (type(destination) ~= "string" or not validDestination(destination)) then
			error("RosterKernel: lastDestinationId must be a namespaced destination id or the never-departed value", 2)
		end
		return {
			characterId = characterId,
			displayName = displayName,
			realmId = realmId,
			peopleId = peopleId,
			classId = classId,
			appearancePresetId = appearance,
			createdAtUnix = created,
			lastPlayedAtUnix = played,
			level = level,
			lastDestinationId = destination,
		}
	end

	local function seat(seats: Seats, character: CharacterIdentity)
		local characterId, realmId = character.characterId, character.realmId
		check(not seats.ids[characterId], "duplicate characterId ", characterId)
		seats.ids[characterId] = true
		local nameKey = expect((policy.registryKey(character.displayName)), "displayName has no registry key")
		check(not seats.names[nameKey], "duplicate case-insensitive displayName ", character.displayName)
		seats.names[nameKey] = true
		local count = (seats.realms[realmId] or 0) + 1
		check(count <= REALM_LIMIT, "realm roster exceeds limit")
		seats.realms[realmId] = count
	end

	local function validate(candidate: unknown, stored: boolean?): (Roster, Seats)
		local raw = readKnown(candidate, KNOWN_ROSTER_FIELDS, "roster")
		check(raw.schemaVersion == SCHEMA_VERSION, "unsupported schemaVersion")
		local userId = expect(Value.whole(raw.userId, 1, math.huge), "userId must be a positive whole number")
		check(type(raw.characters) == "table", "characters must be a table")
		local rows = expect(Value.dense(raw.characters, math.huge, false), "characters must be a dense array")
		check(#rows <= ACCOUNT_LIMIT, "account roster exceeds limit")
		local seats: Seats = { ids = {}, names = {}, realms = {} }
		local characters: { CharacterIdentity } = {}
		for index, row in rows do
			local character = validateCharacter(row, stored)
			characters[index] = character
			seat(seats, character)
		end
		return { schemaVersion = SCHEMA_VERSION, userId = userId, characters = characters }, seats
	end

	local function owned(roster: Roster, characterId: unknown): (CharacterIdentity, number)
		for index, character in roster.characters do
			if character.characterId == characterId then
				return character, index
			end
		end
		error("RosterKernel: characterId is not owned by roster", 3)
	end

	local function add(roster: unknown, character: unknown): Roster
		local nextRoster, seats = validate(roster)
		local newcomer = validateCharacter(character)
		check(#nextRoster.characters < ACCOUNT_LIMIT, "account roster exceeds limit")
		seat(seats, newcomer)
		table.insert(nextRoster.characters, newcomer)
		return nextRoster
	end

	local function remove(roster: unknown, characterId: unknown, stored: boolean?): (Roster, CharacterIdentity)
		local nextRoster = validate(roster, stored)
		check(Value.nonempty(characterId), "characterId is invalid")
		local removed, index = owned(nextRoster, characterId)
		table.remove(nextRoster.characters, index)
		return nextRoster, removed
	end

	local function markPlayed(roster: unknown, characterId: unknown, playedAtUnix: unknown): Roster
		local nextRoster = validate(roster)
		local played =
			expect(Value.whole(playedAtUnix, 0, math.huge), "playedAtUnix must be a non-negative whole number")
		local character = owned(nextRoster, characterId)
		check(played >= character.lastPlayedAtUnix, "playedAtUnix must not move backward")
		character.lastPlayedAtUnix = played
		return nextRoster
	end

	local function markLevel(roster: unknown, characterId: unknown, level: unknown): Roster
		local nextRoster = validate(roster)
		local nextLevel = expect(Value.whole(level, MIN_LEVEL, MAX_LEVEL), LEVEL_REFUSAL)
		local character = owned(nextRoster, characterId)
		check(nextLevel >= character.level, "level must not move backward")
		character.level = nextLevel
		return nextRoster
	end

	local function markDeparted(roster: unknown, characterId: unknown, destinationId: unknown): Roster
		local nextRoster = validate(roster)
		if type(destinationId) ~= "string" or not validDestination(destinationId) then
			error("RosterKernel: lastDestinationId must be a namespaced destination id", 2)
		end
		owned(nextRoster, characterId).lastDestinationId = destinationId
		return nextRoster
	end

	local function realmCards(roster: unknown, realmId: unknown): { CharacterIdentity }
		local current = validate(roster)
		if type(realmId) ~= "string" or not REALMS[realmId] then
			error("RosterKernel: unknown realm " .. tostring(realmId), 2)
		end
		local cards: { CharacterIdentity } = {}
		for _, character in current.characters do
			if character.realmId == realmId then
				table.insert(cards, character)
			end
		end
		table.sort(cards, function(left: CharacterIdentity, right: CharacterIdentity)
			if left.lastPlayedAtUnix ~= right.lastPlayedAtUnix then
				return left.lastPlayedAtUnix > right.lastPlayedAtUnix
			end
			return left.characterId < right.characterId
		end)
		return cards
	end

	local profilePartitionKey = policy.profilePartitionKey

	return table.freeze({
		validate = function(candidate: unknown): Roster
			return (validate(candidate))
		end,
		validateStored = function(candidate: unknown): Roster
			return (validate(candidate, true))
		end,
		add = add,
		remove = function(roster: unknown, characterId: unknown): (Roster, CharacterIdentity)
			return remove(roster, characterId)
		end,
		removeStored = function(roster: unknown, characterId: unknown): (Roster, CharacterIdentity)
			return remove(roster, characterId, true)
		end,
		markPlayed = markPlayed,
		markLevel = markLevel,
		markDeparted = markDeparted,
		realmCards = realmCards,
		profilePartitionKey = profilePartitionKey,
		SCHEMA_VERSION = SCHEMA_VERSION,
		ACCOUNT_LIMIT = ACCOUNT_LIMIT,
		REALM_LIMIT = REALM_LIMIT,
		MIN_LEVEL = MIN_LEVEL,
		MAX_LEVEL = MAX_LEVEL,
		NEVER_DEPARTED = NEVER_DEPARTED,
		REALMS = REALMS,
	})
end

return table.freeze({ create = create })
