--!strict

local Quest = require("@play/src/core/quest")

local quests: { Quest.ObjectivesQuest } = {
	{
		id = "quest-a",
		objectives = {
			{ id = "slay", kind = "kill", targets = { mobId = "mob-a" } },
			{ id = "gather", kind = "collect", targetId = "copper_ore", targets = {} },
		},
	},
}

local catalog = Quest.objectives.catalog({
	order = { "kill", "collect" },
	kinds = {
		kill = { event = "mob_killed", required = { "mobId" } },
		collect = { event = "item_collected", required = { "itemId" }, targetIdField = "itemId" },
	},
})
local index = Quest.index.index({ catalog = catalog, quests = quests })
local credited = index.bindingsForEvent({ kind = "mob_killed", targets = { mobId = "mob-a" } })
assert(#credited == 1 and credited[1].questId == "quest-a" and credited[1].objectiveId == "slay")
assert(#index.bindingsForEvent({ kind = "mob_killed", targets = { mobId = "mob-b" } }) == 0)
local sources = index.byTarget("item_collected", "itemId")
assert(sources.copper_ore[1].objectiveId == "gather")

assert(#index.objectiveBindings() == 2 and #catalog.validate(quests[1].objectives[1]) == 0)
assert(#catalog.validate({ id = "bad", kind = "kill", targets = {} }) > 0)
assert(catalog.known("kill") and not catalog.known("escort"))
assert(catalog.eventOf(quests[1].objectives[2]) == "item_collected")

local counter = Quest.counter.counter({ markerPrefix = "quest:", completedStatus = "done", labelFormat = "%d/%d" })
local bands = { { questId = "quest-a", minLevel = 1 }, { questId = "quest-b", minLevel = 5 } }
local counts = counter.count(bands, { ["quest-a"] = "done" }, 3)
assert(counts ~= nil and counts.eligible == 1 and counts.completed == 1 and counter.label(counts) == "1/1")
assert(counter.questIdFromMarkerName("quest:quest-a") == "quest-a")
