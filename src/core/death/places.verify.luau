--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./places")
local Verify = require("@verify/src/core")

local Places = Module.places({
	zones = { "vale", "front" },
	places = {
		vale = {
			{ poiId = "vale.shrine", name = "Shrine", kind = "shrine" },
			{ poiId = "vale.camp", name = "Camp", kind = "camp", wake = { x = 4, z = 0 } },
		},
		front = {
			{ poiId = "front.camp_red", name = "Red Camp", kind = "camp" },
			{ poiId = "front.camp_blue", name = "Blue Camp", kind = "camp" },
		},
	},
	arrivals = { vale = { poiId = "vale.hub", name = "Hub", kind = "hub", wake = { x = 1, z = 2 } } },
	posts = {
		front = {
			{ poiId = "front.post_red", name = "Red Post", faction = "red" },
			{ poiId = "front.post_blue", name = "Blue Post", faction = "blue", wake = { x = 0, z = -3 } },
		},
	},
})

local function point(x: number, z: number): Module.Point
	return { x = x, y = 0, z = z }
end

local function beacons(near: string?, far: string?): { Module.Beacon }
	return {
		{ poiId = "near", x = 100, z = 0, holder = near },
		{ poiId = "far", x = 900, z = 900, holder = far },
	}
end

local function ids(offers: { Module.Offer }): { string }
	local out = {}
	for _, offer in offers do
		table.insert(out, offer.id)
	end
	return out
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("recovery places", function()
		it("wakes the character at the placed recovery place nearest the fall", function()
			local positions =
				{ ["vale.shrine"] = point(0, 0), ["vale.camp"] = point(100, 0), ["vale.hub"] = point(0, 300) }
			expect(assert(Places.pick("vale", point(90, 0), positions)).poiId):toBe("vale.camp")
			expect(assert(Places.pick("vale", point(5, 0), positions)).poiId):toBe("vale.shrine")
			expect(assert(Places.pick("vale", point(0, 290), positions)).poiId):toBe("vale.hub")
		end)

		it("skips places the world did not place and uses the arrival position when given", function()
			expect(assert(Places.pick("vale", point(90, 0), { ["vale.shrine"] = point(0, 0) })).poiId):toBe(
				"vale.shrine"
			)
			expect(assert(Places.pick("vale", point(90, 0), {}, point(80, 0))).poiId):toBe("vale.hub")
			expect(Places.pick("vale", point(90, 0), {})):toBeNil()
		end)

		it("prefers the arrival and then authored order when no fall position is known", function()
			local positions = { ["vale.shrine"] = point(0, 0), ["vale.camp"] = point(100, 0) }
			expect(assert(Places.pick("vale", nil, positions)).poiId):toBe("vale.shrine")
			expect(assert(Places.pick("vale", nil, positions, point(1, 1))).poiId):toBe("vale.hub")
		end)

		it("names places, arrivals and posts, and shifts wake points by their offsets", function()
			expect(Places.nameFor("vale", "vale.hub")):toBe("Hub")
			expect(Places.nameFor("front", "front.post_blue")):toBe("Blue Post")
			expect(Places.nameFor("vale", "missing")):toBeNil()
			expect(Places.wakePointFor("vale", "vale.camp", { x = 1, y = 2, z = 3 })):toEqual({ x = 5, y = 2, z = 3 })
			expect(Places.wakePointFor("vale", "vale.hub", { x = 0, y = 0, z = 0 })):toEqual({ x = 1, y = 0, z = 2 })
			expect(Places.wakePointFor("front", "front.post_blue", { x = 0, y = 0, z = 0 })):toEqual({
				x = 0,
				y = 0,
				z = -3,
			})
			local anchor = { x = 7, y = 7, z = 7 }
			expect(Places.wakePointFor("vale", "vale.shrine", anchor)):toBe(anchor)
		end)

		it("returns detached lists of frozen rows", function()
			local list = Places.forZone("vale")
			table.remove(list, 1)
			expect(#Places.forZone("vale")):toBe(2)
			expect(Places.forZone("vale")[1]):toBe(Places.forZone("vale")[1])
			expect(Places.zones()):toEqual({ "vale", "front" })
			expect(#Places.postsFor("vale")):toBe(0)
			expect(Places.postFor("front", "red")):toBe(Places.postsFor("front")[1])
		end)
	end)

	describe("forward posts", function()
		it("offers the post beside the camp while the faction holds the beacon nearest the fall", function()
			local offers = Places.offers("front", "red", "front.camp_red", point(120, 10), beacons("red", nil))
			expect(ids(offers)):toEqual({ "camp", "post" })
			expect(offers[1].name):toBe("Red Camp")
			expect(offers[2].poiId):toBe("front.post_red")
		end)

		it("withholds the post when the nearest beacon is unheld, rival held or only a farther one is held", function()
			for _, holders in { { nil, nil }, { "blue", "red" }, { nil, "red" } } do
				expect(
					ids(
						Places.offers("front", "red", "front.camp_red", point(120, 10), beacons(holders[1], holders[2]))
					)
				):toEqual({
					"camp",
				})
			end
			expect(ids(Places.offers("front", "red", "front.camp_red", nil, beacons("red", nil)))):toEqual({ "camp" })
		end)

		it("opens the post from a keep when any beacon is held", function()
			expect(ids(Places.offers("front", "red", "front.camp_red", point(120, 10), beacons(nil, "red"), true))):toEqual({
				"camp",
				"post",
			})
		end)

		it("never offers a post to a faction without one or a camp the zone does not name", function()
			expect(ids(Places.offers("front", "green", "front.camp_red", point(120, 10), beacons("green", nil)))):toEqual({
				"camp",
			})
			expect(ids(Places.offers("front", "red", "missing", point(120, 10), beacons("red", nil)))):toEqual({
				"post",
			})
		end)

		it("resolves choices, defaults to the camp and refuses unavailable offers", function()
			local open = Places.offers("front", "red", "front.camp_red", point(120, 10), beacons("red", nil))
			local closed = Places.offers("front", "red", "front.camp_red", point(120, 10), beacons(nil, nil))
			expect(assert(Places.resolve(open, "post")).poiId):toBe("front.post_red")
			expect(assert(Places.resolve(open, nil)).poiId):toBe("front.camp_red")
			expect(assert(Places.resolve(closed, "")).poiId):toBe("front.camp_red")
			expect(select(2, Places.resolve(closed, "post"))):toBe("post_unavailable")
			expect(select(2, Places.resolve(open, "teleport"))):toBe("unknown_choice")
			expect(select(2, Places.resolve({}, nil))):toBe("no_camp_for_faction")
		end)
	end)

	it("returns a frozen places rule set", function()
		expect(table.isfrozen(Places)):toBe(true)
	end)
end
