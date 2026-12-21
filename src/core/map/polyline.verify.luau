--!strict
local Bdd = require("@verify/src/bdd")
local Polyline = require("./polyline")
local Verify = require("@verify/src/core")

local function peak(): { Polyline.PixelPoint }
	return { { x = 0, y = 0 }, { x = 1, y = 1 }, { x = 2, y = 0 } }
end

local function zigzag(): { Polyline.PixelPoint }
	return { { x = 0, y = 0 }, { x = 1, y = 2 }, { x = 2, y = 0 }, { x = 3, y = 2 }, { x = 4, y = 0 } }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("map polyline", function()
		it("returns a separate copy of routes too short to simplify or smooth", function()
			local empty: { Polyline.PixelPoint } = {}
			local single = { { x = 3, y = 4 } }
			local pair = { { x = 0, y = 0 }, { x = 5, y = 5 } }
			expect(Polyline.simplifyPolyline(empty, 1)):toEqual({})
			expect(Polyline.simplifyPolyline(empty, 1) == empty):toBe(false)
			expect(Polyline.simplifyPolyline(single, 1)):toEqual({ { x = 3, y = 4 } })
			expect(Polyline.simplifyPolyline(pair, 100)):toEqual({ { x = 0, y = 0 }, { x = 5, y = 5 } })
			expect(Polyline.simplifyPolyline(pair, 100) == pair):toBe(false)
			expect(Polyline.smoothPolyline(empty)):toEqual({})
			expect(Polyline.smoothPolyline(single)):toEqual({ { x = 3, y = 4 } })
			expect(Polyline.smoothPolyline(pair)):toEqual({ { x = 0, y = 0 }, { x = 5, y = 5 } })
			expect(Polyline.smoothPolyline(pair) == pair):toBe(false)
		end)

		it("drops a point exactly at the tolerance and keeps one just beyond it", function()
			expect(Polyline.simplifyPolyline(peak(), 1)):toEqual({ { x = 0, y = 0 }, { x = 2, y = 0 } })
			expect(Polyline.simplifyPolyline(peak(), 0.99)):toEqual(peak())
		end)

		it("removes collinear points at zero tolerance and keeps every real corner", function()
			local line = { { x = 0, y = 0 }, { x = 1, y = 0 }, { x = 2, y = 0 }, { x = 3, y = 0 } }
			expect(Polyline.simplifyPolyline(line, 0)):toEqual({ { x = 0, y = 0 }, { x = 3, y = 0 } })
			expect(Polyline.simplifyPolyline(peak(), 0)):toEqual(peak())
		end)

		it("keeps every point under a negative tolerance", function()
			local line = { { x = 0, y = 0 }, { x = 1, y = 0 }, { x = 2, y = 0 }, { x = 3, y = 0 } }
			expect(Polyline.simplifyPolyline(line, -1)):toEqual(line)
		end)

		it("reduces a route to its endpoints under an infinite or undefined tolerance", function()
			local ends = { { x = 0, y = 0 }, { x = 4, y = 0 } }
			expect(Polyline.simplifyPolyline(zigzag(), math.huge)):toEqual(ends)
			expect(Polyline.simplifyPolyline(zigzag(), math.nan)):toEqual(ends)
		end)

		it("keeps corners in route order when both halves need refinement", function()
			expect(Polyline.simplifyPolyline(zigzag(), 0.5)):toEqual(zigzag())
			local noisy = {
				{ x = 0, y = 0 },
				{ x = 1, y = 0.1 },
				{ x = 2, y = 4 },
				{ x = 3, y = 0.1 },
				{ x = 4, y = 0 },
			}
			expect(Polyline.simplifyPolyline(noisy, 0.5)):toEqual({
				{ x = 0, y = 0 },
				{ x = 1, y = 0.1 },
				{ x = 2, y = 4 },
				{ x = 3, y = 0.1 },
				{ x = 4, y = 0 },
			})
			expect(Polyline.simplifyPolyline(noisy, 3.5)):toEqual({
				{ x = 0, y = 0 },
				{ x = 2, y = 4 },
				{ x = 4, y = 0 },
			})
		end)

		it("measures from the shared point when a route closes on itself", function()
			local loop = { { x = 0, y = 0 }, { x = 3, y = 4 }, { x = 0, y = 0 } }
			expect(Polyline.simplifyPolyline(loop, 4.99)):toEqual(loop)
			expect(Polyline.simplifyPolyline(loop, 5)):toEqual({ { x = 0, y = 0 }, { x = 0, y = 0 } })
		end)

		it("reuses the retained input points without changing the input route", function()
			local points = zigzag()
			local simplified = Polyline.simplifyPolyline(points, 0.5)
			expect(simplified == points):toBe(false)
			expect(simplified[1] == points[1]):toBe(true)
			expect(simplified[3] == points[3]):toBe(true)
			expect(points):toEqual(zigzag())
			expect(#points):toBe(5)
		end)

		it("cuts each interior corner at one quarter and three quarters of its segments", function()
			local corner = { { x = 0, y = 0 }, { x = 4, y = 0 }, { x = 4, y = 4 } }
			expect(Polyline.smoothPolyline(corner)):toEqual({
				{ x = 0, y = 0 },
				{ x = 3, y = 0 },
				{ x = 4, y = 1 },
				{ x = 4, y = 4 },
			})
			local path = { { x = 0, y = 0 }, { x = 4, y = 0 }, { x = 4, y = 4 }, { x = 8, y = 4 } }
			expect(Polyline.smoothPolyline(path)):toEqual({
				{ x = 0, y = 0 },
				{ x = 3, y = 0 },
				{ x = 4, y = 1 },
				{ x = 4, y = 3 },
				{ x = 5, y = 4 },
				{ x = 8, y = 4 },
			})
		end)

		it("keeps the endpoints, grows by two points per interior corner and leaves the input alone", function()
			local points = zigzag()
			local smoothed = Polyline.smoothPolyline(points)
			expect(#smoothed):toBe(8)
			expect(smoothed[1]):toEqual({ x = 0, y = 0 })
			expect(smoothed[8]):toEqual({ x = 4, y = 0 })
			expect(points):toEqual(zigzag())
			expect(Polyline.smoothPolyline(points)):toEqual(smoothed)
			expect(#Polyline.smoothPolyline(smoothed)):toBe(14)
		end)
	end)
end
