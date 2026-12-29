--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")

local NameRegistry = require("./name-claims")
local Policy = require("./policy")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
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
	local MAX_ID_BYTES = Transition.MAX_ID_BYTES
	local PHASES: { [string]: Phase } = {
		prepared = "prepared",
		roster_removed = "roster_removed",
		name_released = "name_released",
		lease_released = "lease_released",
		rolling_back = "rolling_back",
		aborted = "aborted",
	}
	local PLANS: { [string]: string } = {
		prepared = "remove_roster",
		roster_removed = "release_name",
		name_released = "release_lease",
		rolling_back = "rollback_deletion",
	}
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

	local need = Read.need
	local futureVersion = Transition.futureVersion

	local function copy(state: State): State
		return table.clone(state)
	end

	local function readPrepared(value: unknown): Prepared?
		return Read.from(Value.raw(value), function(raw): Prepared
			local nameOk, displayName = policy.validateName(raw.displayName)
			Read.check(nameOk and raw.characterId ~= displayName)
			return {
				userId = need(Value.whole(raw.userId, 1, MAX_SAFE_INTEGER)),
				displayName = need(displayName),
				requestedAtUnix = need(Value.whole(raw.requestedAtUnix, 0, MAX_SAFE_INTEGER)),
				fence = need(Value.whole(raw.fence, 1, MAX_FENCE)),
				leaseRevision = need(Value.whole(raw.leaseRevision, 1, MAX_REVISION)),
				operationId = need(Value.opaque(raw.operationId, MAX_ID_BYTES)),
				characterId = need(Value.opaque(raw.characterId, MAX_ID_BYTES)),
			}
		end)
	end

	local function mark(prepared: Prepared): string
		return Receipts.fingerprint(
			prepared.userId,
			prepared.operationId,
			prepared.characterId,
			prepared.displayName,
			prepared.requestedAtUnix,
			prepared.leaseRevision
		)
	end

	local function fingerprint(candidate: unknown): string?
		local prepared = readPrepared(candidate)
		return if prepared == nil then nil else mark(prepared)
	end

	local function assemble(prepared: Prepared, held: Transition.Custodies, phase: Phase): State
		return {
			schemaVersion = SCHEMA_VERSION,
			userId = prepared.userId,
			operationId = prepared.operationId,
			fingerprint = held.fingerprint,
			characterId = prepared.characterId,
			displayName = prepared.displayName,
			requestedAtUnix = prepared.requestedAtUnix,
			phase = phase,
			revision = held.revision,
			fence = held.fence,
			leaseRevision = held.leaseRevision,
			initialFence = held.initialFence,
			initialLeaseRevision = held.initialLeaseRevision,
		}
	end

	local function validate(candidate: unknown): State?
		return Read.from(Value.record(candidate, KNOWN_STATE_FIELDS, false, false), function(raw): State
			local phase, held = need(Read.lookup(PHASES, raw.phase)), need(Transition.custodies(raw))
			local source = table.clone(raw)
			source.fence, source.leaseRevision = held.initialFence, held.initialLeaseRevision
			local prepared = need(readPrepared(source))
			Read.check(
				raw.schemaVersion == SCHEMA_VERSION
					and prepared.displayName == raw.displayName
					and mark(prepared) == held.fingerprint
			)
			return assemble(prepared, held, phase)
		end)
	end

	local saga = Transition.saga({
		held = function(state: State): Transition.Phased
			return state
		end,
		copy = copy,
		validate = validate,
		revise = function(state: State, phase: Phase?, custody: Transition.Custody)
			state.phase = phase or state.phase
			state.revision += 1
			state.fence, state.leaseRevision = custody.fence, custody.leaseRevision
		end,
		busy = "deletion_in_progress",
		committed = Fields.set("roster_removed", "name_released", "lease_released"),
		committedReason = "postremoval_compensation_forbidden",
		open = Fields.set("prepared"),
	})
	local rejected, advance, step = saga.rejected, saga.advance, saga.step

	local function start(request: unknown): State?
		local prepared = readPrepared(request)
		return if prepared == nil
			then nil
			else assemble(prepared, {
				fingerprint = mark(prepared),
				revision = 0,
				fence = prepared.fence,
				leaseRevision = prepared.leaseRevision,
				initialFence = prepared.fence,
				initialLeaseRevision = prepared.leaseRevision,
			}, "prepared")
	end

	local function plan(raw: unknown): Plan?
		local state = validate(raw)
		local kind = if state ~= nil then PLANS[state.phase] else nil
		if state == nil or kind == nil then
			return nil
		end
		return {
			expectedRevision = state.revision,
			expectedFence = state.fence,
			kind = kind,
			characterId = if kind == "remove_roster" then state.characterId else nil,
			release = if kind == "release_name"
				then { displayName = state.displayName, userId = state.userId, characterId = state.characterId }
				else nil,
		}
	end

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
			if not Codec.equalData(desired, readback) then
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
					policy.registryKey(assert(Value.raw(event.readback)).displayName)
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

	local function prepare(existing: unknown, request: unknown): Result
		return saga.prepare(existing, request, start)
	end

	local function observeLeaseRelease(raw: unknown, candidate: unknown): Result
		return saga.release(raw, candidate, "name_released", "lease_released")
	end

	local function requestRollback(raw: unknown, candidate: unknown): Result
		return saga.rollback(raw, candidate, "rolling_back")
	end

	local function observeRollback(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "rolling_back", function(state: State, event: Value.Raw): Result
			return saga.acknowledge(state, event.readback, "aborted", "aborted")
		end)
	end

	local function takeover(raw: unknown, candidate: unknown): Result
		return saga.takeover(raw, candidate)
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
