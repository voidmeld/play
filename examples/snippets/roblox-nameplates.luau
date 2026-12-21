--!strict

local Nameplates = require("@play/src/roblox/nameplates")

local probes = 0
local function probe(): Nameplates.Sight
	probes += 1
	return { occluded = false }
end

local model = Nameplates.model({
	tones = {
		npc = { widthPx = 160, heightPx = 52, nameTextSizePx = 20, minimumTextHeightPx = 16, maxDistance = 40 },
	},
	healthBar = { heightPx = 14, gapPx = 3, textSizePx = 12, levelWidthPx = 36 },
})
local sights = Nameplates.sightCache(0.25)
local meta = assert(model.meta("Ann", "npc", 3, "Smith"))
local layout = model.layoutFor(meta, 390)
local view = model.viewForDistance(meta.tone, 38)
local sight = sights.read("actor-a", true, 0, probe)
local shown =
	Nameplates.admitsToScreen({ visibleAtDistance = view.visible, occluded = sight.occluded, focused = false })

assert(layout.widthPx == 160 and layout.secondaryLine == "Smith")
assert(view.visible and view.transparency > 0 and view.transparency <= 0.3)
assert(shown)
assert(not model.viewForDistance("npc", 40).visible)
assert(model.meta("Ann", "unknown", 3, nil) == nil)
sights.read("actor-a", true, 0.1, probe)
assert(probes == 1 and sights.size() == 1)
