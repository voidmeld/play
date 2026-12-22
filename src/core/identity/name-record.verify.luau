--!strict

local Bdd = require("@verify/src/bdd")
local Names = require("./name-record")
local Policy = require("../../../tools/fixtures/identity")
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

local function with(source: Raw, key: string, value: unknown): Raw
	local changed = table.clone(source)
	changed[key] = value
	return changed
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("identity name record", function()
		it("builds a frozen unclaimed record under the policy key for a valid name", function()
			local empty = assert(names.empty("Example"))
			expect(empty):toEqual(recordOf(0, false))
			expect(table.isfrozen(empty)):toBe(true)
			expect(assert(names.empty("  EXAMPLE ")).registryKey):toBe("claim/example")
			local invalidNames: { unknown } = { "", "x", "Reserved", "bad_name", string.rep("n", 33), 7 }
			for _, invalid in invalidNames do
				expect(names.empty(invalid)):toBeNil()
			end
			expect(names.empty(nil)):toBeNil()
		end)
		it("validates into a detached deeply frozen copy and leaves the input alone", function()
			local claim = claimOf()
			local raw = recordOf(3, claim)
			local valid = assert(names.validate(raw))
			expect(valid):toEqual(recordOf(3, claimOf()))
			expect(table.isfrozen(valid)):toBe(true)
			expect(valid.claim ~= false and table.isfrozen(valid.claim)):toBe(true)
			expect(table.isfrozen(raw)):toBe(false)
			expect(table.isfrozen(claim)):toBe(false)
			expect(raw.claim):toBe(claim)
			expect(names.copy(raw)):toEqual(valid)
			expect(names.copy(valid)):toEqual(valid)
		end)
		it("refuses records with a wrong shape, schema, revision or key", function()
			local valid = recordOf(1, claimOf())
			local rejected: { unknown } = {
				false,
				"record",
				{},
				setmetatable(table.clone(valid), {}),
				with(valid, "extra", true),
				with(valid, "schemaVersion", 2),
				with(valid, "revision", -1),
				with(valid, "revision", 1.5),
				with(valid, "revision", names.MAX_REVISION + 1),
				with(valid, "revision", "1"),
				with(valid, "registryKey", 7),
				with(valid, "registryKey", "other/example"),
				with(valid, "registryKey", "claim/Example"),
				with(valid, "registryKey", "claim/other"),
				{ schemaVersion = 1, revision = 1, registryKey = "claim/example" },
			}
			for _, raw in rejected do
				expect(names.validate(raw)):toBeNil()
			end
			expect(names.validate(nil)):toBeNil()
			expect(assert(names.validate(with(valid, "revision", 0))).revision):toBe(0)
			expect(assert(names.validate(with(valid, "revision", names.MAX_REVISION))).revision):toBe(
				names.MAX_REVISION
			)
		end)
		it("refuses records whose claim is malformed or out of bounds", function()
			local claims: { unknown } = {
				true,
				"claim",
				setmetatable(claimOf(), {}),
				with(claimOf(), "extra", true),
				with(claimOf(), "schemaVersion", 2),
				with(claimOf(), "displayName", " Example"),
				with(claimOf(), "displayName", "Other"),
				with(claimOf(), "userId", 0),
				with(claimOf(), "userId", 1.5),
				with(claimOf(), "userId", names.MAX_SAFE_INTEGER + 1),
				with(claimOf(), "characterId", ""),
				with(claimOf(), "characterId", string.rep("c", names.MAX_CHARACTER_ID_BYTES + 1)),
				with(claimOf(), "claimedAtUnix", -1),
				with(claimOf(), "claimedAtUnix", names.MAX_SAFE_INTEGER + 1),
			}
			for _, claim in claims do
				expect(names.validate(recordOf(1, claim))):toBeNil()
			end
			local widest = with(claimOf(names.MAX_SAFE_INTEGER), "claimedAtUnix", names.MAX_SAFE_INTEGER)
			widest.characterId = string.rep("c", names.MAX_CHARACTER_ID_BYTES)
			expect(names.validate(recordOf(1, widest))):toEqual(recordOf(1, widest))
			expect(names.validate(recordOf(1, with(claimOf(), "claimedAtUnix", 0))) ~= nil):toBe(true)
			expect(names.validate(recordOf(1, with(claimOf(), "displayName", "EXAMPLE"))) ~= nil):toBe(true)
		end)
		it("compares complete valid records field by field", function()
			local claimed = recordOf(2, claimOf())
			expect(names.equal(claimed, recordOf(2, claimOf()))):toBe(true)
			expect(names.equal(recordOf(2, false), recordOf(2, false))):toBe(true)
			expect(names.equal(claimed, recordOf(3, claimOf()))):toBe(false)
			expect(names.equal(claimed, recordOf(2, false))):toBe(false)
			expect(names.equal(recordOf(2, false), claimed)):toBe(false)
			expect(names.equal(names.empty("Example"), names.empty("Other"))):toBe(false)
			for _, change in
				{
					{ key = "displayName", value = "EXAMPLE" },
					{ key = "userId", value = 8 },
					{ key = "characterId", value = "actor-b" },
					{ key = "claimedAtUnix", value = 11 },
				}
			do
				expect(names.equal(claimed, recordOf(2, with(claimOf(), change.key, change.value)))):toBe(false)
			end
			expect(names.equal(claimed, with(claimed, "extra", true))):toBe(false)
			expect(names.equal(nil, nil)):toBe(false)
			expect(names.equal("record", "record")):toBe(false)
		end)
		it("claims an absent or released name and advances only a stored revision", function()
			local requested = claimOf()
			local first, firstStatus = names.claim(nil, requested)
			expect(firstStatus):toBe("claimed")
			expect(first):toEqual(recordOf(0, claimOf()))
			expect(table.isfrozen(assert(first))):toBe(true)
			expect(requested):toEqual(claimOf())
			expect(table.isfrozen(requested)):toBe(false)
			local empty = assert(names.empty("Example"))
			local second, secondStatus = names.claim(empty, requested)
			expect(secondStatus):toBe("claimed")
			expect(second):toEqual(recordOf(1, claimOf()))
			expect(empty):toEqual(recordOf(0, false))
			local released = recordOf(5, false)
			expect(assert((names.claim(released, claimOf(8, "actor-b")))).revision):toBe(6)
			expect(released):toEqual(recordOf(5, false))
		end)
		it("reports owned and taken claims without changing the stored record", function()
			local current = assert((names.claim(nil, claimOf())))
			local replay = claimOf()
			replay.claimedAtUnix = 99
			local owned, ownedStatus = names.claim(current, replay)
			expect(ownedStatus):toBe("owned")
			expect(owned):toEqual(current)
			local recased, recasedStatus = names.claim(current, claimOf(7, "actor-a", "EXAMPLE"))
			expect(recasedStatus):toBe("owned")
			expect(recased):toEqual(current)
			for _, rival in { claimOf(8), claimOf(7, "actor-b"), claimOf(8, "actor-b", "EXAMPLE") } do
				local kept, status = names.claim(current, rival)
				expect(status):toBe("taken")
				expect(kept):toEqual(current)
			end
			expect(current):toEqual(recordOf(0, claimOf()))
		end)
		it("returns the caller's own record when it issued that record and nothing changed", function()
			local current = assert((names.claim(nil, claimOf())))
			local owned, ownedStatus = names.claim(current, claimOf())
			expect(ownedStatus):toBe("owned")
			expect(owned):toBe(current)
			local taken, takenStatus = names.claim(current, claimOf(8, "actor-b"))
			expect(takenStatus):toBe("taken")
			expect(taken):toBe(current)
			local mismatched, mismatchStatus = names.release(current, "Example", 8, "actor-b")
			expect(mismatchStatus):toBe("mismatch")
			expect(mismatched):toBe(current)
			local released = assert((names.release(current, "Example", 7, "actor-a")))
			expect(released).never:toBe(current)
			local absent, absentStatus = names.release(released, "Example", 7, "actor-a")
			expect(absentStatus):toBe("absent")
			expect(absent):toBe(released)
			local spent = assert(names.validate(recordOf(names.MAX_REVISION, false)))
			local kept, keptStatus = names.claim(spent, claimOf())
			expect(keptStatus):toBe("exhausted")
			expect(kept):toBe(spent)
			local last = assert(names.validate(recordOf(names.MAX_REVISION, claimOf())))
			local held, heldStatus = names.release(last, "Example", 7, "actor-a")
			expect(heldStatus):toBe("exhausted")
			expect(held):toBe(last)
			local empty = assert(names.empty("Example"))
			expect(select(1, names.release(empty, "Example", 7, "actor-a"))):toBe(empty)
			local claimed = assert((names.claim(empty, claimOf())))
			expect(claimed).never:toBe(empty)
			expect(claimed.revision):toBe(1)
		end)
		it("returns a detached frozen copy when the unchanged record is not one it issued", function()
			local stored = recordOf(3, claimOf())
			local thawed: { unknown } = { stored, table.freeze(recordOf(3, table.freeze(claimOf()))) }
			for _, raw in thawed do
				local owned, ownedStatus = names.claim(raw, claimOf())
				expect(ownedStatus):toBe("owned")
				expect(owned).never:toBe(raw)
				expect(owned):toEqual(recordOf(3, claimOf()))
				expect(table.isfrozen(assert(owned))):toBe(true)
				local kept, keptStatus = names.release(raw, "Example", 8, "actor-b")
				expect(keptStatus):toBe("mismatch")
				expect(kept).never:toBe(raw)
				expect(kept):toEqual(recordOf(3, claimOf()))
				expect(table.isfrozen(assert(kept))):toBe(true)
			end
			expect(table.isfrozen(stored)):toBe(false)
			local elsewhere = Names.create(Policy)
			local foreign = assert((elsewhere.claim(nil, claimOf())))
			local owned, ownedStatus = names.claim(foreign, claimOf())
			expect(ownedStatus):toBe("owned")
			expect(owned).never:toBe(foreign)
			expect(owned):toEqual(foreign)
			local other = assert(names.empty("Other"))
			local refused, refusedStatus = names.claim(other, claimOf())
			expect(refusedStatus):toBe("invalid")
			expect(refused):toBeNil()
		end)
		it("refuses invalid claims, corrupt records and records of another name", function()
			local requests: { unknown } = {
				false,
				"claim",
				{},
				setmetatable(claimOf(), {}),
				with(claimOf(), "userId", 0),
				with(claimOf(), "displayName", "x"),
				with(claimOf(), "characterId", ""),
			}
			for _, request in requests do
				local value, status = names.claim(nil, request)
				expect(value):toBeNil()
				expect(status):toBe("invalid")
			end
			expect(select(2, names.claim(nil, nil))):toBe("invalid")
			local currents: { unknown } = { false, "record", {}, recordOf(-1, false), names.empty("Other") }
			for _, current in currents do
				local value, status = names.claim(current, claimOf())
				expect(value):toBeNil()
				expect(status):toBe("invalid")
			end
		end)
		it("exhausts an unclaimed record at the revision limit and not one below it", function()
			local last = recordOf(names.MAX_REVISION - 1, false)
			local claimed, status = names.claim(last, claimOf())
			expect(status):toBe("claimed")
			expect(assert(claimed).revision):toBe(names.MAX_REVISION)
			local spent = assert(names.validate(recordOf(names.MAX_REVISION, false)))
			local kept, spentStatus = names.claim(spent, claimOf())
			expect(spentStatus):toBe("exhausted")
			expect(kept):toEqual(spent)
			expect(select(2, names.claim(claimed, claimOf()))):toBe("owned")
			expect(select(2, names.claim(claimed, claimOf(8)))):toBe("taken")
			local held, heldStatus = names.release(claimed, "Example", 7, "actor-a")
			expect(heldStatus):toBe("exhausted")
			expect(held):toEqual(claimed)
		end)
		it("releases only the exact owner into a tombstone one revision later", function()
			local source = recordOf(4, claimOf())
			local released, status = names.release(source, "EXAMPLE", 7, "actor-a")
			expect(status):toBe("released")
			expect(released):toEqual(recordOf(5, false))
			expect(table.isfrozen(assert(released))):toBe(true)
			expect(source):toEqual(recordOf(4, claimOf()))
			for _, owner in { { userId = 8, characterId = "actor-a" }, { userId = 7, characterId = "actor-b" } } do
				local kept, mismatch = names.release(source, "Example", owner.userId, owner.characterId)
				expect(mismatch):toBe("mismatch")
				expect(kept):toEqual(recordOf(4, claimOf()))
			end
			local absent, absentStatus = names.release(nil, "Example", 7, "actor-a")
			expect(absentStatus):toBe("absent")
			expect(absent):toBeNil()
			local again, againStatus = names.release(released, "Example", 7, "actor-a")
			expect(againStatus):toBe("absent")
			expect(again):toEqual(released)
		end)
		it("refuses releases with an invalid name, owner or record", function()
			local source = recordOf(4, claimOf())
			local longest = string.rep("c", names.MAX_CHARACTER_ID_BYTES)
			local requests: { { name: unknown, userId: unknown, characterId: unknown } } = {
				{ name = "x", userId = 7, characterId = "actor-a" },
				{ name = 7, userId = 7, characterId = "actor-a" },
				{ name = "Example", userId = 0, characterId = "actor-a" },
				{ name = "Example", userId = 1.5, characterId = "actor-a" },
				{ name = "Example", userId = "7", characterId = "actor-a" },
				{ name = "Example", userId = names.MAX_SAFE_INTEGER + 1, characterId = "actor-a" },
				{ name = "Example", userId = 7, characterId = "" },
				{ name = "Example", userId = 7, characterId = 7 },
				{ name = "Example", userId = 7, characterId = longest .. "c" },
				{ name = "Other", userId = 7, characterId = "actor-a" },
			}
			for _, request in requests do
				local value, status = names.release(source, request.name, request.userId, request.characterId)
				expect(value):toBeNil()
				expect(status):toBe("invalid")
				expect(names.availability(source, request.name, request.userId, request.characterId)):toBe("invalid")
			end
			local corrupted: { unknown } = { false, "record", recordOf(-1, false) }
			for _, corrupt in corrupted do
				expect(select(2, names.release(corrupt, "Example", 7, "actor-a"))):toBe("invalid")
				expect(names.availability(corrupt, "Example", 7, "actor-a")):toBe("invalid")
			end
			expect(select(2, names.release(source, "Example", 7, longest))):toBe("mismatch")
			expect(names.availability(source, "Example", names.MAX_SAFE_INTEGER, longest)):toBe("taken")
		end)
		it("reports availability for absent, released, owned and foreign names", function()
			local claimed = recordOf(4, claimOf())
			expect(names.availability(nil, "Example", 7, "actor-a")):toBe("available")
			expect(names.availability(recordOf(5, false), "Example", 7, "actor-a")):toBe("available")
			expect(names.availability(recordOf(names.MAX_REVISION, false), "Example", 7, "actor-a")):toBe("available")
			expect(names.availability(claimed, "Example", 7, "actor-a")):toBe("owned")
			expect(names.availability(claimed, " example ", 7, "actor-a")):toBe("owned")
			expect(names.availability(claimed, "Example", 8, "actor-a")):toBe("taken")
			expect(names.availability(claimed, "Example", 7, "actor-b")):toBe("taken")
			expect(claimed):toEqual(recordOf(4, claimOf()))
		end)
		it("publishes its limits on a frozen rule set", function()
			expect(table.isfrozen(names)):toBe(true)
			expect(table.isfrozen(Names)):toBe(true)
			expect(names.SCHEMA_VERSION):toBe(1)
			expect(names.MAX_REVISION):toBe(1000000000)
			expect(names.MAX_SAFE_INTEGER):toBe(9007199254740991)
			expect(names.MAX_CHARACTER_ID_BYTES):toBe(64)
		end)
	end)
end
