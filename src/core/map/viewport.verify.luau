--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Viewport = require("./viewport")

type Fields = { [string]: unknown }

local function rows(): { Viewport.MarkerRow }
	return {
		{ zoneId = "hall", poiId = "gate", position = { u = 0.5, v = 0.5 } },
		{ zoneId = "hall", poiId = "well", position = { u = 0.625, v = 0.5 } },
		{ zoneId = "hall", poiId = "tower", position = { u = 1, v = 1 } },
		{ zoneId = "yard", poiId = "gate", position = { u = 0.5, v = 0.5 } },
	}
end

local function input(): Fields
	return {
		zoneId = "hall",
		exploredMap = { hall = { gate = true, well = true, tower = true }, yard = { gate = true } },
		markerRows = rows(),
		player = { u = 0.5, v = 0.5 },
		imageScale = 2,
	}
end

local function with(key: string, value: unknown): Fields
	local fields = input()
	fields[key] = value
	return fields
end

local function withRow(index: number, row: unknown): Fields
	local list: { unknown } = {}
	for position, value in rows() do
		list[position] = value
	end
	list[index] = row
	return with("markerRows", list)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("map viewport", function()
		it("builds the pan, the centred player and the revealed markers of the zone in row order", function()
			local view = assert(Viewport.build(input()))
			expect(view.imagePan):toEqual({ x = -0.5, y = -0.5 })
			expect(view.player):toEqual({ x = 0.5, y = 0.5, withinWindow = true, edgeClamped = false })
			expect(view.poiMarkers):toEqual({
				{
					zoneId = "hall",
					poiId = "gate",
					projection = { x = 0.5, y = 0.5, withinWindow = true, edgeClamped = false },
				},
				{
					zoneId = "hall",
					poiId = "well",
					projection = { x = 0.75, y = 0.5, withinWindow = true, edgeClamped = false },
				},
			})
			expect(view.trackedWaypoint):toBeNil()
		end)

		it("omits revealed markers outside the window and every marker of another zone", function()
			local view = assert(Viewport.build(with("player", { u = 1, v = 1 })))
			expect(#view.poiMarkers):toBe(1)
			expect(view.poiMarkers[1].poiId):toBe("tower")
			local yard = assert(Viewport.build(with("zoneId", "yard")))
			expect(#yard.poiMarkers):toBe(1)
			expect(yard.poiMarkers[1].zoneId):toBe("yard")
		end)

		it("builds an empty marker list when nothing has been explored", function()
			local view = assert(Viewport.build(with("exploredMap", {})))
			expect(view.poiMarkers):toEqual({})
			expect(view.player.withinWindow):toBe(true)
			local elsewhere = assert(Viewport.build(with("exploredMap", { yard = { gate = true } })))
			expect(elsewhere.poiMarkers):toEqual({})
		end)

		it("keeps a tracked waypoint inside the window unclamped", function()
			local view =
				assert(Viewport.build(with("trackedWaypoint", { zoneId = "hall", position = { u = 0.375, v = 0.5 } })))
			expect(view.trackedWaypoint):toEqual({ x = 0.25, y = 0.5, withinWindow = true, edgeClamped = false })
		end)

		it("refuses input that is not a table or carries an unknown field", function()
			expect(Viewport.build(nil)):toBeNil()
			expect(Viewport.build("hall")):toBeNil()
			expect(Viewport.build({})):toBeNil()
			expect(Viewport.build(with("extra", true))):toBeNil()
		end)

		it("refuses a missing or empty zone and a player outside the unit square", function()
			expect(Viewport.build(with("zoneId", nil))):toBeNil()
			expect(Viewport.build(with("zoneId", ""))):toBeNil()
			expect(Viewport.build(with("zoneId", 7))):toBeNil()
			expect(Viewport.build(with("zoneId", "cellar"))):toBeNil()
			expect(Viewport.build(with("player", nil))):toBeNil()
			expect(Viewport.build(with("player", { u = 1.5, v = 0.5 }))):toBeNil()
			expect(Viewport.build(with("player", { u = 0.5, v = math.nan }))):toBeNil()
			expect(Viewport.build(with("player", { u = 0.5, v = 0.5, w = 0 }))):toBeNil()
			expect(Viewport.build(with("player", { u = 0.5 }))):toBeNil()
		end)

		it("refuses an image scale that does not exceed the window", function()
			expect(Viewport.build(with("imageScale", nil))):toBeNil()
			expect(Viewport.build(with("imageScale", 1))):toBeNil()
			expect(Viewport.build(with("imageScale", 0))):toBeNil()
			expect(Viewport.build(with("imageScale", -2))):toBeNil()
			expect(Viewport.build(with("imageScale", math.huge))):toBeNil()
			expect(Viewport.build(with("imageScale", math.nan))):toBeNil()
			expect(Viewport.build(with("imageScale", "2"))):toBeNil()
		end)

		it("refuses marker rows that are empty, sparse, keyed or not a table", function()
			expect(Viewport.build(with("markerRows", nil))):toBeNil()
			expect(Viewport.build(with("markerRows", {}))):toBeNil()
			expect(Viewport.build(with("markerRows", "rows"))):toBeNil()
			expect(Viewport.build(with("markerRows", { [2] = rows()[1] }))):toBeNil()
			expect(Viewport.build(with("markerRows", { gate = rows()[1] }))):toBeNil()
		end)

		it("refuses a malformed marker row and a repeated identity", function()
			expect(Viewport.build(withRow(2, "well"))):toBeNil()
			expect(Viewport.build(withRow(2, { zoneId = "hall", poiId = "", position = { u = 0.5, v = 0.5 } }))):toBeNil()
			expect(Viewport.build(withRow(2, { zoneId = "", poiId = "well", position = { u = 0.5, v = 0.5 } }))):toBeNil()
			expect(Viewport.build(withRow(2, { zoneId = "hall", poiId = 2, position = { u = 0.5, v = 0.5 } }))):toBeNil()
			expect(Viewport.build(withRow(2, { zoneId = "hall", poiId = "well" }))):toBeNil()
			expect(Viewport.build(withRow(2, { zoneId = "hall", poiId = "well", position = { u = 2, v = 0.5 } }))):toBeNil()
			expect(
				Viewport.build(
					withRow(2, { zoneId = "hall", poiId = "well", position = { u = 0.5, v = 0.5 }, kind = "a" })
				)
			):toBeNil()
			expect(Viewport.build(withRow(2, { zoneId = "hall", poiId = "gate", position = { u = 0.1, v = 0.1 } }))):toBeNil()
		end)

		it("refuses explored progress that names an unknown zone or point or is not exactly true", function()
			expect(Viewport.build(with("exploredMap", nil))):toBeNil()
			expect(Viewport.build(with("exploredMap", "all"))):toBeNil()
			expect(Viewport.build(with("exploredMap", { cellar = {} }))):toBeNil()
			expect(Viewport.build(with("exploredMap", { [""] = {} }))):toBeNil()
			expect(Viewport.build(with("exploredMap", { { gate = true } }))):toBeNil()
			expect(Viewport.build(with("exploredMap", { hall = true }))):toBeNil()
			expect(Viewport.build(with("exploredMap", { hall = { cellar = true } }))):toBeNil()
			expect(Viewport.build(with("exploredMap", { hall = { gate = false } }))):toBeNil()
			expect(Viewport.build(with("exploredMap", { hall = { gate = 1 } }))):toBeNil()
			expect(Viewport.build(with("exploredMap", { hall = { "gate" } }))):toBeNil()
			expect(Viewport.build(with("exploredMap", { yard = { well = true } }))):toBeNil()
		end)

		it("refuses a tracked waypoint in another zone or with a malformed position", function()
			local position = { u = 0.5, v = 0.5 }
			expect(Viewport.build(with("trackedWaypoint", { zoneId = "yard", position = position }))):toBeNil()
			expect(Viewport.build(with("trackedWaypoint", { position = position }))):toBeNil()
			expect(Viewport.build(with("trackedWaypoint", { zoneId = "hall" }))):toBeNil()
			expect(Viewport.build(with("trackedWaypoint", { zoneId = "hall", position = { u = -1, v = 0.5 } }))):toBeNil()
			expect(Viewport.build(with("trackedWaypoint", { zoneId = "hall", position = position, poiId = "gate" }))):toBeNil()
			expect(Viewport.build(with("trackedWaypoint", "gate"))):toBeNil()
		end)

		it("leaves its input unchanged and repeats the same viewport for the same input", function()
			local source = with("trackedWaypoint", { zoneId = "hall", position = { u = 0, v = 0.5 } })
			local expected = with("trackedWaypoint", { zoneId = "hall", position = { u = 0, v = 0.5 } })
			local first = assert(Viewport.build(source))
			local second = assert(Viewport.build(source))
			expect(source):toEqual(expected)
			expect(first):toEqual(second)
			expect(first == second):toBe(false)
			expect(assert(first.trackedWaypoint).edgeClamped):toBe(true)
			expect(table.isfrozen(Viewport)):toBe(true)
		end)
	end)
end
