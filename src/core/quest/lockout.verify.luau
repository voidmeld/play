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

local function moved(schedule: Lockout.Schedule): Lockout.Config
	local changed = config()
	changed.activities.hall.schedule = schedule
	return changed
end

local function must(record: Lockout.Record?): Lockout.Record
	assert(record ~= nil, "expected a record")
	return record
end

local function stored(activityId: string, periodStart: number, resetsAt: number, runIds: { string }): Lockout.Record
	return { entries = { [activityId] = { periodStart = periodStart, resetsAt = resetsAt, runIds = runIds } } }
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

		it("refuses a clock too large to place inside a fixed period", function()
			local daily: Lockout.Schedule = { length = DAY, offset = 3600 }
			for _, now in { 1e300, -1e300 } do
				local window, reason = Lockout.window(daily, now)
				expect(window):toBeNil()
				expect(reason):toBe("clock_invalid")
			end
			local law = Lockout.rules(config())
			local refused, refusedReason = law.commit(law.empty(), "hall", "run-1", 1e300)
			expect(refused):toBeNil()
			expect(refusedReason):toBe("clock_invalid")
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
			expect(law.status(record, "hall", "run-1", 90500)):toEqual({
				used = 1,
				limit = 2,
				remaining = 1,
				periodStart = 90000,
				resetsAt = 176400,
				saved = true,
			})
			local other = law.status(record, "hall", "run-2", 90500)
			expect(other ~= nil and other.saved):toBe(false)
			local unnamed = law.status(record, "hall", nil, 90500)
			expect(unnamed ~= nil and unnamed.used == 1 and not unnamed.saved):toBe(true)
			local party = law.status(record, "hall", nil, 90500, "party")
			expect(party ~= nil and party.limit):toBe(1)
			local absent, reason = law.status(record, "absent", nil, 90500)
			expect(absent):toBeNil()
			expect(reason):toBe("activity_unknown")
			local unlimited, unlimitedReason = law.status(record, "vault", nil, 90500, "party")
			expect(unlimited):toBeNil()
			expect(unlimitedReason):toBe("party_unlimited")
			local late, lateReason = law.status(record, "hall", nil, math.huge)
			expect(late):toBeNil()
			expect(lateReason):toBe("clock_invalid")
		end)

		it("spends the limit once per distinct run and then refuses as locked", function()
			local law = Lockout.rules(config())
			local record = must(law.commit(law.empty(), "hall", "run-1", 90000))
			record = must(law.commit(record, "hall", "run-2", 90001))
			expect(record):toEqual(stored("hall", 90000, 176400, { "run-1", "run-2" }))
			local refused, reason = law.commit(record, "hall", "run-3", 90002)
			expect(refused):toBeNil()
			expect(reason):toBe("locked")
			local full = law.status(record, "hall", nil, 90002)
			expect(full ~= nil and full.remaining):toBe(0)
		end)

		it("never reports less than nothing left when a limit was lowered under stored runs", function()
			local law = Lockout.rules(config())
			local record = stored("hall", 90000, 176400, { "run-1", "run-2", "run-3" })
			local status = law.status(record, "hall", nil, 90500)
			expect(status ~= nil and status.used):toBe(3)
			expect(status ~= nil and status.remaining):toBe(0)
			local refused, reason = law.commit(record, "hall", "run-4", 90500)
			expect(refused):toBeNil()
			expect(reason):toBe("locked")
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
			local before = law.status(record, "hall", "run-9", 176399)
			expect(before ~= nil and before.used):toBe(2)
			expect(law.status(record, "hall", "run-9", 176400)):toEqual({
				used = 0,
				limit = 2,
				remaining = 2,
				periodStart = 176400,
				resetsAt = 262800,
				saved = false,
			})
			local rolled = must(law.commit(record, "hall", "run-3", 176400))
			expect(rolled):toEqual(stored("hall", 176400, 262800, { "run-3" }))
			local again = must(law.commit(rolled, "hall", "run-4", 176401))
			expect(again):toEqual(stored("hall", 176400, 262800, { "run-3", "run-4" }))
		end)

		it("lets a subject back into a run it holds after the reset without a new charge", function()
			local law = Lockout.rules(config())
			local late = WEEK + 5
			local spent = must(law.commit(law.empty(), "vault", "run-1", 1000))
			expect(law.status(spent, "vault", "run-1", late)):toEqual({
				used = 0,
				limit = 1,
				remaining = 1,
				periodStart = WEEK,
				resetsAt = WEEK * 2,
				saved = true,
			})
			expect(law.admit({
				activityId = "vault",
				runId = "run-1",
				now = late,
				roster = { "actor-a", "actor-b" },
				members = { ["actor-a"] = spent, ["actor-b"] = law.empty() },
			})):toEqual({
				ok = true,
				periodStart = WEEK,
				resetsAt = WEEK * 2,
				spends = { "actor-b" },
				partySpends = false,
			})
			expect(must(law.commit(spent, "vault", "run-1", late))):toEqual(stored("vault", 0, WEEK, { "run-1" }))

			local other = law.admit({
				activityId = "vault",
				runId = "run-2",
				now = late,
				roster = { "actor-a" },
				members = { ["actor-a"] = spent },
			})
			expect(other.ok and other.spends):toEqual({ "actor-a" })
			local replaced = must(law.commit(spent, "vault", "run-2", late))
			expect(replaced):toEqual(stored("vault", WEEK, WEEK * 2, { "run-2" }))
			local gone = law.status(replaced, "vault", "run-1", late)
			expect(gone ~= nil and gone.saved):toBe(false)
			expect(law.admit({
				activityId = "vault",
				runId = "run-1",
				now = late,
				roster = { "actor-a" },
				members = { ["actor-a"] = replaced },
			})):toEqual({ ok = false, reason = "locked", subjectId = "actor-a", resetsAt = WEEK * 2 })
		end)

		it("does not count a lapsed entry against other runs or hold a run it gave up", function()
			local law = Lockout.rules(config())
			local lapsed = stored("hall", 90000, 176400, { "run-1", "run-2" })
			local held = must(law.commit(lapsed, "hall", "run-2", 180000))
			expect(held):toEqual(lapsed)
			local fresh = must(law.commit(lapsed, "hall", "run-3", 180000))
			expect(fresh):toEqual(stored("hall", 176400, 262800, { "run-3" }))
			local party = law.admit({
				activityId = "hall",
				runId = "run-2",
				now = 180000,
				roster = { "actor-a" },
				members = { ["actor-a"] = lapsed },
				party = { id = "party-1", record = lapsed },
			})
			expect(party.ok and #party.spends == 0 and not party.partySpends):toBe(true)

			local released = must(law.release(lapsed, "hall", "run-2", 180000))
			expect(released):toEqual(stored("hall", 90000, 176400, { "run-1" }))
			local charged = law.admit({
				activityId = "hall",
				runId = "run-2",
				now = 180000,
				roster = { "actor-a" },
				members = { ["actor-a"] = released },
				party = { id = "party-1", record = law.empty() },
			})
			expect(charged.ok and charged.spends):toEqual({ "actor-a" })
			local pruned = law.prune(lapsed, 180000)
			expect(pruned):toEqual(law.empty())
			local after = law.status(pruned, "hall", "run-2", 180000)
			expect(after ~= nil and after.saved):toBe(false)
		end)

		it("refuses an earlier clock rather than erase or reopen a newer period", function()
			local law = Lockout.rules(config())
			local early = WEEK - 1
			local record = must(law.commit(law.empty(), "vault", "run-1", WEEK + 10))
			expect(record):toEqual(stored("vault", WEEK, WEEK * 2, { "run-1" }))

			local committed, commitReason = law.commit(record, "vault", "run-2", early)
			expect(committed):toBeNil()
			expect(commitReason):toBe("period_ahead")
			local status, statusReason = law.status(record, "vault", "run-1", early)
			expect(status):toBeNil()
			expect(statusReason):toBe("period_ahead")
			local released, releaseReason = law.release(record, "vault", "run-1", early)
			expect(released):toBeNil()
			expect(releaseReason):toBe("period_ahead")
			expect(law.admit({
				activityId = "vault",
				runId = "run-2",
				now = early,
				roster = { "actor-b", "actor-a" },
				members = { ["actor-a"] = record, ["actor-b"] = law.empty() },
			})):toEqual({ ok = false, reason = "period_ahead", subjectId = "actor-a", resetsAt = WEEK * 2 })
			expect(law.prune(record, early)):toEqual(record)
			expect(law.prune(record, WEEK - DAY * 30)):toEqual(record)

			local replay = must(law.commit(record, "vault", "run-1", early))
			expect(replay):toEqual(record)
			local rejoin = law.admit({
				activityId = "vault",
				runId = "run-1",
				now = early,
				roster = { "actor-a" },
				members = { ["actor-a"] = record },
			})
			expect(rejoin.ok and #rejoin.spends == 0):toBe(true)

			local locked, lockedReason = law.commit(record, "vault", "run-2", WEEK + 20)
			expect(locked):toBeNil()
			expect(lockedReason):toBe("locked")
			local exact = law.status(record, "vault", nil, WEEK)
			expect(exact ~= nil and exact.used):toBe(1)
			local edge, edgeReason = law.commit(record, "vault", "run-2", WEEK)
			expect(edge):toBeNil()
			expect(edgeReason):toBe("locked")
			expect(must(law.release(record, "vault", "run-1", WEEK))):toEqual(law.empty())
		end)

		it("treats an emptied entry as absent, even one stamped ahead of the clock", function()
			local law = Lockout.rules(config())
			local emptied = stored("vault", WEEK, WEEK * 2, {})
			expect(must(law.commit(emptied, "vault", "run-1", 5))):toEqual(stored("vault", 0, WEEK, { "run-1" }))
			expect(law.status(emptied, "vault", "run-1", 5)):toEqual({
				used = 0,
				limit = 1,
				remaining = 1,
				periodStart = 0,
				resetsAt = WEEK,
				saved = false,
			})
			expect(must(law.release(emptied, "vault", "run-1", 5))):toEqual(law.empty())
			expect(law.prune(emptied, 5)):toEqual(law.empty())
			local live = law.status(stored("vault", 0, 1000, {}), "vault", nil, 5)
			expect(live ~= nil and live.resetsAt):toBe(WEEK)
		end)

		it("refuses an earlier clock for a party record without calling it locked", function()
			local law = Lockout.rules(config())
			local party = must(law.commit(law.empty(), "hall", "run-1", 180000, "party"))
			expect(law.admit({
				activityId = "hall",
				runId = "run-2",
				now = 100000,
				roster = { "actor-a" },
				members = { ["actor-a"] = law.empty() },
				party = { id = "party-1", record = party },
			})):toEqual({ ok = false, reason = "period_ahead", subjectId = "party-1", resetsAt = 262800 })
		end)

		it("keeps an entry live until its own reset when the schedule is moved or shortened", function()
			local first = Lockout.rules(config())
			local record = must(first.commit(first.empty(), "hall", "run-1", 90000))
			record = must(first.commit(record, "hall", "run-2", 90000))
			local schedules: { Lockout.Schedule } = {
				{ length = DAY, offset = 7200 },
				{ length = DAY, offset = 0 },
				{ length = 3600, offset = 0 },
				{ calendar = seasons },
			}
			for _, schedule in schedules do
				local law = Lockout.rules(moved(schedule))
				for _, now in { 90000, 100000, 172800, 176399 } do
					expect(law.status(record, "hall", "run-1", now)):toEqual({
						used = 2,
						limit = 2,
						remaining = 0,
						periodStart = 90000,
						resetsAt = 176400,
						saved = true,
					})
					local refused, reason = law.commit(record, "hall", "run-3", now)
					expect(refused):toBeNil()
					expect(reason):toBe("locked")
					expect(law.admit({
						activityId = "hall",
						runId = "run-3",
						now = now,
						roster = { "actor-a" },
						members = { ["actor-a"] = record },
						party = { id = "party-1", record = law.empty() },
					})):toEqual({ ok = false, reason = "locked", subjectId = "actor-a", resetsAt = 176400 })
					expect(law.prune(record, now)):toEqual(record)
				end
			end
			local earlier = Lockout.rules(moved({ length = DAY, offset = 0 }))
			expect(must(earlier.commit(record, "hall", "run-3", 176400))):toEqual(
				stored("hall", 172800, 259200, { "run-3" })
			)
			local later = Lockout.rules(moved({ length = DAY, offset = 7200 }))
			expect(must(later.commit(record, "hall", "run-3", 176400))):toEqual(
				stored("hall", 93600, 180000, { "run-3" })
			)
		end)

		it("gives an entry back on release and stays the same when released again", function()
			local law = Lockout.rules(config())
			local record = must(law.commit(law.empty(), "hall", "run-1", 90000))
			record = must(law.commit(record, "hall", "run-2", 90000))
			local released = must(law.release(record, "hall", "run-2", 90010))
			expect(released):toEqual(stored("hall", 90000, 176400, { "run-1" }))
			expect(must(law.release(released, "hall", "run-2", 90020))):toEqual(released)
			expect(must(law.release(released, "hall", "run-1", 90030))):toEqual(law.empty())
			expect(must(law.release(record, "hall", "run-9", 176400))):toEqual(record)
			expect(must(law.release(stored("hall", 90000, 176400, {}), "hall", "run-1", 90000))):toEqual(law.empty())
			expect(must(law.release(law.empty(), "hall", "run-1", 90000))):toEqual(law.empty())
			local refused, reason = law.release(record, "absent", "run-1", 90000)
			expect(refused):toBeNil()
			expect(reason):toBe("activity_unknown")
			local late, lateReason = law.release(record, "hall", "run-1", math.nan)
			expect(late):toBeNil()
			expect(lateReason):toBe("clock_invalid")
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
			expect(reopened.ok and reopened.spends):toEqual({ "actor-a", "actor-c", "actor-b" })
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

		it("refuses a request without a party record when the activity limits parties", function()
			local law = Lockout.rules(config())
			expect(law.admit({
				activityId = "hall",
				runId = "run-1",
				now = 90000,
				roster = { "actor-a" },
				members = { ["actor-a"] = law.empty() },
			})):toEqual({ ok = false, reason = "party_missing", resetsAt = 176400 })
			expect(law.admit({
				activityId = "hall",
				runId = "run-1",
				now = 90000,
				roster = { "actor-a", "actor-b" },
				members = { ["actor-a"] = stored("hall", 90000, 176400, { "run-8", "run-9" }) },
			})):toEqual({ ok = false, reason = "party_missing", resetsAt = 176400 })
			local solo = law.admit({
				activityId = "vault",
				runId = "run-1",
				now = 90000,
				roster = { "actor-a" },
				members = { ["actor-a"] = law.empty() },
			})
			expect(solo.ok):toBe(true)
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
			expect(ask("vault", "", 10, { "actor-a" })):toEqual({ ok = false, reason = "run_invalid" })
			expect(ask("season", "run-1", 2000000, { "actor-a" })):toEqual({
				ok = false,
				reason = "calendar_invalid",
			})
			expect(ask("vault", "run-1", math.huge, { "actor-a" })):toEqual({ ok = false, reason = "clock_invalid" })
			expect(ask("vault", "run-1", 90000, {})):toEqual({
				ok = false,
				reason = "roster_invalid",
				resetsAt = WEEK,
			})
			expect(ask("hall", "run-1", 90000, {})):toEqual({
				ok = false,
				reason = "roster_invalid",
				resetsAt = 176400,
			})
			expect(ask("vault", "run-1", 90000, { "actor-a", "actor-a" })):toEqual({
				ok = false,
				reason = "roster_invalid",
				resetsAt = WEEK,
			})
			expect(ask("vault", "run-1", 90000, { "actor-a", "actor-b" })):toEqual({
				ok = false,
				reason = "member_missing",
				subjectId = "actor-b",
				resetsAt = WEEK,
			})
			local refused, reason = law.commit(law.empty(), "hall", string.rep("r", 129), 90000)
			expect(refused):toBeNil()
			expect(reason):toBe("run_invalid")
		end)

		it(
			"drops lapsed and emptied entries on prune and keeps a live entry of an activity it does not know",
			function()
				local law = Lockout.rules(config())
				local record: Lockout.Record = {
					entries = {
						hall = { periodStart = 90000, resetsAt = 176400, runIds = { "run-1" } },
						vault = { periodStart = 0, resetsAt = WEEK, runIds = { "run-2" } },
						season = { periodStart = 100000, resetsAt = 250000, runIds = {} },
						retired = { periodStart = 0, resetsAt = WEEK, runIds = { "run-3" } },
					},
				}
				local both: Lockout.Record = {
					entries = {
						hall = { periodStart = 90000, resetsAt = 176400, runIds = { "run-1" } },
						vault = { periodStart = 0, resetsAt = WEEK, runIds = { "run-2" } },
						retired = { periodStart = 0, resetsAt = WEEK, runIds = { "run-3" } },
					},
				}
				local weekly: Lockout.Record = {
					entries = {
						vault = { periodStart = 0, resetsAt = WEEK, runIds = { "run-2" } },
						retired = { periodStart = 0, resetsAt = WEEK, runIds = { "run-3" } },
					},
				}
				expect(law.prune(record, 100000)):toEqual(both)
				expect(law.prune(record, 176399)):toEqual(both)
				expect(law.prune(record, 176400)):toEqual(weekly)
				expect(law.prune(record, WEEK - 1)):toEqual(weekly)
				expect(law.prune(record, WEEK)):toEqual(law.empty())
				expect(law.prune(stored("season", 100000, 250000, { "run-1" }), 2000000)):toEqual(law.empty())
				expect(law.prune(record, math.nan)):toEqual(both)
				expect(law.prune(record, math.huge)):toEqual(both)
				expect(law.prune(record, -math.huge)):toEqual(both)
			end
		)

		it("bounds stored entries, reclaiming lapsed ones before it refuses", function()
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
					vault = { periodStart = 0, resetsAt = WEEK, runIds = { "run-2" } },
					season = { periodStart = 100000, resetsAt = 250000, runIds = { "run-3" } },
				},
			})
			local ahead: Lockout.Record = {
				entries = {
					hall = { periodStart = 262800, resetsAt = 349200, runIds = { "run-1" } },
					vault = { periodStart = WEEK, resetsAt = WEEK * 2, runIds = { "run-2" } },
				},
			}
			local kept, keptReason = law.commit(ahead, "season", "run-3", 180000)
			expect(kept):toBeNil()
			expect(keptReason):toBe("entries_full")
		end)

		it("copies well-formed stored data into a separate record", function()
			local law = Lockout.rules(config())
			local raw =
				{ entries = { hall = { periodStart = 90000, resetsAt = 176400, runIds = { "run-1", "run-2" } } } }
			local record, reason = law.copy(raw)
			expect(reason):toBeNil()
			expect(record):toEqual(raw)
			expect(must(record).entries.hall.runIds == raw.entries.hall.runIds):toBe(false)
			expect(table.isfrozen(must(record)) and table.isfrozen(must(record).entries.hall)):toBe(true)
			expect(law.copy({ entries = {} })):toEqual(law.empty())
			local locked, lockedReason = law.commit(must(record), "hall", "run-3", 90000)
			expect(locked):toBeNil()
			expect(lockedReason):toBe("locked")
			local moved = must(law.copy(stored("hall", 90000.5, 90001, { "run-1" })))
			expect(moved.entries.hall.resetsAt):toBe(90001)
		end)

		it("refuses malformed stored data", function()
			local law = Lockout.rules(config())
			local function reasonOf(raw: unknown): string?
				local record, reason = law.copy(raw)
				expect(record):toBeNil()
				return reason
			end
			local function entry(periodStart: unknown, resetsAt: unknown, runIds: unknown): unknown
				return { entries = { hall = { periodStart = periodStart, resetsAt = resetsAt, runIds = runIds } } }
			end
			expect(reasonOf(nil)):toBe("record_invalid")
			expect(reasonOf("text")):toBe("record_invalid")
			expect(reasonOf({})):toBe("record_invalid")
			expect(reasonOf({ entries = 3 })):toBe("record_invalid")
			expect(reasonOf({ entries = {}, extra = true })):toBe("record_invalid")
			expect(reasonOf(setmetatable({ entries = {} }, {}))):toBe("record_invalid")
			expect(reasonOf({ entries = setmetatable({}, {}) })):toBe("record_invalid")
			expect(reasonOf({ entries = { [1] = { periodStart = 0, resetsAt = 1, runIds = {} } } })):toBe(
				"entry_invalid"
			)
			expect(reasonOf({ entries = { ["bad id"] = { periodStart = 0, resetsAt = 1, runIds = {} } } })):toBe(
				"entry_invalid"
			)
			expect(reasonOf({ entries = { hall = "text" } })):toBe("entry_invalid")
			expect(reasonOf({ entries = { hall = { periodStart = 0, resetsAt = 1 } } })):toBe("entry_invalid")
			expect(reasonOf({ entries = { hall = { periodStart = 0, runIds = {} } } })):toBe("entry_invalid")
			expect(reasonOf({ entries = { hall = { resetsAt = 1, runIds = {} } } })):toBe("entry_invalid")
			expect(reasonOf({ entries = { hall = { periodStart = 0, resetsAt = 1, runIds = {}, extra = 1 } } })):toBe(
				"entry_invalid"
			)
			expect(reasonOf(entry("0", 1, {}))):toBe("entry_invalid")
			expect(reasonOf(entry(math.nan, 1, {}))):toBe("entry_invalid")
			expect(reasonOf(entry(-math.huge, 1, {}))):toBe("entry_invalid")
			expect(reasonOf(entry(0, "1", {}))):toBe("entry_invalid")
			expect(reasonOf(entry(0, math.nan, {}))):toBe("entry_invalid")
			expect(reasonOf(entry(0, math.huge, {}))):toBe("entry_invalid")
			expect(reasonOf(entry(10, 10, {}))):toBe("entry_invalid")
			expect(reasonOf(entry(10, 9, {}))):toBe("entry_invalid")
			expect(reasonOf(entry(0, 1, { "run-1", "run-1" }))):toBe("entry_invalid")
			expect(reasonOf(entry(0, 1, { "run-1", 2 }))):toBe("entry_invalid")
			expect(reasonOf(entry(0, 1, { "" }))):toBe("entry_invalid")
			expect(reasonOf(entry(0, 1, { [2] = "run-1" }))):toBe("entry_invalid")
			expect(reasonOf(entry(0, 1, { "a", "b", "c", "d", "e" }))):toBe("entry_invalid")
			expect(reasonOf({
				entries = {
					hall = { periodStart = 0, resetsAt = 1, runIds = {} },
					vault = { periodStart = 0, resetsAt = 1, runIds = {} },
					season = { periodStart = 0, resetsAt = 1, runIds = {} },
				},
			})):toBe("entries_full")
		end)

		it("returns new frozen records and leaves borrowed records untouched", function()
			local law = Lockout.rules(config())
			local record = stored("hall", 90000, 176400, { "run-1" })
			local committed = must(law.commit(record, "hall", "run-2", 90000))
			local released = must(law.release(record, "hall", "run-1", 90000))
			local pruned = law.prune(record, 176400)
			local admitted = law.admit({
				activityId = "hall",
				runId = "run-2",
				now = 90000,
				roster = { "actor-a" },
				members = { ["actor-a"] = record },
				party = { id = "party-1", record = stored("hall", 90000, 176400, { "run-2" }) },
			})
			expect(admitted.ok):toBe(true)
			expect(record):toEqual(stored("hall", 90000, 176400, { "run-1" }))
			expect(table.isfrozen(record) or table.isfrozen(record.entries.hall.runIds)):toBe(false)
			expect(committed == record or released == record or pruned == record):toBe(false)
			expect(table.isfrozen(committed) and table.isfrozen(committed.entries.hall.runIds)):toBe(true)
			expect(table.isfrozen(released) and table.isfrozen(pruned)):toBe(true)
			expect(must(law.commit(committed, "hall", "run-2", 90000)) == committed):toBe(false)
			local replayed = must(law.commit(record, "hall", "run-1", 90000))
			expect(replayed ~= record and table.isfrozen(replayed)):toBe(true)
			local started = must(law.commit(law.empty(), "hall", "run-1", 90000))
			expect(table.isfrozen(started) and table.isfrozen(started.entries.hall)):toBe(true)
			local renewed = must(law.commit(record, "hall", "run-2", 176400))
			expect(table.isfrozen(renewed) and table.isfrozen(renewed.entries.hall.runIds)):toBe(true)
		end)

		it("freezes every window, status and admission it returns", function()
			local law = Lockout.rules(config())
			local fixed = Lockout.window({ length = DAY, offset = 0 }, 10)
			expect(fixed ~= nil and table.isfrozen(fixed)):toBe(true)
			local irregular = Lockout.window({ calendar = seasons }, 10)
			expect(irregular ~= nil and table.isfrozen(irregular)):toBe(true)
			local named = law.window("hall", 90000)
			expect(named ~= nil and table.isfrozen(named)):toBe(true)
			local record = must(law.commit(law.empty(), "vault", "run-1", 1000))
			local fresh = law.status(law.empty(), "vault", nil, 1000)
			expect(fresh ~= nil and table.isfrozen(fresh)):toBe(true)
			local live = law.status(record, "vault", nil, 1000)
			expect(live ~= nil and table.isfrozen(live)):toBe(true)
			local function ask(runId: string, roster: { string }): Lockout.Admission
				return law.admit({
					activityId = "vault",
					runId = runId,
					now = 2000,
					roster = roster,
					members = { ["actor-a"] = record },
				})
			end
			local admitted = ask("run-1", { "actor-a" })
			expect(admitted.ok and table.isfrozen(admitted) and table.isfrozen(admitted.spends)):toBe(true)
			expect(table.isfrozen(ask("run-2", { "actor-a" }))):toBe(true)
			expect(table.isfrozen(ask("", { "actor-a" }))):toBe(true)
			expect(table.isfrozen(ask("run-2", {}))):toBe(true)
			expect(table.isfrozen(law) and table.isfrozen(Lockout) and table.isfrozen(law.empty())):toBe(true)
		end)

		it("copies its schedules, so a later edit of the configuration changes nothing", function()
			local weekly: Lockout.Schedule = { length = WEEK, offset = 0 }
			local daily: Lockout.Schedule = { length = DAY, offset = 3600 }
			local law = Lockout.rules({
				schedules = { weekly = weekly },
				activities = {
					hall = { schedule = daily, limit = 2 },
					vault = { scheduleId = "weekly", limit = 1 },
				},
				maxEntries = 2,
				maxRuns = 4,
			})
			weekly.length = DAY
			weekly.offset = 50
			daily.length = 3600
			daily.offset = 0
			expect(law.window("vault", WEEK - 1)):toEqual({ periodStart = 0, resetsAt = WEEK })
			expect(law.window("hall", 90000)):toEqual({ periodStart = 90000, resetsAt = 176400 })
			expect(table.isfrozen(weekly) or table.isfrozen(daily)):toBe(false)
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
