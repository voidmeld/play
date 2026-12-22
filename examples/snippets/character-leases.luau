--!strict

local Codec = require("@play/src/kernel/codec")
local Identity = require("@play/src/core/identity")
local Result = require("@play/src/kernel/result")

local values: { [string]: unknown } = {}
local writes = 0
local port: Identity.CharacterLeaseStoreStore = {
	read = function(key: string): Result.Result<unknown>
		return Codec.copyData(values[key])
	end,
	update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
		local nextValue = transform(Result.unwrap(Codec.copyData(values[key])))
		if nextValue == nil then
			return Result.fail("callback_cancelled")
		end
		values[key] = Result.unwrap(Codec.copyData(nextValue))
		writes += 1
		return Codec.copyData(values[key])
	end,
}
local function keyFor(characterId: string): string
	return "lease:" .. characterId
end

local policy: Identity.CharacterLeaseConfig = {
	schemaVersion = 1,
	maxRevision = 100,
	maxTime = 10000,
	maxFence = 100,
	characterIdLimit = 32,
	zoneIdLimit = 16,
	sessionIdLimit = 32,
	acquisitionIdLimit = 32,
	operationIdLimit = 32,
	fingerprintLimit = 64,
	migrate = function(value: unknown): unknown
		return value
	end,
}

local record = Identity.character_lease.create(policy)
local leases = Identity.character_lease_store.create({ record = record, identityLimit = 32, zoneIdLimit = 16 })
local held = leases.acquire(port, keyFor, "character-1", "session-a", "claim-1", 0, 20)
assert(held.ok and held.value.revision == 1 and held.value.expiresAt == 20)
local rival = leases.acquire(port, keyFor, "character-1", "session-b", "claim-2", 10, 20)
assert(not rival.ok)
local renewed = leases.renew(port, keyFor, "character-1", "session-a", "claim-1", 1, 10, 20)
assert(renewed.ok and renewed.value.revision == 2 and renewed.value.expiresAt == 30)
local released = leases.release(port, keyFor, "character-1", "session-a", "claim-1", 2)
assert(released.ok and released.value.sessionId == nil)

assert(rival.reason == "lease_held")
local replayed = leases.release(port, keyFor, "character-1", "session-a", "claim-1", 2)
assert(replayed.ok and replayed.value.revision == 3)
local bystander = leases.release(port, keyFor, "character-1", "session-b", "claim-2", 2)
assert(not bystander.ok and bystander.reason == "lease_not_owned")
local second = leases.acquire(port, keyFor, "character-1", "session-b", "claim-2", 31, 20)
assert(second.ok and second.value.revision == 4)
local spent = writes
local late = leases.acquire(port, keyFor, "character-1", "session-c", "claim-3", 40, 20)
assert(not late.ok and late.reason == "lease_held" and writes == spent)
local extended = leases.renew(port, keyFor, "character-1", "session-b", "claim-2", 4, 40, 20)
assert(extended.ok and extended.value.revision == 5 and extended.value.expiresAt == 60)
local duplicate = leases.renew(port, keyFor, "character-1", "session-b", "claim-2", 4, 41, 20)
assert(not duplicate.ok and duplicate.reason == "lease_stale")
local witness =
	{ characterId = "character-1", operationId = "retire-1", fingerprint = "identity-1", fence = 4, atUnix = 42 }
assert(leases.retire(port, keyFor, witness).ok)
local retired = leases.acquire(port, keyFor, "character-1", "session-c", "claim-3", 60, 20)
assert(not retired.ok and retired.reason == "character_retired")
assert(leases.release(port, keyFor, "character-1", "session-b", "claim-2", extended.value.revision).ok)
assert(leases.restore(port, keyFor, witness).ok)
local arrived = leases.acquire(port, keyFor, "character-1", "session-c", "claim-3", 61, 20)
assert(arrived.ok)
local claim = {
	characterId = "character-1",
	sessionId = "session-c",
	acquisitionId = "claim-3",
	revision = arrived.value.revision,
	fence = arrived.value.revision - 1,
	atUnix = 61,
}
assert(leases.arrive(port, keyFor, claim).ok)
local before = writes
assert(leases.arrive(port, keyFor, claim).ok and writes == before)
