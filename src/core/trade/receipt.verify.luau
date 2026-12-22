--!strict

local Bdd = require("@verify/src/bdd")
local Exchange = require("./exchange")
local Receipts = require("./receipt")
local Verify = require("@verify/src/core")

local exchange =
	Exchange.exchange({ maxItems = 2, maxCount = 3, maxCoin = 4, maxUserId = 10, maxRevision = 2, idLimit = 8 })
local settings: Receipts.Config = {
	offer = exchange.offer,
	tradeIdLimit = 2,
	characterIdLimit = 3,
	maxUserId = 10,
	maxRevision = 2,
	maxTimestamp = 20,
	maxPointers = 1,
}
local receipts = Receipts.receipts(settings)

local function receipt(): Receipts.Projected
	return {
		tradeId = "ab",
		players = { 1, 10 },
		revision = 2,
		expiresAt = 20,
		phase = "prepared",
		offers = { [1] = { coin = 4, items = {} }, [10] = { coin = 0, items = { { itemId = "ore", count = 3 } } } },
		characters = { [1] = "one", [10] = "ten" },
		grants = { [1] = true },
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("receipt", function()
		it("projects numeric and wire maps, copies records and preserves grant markers", function()
			local source = receipt()
			local projected = assert(receipts.project(source))
			expect(projected):toEqual(source)
			expect(projected == source):toBe(false)
			expect(projected.players == source.players):toBe(false)
			local wire = assert(receipts.wire(projected))
			expect(wire.characters["10"]):toBe("ten")
			expect(wire.grants["1"]):toBe(true)
			expect(receipts.project(wire)):toEqual(source)
			expect(table.isfrozen(wire.offers["1"])):toBe(true)
		end)

		it("uses configured trade, character, user, revision, time and offer bounds", function()
			local cases: { Receipts.Projected } = {}
			local value = receipt()
			value.tradeId = "abc"
			table.insert(cases, value)
			value = receipt()
			value.characters[1] = "long"
			table.insert(cases, value)
			value = receipt()
			value.players[2] = 11
			table.insert(cases, value)
			value = receipt()
			value.revision = 3
			table.insert(cases, value)
			value = receipt()
			value.expiresAt = 21
			table.insert(cases, value)
			value = receipt()
			value.expiresAt = 0
			table.insert(cases, value)
			value = receipt()
			value.offers[1].coin = 5
			table.insert(cases, value)
			for _, candidate in cases do
				expect(receipts.project(candidate)):toBeNil()
			end
			local cfg = table.clone(settings)
			cfg.offer = function(_value: unknown): Exchange.Offer?
				return nil
			end
			expect(Receipts.receipts(cfg).project(receipt())):toBeNil()
		end)

		it("rejects mixed aliases, extra participants, bad phases, false grants and unknown fields", function(own)
			local wire = assert(receipts.wire(receipt()))
			local offers: { [unknown]: unknown } =
				{ ["1"] = wire.offers["1"], ["10"] = wire.offers["10"], [1] = wire.offers["1"] }
			local malformed: { [string]: unknown } = {
				tradeId = wire.tradeId,
				players = wire.players,
				offers = offers,
				characters = wire.characters,
				grants = wire.grants,
				phase = wire.phase,
				revision = wire.revision,
				expiresAt = wire.expiresAt,
			}
			expect(receipts.project(malformed)):toBeNil()
			malformed.offers = wire.offers
			malformed.phase = "open"
			expect(receipts.project(malformed)):toBeNil()
			malformed.phase = "committed"
			malformed.grants = { ["1"] = false }
			expect(receipts.project(malformed)):toBeNil()
			malformed.grants = { ["9"] = true }
			expect(receipts.project(malformed)):toBeNil()
			malformed.grants = wire.grants
			malformed.extra = true
			expect(receipts.project(malformed)):toBeNil()
			expect(receipts.project(setmetatable(receipt(), {}))):toBeNil()
		end)

		it("uses configured pointer capacity and validates receipt identity", function()
			expect(receipts.pointers(nil)):toEqual({})
			local first = receipt()
			local second = receipt()
			second.tradeId = "cd"
			local pointers = { ab = { tradeId = "ab", receipt = first }, cd = { tradeId = "cd", receipt = second } }
			expect(receipts.pointers({ ab = pointers.ab }) ~= nil):toBe(true)
			expect(receipts.pointers(pointers)):toBeNil()
			local cfg = table.clone(settings)
			cfg.maxPointers = 2
			expect(Receipts.receipts(cfg).pointers(pointers) ~= nil):toBe(true)
			expect(receipts.pointers({ ab = pointers.cd })):toBeNil()
			expect(receipts.pointers({ ab = { tradeId = "ab", receipt = second } })):toBeNil()
			expect(receipts.pointers({ ab = { tradeId = "ab", receipt = first, extra = true } })):toBeNil()
		end)
	end)

	it("returns a frozen receipt rule set without freezing its configuration", function()
		expect(table.isfrozen(receipts)):toBe(true)
		expect(table.isfrozen(settings)):toBe(false)
	end)
end
