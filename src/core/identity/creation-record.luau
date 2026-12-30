--!strict
--!native

local Creation = require("./creation")
local Fields = require("../internal/fields")
local Modes = require("./internal/modes")
local Policy = require("./policy")
local Read = require("../internal/read")
local Roster = require("./roster")
local Transition = require("../internal/transition")
local Trust = require("../internal/trust")
local Value = require("../../kernel/value")

export type Seed = {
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
	preparedRevision: number,
	fence: number,
	leaseRevision: number,
}
export type Receipt = {
	schemaVersion: number,
	userId: number,
	operationId: string,
	fingerprint: string,
	characterId: string,
	committedRevision: number,
	fence: number,
	leaseRevision: number,
}

local function create(policy: Policy.Policy)
	local rosterRules = Roster.create(policy)
	local creation = Creation.create(policy)

	local Record = {}

	Record.SCHEMA_VERSION = 1
	Record.MAX_SAFE_INTEGER = creation.MAX_SAFE_INTEGER
	Record.MAX_REVISION = creation.MAX_REVISION
	Record.MAX_FENCE = creation.MAX_FENCE
	Record.MAX_ID_BYTES = 128
	Record.MAX_FINGERPRINT_BYTES = 2048

	local SEED_FIELDS: { [string]: boolean } = Fields.set(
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
		"preparedRevision",
		"fence",
		"leaseRevision"
	)

	local RECEIPT_FIELDS: { [string]: boolean } = Fields.set(
		"schemaVersion",
		"userId",
		"operationId",
		"fingerprint",
		"characterId",
		"committedRevision",
		"fence",
		"leaseRevision"
	)

	local need = Read.need

	local function id(value: unknown): string
		return need(Value.opaque(value, Record.MAX_ID_BYTES))
	end

	local validate = Modes(function(candidate: unknown, stored: boolean): Seed?
		return Read.from(Value.record(candidate, SEED_FIELDS, true), function(raw): Seed
			Read.check(raw.schemaVersion == Record.SCHEMA_VERSION)
			local displayName, fingerprint = raw.displayName, raw.fingerprint
			local seed: Seed = {
				schemaVersion = Record.SCHEMA_VERSION,
				userId = need(Value.whole(raw.userId, 1, Record.MAX_SAFE_INTEGER)),
				operationId = id(raw.operationId),
				characterId = id(raw.characterId),
				realmId = id(raw.realmId),
				peopleId = id(raw.peopleId),
				classId = id(raw.classId),
				appearancePresetId = id(raw.appearancePresetId),
				displayName = need(if type(displayName) == "string" then displayName else nil),
				fingerprint = need(if type(fingerprint) == "string" then fingerprint else nil),
				createdAtUnix = need(Value.whole(raw.createdAtUnix, 0, Record.MAX_SAFE_INTEGER)),
				preparedRevision = need(Value.whole(raw.preparedRevision, 0, Record.MAX_REVISION)),
				fence = need(Value.whole(raw.fence, 1, Record.MAX_FENCE)),
				leaseRevision = need(Value.whole(raw.leaseRevision, 1, Record.MAX_REVISION)),
			}
			Read.check(creation.fingerprint(seed) == fingerprint)
			Read.check((pcall(if stored then rosterRules.validateStored else rosterRules.validate, {
				schemaVersion = rosterRules.SCHEMA_VERSION,
				userId = seed.userId,
				characters = { Transition.newcomer(seed, rosterRules.MIN_LEVEL) },
			})))
			return seed
		end)
	end)

	local validateReceipt = Trust(function(candidate: unknown): Receipt?
		return Read.from(Value.record(candidate, RECEIPT_FIELDS, true), function(raw): Receipt
			Read.check(raw.schemaVersion == Record.SCHEMA_VERSION)
			return {
				schemaVersion = Record.SCHEMA_VERSION,
				userId = need(Value.whole(raw.userId, 1, Record.MAX_SAFE_INTEGER)),
				operationId = id(raw.operationId),
				fingerprint = need(Value.opaque(raw.fingerprint, Record.MAX_FINGERPRINT_BYTES)),
				characterId = id(raw.characterId),
				committedRevision = need(Value.whole(raw.committedRevision, 0, Record.MAX_REVISION)),
				fence = need(Value.whole(raw.fence, 1, Record.MAX_FENCE)),
				leaseRevision = need(Value.whole(raw.leaseRevision, 1, Record.MAX_REVISION)),
			}
		end)
	end)

	local function transaction(raw: unknown, phase: Creation.Phase): Creation.State?
		local state = if Value.hasMetatable(raw) then nil else creation.validate(raw)
		return if state ~= nil and state.phase == phase then state else nil
	end

	function Record.validate(candidate: unknown): Seed?
		return validate(candidate)
	end

	function Record.validateStored(candidate: unknown): Seed?
		return validate(candidate, true)
	end

	function Record.copy(raw: unknown): Seed?
		return Record.validate(raw)
	end

	function Record.fromTransaction(raw: unknown): Seed?
		local state = transaction(raw, "profile_prepared")
		if state == nil then
			return nil
		end
		return Record.validate({
			schemaVersion = Record.SCHEMA_VERSION,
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
			preparedRevision = state.revision,
			fence = state.initialFence,
			leaseRevision = state.initialLeaseRevision,
		})
	end

	function Record.validateReceipt(candidate: unknown): Receipt?
		return validateReceipt(candidate)
	end

	function Record.copyReceipt(raw: unknown): Receipt?
		return Record.validateReceipt(raw)
	end

	function Record.receiptFromTransaction(raw: unknown): Receipt?
		local state = transaction(raw, "committed")
		if state == nil then
			return nil
		end
		return Record.validateReceipt({
			schemaVersion = Record.SCHEMA_VERSION,
			userId = state.userId,
			operationId = state.operationId,
			fingerprint = state.fingerprint,
			characterId = state.characterId,
			committedRevision = state.revision,
			fence = state.initialFence,
			leaseRevision = state.initialLeaseRevision,
		})
	end

	function Record.receiptMatchesSeed(receiptRaw: unknown, seedRaw: unknown, stored: boolean?): boolean
		local receipt = validateReceipt(receiptRaw)
		local seed = validate(seedRaw, stored)
		return receipt ~= nil
			and seed ~= nil
			and receipt.userId == seed.userId
			and receipt.operationId == seed.operationId
			and receipt.fingerprint == seed.fingerprint
			and receipt.characterId == seed.characterId
			and receipt.fence == seed.fence
			and receipt.leaseRevision == seed.leaseRevision
			and seed.preparedRevision < Record.MAX_REVISION
			and receipt.committedRevision == seed.preparedRevision + 1
	end

	function Record.matchesTransaction(seedRaw: unknown, candidate: unknown, stored: boolean?): boolean
		local seed = validate(seedRaw, stored)
		if seed == nil or Value.hasMetatable(candidate) then
			return false
		end
		local state = if stored == true then creation.validateStored(candidate) else creation.validate(candidate)
		return state ~= nil
			and seed.userId == state.userId
			and seed.operationId == state.operationId
			and seed.fingerprint == state.fingerprint
			and seed.characterId == state.characterId
			and seed.displayName == state.displayName
			and seed.realmId == state.realmId
			and seed.peopleId == state.peopleId
			and seed.classId == state.classId
			and seed.appearancePresetId == state.appearancePresetId
			and seed.createdAtUnix == state.createdAtUnix
	end

	function Record.seedMatchesReceipt(seedRaw: unknown, receiptRaw: unknown): boolean
		return Record.receiptMatchesSeed(receiptRaw, seedRaw)
	end

	return table.freeze(Record)
end

return table.freeze({ create = create })
