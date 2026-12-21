--!strict

local Bdd = require("@verify/src/bdd")
local Creation = require("./creation")
local Fixture = require("../../../tools/fixtures/identity")
local Names = require("./name-record")
local Policy = require("./policy")
local Records = require("./creation-record")
local Roster = require("./roster")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local function validateName(raw: unknown): (boolean, string?, string?)
	if type(raw) ~= "string" or #raw < 3 or string.match(raw, "^%u+$") == nil then
		return false, nil, "invalid"
	end
	return true, raw, nil
end

local function registryKey(raw: unknown): (string?, string?)
	local ok, name = validateName(raw)
	return if ok and name ~= nil then "names:" .. name else nil, nil
end

local function custom(): Policy.Policy
	return {
		validateName = validateName,
		registryKey = registryKey,
		validRegistryKey = function(raw: unknown): boolean
			return type(raw) == "string"
				and string.sub(raw, 1, 6) == "names:"
				and registryKey(string.sub(raw, 7)) == raw
		end,
		validDestination = function(raw: unknown): boolean
			return raw == "hall"
		end,
		profilePartitionKey = function(userId: unknown, characterId: unknown): string
			return tostring(characterId) .. "@" .. tostring(userId)
		end,
		realms = { north = true },
		peoples = { folk = true },
		accountLimit = 2,
		realmLimit = 1,
		minLevel = 3,
		maxLevel = 4,
	}
end

local function character(characterId: string, displayName: string, level: number): { [string]: unknown }
	return {
		characterId = characterId,
		displayName = displayName,
		realmId = "north",
		peopleId = "folk",
		classId = "role",
		appearancePresetId = "preset",
		createdAtUnix = 10,
		lastPlayedAtUnix = 10,
		level = level,
		lastDestinationId = false,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("identity policy contract", function()
		it("exports the contract type alone from a frozen module", function()
			expect(table.isfrozen(Policy)):toBe(true)
			expect(next(assert(Value.raw(Policy)))):toBeNil()
		end)
		it("lets the supplied name rules and key namespace decide every name record", function()
			local supplied = Names.create(custom())
			local fixture = Names.create(Fixture)
			expect(assert(supplied.empty("ABC")).registryKey):toBe("names:ABC")
			expect(assert(fixture.empty("ABC")).registryKey):toBe("claim/abc")
			expect(supplied.empty("abc")):toBeNil()
			expect(supplied.empty("AB")):toBeNil()
			expect(fixture.empty("ab") ~= nil):toBe(true)
			expect(supplied.validate(fixture.empty("ABC"))):toBeNil()
			expect(fixture.validate(supplied.empty("ABC"))):toBeNil()
			local claimed, status = supplied.claim(nil, {
				schemaVersion = 1,
				displayName = "ABC",
				userId = 7,
				characterId = "actor-a",
				claimedAtUnix = 10,
			})
			expect(status):toBe("claimed")
			expect(assert(claimed).registryKey):toBe("names:ABC")
		end)
		it("takes roster limits, catalogs and level bounds from the supplied policy", function()
			local roster = Roster.create(custom())
			expect(roster.MIN_LEVEL):toBe(3)
			expect(roster.MAX_LEVEL):toBe(4)
			expect(roster.ACCOUNT_LIMIT):toBe(2)
			expect(roster.REALM_LIMIT):toBe(1)
			local base = { schemaVersion = roster.SCHEMA_VERSION, userId = 7, characters = {} }
			local one = roster.add(base, character("actor-a", "ABC", 3))
			expect(#one.characters):toBe(1)
			expect(#base.characters):toBe(0)
			expect(#roster.add(base, character("actor-a", "ABC", 4)).characters):toBe(1)
			for _, level in { 2, 5 } do
				expect(function()
					roster.add(base, character("actor-a", "ABC", level))
				end):toThrowMatching("level must be a whole number within 3..4")
			end
			expect(function()
				roster.add(one, character("actor-b", "ABD", 3))
			end):toThrowMatching("realm roster exceeds limit")
			local foreign = character("actor-a", "ABC", 3)
			foreign.realmId = "red"
			expect(function()
				roster.add(base, foreign)
			end):toThrowMatching("unknown realm red")
			local stranger = character("actor-a", "ABC", 3)
			stranger.peopleId = "first"
			expect(function()
				roster.add(base, stranger)
			end):toThrowMatching("unknown peopleId first")
		end)
		it("routes destinations and profile partitions through the supplied hooks", function()
			local roster = Roster.create(custom())
			expect(roster.profilePartitionKey(7, "actor-a")):toBe("actor-a@7")
			expect(Roster.create(Fixture).profilePartitionKey(7, "actor-a")):toBe("profile/7/actor-a")
			local base = { schemaVersion = roster.SCHEMA_VERSION, userId = 7, characters = {} }
			local arrived = character("actor-a", "ABC", 3)
			arrived.lastDestinationId = "hall"
			expect(roster.add(base, arrived).characters[1].lastDestinationId):toBe("hall")
			arrived.lastDestinationId = "yard"
			expect(function()
				roster.add(base, arrived)
			end):toThrowMatching("lastDestinationId")
		end)
		it("binds creation seeds to the policy that prepared them", function()
			local policy = custom()
			local creation = Creation.create(policy)
			local identity: { [string]: unknown } = {
				schemaVersion = 1,
				userId = 7,
				operationId = "create",
				characterId = "actor-a",
				displayName = "ABC",
				realmId = "north",
				peopleId = "folk",
				classId = "role",
				appearancePresetId = "preset",
				createdAtUnix = 10,
				preparedRevision = 1,
				fence = 1,
				leaseRevision = 1,
			}
			identity.fingerprint = creation.fingerprint(identity)
			expect(Records.create(policy).validate(identity) ~= nil):toBe(true)
			expect(Records.create(Fixture).validate(identity)):toBeNil()
		end)
		it("never freezes or rewrites the policy a game supplies", function()
			local policy = custom()
			local realms, peoples = policy.realms, policy.peoples
			Names.create(policy)
			Roster.create(policy)
			Creation.create(policy)
			Records.create(policy)
			expect(table.isfrozen(policy)):toBe(false)
			expect(policy.realms):toBe(realms)
			expect(policy.peoples):toBe(peoples)
			expect(realms):toEqual({ north = true })
			expect(peoples):toEqual({ folk = true })
			expect(policy.accountLimit):toBe(2)
			expect(policy.minLevel):toBe(3)
		end)
	end)
end
