--!strict

local Quest = require("@play/src/core/quest")
local lockout = Quest.lockout.rules({
	activities = { hall = { schedule = { length = 86400, offset = 3600 }, limit = 1 } },
	maxEntries = 8,
	maxRuns = 4,
})
local roster = { "actor-a" }
local saved = { ["actor-a"] = lockout.empty() }
local first = lockout.admit({ activityId = "hall", runId = "run-1", now = 90000, roster = roster, members = saved })
assert(first.ok and first.spends[1] == "actor-a")
saved["actor-a"] = assert(lockout.commit(saved["actor-a"], "hall", "run-1", 90000))
local second = lockout.admit({ activityId = "hall", runId = "run-2", now = 90001, roster = roster, members = saved })
assert(not second.ok and second.reason == "locked" and second.subjectId == "actor-a")
assert(second.resetsAt == 176400)

local again = lockout.admit({ activityId = "hall", runId = "run-1", now = 90001, roster = roster, members = saved })
assert(again.ok and #again.spends == 0)
local status = assert(lockout.status(saved["actor-a"], "hall", "run-1", 176400))
assert(status.used == 0 and status.remaining == 1 and status.resetsAt == 262800 and status.saved)
local rejoin = lockout.admit({ activityId = "hall", runId = "run-1", now = 176400, roster = roster, members = saved })
assert(rejoin.ok and #rejoin.spends == 0)
local _, behind = lockout.commit(saved["actor-a"], "hall", "run-2", 3600)
assert(behind == "period_ahead")
