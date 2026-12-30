--!strict

local Value = require("../../kernel/value")
type Raw = Value.Raw

local Bdd = require("@verify/src/bdd")
local Policy = require("../../../tools/fixtures/identity")
local Roster = require("./roster")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local PEOPLE: { [string]: string } = { red = "first", green = "second", blue = "third" }
local CLASSES: { [string]: { string } } = {
	red = { "fighter", "healer", "monk", "caster" },
	green = { "guard", "shifter", "rogue", "weaver" },
	blue = { "soldier", "speaker", "seer", "binder" },
}

local roster = Roster.create(Policy)
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local function refuses(
		pattern: string,
		run: (unknown, unknown, unknown) -> ...unknown,
		value: unknown,
		subject: unknown,
		detail: unknown
	)
		expect(function()
			run(value, subject, detail)
		end):toThrowMatching(pattern)
	end

	local function rosterOf(...: unknown): { schemaVersion: number, userId: number, characters: { unknown } }
		return { schemaVersion = roster.SCHEMA_VERSION, userId = 101, characters = { ... } }
	end

	local function character(realmId: string, index: number, lastPlayedAtUnix: number?): Raw
		local characterId = ("chr_%s_%d"):format(realmId, index)
		return {
			characterId = characterId,
			displayName = ("Hero %s%d"):format(string.upper(string.sub(realmId, 1, 1)), index),
			realmId = realmId,
			peopleId = PEOPLE[realmId],
			classId = CLASSES[realmId][index],
			appearancePresetId = "preset." .. PEOPLE[realmId] .. ".issued",
			createdAtUnix = index,
			lastPlayedAtUnix = lastPlayedAtUnix or index,
			level = roster.MIN_LEVEL,
			lastDestinationId = roster.NEVER_DEPARTED,
		}
	end

	local function altered(patch: { [string]: unknown }): Raw
		return Spec.rawPatch(character("red", 1), patch)
	end

	local function fullRoster(): Roster.Roster
		local value: Roster.Roster = { schemaVersion = roster.SCHEMA_VERSION, userId = 101, characters = {} }
		for _, realmId in { "red", "green", "blue" } do
			for index = 1, 4 do
				value = roster.add(value, character(realmId, index))
			end
		end
		return value
	end

	describe("RosterKernel capacity and identity", function()
		it("accepts exactly twelve characters with at most four in every realm", function()
			local value = fullRoster()
			expect(#roster.validate(value).characters):toBe(12)
			for realmId in roster.REALMS do
				expect(#roster.realmCards(value, realmId)):toBe(4)
			end
		end)

		it("rejects a thirteenth account character and a fifth realm character", function()
			local value = fullRoster()
			local extra = altered({ characterId = "chr_extra", displayName = "Extra Hero" })
			refuses("exceeds limit", roster.add, value, extra)

			local oneRealm = rosterOf()
			for index = 1, 4 do
				oneRealm = roster.add(oneRealm, character("red", index))
			end
			refuses("exceeds limit", roster.add, oneRealm, extra)
		end)

		it("rejects duplicate immutable ids and case-insensitive names", function()
			local value = roster.add(rosterOf(), character("red", 1))
			refuses(
				"duplicate characterId",
				roster.add,
				value,
				Spec.rawPatch(character("green", 1), { characterId = value.characters[1].characterId })
			)
			refuses(
				"duplicate case%-insensitive displayName",
				roster.add,
				value,
				Spec.rawPatch(character("green", 1), { displayName = string.lower(value.characters[1].displayName) })
			)
		end)

		it("fails closed on unknown fields, realms, and noncanonical display names", function()
			refuses("unknown character field", roster.add, rosterOf(), altered({ runtimeMounted = true }))
			refuses("unknown realm", roster.add, rosterOf(), altered({ realmId = "elsewhere" }))
			refuses("noncanonical", roster.add, rosterOf(), altered({ displayName = "  Valid Hero  " }))
			refuses("dense array", roster.validate, rosterOf(nil, character("red", 1)))
		end)

		it("rejects noncanonical playable ids and empty ids at their distinct validation boundaries", function()
			for _, peopleId in { "unknown", "UnknownPeople" } do
				refuses(
					"unknown peopleId",
					roster.validate,
					rosterOf(Spec.rawPatch(character("blue", 1), { peopleId = peopleId }))
				)
			end
			refuses(
				"peopleId must be a non%-empty string",
				roster.validate,
				rosterOf(Spec.rawPatch(character("blue", 1), { peopleId = "" }))
			)
		end)
	end)

	describe("RosterKernel deterministic projections and partitions", function()
		it("returns all four realm cards in recent-play order with an immutable-id tie break", function()
			local value = roster.add(rosterOf(), character("red", 3, 30))
			value = roster.add(value, character("red", 2, 50))
			value = roster.add(value, character("red", 1, 50))
			value = roster.add(value, character("red", 4, 10))
			local cards = roster.realmCards(value, "red")
			Spec.is(#cards, 4, cards[1].characterId, "chr_red_1", cards[2].characterId, "chr_red_2")
			Spec.is(cards[3].characterId, "chr_red_3", cards[4].characterId, "chr_red_4")
		end)

		it("does not mutate input or leak mutable projection rows", function()
			local original = roster.add(rosterOf(), character("red", 1))
			local added = roster.add(original, character("green", 1))
			Spec.is(#original.characters, 1, #added.characters, 2)
			local cards = roster.realmCards(original, "red")
			cards[1].displayName = "Changed"
			expect(original.characters[1].displayName):toBe("Hero R1")
		end)

		it("moves recency only forward and leaves the source unchanged", function()
			local original = roster.add(rosterOf(), character("red", 1, 10))
			local updated = roster.markPlayed(original, "chr_red_1", 20)
			Spec.is(original.characters[1].lastPlayedAtUnix, 10, updated.characters[1].lastPlayedAtUnix, 20)
			refuses("must not move backward", roster.markPlayed, updated, "chr_red_1", 19)
		end)

		it("removes exactly one owned identity and returns the name-release input", function()
			local original = roster.add(rosterOf(), character("red", 1))
			local updated, removed = roster.remove(original, "chr_red_1")
			Spec.is(#updated.characters, 0, #original.characters, 1, removed.characterId, "chr_red_1")
			expect(removed.displayName):toBe("Hero R1")
		end)

		it("derives a stable per-character profile partition without roster position or display name", function()
			expect(roster.profilePartitionKey(101, "chr_red_1")):toBe("profile/101/chr_red_1")
		end)
	end)

	describe("RosterKernel card level and last destination", function()
		it("carries a never-departed value and the first level, and refuses a hole where either belongs", function()
			local value = roster.add(rosterOf(), character("red", 1))
			local card = roster.realmCards(value, "red")[1]
			Spec.is(card.lastDestinationId, roster.NEVER_DEPARTED, card.lastDestinationId, false)
			expect(card.level):toBe(roster.MIN_LEVEL)

			refuses("lastDestinationId must be", roster.add, rosterOf(), altered({ lastDestinationId = Spec.NIL }))
			refuses("level must be", roster.add, rosterOf(), altered({ level = Spec.NIL }))
		end)

		it("refuses every level outside the progression's own range", function()
			for _, hostile in { 0, -1, 1.5, roster.MAX_LEVEL + 1, "3", math.huge, math.nan } do
				refuses("level must be", roster.add, rosterOf(), altered({ level = hostile }))
			end
			local capped = character("red", 1)
			capped.level = roster.MAX_LEVEL
			expect(roster.realmCards(roster.add(rosterOf(), capped), "red")[1].level):toBe(roster.MAX_LEVEL)
		end)

		it("moves a level forward only, and never past the range", function()
			local value = roster.add(rosterOf(), character("red", 1))
			local raised = roster.markLevel(value, "chr_red_1", 7)
			Spec.is(value.characters[1].level, roster.MIN_LEVEL, raised.characters[1].level, 7)
			expect(roster.markLevel(raised, "chr_red_1", 7).characters[1].level):toBe(7)
			refuses("must not move backward", roster.markLevel, raised, "chr_red_1", 6)
			refuses("level must be", roster.markLevel, raised, "chr_red_1", roster.MAX_LEVEL + 1)
			refuses("not owned by roster", roster.markLevel, raised, "chr_red_2", 7)
		end)

		it("records only a namespaced destination id and never un-departs a character", function()
			local value = roster.add(rosterOf(), character("red", 1))
			local departed = roster.markDeparted(value, "chr_red_1", "lobby.destination_forest")
			expect(value.characters[1].lastDestinationId):toBe(false)
			expect(departed.characters[1].lastDestinationId):toBe("lobby.destination_forest")
			expect(
				roster.markDeparted(departed, "chr_red_1", "lobby.destination_meadow").characters[1].lastDestinationId
			):toBe("lobby.destination_meadow")
			for _, hostile in { "", "Frontdoor.Destination", "forest", 7, {}, string.rep("d", 129) } do
				refuses("lastDestinationId must be", roster.markDeparted, value, "chr_red_1", hostile)
				refuses(
					"lastDestinationId must be",
					roster.add,
					value,
					Spec.rawPatch(character("red", 2), { lastDestinationId = hostile })
				)
			end
			refuses("lastDestinationId must be", roster.markDeparted, value, "chr_red_1", roster.NEVER_DEPARTED)
			refuses("not owned by roster", roster.markDeparted, value, "chr_red_2", "lobby.destination_forest")
		end)
	end)

	it("returns a frozen roster rule set", function()
		expect(table.isfrozen(roster)):toBe(true)
	end)
end
