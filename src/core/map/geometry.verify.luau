--!strict
local Bdd = require("@verify/src/bdd")
local Geometry = require("./geometry")
local Verify = require("@verify/src/core")

local function near(left: number, right: number): boolean
	return math.abs(left - right) < 1e-9
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("map geometry", function()
		it("pans the image so the player sits at the window centre", function()
			expect(Geometry.imagePan(0.5, 0.5, 2)):toEqual({ x = -0.5, y = -0.5 })
			expect(Geometry.imagePan(0, 0, 2)):toEqual({ x = 0.5, y = 0.5 })
			expect(Geometry.imagePan(1, 1, 4)):toEqual({ x = -3.5, y = -3.5 })
			expect(Geometry.imagePan(0.25, 0.75, 4)):toEqual({ x = -0.5, y = -2.5 })
		end)

		it("refuses a pan for a scale that does not exceed the window or is not finite", function()
			expect(Geometry.imagePan(0.5, 0.5, 1)):toBeNil()
			expect(Geometry.imagePan(0.5, 0.5, 0)):toBeNil()
			expect(Geometry.imagePan(0.5, 0.5, -2)):toBeNil()
			expect(Geometry.imagePan(0.5, 0.5, math.huge)):toBeNil()
			expect(Geometry.imagePan(0.5, 0.5, math.nan)):toBeNil()
			expect(Geometry.imagePan(0.5, 0.5, "2")):toBeNil()
			expect(Geometry.imagePan(0.5, 0.5, nil)):toBeNil()
			expect(assert(Geometry.imagePan(0.5, 0.5, 1.5)).x):toBe(-0.25)
		end)

		it("refuses a pan for a player outside the unit square", function()
			expect(Geometry.imagePan(-0.01, 0.5, 2)):toBeNil()
			expect(Geometry.imagePan(1.01, 0.5, 2)):toBeNil()
			expect(Geometry.imagePan(0.5, -0.01, 2)):toBeNil()
			expect(Geometry.imagePan(0.5, 1.01, 2)):toBeNil()
			expect(Geometry.imagePan(math.nan, 0.5, 2)):toBeNil()
			expect(Geometry.imagePan(0.5, math.huge, 2)):toBeNil()
			expect(Geometry.imagePan("0.5", 0.5, 2)):toBeNil()
			expect(Geometry.imagePan(nil, 0.5, 2)):toBeNil()
		end)

		it("projects a marker on the player to the window centre", function()
			expect(Geometry.projectMarker(0.2, 0.9, 0.2, 0.9, 3)):toEqual({
				x = 0.5,
				y = 0.5,
				withinWindow = true,
				edgeClamped = false,
			})
		end)

		it("counts a marker exactly on the window radius as inside and one beyond it as outside", function()
			expect(Geometry.projectMarker(0.5, 0.5, 0.75, 0.5, 2)):toEqual({
				x = 1,
				y = 0.5,
				withinWindow = true,
				edgeClamped = false,
			})
			expect(Geometry.projectMarker(0.5, 0.5, 0.5, 0.25, 2)):toEqual({
				x = 0.5,
				y = 0,
				withinWindow = true,
				edgeClamped = false,
			})
			local outside = assert(Geometry.projectMarker(0.5, 0.5, 0.75, 0.75, 2))
			expect(outside.x):toBe(1)
			expect(outside.y):toBe(1)
			expect(outside.withinWindow):toBe(false)
			expect(outside.edgeClamped):toBe(false)
		end)

		it("refuses a marker projection when any argument is out of range or not a number", function()
			expect(Geometry.projectMarker(-0.1, 0.5, 0.5, 0.5, 2)):toBeNil()
			expect(Geometry.projectMarker(0.5, 1.1, 0.5, 0.5, 2)):toBeNil()
			expect(Geometry.projectMarker(0.5, 0.5, -0.1, 0.5, 2)):toBeNil()
			expect(Geometry.projectMarker(0.5, 0.5, 0.5, 1.1, 2)):toBeNil()
			expect(Geometry.projectMarker(0.5, 0.5, math.nan, 0.5, 2)):toBeNil()
			expect(Geometry.projectMarker(0.5, 0.5, 0.5, math.huge, 2)):toBeNil()
			expect(Geometry.projectMarker(0.5, 0.5, 0.5, "0.5", 2)):toBeNil()
			expect(Geometry.projectMarker(0.5, 0.5, 0.5, 0.5, 1)):toBeNil()
			expect(Geometry.projectMarker(0.5, 0.5, 0.5, 0.5, math.huge)):toBeNil()
			expect(Geometry.projectMarker(0.5, 0.5, 0.5, 0.5, nil)):toBeNil()
		end)

		it("leaves a tracked waypoint inside the window where a marker would be", function()
			expect(Geometry.projectTrackedWaypoint(0.5, 0.5, 0.6, 0.4, 2)):toEqual(
				Geometry.projectMarker(0.5, 0.5, 0.6, 0.4, 2)
			)
			expect(Geometry.projectTrackedWaypoint(0.5, 0.5, 0.75, 0.5, 2)):toEqual({
				x = 1,
				y = 0.5,
				withinWindow = true,
				edgeClamped = false,
			})
		end)

		it("pulls a tracked waypoint outside the window onto the rim along its bearing", function()
			expect(Geometry.projectTrackedWaypoint(0.5, 0.5, 0.5, 0, 4)):toEqual({
				x = 0.5,
				y = 0,
				withinWindow = false,
				edgeClamped = true,
			})
			local diagonal = assert(Geometry.projectTrackedWaypoint(0, 0, 1, 1, 8))
			local reach = 0.5 / math.sqrt(2)
			expect(near(diagonal.x, 0.5 + reach)):toBe(true)
			expect(near(diagonal.y, 0.5 + reach)):toBe(true)
			expect(near(math.sqrt((diagonal.x - 0.5) ^ 2 + (diagonal.y - 0.5) ^ 2), 0.5)):toBe(true)
			expect(diagonal.withinWindow):toBe(false)
			expect(diagonal.edgeClamped):toBe(true)
			local opposite = assert(Geometry.projectTrackedWaypoint(1, 1, 0, 0, 8))
			expect(near(opposite.x, 0.5 - reach)):toBe(true)
			expect(near(opposite.y, 0.5 - reach)):toBe(true)
		end)

		it("refuses a tracked waypoint under the same rules as a marker", function()
			expect(Geometry.projectTrackedWaypoint(0.5, 0.5, 1.5, 0.5, 2)):toBeNil()
			expect(Geometry.projectTrackedWaypoint(0.5, 0.5, 0.5, -0.5, 2)):toBeNil()
			expect(Geometry.projectTrackedWaypoint(2, 0.5, 0.5, 0.5, 2)):toBeNil()
			expect(Geometry.projectTrackedWaypoint(0.5, 0.5, 0.5, 0.5, 1)):toBeNil()
			expect(Geometry.projectTrackedWaypoint(0.5, 0.5, math.nan, 0.5, 2)):toBeNil()
			expect(Geometry.projectTrackedWaypoint(0.5, 0.5, 0.5, 0.5, "2")):toBeNil()
		end)

		it("returns a fresh equal projection for repeated calls", function()
			local first = assert(Geometry.projectTrackedWaypoint(0.1, 0.2, 0.9, 0.8, 3))
			local second = assert(Geometry.projectTrackedWaypoint(0.1, 0.2, 0.9, 0.8, 3))
			expect(first):toEqual(second)
			expect(first == second):toBe(false)
			expect(Geometry.imagePan(0.1, 0.2, 3)):toEqual(Geometry.imagePan(0.1, 0.2, 3))
			expect(table.isfrozen(Geometry)):toBe(true)
		end)
	end)
end
