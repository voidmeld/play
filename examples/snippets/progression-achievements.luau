--!strict

local Progression = require("@play/src/core/progression")
local achievements = Progression.achievements.rules({
	catalog = {
		miner = { criteria = { { key = "copper_ore", threshold = 3 } }, points = 5 },
		veteran = { criteria = { { key = "copper_ore", threshold = 5 } }, points = 10, requires = { "miner" } },
	},
	maxAchievements = 16,
	maxCounter = 1000000,
	maxReceipts = 32,
})
local first = assert(achievements.record(achievements.empty(), "copper_ore", 3, "event-1"))
local replay = assert(achievements.record(first.record, "copper_ore", 3, "event-1"))
local second = assert(achievements.record(replay.record, "copper_ore", 2, "event-2"))
local view = achievements.project(second.record)

assert(first.unlocked[1] == "miner" and first.record.unlocked.miner == "event-1")
assert(replay.replayed and replay.record.counters.copper_ore == 3 and #replay.unlocked == 0)
assert(second.unlocked[1] == "veteran" and achievements.points(second.record) == 15)
assert(view.points == 15 and view.unlocked == 2 and view.rows[1].id == "miner")
assert(view.rows[2].criteria[1].value == 5 and view.rows[2].criteria[1].met)

local older = Progression.achievements.rules({
	catalog = { miner = { criteria = { { key = "copper_ore", threshold = 3 } }, points = 5 } },
	maxAchievements = 16,
	maxCounter = 1000000,
	maxReceipts = 32,
})
local loaded = assert(older.copy(second.record))
local saved = assert(older.record(loaded, "copper_ore", 1, "event-3")).record
local returned = assert(achievements.copy(saved))

assert(loaded.unlocked.veteran == "event-2" and older.points(loaded) == 5 and #older.project(loaded).rows == 1)
assert(returned.unlocked.veteran == "event-2" and achievements.points(returned) == 15)
assert(older.prune(loaded).unlocked.veteran == nil and older.prune(loaded).unlocked.miner == "event-1")
