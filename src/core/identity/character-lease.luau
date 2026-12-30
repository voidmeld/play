--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Kernel = require("../../kernel/lease")
local Read = require("../internal/read")
local Value = require("../../kernel/value")

export type Record = CharacterLeaseRecord

export type Retirement = {
	operationId: string,
	fingerprint: string,
	fence: number,
	retiredAtUnix: number,
}

export type Arrival = {
	sessionId: string,
	acquisitionId: string,
	fence: number,
	arrivedAtUnix: number,
}

export type CharacterLeaseRecord = {
	schemaVersion: number,
	revision: number,
	characterId: string,
	zoneId: string?,
	sessionId: string?,
	acquisitionId: string?,
	expiresAt: number,
	retirement: Retirement | false,
	arrival: Arrival | false,
}

export type Witness = {
	characterId: string,
	operationId: string,
	fingerprint: string,
	fence: number,
	atUnix: number,
}

export type Claim = {
	characterId: string,
	sessionId: string,
	acquisitionId: string,
	revision: number,
	fence: number,
	atUnix: number,
}

export type Config = {
	read schemaVersion: number,
	read maxRevision: number,
	read maxTime: number,
	read maxFence: number,
	read characterIdLimit: number,
	read zoneIdLimit: number,
	read sessionIdLimit: number,
	read acquisitionIdLimit: number,
	read operationIdLimit: number,
	read fingerprintLimit: number,
	read migrate: (unknown) -> unknown,
}

export type API = {
	read SCHEMA_VERSION: number,
	read MAX_REVISION: number,
	read MAX_TIME: number,
	read MAX_FENCE: number,
	read retirementOf: (record: CharacterLeaseRecord) -> Retirement?,
	read arrivalOf: (record: CharacterLeaseRecord) -> Arrival?,
	read copy: (stored: unknown) -> (CharacterLeaseRecord?, string?),
	read create: (characterId: string) -> (CharacterLeaseRecord?, string?),
	read equal: (left: unknown, right: unknown) -> boolean,
	read witness: (raw: unknown) -> (Witness?, string?),
	read claim: (raw: unknown) -> (Claim?, string?),
	read retire: (raw: unknown, rawWitness: unknown) -> (CharacterLeaseRecord?, string),
	read restore: (raw: unknown, rawWitness: unknown) -> (CharacterLeaseRecord?, string),
	read arrive: (raw: unknown, rawClaim: unknown) -> (CharacterLeaseRecord?, string),
	read retired: (raw: unknown) -> boolean,
}

