--!strict

local Bdd = require("@verify/src/bdd")
local Deletion = require("./deletion")
local NameRegistry = require("./name-claims")
local Policy = require("../../../tools/fixtures/identity")
local Roster = require("./roster")
local Spec = require("../../../tools/fixtures/spec")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local roster = Roster.create(Policy)
local deletion = Deletion.create(Policy)
local nameregistry = NameRegistry.create(Policy)
type Raw = Value.Raw

type Result = Deletion.Result
type State = Deletion.State
type Plan = Deletion.Plan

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

	local function request(operationId: string): Raw
		return {
			userId = 101,
			operationId = operationId,
			characterId = "character.a",
			displayName = "Alden Vale",
			requestedAtUnix = 90,
			fence = 7,
			leaseRevision = 1,
		}
	end

	local function accepted(result: Result): State
		expect(result.ok):toBe(true)
		return stateOf(result)
	end

	local function prepared(): State
		return accepted(deletion.prepare(nil, request("delete.1")))
	end

	local function character(state: State)
		return {
			characterId = state.characterId,
			displayName = state.displayName,
			realmId = "red",
			peopleId = "first",
			classId = "fighter",
			appearancePresetId = "preset.issued",
			createdAtUnix = 50,
			lastPlayedAtUnix = 60,
			level = roster.MIN_LEVEL,
			lastDestinationId = roster.NEVER_DEPARTED,
		}
	end

	local function other(): Roster.CharacterIdentity
		return {
			characterId = "character.b",
			displayName = "Berwyn Ash",
			realmId = "green",
			peopleId = "second",
			classId = "shifter",
			appearancePresetId = "preset.issued",
			createdAtUnix = 51,
			lastPlayedAtUnix = 61,
			level = roster.MIN_LEVEL,
			lastDestinationId = roster.NEVER_DEPARTED,
		}
	end

	local function rosterOf(state: State, characters: { Roster.CharacterIdentity }): Roster.Roster
		return { schemaVersion = roster.SCHEMA_VERSION, userId = state.userId, characters = characters }
	end

	local function populatedRoster(state: State)
		return roster.add(roster.add(rosterOf(state, {}), character(state)), other())
	end

	local function rosterRemoved(state: State)
		local base = populatedRoster(state)
		local readback = roster.remove(base, state.characterId)
		return accepted(deletion.observeRoster(state, event(state, { base = base, readback = readback })))
	end

	local function nameReleased(state: State)
		return accepted(deletion.observeNameRelease(state, event(state, { readbackReceived = true })))
	end

	describe("CharacterDeletionTransaction preparation and resume", function()
		it("binds a fingerprinted deletion identity and replays the identical request", function()
			local first = accepted(deletion.prepare(nil, request("delete.1")))
			local resumed = deletion.prepare(first, request("delete.1"))
			expect(first.phase):toBe("prepared")
			assert(resumed.ok)
			Spec.is(resumed.ok, true, resumed.replayed, true)
			expect(resumed.state):toEqual(first)
			local changes: Raw =
				{ userId = 102, characterId = "character.b", displayName = "Alden Stone", requestedAtUnix = 91 }
			for field, value in changes do
				local changed = request("delete.1")
				changed[field] = value
				expect(deletion.prepare(first, changed).reason):toBe("receipt_conflict")
			end
			expect(deletion.prepare(first, request("delete.2")).reason):toBe("deletion_in_progress")
		end)

		it("refuses malformed requests, identity reuse, and malformed persisted state", function()
			local function refusesRequest(field: string, value: unknown)
				local malformed = request("delete.1")
				malformed[field] = value
				expect(deletion.prepare(nil, malformed).reason):toBe("malformed_request")
			end
			for _, value in { math.nan, math.huge, -math.huge, deletion.MAX_SAFE_INTEGER + 1 } do
				refusesRequest("userId", value)
				refusesRequest("fence", value)
			end
			refusesRequest("characterId", "Alden Vale")
			refusesRequest("displayName", "Reserved")
			local state = prepared()
			state.revision = math.huge
			expect(deletion.prepare(state, request("delete.1")).reason):toBe("malformed_state")
		end)

		it("keeps validate projections detached from the persisted state", function()
			local state = prepared()
			local validated = deletion.validate(state)
			expect(validated):toEqual(state)
			assert(validated ~= nil, "expected valid deletion transaction")
			validated.displayName = "Changed"
			expect(state.displayName):toBe("Alden Vale")
			expect(planOf(deletion.plan(state)).kind):toBe("remove_roster")
		end)
	end)

	describe("CharacterDeletionTransaction roster removal", function()
		it("accepts only the exact roster-minus-character readback as the removal commit", function()
			local state = prepared()
			local base = populatedRoster(state)
			local stale = event(state, { base = base, readback = base })
			expect(deletion.observeRoster(state, stale).reason):toBe("readback_mismatch")
			local value = rosterRemoved(state)
			expect(value.phase):toBe("roster_removed")
			expect(planOf(deletion.plan(value)).kind):toBe("release_name")
			expect(assert(planOf(deletion.plan(value)).release, "release plan missing").displayName):toBe("Alden Vale")
		end)

		it("frees the realm slot so the removal readback admits a replacement character", function()
			local state = prepared()
			local base = populatedRoster(state)
			local removed = (roster.remove(base, state.characterId))
			local replacement = character(state)
			replacement.characterId, replacement.displayName = "character.c", "Cadfan Rees"
			replacement.lastPlayedAtUnix = replacement.createdAtUnix
			expect(#roster.validate(roster.add(removed, replacement)).characters):toBe(2)
		end)

		it("distinguishes absent characters, foreign rosters, response loss, and future records", function()
			local state = prepared()
			local populated = populatedRoster(state)
			local absent = rosterOf(state, { other() })
			local foreign = Spec.rawPatch(populated, { userId = 202 })
			local renamedRow = character(state)
			renamedRow.displayName = "Alden Stone"
			local renamed = roster.add(rosterOf(state, {}), renamedRow)
			local future = Spec.rawPatch(rosterOf(state, {}), { schemaVersion = roster.SCHEMA_VERSION + 1 })
			local cases: { Refusal } = {
				{ patch = { base = absent, readback = absent }, reason = "character_absent" },
				{ patch = { base = foreign, readback = foreign }, reason = "foreign_collision" },
				{
					patch = { base = renamed, readback = (roster.remove(renamed, state.characterId)) },
					reason = "foreign_collision",
				},
				{ patch = { base = populated }, reason = "readback_absent" },
				{ patch = { base = populated, readback = future }, reason = "future_readback" },
				{ patch = { expectedRevision = state.revision + 1 }, reason = "stale_revision" },
				{ patch = { expectedFence = state.fence + 1 }, reason = "stale_fence" },
			}
			for _, case in cases do
				expect(deletion.observeRoster(state, event(state, case.patch)).reason):toBe(case.reason)
			end
		end)
	end)

	describe("CharacterDeletionTransaction name release", function()
		it("requires the post-release read to prove the claim is gone before finishing", function()
			local state = rosterRemoved(prepared())
			expect(deletion.observeNameRelease(state, event(state)).reason):toBe("readback_absent")
			local held = event(state, { readbackReceived = true, readback = claim(state) })
			expect(deletion.observeNameRelease(state, held).reason):toBe("name_still_owned")
			local reclaimed = event(state, {
				readbackReceived = true,
				readback = claim(state, { userId = 202, characterId = "character.new" }),
			})
			expect(accepted(deletion.observeNameRelease(state, reclaimed)).phase):toBe("name_released")
			expect(planOf(deletion.plan(nameReleased(state))).kind):toBe("release_lease")
		end)

		it("rejects wrong-key, malformed, and future name readbacks distinctly", function()
			local state = rosterRemoved(prepared())
			local cases: { { readback: unknown, reason: string } } = {
				{ readback = claim(state, { displayName = "Berwyn Ash" }), reason = "readback_mismatch" },
				{ readback = { displayName = "Alden Vale" }, reason = "malformed_readback" },
				{
					readback = claim(state, { schemaVersion = nameregistry.SCHEMA_VERSION + 1 }),
					reason = "future_readback",
				},
			}
			for _, case in cases do
				local completion = event(state, { readbackReceived = true, readback = case.readback })
				expect(deletion.observeNameRelease(state, completion).reason):toBe(case.reason)
			end
		end)

		it(
			"refuses a lease-release receipt from another operation, another generation, or without its phase flag",
			function()
				local state = nameReleased(rosterRemoved(prepared()))
				for _, case in receiptRefusals(state, "released") do
					local completion = event(state, { readback = receipt(state, "released", case.patch) })
					expect(deletion.observeLeaseRelease(state, completion).reason):toBe(case.reason)
				end
				local exact = event(state, { readback = receipt(state, "released") })
				expect(deletion.observeLeaseRelease(state, exact).ok):toBe(true)
			end
		)

		it("makes the released name claimable again for a different account", function()
			local state = nameReleased(rosterRemoved(prepared()))
			local successor = {
				displayName = state.displayName,
				userId = 202,
				characterId = "character.new",
				claimedAtUnix = 120,
				schemaVersion = nameregistry.SCHEMA_VERSION,
			}
			local record, status = nameregistry.claim(nil, successor)
			Spec.is(status, "claimed", record.userId, 202)
		end)
	end)

	describe("CharacterDeletionTransaction rollback, lease, and takeover", function()
		it("allows rollback only before the roster removal is visible", function()
			local untouched = prepared()
			local requestAbort = event(untouched, { readback = receipt(untouched, "acknowledged") })
			local rolling = accepted(deletion.requestRollback(untouched, requestAbort))
			expect(rolling.phase):toBe("rolling_back")
			expect(planOf(deletion.plan(rolling)).kind):toBe("rollback_deletion")
			local finish = event(rolling, { readback = receipt(rolling, "aborted") })
			local aborted = accepted(deletion.observeRollback(rolling, finish))
			Spec.is(aborted.phase, "aborted", deletion.plan(aborted), nil)
			local removed = rosterRemoved(prepared())
			local forbidden = event(removed, { readback = receipt(removed, "acknowledged") })
			expect(deletion.requestRollback(removed, forbidden).reason):toBe("postremoval_compensation_forbidden")
		end)

		it("finishes at lease release and refuses further transitions", function()
			local state = nameReleased(rosterRemoved(prepared()))
			expect(deletion.observeLeaseRelease(state, event(state)).reason):toBe("readback_absent")
			local released = event(state, { readback = receipt(state, "released") })
			local finished = accepted(deletion.observeLeaseRelease(state, released))
			Spec.is(finished.phase, "lease_released", deletion.plan(finished), nil)
			local again = event(finished, { readback = receipt(finished, "released") })
			expect(deletion.observeLeaseRelease(finished, again).reason):toBe("phase_order")
			local expired = event(state, { readback = receipt(state, "expired") })
			expect(stateOf(deletion.observeLeaseRelease(state, expired)).phase):toBe("lease_released")
		end)

		it("fences takeover while retaining the initial acquisition identity", function()
			local state = rosterRemoved(prepared())
			local stale = event(state, { fence = state.fence, readback = receipt(state, "acquired") })
			expect(deletion.takeover(state, stale).reason):toBe("stale_fence")
			local acquired = acquired(state, state.leaseRevision + 3)
			local taken = accepted(deletion.takeover(state, acquired))
			Spec.is(taken.initialFence, state.initialFence, taken.initialLeaseRevision, state.initialLeaseRevision)
			Spec.is(taken.fence, state.fence + 1, taken.leaseRevision, state.leaseRevision + 3)
			expect(deletion.validate(taken)).never:toBeNil()
		end)
	end)

	it("returns a frozen deletion rule set", function()
		expect(table.isfrozen(deletion)):toBe(true)
	end)
end
