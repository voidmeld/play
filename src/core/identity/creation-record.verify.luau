--!strict

local Bdd = require("@verify/src/bdd")
local Creation = require("./creation")
local Policy = require("../../../tools/fixtures/identity")
local Records = require("./creation-record")
local Roster = require("./roster")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type Raw = { [string]: unknown }

local creation = Creation.create(Policy)
local records = Records.create(Policy)
local roster = Roster.create(Policy)

local function identity(): Raw
	return {
		schemaVersion = 1,
		userId = 7,
		operationId = "create",
		characterId = "actor-a",
		displayName = "Example",
		realmId = "red",
		peopleId = "first",
		classId = "role",
		appearancePresetId = "preset",
		createdAtUnix = 10,
		preparedRevision = 3,
		fence = 2,
		leaseRevision = 1,
	}
end

local baseline = assert(creation.fingerprint(identity()))

local function seedOf(key: string?, value: unknown): Raw
	local seed = identity()
	if key ~= nil then
		seed[key] = value
	end
	seed.fingerprint = creation.fingerprint(seed) or baseline
	return seed
end

local function tampered(key: string, value: unknown): Raw
	local seed = seedOf()
	seed[key] = value
	return seed
end

local function receiptOf(key: string?, value: unknown): Raw
	local receipt: Raw = {
		schemaVersion = 1,
		userId = 7,
		operationId = "create",
		fingerprint = baseline,
		characterId = "actor-a",
		committedRevision = 4,
		fence = 2,
		leaseRevision = 1,
	}
	if key ~= nil then
		receipt[key] = value
	end
	return receipt
end

local function without(source: Raw, key: string): Raw
	local changed = table.clone(source)
	changed[key] = nil
	return changed
end

local function stateOf(key: string?, value: unknown): Raw
	local state: Raw = {
		schemaVersion = 1,
		userId = 7,
		operationId = "create",
		characterId = "actor-a",
		displayName = "Example",
		realmId = "red",
		peopleId = "first",
		classId = "role",
		appearancePresetId = "preset",
		createdAtUnix = 10,
		phase = "committed",
		revision = 50,
		fence = 99,
		leaseRevision = 99,
		initialFence = 2,
		initialLeaseRevision = 1,
		rollbackNeedsNameRelease = false,
	}
	if key ~= nil then
		state[key] = value
	end
	local prepared = table.clone(state)
	prepared.fence, prepared.leaseRevision = state.initialFence, state.initialLeaseRevision
	state.fingerprint = creation.fingerprint(prepared) or baseline
	return state
end

