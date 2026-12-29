--!strict

local Bdd = require("@verify/src/bdd")
local Creation = require("./creation")
local Policy = require("../../../tools/fixtures/identity")
local Roster = require("./roster")
local Spec = require("../../../tools/fixtures/spec")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")
type Raw = Value.Raw

local creation = Creation.create(Policy)
local roster = Roster.create(Policy)
type Result = Creation.Result
type State = Creation.State
type Plan = Creation.Plan

type Patch = { [string]: unknown }
type Refusal = { read patch: Patch, read reason: string }

local function event(state: State, patch: Patch?): { [unknown]: unknown }
	return Spec.rawPatch({ expectedRevision = state.revision, expectedFence = state.fence }, patch or {})
end

local function receipt(state: State, flag: string, patch: Patch?): { [unknown]: unknown }
	return Spec.rawPatch({
		operationId = state.operationId,
		fingerprint = state.fingerprint,
		characterId = state.characterId,
		revision = state.revision,
		fence = state.fence,
		[flag] = true,
	}, patch or {})
end

local function claim(state: State, patch: Patch?): { [unknown]: unknown }
	return Spec.rawPatch({
		displayName = state.displayName,
		userId = state.userId,
		characterId = state.characterId,
		claimedAtUnix = 50,
		schemaVersion = 1,
	}, patch or {})
end

local function receiptRefusals(state: State, flag: string): { Refusal }
	return {
		{ patch = { operationId = "operation.other" }, reason = "foreign_collision" },
		{ patch = { characterId = "character.other" }, reason = "foreign_collision" },
		{ patch = { revision = state.revision + 1 }, reason = "future_readback" },
		{ patch = { fence = state.fence + 1 }, reason = "future_readback" },
		{ patch = { revision = state.revision - 1 }, reason = "readback_mismatch" },
		{ patch = { [flag] = false }, reason = "readback_mismatch" },
	}
end

