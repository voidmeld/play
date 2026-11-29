--!strict

local Bdd = require("@verify/src/bdd")
local Labels = require("./screen-labels")
local Nameplates = require("./nameplates")
local Verify = require("@verify/src/core")

local model = Nameplates.model({
	tones = {
		npc = { widthPx = 160, heightPx = 52, nameTextSizePx = 20, minimumTextHeightPx = 16, maxDistance = 40 },
		hostile = {
			widthPx = 150,
			heightPx = 28,
			nameTextSizePx = 20,
			minimumTextHeightPx = 18,
			maxDistance = 60,
			showsHealth = true,
			unfocusedRange = 56,
			unfocusedFadeStart = 44,
			returningRange = 120,
		},
	},
	healthBar = { heightPx = 14, gapPx = 3, textSizePx = 12, levelWidthPx = 36 },
	decorate = function(meta: Nameplates.Meta): string?
		return if meta.secondaryLine == "Smith" then "* Smith" else meta.secondaryLine
	end,
})

local function sight(blocked: boolean): Nameplates.Sight
	return { occluded = blocked }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("nameplate model", function()
		it("fades a plate near the edge of its tone's range and hides it beyond", function()
			expect(model.viewForDistance("npc", 10)):toEqual({ visible = true, transparency = 0 })
			local edge = model.viewForDistance("npc", 38)
			expect(edge.visible):toBe(true)
			expect(edge.transparency > 0 and edge.transparency <= 0.3):toBe(true)
			expect(model.viewForDistance("npc", 40).visible):toBe(false)
			expect(model.beyondEveryRange(124)):toBe(false)
			expect(model.beyondEveryRange(125)):toBe(true)
		end)

		it("keeps a focused or homeward hostile plate up past the ambient engagement band", function()
			expect(model.viewForDistance("hostile", 50).transparency > 0):toBe(true)
			expect(model.viewForDistance("hostile", 57).visible):toBe(false)
			expect(model.viewForDistance("hostile", 57, true)):toEqual({ visible = true, transparency = 0 })
			expect(model.viewForDistance("hostile", 100, false, true)):toEqual({ visible = true, transparency = 0 })
			expect(model.viewForDistance("hostile", 130, false, true).visible):toBe(false)
		end)

		it("shows health only for tones that carry it once hurt or engaged and sizes the plate for the bar", function()
			expect(model.shouldShowHealth("hostile", 10, 10, false)):toBe(false)
			expect(model.shouldShowHealth("hostile", 9, 10, false)):toBe(true)
			expect(model.shouldShowHealth("hostile", 10, 10, true)):toBe(true)
			expect(model.shouldShowHealth("npc", 1, 10, true)):toBe(false)
			expect(model.nameplateHeightPx("hostile", true)):toBe(45)
			local layout = model.layoutFor({ displayName = "Wolf", tone = "hostile" }, 1280)
			expect(model.screenHeightPx(layout, "hostile")):toBe(layout.heightPx + 17)
			expect(model.screenHeightPx(layout, "npc")):toBe(layout.heightPx)
		end)

		it("widens and wraps a long name within the viewport budget and decorates the role line", function()
			local short = model.layoutFor({ displayName = "Ann", tone = "npc", secondaryLine = "Smith" }, 1280)
			expect(short.widthPx):toBe(160)
			expect(short.secondaryLine):toBe("* Smith")
			local long = model.layoutFor({ displayName = string.rep("W", 40), tone = "npc" }, 1280)
			expect(long.widthPx):toBe(160)
			expect(long.nameLines > 1):toBe(true)
			local narrow = model.layoutFor({ displayName = "Ann", tone = "npc" }, 100)
			expect(narrow.widthPx):toBe(76)
		end)

		it("admits only configured tones and named meta", function()
			expect(model.meta("Ann", "npc", 3.7, "")):toEqual({ displayName = "Ann", tone = "npc", displayLevel = 3 })
			expect(model.meta("", "npc")):toBeNil()
			expect(model.meta("Ann", "pet")):toBeNil()
		end)
	end)

	describe("nameplate screen admission", function()
		it("admits an occluded plate only while focused and never one faded out by distance", function()
			expect(Nameplates.admitsToScreen({ visibleAtDistance = true, occluded = true, focused = false })):toBe(
				false
			)
			expect(Nameplates.admitsToScreen({ visibleAtDistance = true, occluded = true, focused = true })):toBe(true)
			expect(Nameplates.admitsToScreen({ visibleAtDistance = false, occluded = false, focused = true })):toBe(
				false
			)
		end)

		it("places focused plates first so ambient labels yield to them and to HUD reserves", function()
			local screen = Nameplates.screen({
				maximum = 8,
				farDistance = 20,
				farCount = 2,
				focusPriority = 2,
				defaultPriority = 0,
			})
			local placed = screen.placementForScreen({
				{ id = "ambient", distanceStuds = 5, rect = Labels.rect(100, 300, 160, 40) },
				{ id = "target", distanceStuds = 30, rect = Labels.rect(110, 305, 160, 40), priority = 2 },
				{ id = "reserved", distanceStuds = 6, rect = Labels.rect(600, 300, 160, 40) },
			}, { Labels.rect(590, 290, 200, 80) })
			expect(placed.target.collapsed):toBe(false)
			expect(placed.ambient.collapsed):toBe(true)
			expect(placed.reserved.collapsed):toBe(true)
		end)
	end)

	describe("nameplate sight cache", function()
		it("measures each plate a few times per second with staggered first refreshes", function()
			local cache = Nameplates.sightCache()
			local measured = 0
			local ids = { "Wolf", "Crow", "Bear", "Moth", "Hound" }
			for frame = 0, 119 do
				for _, id in ids do
					cache.read(id, true, frame / 60, function()
						measured += 1
						return sight(false)
					end)
				end
			end
			local perIdPerSecond = measured / #ids / 2
			expect(perIdPerSecond <= 4.5 and perIdPerSecond >= 3.5):toBe(true)
		end)

		it("returns the cached sight until it ages out or the probe budget changes and drops unseen plates", function()
			local cache = Nameplates.sightCache(0.25)
			local calls = 0
			local function measure(blocked: boolean): () -> Nameplates.Sight
				return function()
					calls += 1
					return sight(blocked)
				end
			end
			expect(cache.read("id", true, 10, measure(true)).occluded):toBe(true)
			expect(cache.read("id", true, 10.1, measure(false)).occluded):toBe(true)
			expect(cache.read("id", false, 10.1, measure(false)).occluded):toBe(false)
			expect(cache.read("id", false, 10.5, measure(true)).occluded):toBe(true)
			expect(calls):toBe(3)
			cache.read("other", true, 10.5, measure(false))
			cache.prune({ id = true })
			expect(cache.size()):toBe(1)
		end)
	end)

	describe("nameplate pass gate", function()
		local function runs(gate: Nameplates.PassGate, key: (number) -> { number }): number
			local count = 0
			for frame = 0, 119 do
				if gate.due(frame / 60, key(frame), false) then
					count += 1
				end
			end
			return count
		end

		it("recomputes at about ten hertz while still and at most thirty while the view moves", function()
			local still = runs(Nameplates.passGate(), function()
				return { 0, 0, 0, 1 }
			end)
			expect(still >= 17 and still <= 21):toBe(true)
			local moving = runs(Nameplates.passGate(), function(frame: number)
				return { frame * 0.1, 0, 0, 1 }
			end)
			expect(moving >= 38 and moving <= 50):toBe(true)
		end)

		it("runs immediately when forced or first and treats a changed view as moving", function()
			local gate = Nameplates.passGate()
			expect(gate.due(0, { 0 }, false)):toBe(true)
			expect(gate.due(0.01, { 0 }, false)):toBe(false)
			expect(gate.due(0.011, { 0 }, true)):toBe(true)
			expect(gate.due(0.05, { 5 }, false)):toBe(true)
			expect(gate.due(0.06, { 5 }, false)):toBe(false)
			expect(gate.due(0.16, { 5 }, false)):toBe(true)
		end)
	end)
end
