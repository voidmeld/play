--!strict
--!native

local Account = require("./account")
local Policy = require("./policy")
local Roster = require("./roster")
local Value = require("../../kernel/value")

local freeze = Value.freezeDeep

export type CharacterIdentity = Roster.CharacterIdentity
export type Projection = {
	schemaVersion: number,
	userId: number,
	accountRevision: number,
	realms: { [string]: { CharacterIdentity } },
}
export type Intent = { kind: "select_character", accountRevision: number, characterId: string }
export type Opening = { kind: "create", characterId: false } | { kind: "character", characterId: string }
export type StarterProfile = { characterId: string, realmId: string, level: number }
export type Selected = { read userId: number, read accountRevision: number, read characterId: string }
export type Ready = { phase: "ready", projection: Projection }
export type Chosen = { read phase: "selected", read selection: Selected }
export type Refused = { phase: "refused", reason: string }
export type State = { phase: "unloaded" } | Ready | Chosen | Refused
export type AccountKernel<E> = { read validate: (unknown) -> Account.Account<E>? }
export type Kernel = {
	read initial: () -> State,
	read load: (unknown, unknown, unknown) -> State,
	read select: (unknown, unknown, unknown, unknown) -> State,
	read revalidateSelected: (unknown, unknown, unknown, unknown) -> StarterProfile?,
	read opening: (unknown) -> Opening?,
	read owned: (unknown, unknown, unknown) -> boolean,
	read SCHEMA_VERSION: number,
	read REALMS: { string },
}

local SCHEMA_VERSION = 1
local ID_LIMIT = 64
local STATE_FIELDS: { [string]: { [string]: boolean } } = {
	unloaded = { phase = true },
	ready = { phase = true, projection = true },
	selected = { phase = true, selection = true },
	refused = { phase = true, reason = true },
}
local INTENT_FIELDS = { kind = true, accountRevision = true, characterId = true }
local SELECTED_FIELDS = { userId = true, accountRevision = true, characterId = true }
local PROJECTION_FIELDS = { schemaVersion = true, userId = true, accountRevision = true, realms = true }
local STARTER_FIELDS = { characterId = true, realmId = true, level = true }
local CARD_FIELDS = {
	characterId = true,
	displayName = true,
	realmId = true,
	peopleId = true,
	classId = true,
	appearancePresetId = true,
	createdAtUnix = true,
	lastPlayedAtUnix = true,
	level = true,
	lastDestinationId = true,
}

local function exact(raw: unknown, fields: { [string]: boolean }): boolean
	return Value.record(raw, fields, true) ~= nil
end

local function frozenTable(raw: unknown): boolean
	return type(raw) == "table" and table.isfrozen(raw)
end

local function counted(value: unknown, low: number): number?
	return if type(value) == "number"
			and Value.whole(value, -math.huge, math.huge) ~= nil
			and value >= low
		then value
		else nil
end

local function characterId(value: unknown): string?
	return if type(value) == "string" and #value > 0 and #value <= ID_LIMIT then value else nil
end

local function refuse(reason: string): State
	return freeze({ phase = "refused", reason = reason })
end

local function card(character: CharacterIdentity): CharacterIdentity
	return freeze({
		characterId = character.characterId,
		displayName = character.displayName,
		realmId = character.realmId,
		peopleId = character.peopleId,
		classId = character.classId,
		appearancePresetId = character.appearancePresetId,
		createdAtUnix = character.createdAtUnix,
		lastPlayedAtUnix = character.lastPlayedAtUnix,
		level = character.level,
		lastDestinationId = character.lastDestinationId,
	})
end

