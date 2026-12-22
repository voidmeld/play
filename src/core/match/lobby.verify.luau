--!strict

local Bdd = require("@verify/src/bdd")
local Lobby = require("./lobby")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

local config: Lobby.Config = { capacity = 4, minimum = 2, checkSeconds = 30, maximumIdLength = 16, teams = 2 }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("match lobby", function()
		local law = Lobby.rules(config)

		local function seated(ids: { string }): Lobby.State
			local state = law.empty()
			for _, id in ids do
				local joined = law.join(state, id)
				assert(joined ~= nil)
				state = joined
			end
			return state
		end

		local function checking(ids: { string }, now: number): Lobby.State
			local state = law.begin(seated(ids), ids[1], now)
			assert(state ~= nil)
			return state
		end

		local function answered(
			state: Lobby.State,
			memberId: string,
			checkId: number,
			accept: boolean,
			now: number
		): Lobby.Step
			local step = law.respond(state, memberId, checkId, accept, now)
			assert(step ~= nil)
			return step
		end

		local function started(ids: { string }, now: number): Lobby.State
			local state = checking(ids, now)
			for index = 2, #ids do
				state = answered(state, ids[index], 1, true, now).state
			end
			assert(state.launched ~= nil)
			return state
		end

		it("seats members in join order, not ready, with the first as host", function()
			local state = seated({ "player-1", "player-2" })
			expect(state.members):toEqual({ "player-1", "player-2" })
			expect(state.host):toBe("player-1")
			expect(state.ready):toEqual({ ["player-1"] = false, ["player-2"] = false })
			expect(state.revision):toBe(2)
			expect(law.empty()):toEqual({ members = {}, ready = {}, sequence = 0, revision = 0 })
			expect(law.empty().host):toBeNil()
		end)

		it("refuses a duplicate join, an invalid id and a join past capacity", function()
			local state = seated({ "player-1", "player-2", "player-3", "player-4" })
			local full, fullReason = law.join(state, "player-5")
			expect(full):toBeNil()
			expect(fullReason):toBe("FULL")
			local twice, twiceReason = law.join(state, "player-2")
			expect(twice):toBeNil()
			expect(twiceReason):toBe("ALREADY_MEMBER")
			local blank, blankReason = law.join(law.empty(), "")
			expect(blank):toBeNil()
			expect(blankReason):toBe("MEMBER_INVALID")
			local long, longReason = law.join(law.empty(), string.rep("a", 17))
			expect(long):toBeNil()
			expect(longReason):toBe("MEMBER_INVALID")
			expect(law.join(law.empty(), string.rep("a", 16)) ~= nil):toBe(true)
		end)

		it("passes the host to the next member in join order when the host leaves", function()
			local state = seated({ "player-1", "player-2", "player-3" })
			local ready = law.setReady(state, "player-3", true)
			assert(ready ~= nil)
			local left = law.leave(ready, "player-1")
			assert(left ~= nil)
			expect(left.host):toBe("player-2")
			expect(left.members):toEqual({ "player-2", "player-3" })
			expect(left.ready):toEqual({ ["player-2"] = false, ["player-3"] = true })
			local other = law.leave(left, "player-3")
			assert(other ~= nil)
			expect(other.host):toBe("player-2")
			local last = law.leave(other, "player-2")
			assert(last ~= nil)
			expect(last.host):toBeNil()
			local absent, reason = law.leave(last, "player-2")
			expect(absent):toBeNil()
			expect(reason):toBe("NOT_MEMBER")
		end)

		it("sets a ready flag once and refuses a stranger", function()
			local state = seated({ "player-1", "player-2" })
			local ready = law.setReady(state, "player-2", true)
			assert(ready ~= nil)
			expect(ready.ready["player-2"]):toBe(true)
			expect(ready.revision):toBe(state.revision + 1)
			expect(law.setReady(ready, "player-2", true)):toBe(ready)
			expect(law.setReady(state, "player-2", false)):toBe(state)
			local cleared = law.setReady(ready, "player-2", false)
			assert(cleared ~= nil)
			expect(cleared.ready):toEqual({ ["player-1"] = false, ["player-2"] = false })
			local flags: { [string]: boolean } = { on = true }
			expect(flags.missing):toBeNil()
			expect(law.setReady(state, "player-2", flags.missing)):toBe(state)
			local unset = law.setReady(ready, "player-2", flags.missing)
			assert(unset ~= nil)
			expect(unset.ready):toEqual({ ["player-1"] = false, ["player-2"] = false })
			local stranger, reason = law.setReady(state, "player-9", true)
			expect(stranger):toBeNil()
			expect(reason):toBe("NOT_MEMBER")
		end)

		it("begins a check only for the host of a lobby at its minimum", function()
			local alone = seated({ "player-1" })
			local early, earlyReason = law.begin(alone, "player-1", 100)
			expect(early):toBeNil()
			expect(earlyReason):toBe("BELOW_MINIMUM")
			local state = seated({ "player-1", "player-2" })
			local guest, guestReason = law.begin(state, "player-2", 100)
			expect(guest):toBeNil()
			expect(guestReason):toBe("NOT_HOST")
			local stranger, strangerReason = law.begin(state, "player-9", 100)
			expect(stranger):toBeNil()
			expect(strangerReason):toBe("NOT_MEMBER")
			local open = law.begin(state, "player-1", 100)
			assert(open ~= nil)
			expect(open.check):toEqual({ id = 1, deadline = 130, accepted = { ["player-1"] = true } })
			expect(open.sequence):toBe(1)
			expect(open.revision):toBe(state.revision + 1)
			expect(open.ready["player-1"]):toBe(true)
			local again, againReason = law.begin(open, "player-1", 101)
			expect(again):toBeNil()
			expect(againReason):toBe("CHECK_OPEN")
			local late, lateReason = law.join(open, "player-3")
			expect(late):toBeNil()
			expect(lateReason):toBe("CHECK_OPEN")
		end)

		it("launches when every member has accepted and replays that launch to its roster", function()
			local open = checking({ "player-1", "player-2", "player-3" }, 100)
			local waiting = answered(open, "player-2", 1, true, 105)
			expect(waiting.outcome):toEqual({
				status = "waiting",
				checkId = 1,
				deadline = 130,
				pending = { "player-3" },
			})
			expect(waiting.state.revision):toBe(open.revision + 1)
			expect(answered(waiting.state, "player-2", 1, true, 106).state):toBe(waiting.state)
			expect(law.settle(waiting.state, 106).outcome):toEqual(waiting.outcome)
			local launched = answered(waiting.state, "player-3", 1, true, 110)
			local expected = {
				status = "launched",
				launch = {
					checkId = 1,
					at = 110,
					roster = { "player-1", "player-2", "player-3" },
					teams = { { "player-1", "player-3" }, { "player-2" } },
				},
			}
			expect(launched.outcome):toEqual(expected)
			expect(launched.state.check):toBeNil()
			expect(launched.state.ready):toEqual({ ["player-1"] = true, ["player-2"] = true, ["player-3"] = true })
			expect(launched.state.revision):toBe(waiting.state.revision + 1)
			local replay = answered(launched.state, "player-3", 1, true, 500)
			expect(replay.state):toBe(launched.state)
			expect(replay.outcome):toEqual(expected)
			local outsider, reason = law.respond(launched.state, "player-9", 1, true, 500)
			expect(outsider):toBeNil()
			expect(reason):toBe("NOT_MEMBER")
			local launch = launched.state.launched
			assert(launch ~= nil)
			expect(table.isfrozen(launch) and table.isfrozen(launch.roster)):toBe(true)
		end)

		it("reports a launch on every poll until the host clears it, then reports idle", function()
			local state = started({ "player-1", "player-2" }, 100)
			local first = law.settle(state, 101)
			local second = law.settle(first.state, 900)
			expect(first.state):toBe(state)
			expect(second.state):toBe(state)
			expect(first.outcome):toEqual({
				status = "launched",
				launch = {
					checkId = 1,
					at = 100,
					roster = { "player-1", "player-2" },
					teams = { { "player-1" }, { "player-2" } },
				},
			})
			expect(second.outcome):toEqual(first.outcome)
			local blocked, blockedReason = law.begin(state, "player-1", 102)
			expect(blocked):toBeNil()
			expect(blockedReason):toBe("LAUNCH_PENDING")
			local other, otherReason = law.clearLaunch(state, 2)
			expect(other):toBeNil()
			expect(otherReason):toBe("CHECK_STALE")
			local wrong, wrongReason = law.respond(state, "player-2", 2, true, 102)
			expect(wrong):toBeNil()
			expect(wrongReason):toBe("CHECK_STALE")
			local cleared = law.clearLaunch(state, 1)
			assert(cleared ~= nil)
			expect(cleared.launched):toBeNil()
			expect(cleared.revision):toBe(state.revision + 1)
			expect(cleared.sequence):toBe(1)
			expect(cleared.ready):toEqual(state.ready)
			expect(cleared.members):toEqual(state.members)
			expect(law.settle(cleared, 103).outcome):toEqual({ status = "idle" })
			local twice, twiceReason = law.clearLaunch(cleared, 1)
			expect(twice):toBeNil()
			expect(twiceReason):toBe("CHECK_STALE")
			local replay, replayReason = law.respond(cleared, "player-2", 1, true, 104)
			expect(replay):toBeNil()
			expect(replayReason):toBe("CHECK_STALE")
			local never, neverReason = law.clearLaunch(checking({ "player-1", "player-2" }, 100), 1)
			expect(never):toBeNil()
			expect(neverReason):toBe("CHECK_STALE")
		end)

		it("starts one match for one launch when a host polls and clears", function()
			local state = checking({ "player-1", "player-2" }, 100)
			local starts: { number } = {}
			for poll = 1, 6 do
				if poll == 2 then
					state = answered(state, "player-2", 1, true, 100 + poll).state
				end
				local step = law.settle(state, 100 + poll)
				local outcome = step.outcome
				state = step.state
				if outcome.status == "launched" then
					table.insert(starts, outcome.launch.checkId)
					local cleared = law.clearLaunch(state, outcome.launch.checkId)
					assert(cleared ~= nil)
					state = cleared
				end
			end
			expect(starts):toEqual({ 1 })
			expect(state.launched):toBeNil()
		end)

		it("gives every check a new id, so a check id launches at most once", function()
			local state = seated({ "player-1", "player-2", "player-3" })
			local launches: { number } = {}
			for round = 1, 3 do
				local open = law.begin(state, "player-1", round * 100)
				assert(open ~= nil)
				local check = open.check
				assert(check ~= nil)
				local step = answered(
					answered(open, "player-2", check.id, true, round * 100).state,
					"player-3",
					check.id,
					true,
					round * 100
				)
				local outcome = step.outcome
				assert(outcome.status == "launched")
				table.insert(launches, outcome.launch.checkId)
				local held, heldReason = law.begin(step.state, "player-1", round * 100 + 1)
				expect(held):toBeNil()
				expect(heldReason):toBe("LAUNCH_PENDING")
				local cleared = law.clearLaunch(step.state, check.id)
				assert(cleared ~= nil)
				state = cleared
			end
			expect(launches):toEqual({ 1, 2, 3 })
			expect(state.sequence):toBe(3)
			local fourth = law.begin(state, "player-1", 400)
			assert(fourth ~= nil)
			local declined = answered(fourth, "player-2", 4, false, 401)
			local fifth = law.begin(declined.state, "player-1", 402)
			assert(fifth ~= nil)
			local expired = law.settle(fifth, 432)
			expect(expired.outcome.status):toBe("expired")
			local sixth = law.begin(expired.state, "player-1", 433)
			assert(sixth ~= nil)
			local left = law.leave(sixth, "player-3")
			assert(left ~= nil)
			local seventh = law.begin(left, "player-1", 434)
			assert(seventh ~= nil)
			expect(seventh.check):toEqual({ id = 7, deadline = 464, accepted = { ["player-1"] = true } })
			expect(seventh.sequence):toBe(7)
			for earlier = 0, 6 do
				local stale, reason = law.respond(seventh, "player-2", earlier, true, 435)
				expect(stale):toBeNil()
				expect(reason):toBe("CHECK_STALE")
				local absent, absentReason = law.clearLaunch(seventh, earlier)
				expect(absent):toBeNil()
				expect(absentReason):toBe("CHECK_STALE")
			end
			local last = answered(seventh, "player-2", 7, true, 436)
			expect(last.outcome.status):toBe("launched")
			expect(last.state.sequence):toBe(7)
		end)

		it("records when the last check began and opens the next at once when no gap is configured", function()
			local state = seated({ "player-1", "player-2" })
			expect(state.beganAt):toBeNil()
			local open = law.begin(state, "player-1", 100)
			assert(open ~= nil)
			expect(open.beganAt):toBe(100)
			local declined = answered(open, "player-1", 1, false, 100).state
			expect(declined.beganAt):toBe(100)
			for _, now in { 100, 99, 0 } do
				local again = law.begin(declined, "player-1", now)
				assert(again ~= nil)
				expect(again.beganAt):toBe(now)
				expect(again.sequence):toBe(2)
			end
			local zero = table.clone(config)
			zero.checkGapSeconds = 0
			local ungapped = Lobby.rules(zero)
			expect(ungapped.begin(declined, "player-1", 99) ~= nil):toBe(true)
		end)

		it("refuses a check with CHECK_COOLDOWN until the configured gap has passed since the last begin", function()
			local gapped = table.clone(config)
			gapped.checkGapSeconds = 10
			local spaced = Lobby.rules(gapped)
			local state = seated({ "player-1", "player-2", "player-3" })
			local opened = 0
			for _ = 1, 1000 do
				local open, reason = spaced.begin(state, "player-1", 100)
				if open == nil then
					expect(reason):toBe("CHECK_COOLDOWN")
					continue
				end
				opened += 1
				local closed = spaced.respond(open, "player-1", open.sequence, false, 100)
				assert(closed ~= nil)
				state = closed.state
			end
			expect(opened):toBe(1)
			expect(state.sequence):toBe(1)
			expect(state.beganAt):toBe(100)
			for _, early in { 0, 99, 100, 105, 109.999 } do
				local held, reason = spaced.begin(state, "player-1", early)
				expect(held):toBeNil()
				expect(reason):toBe("CHECK_COOLDOWN")
			end
			local revision = state.revision
			local second = spaced.begin(state, "player-1", 110)
			assert(second ~= nil)
			expect(state.revision):toBe(revision)
			expect(second.check):toEqual({ id = 2, deadline = 140, accepted = { ["player-1"] = true } })
			expect(second.beganAt):toBe(110)
			local busy, busyReason = spaced.begin(second, "player-1", 111)
			expect(busy):toBeNil()
			expect(busyReason):toBe("CHECK_OPEN")
			local expired = spaced.settle(second, 140)
			expect(expired.outcome.status):toBe("expired")
			local third = spaced.begin(expired.state, "player-1", 140)
			assert(third ~= nil)
			expect(third.beganAt):toBe(140)
			local passed = spaced.leave(third, "player-1")
			assert(passed ~= nil)
			expect(passed.host):toBe("player-2")
			local heir, heirReason = spaced.begin(passed, "player-2", 149)
			expect(heir):toBeNil()
			expect(heirReason):toBe("CHECK_COOLDOWN")
			expect(spaced.begin(passed, "player-2", 150) ~= nil):toBe(true)
			local short = spaced.leave(passed, "player-2")
			assert(short ~= nil)
			local few, fewReason = spaced.begin(short, "player-3", 141)
			expect(few):toBeNil()
			expect(fewReason):toBe("BELOW_MINIMUM")
		end)

		it("counts the gap from a begin that launched and keeps LAUNCH_PENDING ahead of the cooldown", function()
			local gapped = table.clone(config)
			gapped.checkGapSeconds = 10
			local spaced = Lobby.rules(gapped)
			local open = spaced.begin(seated({ "player-1", "player-2" }), "player-1", 100)
			assert(open ~= nil)
			local launched = spaced.respond(open, "player-2", 1, true, 101)
			assert(launched ~= nil)
			local pending, pendingReason = spaced.begin(launched.state, "player-1", 102)
			expect(pending):toBeNil()
			expect(pendingReason):toBe("LAUNCH_PENDING")
			local cleared = spaced.clearLaunch(launched.state, 1)
			assert(cleared ~= nil)
			expect(cleared.beganAt):toBe(100)
			local soon, soonReason = spaced.begin(cleared, "player-1", 109)
			expect(soon):toBeNil()
			expect(soonReason):toBe("CHECK_COOLDOWN")
			local stored = spaced.copy(cleared)
			assert(stored ~= nil)
			local kept, keptReason = spaced.begin(stored, "player-1", 109)
			expect(kept):toBeNil()
			expect(keptReason):toBe("CHECK_COOLDOWN")
			expect(spaced.begin(stored, "player-1", 110) ~= nil):toBe(true)
		end)

		it("keeps a launched roster frozen after members leave and join", function()
			local state = started({ "player-1", "player-2" }, 100)
			local left = law.leave(state, "player-2")
			assert(left ~= nil)
			local replay = answered(left, "player-2", 1, true, 102)
			expect(replay.outcome.status):toBe("launched")
			local launch = left.launched
			assert(launch ~= nil)
			expect(launch):toBe(state.launched)
			expect(launch.roster):toEqual({ "player-1", "player-2" })
			expect(table.isfrozen(launch.roster)):toBe(true)
			local joined = law.join(left, "player-3")
			assert(joined ~= nil)
			expect(joined.launched):toBe(launch)
			local stranger, reason = law.respond(joined, "player-3", 1, true, 103)
			expect(stranger):toBeNil()
			expect(reason):toBe("CHECK_STALE")
			local cleared = law.clearLaunch(joined, 1)
			assert(cleared ~= nil)
			local second = law.begin(cleared, "player-1", 200)
			assert(second ~= nil)
			expect(law.settle(second, 201).outcome):toEqual({
				status = "waiting",
				checkId = 2,
				deadline = 230,
				pending = { "player-3" },
			})
		end)

		it("withdraws an accept when a member clears their ready flag during a check", function()
			local open = checking({ "player-1", "player-2", "player-3" }, 100)
			local accepted = answered(open, "player-2", 1, true, 101).state
			local withdrawn = law.setReady(accepted, "player-2", false)
			assert(withdrawn ~= nil)
			expect(withdrawn.check):toEqual({ id = 1, deadline = 130, accepted = { ["player-1"] = true } })
			expect(withdrawn.ready):toEqual({ ["player-1"] = true, ["player-2"] = false, ["player-3"] = false })
			expect(withdrawn.revision):toBe(accepted.revision + 1)
			local third = answered(withdrawn, "player-3", 1, true, 102)
			expect(third.outcome):toEqual({ status = "waiting", checkId = 1, deadline = 130, pending = { "player-2" } })
			expect(third.state.launched):toBeNil()
			expect(law.settle(third.state, 103).outcome):toEqual(third.outcome)
			local hostless = law.setReady(third.state, "player-1", false)
			assert(hostless ~= nil)
			expect(law.settle(hostless, 104).outcome):toEqual({
				status = "waiting",
				checkId = 1,
				deadline = 130,
				pending = { "player-1", "player-2" },
			})
			local flagged = law.setReady(hostless, "player-2", true)
			assert(flagged ~= nil)
			expect(flagged.check):toEqual(hostless.check)
			local again = answered(flagged, "player-2", 1, true, 105)
			expect(again.outcome):toEqual({ status = "waiting", checkId = 1, deadline = 130, pending = { "player-1" } })
			expect(again.state.revision):toBe(flagged.revision + 1)
			local returned = answered(hostless, "player-2", 1, true, 105)
			expect(returned.state.ready["player-2"]):toBe(true)
			expect(returned.state.revision):toBe(hostless.revision + 1)
			local lapsed = law.settle(again.state, 130)
			expect(lapsed.outcome):toEqual({ status = "expired", checkId = 1, idle = { "player-1" } })
			local launched = answered(again.state, "player-1", 1, true, 106)
			expect(launched.outcome.status):toBe("launched")
			expect(launched.state.ready):toEqual({ ["player-1"] = true, ["player-2"] = true, ["player-3"] = true })
		end)

		it("cancels the check on a decline, names the decliner and clears their ready flag", function()
			local open = checking({ "player-1", "player-2", "player-3" }, 100)
			local accepted = answered(open, "player-2", 1, true, 101).state
			local declined = answered(accepted, "player-2", 1, false, 104)
			expect(declined.outcome):toEqual({ status = "declined", checkId = 1, memberId = "player-2" })
			expect(declined.state.check):toBeNil()
			expect(declined.state.launched):toBeNil()
			expect(declined.state.revision):toBe(accepted.revision + 1)
			expect(declined.state.ready):toEqual({
				["player-1"] = true,
				["player-2"] = false,
				["player-3"] = false,
			})
			expect(answered(open, "player-1", 1, false, 104).state.ready["player-1"]):toBe(false)
			expect(law.settle(declined.state, 105).outcome):toEqual({ status = "idle" })
			local reopened = law.begin(declined.state, "player-1", 106)
			assert(reopened ~= nil)
			expect(reopened.check):toEqual({ id = 2, deadline = 136, accepted = { ["player-1"] = true } })
		end)

		it("expires exactly at the deadline, naming the idle members and clearing their ready flags", function()
			local open = checking({ "player-1", "player-2", "player-3" }, 100)
			local marked = law.setReady(open, "player-3", true)
			assert(marked ~= nil)
			expect(marked.check):toBe(open.check)
			local step = answered(marked, "player-2", 1, true, 129.5)
			local before = law.settle(step.state, 129.5)
			expect(before.state):toBe(step.state)
			expect(before.outcome.status):toBe("waiting")
			local late, reason = law.respond(step.state, "player-3", 1, true, 130)
			expect(late):toBeNil()
			expect(reason):toBe("CHECK_EXPIRED")
			local expired = law.settle(step.state, 130)
			expect(expired.outcome):toEqual({ status = "expired", checkId = 1, idle = { "player-3" } })
			expect(expired.state.check):toBeNil()
			expect(expired.state.launched):toBeNil()
			expect(expired.state.revision):toBe(step.state.revision + 1)
			expect(expired.state.ready):toEqual({
				["player-1"] = true,
				["player-2"] = true,
				["player-3"] = false,
			})
			expect(law.settle(expired.state, 131).outcome):toEqual({ status = "idle" })
		end)

		it("cancels an open check when a member leaves and refuses answers to it", function()
			local open = checking({ "player-1", "player-2", "player-3" }, 100)
			local step = answered(open, "player-2", 1, true, 101)
			local left = law.leave(step.state, "player-1")
			assert(left ~= nil)
			expect(left.check):toBeNil()
			expect(left.host):toBe("player-2")
			expect(left.ready):toEqual({ ["player-2"] = true, ["player-3"] = false })
			local stale, reason = law.respond(left, "player-3", 1, true, 102)
			expect(stale):toBeNil()
			expect(reason):toBe("CHECK_STALE")
			local gone, goneReason = law.respond(left, "player-1", 1, true, 102)
			expect(gone):toBeNil()
			expect(goneReason):toBe("NOT_MEMBER")
		end)

		it("refuses an answer that names another check", function()
			local open = checking({ "player-1", "player-2" }, 100)
			local stale, reason = law.respond(open, "player-2", 2, true, 101)
			expect(stale):toBeNil()
			expect(reason):toBe("CHECK_STALE")
			local idle, idleReason = law.respond(seated({ "player-1" }), "player-1", 1, true, 101)
			expect(idle):toBeNil()
			expect(idleReason):toBe("CHECK_STALE")
		end)

		it("assigns teams in join order, balanced within one member, the same way every time", function()
			local function teamsOf(rules: Lobby.API, ids: { string }): { { string } }?
				local state = rules.empty()
				for _, id in ids do
					local joined = rules.join(state, id)
					assert(joined ~= nil)
					state = joined
				end
				local open = rules.begin(state, ids[1], 0)
				assert(open ~= nil)
				for index = 2, #ids do
					local step = rules.respond(open, ids[index], 1, true, 1)
					assert(step ~= nil)
					open = step.state
				end
				local launch = open.launched
				assert(launch ~= nil)
				return launch.teams
			end
			local ids = { "player-1", "player-2", "player-3", "player-4", "player-5" }
			local three = Lobby.rules({ capacity = 5, minimum = 3, checkSeconds = 10, maximumIdLength = 16, teams = 3 })
			local expected = { { "player-1", "player-4" }, { "player-2", "player-5" }, { "player-3" } }
			expect(teamsOf(three, ids)):toEqual(expected)
			expect(teamsOf(three, ids)):toEqual(expected)
			local none = Lobby.rules({ capacity = 5, minimum = 1, checkSeconds = 10, maximumIdLength = 16 })
			expect(teamsOf(none, ids)):toBeNil()
			local solo = none.begin(seated({ "player-1" }), "player-1", 0)
			assert(solo ~= nil)
			expect(none.settle(solo, 0).outcome.status):toBe("launched")
		end)

		it("copies stored state into fresh frozen tables", function()
			local open = checking({ "player-1", "player-2", "player-3" }, 100)
			local copied, reason = law.copy(open)
			assert(copied ~= nil)
			expect(reason):toBeNil()
			expect(copied):toEqual(open)
			expect(copied ~= open and copied.members ~= open.members and copied.check ~= open.check):toBe(true)
			local check = copied.check
			assert(check ~= nil)
			expect(table.isfrozen(copied) and table.isfrozen(copied.members) and table.isfrozen(copied.ready)):toBe(
				true
			)
			expect(table.isfrozen(check) and table.isfrozen(check.accepted)):toBe(true)
			local first = answered(open, "player-2", 1, true, 101)
			local launched = answered(first.state, "player-3", 1, true, 102)
			local stored = law.copy(launched.state)
			assert(stored ~= nil)
			expect(stored):toEqual(launched.state)
			local launch = stored.launched
			assert(launch ~= nil)
			expect(launch ~= launched.state.launched and table.isfrozen(launch) and table.isfrozen(launch.roster)):toBe(
				true
			)
			expect(answered(stored, "player-2", 1, true, 300).outcome):toEqual(launched.outcome)
			local cleared = law.clearLaunch(stored, 1)
			assert(cleared ~= nil)
			expect(law.copy(cleared)):toEqual(cleared)
			expect(law.copy(law.empty())):toEqual(law.empty())
			local all = law.copy({
				members = { "player-1", "player-2" },
				ready = { ["player-1"] = true, ["player-2"] = true },
				host = "player-1",
				sequence = 1,
				revision = 4,
				check = { id = 1, deadline = 130, accepted = { ["player-1"] = true, ["player-2"] = true } },
			})
			assert(all ~= nil)
			expect(law.settle(all, 500).outcome.status):toBe("launched")
			expect(all.beganAt):toBeNil()
			expect(open.beganAt):toBe(100)
			expect(copied.beganAt):toBe(100)
			local timed = law.copy({
				members = { "player-1", "player-2" },
				ready = { ["player-1"] = false, ["player-2"] = false },
				host = "player-1",
				sequence = 3,
				revision = 12,
				beganAt = -7.5,
			})
			assert(timed ~= nil)
			expect(timed.beganAt):toBe(-7.5)
		end)

		it("refuses malformed stored state with a reason", function()
			local function open(): { [string]: unknown }
				return {
					members = { "player-1", "player-2", "player-3" },
					ready = { ["player-1"] = true, ["player-2"] = true, ["player-3"] = false },
					host = "player-1",
					sequence = 2,
					revision = 9,
					check = { id = 2, deadline = 230, accepted = { ["player-1"] = true, ["player-2"] = true } },
				}
			end
			local function launched(): { [string]: unknown }
				return {
					members = { "player-1", "player-2", "player-3" },
					ready = { ["player-1"] = true, ["player-2"] = true, ["player-3"] = true },
					host = "player-1",
					sequence = 2,
					revision = 9,
					launched = {
						checkId = 2,
						at = 102,
						roster = { "player-1", "player-2", "player-3" },
						teams = { { "player-1", "player-3" }, { "player-2" } },
					},
				}
			end
			local function refusal(raw: unknown): Lobby.Refusal?
				local state, reason = law.copy(raw)
				expect(state):toBeNil()
				return reason
			end
			local function altered(
				base: () -> { [string]: unknown },
				change: (raw: { [string]: unknown }) -> ()
			): { [string]: unknown }
				local raw = base()
				change(raw)
				return raw
			end
			local function broken(
				base: () -> { [string]: unknown },
				change: (raw: { [string]: unknown }) -> ()
			): Lobby.Refusal?
				return refusal(altered(base, change))
			end
			expect(law.copy(open()) ~= nil):toBe(true)
			expect(law.copy(launched()) ~= nil):toBe(true)
			expect(refusal(nil)):toBe("STATE_INVALID")
			for _, began in { "100", true, {}, math.huge, -math.huge, math.nan } do
				local invalid: unknown = began
				expect(broken(open, function(raw)
					raw.beganAt = invalid
				end)):toBe("STATE_INVALID")
			end
			expect(refusal({
				members = { "player-1" },
				ready = { ["player-1"] = false },
				host = "player-1",
				sequence = 0,
				revision = 1,
				beganAt = 100,
			})):toBe("STATE_INVALID")
			expect(refusal("lobby")):toBe("STATE_INVALID")
			expect(refusal({ members = {}, ready = {} })):toBe("STATE_INVALID")
			expect(refusal(setmetatable(open(), {}))):toBe("STATE_INVALID")
			expect(broken(open, function(raw)
				raw.extra = true
			end)):toBe("STATE_INVALID")
			for _, count in { -1, 1.5, 2 ^ 53 + 2, math.huge, "2" } do
				expect(broken(open, function(raw)
					raw.revision = count
				end)):toBe("STATE_INVALID")
				expect(broken(launched, function(raw)
					raw.sequence = count
				end)):toBe("STATE_INVALID")
			end
			expect(broken(open, function(raw)
				raw.sequence = nil
			end)):toBe("STATE_INVALID")
			expect(broken(open, function(raw)
				raw.launched = launched().launched
			end)):toBe("STATE_INVALID")
			expect(broken(open, function(raw)
				raw.members = { "player-1", "player-1", "player-3" }
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.members = { "player-1", "player-2", "player-3", "player-4", "player-5" }
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.members = { "player-1", 2, "player-3" }
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.members = nil
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.host = "player-2"
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.ready = nil
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.ready = { ["player-1"] = true, ["player-2"] = true }
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.ready = { ["player-1"] = true, ["player-2"] = true, ["player-3"] = 1 }
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.ready = { ["player-1"] = true, ["player-2"] = true, ["player-9"] = true }
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.ready = setmetatable({ ["player-1"] = true, ["player-2"] = true, ["player-3"] = false }, {})
			end)):toBe("MEMBERS_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = math.nan, accepted = {} }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = "230", accepted = {} }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = 230 }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = 230, accepted = {}, extra = true }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = 230, accepted = 1 }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = 230, accepted = { ["player-9"] = true } }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = 230, accepted = { ["player-1"] = false } }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = 230, accepted = { ["player-3"] = true } }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.check = { id = 2, deadline = 230, accepted = setmetatable({ ["player-1"] = true }, {}) }
			end)):toBe("CHECK_INVALID")
			for _, id in { 1, 3, "2" } do
				expect(broken(open, function(raw)
					raw.check = { id = id, deadline = 230, accepted = {} }
				end)):toBe("CHECK_INVALID")
			end
			expect(broken(open, function(raw)
				raw.sequence = 0
				raw.check = { id = 0, deadline = 230, accepted = {} }
			end)):toBe("CHECK_INVALID")
			expect(broken(open, function(raw)
				raw.members = { "player-1" }
				raw.ready = { ["player-1"] = true }
				raw.check = { id = 2, deadline = 230, accepted = { ["player-1"] = true } }
			end)):toBe("CHECK_INVALID")
			local function relaunched(change: (record: { [string]: unknown }) -> ()): { [string]: unknown }
				return altered(launched, function(raw)
					local record: { [string]: unknown } = {
						checkId = 2,
						at = 102,
						roster = { "player-1", "player-2", "player-3" },
						teams = { { "player-1", "player-3" }, { "player-2" } },
					}
					change(record)
					raw.launched = record
				end)
			end
			local function launch(change: (record: { [string]: unknown }) -> ()): Lobby.Refusal?
				return refusal(relaunched(change))
			end
			expect(law.copy(relaunched(function() end)) ~= nil):toBe(true)
			expect(law.copy(relaunched(function(record)
				record.checkId = 1
			end)) ~= nil):toBe(true)
			for _, id in { 0, 3, 1.5, "2" } do
				expect(launch(function(record)
					record.checkId = id
				end)):toBe("LAUNCH_INVALID")
			end
			expect(launch(function(record)
				record.at = math.huge
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.at = "102"
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.extra = true
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.teams = nil
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.teams = { { "player-1", "player-2" }, { "player-3" } }
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.teams = { { "player-1", "player-3" }, { "player-2" }, {} }
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.teams = { { "player-1", "player-3" }, { "player-2", "player-4" } }
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.teams = { { "player-1", "player-3" } }
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.roster = { "player-1" }
				record.teams = { { "player-1" }, {} }
			end)):toBe("LAUNCH_INVALID")
			expect(launch(function(record)
				record.roster = { "player-1", "player-1" }
				record.teams = { { "player-1" }, { "player-1" } }
			end)):toBe("LAUNCH_INVALID")
			expect(broken(launched, function(raw)
				raw.launched = "launch"
			end)):toBe("LAUNCH_INVALID")
			local plain = Lobby.rules({ capacity = 4, minimum = 2, checkSeconds = 30, maximumIdLength = 16 })
			local teamless = launched()
			expect(select(2, plain.copy(teamless))):toBe("LAUNCH_INVALID")
			teamless.launched = { checkId = 2, at = 102, roster = { "player-1", "player-2" } }
			expect(plain.copy(teamless) ~= nil):toBe(true)
		end)

		it("rejects invalid configuration and time", function()
			local function with(change: (Lobby.Config) -> ()): () -> ()
				return function()
					local changed = table.clone(config)
					change(changed)
					Lobby.rules(changed)
				end
			end
			expect(with(function(changed)
				changed.capacity = 0
			end)):toThrowMatching("invalid lobby capacity")
			expect(with(function(changed)
				changed.capacity = 2.5
			end)):toThrowMatching("invalid lobby capacity")
			expect(with(function(changed)
				changed.minimum = 5
			end)):toThrowMatching("invalid lobby minimum")
			expect(with(function(changed)
				changed.minimum = 0
			end)):toThrowMatching("invalid lobby minimum")
			expect(with(function(changed)
				changed.checkSeconds = 0
			end)):toThrowMatching("invalid ready check duration")
			expect(with(function(changed)
				changed.checkSeconds = math.huge
			end)):toThrowMatching("invalid ready check duration")
			expect(with(function(changed)
				changed.maximumIdLength = 0
			end)):toThrowMatching("invalid lobby id length")
			expect(with(function(changed)
				changed.teams = 3
			end)):toThrowMatching("invalid lobby team count")
			expect(with(function(changed)
				changed.teams = 0
			end)):toThrowMatching("invalid lobby team count")
			for _, gap in { -1, -0.001, math.huge, -math.huge, math.nan } do
				expect(with(function(changed)
					changed.checkGapSeconds = gap
				end)):toThrowMatching("invalid ready check gap")
			end
			for _, gap in { 0, 0.5, 3600 } do
				local changed = table.clone(config)
				changed.checkGapSeconds = gap
				expect(table.isfrozen(Lobby.rules(changed))):toBe(true)
			end
			expect(function()
				law.settle(law.empty(), math.nan)
			end):toThrowMatching("invalid time")
			expect(function()
				law.begin(seated({ "player-1", "player-2" }), "player-1", math.huge)
			end):toThrowMatching("invalid time")
			expect(function()
				law.respond(checking({ "player-1", "player-2" }, 100), "player-2", 1, true, math.nan)
			end):toThrowMatching("invalid time")
		end)

		it("freezes every state, step and outcome it returns", function()
			local function sealed(state: Lobby.State): boolean
				local check, launch = state.check, state.launched
				local teams = if launch ~= nil then launch.teams else nil
				return table.isfrozen(state)
					and table.isfrozen(state.members)
					and table.isfrozen(state.ready)
					and (check == nil or (table.isfrozen(check) and table.isfrozen(check.accepted)))
					and (launch == nil or (table.isfrozen(launch) and table.isfrozen(launch.roster)))
					and (
						teams == nil
						or (table.isfrozen(teams) and table.isfrozen(teams[1]) and table.isfrozen(teams[2]))
					)
			end
			local function whole(step: Lobby.Step): boolean
				return table.isfrozen(step) and table.isfrozen(step.outcome) and sealed(step.state)
			end
			expect(sealed(law.empty())):toBe(true)
			local state = seated({ "player-1", "player-2", "player-3" })
			expect(sealed(state)):toBe(true)
			local flagged = law.setReady(state, "player-3", true)
			local left = law.leave(state, "player-3")
			local open = law.begin(state, "player-1", 100)
			assert(flagged ~= nil and left ~= nil and open ~= nil)
			expect(sealed(flagged) and sealed(left) and sealed(open)):toBe(true)
			local waiting = answered(open, "player-2", 1, true, 101)
			local outcome = waiting.outcome
			assert(outcome.status == "waiting")
			expect(whole(waiting) and table.isfrozen(outcome.pending)):toBe(true)
			local polled = law.settle(waiting.state, 102)
			local pending = polled.outcome
			assert(pending.status == "waiting")
			expect(whole(polled) and table.isfrozen(pending.pending)):toBe(true)
			local repeated = answered(waiting.state, "player-2", 1, true, 102)
			expect(whole(repeated)):toBe(true)
			local withdrawn = law.setReady(waiting.state, "player-2", false)
			assert(withdrawn ~= nil)
			expect(sealed(withdrawn)):toBe(true)
			expect(whole(answered(waiting.state, "player-3", 1, false, 103))):toBe(true)
			local expired = law.settle(waiting.state, 130)
			local lapse = expired.outcome
			assert(lapse.status == "expired")
			expect(whole(expired) and table.isfrozen(lapse.idle)):toBe(true)
			local launched = answered(waiting.state, "player-3", 1, true, 104)
			expect(whole(launched)):toBe(true)
			expect(whole(law.settle(launched.state, 105))):toBe(true)
			expect(whole(answered(launched.state, "player-2", 1, true, 105))):toBe(true)
			local cleared = law.clearLaunch(launched.state, 1)
			assert(cleared ~= nil)
			expect(sealed(cleared)):toBe(true)
			expect(whole(law.settle(cleared, 106))):toBe(true)
		end)

		it("neither changes nor freezes a table it was given", function()
			local function loose(): Lobby.State
				return {
					members = { "player-1", "player-2", "player-3" },
					ready = { ["player-1"] = true, ["player-2"] = false, ["player-3"] = false },
					host = "player-1",
					sequence = 4,
					revision = 7,
				}
			end
			local function checked(): Lobby.State
				return {
					members = { "player-1", "player-2", "player-3" },
					ready = { ["player-1"] = true, ["player-2"] = true, ["player-3"] = false },
					host = "player-1",
					check = { id = 4, deadline = 130, accepted = { ["player-1"] = true, ["player-2"] = true } },
					sequence = 4,
					revision = 7,
				}
			end
			local function begun(): Lobby.State
				return {
					members = { "player-1", "player-2", "player-3" },
					ready = { ["player-1"] = true, ["player-2"] = true, ["player-3"] = true },
					host = "player-1",
					launched = {
						checkId = 4,
						at = 104,
						roster = { "player-1", "player-2", "player-3" },
						teams = { { "player-1", "player-3" }, { "player-2" } },
					},
					sequence = 4,
					revision = 7,
				}
			end
			local function untouched(state: Lobby.State, fresh: Lobby.State): boolean
				local check, launch = state.check, state.launched
				local teams = if launch ~= nil then launch.teams else nil
				expect(state):toEqual(fresh)
				return not table.isfrozen(state)
					and not table.isfrozen(state.members)
					and not table.isfrozen(state.ready)
					and (check == nil or not (table.isfrozen(check) or table.isfrozen(check.accepted)))
					and (launch == nil or not (table.isfrozen(launch) or table.isfrozen(launch.roster)))
					and (teams == nil or not (table.isfrozen(teams) or table.isfrozen(teams[1])))
			end
			local function apart(result: Lobby.State?, state: Lobby.State): boolean
				assert(result ~= nil)
				local check, launch = result.check, result.launched
				return result.members ~= state.members
					and result.ready ~= state.ready
					and table.isfrozen(result.members)
					and table.isfrozen(result.ready)
					and (check == nil or (check ~= state.check and table.isfrozen(check.accepted)))
					and (launch == nil or (launch ~= state.launched and table.isfrozen(launch.roster)))
			end
			local idle = loose()
			expect(apart(law.join(idle, "player-4"), idle)):toBe(true)
			expect(apart(law.leave(idle, "player-2"), idle)):toBe(true)
			expect(apart(law.setReady(idle, "player-2", true), idle)):toBe(true)
			expect(apart(law.begin(idle, "player-1", 100), idle)):toBe(true)
			expect(law.settle(idle, 100).state):toBe(idle)
			expect(untouched(idle, loose())):toBe(true)
			local open = checked()
			expect(apart(law.leave(open, "player-3"), open)):toBe(true)
			expect(apart(law.setReady(open, "player-3", true), open)):toBe(true)
			expect(apart(law.setReady(open, "player-2", false), open)):toBe(true)
			expect(apart(answered(open, "player-3", 4, false, 101).state, open)):toBe(true)
			expect(apart(answered(open, "player-3", 4, true, 101).state, open)):toBe(true)
			expect(answered(open, "player-2", 4, true, 101).state):toBe(open)
			expect(law.settle(open, 101).state):toBe(open)
			expect(apart(law.settle(open, 130).state, open)):toBe(true)
			expect(law.copy(open)):toEqual(open)
			expect(untouched(open, checked())):toBe(true)
			local live = begun()
			expect(apart(law.join(live, "player-4"), live)):toBe(true)
			expect(apart(law.leave(live, "player-2"), live)):toBe(true)
			expect(apart(law.setReady(live, "player-2", false), live)):toBe(true)
			expect(apart(law.clearLaunch(live, 4), live)):toBe(true)
			expect(law.settle(live, 105).state):toBe(live)
			expect(answered(live, "player-2", 4, true, 105).state):toBe(live)
			expect(law.copy(live)):toEqual(live)
			expect(untouched(live, begun())):toBe(true)
			local kept = law.join(live, "player-4")
			assert(kept ~= nil)
			expect(kept.launched):toEqual(live.launched)
			local frozen = Value.freezeDeep(checked())
			local snapshot = law.copy(frozen)
			expect(law.leave(frozen, "player-2") ~= nil):toBe(true)
			expect(answered(frozen, "player-3", 4, false, 101).outcome.status):toBe("declined")
			expect(law.settle(frozen, 130).outcome.status):toBe("expired")
			expect(answered(frozen, "player-3", 4, true, 102).outcome.status):toBe("launched")
			expect(frozen):toEqual(snapshot)
		end)
	end)
end
