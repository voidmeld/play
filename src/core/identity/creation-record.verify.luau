--!strict

local Bdd = require("@verify/src/bdd")
local Creation = require("./creation")
local Policy = require("../../../tools/fixtures/identity")
local Records = require("./creation-record")
local Verify = require("@verify/src/core")

type Raw = { [string]: unknown }

local creation = Creation.create(Policy)
local records = Records.create(Policy)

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

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("identity creation record", function()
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
	end)
end
