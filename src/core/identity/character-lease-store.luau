--!strict
--!native

local Atomic = require("../../kernel/store")
local CharacterLease = require("./character-lease")
local Kernel = require("../../kernel/lease")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")

type Lease = CharacterLease.Record

type CharacterIdentity = { characterId: string }
type Released = { store: Store, sessionId: string, acquisitionId: string, revision: number }
export type StoreOutcome = Result.Result<Atomic.Readback>
export type Store = Atomic.Port
export type Accepted = { ok: true, value: Lease, reason: string?, takeoverPrior: Lease? }
export type Refused = { ok: false, value: nil, reason: string, takeoverPrior: Lease? }
export type Outcome = Accepted | Refused

export type Config = {
	read record: CharacterLease.API,
	read identityLimit: number,
	read zoneIdLimit: number,
}

export type API = {
	read acquire: (
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		now: number,
		ttl: number,
		sessionLive: ((string) -> boolean)?,
		lapsedLive: ((string) -> boolean)?,
		zoneId: string?
	) -> Outcome,
	read renew: (
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		expectedRevision: number,
		now: number,
		ttl: number
	) -> Outcome,
	read release: (
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		expectedRevision: number
	) -> Outcome,
	read retire: (store: Store, keyForCharacter: (string) -> string, rawWitness: unknown) -> Outcome,
	read restore: (store: Store, keyForCharacter: (string) -> string, rawWitness: unknown) -> Outcome,
	read arrive: (store: Store, keyForCharacter: (string) -> string, rawClaim: unknown) -> Outcome,
}

local REMEMBERED_RELEASES = 1024

