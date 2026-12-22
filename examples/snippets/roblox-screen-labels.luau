--!strict

local Labels = require("@play/src/roblox/screen-labels")

local viewport = Labels.rect(0, 0, 800, 600)
local reserves = { Labels.rect(0, 500, 300, 100) }

local labels = Labels.create({ maximum = 2, farDistance = 40, farCount = 1, focusPriority = 2, defaultPriority = 0 })
local plates: { Labels.ScreenPlate } = {
	{ id = "actor-a", distanceStuds = 10, rect = Labels.rect(100, 100, 120, 30) },
	{ id = "actor-b", distanceStuds = 12, rect = Labels.rect(150, 110, 120, 30) },
	{ id = "actor-c", distanceStuds = 60, rect = Labels.rect(40, 520, 120, 30) },
	{ id = "actor-d", distanceStuds = 90, rect = Labels.rect(500, 200, 120, 30), priority = 2 },
}
local placed = labels.placementForScreen(plates, reserves, 36, viewport)
local shift = Labels.horizontalAvoidance(plates[2].rect, plates[1].rect, 8)

assert(not placed["actor-d"].collapsed and not placed["actor-a"].collapsed)
assert(placed["actor-b"].collapsed and placed["actor-c"].collapsed)
assert(placed["actor-b"].rect == plates[2].rect and #reserves == 1)
assert(shift == 78 and Labels.contains(viewport, plates[4].rect))
