--!strict
local Bdd = require("@verify/src/bdd")
local Exploration = require("./exploration")
local Renderer = require("./renderer")
local Updates = require("./updates")
local Verify = require("@verify/src/core")
local Viewport = require("./viewport")

type Fields = { [string]: unknown }
type Kind = "a" | "b"

local function records(): { Exploration.Record<Kind> }
	return {
		{ zoneId = "hall", poiId = "gate", displayName = "Gate", kind = "a", position = { u = 0.5, v = 0.5 } },
		{ zoneId = "hall", poiId = "well", displayName = "Well", kind = "b", position = { u = 0.625, v = 0.5 } },
		{ zoneId = "yard", poiId = "gate", displayName = "Gate", kind = "a", position = { u = 0.5, v = 0.5 } },
	}
end

local function surface(enabled: boolean): Renderer.Surface
	return { preferredInput = "touch", enabled = enabled, diameterPx = 120, northLocked = true, rotates = false }
end

local function input(): Fields
	return {
		preferredInput = "touch",
		explicitEnabled = true,
		previousUpdateState = {},
		sample = { atSeconds = 1, player = { u = 0.5, v = 0.5 }, markerRevision = 0 },
		zoneId = "hall",
		markerRows = records(),
		exploredMap = { hall = { gate = true, well = true } },
		imageScale = 2,
	}
end

local function with(key: string, value: unknown): Fields
	local fields = input()
	fields[key] = value
	return fields
end

type Probe = {
	normalized: number,
	resolved: { { preferred: unknown, explicit: unknown } },
	updated: { { previous: unknown, sample: unknown } },
}

local function harness(options: {
	surface: Renderer.Surface?,
	update: Updates.Result?,
	catalog: boolean,
})
	local probe: Probe = { normalized = 0, resolved = {}, updated = {} }
	local core = Renderer.new({
		normalize = function(_value: unknown): Exploration.CatalogValue<Kind>?
			probe.normalized += 1
			if not options.catalog then
				return nil
			end
			return { records = records(), byZone = {} }
		end,
		resolve = function(preferred: unknown, explicit: unknown): Renderer.Surface?
			table.insert(probe.resolved, { preferred = preferred, explicit = explicit })
			return options.surface
		end,
		update = function(previous: unknown, sample: unknown): Updates.Result?
			table.insert(probe.updated, { previous = previous, sample = sample })
			return options.update
		end,
	})
	return core, probe
end

local function due(): Updates.Result
	return {
		state = { lastSampleAtSeconds = 1, lastPanAtSeconds = 1, markerRevision = 0 },
		output = {
			pan = { atSeconds = 1, player = { u = 0.5, v = 0.5 } },
			markers = { atSeconds = 1, player = { u = 0.5, v = 0.5 }, revision = 0 },
		},
	}
end