local function create<E>(policy: Policy.Policy, accounts: AccountKernel<E>): Kernel
	local roster = Roster.create(policy)
	local realmIds: { string } = {}
	for realmId in policy.realms do
		table.insert(realmIds, realmId)
	end
	table.sort(realmIds)
	table.freeze(realmIds)
	local realmFields: { [string]: boolean } = {}
	for _, realmId in realmIds do
		realmFields[realmId] = true
	end
	local selectedStates: { [unknown]: Chosen } = setmetatable({}, { __mode = "kv" })

	local function projection(account: Account.Account<E>): Projection
		local realms: { [string]: { CharacterIdentity } } = {}
		for _, realmId in realmIds do
			local cards: { CharacterIdentity } = {}
			for index, character in roster.realmCards(account.roster, realmId) do
				cards[index] = card(character)
			end
			realms[realmId] = freeze(cards)
		end
		return freeze({
			schemaVersion = SCHEMA_VERSION,
			userId = account.userId,
			accountRevision = account.revision,
			realms = freeze(realms),
		})
	end

	local function settled(raw: unknown, userId: unknown): (Account.Account<E>?, string?)
		if counted(userId, 1) == nil then
			return nil, "user_invalid"
		end
		local account = accounts.validate(raw)
		if account == nil then
			return nil, "aggregate_invalid"
		end
		if account.userId ~= userId then
			return nil, "user_mismatch"
		end
		if account.activeCreation ~= false or account.activeDeletion ~= false or account.pendingProfile ~= false then
			return nil, "aggregate_unsettled"
		end
		return account, nil
	end

	local function readCards(rawCards: unknown, userId: number, realmId: string): { CharacterIdentity }?
		if type(rawCards) ~= "table" or getmetatable(rawCards) ~= nil or not table.isfrozen(rawCards) then
			return nil
		end
		local cards = assert(Value.raw(rawCards))
		local count = 0
		for index in cards do
			if counted(index, 1) == nil then
				return nil
			end
			count += 1
		end
		if count > roster.REALM_LIMIT then
			return nil
		end
		local normalized: { CharacterIdentity } = {}
		for index = 1, count do
			local candidate = cards[index]
			if not frozenTable(candidate) or not exact(candidate, CARD_FIELDS) then
				return nil
			end
			local valid, stored = pcall(
				roster.validateStored,
				{ schemaVersion = roster.SCHEMA_VERSION, userId = userId, characters = { candidate } }
			)
			if not valid or stored.characters[1].realmId ~= realmId then
				return nil
			end
			normalized[index] = card(stored.characters[1])
		end
		return freeze(normalized)
	end

	local function readReady(value: Value.Raw): State?
		local current = Value.raw(value.projection)
		if current == nil or not frozenTable(value.projection) or not exact(value.projection, PROJECTION_FIELDS) then
			return nil
		end
		local userId, revision = counted(current.userId, 1), counted(current.accountRevision, 0)
		if current.schemaVersion ~= SCHEMA_VERSION or userId == nil or revision == nil then
			return nil
		end
		local rawRealms = Value.raw(current.realms)
		if rawRealms == nil or not frozenTable(current.realms) or not exact(current.realms, realmFields) then
			return nil
		end
		local realms: { [string]: { CharacterIdentity } } = {}
		for _, realmId in realmIds do
			local cards = readCards(rawRealms[realmId], userId, realmId)
			if cards == nil then
				return nil
			end
			realms[realmId] = cards
		end
		local projected: Projection = {
			schemaVersion = SCHEMA_VERSION,
			userId = userId,
			accountRevision = revision,
			realms = freeze(realms),
		}
		return freeze({ phase = "ready", projection = freeze(projected) })
	end

	local function readSelected(raw: unknown, value: Value.Raw): State?
		local owned = selectedStates[raw]
		if owned ~= nil then
			return owned
		end
		local selection = Value.raw(value.selection)
		if selection == nil or not frozenTable(value.selection) or not exact(value.selection, SELECTED_FIELDS) then
			return nil
		end
		local userId, revision = counted(selection.userId, 1), counted(selection.accountRevision, 0)
		local chosenId = characterId(selection.characterId)
		if userId == nil or revision == nil or chosenId == nil then
			return nil
		end
		local chosen: Selected = { userId = userId, accountRevision = revision, characterId = chosenId }
		return freeze({ phase = "selected", selection = freeze(chosen) })
	end

	local function readState(raw: unknown): State?
		if type(raw) ~= "table" or getmetatable(raw) ~= nil or not table.isfrozen(raw) then
			return nil
		end
		local value = assert(Value.raw(raw))
		local phase = value.phase
		local fields = if type(phase) == "string" then STATE_FIELDS[phase] else nil
		if fields == nil or not exact(raw, fields) then
			return nil
		end
		if phase == "unloaded" then
			return freeze({ phase = "unloaded" })
		elseif phase == "refused" then
			return if type(value.reason) == "string" then freeze({ phase = "refused", reason = value.reason }) else nil
		elseif phase == "selected" then
			return readSelected(raw, value)
		end
		return readReady(value)
	end

	local function readIntent(raw: unknown): Intent?
		if not frozenTable(raw) or not exact(raw, INTENT_FIELDS) then
			return nil
		end
		local value = assert(Value.raw(raw))
		local revision, chosenId = counted(value.accountRevision, 0), characterId(value.characterId)
		if value.kind ~= "select_character" or revision == nil or chosenId == nil then
			return nil
		end
		return { kind = "select_character", accountRevision = revision, characterId = chosenId }
	end

	local function owns(account: Account.Account<E>, chosenId: string): boolean
		for _, character in account.roster.characters do
			if character.characterId == chosenId then
				return true
			end
		end
		return false
	end

	local function owned(rawAccount: unknown, userId: unknown, rawId: unknown): boolean
		local chosenId = characterId(rawId)
		if chosenId == nil then
			return false
		end
		local account = settled(rawAccount, userId)
		return account ~= nil and owns(account, chosenId)
	end

	local function initial(): State
		return freeze({ phase = "unloaded" })
	end

	local function load(raw: unknown, rawAccount: unknown, userId: unknown): State
		local state = readState(raw)
		if state == nil or state.phase ~= "unloaded" then
			return refuse("load_order")
		end
		local account, reason = settled(rawAccount, userId)
		if account == nil then
			return refuse(assert(reason))
		end
		return freeze({ phase = "ready", projection = projection(account) })
	end

	local function opening(raw: unknown): Opening?
		local state = readState(raw)
		if state == nil or state.phase ~= "ready" then
			return nil
		end
		local chosen: string? = nil
		local chosenAt = -math.huge
		for _, realmId in realmIds do
			for _, current in state.projection.realms[realmId] do
				local playedAt = current.lastPlayedAtUnix
				if playedAt > chosenAt or (playedAt == chosenAt and chosen ~= nil and current.characterId < chosen) then
					chosen = current.characterId
					chosenAt = playedAt
				end
			end
		end
		if chosen == nil then
			local bare: Opening = { kind = "create", characterId = false }
			return freeze(bare)
		end
		local standing: Opening = { kind = "character", characterId = chosen }
		return freeze(standing)
	end

	local function reselect(state: Chosen, rawAccount: unknown, userId: unknown, intent: Intent?): State
		if intent == nil or intent.characterId ~= state.selection.characterId then
			return refuse("selection_terminal")
		end
		local account, reason = settled(rawAccount, userId)
		if account == nil then
			return refuse(assert(reason))
		end
		if state.selection.userId ~= account.userId then
			return refuse("user_mismatch")
		end
		if intent.accountRevision ~= account.revision then
			return refuse("intent_stale")
		end
		if not owns(account, intent.characterId) then
			return refuse("character_unowned")
		end
		return state
	end

	local function select(raw: unknown, rawAccount: unknown, userId: unknown, rawIntent: unknown): State
		local state = readState(raw)
		local intent = readIntent(rawIntent)
		if state == nil then
			return refuse("state_invalid")
		end
		if state.phase == "selected" then
			return reselect(state, rawAccount, userId, intent)
		end
		if state.phase ~= "ready" then
			return refuse("selection_order")
		end
		if intent == nil then
			return refuse("intent_invalid")
		end
		local account, reason = settled(rawAccount, userId)
		if account == nil then
			return refuse(assert(reason))
		end
		if state.projection.userId ~= account.userId or state.projection.accountRevision ~= account.revision then
			return refuse("revision_stale")
		end
		if intent.accountRevision ~= account.revision then
			return refuse("intent_stale")
		end
		if not owns(account, intent.characterId) then
			return refuse("character_unowned")
		end
		local selected: Chosen = freeze({
			phase = "selected",
			selection = freeze({
				userId = account.userId,
				accountRevision = account.revision,
				characterId = intent.characterId,
			}),
		})
		selectedStates[selected] = selected
		return selected
	end

	local function revalidateSelected(
		raw: unknown,
		rawAccount: unknown,
		userId: unknown,
		rawStarter: unknown
	): StarterProfile?
		local state = readState(raw)
		local starter = Value.raw(rawStarter)
		if
			state == nil
			or state.phase ~= "selected"
			or starter == nil
			or not frozenTable(rawStarter)
			or not exact(rawStarter, STARTER_FIELDS)
		then
			return nil
		end
		local account = settled(rawAccount, userId)
		local level = counted(starter.level, 1)
		if
			account == nil
			or level == nil
			or state.selection.userId ~= userId
			or state.selection.accountRevision ~= account.revision
			or starter.characterId ~= state.selection.characterId
		then
			return nil
		end
		for _, character in account.roster.characters do
			if character.characterId == starter.characterId and character.realmId == starter.realmId then
				return freeze({
					characterId = character.characterId,
					realmId = character.realmId,
					level = level,
				})
			end
		end
		return nil
	end

	return table.freeze({
		initial = initial,
		load = load,
		select = select,
		revalidateSelected = revalidateSelected,
		opening = opening,
		owned = owned,
		SCHEMA_VERSION = SCHEMA_VERSION,
		REALMS = realmIds,
	})
end

export type API = { read create: typeof(create) }
local api: API = { create = create }
return table.freeze(api)
