--!strict

local Bdd = require("@verify/src/bdd")
local Names = require("./name-record")
local Policy = require("../../../tools/fixtures/identity")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

type Raw = { [string]: unknown }

local names = Names.create(Policy)

local function claimOf(userId: number?, characterId: string?, displayName: string?): Raw
	return {
		schemaVersion = 1,
		displayName = displayName or "Example",
		userId = userId or 7,
		characterId = characterId or "actor-a",
		claimedAtUnix = 10,
	}
end

local function recordOf(revision: number, claim: unknown): Raw
	return { schemaVersion = 1, revision = revision, registryKey = "claim/example", claim = claim }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("identity name record", function()
		it("returns the caller's own record when it issued that record and nothing changed", function()
			local current = assert((names.claim(nil, claimOf())))
			local owned, ownedStatus = names.claim(current, claimOf())
			Spec.is(ownedStatus, "owned", owned, current)
			local taken, takenStatus = names.claim(current, claimOf(8, "actor-b"))
			Spec.is(takenStatus, "taken", taken, current)
			local mismatched, mismatchStatus = names.release(current, "Example", 8, "actor-b")
			Spec.is(mismatchStatus, "mismatch", mismatched, current)
			local released = assert((names.release(current, "Example", 7, "actor-a")))
			expect(released).never:toBe(current)
			local absent, absentStatus = names.release(released, "Example", 7, "actor-a")
			Spec.is(absentStatus, "absent", absent, released)
			local spent = assert(names.validate(recordOf(names.MAX_REVISION, false)))
			local kept, keptStatus = names.claim(spent, claimOf())
			Spec.is(keptStatus, "exhausted", kept, spent)
			local last = assert(names.validate(recordOf(names.MAX_REVISION, claimOf())))
			local held, heldStatus = names.release(last, "Example", 7, "actor-a")
			Spec.is(heldStatus, "exhausted", held, last)
			local empty = assert(names.empty("Example"))
			expect(select(1, names.release(empty, "Example", 7, "actor-a"))):toBe(empty)
			local claimed = assert((names.claim(empty, claimOf())))
			expect(claimed).never:toBe(empty)
			expect(claimed.revision):toBe(1)
		end)
	end)
end
