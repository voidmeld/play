--!strict
local Bdd = require("@verify/src/bdd")
local Polyline = require("./polyline")
local Verify = require("@verify/src/core")

local function zigzag(): { Polyline.PixelPoint }
	return { { x = 0, y = 0 }, { x = 1, y = 2 }, { x = 2, y = 0 }, { x = 3, y = 2 }, { x = 4, y = 0 } }
end

local function lock<T>(value: T & {}): T
	table.freeze(value)
	return value
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("map polyline", function()
		it("returns copies of the retained points, so editing a simplified route leaves the input alone", function()
			local points = zigzag()
			local simplified = Polyline.simplifyPolyline(points, 0.5)
			expect(simplified == points):toBe(false)
			expect(#simplified):toBe(5)
			for index, point in simplified do
				expect(point == points[index]):toBe(false)
				expect(point):toEqual(points[index])
				point.x += 100
				point.y -= 100
			end
			expect(points):toEqual(zigzag())
			expect(#points):toBe(5)
			local ends = Polyline.simplifyPolyline(points, 2)
			expect(ends):toEqual({ { x = 0, y = 0 }, { x = 4, y = 0 } })
			expect(ends[1] == points[1]):toBe(false)
			expect(ends[2] == points[5]):toBe(false)
		end)

		it("returns copies of the points of a route too short to simplify or smooth", function()
			local single = { { x = 3, y = 4 } }
			local pair = { { x = 0, y = 0 }, { x = 5, y = 5 } }
			for _, route in { single, pair } do
				for _, result in { Polyline.simplifyPolyline(route, 1), Polyline.smoothPolyline(route) } do
					expect(#result):toBe(#route)
					for index, point in result do
						expect(point == route[index]):toBe(false)
						point.x = -1
					end
				end
			end
			expect(single):toEqual({ { x = 3, y = 4 } })
			expect(pair):toEqual({ { x = 0, y = 0 }, { x = 5, y = 5 } })
		end)

		it("returns copies of the endpoints when smoothing, so editing them leaves the input alone", function()
			local points = zigzag()
			local smoothed = Polyline.smoothPolyline(points)
			expect(smoothed[1] == points[1]):toBe(false)
			expect(smoothed[#smoothed] == points[#points]):toBe(false)
			for _, point in smoothed do
				point.x += 100
			end
			expect(points):toEqual(zigzag())
		end)

		it("accepts a frozen route of frozen points and returns editable routes", function()
			local route: { Polyline.PixelPoint } = {}
			for index, point in zigzag() do
				route[index] = lock(point)
			end
			lock(route)
			local short: { Polyline.PixelPoint } = lock({ lock({ x = 1, y = 2 }) })
			expect(table.isfrozen(route) and table.isfrozen(route[1]) and table.isfrozen(short[1])):toBe(true)
			for _, result in
				{
					Polyline.simplifyPolyline(route, 0.5),
					Polyline.smoothPolyline(route),
					Polyline.simplifyPolyline(short, 0),
					Polyline.smoothPolyline(short),
				}
			do
				expect(table.isfrozen(result)):toBe(false)
				for _, point in result do
					expect(table.isfrozen(point)):toBe(false)
				end
			end
			expect(route):toEqual(zigzag())
		end)
	end)
end
