--!strict
local Bdd = require("@verify/src/bdd")
local Exploration = require("./exploration")
local Renderer = require("./renderer")
local Updates = require("./updates")
local Verify = require("@verify/src/core")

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

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("map renderer", function()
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
	end)
end
