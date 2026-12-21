--!strict

local Bdd = require("@verify/src/bdd")
local Exploration = require("../core/map/exploration")
local Map = require("./map")
local Renderer = require("../core/map/renderer")
local Updates = require("../core/map/updates")
local Verify = require("@verify/src/core")
local Viewport = require("../core/map/viewport")

type Kind = "a" | "b"
type Handle = { id: string }
type Probe = { calls: { string }, failing: { [string]: boolean }, enabled: boolean, composed: number }

local function records(): { Exploration.Record<Kind> }
	return {
		{ zoneId = "hall", poiId = "gate", displayName = "Gate", kind = "a", position = { u = 0.5, v = 0.5 } },
		{ zoneId = "hall", poiId = "well", displayName = "Well", kind = "b", position = { u = 0.625, v = 0.5 } },
		{ zoneId = "yard", poiId = "gate", displayName = "Gate", kind = "a", position = { u = 0.5, v = 0.5 } },
	}
end

local function fixture()
	local probe: Probe = { calls = {}, failing = {}, enabled = true, composed = 0 }
	local exploration = Exploration.new({
		readKind = function(value: unknown): Kind?
			return if value == "a" then "a" elseif value == "b" then "b" else nil
		end,
		revealRadius = 10,
	})
	local renderer = Renderer.new({
		normalize = exploration.catalog.normalize,
		resolve = function(preferred: unknown, explicit: unknown): Renderer.Surface?
			if preferred ~= "pointer" and preferred ~= "touch" then
				return nil
			end
			return {
				preferredInput = preferred,
				enabled = probe.enabled and explicit ~= false,
				diameterPx = 120,
				northLocked = true,
				rotates = false,
			}
		end,
		update = Updates.new(10).transition,
	})
	local function log(text: string)
		table.insert(probe.calls, text)
	end
	local function place(x: number, y: number): string
		return string.format("%.3f,%.3f", x, y)
	end
	local map = Map.create({
		compose = function(input: unknown): Renderer.Result?
			probe.composed += 1
			return renderer.compose(input)
		end,
		host = {
			mountMarker = function(row: Map.MarkerRow): Handle?
				log("mount:" .. row.zoneId .. "/" .. row.poiId .. "@" .. place(row.x, row.y))
				return if probe.failing[row.poiId] then nil else { id = row.zoneId .. "/" .. row.poiId }
			end,
			moveMarker = function(handle: Handle, row: Map.MarkerRow)
				log("move:" .. handle.id .. "@" .. place(row.x, row.y))
			end,
			unmountMarker = function(handle: Handle)
				log("unmount:" .. handle.id)
			end,
			setPan = function(pan: Map.ScreenPoint)
				log("pan:" .. place(pan.x, pan.y))
			end,
			setPlayer = function(point: Map.ScreenPoint)
				log("player:" .. place(point.x, point.y))
			end,
			setWaypoint = function(view: Map.WaypointView?)
				log(
					if view == nil
						then "waypoint:none"
						else "waypoint:" .. place(view.x, view.y) .. ":" .. tostring(view.edgeClamped)
				)
			end,
			setVisible = function(visible: boolean)
				log("visible:" .. tostring(visible))
			end,
		},
	})
	local function sample(
		at: number,
		u: number,
		explored: { [string]: true },
		waypoint: Viewport.TrackedWaypoint?
	): Map.Sample<Kind>
		return {
			preferredInput = "touch",
			sample = { atSeconds = at, player = { u = u, v = 0.5 }, markerRevision = 0 },
			zoneId = "hall",
			markerRows = records(),
			exploredMap = { hall = explored },
			imageScale = 2,
			trackedWaypoint = waypoint,
		}
	end
	local function drain(): { string }
		local calls = probe.calls
		probe.calls = {}
		return calls
	end
	return map, probe, sample, drain
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roblox map", function()
		it("mounts the surface, pan, player and revealed markers on the first sample", function()
			local map, _, sample, drain = fixture()
			expect({ map.sample(sample(1, 0.5, { gate = true, well = true })) }):toEqual({ true })
			expect(drain()):toEqual({
				"visible:true",
				"pan:-0.500,-0.500",
				"player:0.500,0.500",
				"mount:hall/gate@0.500,0.500",
				"mount:hall/well@0.750,0.500",
			})
			expect(map.mounted()):toBe(2)
			expect(map.updateState()):toEqual({ lastSampleAtSeconds = 1, lastPanAtSeconds = 1, markerRevision = 0 })
		end)

		it("makes no host call for a quiet sample or a due sample that changes nothing", function()
			local map, probe, sample, drain = fixture()
			map.sample(sample(1, 0.5, { gate = true, well = true }))
			drain()
			expect(map.sample(sample(1.01, 0.75, { gate = true, well = true }))):toBe(true)
			expect(drain()):toEqual({})
			expect(map.updateState().lastPanAtSeconds):toBe(1)
			expect(map.sample(sample(1.2, 0.5, { gate = true, well = true }))):toBe(true)
			expect(drain()):toEqual({})
			expect(map.updateState().lastPanAtSeconds):toBe(1.2)
			expect(probe.composed):toBe(3)
		end)

		it("moves a changed marker once, unmounts a removed one once and mounts an added one", function()
			local map, _, sample, drain = fixture()
			map.sample(sample(1, 0.5, { gate = true, well = true }))
			drain()
			map.sample(sample(2, 0.625, { gate = true, well = true }))
			expect(drain()):toEqual({
				"pan:-0.750,-0.500",
				"move:hall/gate@0.250,0.500",
				"move:hall/well@0.500,0.500",
			})
			map.sample(sample(3, 0.625, { gate = true }))
			expect(drain()):toEqual({ "unmount:hall/well" })
			map.sample(sample(4, 0.625, { gate = true }))
			expect(drain()):toEqual({})
			expect(map.mounted()):toBe(1)
			map.sample(sample(5, 0.625, { gate = true, well = true }))
			expect(drain()):toEqual({ "mount:hall/well@0.500,0.500" })
			map.sample(sample(6, 0.875, { gate = true, well = true }))
			expect(drain()):toEqual({ "pan:-1.250,-0.500", "move:hall/well@0.000,0.500", "unmount:hall/gate" })
		end)

		it("hides a disabled surface once, keeps its markers and shows it again", function()
			local map, probe, sample, drain = fixture()
			map.sample(sample(1, 0.5, { gate = true }))
			drain()
			probe.enabled = false
			map.sample(sample(2, 0.75, { gate = true }))
			map.sample(sample(3, 0.75, { gate = true }))
			expect(drain()):toEqual({ "visible:false" })
			expect(map.updateState().lastSampleAtSeconds):toBe(1)
			expect(map.mounted()):toBe(1)
			probe.enabled = true
			map.sample(sample(4, 0.5, { gate = true }))
			expect(drain()):toEqual({ "visible:true" })
			local disabled = sample(5, 0.5, { gate = true })
			disabled.explicitEnabled = false
			map.sample(disabled)
			expect(drain()):toEqual({ "visible:false" })
		end)

		it("sets, moves and clears the tracked waypoint and clamps one outside the window", function()
			local map, _, sample, drain = fixture()
			local inside = { zoneId = "hall", position = { u = 0.5, v = 0.625 } }
			map.sample(sample(1, 0.5, { gate = true }, inside))
			expect(drain()[5]):toBe("waypoint:0.500,0.750:false")
			map.sample(sample(2, 0.5, { gate = true }, inside))
			expect(drain()):toEqual({})
			map.sample(sample(3, 0.5, { gate = true }, { zoneId = "hall", position = { u = 1, v = 0.5 } }))
			expect(drain()):toEqual({ "waypoint:1.000,0.500:true" })
			map.sample(sample(4, 0.5, { gate = true }))
			map.sample(sample(5, 0.5, { gate = true }))
			expect(drain()):toEqual({ "waypoint:none" })
		end)

		it("does not retry a failed mount every sample but retries when the row changes", function()
			local map, probe, sample, drain = fixture()
			probe.failing.well = true
			map.sample(sample(1, 0.5, { gate = true, well = true }))
			expect(map.mounted()):toBe(1)
			drain()
			map.sample(sample(2, 0.5, { gate = true, well = true }))
			map.sample(sample(3, 0.5, { gate = true, well = true }))
			expect(drain()):toEqual({})
			map.sample(sample(4, 0.5625, { gate = true, well = true }))
			expect(drain()):toEqual({
				"pan:-0.625,-0.500",
				"move:hall/gate@0.375,0.500",
				"mount:hall/well@0.625,0.500",
			})
			probe.failing.well = nil
			map.sample(sample(5, 0.5, { gate = true, well = true }))
			expect(drain()):toEqual({
				"pan:-0.500,-0.500",
				"move:hall/gate@0.500,0.500",
				"mount:hall/well@0.750,0.500",
			})
			map.sample(sample(6, 0.5, { gate = true }))
			map.sample(sample(7, 0.5, { gate = true, well = true }))
			expect(drain()):toEqual({ "unmount:hall/well", "mount:hall/well@0.750,0.500" })
			expect(map.mounted()):toBe(2)
		end)

		it("refuses a sample the renderer rejects without a host call or a state change", function()
			local map, _, sample, drain = fixture()
			map.sample(sample(1, 0.5, { gate = true }))
			drain()
			expect({ map.sample(sample(0.5, 0.5, { gate = true })) }):toEqual({ false, "sample_refused" })
			expect({ map.sample(sample(2, 0.5, { missing = true })) }):toEqual({ false, "sample_refused" })
			expect(drain()):toEqual({})
			expect(map.updateState().lastSampleAtSeconds):toBe(1)
		end)

		it("disposes once and makes no host call afterwards", function()
			local map, probe, sample, drain = fixture()
			map.sample(
				sample(1, 0.5, { gate = true, well = true }, { zoneId = "hall", position = { u = 0.5, v = 0.5 } })
			)
			drain()
			map.dispose()
			local released = drain()
			table.sort(released)
			expect(released):toEqual({ "unmount:hall/gate", "unmount:hall/well", "visible:false", "waypoint:none" })
			map.dispose()
			expect({ map.sample(sample(2, 0.75, { gate = true })) }):toEqual({ false, "disposed" })
			expect(drain()):toEqual({})
			expect(map.mounted()):toBe(0)
			expect(probe.composed):toBe(1)
		end)

		it("tracks one world waypoint and reports arrival inside its radius", function()
			local waypoint = Map.waypoint({
				radius = 5,
				normalize = function(zoneId: string, point: Map.WorldPoint): Viewport.NormalizedPoint?
					return if zoneId == "hall" then { u = point.x / 100, v = point.z / 100 } else nil
				end,
			})
			expect(waypoint.get()):toBeNil()
			expect(waypoint.arrived("hall", { x = 0, z = 0 })):toBe(false)
			expect(waypoint.clear()):toBe(false)
			expect({ waypoint.set("", { x = 1, z = 1 }) }):toEqual({ false, "zone_invalid" })
			expect({ waypoint.set("hall", { x = math.nan, z = 1 }) }):toEqual({ false, "position_invalid" })
			local target = { x = 30, z = 40 }
			expect(waypoint.set("hall", target)):toBe(true)
			target.x = 0
			expect(waypoint.get()):toEqual({ zoneId = "hall", position = { x = 30, z = 40 } })
			expect(waypoint.tracked("hall")):toEqual({ zoneId = "hall", position = { u = 0.3, v = 0.4 } })
			expect(waypoint.tracked("yard")):toBeNil()
			expect(waypoint.arrived("hall", { x = 27, z = 36 })):toBe(true)
			expect(waypoint.arrived("hall", { x = 26.9, z = 36 })):toBe(false)
			expect(waypoint.arrived("yard", { x = 30, z = 40 })):toBe(false)
			expect(waypoint.clear()):toBe(true)
			expect(waypoint.arrived("hall", { x = 30, z = 40 })):toBe(false)
			expect(function()
				Map.waypoint({
					radius = -1,
					normalize = function()
						return nil
					end,
				})
			end):toThrow("waypoint_radius_invalid")
		end)
	end)
end
