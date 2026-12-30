--!strict
--!native

local Codec = require("../../kernel/codec")
local Creation = require("./creation")
local CreationRecord = require("./creation-record")
local Deletion = require("./deletion")
local Holdings = require("./internal/holdings")
local Modes = require("./internal/modes")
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
		if
			(type(key) == "table" and not noMetatables(key, seen))
			or (type(child) == "table" and not noMetatables(child, seen))
		then
			return false
		end
	end
	return true
end

local function sameIdentity(left: Holdings.Identity, right: Holdings.Identity): boolean
	return left.userId == right.userId
		and left.operationId == right.operationId
		and left.fingerprint == right.fingerprint
		and left.characterId == right.characterId
end

local function with<T>(rows: { T }, row: T): { T }
	local out = table.clone(rows)
	table.insert(out, row)
	return out
end

local function ended(active: CreationState | DeletionState | false): boolean
	return active ~= false and (active.phase == "lease_released" or active.phase == "aborted")
end

local function create<E>(policy: Policy.Policy, extension: Extension<E>)
	type State = Account<E>
	local Creation = Creation.create(policy)
	local Deletion = Deletion.create(policy)
	local held = Holdings.create(policy)
	local CreationRecord, Roster = held.records, held.roster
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

	local validate = Modes(function(candidate: unknown, stored: boolean): State?
		return Read.from(readKnown(candidate), function(raw): State
			Read.check(raw.schemaVersion == Aggregate.SCHEMA_VERSION)
			local userId = need(Value.whole(raw.userId, 1, Aggregate.MAX_SAFE_INTEGER))
			local revision = need(Value.whole(raw.revision, 0, Aggregate.MAX_REVISION))
			local holdings, marks = held.decode(raw, userId, stored)
			local readSeed = if stored then CreationRecord.validateStored else CreationRecord.validate
			local pending: Seed | false = if raw.pendingProfile == false
				then false
				else need(readSeed(raw.pendingProfile))
			Read.check(pending == false or (pending.userId == userId and Holdings.fresh(marks, pending)))
			local readCreation = if stored then Creation.validateStored else Creation.validate
			local active: CreationState | false = if raw.activeCreation == false
				then false
				else need(readCreation(raw.activeCreation))
			if active == false then
				Read.check(pending == false)
			else
				Read.check(active.userId == userId and admits(active, pending, stored))
				if active.phase == "committed" or active.phase == "lease_released" then
					Read.check(held.commits(holdings, active, stored))
				elseif active.phase ~= "profile_prepared" then
					Read.check(Holdings.fresh(marks, active))
				end
			end
			local deletion: DeletionState | false = if raw.activeDeletion == false
				then false
				else need(Deletion.validate(raw.activeDeletion))
			if deletion ~= false then
				Read.check(deletion.userId == userId and active == false and pending == false)
				Read.check(not Holdings.spent(marks, deletion))
				local characters = holdings.roster.characters
				local position = Holdings.positionOf(characters, deletion.characterId)
				if deletion.phase == "prepared" or deletion.phase == "rolling_back" or deletion.phase == "aborted" then
					Read.check(characters[need(position)].displayName == deletion.displayName)
				else
					Read.check(position == nil)
				end
			end
			local account: Base = {
				schemaVersion = Aggregate.SCHEMA_VERSION,
				userId = userId,
				revision = revision,
				roster = freeze(holdings.roster),
				profiles = freeze(holdings.profiles),
				pendingProfile = pending,
				activeCreation = freeze(active),
				activeDeletion = freeze(deletion),
				receipts = freeze(holdings.receipts),
			}
			return freeze(need(extension.project(account, candidate)))
		end)
	end, true)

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
		local roster, profiles, receipts = current.roster, current.profiles, current.receipts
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
			roster, profiles, receipts = appended, with(profiles, seed), with(receipts, receipt)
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
		local holdings: Holdings.Holdings? = current
		if nextState.phase == "roster_removed" and active ~= false and active.phase == "prepared" then
			holdings = held.removed(current, nextState.characterId)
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

	local function cleared(raw: unknown, stored: boolean): (State?, string?)
		local current = validate(raw, stored)
		if current == nil then
			return nil, "aggregate_invalid"
		end
		if not ended(if stored then current.activeDeletion else current.activeCreation) then
			return nil, "terminal_required"
		end
		if current.revision >= Aggregate.MAX_REVISION then
			return nil, "revision_exhausted"
		end
		return commit(current, {}, "aggregate_invalid", stored, current.activeDeletion or nil)
	end

	function Aggregate.clearDeletionTerminal(raw: unknown): (State?, string?)
		return cleared(raw, true)
	end

	function Aggregate.validate(candidate: unknown): State?
		return validate(candidate)
	end

	function Aggregate.validateStored(candidate: unknown): State?
		return validate(candidate, true)
	end

	function Aggregate.copy(raw: unknown): State?
		local current = validate(raw)
		return if current ~= nil and current == raw then validate(table.clone(current)) else current
	end

	function Aggregate.clearTerminal(raw: unknown): (State?, string?)
		return cleared(raw, false)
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
		local holdings = held.removed(current, characterId)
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
		if Holdings.positionOf(current.roster.characters, characterId) == nil then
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
		local position = Holdings.positionOf(current.roster.characters, characterId)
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
				return freeze({
					characterId = profile.characterId,
					displayName = profile.displayName,
					realmId = profile.realmId,
					peopleId = profile.peopleId,
					classId = profile.classId,
					appearancePresetId = profile.appearancePresetId,
					receipt = current.receipts[index],
				})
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
