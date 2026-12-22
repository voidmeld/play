--!strict
local Bdd = require("@verify/src/bdd")
local Gathering = require("./gathering")
local Verify = require("@verify/src/core")

type Fields = { [string]: unknown }

local function node(): Gathering.Node
	return {
		id = "node-a",
		materialId = "copper_ore",
		spaceKind = "pve",
		gatherDurationSec = 2,
		respawnPeriodSec = 10,
		baseYield = 3,
	}
end

local function gathering(): Gathering.State
	return { lastClockSec = 1, phase = "gathering", startedAtSec = 1, completesAtSec = 3, claims = {} }
end

local start: Gathering.Command = { kind = "start" }

local function complete(eventId: string): Gathering.Command
	return { kind = "complete", eventId = eventId }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profession gathering", function()
		it("copies the realm list and leaves the configured table untouched", function()
			local realms = { team = true, rival = false }
			local configured = Gathering.create({
				realms = realms,
				minYieldMultiplier = 0.5,
				maxYieldMultiplier = 4,
				resolveYield = function(row: Gathering.Node, _realm: unknown, _multiplier: unknown): number?
					return row.baseYield
				end,
			})
			expect(table.isfrozen(realms)):toBe(false)
			expect(configured.REALMS == realms):toBe(false)
			expect(configured.REALMS):toEqual({ team = true, rival = false })
			expect(table.isfrozen(configured.REALMS)):toBe(true)
			realms.team, realms.rival = false, true
			expect(configured.REALMS):toEqual({ team = true, rival = false })
			local function claim(realm: string): Gathering.Result?
				return configured.step(gathering(), node(), {
					kind = "complete",
					eventId = "claim-a",
					gatheringRealmId = realm,
					populationMultiplier = 1,
				}, 3)
			end
			expect(claim("team") ~= nil):toBe(true)
			expect(claim("rival")):toBeNil()
		end)

		it(
			"awards nothing when the yield policy answers an amount that is not a whole number of at least one",
			function()
				for _, amount in { 0, -2, 2.5, math.nan, math.huge, -math.huge } do
					local loose = Gathering.create({
						realms = {},
						minYieldMultiplier = 1,
						maxYieldMultiplier = 1,
						resolveYield = function(_row: Gathering.Node, _realm: unknown, _multiplier: unknown): number?
							return amount
						end,
					})
					local active = gathering()
					expect(loose.step(active, node(), complete("claim-a"), 3)):toBeNil()
					expect(active):toEqual(gathering())
					expect(loose.computeYield(node(), nil, nil)):toBeNil()
				end
				local single = Gathering.create({
					realms = {},
					minYieldMultiplier = 1,
					maxYieldMultiplier = 1,
					resolveYield = function(_row: Gathering.Node, _realm: unknown, _multiplier: unknown): number?
						return 1
					end,
				})
				local awarded = assert(single.step(gathering(), node(), complete("claim-a"), 3))
				expect(awarded.yieldAmount):toBe(1)
				expect(single.computeYield(node(), nil, nil)):toBe(1)
				expect(single.step(awarded.state, node(), start, 10) ~= nil):toBe(true)
			end
		)
	end)
end