local function rosterAccepts(key: string, value: string): boolean
	local character: Raw = {
		characterId = "actor-a",
		displayName = "Example",
		realmId = "red",
		peopleId = "first",
		classId = "role",
		appearancePresetId = "preset",
		createdAtUnix = 10,
		lastPlayedAtUnix = 10,
		level = roster.MIN_LEVEL,
		lastDestinationId = roster.NEVER_DEPARTED,
	}
	character[key] = value
	return (
		pcall(roster.validateStored, { schemaVersion = roster.SCHEMA_VERSION, userId = 7, characters = { character } })
	)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("identity creation record", function()
		it("validates a seed into a detached frozen copy and leaves the input alone", function()
			local raw = seedOf()
			local seed = assert(records.validate(raw))
			expect(seed):toEqual(seedOf())
			expect(table.isfrozen(seed)):toBe(true)
			expect(table.isfrozen(raw)):toBe(false)
			expect(raw):toEqual(seedOf())
			expect(records.copy(raw)):toEqual(seed)
			expect(records.validateStored(raw)):toEqual(seed)
			expect(records.validate(seed)):toEqual(seed)
		end)
		it("refuses seeds that are not plain complete records of the current schema", function()
			local rejected: { unknown } = {
				false,
				"seed",
				{},
				setmetatable(seedOf(), {}),
				tampered("extra", true),
				tampered("schemaVersion", 2),
			}
			for _, raw in rejected do
				expect(records.validate(raw)):toBeNil()
				expect(records.validateStored(raw)):toBeNil()
			end
			expect(records.validate(nil)):toBeNil()
			for key in seedOf() do
				expect(records.validate(without(seedOf(), key))):toBeNil()
			end
		end)
		it("bounds every number in a seed at its documented limits", function()
			local bounds: { { key: string, accepted: { number }, refused: { number } } } = {
				{ key = "userId", accepted = { 1, records.MAX_SAFE_INTEGER }, refused = { 0, 1.5, 2 ^ 53 } },
				{ key = "createdAtUnix", accepted = { 0, records.MAX_SAFE_INTEGER }, refused = { -1, 0.5, 2 ^ 53 } },
				{
					key = "preparedRevision",
					accepted = { 0, records.MAX_REVISION },
					refused = { -1, 0.5, records.MAX_REVISION + 1 },
				},
				{ key = "fence", accepted = { 1, records.MAX_FENCE }, refused = { 0, 1.5, records.MAX_FENCE + 1 } },
				{
					key = "leaseRevision",
					accepted = { 1, records.MAX_REVISION },
					refused = { 0, 1.5, records.MAX_REVISION + 1 },
				},
			}
			for _, bound in bounds do
				for _, value in bound.accepted do
					expect(assert(Value.raw(records.validate(seedOf(bound.key, value))))[bound.key]):toBe(value)
				end
				for _, value in bound.refused do
					expect(records.validate(seedOf(bound.key, value))):toBeNil()
				end
				expect(records.validate(seedOf(bound.key, "1"))):toBeNil()
				expect(records.validate(seedOf(bound.key, math.huge))):toBeNil()
			end
		end)
		it("bounds identifiers and refuses names the policy or roster rejects", function()
			expect(records.validate(seedOf("operationId", string.rep("o", records.MAX_ID_BYTES))) ~= nil):toBe(true)
			expect(records.validate(seedOf("operationId", string.rep("o", records.MAX_ID_BYTES + 1)))):toBeNil()
			for _, key in { "operationId", "characterId", "realmId", "peopleId", "classId", "appearancePresetId" } do
				expect(records.validate(seedOf(key, ""))):toBeNil()
				expect(records.validate(seedOf(key, 7))):toBeNil()
			end
			local widest = string.rep("i", 64)
			for _, key in { "characterId", "classId", "appearancePresetId" } do
				expect(records.validate(seedOf(key, widest)) ~= nil):toBe(true)
				expect(records.validate(seedOf(key, widest .. "i"))):toBeNil()
				expect(records.validateStored(seedOf(key, widest .. "i"))):toBeNil()
			end
			for _, key in { "characterId", "realmId", "peopleId", "classId", "appearancePresetId" } do
				expect(assert(Value.raw(records.validateStored(seedOf(key, widest))))[key]):toBe(widest)
				expect(records.validateStored(seedOf(key, widest .. "i"))):toBeNil()
				expect(rosterAccepts(key, widest)):toBe(true)
				expect(rosterAccepts(key, widest .. "i")):toBe(false)
			end
			local invalidNames: { unknown } = { 7, "", "x", " Example", "Reserved", "bad_name" }
			for _, name in invalidNames do
				expect(records.validate(seedOf("displayName", name))):toBeNil()
				expect(records.validateStored(seedOf("displayName", name))):toBeNil()
			end
			expect(records.validate(seedOf("characterId", "Example"))):toBeNil()
		end)
		it("binds the fingerprint to every identity field and to nothing else", function()
			local changes: Raw = {
				userId = 8,
				operationId = "other",
				characterId = "actor-b",
				displayName = "Changed",
				realmId = "green",
				peopleId = "second",
				classId = "other",
				appearancePresetId = "other",
				createdAtUnix = 11,
				leaseRevision = 2,
			}
			for key, value in changes do
				expect(records.validate(tampered(key, value))):toBeNil()
				expect(records.validate(seedOf(key, value)) ~= nil):toBe(true)
			end
			expect(records.validate(tampered("fingerprint", "forged"))):toBeNil()
			expect(records.validate(tampered("fingerprint", 7))):toBeNil()
			expect(records.validate(tampered("fingerprint", baseline .. " "))):toBeNil()
			expect(assert(records.validate(tampered("fence", 9))).fence):toBe(9)
			expect(assert(records.validate(tampered("preparedRevision", 9))).preparedRevision):toBe(9)
		end)
		it("requires catalogued realms and peoples for live seeds but not for stored ones", function()
			local retired: Raw = { realmId = "closed", peopleId = "departed" }
			for key, value in retired do
				local stored = seedOf(key, value)
				expect(records.validate(stored)):toBeNil()
				expect(records.copy(stored)):toBeNil()
				expect(assert(Value.raw(records.validateStored(stored)))[key]):toBe(value)
			end
		end)
		it("validates a receipt into a detached frozen copy within its bounds", function()
			local raw = receiptOf()
			local receipt = assert(records.validateReceipt(raw))
			expect(receipt):toEqual(receiptOf())
			expect(table.isfrozen(receipt)):toBe(true)
			expect(table.isfrozen(raw)):toBe(false)
			expect(records.copyReceipt(raw)):toEqual(receipt)
			local accepted: { Raw } = {
				receiptOf("userId", records.MAX_SAFE_INTEGER),
				receiptOf("committedRevision", 0),
				receiptOf("committedRevision", records.MAX_REVISION),
				receiptOf("fence", records.MAX_FENCE),
				receiptOf("leaseRevision", records.MAX_REVISION),
				receiptOf("operationId", string.rep("o", records.MAX_ID_BYTES)),
				receiptOf("characterId", string.rep("c", 64)),
				receiptOf("characterId", string.rep("c", 65)),
				receiptOf("characterId", string.rep("c", records.MAX_ID_BYTES)),
				receiptOf("fingerprint", string.rep("f", records.MAX_FINGERPRINT_BYTES)),
				receiptOf("fingerprint", "opaque"),
			}
			for _, candidate in accepted do
				expect(records.validateReceipt(candidate)):toEqual(candidate)
			end
		end)
		it("refuses receipts with a wrong shape or any field out of bounds", function()
			local rejected: { unknown } = {
				false,
				"receipt",
				{},
				setmetatable(receiptOf(), {}),
				seedOf(),
				receiptOf("extra", true),
				receiptOf("schemaVersion", 2),
				receiptOf("userId", 0),
				receiptOf("userId", 2 ^ 53),
				receiptOf("committedRevision", -1),
				receiptOf("committedRevision", 0.5),
				receiptOf("committedRevision", records.MAX_REVISION + 1),
				receiptOf("fence", 0),
				receiptOf("fence", records.MAX_FENCE + 1),
				receiptOf("leaseRevision", 0),
				receiptOf("leaseRevision", records.MAX_REVISION + 1),
				receiptOf("operationId", ""),
				receiptOf("operationId", string.rep("o", records.MAX_ID_BYTES + 1)),
				receiptOf("characterId", ""),
				receiptOf("characterId", string.rep("c", records.MAX_ID_BYTES + 1)),
				receiptOf("fingerprint", ""),
				receiptOf("fingerprint", 7),
				receiptOf("fingerprint", string.rep("f", records.MAX_FINGERPRINT_BYTES + 1)),
			}
			for _, raw in rejected do
				expect(records.validateReceipt(raw)):toBeNil()
				expect(records.copyReceipt(raw)):toBeNil()
			end
			expect(records.validateReceipt(nil)):toBeNil()
			for key in receiptOf() do
				expect(records.validateReceipt(without(receiptOf(), key))):toBeNil()
			end
		end)
		it("reads a saved receipt whose character id is as long as the last release allowed", function()
			local widest = string.rep("c", 64)
			local seed = seedOf("characterId", widest)
			local receipt = receiptOf("characterId", widest)
			receipt.fingerprint = seed.fingerprint
			expect(records.validate(seed) ~= nil):toBe(true)
			expect(records.receiptMatchesSeed(receipt, seed)):toBe(true)
			for _, length in { 65, 100, records.MAX_ID_BYTES } do
				local longer = string.rep("c", length)
				local saved = receiptOf("characterId", longer)
				local unmatched = seedOf("characterId", longer)
				saved.fingerprint = unmatched.fingerprint
				expect(records.validateReceipt(saved)):toEqual(saved)
				expect(records.copyReceipt(saved)):toEqual(saved)
				expect(records.validate(unmatched)):toBeNil()
				expect(records.validateStored(unmatched)):toBeNil()
				expect(records.receiptMatchesSeed(saved, unmatched)):toBe(false)
			end
			local beyond = receiptOf("characterId", string.rep("c", records.MAX_ID_BYTES + 1))
			expect(records.validateReceipt(beyond)):toBeNil()
		end)
		it("matches a receipt only to its own seed committed one revision later", function()
			local seed, receipt = seedOf(), receiptOf()
			expect(records.receiptMatchesSeed(receipt, seed)):toBe(true)
			expect(records.seedMatchesReceipt(seed, receipt)):toBe(true)
			expect(seed):toEqual(seedOf())
			expect(receipt):toEqual(receiptOf())
			local foreign: Raw = {
				userId = 8,
				operationId = "other",
				fingerprint = "other",
				characterId = "actor-b",
				fence = 3,
				leaseRevision = 2,
				committedRevision = 3,
			}
			for key, value in foreign do
				expect(records.receiptMatchesSeed(receiptOf(key, value), seed)):toBe(false)
				expect(records.seedMatchesReceipt(seed, receiptOf(key, value))):toBe(false)
			end
			expect(records.receiptMatchesSeed(receiptOf("committedRevision", 5), seed)):toBe(false)
			expect(records.receiptMatchesSeed(receipt, tampered("displayName", "Changed"))):toBe(false)
			expect(records.receiptMatchesSeed(receiptOf("extra", true), seed)):toBe(false)
			expect(records.receiptMatchesSeed(seed, receipt)):toBe(false)
			expect(records.receiptMatchesSeed(nil, nil)):toBe(false)
		end)
		it("matches at the last committable revision and never beyond it", function()
			local last = seedOf("preparedRevision", records.MAX_REVISION - 1)
			expect(records.receiptMatchesSeed(receiptOf("committedRevision", records.MAX_REVISION), last)):toBe(true)
			local spent = seedOf("preparedRevision", records.MAX_REVISION)
			expect(records.receiptMatchesSeed(receiptOf("committedRevision", records.MAX_REVISION), spent)):toBe(false)
			local first = seedOf("preparedRevision", 0)
			expect(records.receiptMatchesSeed(receiptOf("committedRevision", 1), first)):toBe(true)
			expect(records.receiptMatchesSeed(receiptOf("committedRevision", 0), first)):toBe(false)
		end)
		it("matches stored seeds of retired catalogs only when asked to", function()
			local stored = seedOf("realmId", "closed")
			local receipt = receiptOf("fingerprint", stored.fingerprint)
			expect(records.receiptMatchesSeed(receipt, stored)):toBe(false)
			expect(records.receiptMatchesSeed(receipt, stored, true)):toBe(true)
			expect(records.seedMatchesReceipt(stored, receipt)):toBe(false)
			local state = stateOf("realmId", "closed")
			expect(creation.validate(state)):toBeNil()
			expect(creation.validateStored(state) ~= nil):toBe(true)
			expect(records.matchesTransaction(stored, state)):toBe(false)
			expect(records.matchesTransaction(stored, state, true)):toBe(true)
			expect(records.matchesTransaction(seedOf(), stateOf(), true)):toBe(true)
		end)
		it("matches a valid transaction by identity alone in any phase", function()
			local seed = seedOf()
			local state = stateOf()
			expect(creation.validate(state) ~= nil):toBe(true)
			expect(records.matchesTransaction(seed, state)):toBe(true)
			for _, phase in
				{
					"prepared",
					"name_owned",
					"profile_prepared",
					"committed",
					"lease_released",
					"rolling_back",
					"aborted",
				}
			do
				expect(records.matchesTransaction(seed, stateOf("phase", phase))):toBe(true)
			end
			for _, progress in
				{ { key = "revision", value = 0 }, { key = "fence", value = 1 }, { key = "leaseRevision", value = 1 } }
			do
				expect(records.matchesTransaction(seed, stateOf(progress.key, progress.value))):toBe(true)
			end
			expect(records.matchesTransaction(seed, stateOf("initialFence", 9))):toBe(true)
			local changes: Raw = {
				userId = 8,
				operationId = "other",
				characterId = "actor-b",
				displayName = "Changed",
				realmId = "green",
				peopleId = "second",
				classId = "other",
				appearancePresetId = "other",
				createdAtUnix = 11,
				initialLeaseRevision = 2,
			}
			for key, value in changes do
				local differing = stateOf(key, value)
				expect(creation.validate(differing) ~= nil):toBe(true)
				expect(records.matchesTransaction(seed, differing)):toBe(false)
			end
			expect(records.matchesTransaction(nil, state)):toBe(false)
			expect(records.matchesTransaction(tampered("classId", "other"), state)):toBe(false)
			expect(seed):toEqual(seedOf())
			expect(state):toEqual(stateOf())
		end)
		it("matches no candidate that is not a valid transaction, whatever identity it carries", function()
			local seed = seedOf()
			local loose = seedOf()
			loose.preparedRevision, loose.fence, loose.leaseRevision = nil, 99, 99
			loose.phase, loose.revision = "committed", 50
			local stale = stateOf()
			stale.fingerprint = "other"
			local extended = stateOf()
			extended.extra = true
			local candidates: { unknown } = {
				false,
				"state",
				{},
				seed,
				loose,
				stale,
				extended,
				stateOf("phase", "unknown"),
				stateOf("revision", -1),
				stateOf("fence", 0),
				stateOf("rollbackNeedsNameRelease", true),
				without(stateOf(), "phase"),
				without(stateOf(), "initialFence"),
				setmetatable(stateOf(), {}),
			}
			for _, candidate in candidates do
				expect(records.matchesTransaction(seed, candidate)):toBe(false)
				expect(records.matchesTransaction(seed, candidate, true)):toBe(false)
			end
			expect(records.matchesTransaction(seed, nil)):toBe(false)
		end)
		it("derives no seed or receipt from anything but a transaction in the right phase", function()
			local prepared = assert(creation.prepare(nil, {
				userId = 7,
				operationId = "create",
				characterId = "actor-a",
				displayName = "Example",
				realmId = "red",
				peopleId = "first",
				classId = "role",
				appearancePresetId = "preset",
				createdAtUnix = 10,
				fence = 2,
				leaseRevision = 1,
			}).state)
			local candidates: { unknown } =
				{ false, "state", {}, seedOf(), receiptOf(), prepared, setmetatable(table.clone(prepared), {}) }
			for _, candidate in candidates do
				expect(records.fromTransaction(candidate)):toBeNil()
				expect(records.receiptFromTransaction(candidate)):toBeNil()
			end
			expect(records.fromTransaction(nil)):toBeNil()
			expect(records.receiptFromTransaction(nil)):toBeNil()
			expect(prepared.fingerprint):toBe(baseline)
		end)
		it("publishes its limits on a frozen rule set", function()
			expect(table.isfrozen(records)):toBe(true)
			expect(table.isfrozen(Records)):toBe(true)
			expect(records.SCHEMA_VERSION):toBe(1)
			expect(records.MAX_SAFE_INTEGER):toBe(9007199254740991)
			expect(records.MAX_REVISION):toBe(creation.MAX_REVISION)
			expect(records.MAX_FENCE):toBe(creation.MAX_FENCE)
			expect(records.MAX_ID_BYTES):toBe(128)
			local _, raised = pcall(function(): { [string]: unknown }
				error(records, 0)
			end)
			local published: { [string]: unknown } = raised
			expect(published.MAX_ROSTER_ID_BYTES):toBeNil()
			expect(records.MAX_FINGERPRINT_BYTES):toBe(2048)
		end)
	end)
end