local function create(config: Config): API
	config = table.freeze(table.clone(config))
	assert(Value.whole(config.identityLimit, 1, 9007199254740991) ~= nil, "invalid lease identity limit")
	assert(Value.whole(config.zoneIdLimit, 1, 9007199254740991) ~= nil, "invalid lease zone limit")
	local Record = config.record
	local kernel = Kernel.configure({
		maxRevision = Record.MAX_REVISION,
		maxTime = Record.MAX_TIME,
		sessionIdLimit = config.identityLimit,
		acquisitionIdLimit = config.identityLimit,
		integerTime = false,
	})
	local Repository = {}
	local function finiteTime(value: unknown): boolean
		return type(value) == "number" and Value.finite(value) and value >= 0 and value <= Record.MAX_TIME
	end

	local function windowed(now: number, ttl: number): boolean
		return finiteTime(now) and finiteTime(ttl) and ttl > 0 and now + ttl <= Record.MAX_TIME
	end

	local function identified(...: unknown): boolean
		for index = 1, select("#", ...) do
			if Value.opaque(select(index, ...), config.identityLimit) == nil then
				return false
			end
		end
		return true
	end

	local function refusalOf(result: Result.Failure, cancelled: string?): string
		local reason = if result.reason == "callback_cancelled" then cancelled else result.reason
		return reason or "store_failure"
	end

	local function failed(reason: string): Refused
		return { ok = false, value = nil, reason = reason }
	end
	local recent: { [string]: Released } = {}
	local earlier: { [string]: Released } = {}
	local remembered = 0
	local function remember(store: Store, key: string, sessionId: string, acquisitionId: string, revision: number)
		if recent[key] == nil then
			if remembered >= REMEMBERED_RELEASES then
				earlier = recent
				recent = {}
				remembered = 0
			end
			remembered += 1
		end
		recent[key] = { store = store, sessionId = sessionId, acquisitionId = acquisitionId, revision = revision }
	end
	local function releasedHere(
		store: Store,
		key: string,
		sessionId: string,
		acquisitionId: string,
		revision: number
	): boolean
		local released = recent[key] or earlier[key]
		return released ~= nil
			and released.store == store
			and released.sessionId == sessionId
			and released.acquisitionId == acquisitionId
			and released.revision == revision
	end
	local function confirm(store: Store, key: string, expected: Lease, absent: boolean?): Outcome
		local read = store.read(key)
		if not read.ok then
			return failed(read.reason or "store_failure")
		end
		if absent and read.value == nil then
			return { ok = true, value = expected }
		end
		local value = Record.copy(read.value)
		if value == nil or not Record.equal(value, expected) then
			return failed("readback_mismatch")
		end
		return { ok = true, value = value }
	end

	function Repository.acquire(
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		now: number,
		ttl: number,
		sessionLive: ((string) -> boolean)?,
		lapsedLive: ((string) -> boolean)?,
		zoneId: string?
	): Outcome
		if not identified(characterId, sessionId, acquisitionId) then
			return failed("identity_invalid")
		end
		if zoneId ~= nil and Value.opaque(zoneId, config.zoneIdLimit) == nil then
			return failed("zone_invalid")
		end
		if not windowed(now, ttl) then
			return failed("time_invalid")
		end
		local function heldByLiveSession(holderSessionId: string?, expiresAt: number): boolean
			if holderSessionId == nil then
				return false
			end
			if expiresAt <= now then
				return lapsedLive ~= nil and lapsedLive(holderSessionId) == true
			end
			return sessionLive == nil or sessionLive(holderSessionId) == true
		end
		local function refusal(lease: Lease): string?
			if lease.retirement ~= false then
				return "character_retired"
			end
			local foreign = lease.characterId ~= characterId
			if
				not foreign
				and lease.sessionId == sessionId
				and lease.acquisitionId == acquisitionId
				and lease.expiresAt > now
			then
				return nil
			end
			local reason: string? = nil
			if lease.revision >= Record.MAX_REVISION then
				reason = "revision_max"
			elseif heldByLiveSession(lease.sessionId, lease.expiresAt) then
				reason = "lease_held"
			end
			if reason ~= nil and foreign then
				return "identity_mismatch"
			end
			return reason
		end
		local key = keyForCharacter(characterId)
		local probed, seen = pcall(store.read, key)
		local standing = if probed and type(seen) == "table" and seen.ok == true then Record.copy(seen.value) else nil
		if standing ~= nil then
			local reason = refusal(standing)
			if reason ~= nil then
				return failed(reason)
			end
		end
		local satisfied: Lease?, takeoverPrior: Lease? = nil, nil
		local invalid: string?, declined: string? = nil, nil
		local result = store.update(key, function(current)
			satisfied, takeoverPrior, invalid, declined = nil, nil, nil, nil
			local prior: Lease?
			if current == nil then
				prior, invalid = Record.create(characterId)
			else
				prior, invalid = Record.copy(current)
			end
			if prior == nil then
				invalid = invalid or "record_invalid"
				return nil
			end
			declined = refusal(prior)
			if declined ~= nil then
				return (Record.copy(prior))
			end
			local owned = prior.characterId == characterId
				and prior.sessionId == sessionId
				and prior.acquisitionId == acquisitionId
			local held: Kernel.Ownership = if owned then prior else { revision = prior.revision, expiresAt = 0 }
			local acquired = kernel.acquire(
				held,
				{ sessionId = sessionId, acquisitionId = acquisitionId, now = now, ttl = ttl, liveness = "dead" }
			)
			if not acquired.ok then
				return (Record.copy(prior))
			end
			if acquired.value.kind == "owned" then
				satisfied = Record.copy(prior)
				return nil
			end
			if prior.sessionId ~= nil and (prior.sessionId ~= sessionId or prior.acquisitionId ~= acquisitionId) then
				takeoverPrior = Record.copy(prior)
			end
			prior.characterId = characterId
			prior.zoneId = zoneId or prior.zoneId
			local granted, grantedReason = Record.copy(Kernel.withState(prior, acquired.value.state))
			if granted == nil then
				invalid = grantedReason or "record_invalid"
			end
			return granted
		end)
		if not result.ok then
			if result.reason == "callback_cancelled" and satisfied ~= nil then
				return confirm(store, key, satisfied)
			end
			return failed(refusalOf(result, invalid))
		end
		local readback, readbackReason = Record.copy(result.value)
		if readback == nil then
			return failed(readbackReason or "readback_mismatch")
		end
		if readback.retirement ~= false then
			return failed("character_retired")
		end
		if readback.characterId ~= characterId then
			return failed("identity_mismatch")
		end
		if readback.sessionId == sessionId and readback.acquisitionId == acquisitionId and readback.expiresAt > now then
			return { ok = true, value = readback, reason = nil, takeoverPrior = takeoverPrior }
		end
		if readback.revision >= Record.MAX_REVISION then
			return failed("revision_max")
		end
		if heldByLiveSession(readback.sessionId, readback.expiresAt) then
			return failed("lease_held")
		end
		return failed(declined or "readback_mismatch")
	end

	local function amend(
		store: Store,
		key: string,
		change: (Lease) -> Result.Result<Kernel.Grant>?
	): (StoreOutcome, boolean)
		local refusal: string?, applied = nil, false
		local result = store.update(key, function(current)
			refusal, applied = nil, false
			if current == nil then
				refusal = "lease_missing"
				return nil
			end
			local prior, reason = Record.copy(current)
			if prior == nil then
				refusal = reason or "record_invalid"
				return nil
			end
			local granted = change(prior)
			if granted == nil or not granted.ok then
				return (Record.copy(prior))
			end
			applied = true
			return (Record.copy(Kernel.withState(prior, granted.value.state)))
		end)
		return if result.ok then result else Result.fail(refusalOf(result, refusal)), applied
	end

	function Repository.renew(
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		expectedRevision: number,
		now: number,
		ttl: number
	): Outcome
		if not identified(characterId, sessionId, acquisitionId) then
			return failed("identity_invalid")
		end
		if Value.whole(expectedRevision, 0, Record.MAX_REVISION) == nil then
			return failed("revision_invalid")
		end
		if not windowed(now, ttl) then
			return failed("time_invalid")
		end
		if expectedRevision >= Record.MAX_REVISION - 1 then
			return failed("revision_max")
		end
		local result, applied = amend(store, keyForCharacter(characterId), function(prior: Lease)
			if prior.retirement ~= false or prior.characterId ~= characterId then
				return nil
			end
			return kernel.renew(prior, {
				sessionId = sessionId,
				acquisitionId = acquisitionId,
				revision = expectedRevision,
				now = now,
				ttl = ttl,
			})
		end)
		if not result.ok then
			return failed(result.reason)
		end
		local readback, readbackReason = Record.copy(result.value)
		if readback == nil then
			return failed(readbackReason or "readback_mismatch")
		end
		if readback.retirement ~= false then
			return failed("character_retired")
		end
		if readback.characterId ~= characterId then
			return failed("identity_mismatch")
		end
		if readback.sessionId ~= sessionId or readback.acquisitionId ~= acquisitionId then
			return failed("lease_not_owned")
		end
		if readback.revision == expectedRevision then
			if readback.revision >= Record.MAX_REVISION then
				return failed("revision_max")
			end
			if readback.expiresAt <= now then
				return failed("lease_expired")
			end
			return failed("readback_mismatch")
		end
		if readback.revision ~= expectedRevision + 1 then
			return failed("lease_stale")
		end
		if readback.expiresAt ~= now + ttl then
			return failed(if applied then "readback_mismatch" else "lease_stale")
		end
		return { ok = true, value = readback, reason = nil }
	end

	function Repository.release(
		store: Store,
		keyForCharacter: (string) -> string,
		characterId: string,
		sessionId: string,
		acquisitionId: string,
		expectedRevision: number
	): Outcome
		if not identified(characterId, sessionId, acquisitionId) then
			return failed("identity_invalid")
		end
		if Value.whole(expectedRevision, 0, Record.MAX_REVISION) == nil then
			return failed("revision_invalid")
		end
		local key = keyForCharacter(characterId)
		local result, applied = amend(store, key, function(prior: Lease)
			if prior.characterId ~= characterId then
				return nil
			end
			local released = kernel.release(
				prior,
				{ sessionId = sessionId, acquisitionId = acquisitionId, revision = expectedRevision }
			)
			if released.ok then
				remember(store, key, sessionId, acquisitionId, expectedRevision)
			end
			return released
		end)
		if not result.ok then
			return failed(result.reason)
		end
		local readback = Record.copy(result.value)
		if readback == nil then
			return failed("readback_mismatch")
		end
		if readback.characterId ~= characterId then
			return failed("identity_mismatch")
		end
		if
			readback.sessionId == nil
			and readback.acquisitionId == nil
			and readback.expiresAt == 0
			and readback.revision == expectedRevision + 1
		then
			if applied or releasedHere(store, key, sessionId, acquisitionId, expectedRevision) then
				return { ok = true, value = readback, reason = nil }
			end
			return failed("lease_not_owned")
		end
		if readback.sessionId ~= sessionId or readback.acquisitionId ~= acquisitionId then
			return failed("lease_not_owned")
		end
		if readback.revision ~= expectedRevision then
			return failed("lease_stale")
		end
		if readback.revision >= Record.MAX_REVISION then
			return failed("revision_max")
		end
		return failed("readback_mismatch")
	end

	local function transition<W>(
		store: Store,
		keyForCharacter: (string) -> string,
		rawWitness: unknown,
		validate: (unknown) -> ((W & CharacterIdentity)?, string?),
		apply: (unknown, W & CharacterIdentity) -> (Lease?, string),
		settled: (Lease, W & CharacterIdentity) -> boolean,
		conflict: string,
		allowAbsent: boolean?
	): Outcome
		local witness, witnessReason = validate(rawWitness)
		if witness == nil then
			return failed(witnessReason or "witness_invalid")
		end
		local satisfied: Lease? = nil
		local satisfiedAbsent = false
		local rejected: string? = nil
		local key = keyForCharacter(witness.characterId)
		local result = store.update(key, function(current)
			satisfied = nil
			satisfiedAbsent = false
			rejected = nil
			local nextRecord, status = apply(current, witness)
			if nextRecord == nil then
				rejected = status
				return nil
			end
			if status == "replayed" then
				satisfied = nextRecord
				satisfiedAbsent = allowAbsent == true and current == nil
				return nil
			end
			return nextRecord
		end)
		if not result.ok then
			if result.reason == "callback_cancelled" and satisfied ~= nil then
				return confirm(store, key, satisfied, satisfiedAbsent)
			end
			return failed(refusalOf(result, rejected))
		end
		if rejected ~= nil then
			return failed(rejected)
		end
		local readback, readbackReason = Record.copy(result.value)
		if readback == nil then
			return failed(readbackReason or "readback_mismatch")
		end
		if readback.characterId ~= witness.characterId then
			return failed("identity_mismatch")
		end
		if not settled(readback, witness) then
			return failed(conflict)
		end
		return { ok = true, value = readback, reason = nil }
	end

	function Repository.retire(store: Store, keyForCharacter: (string) -> string, rawWitness: unknown): Outcome
		return transition(
			store,
			keyForCharacter,
			rawWitness,
			Record.witness,
			Record.retire,
			function(readback, witness: CharacterLease.Witness)
				local retirement = Record.retirementOf(readback)
				return retirement ~= nil
					and retirement.operationId == witness.operationId
					and retirement.fingerprint == witness.fingerprint
					and retirement.fence == witness.fence
			end,
			"retirement_conflict"
		)
	end

	function Repository.restore(store: Store, keyForCharacter: (string) -> string, rawWitness: unknown): Outcome
		return transition(store, keyForCharacter, rawWitness, Record.witness, Record.restore, function(readback)
			return readback.retirement == false
		end, "retirement_conflict", true)
	end

	function Repository.arrive(store: Store, keyForCharacter: (string) -> string, rawClaim: unknown): Outcome
		return transition(
			store,
			keyForCharacter,
			rawClaim,
			Record.claim,
			Record.arrive,
			function(readback, claim: CharacterLease.Claim)
				local arrival = Record.arrivalOf(readback)
				return arrival ~= nil
					and arrival.sessionId == claim.sessionId
					and arrival.acquisitionId == claim.acquisitionId
					and arrival.fence == claim.fence
			end,
			"arrival_conflict"
		)
	end

	return table.freeze(Repository)
end

return table.freeze({ create = create })