local function create(config: Config): API
	config = table.freeze(table.clone(config))
	for _, value in
		{
			config.schemaVersion,
			config.maxRevision,
			config.maxFence,
			config.characterIdLimit,
			config.zoneIdLimit,
			config.sessionIdLimit,
			config.acquisitionIdLimit,
			config.operationIdLimit,
			config.fingerprintLimit,
		}
	do
		assert(Value.whole(value, 1, 9007199254740991) ~= nil, "invalid character lease limit")
	end
	assert(Value.finite(config.maxTime) and config.maxTime > 0, "invalid character lease time limit")
	local Record = {
		SCHEMA_VERSION = config.schemaVersion,
		MAX_REVISION = config.maxRevision,
		MAX_TIME = config.maxTime,
		MAX_FENCE = config.maxFence,
	}
	local kernel = Kernel.configure({
		maxRevision = Record.MAX_REVISION,
		maxTime = Record.MAX_TIME,
		sessionIdLimit = config.sessionIdLimit,
		acquisitionIdLimit = config.acquisitionIdLimit,
		integerTime = false,
	})
	local RECORD_FIELDS: { [string]: boolean } = Fields.set(
		"schemaVersion",
		"revision",
		"characterId",
		"zoneId",
		"sessionId",
		"acquisitionId",
		"expiresAt",
		"retirement",
		"arrival"
	)

	local RETIREMENT_FIELDS: { [string]: boolean } = Fields.set("operationId", "fingerprint", "fence", "retiredAtUnix")

	local ARRIVAL_FIELDS: { [string]: boolean } = Fields.set("sessionId", "acquisitionId", "fence", "arrivedAtUnix")

	local WITNESS_FIELDS: { [string]: boolean } =
		Fields.set("characterId", "operationId", "fingerprint", "fence", "atUnix")

	local CLAIM_FIELDS: { [string]: boolean } =
		Fields.set("characterId", "sessionId", "acquisitionId", "revision", "fence", "atUnix")

	local function exact(value: unknown, fields: { [string]: boolean }): Value.Raw?
		return Value.record(value, fields, false, false)
	end

	local need, text = Read.need, Value.opaque

	local function fenceOf(value: unknown): number
		return need(Value.whole(value, 1, Record.MAX_FENCE))
	end

	local function timeOf(value: unknown): number
		local time = need(Read.finite(value))
		Read.check(time >= 0 and time <= Record.MAX_TIME)
		return time
	end

	local function copyRetirement(value: unknown): Retirement?
		return Read.from(exact(value, RETIREMENT_FIELDS), function(raw): Retirement
			return {
				operationId = need(text(raw.operationId, config.operationIdLimit)),
				fingerprint = need(text(raw.fingerprint, config.fingerprintLimit)),
				fence = fenceOf(raw.fence),
				retiredAtUnix = timeOf(raw.retiredAtUnix),
			}
		end)
	end

	local function copyArrival(value: unknown): Arrival?
		return Read.from(exact(value, ARRIVAL_FIELDS), function(raw): Arrival
			return {
				sessionId = need(text(raw.sessionId, config.sessionIdLimit)),
				acquisitionId = need(text(raw.acquisitionId, config.acquisitionIdLimit)),
				fence = fenceOf(raw.fence),
				arrivedAtUnix = timeOf(raw.arrivedAtUnix),
			}
		end)
	end

	function Record.retirementOf(record: CharacterLeaseRecord): Retirement?
		return if record.retirement == false then nil else record.retirement
	end

	function Record.arrivalOf(record: CharacterLeaseRecord): Arrival?
		return if record.arrival == false then nil else record.arrival
	end

	local copyRecord = Codec.versioned({
		version = Record.SCHEMA_VERSION,
		fields = RECORD_FIELDS,
		migrate = config.migrate,
		decode = function(source: Value.Raw): (CharacterLeaseRecord?, string?)
			local revision = Value.whole(source.revision, 0, Record.MAX_REVISION)
			local characterId = text(source.characterId, config.characterIdLimit)
			local zoneId = text(source.zoneId, config.zoneIdLimit)
			if revision == nil or characterId == nil or (source.zoneId ~= nil and zoneId == nil) then
				return nil, "record_invalid"
			end
			local lease = kernel.copy({
				revision = revision,
				sessionId = source.sessionId,
				acquisitionId = source.acquisitionId,
				expiresAt = source.expiresAt,
			})
			if not lease.ok then
				return nil, lease.reason
			end
			if source.retirement == nil then
				return nil, "retirement_absent"
			end
			local retirement: (Retirement | false)? = if source.retirement == false
				then false
				else copyRetirement(source.retirement)
			if retirement == nil then
				return nil, "retirement_invalid"
			end
			if source.arrival == nil then
				return nil, "arrival_absent"
			end
			local arrival: (Arrival | false)? = if source.arrival == false then false else copyArrival(source.arrival)
			if arrival == nil then
				return nil, "arrival_invalid"
			end
			return {
				schemaVersion = Record.SCHEMA_VERSION,
				revision = revision,
				characterId = characterId,
				zoneId = zoneId,
				sessionId = lease.value.sessionId,
				acquisitionId = lease.value.acquisitionId,
				expiresAt = lease.value.expiresAt,
				retirement = retirement,
				arrival = arrival,
			},
				nil
		end,
	})

	function Record.copy(stored: unknown): (CharacterLeaseRecord?, string?)
		return copyRecord(stored)
	end

	function Record.create(characterId: string): (CharacterLeaseRecord?, string?)
		return Record.copy({
			schemaVersion = Record.SCHEMA_VERSION,
			revision = 0,
			characterId = characterId,
			expiresAt = 0,
			retirement = false,
			arrival = false,
		})
	end

	function Record.equal(left: unknown, right: unknown): boolean
		local a = Record.copy(left)
		local b = Record.copy(right)
		return a ~= nil and b ~= nil and Codec.equalData(a, b)
	end

	function Record.witness(raw: unknown): (Witness?, string?)
		local witness = Read.from(exact(raw, WITNESS_FIELDS), function(source): Witness
			return {
				characterId = need(text(source.characterId, config.characterIdLimit)),
				operationId = need(text(source.operationId, config.operationIdLimit)),
				fingerprint = need(text(source.fingerprint, config.fingerprintLimit)),
				fence = fenceOf(source.fence),
				atUnix = timeOf(source.atUnix),
			}
		end)
		return witness, if witness == nil then "witness_invalid" else nil
	end

	function Record.claim(raw: unknown): (Claim?, string?)
		local claim = Read.from(exact(raw, CLAIM_FIELDS), function(source): Claim
			return {
				characterId = need(text(source.characterId, config.characterIdLimit)),
				sessionId = need(text(source.sessionId, config.sessionIdLimit)),
				acquisitionId = need(text(source.acquisitionId, config.acquisitionIdLimit)),
				revision = need(Value.whole(source.revision, 1, Record.MAX_REVISION)),
				fence = fenceOf(source.fence),
				atUnix = timeOf(source.atUnix),
			}
		end)
		return claim, if claim == nil then "claim_invalid" else nil
	end

	local function subject(raw: unknown, characterId: string): (CharacterLeaseRecord?, string)
		local record, reason
		if raw == nil then
			record, reason = Record.create(characterId)
		else
			record, reason = Record.copy(raw)
		end
		if record ~= nil and record.characterId ~= characterId then
			return nil, "identity_mismatch"
		end
		return record, reason or "record_invalid"
	end

	local function settle(record: CharacterLeaseRecord, status: string): (CharacterLeaseRecord?, string)
		local settled, reason = Record.copy(record)
		return settled, if settled == nil then reason or "record_invalid" else status
	end

	function Record.retire(raw: unknown, rawWitness: unknown): (CharacterLeaseRecord?, string)
		local witness, witnessReason = Record.witness(rawWitness)
		if witness == nil then
			return nil, witnessReason or "witness_invalid"
		end
		local record, reason = subject(raw, witness.characterId)
		if record == nil then
			return nil, reason
		end
		local current = Record.retirementOf(record)
		if current ~= nil then
			if current.operationId ~= witness.operationId then
				if witness.fence <= current.fence then
					return nil, "stale_fence"
				end
			elseif current.fingerprint ~= witness.fingerprint then
				return nil, "receipt_conflict"
			elseif witness.fence < current.fence then
				return nil, "stale_fence"
			elseif witness.fence == current.fence then
				return record, "replayed"
			end
		end
		record.retirement = {
			operationId = witness.operationId,
			fingerprint = witness.fingerprint,
			fence = witness.fence,
			retiredAtUnix = witness.atUnix,
		}
		return settle(record, "retired")
	end

	function Record.restore(raw: unknown, rawWitness: unknown): (CharacterLeaseRecord?, string)
		local witness, witnessReason = Record.witness(rawWitness)
		if witness == nil then
			return nil, witnessReason or "witness_invalid"
		end
		local record, reason = subject(raw, witness.characterId)
		if record == nil then
			return nil, reason
		end
		local current = Record.retirementOf(record)
		if current == nil then
			return record, "replayed"
		end
		if current.operationId ~= witness.operationId then
			return nil, "retirement_not_owned"
		end
		if current.fingerprint ~= witness.fingerprint then
			return nil, "receipt_conflict"
		end
		if witness.fence < current.fence then
			return nil, "stale_fence"
		end
		record.retirement = false
		return settle(record, "restored")
	end

	function Record.arrive(raw: unknown, rawClaim: unknown): (CharacterLeaseRecord?, string)
		local claim, claimReason = Record.claim(rawClaim)
		if claim == nil then
			return nil, claimReason or "claim_invalid"
		end
		local record, reason = subject(raw, claim.characterId)
		if record == nil then
			return nil, reason
		end
		if record.retirement ~= false then
			return nil, "character_retired"
		end
		if record.sessionId ~= claim.sessionId or record.acquisitionId ~= claim.acquisitionId then
			return nil, "lease_not_owned"
		end
		if record.revision ~= claim.revision then
			return nil, "lease_stale"
		end
		if claim.fence >= record.revision then
			return nil, "fence_unacquired"
		end
		local current = Record.arrivalOf(record)
		if current ~= nil then
			if
				current.sessionId == claim.sessionId
				and current.acquisitionId == claim.acquisitionId
				and current.fence == claim.fence
			then
				return record, "replayed"
			end
			if claim.fence <= current.fence then
				return nil, "stale_fence"
			end
		end
		record.arrival = {
			sessionId = claim.sessionId,
			acquisitionId = claim.acquisitionId,
			fence = claim.fence,
			arrivedAtUnix = claim.atUnix,
		}
		return settle(record, "arrived")
	end

	function Record.retired(raw: unknown): boolean
		local record = Record.copy(raw)
		return record ~= nil and record.retirement ~= false
	end

	return table.freeze(Record)
end

return table.freeze({ create = create })
