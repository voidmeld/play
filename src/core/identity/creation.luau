--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")

local NameRegistry = require("./name-claims")
local Policy = require("./policy")
local Roster = require("./roster")
local Transition = require("../internal/transition")
local Value = require("../../kernel/value")

type NameClaim = NameRegistry.Claim
type RosterCharacter = Roster.CharacterIdentity
export type Completion = {
	[string]: unknown,
	expectedRevision: number,
	expectedFence: number,
	fence: number?,
	leaseRevision: number?,
}
export type Receipt = {
	[string]: unknown,
	operationId: string,
	fingerprint: string,
	characterId: string,
	revision: number,
	fence: number,
	leaseRevision: number?,
}

export type Phase =
	"prepared"
	| "name_owned"
	| "profile_prepared"
	| "committed"
	| "lease_released"
	| "rolling_back"
	| "aborted"
export type State = {
	schemaVersion: number,
	userId: number,
	operationId: string,
	fingerprint: string,
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	createdAtUnix: number,
	phase: Phase,
	revision: number,
	fence: number,
	leaseRevision: number,
	initialFence: number,
	initialLeaseRevision: number,
	rollbackNeedsNameRelease: boolean,
}
export type Prepared = {
	userId: number,
	operationId: string,
	characterId: string,
	displayName: string,
	realmId: string,
	peopleId: string,
	classId: string,
	appearancePresetId: string,
	createdAtUnix: number,
	fence: number,
	leaseRevision: number,
}
export type Rejected = { ok: false, state: State?, reason: string }
export type Accepted = { ok: true, state: State, replayed: boolean, reason: nil }
export type Result = Rejected | Accepted
export type Plan = {
	expectedRevision: number,
	expectedFence: number,
	kind: string,
	claim: NameClaim?,
	character: RosterCharacter?,
}

