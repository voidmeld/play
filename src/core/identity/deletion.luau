--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")

local NameRegistry = require("./name-claims")
local Policy = require("./policy")
local Roster = require("./roster")
local Transition = require("../internal/transition")
local Value = require("../../kernel/value")

export type Phase = "prepared" | "roster_removed" | "name_released" | "lease_released" | "rolling_back" | "aborted"
export type State = {
	schemaVersion: number,
	userId: number,
	operationId: string,
	fingerprint: string,
	characterId: string,
	displayName: string,
	requestedAtUnix: number,
	phase: Phase,
	revision: number,
	fence: number,
	leaseRevision: number,
	initialFence: number,
	initialLeaseRevision: number,
}
export type Prepared = {
	userId: number,
	operationId: string,
	characterId: string,
	displayName: string,
	requestedAtUnix: number,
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
	characterId: string?,
	release: { displayName: string, userId: number, characterId: string }?,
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
		"requestedAtUnix",
		"phase",
		"revision",
		"fence",
		"leaseRevision",
		"initialFence",
		"initialLeaseRevision"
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
			requestedAtUnix = state.requestedAtUnix,
			phase = state.phase,
			revision = state.revision,
			fence = state.fence,
			leaseRevision = state.leaseRevision,
			initialFence = state.initialFence,
			initialLeaseRevision = state.initialLeaseRevision,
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
		local userId = Value.whole(raw.userId, 1, MAX_SAFE_INTEGER)
		local requestedAtUnix = Value.whole(raw.requestedAtUnix, 0, MAX_SAFE_INTEGER)
		local fence = Value.whole(raw.fence, 1, MAX_FENCE)
		local leaseRevision = Value.whole(raw.leaseRevision, 1, MAX_REVISION)
		if
			userId == nil
			or requestedAtUnix == nil
			or fence == nil
			or leaseRevision == nil
			or operationId == nil
			or characterId == nil
			or characterId == displayName
		then
			return nil
		end
		return {
			userId = userId,
			displayName = displayName,
			requestedAtUnix = requestedAtUnix,
			fence = fence,
			leaseRevision = leaseRevision,
			operationId = operationId,
			characterId = characterId,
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
			.. segment(tostring(prepared.requestedAtUnix))
			.. segment(tostring(prepared.leaseRevision))
	end

	local function validate(candidate: unknown): State?
		local raw = Value.record(candidate, KNOWN_STATE_FIELDS, false, false)
		if raw == nil or raw.schemaVersion ~= SCHEMA_VERSION then
			return nil
		end
		local phase = raw.phase
		if
			phase ~= "prepared"
			and phase ~= "roster_removed"
			and phase ~= "name_released"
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
			requestedAtUnix = raw.requestedAtUnix,
			fence = initialFence,
			leaseRevision = initialLease,
			operationId = raw.operationId,
			characterId = raw.characterId,
		})
		if prepared == nil or prepared.displayName ~= raw.displayName or fingerprint(prepared) ~= identity then
			return nil
		end
		local state: State = {
			schemaVersion = SCHEMA_VERSION,
			userId = prepared.userId,
			displayName = prepared.displayName,
			requestedAtUnix = prepared.requestedAtUnix,
			fingerprint = identity,
			phase = phase,
			revision = revision,
			fence = fence,
			leaseRevision = lease,
			initialFence = initialFence,
			initialLeaseRevision = initialLease,
			operationId = prepared.operationId,
			characterId = prepared.characterId,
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

	local function advance(state: State, phase: Phase): Result
		local value = next(state, phase)
		if value == nil then
			return rejected(state, "revision_exhausted")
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
		if not nameOk or displayName == nil or identity == nil then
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
				return rejected(current, "deletion_in_progress")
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
			requestedAtUnix = candidate.requestedAtUnix,
			phase = "prepared",
			revision = 0,
			fence = candidate.fence,
			leaseRevision = candidate.leaseRevision,
			initialFence = candidate.fence,
			initialLeaseRevision = candidate.leaseRevision,
		}, false)
	end

	local function plan(raw: unknown): Plan?
		local state = validate(raw)
		if state == nil then
			return nil
		end
		local base: Plan = { expectedRevision = state.revision, expectedFence = state.fence, kind = "" }
		if state.phase == "prepared" then
			base.kind = "remove_roster"
			base.characterId = state.characterId
			return base
		elseif state.phase == "roster_removed" then
			base.kind = "release_name"
			base.release = {
				displayName = state.displayName,
				userId = state.userId,
				characterId = state.characterId,
			}
			return base
		elseif state.phase == "name_released" then
			base.kind = "release_lease"
			return base
		elseif state.phase == "rolling_back" then
			base.kind = "rollback_deletion"
			return base
		end
		return nil
	end

	local equal = Codec.equalData

	local function observeRoster(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "prepared", function(state: State, event: Value.Raw): Result
			if event.readback == nil then
				return rejected(state, "readback_absent")
			end
			local baseOk, base = pcall(rosterRules.validateStored, event.base)
			local readbackOk, readback = pcall(rosterRules.validateStored, event.readback)
			if not baseOk or not readbackOk then
				if futureVersion(event.readback, rosterRules.SCHEMA_VERSION) then
					return rejected(state, "future_readback")
				end
				return rejected(state, "malformed_readback")
			end
			if base.userId ~= state.userId or readback.userId ~= state.userId then
				return rejected(state, "foreign_collision")
			end
			local removedOk, desired, removed = pcall(rosterRules.removeStored, base, state.characterId)
			if not removedOk then
				return rejected(state, "character_absent")
			end
			if removed.displayName ~= state.displayName then
				return rejected(state, "foreign_collision")
			end
			if not equal(desired, readback) then
				return rejected(state, "readback_mismatch")
			end
			return advance(state, "roster_removed")
		end)
	end

	local function observeNameRelease(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "roster_removed", function(state: State, event: Value.Raw): Result
			if event.readbackReceived ~= true then
				return rejected(state, "readback_absent")
			end
			if event.readback ~= nil then
				local success, _, status = pcall(function()
					return nameregistry.release(event.readback, state.userId, state.characterId)
				end)
				if not success then
					if futureVersion(event.readback, nameregistry.SCHEMA_VERSION) then
						return rejected(state, "future_readback")
					end
					return rejected(state, "malformed_readback")
				end
				if
					policy.registryKey(assert(tableFields(event.readback)).displayName)
					~= policy.registryKey(state.displayName)
				then
					return rejected(state, "readback_mismatch")
				end
				if status == "released" then
					return rejected(state, "name_still_owned")
				end
			end
			return advance(state, "name_released")
		end)
	end

	local function observeLeaseRelease(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "name_released", function(state: State, event: Value.Raw): Result
			local receipt = Transition.releaseMatches(state, event.readback)
			if receipt ~= nil then
				return rejected(state, receipt)
			end
			return advance(state, "lease_released")
		end)
	end

	local function requestRollback(raw: unknown, candidate: unknown): Result
		local event = tableFields(candidate)
		local state = validate(raw)
		if state == nil then
			return rejected(nil, "malformed_state")
		end
		if state.phase == "roster_removed" or state.phase == "name_released" or state.phase == "lease_released" then
			return rejected(state, "postremoval_compensation_forbidden")
		end
		if state.phase ~= "prepared" then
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
		return advance(state, "rolling_back")
	end

	local function observeRollback(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "rolling_back", function(state: State, event: Value.Raw): Result
			local receipt = receiptMatches(state, event.readback, "aborted")
			if receipt ~= nil then
				return rejected(state, receipt)
			end
			return advance(state, "aborted")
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
		observeRoster = observeRoster,
		observeNameRelease = observeNameRelease,
		observeLeaseRelease = observeLeaseRelease,
		requestRollback = requestRollback,
		observeRollback = observeRollback,
		takeover = takeover,
		validate = validate,
		fingerprint = fingerprint,
		copy = copy,
		SCHEMA_VERSION = SCHEMA_VERSION,
		MAX_REVISION = MAX_REVISION,
		MAX_FENCE = MAX_FENCE,
		MAX_SAFE_INTEGER = MAX_SAFE_INTEGER,
	})
end

return table.freeze({ create = create })
