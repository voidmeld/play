--!strict

local Bdd = require("@verify/src/bdd")
local Lockout = require("./lockout")
local Verify = require("@verify/src/core")

local DAY = 86400
local WEEK = 604800
local BOUNDARIES = { 0, 100000, 250000, 1000000 }

local function seasons(now: number): (number, number)
	for index = 1, #BOUNDARIES - 1 do
		if now >= BOUNDARIES[index] and now < BOUNDARIES[index + 1] then
			return BOUNDARIES[index], BOUNDARIES[index + 1]
		end
	end
	return now + 1, now + 2
end

local function config(): Lockout.Config
	return {
		schedules = { weekly = { length = WEEK, offset = 0 } },
		activities = {
			hall = { schedule = { length = DAY, offset = 3600 }, limit = 2, partyLimit = 1 },
			vault = { scheduleId = "weekly", limit = 1 },
			season = { schedule = { calendar = seasons }, limit = 1 },
		},
		maxEntries = 2,
		maxRuns = 4,
	}
end

local function must(record: Lockout.Record?): Lockout.Record
	assert(record ~= nil, "expected a record")
	return record
end

local function stored(activityId: string, periodStart: number, runIds: { string }): Lockout.Record
	return { entries = { [activityId] = { periodStart = periodStart, runIds = runIds } } }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("quest lockout", function()
		it("places a fixed period by its offset, opening exactly at the reset instant", function()
			local daily: Lockout.Schedule = { length = DAY, offset = 3600 }
			expect(Lockout.window(daily, 90000)):toEqual({ periodStart = 90000, resetsAt = 176400 })
			expect(Lockout.window(daily, 89999)):toEqual({ periodStart = 3600, resetsAt = 90000 })
			expect(Lockout.window(daily, 0)):toEqual({ periodStart = -82800, resetsAt = 3600 })
			expect(Lockout.window({ length = WEEK, offset = 0 }, WEEK - 1)):toEqual({
				periodStart = 0,
				resetsAt = WEEK,
			})
			local window, reason = Lockout.window(daily, math.nan)
			expect(window):toBeNil()
			expect(reason):toBe("clock_invalid")
		end)

		it("asks the calendar for irregular periods and refuses an answer that excludes now", function()
			local law = Lockout.rules(config())
			expect(law.window("season", 99999)):toEqual({ periodStart = 0, resetsAt = 100000 })
			expect(law.window("season", 100000)):toEqual({ periodStart = 100000, resetsAt = 250000 })
			local window, reason = law.window("season", 2000000)
			expect(window):toBeNil()
			expect(reason):toBe("calendar_invalid")
			local unknown, unknownReason = law.window("absent", 0)
			expect(unknown):toBeNil()
			expect(unknownReason):toBe("activity_unknown")
			local function broken(_now: number): (number, number)
				return math.nan, math.huge
			end
			local _, brokenReason = Lockout.window({ calendar = broken }, 10)
			expect(brokenReason):toBe("calendar_invalid")
			local function ended(now: number): (number, number)
				return now - 10, now
			end
			local _, endedReason = Lockout.window({ calendar = ended }, 10)
			expect(endedReason):toBe("calendar_invalid")
		end)

		it("reports use, the limit, what remains, the reset and a saved run", function()
			local law = Lockout.rules(config())
			local record = must(law.commit(law.empty(), "hall", "run-1", 90000))
			expect(law.status(record, "hall", 90500, "run-1")):toEqual({
				used = 1,
				limit = 2,
				remaining = 1,
				periodStart = 90000,
				resetsAt = 176400,
				saved = true,
			})
			local other = law.status(record, "hall", 90500, "run-2")
			expect(other ~= nil and other.saved):toBe(false)
			local party = law.status(record, "hall", 90500, nil, "party")
			expect(party ~= nil and party.limit):toBe(1)
			local absent, reason = law.status(record, "absent", 90500)
			expect(absent):toBeNil()
			expect(reason):toBe("activity_unknown")
			local unlimited, unlimitedReason = law.status(record, "vault", 90500, nil, "party")
			expect(unlimited):toBeNil()
			expect(unlimitedReason):toBe("party_unlimited")
		end)

		it("spends the limit once per distinct run and then refuses as locked", function()
			local law = Lockout.rules(config())
			local record = must(law.commit(law.empty(), "hall", "run-1", 90000))
			record = must(law.commit(record, "hall", "run-2", 90001))
			expect(record.entries.hall.runIds):toEqual({ "run-1", "run-2" })
			local refused, reason = law.commit(record, "hall", "run-3", 90002)
			expect(refused):toBeNil()
			expect(reason):toBe("locked")
			local full = law.status(record, "hall", 90002)
			expect(full ~= nil and full.remaining):toBe(0)
		end)

		it("replays a commit of the same run in the same period without spending again", function()
			local law = Lockout.rules(config())
			local once = must(law.commit(law.empty(), "hall", "run-1", 90000))
			local twice = must(law.commit(once, "hall", "run-1", 100000))
			expect(twice):toEqual(once)
			local spent = must(law.commit(twice, "hall", "run-2", 100000))
			expect(must(law.commit(spent, "hall", "run-1", 100001))):toEqual(spent)
		end)

		it("starts a fresh count when the period rolls over", function()
			local law = Lockout.rules(config())
			local record = must(law.commit(law.empty(), "hall", "run-1", 90000))
			record = must(law.commit(record, "hall", "run-2", 90000))
			local before = law.status(record, "hall", 176399, "run-1")
			expect(before ~= nil and before.used):toBe(2)
			local after = law.status(record, "hall", 176400, "run-1")
			expect(after):toEqual({
				used = 0,
				limit = 2,
				remaining = 2,
				periodStart = 176400,
				resetsAt = 262800,
				saved = false,
			})
			local rolled = must(law.commit(record, "hall", "run-3", 176400))
			expect(rolled.entries.hall):toEqual({ periodStart = 176400, runIds = { "run-3" } })
		end)

		it("gives an entry back on release and stays the same when released again", function()
			local law = Lockout.rules(config())
			local record = must(law.commit(law.empty(), "hall", "run-1", 90000))
			record = must(law.commit(record, "hall", "run-2", 90000))
			local released = must(law.release(record, "hall", "run-2", 90010))
			expect(released.entries.hall.runIds):toEqual({ "run-1" })
			expect(must(law.release(released, "hall", "run-2", 90020))):toEqual(released)
			expect(must(law.release(released, "hall", "run-1", 90030))):toEqual(law.empty())
			expect(must(law.release(record, "hall", "run-1", 176400))):toEqual(law.empty())
			local refused, reason = law.release(record, "absent", "run-1", 90000)
			expect(refused):toBeNil()
			expect(reason):toBe("activity_unknown")
		end)

		it("admits a roster, listing who spends, and names the first locked member with the reset", function()
			local law = Lockout.rules(config())
			local spent = must(law.commit(law.empty(), "vault", "run-1", 1000))
			local admitted = law.admit({
				activityId = "vault",
				runId = "run-2",
				now = 2000,
				roster = { "actor-a", "actor-b" },
				members = { ["actor-a"] = law.empty(), ["actor-b"] = law.empty() },
			})
			expect(admitted):toEqual({
				ok = true,
				periodStart = 0,
				resetsAt = WEEK,
				spends = { "actor-a", "actor-b" },
				partySpends = false,
			})
			local members = { ["actor-a"] = law.empty(), ["actor-b"] = spent, ["actor-c"] = spent }
			local refused = law.admit({
				activityId = "vault",
				runId = "run-2",
				now = 2000,
				roster = { "actor-a", "actor-c", "actor-b" },
				members = members,
			})
			expect(refused):toEqual({ ok = false, reason = "locked", subjectId = "actor-c", resetsAt = WEEK })
			local reopened = law.admit({
				activityId = "vault",
				runId = "run-2",
				now = WEEK,
				roster = { "actor-a", "actor-c", "actor-b" },
				members = members,
			})
			expect(reopened.ok):toBe(true)
		end)

		it("admits re-entry to a run a member already holds without spending again", function()
			local law = Lockout.rules(config())
			local spent = must(law.commit(law.empty(), "vault", "run-1", 1000))
			expect(law.admit({
				activityId = "vault",
				runId = "run-1",
				now = 2000,
				roster = { "actor-a", "actor-b" },
				members = { ["actor-a"] = spent, ["actor-b"] = law.empty() },
			})):toEqual({
				ok = true,
				periodStart = 0,
				resetsAt = WEEK,
				spends = { "actor-b" },
				partySpends = false,
			})
		end)

		it("refuses a locked party record after its members pass", function()
			local law = Lockout.rules(config())
			local party = must(law.commit(law.empty(), "hall", "run-1", 90000, "party"))
			local members = { ["actor-a"] = law.empty() }
			expect(law.admit({
				activityId = "hall",
				runId = "run-2",
				now = 90010,
				roster = { "actor-a" },
				members = members,
				party = { id = "party-1", record = party },
			})):toEqual({ ok = false, reason = "party_locked", subjectId = "party-1", resetsAt = 176400 })
			local again = law.admit({
				activityId = "hall",
				runId = "run-1",
				now = 90010,
				roster = { "actor-a" },
				members = members,
				party = { id = "party-1", record = party },
			})
			expect(again.ok and not again.partySpends):toBe(true)
			local fresh = law.admit({
				activityId = "hall",
				runId = "run-2",
				now = 90010,
				roster = { "actor-a" },
				members = members,
				party = { id = "party-1", record = law.empty() },
			})
			expect(fresh.ok and fresh.partySpends):toBe(true)
			local unlimited = law.admit({
				activityId = "vault",
				runId = "run-2",
				now = 90010,
				roster = { "actor-a" },
				members = members,
				party = { id = "party-1", record = party },
			})
			expect(unlimited.ok and not unlimited.partySpends):toBe(true)
			local refused, reason = law.commit(party, "vault", "run-2", 90010, "party")
			expect(refused):toBeNil()
			expect(reason):toBe("party_unlimited")
		end)

		it("refuses admission for an unknown activity, a bad run, a bad roster and a bad calendar", function()
			local law = Lockout.rules(config())
			local members = { ["actor-a"] = law.empty() }
			local function ask(activityId: string, runId: string, now: number, roster: { string }): Lockout.Admission
				return law.admit({
					activityId = activityId,
					runId = runId,
					now = now,
					roster = roster,
					members = members,
				})
			end
			expect(ask("absent", "run-1", 10, { "actor-a" })):toEqual({ ok = false, reason = "activity_unknown" })
			expect(ask("hall", "", 10, { "actor-a" })):toEqual({ ok = false, reason = "run_invalid" })
			expect(ask("season", "run-1", 2000000, { "actor-a" })):toEqual({
				ok = false,
				reason = "calendar_invalid",
			})
			expect(ask("hall", "run-1", math.huge, { "actor-a" })):toEqual({ ok = false, reason = "clock_invalid" })
			expect(ask("hall", "run-1", 90000, {})):toEqual({
				ok = false,
				reason = "roster_invalid",
				resetsAt = 176400,
			})
			expect(ask("hall", "run-1", 90000, { "actor-a", "actor-a" }).ok):toBe(false)
			expect(ask("hall", "run-1", 90000, { "actor-a", "actor-b" })):toEqual({
				ok = false,
				reason = "member_missing",
				subjectId = "actor-b",
				resetsAt = 176400,
			})
			local refused, reason = law.commit(law.empty(), "hall", string.rep("r", 129), 90000)
			expect(refused):toBeNil()
			expect(reason):toBe("run_invalid")
		end)

		it("drops entries from elapsed periods, emptied entries and removed activities on prune", function()
			local law = Lockout.rules(config())
			local record: Lockout.Record = {
				entries = {
					hall = { periodStart = 90000, runIds = { "run-1" } },
					vault = { periodStart = 0, runIds = { "run-2" } },
					season = { periodStart = 100000, runIds = {} },
					retired = { periodStart = 0, runIds = { "run-3" } },
				},
			}
			expect(law.prune(record, 100000)):toEqual({
				entries = {
					hall = { periodStart = 90000, runIds = { "run-1" } },
					vault = { periodStart = 0, runIds = { "run-2" } },
				},
			})
			expect(law.prune(record, 176400)):toEqual(stored("vault", 0, { "run-2" }))
			expect(law.prune(record, WEEK)):toEqual(law.empty())
			local kept = law.prune(stored("season", 100000, { "run-1" }), 2000000)
			expect(kept):toEqual(stored("season", 100000, { "run-1" }))
		end)

		it("bounds stored entries, reclaiming elapsed ones before it refuses", function()
			local law = Lockout.rules(config())
			local record = must(law.commit(law.empty(), "hall", "run-1", 90000))
			record = must(law.commit(record, "vault", "run-2", 90000))
			local refused, reason = law.commit(record, "season", "run-3", 90000)
			expect(refused):toBeNil()
			expect(reason):toBe("entries_full")
			expect(law.admit({
				activityId = "season",
				runId = "run-3",
				now = 90000,
				roster = { "actor-a" },
				members = { ["actor-a"] = record },
			})):toEqual({ ok = false, reason = "entries_full", subjectId = "actor-a", resetsAt = 100000 })
			local reclaimed = must(law.commit(record, "season", "run-3", 180000))
			expect(reclaimed):toEqual({
				entries = {
					vault = { periodStart = 0, runIds = { "run-2" } },
					season = { periodStart = 100000, runIds = { "run-3" } },
				},
			})
		end)

		it("copies well-formed stored data into a separate record", function()
			local law = Lockout.rules(config())
			local raw = { entries = { hall = { periodStart = 90000, runIds = { "run-1", "run-2" } } } }
			local record, reason = law.copy(raw)
			expect(reason):toBeNil()
			expect(record):toEqual(raw)
			expect(must(record).entries.hall.runIds == raw.entries.hall.runIds):toBe(false)
			expect(law.copy({ entries = {} })):toEqual(law.empty())
			local locked, lockedReason = law.commit(must(record), "hall", "run-3", 90000)
			expect(locked):toBeNil()
			expect(lockedReason):toBe("locked")
		end)

		it("refuses malformed stored data", function()
			local law = Lockout.rules(config())
			local function reasonOf(raw: unknown): string?
				local record, reason = law.copy(raw)
				expect(record):toBeNil()
				return reason
			end
			local function entry(periodStart: unknown, runIds: unknown): unknown
				return { entries = { hall = { periodStart = periodStart, runIds = runIds } } }
			end
			expect(reasonOf(nil)):toBe("record_invalid")
			expect(reasonOf("text")):toBe("record_invalid")
			expect(reasonOf({})):toBe("record_invalid")
			expect(reasonOf({ entries = 3 })):toBe("record_invalid")
			expect(reasonOf({ entries = {}, extra = true })):toBe("record_invalid")
			expect(reasonOf(setmetatable({ entries = {} }, {}))):toBe("record_invalid")
			expect(reasonOf({ entries = setmetatable({}, {}) })):toBe("record_invalid")
			expect(reasonOf({ entries = { [1] = { periodStart = 0, runIds = {} } } })):toBe("entry_invalid")
			expect(reasonOf({ entries = { ["bad id"] = { periodStart = 0, runIds = {} } } })):toBe("entry_invalid")
			expect(reasonOf({ entries = { hall = "text" } })):toBe("entry_invalid")
			expect(reasonOf({ entries = { hall = { periodStart = 0 } } })):toBe("entry_invalid")
			expect(reasonOf(entry("0", {}))):toBe("entry_invalid")
			expect(reasonOf(entry(math.nan, {}))):toBe("entry_invalid")
			expect(reasonOf(entry(0, { "run-1", "run-1" }))):toBe("entry_invalid")
			expect(reasonOf(entry(0, { "run-1", 2 }))):toBe("entry_invalid")
			expect(reasonOf(entry(0, { "" }))):toBe("entry_invalid")
			expect(reasonOf(entry(0, { [2] = "run-1" }))):toBe("entry_invalid")
			expect(reasonOf(entry(0, { "a", "b", "c", "d", "e" }))):toBe("entry_invalid")
			expect(reasonOf({
				entries = {
					hall = { periodStart = 0, runIds = {} },
					vault = { periodStart = 0, runIds = {} },
					season = { periodStart = 0, runIds = {} },
				},
			})):toBe("entries_full")
		end)

		it("returns new frozen records and leaves borrowed records untouched", function()
			local law = Lockout.rules(config())
			local record = stored("hall", 90000, { "run-1" })
			local committed = must(law.commit(record, "hall", "run-2", 90000))
			local released = must(law.release(record, "hall", "run-1", 90000))
			local pruned = law.prune(record, 176400)
			local admitted = law.admit({
				activityId = "hall",
				runId = "run-2",
				now = 90000,
				roster = { "actor-a" },
				members = { ["actor-a"] = record },
				party = { id = "party-1", record = stored("hall", 90000, { "run-2" }) },
			})
			expect(admitted.ok):toBe(true)
			expect(record):toEqual(stored("hall", 90000, { "run-1" }))
			expect(table.isfrozen(record)):toBe(false)
			expect(committed == record or released == record or pruned == record):toBe(false)
			expect(table.isfrozen(committed) and table.isfrozen(committed.entries.hall.runIds)):toBe(true)
			expect(table.isfrozen(released) and table.isfrozen(pruned)):toBe(true)
			expect(must(law.commit(committed, "hall", "run-2", 90000)) == committed):toBe(false)
		end)

		it("asserts on invalid trusted configuration", function()
			local function with(change: (Lockout.Config) -> ()): () -> ()
				return function()
					local changed = config()
					change(changed)
					Lockout.rules(changed)
				end
			end
			expect(with(function(_changed) end)).never:toThrow()
			expect(with(function(changed)
				changed.maxEntries = 0
			end)):toThrow()
			expect(with(function(changed)
				changed.maxRuns = 1.5
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.hall.limit = 0
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.hall.limit = 5
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.hall.partyLimit = 0.5
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.hall.schedule = { length = 0, offset = 0 }
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.hall.schedule = { length = DAY }
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.hall.schedule = { length = DAY, offset = 0, calendar = seasons }
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.hall.schedule = nil
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.hall.scheduleId = "weekly"
			end)):toThrow()
			expect(with(function(changed)
				changed.activities.vault.scheduleId = "absent"
			end)):toThrow()
			expect(with(function(changed)
				changed.activities["bad id"] = { scheduleId = "weekly", limit = 1 }
			end)):toThrow()
			expect(function()
				Lockout.window({ length = -1, offset = 0 }, 0)
			end):toThrow()
		end)
	end)
end
