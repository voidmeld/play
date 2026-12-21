--!strict
local Bdd = require("@verify/src/bdd")
local Coordinates = require("./coordinates")
local Verify = require("@verify/src/core")

local function bounds(): Coordinates.Bounds
	return { minX = -100, maxX = 100, minZ = 0, maxZ = 50 }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("map coordinates", function()
		it("projects the corners and the centre of the bounds onto the unit square", function()
			expect(Coordinates.worldToMap(bounds(), { x = -100, z = 0 })):toEqual({ u = 0, v = 0 })
			expect(Coordinates.worldToMap(bounds(), { x = 100, z = 50 })):toEqual({ u = 1, v = 1 })
			expect(Coordinates.worldToMap(bounds(), { x = 0, z = 25 })):toEqual({ u = 0.5, v = 0.5 })
			expect(Coordinates.mapToWorld(bounds(), { u = 0, v = 0 })):toEqual({ x = -100, z = 0 })
			expect(Coordinates.mapToWorld(bounds(), { u = 1, v = 1 })):toEqual({ x = 100, z = 50 })
			expect(Coordinates.mapToWorld(bounds(), { u = 0.25, v = 0.5 })):toEqual({ x = -50, z = 25 })
		end)

		it("clamps normalized points outside the unit square onto the bounds", function()
			expect(Coordinates.mapToWorld(bounds(), { u = -1, v = 2 })):toEqual({ x = -100, z = 50 })
			expect(Coordinates.mapToWorld(bounds(), { u = 1e308, v = -1e308 })):toEqual({ x = 100, z = 0 })
			expect(Coordinates.worldToMap(bounds(), { x = -1e308, z = 1e308 })):toEqual({ u = 0, v = 1 })
		end)

		it("refuses bounds with a zero or inverted span on either axis", function()
			local point = { x = 0, z = 0 }
			expect(Coordinates.worldToMap({ minX = 0, maxX = 10, minZ = 5, maxZ = 5 }, point)):toBeNil()
			expect(Coordinates.worldToMap({ minX = 10, maxX = 0, minZ = 0, maxZ = 5 }, point)):toBeNil()
			expect(Coordinates.worldToMap({ minX = 0, maxX = 10, minZ = 5, maxZ = 0 }, point)):toBeNil()
			expect(Coordinates.mapToWorld({ minX = 10, maxX = 0, minZ = 0, maxZ = 5 }, { u = 0, v = 0 })):toBeNil()
		end)

		it("refuses non-finite bounds and a span that overflows", function()
			local point = { x = 0, z = 0 }
			expect(Coordinates.worldToMap({ minX = 0, maxX = math.huge, minZ = 0, maxZ = 1 }, point)):toBeNil()
			expect(Coordinates.worldToMap({ minX = -math.huge, maxX = 0, minZ = 0, maxZ = 1 }, point)):toBeNil()
			expect(Coordinates.worldToMap({ minX = 0, maxX = 1, minZ = math.nan, maxZ = 1 }, point)):toBeNil()
			expect(Coordinates.worldToMap({ minX = -1e308, maxX = 1e308, minZ = 0, maxZ = 1 }, point)):toBeNil()
			expect(Coordinates.mapToWorld({ minX = 0, maxX = 1, minZ = -1e308, maxZ = 1e308 }, { u = 0, v = 0 })):toBeNil()
		end)

		it("refuses bounds that are missing a field, carry an unknown field or are not a table", function()
			local point = { x = 0, z = 0 }
			expect(Coordinates.worldToMap({ minX = 0, maxX = 1, minZ = 0 }, point)):toBeNil()
			expect(Coordinates.worldToMap({ minX = 0, maxX = 1, minZ = 0, maxZ = 1, minY = 0 }, point)):toBeNil()
			expect(Coordinates.worldToMap({ minX = "0", maxX = 1, minZ = 0, maxZ = 1 }, point)):toBeNil()
			expect(Coordinates.worldToMap({ 0, 1, 0, 1 }, point)):toBeNil()
			expect(Coordinates.worldToMap(nil, point)):toBeNil()
			expect(Coordinates.worldToMap("bounds", point)):toBeNil()
			expect(Coordinates.mapToWorld(nil, { u = 0, v = 0 })):toBeNil()
		end)

		it("refuses malformed and non-finite world points", function()
			expect(Coordinates.worldToMap(bounds(), nil)):toBeNil()
			expect(Coordinates.worldToMap(bounds(), {})):toBeNil()
			expect(Coordinates.worldToMap(bounds(), { x = 0 })):toBeNil()
			expect(Coordinates.worldToMap(bounds(), { x = 0, z = 0, y = 0 })):toBeNil()
			expect(Coordinates.worldToMap(bounds(), { x = "0", z = 0 })):toBeNil()
			expect(Coordinates.worldToMap(bounds(), { x = 0, z = math.huge })):toBeNil()
			expect(Coordinates.worldToMap(bounds(), { x = -math.huge, z = 0 })):toBeNil()
			expect(Coordinates.worldToMap(bounds(), { u = 0, v = 0 })):toBeNil()
		end)

		it("refuses malformed and non-finite normalized points", function()
			expect(Coordinates.mapToWorld(bounds(), nil)):toBeNil()
			expect(Coordinates.mapToWorld(bounds(), {})):toBeNil()
			expect(Coordinates.mapToWorld(bounds(), { u = 0 })):toBeNil()
			expect(Coordinates.mapToWorld(bounds(), { u = 0, v = 0, w = 0 })):toBeNil()
			expect(Coordinates.mapToWorld(bounds(), { u = 0, v = "0" })):toBeNil()
			expect(Coordinates.mapToWorld(bounds(), { u = math.nan, v = 0 })):toBeNil()
			expect(Coordinates.mapToWorld(bounds(), { u = 0, v = math.huge })):toBeNil()
			expect(Coordinates.mapToWorld(bounds(), { x = 0, z = 0 })):toBeNil()
		end)

		it("returns frozen points and leaves the supplied tables unchanged and unfrozen", function()
			local area = bounds()
			local world = { x = 50, z = 10 }
			local normalized = { u = 0.75, v = 0.2 }
			local projected = assert(Coordinates.worldToMap(area, world))
			local restored = assert(Coordinates.mapToWorld(area, normalized))
			expect(table.isfrozen(projected)):toBe(true)
			expect(table.isfrozen(restored)):toBe(true)
			expect(area):toEqual(bounds())
			expect(world):toEqual({ x = 50, z = 10 })
			expect(normalized):toEqual({ u = 0.75, v = 0.2 })
			expect(table.isfrozen(area)):toBe(false)
			expect(table.isfrozen(world)):toBe(false)
			expect(table.isfrozen(normalized)):toBe(false)
		end)

		it("gives the same answer for the same input and accepts frozen input", function()
			local area = table.freeze(bounds())
			local world = table.freeze({ x = 12.5, z = 37.5 })
			local first = assert(Coordinates.worldToMap(area, world))
			local second = assert(Coordinates.worldToMap(area, world))
			expect(first):toEqual(second)
			expect(first == second):toBe(false)
			expect(Coordinates.mapToWorld(area, first)):toEqual({ x = 12.5, z = 37.5 })
		end)
	end)
end
