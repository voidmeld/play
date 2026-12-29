--!strict
--!native

local Codec = require("../../kernel/codec")
local Creation = require("./creation")
local CreationRecord = require("./creation-record")
local Deletion = require("./deletion")
local Policy = require("./policy")
local Read = require("../internal/read")
local Roster = require("./roster")
local Transition = require("../internal/transition")
local Value = require("../../kernel/value")

type CreationState = Creation.State
export type DeletionState = Deletion.State
type Seed = CreationRecord.Seed
type Receipt = CreationRecord.Receipt
type RosterCharacter = Roster.CharacterIdentity
type RosterState = Roster.Roster

export type Base = {
	schemaVersion: number,
	userId: number,
	revision: number,
	roster: RosterState,
	profiles: { Seed },
	pendingProfile: Seed | false,
	activeCreation: CreationState | false,
	activeDeletion: DeletionState | false,
	receipts: { Receipt },
}

export type CreationReceipt = {
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	receipt: Receipt,
}

type Change = {
	read roster: RosterState?,
	read profiles: { Seed }?,
	read pendingProfile: (Seed | false)?,
	read activeCreation: (CreationState | false)?,
	read activeDeletion: (DeletionState | false)?,
	read receipts: { Receipt }?,
}
type Holdings = { roster: RosterState, profiles: { Seed }, receipts: { Receipt } }
type Identity = { userId: number, operationId: string, fingerprint: string, characterId: string }

export type Account<E> = Base & E
export type Extension<E> = {
	read fields: { read [string]: boolean },
	read project: (Base, unknown, DeletionState?) -> Account<E>?,
}
local freeze = Value.freezeDeep

local function noMetatables(value: unknown, seen: { [unknown]: boolean }): boolean
	if type(value) ~= "table" then
		return true
	end
	if Value.hasMetatable(value) or seen[value] then
		return false
	end
	seen[value] = true
	for key, child in value do
		if not noMetatables(key, seen) or not noMetatables(child, seen) then
			return false
		end
	end
	return true
end

local function positionOf(roster: RosterState, characterId: string): number?
	return Read.indexOf(roster.characters, function(character: RosterCharacter): boolean
		return character.characterId == characterId
	end)
end

local function without<T>(rows: { T }, index: number): { T }
	local out = table.clone(rows)
	table.remove(out, index)
	return out
end

local function sameIdentity(left: Identity, right: Identity): boolean
	return left.userId == right.userId
		and left.operationId == right.operationId
		and left.fingerprint == right.fingerprint
		and left.characterId == right.characterId
end

local function ended(active: CreationState | DeletionState | false): boolean
	return active ~= false and (active.phase == "lease_released" or active.phase == "aborted")
end

