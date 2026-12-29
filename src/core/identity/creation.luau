--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")

local NameRegistry = require("./name-claims")
local Policy = require("./policy")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local Roster = require("./roster")
local Shape = require("../internal/shape")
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
	local MAX_ID_BYTES = Transition.MAX_ID_BYTES
	local PHASES: { [string]: Phase } = {
		prepared = "prepared",
		name_owned = "name_owned",
		profile_prepared = "profile_prepared",
		committed = "committed",
		lease_released = "lease_released",
		rolling_back = "rolling_back",
		aborted = "aborted",
	}
	local PLANS: { [string]: string } = {
		prepared = "claim_name",
		profile_prepared = "commit_roster",
		committed = "release_lease",
		rolling_back = "rollback_precommit",
	}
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

	local need = Read.need
	local futureVersion = Transition.futureVersion

	local function copy(state: State): State
		return table.clone(state)
	end

	local function character(state: State): RosterCharacter
		return Transition.newcomer(state, rosterRules.MIN_LEVEL)
	end

	local function readPrepared(value: unknown): Prepared?
		return Read.from(Value.raw(value), function(raw): Prepared
			local nameOk, displayName = policy.validateName(raw.displayName)
			Read.check(nameOk)
			local function id(field: unknown): string
				return need(Value.opaque(field, MAX_ID_BYTES))
			end
			return {
				userId = need(Value.whole(raw.userId, 1, MAX_SAFE_INTEGER)),
				displayName = need(displayName),
				createdAtUnix = need(Value.whole(raw.createdAtUnix, 0, MAX_SAFE_INTEGER)),
				fence = need(Value.whole(raw.fence, 1, MAX_FENCE)),
				leaseRevision = need(Value.whole(raw.leaseRevision, 1, MAX_REVISION)),
				operationId = id(raw.operationId),
				characterId = id(raw.characterId),
				realmId = id(raw.realmId),
				peopleId = id(raw.peopleId),
				classId = id(raw.classId),
				appearancePresetId = id(raw.appearancePresetId),
			}
		end)
	end

	local function mark(prepared: Prepared): string
		return Receipts.fingerprint(
			prepared.userId,
			prepared.operationId,
			prepared.characterId,
			prepared.displayName,
			prepared.realmId,
			prepared.peopleId,
			prepared.classId,
			prepared.appearancePresetId,
			prepared.createdAtUnix,
			prepared.leaseRevision
		)
	end

	local function fingerprint(candidate: unknown): string?
		local prepared = readPrepared(candidate)
		return if prepared == nil then nil else mark(prepared)
	end

	local function validCharacter(state: State, stored: boolean?): boolean
		local ok = pcall(function()
			local roster = { schemaVersion = rosterRules.SCHEMA_VERSION, userId = state.userId, characters = {} }
			if stored == true then
				rosterRules.validateStored({
					schemaVersion = roster.schemaVersion,
					userId = roster.userId,
					characters = { character(state) },
				})
			else
				rosterRules.add(roster, character(state))
			end
		end)
		return ok
	end

	local function assemble(prepared: Prepared, held: Transition.Custodies, phase: Phase, rollback: boolean): State
		return {
			schemaVersion = SCHEMA_VERSION,
			userId = prepared.userId,
			operationId = prepared.operationId,
			fingerprint = held.fingerprint,
			characterId = prepared.characterId,
			displayName = prepared.displayName,
			realmId = prepared.realmId,
			peopleId = prepared.peopleId,
			classId = prepared.classId,
			appearancePresetId = prepared.appearancePresetId,
			createdAtUnix = prepared.createdAtUnix,
			phase = phase,
			revision = held.revision,
			fence = held.fence,
			leaseRevision = held.leaseRevision,
			initialFence = held.initialFence,
			initialLeaseRevision = held.initialLeaseRevision,
			rollbackNeedsNameRelease = rollback,
		}
	end

	local function validate(candidate: unknown, stored: boolean?): State?
		return Read.from(Value.record(candidate, KNOWN_STATE_FIELDS, false, false), function(raw): State
			local phase, held = need(Read.lookup(PHASES, raw.phase)), need(Transition.custodies(raw))
			local source = table.clone(raw)
			source.fence, source.leaseRevision = held.initialFence, held.initialLeaseRevision
			local prepared, rollback = need(readPrepared(source)), need(Shape.boolean(raw.rollbackNeedsNameRelease))
			Read.check(
				raw.schemaVersion == SCHEMA_VERSION
					and prepared.displayName == raw.displayName
					and mark(prepared) == held.fingerprint
			)
			local state = assemble(prepared, held, phase, rollback)
			Read.check(
				(phase == "rolling_back" or phase == "aborted" or not rollback) and validCharacter(state, stored)
			)
			return state
		end)
	end

	local saga = Transition.saga({
		held = function(state: State): Transition.Phased
			return state
		end,
		copy = copy,
		validate = function(candidate: unknown): State?
			return validate(candidate)
		end,
		revise = function(state: State, phase: Phase?, custody: Transition.Custody)
			if phase == "rolling_back" then
				state.rollbackNeedsNameRelease = state.phase ~= "prepared"
			end
			state.phase = phase or state.phase
			state.revision += 1
			state.fence, state.leaseRevision = custody.fence, custody.leaseRevision
		end,
		busy = "creation_in_progress",
		committed = Fields.set("committed", "lease_released"),
		committedReason = "postcommit_compensation_forbidden",
		open = Fields.set("prepared", "name_owned", "profile_prepared"),
	})
	local rejected, advance, step = saga.rejected, saga.advance, saga.step

	local function start(request: unknown): State?
		local prepared = readPrepared(request)
		if prepared == nil then
			return nil
		end
		local state = assemble(prepared, {
			fingerprint = mark(prepared),
			revision = 0,
			fence = prepared.fence,
			leaseRevision = prepared.leaseRevision,
			initialFence = prepared.fence,
			initialLeaseRevision = prepared.leaseRevision,
		}, "prepared", false)
		return if validCharacter(state) then state else nil
	end

	local function claimOf(state: State): NameClaim
		return {
			displayName = state.displayName,
			userId = state.userId,
			characterId = state.characterId,
			claimedAtUnix = state.createdAtUnix,
			schemaVersion = nameregistry.SCHEMA_VERSION,
		}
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
			claim = if kind == "claim_name" or kind == "rollback_precommit" then claimOf(state) else nil,
			character = if kind == "commit_roster" then character(state) else nil,
		}
	end

	local function observeName(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "prepared", function(state: State, event: Value.Raw): Result
			if event.readback == nil then
				return rejected(state, "readback_absent")
			end
			local success, _, status = pcall(function()
				return nameregistry.claim(event.readback, claimOf(state))
			end)
			if not success then
				if futureVersion(event.readback, nameregistry.SCHEMA_VERSION) then
					return rejected(state, "future_readback")
				end
				return rejected(state, "malformed_readback")
			end
			if status == "owned" then
				return advance(state, "name_owned")
			end
			return rejected(state, "foreign_collision")
		end)
	end

	local function observeProfile(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "name_owned", function(state: State, event: Value.Raw): Result
			if event.readback == nil then
				return rejected(state, "readback_absent")
			end
			return saga.acknowledge(state, event.readback, "prepared", "profile_prepared")
		end)
	end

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
			if not Codec.equalData(desired, readback) then
				return rejected(state, "readback_mismatch")
			end
			return advance(state, "committed")
		end)
	end

	local function observeRollback(raw: unknown, candidate: unknown): Result
		return step(raw, candidate, "rolling_back", function(state: State, event: Value.Raw): Result
			local profile = Transition.receiptMatches(state, event.profileReadback, "aborted")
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

	local function prepare(existing: unknown, request: unknown): Result
		return saga.prepare(existing, request, start)
	end

	local function requestRollback(raw: unknown, candidate: unknown): Result
		return saga.rollback(raw, candidate, "rolling_back")
	end

	local function observeLeaseRelease(raw: unknown, candidate: unknown): Result
		return saga.release(raw, candidate, "committed", "lease_released")
	end

	local function takeover(raw: unknown, candidate: unknown): Result
		return saga.takeover(raw, candidate)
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