local function quiet(): Updates.Result
	return { state = { lastSampleAtSeconds = 1, lastPanAtSeconds = 0.9, markerRevision = 0 }, output = {} }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("map renderer", function()
		it("composes the surface, the advanced update state and the viewport when an update is due", function()
			local core, probe = harness({ surface = surface(true), update = due(), catalog = true })
			local result = assert(core.compose(input()))
			expect(result.surface):toEqual(surface(true))
			expect(result.updateState):toEqual({ lastSampleAtSeconds = 1, lastPanAtSeconds = 1, markerRevision = 0 })
			expect(result.viewportUpdate):toEqual(Viewport.build({
				zoneId = "hall",
				exploredMap = { hall = { gate = true, well = true } },
				markerRows = {
					{ zoneId = "hall", poiId = "gate", position = { u = 0.5, v = 0.5 } },
					{ zoneId = "hall", poiId = "well", position = { u = 0.625, v = 0.5 } },
					{ zoneId = "yard", poiId = "gate", position = { u = 0.5, v = 0.5 } },
				},
				player = { u = 0.5, v = 0.5 },
				imageScale = 2,
			}))
			expect(#assert(result.viewportUpdate).poiMarkers):toBe(2)
			expect(probe.normalized):toBe(1)
			expect(table.isfrozen(core)):toBe(true)
		end)

		it("hands the caller policies exactly the supplied preference, state and sample", function()
			local core, probe = harness({ surface = surface(true), update = due(), catalog = true })
			local source = input()
			assert(core.compose(source))
			expect(#probe.resolved):toBe(1)
			expect(probe.resolved[1].preferred):toBe("touch")
			expect(probe.resolved[1].explicit):toBe(true)
			expect(#probe.updated):toBe(1)
			expect(probe.updated[1].previous == source.previousUpdateState):toBe(true)
			expect(probe.updated[1].sample == source.sample):toBe(true)
		end)

		it("passes a tracked waypoint through to the viewport", function()
			local core = harness({ surface = surface(true), update = due(), catalog = true })
			local tracked = with("trackedWaypoint", { zoneId = "hall", position = { u = 1, v = 0.5 } })
			local result = assert(core.compose(tracked))
			expect(assert(assert(result.viewportUpdate).trackedWaypoint)):toEqual({
				x = 1,
				y = 0.5,
				withinWindow = false,
				edgeClamped = true,
			})
		end)

		it("skips the catalog and the viewport when neither a pan nor markers are due", function()
			local core, probe = harness({ surface = surface(true), update = quiet(), catalog = false })
			local result = assert(core.compose(input()))
			expect(result.viewportUpdate):toBeNil()
			expect(result.updateState):toEqual({ lastSampleAtSeconds = 1, lastPanAtSeconds = 0.9, markerRevision = 0 })
			expect(probe.normalized):toBe(0)
		end)

		it("builds the viewport when only the pan or only the markers are due", function()
			local panOnly = due()
			panOnly.output.markers = nil
			local markersOnly = due()
			markersOnly.output.pan = nil
			local first = harness({ surface = surface(true), update = panOnly, catalog = true })
			local second = harness({ surface = surface(true), update = markersOnly, catalog = true })
			expect(assert(first.compose(input())).viewportUpdate ~= nil):toBe(true)
			expect(assert(second.compose(input())).viewportUpdate ~= nil):toBe(true)
		end)

		it("returns a copy of the prior update state and no viewport while the surface is disabled", function()
			local core, probe = harness({ surface = surface(false), update = due(), catalog = true })
			local prior = { lastSampleAtSeconds = 0.5, lastPanAtSeconds = 0.5, markerRevision = 7 }
			local result = assert(core.compose(with("previousUpdateState", prior)))
			expect(result.surface.enabled):toBe(false)
			expect(result.viewportUpdate):toBeNil()
			expect(result.updateState):toEqual(prior)
			expect(result.updateState == prior):toBe(false)
			expect(probe.normalized):toBe(0)
			expect(#probe.updated):toBe(0)
		end)

		it("refuses a disabled surface whose prior state cannot be copied", function()
			local core = harness({ surface = surface(false), update = due(), catalog = true })
			expect(core.compose(with("previousUpdateState", "state"))):toBeNil()
			expect(core.compose(with("previousUpdateState", { lastSampleAtSeconds = "1" }))):toBeNil()
			expect(core.compose(with("previousUpdateState", { lastPanAtSeconds = true }))):toBeNil()
			expect(core.compose(with("previousUpdateState", { markerRevision = {} }))):toBeNil()
		end)

		it("refuses input that is not a table or carries an unknown or non-string key", function()
			local core, probe = harness({ surface = surface(true), update = due(), catalog = true })
			expect(core.compose(nil)):toBeNil()
			expect(core.compose("input")):toBeNil()
			expect(core.compose(with("extra", true))):toBeNil()
			expect(core.compose({ input() })):toBeNil()
			expect(#probe.resolved):toBe(0)
		end)

		it("refuses when the surface policy declines before consulting the update policy", function()
			local core, probe = harness({ surface = nil, update = due(), catalog = true })
			expect(core.compose(input())):toBeNil()
			expect(#probe.resolved):toBe(1)
			expect(#probe.updated):toBe(0)
		end)

		it("refuses when the update policy declines for an enabled surface", function()
			local enabled, probe = harness({ surface = surface(true), update = nil, catalog = true })
			expect(enabled.compose(input())):toBeNil()
			expect(#probe.updated):toBe(1)
			expect(probe.normalized):toBe(0)
		end)

		it("never asks a disabled surface for a valid sample, catalog or zone", function()
			local disabled, probe = harness({ surface = surface(false), update = nil, catalog = false })
			local prior = { lastSampleAtSeconds = 4, lastPanAtSeconds = 3, markerRevision = 2 }
			local absent = input()
			absent.sample = nil
			local unused: { Fields } = {
				input(),
				absent,
				with("sample", 1),
				with("sample", { atSeconds = math.nan }),
				with("markerRows", "rows"),
				with("zoneId", 7),
				with("imageScale", "wide"),
			}
			for _, fields in unused do
				fields.previousUpdateState = prior
				local result = assert(disabled.compose(fields))
				expect(result.surface):toEqual(surface(false))
				expect(result.updateState):toEqual(prior)
				expect(result.viewportUpdate):toBeNil()
			end
			expect(#probe.updated):toBe(0)
			expect(probe.normalized):toBe(0)
			expect(#probe.resolved):toBe(#unused)
		end)

		it("holds the update state still while disabled, so the first enabled sample is due again", function()
			local enabled = true
			local update = Updates.new(4)
			local core = Renderer.new({
				normalize = function(_value: unknown): Exploration.CatalogValue<Kind>?
					return { records = records(), byZone = {} }
				end,
				resolve = function(_preferred: unknown, _explicit: unknown): Renderer.Surface?
					return surface(enabled)
				end,
				update = update.transition,
			})
			local shown = assert(core.compose(input()))
			expect(shown.updateState):toEqual({ lastSampleAtSeconds = 1, lastPanAtSeconds = 1, markerRevision = 0 })
			enabled = false
			local hidden = with("previousUpdateState", shown.updateState)
			hidden.sample = { atSeconds = 0.5, player = { u = 0.5, v = 0.5 }, markerRevision = 0 }
			local held = assert(core.compose(hidden))
			expect(held.viewportUpdate):toBeNil()
			expect(held.updateState):toEqual(shown.updateState)
			expect(held.updateState == shown.updateState):toBe(false)
			hidden.sample = { atSeconds = 9, player = { u = 0.5, v = 0.5 }, markerRevision = 5 }
			expect(assert(core.compose(hidden)).updateState):toEqual(shown.updateState)
			enabled = true
			hidden.sample = { atSeconds = 0.5, player = { u = 0.5, v = 0.5 }, markerRevision = 0 }
			expect(core.compose(hidden)):toBeNil()
			hidden.sample = { atSeconds = 9, player = { u = 0.5, v = 0.5 }, markerRevision = 5 }
			local back = assert(core.compose(hidden))
			expect(back.viewportUpdate ~= nil):toBe(true)
			expect(back.updateState):toEqual({ lastSampleAtSeconds = 9, lastPanAtSeconds = 9, markerRevision = 5 })
		end)

		it("refuses when the catalog, the sample or the viewport cannot be produced", function()
			local uncatalogued = harness({ surface = surface(true), update = due(), catalog = false })
			expect(uncatalogued.compose(input())):toBeNil()
			local core = harness({ surface = surface(true), update = due(), catalog = true })
			expect(core.compose(with("sample", 1))):toBeNil()
			expect(core.compose(with("sample", { player = { u = 2, v = 0.5 } }))):toBeNil()
			expect(core.compose(with("zoneId", "cellar"))):toBeNil()
			expect(core.compose(with("imageScale", 1))):toBeNil()
			expect(core.compose(with("exploredMap", { hall = { cellar = true } }))):toBeNil()
			expect(core.compose(with("trackedWaypoint", { zoneId = "yard", position = { u = 0.5, v = 0.5 } }))):toBeNil()
		end)

		it("leaves its input unchanged and repeats the same result for the same input", function()
			local core = harness({ surface = surface(true), update = due(), catalog = true })
			local source = input()
			local first = assert(core.compose(source))
			local second = assert(core.compose(source))
			expect(source):toEqual(input())
			expect(first):toEqual(second)
			expect(first.viewportUpdate == second.viewportUpdate):toBe(false)
		end)

		it("composes with the real update and catalog policies across consecutive samples", function()
			local system: Exploration.System<Kind> = Exploration.new({
				readKind = function(value: unknown): Kind?
					return if value == "a" or value == "b" then value else nil
				end,
				revealRadius = 5,
			})
			local update = Updates.new(4)
			local core = Renderer.new({
				normalize = system.catalog.normalize,
				resolve = function(_preferred: unknown, _explicit: unknown): Renderer.Surface?
					return surface(true)
				end,
				update = update.transition,
			})
			local first = assert(core.compose(input()))
			expect(#assert(first.viewportUpdate).poiMarkers):toBe(2)
			local source = with("previousUpdateState", first.updateState)
			source.sample = { atSeconds = 1.1, player = { u = 0.5, v = 0.5 }, markerRevision = 0 }
			local held = assert(core.compose(source))
			expect(held.viewportUpdate):toBeNil()
			expect(held.updateState):toEqual({ lastSampleAtSeconds = 1.1, lastPanAtSeconds = 1, markerRevision = 0 })
			source.sample = { atSeconds = 0.5, player = { u = 0.5, v = 0.5 }, markerRevision = 0 }
			source.previousUpdateState = held.updateState
			expect(core.compose(source)):toBeNil()
		end)
	end)
end