local function create<E>(policy: Policy.Policy, extension: Extension<E>)
	type State = Account<E>
	local Creation = Creation.create(policy)
	local CreationRecord = CreationRecord.create(policy)
	local Deletion = Deletion.create(policy)
	local Roster = Roster.create(policy)
	local Aggregate = {}

	Aggregate.SCHEMA_VERSION = 1
	Aggregate.MAX_REVISION = Creation.MAX_REVISION
	Aggregate.MAX_SAFE_INTEGER = Creation.MAX_SAFE_INTEGER
	Aggregate.ACCOUNT_LIMIT = Roster.ACCOUNT_LIMIT

	local FIELDS = {
		schemaVersion = true,
		userId = true,
		revision = true,
		roster = true,
		profiles = true,
		pendingProfile = true,
		activeCreation = true,
		activeDeletion = true,
		receipts = true,
	}

	local function readKnown(candidate: unknown): Value.Raw?
		local raw = if noMetatables(candidate, {}) then Value.raw(candidate) else nil
		for key in raw or {} do
			if type(key) ~= "string" or (FIELDS[key] ~= true and extension.fields[key] ~= true) then
				return nil
			end
		end
		return raw
	end

	local need = Read.need

	local function sameCharacter(profile: Seed, character: RosterCharacter): boolean
		return profile.characterId == character.characterId
			and profile.displayName == character.displayName
			and profile.realmId == character.realmId
			and profile.peopleId == character.peopleId
			and profile.classId == character.classId
			and profile.appearancePresetId == character.appearancePresetId
			and profile.createdAtUnix == character.createdAtUnix
			and character.lastPlayedAtUnix >= character.createdAtUnix
	end

	local function admits(active: CreationState, pending: Seed | false, stored: boolean?): boolean
		if pending == false then
			return active.phase ~= "profile_prepared"
		end
		if active.phase == "profile_prepared" then
			return CreationRecord.matchesTransaction(pending, active, stored)
				and pending.preparedRevision == active.revision
				and pending.fence == active.initialFence
		end
		return active.phase == "rolling_back"
			and CreationRecord.matchesTransaction(pending, active, stored)
			and pending.preparedRevision < active.revision
			and pending.fence <= active.fence
	end

	local function committedIndex(
		profiles: { Seed },
		receipts: { Receipt },
		state: CreationState,
		stored: boolean?
	): number?
		for index, profile in profiles do
			local receipt = receipts[index]
			if
				CreationRecord.matchesTransaction(profile, state, stored)
				and CreationRecord.receiptMatchesSeed(receipt, profile, stored)
				and state.fence >= receipt.fence
				and (
					(state.phase == "committed" and state.revision >= receipt.committedRevision)
					or (state.phase == "lease_released" and state.revision > receipt.committedRevision)
				)
			then
				return index
			end
		end
		return nil
	end

	local function validate(candidate: unknown, stored: boolean?): State?
		return Read.from(readKnown(candidate), function(raw): State
			Read.check(raw.schemaVersion == Aggregate.SCHEMA_VERSION)
			local userId = need(Value.whole(raw.userId, 1, Aggregate.MAX_SAFE_INTEGER))
			local revision = need(Value.whole(raw.revision, 0, Aggregate.MAX_REVISION))
			local rosterOk, roster =
				pcall(if stored == true then Roster.validateStored else Roster.validate, raw.roster)
			Read.check(rosterOk and roster.userId == userId)
			for _, character in roster.characters do
				need(Value.whole(character.lastPlayedAtUnix, 0, Aggregate.MAX_SAFE_INTEGER))
			end
			local readSeed = if stored == true then CreationRecord.validateStored else CreationRecord.validate
			local profiles = need(Read.arrayOf(raw.profiles, Aggregate.ACCOUNT_LIMIT, readSeed))
			local receipts = need(Read.arrayOf(raw.receipts, Aggregate.ACCOUNT_LIMIT, CreationRecord.validateReceipt))
			Read.check(#profiles == #roster.characters and #receipts == #profiles)
			local characterIds: { [string]: boolean } = {}
			local operationIds: { [string]: boolean } = {}
			local fingerprints: { [string]: boolean } = {}
			local function spent(row: Identity): boolean
				return operationIds[row.operationId] or fingerprints[row.fingerprint] or false
			end
			local function fresh(row: Identity): boolean
				return not spent(row) and not characterIds[row.characterId]
			end
			for index, profile in profiles do
				Read.check(
					profile.userId == userId
						and sameCharacter(profile, roster.characters[index])
						and CreationRecord.receiptMatchesSeed(receipts[index], profile, stored)
						and fresh(profile)
				)
				characterIds[profile.characterId] = true
				operationIds[profile.operationId] = true
				fingerprints[profile.fingerprint] = true
			end
			local pending: Seed | false = if raw.pendingProfile == false
				then false
				else need(readSeed(raw.pendingProfile))
			Read.check(pending == false or (pending.userId == userId and fresh(pending)))
			local readCreation = if stored == true then Creation.validateStored else Creation.validate
			local active: CreationState | false = if raw.activeCreation == false
				then false
				else need(readCreation(raw.activeCreation))
			if active == false then
				Read.check(pending == false)
			else
				Read.check(active.userId == userId and admits(active, pending, stored))
				if active.phase == "committed" or active.phase == "lease_released" then
					need(committedIndex(profiles, receipts, active, stored))
				elseif active.phase ~= "profile_prepared" then
					Read.check(fresh(active))
				end
			end
			local deletion: DeletionState | false = if raw.activeDeletion == false
				then false
				else need(Deletion.validate(raw.activeDeletion))
			if deletion ~= false then
				Read.check(deletion.userId == userId and active == false and pending == false and not spent(deletion))
				local position = positionOf(roster, deletion.characterId)
				if deletion.phase == "prepared" or deletion.phase == "rolling_back" or deletion.phase == "aborted" then
					Read.check(roster.characters[need(position)].displayName == deletion.displayName)
				else
					Read.check(position == nil)
				end
			end
			local account: Base = {
				schemaVersion = Aggregate.SCHEMA_VERSION,
				userId = userId,
				revision = revision,
				roster = freeze(roster),
				profiles = freeze(profiles),
				pendingProfile = pending,
				activeCreation = freeze(active),
				activeDeletion = freeze(deletion),
				receipts = freeze(receipts),
			}
			return freeze(need(extension.project(account, candidate)))
		end)
	end

	local function commit(
		current: State,
		change: Change,
		refusal: string,
		stored: boolean?,
		terminal: DeletionState?
	): (State?, string?)
		local value = validate(
			extension.project({
				schemaVersion = Aggregate.SCHEMA_VERSION,
				userId = current.userId,
				revision = current.revision + 1,
				roster = change.roster or current.roster,
				profiles = change.profiles or current.profiles,
				pendingProfile = change.pendingProfile or false,
				activeCreation = change.activeCreation or false,
				activeDeletion = change.activeDeletion or false,
				receipts = change.receipts or current.receipts,
			}, current, terminal),
			stored
		)
		return value, if value == nil then refusal else nil
	end

	local function removed(current: State, characterId: string): Holdings?
		local index = positionOf(current.roster, characterId)
		if index == nil then
			return nil
		end
		return {
			roster = {
				schemaVersion = Roster.SCHEMA_VERSION,
				userId = current.userId,
				characters = without(current.roster.characters, index),
			},
			profiles = without(current.profiles, index),
			receipts = without(current.receipts, index),
		}
	end

	local function misordered(
		active: CreationState | DeletionState | false,
		blocked: boolean,
		busy: string,
		nextState: CreationState | DeletionState
	): string?
		if active == false then
			return if blocked
				then busy
				elseif nextState.phase ~= "prepared" or nextState.revision ~= 0 then "transition_order"
				else nil
		end
		return if not sameIdentity(active, nextState) or nextState.revision ~= active.revision + 1
			then "transition_stale"
			else nil
	end

	function Aggregate.transition(raw: unknown, nextRaw: unknown): (State?, string?)
		local current, nextState = validate(raw), Creation.validate(nextRaw)
		if current == nil or nextState == nil or current.userId ~= nextState.userId then
			return nil, "transition_invalid"
		end
		local active = current.activeCreation
		local refusal = misordered(active, current.activeDeletion ~= false, "deletion_in_progress", nextState)
		if refusal ~= nil then
			return nil, refusal
		end
		local roster = current.roster
		local profiles, receipts = table.clone(current.profiles), table.clone(current.receipts)
		local pending: Seed | false = false
		local committed = active ~= false and active.phase == "committed"
		if nextState.phase == "profile_prepared" then
			local prepared = CreationRecord.fromTransaction(nextState)
			if prepared == nil then
				return nil, "transition_invalid"
			end
			pending = prepared
		elseif nextState.phase == "committed" and not committed then
			local seed, receipt = current.pendingProfile, CreationRecord.receiptFromTransaction(nextState)
			if seed == false or receipt == nil or not CreationRecord.matchesTransaction(seed, nextState) then
				return nil, "transition_order"
			end
			local ok, appended = pcall(Roster.add, roster, Transition.newcomer(seed, Roster.MIN_LEVEL))
			if not ok then
				return nil, "roster_conflict"
			end
			roster = appended
			table.insert(profiles, seed)
			table.insert(receipts, receipt)
		elseif nextState.phase == "lease_released" and not committed then
			return nil, "transition_order"
		end
		return commit(current, {
			roster = roster,
			profiles = profiles,
			pendingProfile = pending,
			activeCreation = nextState,
			receipts = receipts,
		}, "transition_invalid")
	end

	function Aggregate.transitionDeletion(raw: unknown, nextRaw: unknown): (State?, string?)
		local current, nextState = validate(raw, true), Deletion.validate(nextRaw)
		if current == nil or nextState == nil or current.userId ~= nextState.userId then
			return nil, "transition_invalid"
		end
		local active = current.activeDeletion
		local refusal = misordered(active, current.activeCreation ~= false, "creation_in_progress", nextState)
		if refusal ~= nil then
			return nil, refusal
		end
		local holdings: Holdings? = {
			roster = current.roster,
			profiles = table.clone(current.profiles),
			receipts = table.clone(current.receipts),
		}
		if nextState.phase == "roster_removed" and active ~= false and active.phase == "prepared" then
			holdings = removed(current, nextState.characterId)
		end
		if holdings == nil then
			return nil, "transition_order"
		end
		return commit(current, {
			roster = holdings.roster,
			profiles = holdings.profiles,
			activeDeletion = nextState,
			receipts = holdings.receipts,
		}, "transition_invalid", true)
	end

	function Aggregate.clearDeletionTerminal(raw: unknown): (State?, string?)
		local current = validate(raw, true)
		if current == nil then
			return nil, "aggregate_invalid"
		end
		if not ended(current.activeDeletion) then
			return nil, "terminal_required"
		end
		if current.revision >= Aggregate.MAX_REVISION then
			return nil, "revision_exhausted"
		end
		return commit(current, {}, "aggregate_invalid", true, current.activeDeletion or nil)
	end

	function Aggregate.validate(candidate: unknown): State?
		return validate(candidate)
	end

	function Aggregate.validateStored(candidate: unknown): State?
		return validate(candidate, true)
	end

	function Aggregate.copy(raw: unknown): State?
		return Aggregate.validate(raw)
	end

	function Aggregate.clearTerminal(raw: unknown): (State?, string?)
		local current = Aggregate.validate(raw)
		if current == nil then
			return nil, "aggregate_invalid"
		end
		if not ended(current.activeCreation) then
			return nil, "terminal_required"
		end
		if current.revision >= Aggregate.MAX_REVISION then
			return nil, "revision_exhausted"
		end
		return commit(current, { activeDeletion = current.activeDeletion }, "aggregate_invalid")
	end

	function Aggregate.removeCharacter(raw: unknown, characterId: unknown): (State?, string?)
		local current = Aggregate.validate(raw)
		if current == nil then
			return nil, "aggregate_invalid"
		end
		if type(characterId) ~= "string" or #characterId == 0 then
			return nil, "character_invalid"
		end
		if current.activeCreation ~= false then
			return nil, "creation_in_progress"
		end
		if current.activeDeletion ~= false then
			return nil, "deletion_in_progress"
		end
		if current.revision >= Aggregate.MAX_REVISION then
			return nil, "revision_exhausted"
		end
		local holdings = removed(current, characterId)
		if holdings == nil then
			return nil, "character_absent"
		end
		return commit(current, holdings, "aggregate_invalid")
	end

	local function markedRoster(
		raw: unknown,
		characterId: unknown,
		mark: (unknown, unknown, unknown) -> RosterState,
		value: unknown
	): (State?, string?)
		local current = Aggregate.validate(raw)
		if current == nil then
			return nil, "aggregate_invalid"
		end
		if type(characterId) ~= "string" or #characterId == 0 then
			return nil, "character_invalid"
		end
		if positionOf(current.roster, characterId) == nil then
			return nil, "character_absent"
		end
		if current.revision >= Aggregate.MAX_REVISION then
			return nil, "revision_exhausted"
		end
		local ok, roster = pcall(mark, current.roster, characterId, value)
		if not ok then
			return nil, "card_refused"
		end
		return commit(current, {
			roster = roster,
			pendingProfile = current.pendingProfile,
			activeCreation = current.activeCreation,
			activeDeletion = current.activeDeletion,
		}, "aggregate_invalid")
	end

	function Aggregate.markCharacterLevel(raw: unknown, characterId: unknown, level: unknown): (State?, string?)
		return markedRoster(raw, characterId, Roster.markLevel, level)
	end

	function Aggregate.markCharacterDeparted(
		raw: unknown,
		characterId: unknown,
		destinationId: unknown
	): (State?, string?)
		return markedRoster(raw, characterId, Roster.markDeparted, destinationId)
	end

	function Aggregate.markCharacterPlayed(raw: unknown, characterId: unknown, playedAtUnix: unknown): (State?, string?)
		return markedRoster(raw, characterId, Roster.markPlayed, playedAtUnix)
	end

	function Aggregate.characterCard(raw: unknown, characterId: unknown): RosterCharacter?
		local current = Aggregate.validate(raw)
		if current == nil or type(characterId) ~= "string" then
			return nil
		end
		local position = positionOf(current.roster, characterId)
		return if position == nil then nil else current.roster.characters[position]
	end

	function Aggregate.receiptFor(raw: unknown, candidate: unknown): CreationReceipt?
		local current = Aggregate.validate(raw)
		local request = Value.raw(candidate)
		if current == nil or request == nil then
			return nil
		end
		for index, profile in current.profiles do
			if
				profile.displayName == request.displayName
				and profile.realmId == request.realmId
				and profile.peopleId == request.peopleId
				and profile.classId == request.classId
				and profile.appearancePresetId == request.appearancePresetId
			then
				local receipt = CreationRecord.copyReceipt(current.receipts[index])
				if receipt ~= nil and receipt.characterId == profile.characterId then
					return freeze({
						characterId = profile.characterId,
						displayName = profile.displayName,
						realmId = profile.realmId,
						peopleId = profile.peopleId,
						classId = profile.classId,
						appearancePresetId = profile.appearancePresetId,
						receipt = receipt,
					})
				end
			end
		end
		return nil
	end

	function Aggregate.equal(leftRaw: unknown, rightRaw: unknown): boolean
		local left = Aggregate.validate(leftRaw)
		local right = Aggregate.validate(rightRaw)
		return left ~= nil and right ~= nil and Codec.equalData(left, right)
	end

	function Aggregate.equalStored(leftRaw: unknown, rightRaw: unknown): boolean
		local left = Aggregate.validateStored(leftRaw)
		local right = Aggregate.validateStored(rightRaw)
		return left ~= nil and right ~= nil and Codec.equalData(left, right)
	end

	function Aggregate.empty(userId: unknown): State?
		if Value.whole(userId, 1, Aggregate.MAX_SAFE_INTEGER) == nil then
			return nil
		end
		return Aggregate.validate({
			schemaVersion = Aggregate.SCHEMA_VERSION,
			userId = userId,
			revision = 0,
			roster = { schemaVersion = Roster.SCHEMA_VERSION, userId = userId, characters = {} },
			profiles = {},
			pendingProfile = false,
			activeCreation = false,
			activeDeletion = false,
			receipts = {},
		})
	end

	return freeze(Aggregate)
end
return table.freeze({ create = create })
