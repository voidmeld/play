--!strict

local LeaseStores = require("@play/src/core/identity/character-lease-store")
local LeasedRecords = require("@play/src/roblox/leased-record-session")
local Leases = require("@play/src/core/identity/character-lease")
local Records = require("@play/src/core/persistence/record-store")
local Sessions = require("@play/src/core/persistence/profile-session")
local Value = require("@play/src/kernel/value")

type Record = { zone: string, owner: string, revision: number, coin: number }

local function copyRecord(raw: unknown): (Record?, string?)
	local fields = Value.raw(raw)
	if fields == nil or type(fields.zone) ~= "string" or type(fields.owner) ~= "string" then
		return nil, "record_invalid"
	end
	local revision = Value.whole(fields.revision, 0, 100)
	local coin = Value.whole(fields.coin, 0, 100)
	if revision == nil or coin == nil then
		return nil, "record_invalid"
	end
	return { zone = fields.zone, owner = fields.owner, revision = revision, coin = coin }, nil
end

local function withPayload(record: Record, payload: unknown): (Record?, string?)
	local coin = Value.whole(payload, 0, 100)
	if coin == nil then
		return nil, "payload_invalid"
	end
	return { zone = record.zone, owner = record.owner, revision = record.revision, coin = coin }, nil
end

local function characterId(record: Record): string
	return record.owner
end

local records = Records.configure({
	codec = {
		copy = copyRecord,
		equal = function(a: Record, b: Record): boolean
			return a.zone == b.zone and a.owner == b.owner and a.revision == b.revision and a.coin == b.coin
		end,
	},
	empty = function(zone: string, owner: string): (Record?, string?)
		return { zone = zone, owner = owner, revision = 0, coin = 0 }, nil
	end,
	view = function(record: Record): Records.View
		return { partitionId = record.zone, subjectId = record.owner, revision = record.revision }
	end,
	withRevision = function(record: Record, revision: number): Record
		return { zone = record.zone, owner = record.owner, revision = revision, coin = record.coin }
	end,
	maxRevision = 100,
})
local leases = Leases.create({
	schemaVersion = 1,
	maxRevision = 100,
	maxTime = 10000,
	maxFence = 100,
	characterIdLimit = 32,
	zoneIdLimit = 32,
	sessionIdLimit = 32,
	acquisitionIdLimit = 32,
	operationIdLimit = 32,
	fingerprintLimit = 64,
	migrate = function(raw: unknown): unknown
		return raw
	end,
})
local leaseStore = LeaseStores.create({ record = leases, identityLimit = 32, zoneIdLimit = 32 })
local session = Sessions.create({
	leaseSeconds = 20,
	renewBeforeSeconds = 5,
	coalesceSeconds = 2,
	shutdownSeconds = 5,
	ordinaryReason = "ordinary",
	immediateReasons = { payload = true },
})

local values: { [string]: unknown } = {}
local now = 0
local dependencies: LeasedRecords.Dependencies = {
	store = {
		read = function(key: string): Records.StoreOutcome
			return { ok = true, value = values[key] }
		end,
		update = function(key: string, transform: (unknown) -> unknown): Records.StoreOutcome
			local proposed = transform(values[key])
			if proposed == nil then
				return { ok = false, reason = "callback_cancelled" }
			end
			values[key] = proposed
			return { ok = true, value = proposed }
		end,
	},
	leaseKeyFor = function(subject: string): string
		return "lease:" .. subject
	end,
	zoneKeyFor = function(zone: string, subject: string): string
		return zone .. ":" .. subject
	end,
	leaseZoneFamily = { "hall" },
	clock = function(): number
		return now
	end,
}

local coordinator = LeasedRecords.configure({
	leaseRecord = leases,
	leaseStore = leaseStore,
	session = session,
	records = records,
	copyRecord = copyRecord,
	withPayload = withPayload,
	characterId = characterId,
	leaseSeconds = 20,
	dirtyReason = "payload",
})
local opened = coordinator.acquireAndHydrate(dependencies, "hall", "character-1", "session-1", "attempt-1")
assert(opened.ok and opened.zoneSnapshot.value.coin == 0)
local saved = coordinator.savePayload(dependencies, opened.session, opened.lease, opened.zoneSnapshot, 9)
assert(saved.ok and saved.zoneSnapshot.value.coin == 9)

assert(saved.lease.revision == opened.lease.revision + 1)
local stored = assert(copyRecord(values["hall:character-1"]))
assert(stored.coin == 9 and stored.owner == "character-1")
local refused = coordinator.savePayload(dependencies, opened.session, saved.lease, saved.zoneSnapshot, "nine")
assert(not refused.ok and refused.reason == "payload_invalid")
local duplicate = coordinator.acquireAndHydrate(dependencies, "hall", "character-1", "session-2", "attempt-2")
assert(not duplicate.ok and duplicate.session == nil)