local function create(policy: Policy.Policy)
	local rosterRules = Roster.create(policy)
	local nameregistry = NameRegistry.create(policy)

	local SCHEMA_VERSION = 1
	local MAX_REVISION, MAX_FENCE = Transition.MAX_REVISION, Transition.MAX_FENCE
	local MAX_SAFE_INTEGER = Transition.MAX_SAFE_INTEGER
	local MAX_ID_BYTES, MAX_FINGERPRINT_BYTES = Transition.MAX_ID_BYTES, Transition.MAX_FINGERPRINT_BYTES
	local KNOWN_STATE_FIELDS: { [string]: boolean } = Fields.set(
		"schemaVersion",
		"userId",
		"operationId",
		"fingerprint",
		"characterId",
		"displayName",
		"realmId",
		"peopleId",
		"classId",
		"appearancePresetId",
		"createdAtUnix",
		"phase",
		"revision",
		"fence",
		"leaseRevision",
		"initialFence",
		"initialLeaseRevision",
		"rollbackNeedsNameRelease"
	)

	local tableFields = Value.raw
	local segment, futureVersion = Transition.segment, Transition.futureVersion
	local matches, receiptMatches = Transition.matches, Transition.receiptMatches

	local function copy(state: State): State
		return {
			schemaVersion = state.schemaVersion,
			userId = state.userId,
			operationId = state.operationId,
			fingerprint = state.fingerprint,
			characterId = state.characterId,
			displayName = state.displayName,
			realmId = state.realmId,
			peopleId = state.peopleId,
			classId = state.classId,
			appearancePresetId = state.appearancePresetId,
			createdAtUnix = state.createdAtUnix,
			phase = state.phase,
			revision = state.revision,
			fence = state.fence,
			leaseRevision = state.leaseRevision,
			initialFence = state.initialFence,
			initialLeaseRevision = state.initialLeaseRevision,
			rollbackNeedsNameRelease = state.rollbackNeedsNameRelease,
		}
	end

	local function character(state: State): RosterCharacter
		return {
			characterId = state.characterId,
			displayName = state.displayName,
			realmId = state.realmId,
			peopleId = state.peopleId,
			classId = state.classId,
			appearancePresetId = state.appearancePresetId,
			createdAtUnix = state.createdAtUnix,
			lastPlayedAtUnix = state.createdAtUnix,
			level = rosterRules.MIN_LEVEL,
			lastDestinationId = rosterRules.NEVER_DEPARTED,
		}
	end

	local function readPrepared(value: unknown): Prepared?
		local raw = tableFields(value)
		if raw == nil then
			return nil
		end
		local nameOk, displayName = policy.validateName(raw.displayName)
		if not nameOk or displayName == nil then
			return nil
		end
		local operationId = Value.opaque(raw.operationId, MAX_ID_BYTES)
		local characterId = Value.opaque(raw.characterId, MAX_ID_BYTES)
		local realmId = Value.opaque(raw.realmId, MAX_ID_BYTES)
		local peopleId = Value.opaque(raw.peopleId, MAX_ID_BYTES)
		local classId = Value.opaque(raw.classId, MAX_ID_BYTES)
		local appearancePresetId = Value.opaque(raw.appearancePresetId, MAX_ID_BYTES)
		local userId = Value.whole(raw.userId, 1, MAX_SAFE_INTEGER)
		local createdAtUnix = Value.whole(raw.createdAtUnix, 0, MAX_SAFE_INTEGER)
		local fence = Value.whole(raw.fence, 1, MAX_FENCE)
		local leaseRevision = Value.whole(raw.leaseRevision, 1, MAX_REVISION)
		if
			userId == nil
			or createdAtUnix == nil
			or fence == nil
			or leaseRevision == nil
			or operationId == nil
			or characterId == nil
			or realmId == nil
			or peopleId == nil
			or classId == nil
			or appearancePresetId == nil
		then
			return nil
		end
		return {
			userId = userId,
			displayName = displayName,
			createdAtUnix = createdAtUnix,
			fence = fence,
			leaseRevision = leaseRevision,
			operationId = operationId,
			characterId = characterId,
			realmId = realmId,
			peopleId = peopleId,
			classId = classId,
			appearancePresetId = appearancePresetId,
		}
	end

	local function fingerprint(candidate: unknown): string?
		local prepared = readPrepared(candidate)
		if prepared == nil then
			return nil
		end
		return segment(tostring(prepared.userId))
			.. segment(prepared.operationId)
			.. segment(prepared.characterId)
			.. segment(prepared.displayName)
			.. segment(prepared.realmId)
			.. segment(prepared.peopleId)
			.. segment(prepared.classId)
			.. segment(prepared.appearancePresetId)
			.. segment(tostring(prepared.createdAtUnix))
			.. segment(tostring(prepared.leaseRevision))
	end

	local function validCharacter(prepared: Prepared, displayName: string, stored: boolean?): boolean
		local roster = {
			schemaVersion = rosterRules.SCHEMA_VERSION,
			userId = prepared.userId,
			characters = {},
		}
		local value = {
			characterId = prepared.characterId,
			displayName = displayName,
			realmId = prepared.realmId,
			peopleId = prepared.peopleId,
			classId = prepared.classId,
			appearancePresetId = prepared.appearancePresetId,
			createdAtUnix = prepared.createdAtUnix,
			lastPlayedAtUnix = prepared.createdAtUnix,
			level = rosterRules.MIN_LEVEL,
			lastDestinationId = rosterRules.NEVER_DEPARTED,
		}
		local ok = pcall(function()
			if stored == true then
				rosterRules.validateStored({
					schemaVersion = roster.schemaVersion,
					userId = roster.userId,
					characters = { value },
				})
			else
				rosterRules.add(roster, value)
			end
		end)
		return ok
	end

	local function validate(candidate: unknown, stored: boolean?): State?
		local raw = Value.record(candidate, KNOWN_STATE_FIELDS, false, false)
		if raw == nil or raw.schemaVersion ~= SCHEMA_VERSION then
			return nil
		end
		local phase = raw.phase
		if
			phase ~= "prepared"
			and phase ~= "name_owned"
			and phase ~= "profile_prepared"
			and phase ~= "committed"
			and phase ~= "lease_released"
			and phase ~= "rolling_back"
			and phase ~= "aborted"
		then
			return nil
		end
		local revision = Value.whole(raw.revision, 0, MAX_REVISION)
		local fence = Value.whole(raw.fence, 1, MAX_FENCE)
		local lease = Value.whole(raw.leaseRevision, 1, MAX_REVISION)
		local initialFence = Value.whole(raw.initialFence, 1, MAX_FENCE)
		local initialLease = Value.whole(raw.initialLeaseRevision, 1, MAX_REVISION)
		local identity = Value.opaque(raw.fingerprint, MAX_FINGERPRINT_BYTES)
		if
			revision == nil
			or fence == nil
			or lease == nil
			or initialFence == nil
			or initialLease == nil
			or identity == nil
		then
			return nil
		end
		local prepared = readPrepared({
			userId = raw.userId,
			displayName = raw.displayName,
			createdAtUnix = raw.createdAtUnix,
			fence = initialFence,
			leaseRevision = initialLease,
			operationId = raw.operationId,
			characterId = raw.characterId,
			realmId = raw.realmId,
			peopleId = raw.peopleId,
			classId = raw.classId,
			appearancePresetId = raw.appearancePresetId,
		})
		if prepared == nil or prepared.displayName ~= raw.displayName or fingerprint(prepared) ~= identity then
			return nil
		end
		local rollback = raw.rollbackNeedsNameRelease
		if
			type(rollback) ~= "boolean"
			or (phase ~= "rolling_back" and phase ~= "aborted" and rollback)
			or not validCharacter(prepared, prepared.displayName, stored)
		then
			return nil
		end
		local state: State = {
			schemaVersion = SCHEMA_VERSION,
			userId = prepared.userId,
			displayName = prepared.displayName,
			createdAtUnix = prepared.createdAtUnix,
			fingerprint = identity,
			phase = phase,
			revision = revision,
			fence = fence,
			leaseRevision = lease,
			initialFence = initialFence,
			initialLeaseRevision = initialLease,
			rollbackNeedsNameRelease = rollback,
			operationId = prepared.operationId,
			characterId = prepared.characterId,
			realmId = prepared.realmId,
			peopleId = prepared.peopleId,
			classId = prepared.classId,
			appearancePresetId = prepared.appearancePresetId,
		}
		return state
	end

	local function rejected(state: State?, reason: string): Rejected
		return { ok = false, state = if state == nil then nil else copy(state), reason = reason }
	end

	local function accepted(state: State, replayed: boolean): Accepted
		return { ok = true, state = copy(state), replayed = replayed, reason = nil }
	end

	local function next(state: State, phase: Phase): State?
		if state.revision >= MAX_REVISION then
			return nil
		end
		local value = copy(state)
		value.phase = phase
		value.revision += 1
		return value
	end

	local function advance(state: State, phase: Phase, needsNameRelease: boolean?): Result
		local value = next(state, phase)
		if value == nil then
			return rejected(state, "revision_exhausted")
		end
		if needsNameRelease ~= nil then
			value.rollbackNeedsNameRelease = needsNameRelease
		end
		return accepted(value, false)
	end

	local function step(raw: unknown, candidate: unknown, phase: Phase, apply: (State, Value.Raw) -> Result): Result
		local state, event = validate(raw), tableFields(candidate)
		if state == nil then
			return rejected(nil, "malformed_state")
		end
		if state.phase ~= phase then
			return rejected(state, "phase_order")
		end
		local mismatch = matches(state, event)
		if mismatch ~= nil or event == nil then
			return rejected(state, mismatch or "malformed_event")
		end
		return apply(state, event)
	end

	local function prepare(existing: unknown, request: unknown): Result
		if type(request) ~= "table" then
			return rejected(nil, "malformed_request")
		end
		local candidate = readPrepared(request)
		if candidate == nil then
			return rejected(nil, "malformed_request")
		end
		local nameOk, displayName = policy.validateName(candidate.displayName)
		local identity = fingerprint(candidate)
		if not nameOk or displayName == nil or identity == nil or not validCharacter(candidate, displayName) then
			return rejected(nil, "malformed_request")
		end
		local current = validate(existing)
		if existing ~= nil and current == nil then
			return rejected(nil, "malformed_state")
		end
		if current ~= nil then
			if current.operationId == candidate.operationId and current.fingerprint ~= identity then
				return rejected(current, "receipt_conflict")
			end
			if current.operationId ~= candidate.operationId then
				return rejected(current, "creation_in_progress")
			end
			return accepted(current, true)
		end
		return accepted({
			schemaVersion = SCHEMA_VERSION,
			userId = candidate.userId,
			operationId = candidate.operationId,
			fingerprint = identity,
			characterId = candidate.characterId,
			displayName = displayName,
			realmId = candidate.realmId,
			peopleId = candidate.peopleId,
			classId = candidate.classId,
			appearancePresetId = candidate.appearancePresetId,
			createdAtUnix = candidate.createdAtUnix,
			phase = "prepared",
			revision = 0,
			fence = candidate.fence,
			leaseRevision = candidate.leaseRevision,
			initialFence = candidate.fence,
			initialLeaseRevision = candidate.leaseRevision,
			rollbackNeedsNameRelease = false,
		}, false)
	end

	local function plan(raw: unknown): Plan?
		local state = validate(raw)
		if state == nil then
			return nil
		end
		local base: Plan = { expectedRevision = state.revision, expectedFence = state.fence, kind = "" }
		if state.phase == "prepared" then
			base.kind = "claim_name"
			base.claim = {
				displayName = state.displayName,
				userId = state.userId,
				characterId = state.characterId,
				claimedAtUnix = state.createdAtUnix,
				schemaVersion = nameregistry.SCHEMA_VERSION,
			}
			return base
		elseif state.phase == "name_owned" then
			base.kind = "prepare_profile"
		elseif state.phase == "profile_prepared" then
			base.kind = "commit_roster"
			base.character = character(state)
			return base
		elseif state.phase == "committed" then
			base.kind = "release_lease"
			return base
		elseif state.phase == "rolling_back" then
			base.kind = "rollback_precommit"
			base.claim = {
				displayName = state.displayName,
				userId = state.userId,
				characterId = state.characterId,
				claimedAtUnix = state.createdAtUnix,
				schemaVersion = nameregistry.SCHEMA_VERSION,
			}
			return base
		end
		return nil
	end

	local function observeName(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "prepared", function(state: State, event: Value.Raw): Result
			if event.readback == nil then
				return rejected(state, "readback_absent")
			end
			local success, _, status = pcall(function()
				return nameregistry.claim(event.readback, assert(plan(state)).claim)
			end)
			if not success then
				if futureVersion(event.readback, nameregistry.SCHEMA_VERSION) then
					return rejected(state, "future_readback")
				end
				return rejected(state, "malformed_readback")
			end
			if status == "owned" then
				return advance(state, "name_owned", false)
			end
			return rejected(state, "foreign_collision")
		end)
	end

	local function observeProfile(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "name_owned", function(state: State, event: Value.Raw): Result
			if event.readback == nil then
				return rejected(state, "readback_absent")
			end
			local receipt = receiptMatches(state, event.readback, "prepared")
			if receipt ~= nil then
				return rejected(state, receipt)
			end
			return advance(state, "profile_prepared")
		end)
	end

	local equal = Codec.equalData

	local function observeRoster(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "profile_prepared", function(state: State, event: Value.Raw): Result
			if event.readback == nil then
				return rejected(state, "readback_absent")
			end
			local baseOk, base = pcall(rosterRules.validate, event.base)
			local readbackOk, readback = pcall(rosterRules.validate, event.readback)
			if not baseOk or not readbackOk then
				if futureVersion(event.readback, rosterRules.SCHEMA_VERSION) then
					return rejected(state, "future_readback")
				end
				return rejected(state, "malformed_readback")
			end
			if base.userId ~= state.userId or readback.userId ~= state.userId then
				return rejected(state, "foreign_collision")
			end
			local desiredOk, desired = pcall(rosterRules.add, base, character(state))
			if not desiredOk then
				return rejected(state, "roster_conflict")
			end
			if not equal(desired, readback) then
				return rejected(state, "readback_mismatch")
			end
			return advance(state, "committed")
		end)
	end

	local function requestRollback(raw: unknown, candidate: unknown): Result
		local event = tableFields(candidate)
		local state = validate(raw)
		if state == nil then
			return rejected(nil, "malformed_state")
		end
		if state.phase == "committed" or state.phase == "lease_released" then
			return rejected(state, "postcommit_compensation_forbidden")
		end
		if state.phase ~= "prepared" and state.phase ~= "name_owned" and state.phase ~= "profile_prepared" then
			return rejected(state, "phase_order")
		end
		local mismatch = matches(state, event)
		if mismatch ~= nil or event == nil then
			return rejected(state, mismatch or "malformed_event")
		end
		local receipt = receiptMatches(state, event.readback, "acknowledged")
		if receipt ~= nil then
			return rejected(state, receipt)
		end
		return advance(state, "rolling_back", state.phase ~= "prepared")
	end

	local function observeRollback(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "rolling_back", function(state: State, event: Value.Raw): Result
			local profile = receiptMatches(state, event.profileReadback, "aborted")
			if profile ~= nil then
				return rejected(state, profile)
			end
			if state.rollbackNeedsNameRelease then
				if event.nameReadbackReceived ~= true then
					return rejected(state, "readback_absent")
				end
				if event.nameReadback == nil then
					return advance(state, "aborted")
				end
				local success, _, status = pcall(function()
					return nameregistry.release(event.nameReadback, state.userId, state.characterId)
				end)
				if not success then
					return rejected(state, "malformed_readback")
				end
				if status == "released" then
					return rejected(state, "name_still_owned")
				end
			end
			return advance(state, "aborted")
		end)
	end

	local function observeLeaseRelease(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "committed", function(state: State, event: Value.Raw): Result
			local receipt = Transition.releaseMatches(state, event.readback)
			if receipt ~= nil then
				return rejected(state, receipt)
			end
			return advance(state, "lease_released")
		end)
	end

	local function takeover(raw: unknown, candidate: unknown): Result
		local event = tableFields(candidate)
		local state = validate(raw)
		if state == nil then
			return rejected(nil, "malformed_state")
		end
		if state.phase == "lease_released" then
			return rejected(state, "phase_order")
		end
		local mismatch = matches(state, event)
		if mismatch ~= nil or event == nil then
			return rejected(state, mismatch or "malformed_event")
		end
		local custody, refusal = Transition.takeover(state, event)
		if custody == nil then
			return rejected(state, refusal)
		end
		local value = copy(state)
		value.revision += 1
		value.fence, value.leaseRevision = custody.fence, custody.leaseRevision
		return accepted(value, false)
	end

	return table.freeze({
		prepare = prepare,
		plan = plan,
		observeName = observeName,
		observeProfile = observeProfile,
		observeRoster = observeRoster,
		requestRollback = requestRollback,
		observeRollback = observeRollback,
		observeLeaseRelease = observeLeaseRelease,
		takeover = takeover,
		validate = function(candidate: unknown): State?
			return validate(candidate)
		end,
		validateStored = function(candidate: unknown): State?
			return validate(candidate, true)
		end,
		fingerprint = fingerprint,
		copy = copy,
		SCHEMA_VERSION = SCHEMA_VERSION,
		MAX_REVISION = MAX_REVISION,
		MAX_FENCE = MAX_FENCE,
		MAX_SAFE_INTEGER = MAX_SAFE_INTEGER,
	})
end

return table.freeze({ create = create })
