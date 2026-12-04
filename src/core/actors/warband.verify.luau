--!strict

local Bdd = require("@verify/src/bdd")
local Route = require("./route")
local Verify = require("@verify/src/core")
local Warband = require("./warband")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("patrol routes and formations", function()
		it("places a timed station at the end of a shortened route", function()
			local built = Route.build({
				{ routes = { { points = { { x = 0, z = 0 }, { x = 10, z = 0 } } } }, stopShortStuds = 3 },
				{ holdSec = 4 },
			})
			expect(built.length):toBe(7)
			expect(built.stations[1].atS):toBe(7)
			expect(built.stations[1].sec):toBe(4)
		end)
		it("derives a scout route only for a configured watch point", function()
			local band: Warband.BandSpec = {
				id = "column",
				realm = "east",
				departDelaySec = 0,
				soldierMobId = "guard",
				captainMobId = "chief",
				scoutMobId = "runner",
				path = { { x = 0, z = 0 }, { x = 20, z = 0 } },
				length = 20,
				stations = {},
			}
			local scout: Warband.Scout = { size = 1, watchSec = 3, studsPerSec = 8, watch = {} }
			expect(#Warband.scoutsFor(scout, { band })):toBe(0)
			local result = Warband.scoutsFor(
				{ size = 1, watchSec = 3, studsPerSec = 8, watch = { column = { x = 8, z = 2 } } },
				{ band }
			)
			expect(#result):toBe(1)
			expect(result[1].scoutFor):toBe("column")
			expect(result[1].length):toBe(10)
			expect(result[1].stations[1].sec):toBe(3)
		end)
	end)
end
