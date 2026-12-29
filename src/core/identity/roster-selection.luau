--!strict
--!native

local Account = require("./account")
local Fields = require("../internal/fields")
local Policy = require("./policy")
local Read = require("../internal/read")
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
	unloaded = Fields.set("phase"),
	ready = Fields.set("phase", "projection"),
	selected = Fields.set("phase", "selection"),
	refused = Fields.set("phase", "reason"),
}
local INTENT_FIELDS = Fields.set("kind", "accountRevision", "characterId")
local SELECTED_FIELDS = Fields.set("userId", "accountRevision", "characterId")
local PROJECTION_FIELDS = Fields.set("schemaVersion", "userId", "accountRevision", "realms")
local STARTER_FIELDS = Fields.set("characterId", "realmId", "level")
local CARD_FIELDS = Fields.set(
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
local need = Read.need

local function frozenRecord(raw: unknown, fields: { [string]: boolean }): Value.Raw?
	return if type(raw) == "table" and table.isfrozen(raw) then Value.record(raw, fields, true) else nil
end

local function counted(value: unknown, low: number): number?
	return Value.whole(value, low, math.huge)
end

local function characterId(value: unknown): string?
	return Value.opaque(value, ID_LIMIT)
end

local function refuse(reason: string): State
	return freeze({ phase = "refused", reason = reason })
end

local function owns<E>(account: Account.Account<E>, chosenId: string): boolean
	return Read.indexOf(account.roster.characters, function(character: CharacterIdentity): boolean
		return character.characterId == chosenId
	end) ~= nil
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
			realms[realmId] = roster.realmCards(account.roster, realmId)
		end
		return freeze({
			schemaVersion = SCHEMA_VERSION,
			userId = account.userId,
			accountRevision = account.revision,
			realms = realms,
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
		if type(rawCards) ~= "table" or not table.isfrozen(rawCards) then
			return nil
		end
		return Read.arrayOf(rawCards, roster.REALM_LIMIT, function(candidate: unknown): CharacterIdentity?
			if frozenRecord(candidate, CARD_FIELDS) == nil then
				return nil
			end
			local valid, stored = pcall(
				roster.validateStored,
				{ schemaVersion = roster.SCHEMA_VERSION, userId = userId, characters = { candidate } }
			)
			return if valid and stored.characters[1].realmId == realmId then stored.characters[1] else nil
		end)
	end

	local function readReady(value: Value.Raw): State?
		return Read.from(frozenRecord(value.projection, PROJECTION_FIELDS), function(current): State
			Read.check(current.schemaVersion == SCHEMA_VERSION)
			local userId, revision = need(counted(current.userId, 1)), need(counted(current.accountRevision, 0))
			local rawRealms = need(frozenRecord(current.realms, realmFields))
			local realms: { [string]: { CharacterIdentity } } = {}
			for _, realmId in realmIds do
				realms[realmId] = need(readCards(rawRealms[realmId], userId, realmId))
			end
			local projected: Projection =
				{ schemaVersion = SCHEMA_VERSION, userId = userId, accountRevision = revision, realms = realms }
			return freeze({ phase = "ready", projection = projected })
		end)
	end

	local function readSelected(raw: unknown, value: Value.Raw): State?
		local owned = selectedStates[raw]
		if owned ~= nil then
			return owned
		end
		return Read.from(frozenRecord(value.selection, SELECTED_FIELDS), function(selection): State
			local chosen: Selected = {
				userId = need(counted(selection.userId, 1)),
				accountRevision = need(counted(selection.accountRevision, 0)),
				characterId = need(characterId(selection.characterId)),
			}
			return freeze({ phase = "selected", selection = chosen })
		end)
	end

	local function readState(raw: unknown): State?
		local source = if Value.hasMetatable(raw) then nil else Value.raw(raw)
		local phase = if source ~= nil then source.phase else nil
		local fields = Read.lookup(STATE_FIELDS, phase)
		local value = if fields ~= nil then frozenRecord(raw, fields) else nil
		if value == nil then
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
		return Read.from(frozenRecord(raw, INTENT_FIELDS), function(value): Intent
			Read.check(value.kind == "select_character")
			return {
				kind = "select_character",
				accountRevision = need(counted(value.accountRevision, 0)),
				characterId = need(characterId(value.characterId)),
			}
		end)
	end

	local function contested(account: Account.Account<E>, intent: Intent): string?
		return if intent.accountRevision ~= account.revision
			then "intent_stale"
			elseif not owns(account, intent.characterId) then "character_unowned"
			else nil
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
		local contest = contested(account, intent)
		if contest ~= nil then
			return refuse(contest)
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
		local contest = contested(account, intent)
		if contest ~= nil then
			return refuse(contest)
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
		local starter = frozenRecord(rawStarter, STARTER_FIELDS)
		if state == nil or state.phase ~= "selected" or starter == nil then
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