local function acquired(state: State, leaseRevision: number): { [unknown]: unknown }
	local fence = state.fence + 1
	local readback = receipt(state, "acquired", {
		revision = state.revision + 1,
		fence = fence,
		leaseRevision = leaseRevision,
	})
	return event(state, { fence = fence, leaseRevision = leaseRevision, readback = readback })
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local function planOf(plan: Plan?): Plan
		return assert(plan, "transaction plan missing")
	end

	local function stateOf(result: Result): State
		return assert(result.state, "transaction state missing")
	end

	local function request(operationId: string, displayName: string?): Raw
		return {
			userId = 101,
			operationId = operationId,
			characterId = "character.a",
			displayName = displayName or "Alden Vale",
			realmId = "red",
			peopleId = "first",
			classId = "fighter",
			appearancePresetId = "lobby.preset_first_watchward",
			createdAtUnix = 50,
			fence = 7,
			leaseRevision = 1,
		}
	end

	local function accepted(result: Result): State
		expect(result.ok):toBe(true)
		return stateOf(result)
	end

	local function prepared(): State
		return accepted(creation.prepare(nil, request("create.1")))
	end

	local function emptyRoster()
		return { schemaVersion = roster.SCHEMA_VERSION, userId = 101, characters = {} }
	end

	local function ownName(state: State)
		return accepted(creation.observeName(state, event(state, { readback = claim(state) })))
	end

	local function preparedProfile(state: State)
		return accepted(creation.observeProfile(state, event(state, { readback = receipt(state, "prepared") })))
	end

	local function committed(state: State)
		local base = emptyRoster()
		local readback = roster.add(base, planOf(creation.plan(state)).character)
		return accepted(creation.observeRoster(state, event(state, { base = base, readback = readback })))
	end

	describe("CharacterCreationTransaction preparation and resume", function()
		local function refusesRequest(field: string, value: unknown)
			local malformed = request("create.1")
			malformed[field] = value
			expect(creation.prepare(nil, malformed).reason):toBe("malformed_request")
		end

		it("binds an immutable server character identity and normalized creation fingerprint", function()
			local first = accepted(creation.prepare(nil, request("create.1", "  Alden Vale  ")))
			local resumed = creation.prepare(first, request("create.1", "Alden Vale"))
			Spec.is(first.displayName, "Alden Vale", first.characterId, "character.a")
			assert(resumed.ok)
			Spec.is(resumed.ok, true, resumed.replayed, true)
			expect(resumed.state):toEqual(first)
			local changes: Raw = {
				userId = 102,
				characterId = "character.b",
				displayName = "Alden Stone",
				realmId = "green",
				peopleId = "second",
				classId = "guard",
				appearancePresetId = "preset.second.issued",
				createdAtUnix = 51,
			}
			for field, value in changes do
				local changed = request("create.1")
				changed[field] = value
				expect(creation.prepare(first, changed).reason):toBe("receipt_conflict")
			end
			expect(creation.prepare(first, request("create.2")).reason):toBe("creation_in_progress")
		end)

		it("accepts realistic safe timestamps and identities while rejecting unsafe numeric values", function()
			local realistic = request("create.1")
			realistic.userId = 4294967295
			realistic.createdAtUnix = 1780000000
			local state = stateOf(creation.prepare(nil, realistic))
			Spec.is(state.userId, 4294967295, state.createdAtUnix, 1780000000)
			for _, value in { math.nan, math.huge, -math.huge, creation.MAX_SAFE_INTEGER + 1 } do
				refusesRequest("userId", value)
				refusesRequest("createdAtUnix", value)
			end
		end)

		it("keeps maximal valid fingerprints replayable and validate projections detached", function()
			local maximal = request(string.rep("o", 128), string.rep("A", 20))
			maximal.characterId = string.rep("c", 64)
			maximal.classId = string.rep("k", 64)
			maximal.appearancePresetId = string.rep("a", 64)
			local created = accepted(creation.prepare(nil, maximal))
			expect(#created.fingerprint > 128):toBe(true)
			local validated = creation.validate(created)
			expect(validated):toEqual(created)
			assert(validated ~= nil, "expected valid creation transaction")
			validated.displayName = "Changed"
			expect(created.displayName):toBe(string.rep("A", 20))
			expect(creation.plan(created)).never:toBeNil()
		end)

		it("refuses malformed selection, invalid counters, and malformed persisted state", function()
			refusesRequest("fence", math.nan)
			refusesRequest("realmId", "elsewhere")
			local state = prepared()
			state.revision = math.huge
			expect(creation.prepare(state, request("create.1")).reason):toBe("malformed_state")
		end)
	end)

	describe("CharacterCreationTransaction precommit effects", function()
		it(
			"requires exact name ownership and treats response loss, foreign collisions, and future records distinctly",
			function()
				local state = prepared()
				local absent = creation.observeName(state, event(state))
				expect(absent.reason):toBe("readback_absent")
				expect(stateOf(absent)):toEqual(state)
				local foreign = event(state, { readback = claim(state, { userId = 202 }) })
				expect(creation.observeName(state, foreign).reason):toBe("foreign_collision")
				local future = event(state, { readback = claim(state, { schemaVersion = 2 }) })
				expect(creation.observeName(state, future).reason):toBe("future_readback")
				expect(ownName(state).phase):toBe("name_owned")
			end
		)

		it("requires exact profile readback and blocks stale revisions, fences, and duplicated callbacks", function()
			local state = ownName(prepared())
			local readback = receipt(state, "prepared")
			local stale = event(state, { expectedRevision = state.revision - 1, readback = readback })
			expect(creation.observeProfile(state, stale).reason):toBe("stale_revision")
			local fenced = event(state, { expectedFence = state.fence + 1, readback = readback })
			expect(creation.observeProfile(state, fenced).reason):toBe("stale_fence")
			expect(creation.observeProfile(state, event(state)).reason):toBe("readback_absent")
			local profile = preparedProfile(state)
			expect(creation.observeProfile(profile, event(profile)).reason):toBe("phase_order")
		end)

		it("refuses a profile receipt from another operation, another generation, or without its phase flag", function()
			local state = ownName(prepared())
			for _, case in receiptRefusals(state, "prepared") do
				local completion = event(state, { readback = receipt(state, "prepared", case.patch) })
				expect(creation.observeProfile(state, completion).reason):toBe(case.reason)
			end
			local exact = event(state, { readback = receipt(state, "prepared") })
			expect(creation.observeProfile(state, exact).ok):toBe(true)
		end)

		it("accepts only the exact roster CAS readback as the visibility commit", function()
			local state = preparedProfile(ownName(prepared()))
			local bad = event(state, { base = emptyRoster(), readback = emptyRoster() })
			expect(creation.observeRoster(state, bad).reason):toBe("readback_mismatch")
			local value = committed(state)
			expect(value.phase):toBe("committed")
			expect(planOf(creation.plan(value)).kind):toBe("release_lease")
		end)
	end)

	describe("CharacterCreationTransaction rollback and lease recovery", function()
		it("allows unnamed rollback but requires named rollback to prove release or newer foreign ownership", function()
			local untouched = prepared()
			local requestAbort = event(untouched, { readback = receipt(untouched, "acknowledged") })
			local rollingUntouched = stateOf(creation.requestRollback(untouched, requestAbort))
			expect(rollingUntouched.rollbackNeedsNameRelease):toBe(false)
			local finishUntouched = event(rollingUntouched, { profileReadback = receipt(rollingUntouched, "aborted") })
			expect(stateOf(creation.observeRollback(rollingUntouched, finishUntouched)).phase):toBe("aborted")

			local state = preparedProfile(ownName(prepared()))
			local requested = event(state, { readback = receipt(state, "acknowledged") })
			local rolling = accepted(creation.requestRollback(state, requested))
			expect(rolling.rollbackNeedsNameRelease):toBe(true)
			local function observe(nameReadbackReceived: boolean?, nameReadback: unknown): Result
				return creation.observeRollback(
					rolling,
					event(rolling, {
						profileReadback = receipt(rolling, "aborted"),
						nameReadbackReceived = nameReadbackReceived,
						nameReadback = nameReadback,
					})
				)
			end
			expect(observe(nil, nil).reason):toBe("readback_absent")
			expect(stateOf(observe(true, nil)).phase):toBe("aborted")
			expect(observe(true, claim(rolling)).reason):toBe("name_still_owned")
			local reclaimed = claim(rolling, { userId = 202, characterId = "character.new" })
			expect(accepted(observe(true, reclaimed)).phase):toBe("aborted")
			local live = committed(preparedProfile(ownName(prepared())))
			local forbidden = event(live, { readback = receipt(live, "acknowledged") })
			expect(creation.requestRollback(live, forbidden).reason):toBe("postcommit_compensation_forbidden")
		end)

		it("fences takeover, permits postcommit release retry or expiry, and returns detached values", function()
			local state = committed(preparedProfile(ownName(prepared())))
			local stale = event(state, { fence = state.fence, readback = receipt(state, "acquired") })
			expect(creation.takeover(state, stale).reason):toBe("stale_fence")
			local taken = accepted(creation.takeover(state, acquired(state, state.leaseRevision + 1)))
			local expired = event(taken, { readback = receipt(taken, "expired") })
			local finished = accepted(creation.observeLeaseRelease(taken, expired))
			expect(finished.phase):toBe("lease_released")
			finished.displayName = "Changed"
			expect(taken.displayName):toBe("Alden Vale")
		end)

		it("retains acquisition identity while persisting a later lease fence and revision", function()
			local state = committed(preparedProfile(ownName(prepared())))
			local acquired = acquired(state, state.leaseRevision + 4)
			local taken = accepted(creation.takeover(state, acquired))
			Spec.is(taken.initialFence, state.initialFence, taken.initialLeaseRevision, state.initialLeaseRevision)
			Spec.is(taken.fence, state.fence + 1, taken.leaseRevision, state.leaseRevision + 4)
			expect(creation.validate(taken)).never:toBeNil()
		end)
	end)

	it("returns a frozen creation rule set", function()
		expect(table.isfrozen(creation)):toBe(true)
	end)
end
