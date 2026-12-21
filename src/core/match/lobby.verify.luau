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

		local function checking(ids: { string }, checkId: string, now: number): Lobby.State
			local state = law.begin(seated(ids), ids[1], checkId, now)
			assert(state ~= nil)
			return state
		end

		local function answered(
			state: Lobby.State,
			memberId: string,
			checkId: string,
			accept: boolean,
			now: number
		): Lobby.Step
			local step = law.respond(state, memberId, checkId, accept, now)
			assert(step ~= nil)
			return step
		end

		it("seats members in join order, not ready, with the first as host", function()
			local state = seated({ "player-1", "player-2" })
			expect(state.members):toEqual({ "player-1", "player-2" })
			expect(state.host):toBe("player-1")
			expect(state.ready):toEqual({ ["player-1"] = false, ["player-2"] = false })
			expect(state.revision):toBe(2)
			expect(law.empty().host):toBeNil()
		end)

		it("refuses a duplicate join, an invalid id and a join past capacity", function()
			local state = seated({ "player-1", "player-2", "player-3", "player-4" })
			local full, fullReason = law.join(state, "player-5")
			expect(full):toBeNil()
			expect(fullReason):toBe("lobby_full")
			local twice, twiceReason = law.join(state, "player-2")
			expect(twice):toBeNil()
			expect(twiceReason):toBe("already_member")
			local blank, blankReason = law.join(law.empty(), "")
			expect(blank):toBeNil()
			expect(blankReason):toBe("member_invalid")
			local long, longReason = law.join(law.empty(), string.rep("a", 17))
			expect(long):toBeNil()
			expect(longReason):toBe("member_invalid")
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
			expect(reason):toBe("not_member")
		end)

		it("sets a ready flag once and refuses a stranger", function()
			local state = seated({ "player-1", "player-2" })
			local ready = law.setReady(state, "player-2", true)
			assert(ready ~= nil)
			expect(ready.ready["player-2"]):toBe(true)
			expect(ready.revision):toBe(state.revision + 1)
			expect(law.setReady(ready, "player-2", true)):toBe(ready)
			local stranger, reason = law.setReady(state, "player-9", true)
			expect(stranger):toBeNil()
			expect(reason):toBe("not_member")
		end)

		it("begins a check only for the host of a lobby at its minimum", function()
			local alone = seated({ "player-1" })
			local early, earlyReason = law.begin(alone, "player-1", "check-1", 100)
			expect(early):toBeNil()
			expect(earlyReason):toBe("below_minimum")
			local state = seated({ "player-1", "player-2" })
			local guest, guestReason = law.begin(state, "player-2", "check-1", 100)
			expect(guest):toBeNil()
			expect(guestReason):toBe("not_host")
			local stranger, strangerReason = law.begin(state, "player-9", "check-1", 100)
			expect(stranger):toBeNil()
			expect(strangerReason):toBe("not_member")
			local blank, blankReason = law.begin(state, "player-1", "", 100)
			expect(blank):toBeNil()
			expect(blankReason):toBe("check_invalid")
			local open = law.begin(state, "player-1", "check-1", 100)
			assert(open ~= nil)
			expect(open.check):toEqual({ id = "check-1", deadline = 130, accepted = { ["player-1"] = true } })
			expect(open.ready["player-1"]):toBe(true)
			local again, againReason = law.begin(open, "player-1", "check-2", 101)
			expect(again):toBeNil()
			expect(againReason):toBe("check_open")
			local late, lateReason = law.join(open, "player-3")
			expect(late):toBeNil()
			expect(lateReason):toBe("check_open")
		end)

		it("launches exactly once when every member has accepted", function()
			local open = checking({ "player-1", "player-2", "player-3" }, "check-1", 100)
			local waiting = answered(open, "player-2", "check-1", true, 105)
			expect(waiting.outcome):toEqual({
				status = "waiting",
				checkId = "check-1",
				deadline = 130,
				pending = { "player-3" },
			})
			expect(answered(waiting.state, "player-2", "check-1", true, 106).state):toBe(waiting.state)
			expect(law.settle(waiting.state, 106).outcome):toEqual(waiting.outcome)
			local launched = answered(waiting.state, "player-3", "check-1", true, 110)
			local expected = {
				status = "launched",
				launch = {
					checkId = "check-1",
					at = 110,
					roster = { "player-1", "player-2", "player-3" },
					teams = { { "player-1", "player-3" }, { "player-2" } },
				},
			}
			expect(launched.outcome):toEqual(expected)
			expect(launched.state.check):toBeNil()
			expect(launched.state.revision):toBe(waiting.state.revision + 1)
			local replay = answered(launched.state, "player-3", "check-1", true, 500)
			expect(replay.state):toBe(launched.state)
			expect(replay.outcome):toEqual(expected)
			local settled = law.settle(launched.state, 900)
			expect(settled.state):toBe(launched.state)
			expect(settled.outcome):toEqual(expected)
			local reused, reason = law.begin(launched.state, "player-1", "check-1", 900)
			expect(reused):toBeNil()
			expect(reason):toBe("check_reused")
			local launch = launched.state.launched
			assert(launch ~= nil)
			expect(table.isfrozen(launch) and table.isfrozen(launch.roster)):toBe(true)
		end)

		it("keeps a launched roster frozen after members leave and a later check opens", function()
			local open = checking({ "player-1", "player-2" }, "check-1", 100)
			local launched = answered(open, "player-2", "check-1", true, 101)
			local left = law.leave(launched.state, "player-2")
			assert(left ~= nil)
			local replay = answered(left, "player-2", "check-1", true, 102)
			expect(replay.outcome.status):toBe("launched")
			local launch = left.launched
			assert(launch ~= nil)
			expect(launch.roster):toEqual({ "player-1", "player-2" })
			expect(table.isfrozen(launch.roster)):toBe(true)
			local joined = law.join(left, "player-3")
			assert(joined ~= nil)
			local second = law.begin(joined, "player-1", "check-2", 200)
			assert(second ~= nil)
			expect(law.settle(second, 201).outcome.status):toBe("waiting")
			local stale, reason = law.respond(second, "player-3", "check-1", true, 201)
			expect(stale):toBeNil()
			expect(reason):toBe("check_stale")
		end)

		it("cancels the check on a decline and names the decliner", function()
			local open = checking({ "player-1", "player-2", "player-3" }, "check-1", 100)
			local declined = answered(open, "player-3", "check-1", false, 104)
			expect(declined.outcome):toEqual({ status = "declined", checkId = "check-1", memberId = "player-3" })
			expect(declined.state.check):toBeNil()
			expect(declined.state.ready):toEqual({
				["player-1"] = true,
				["player-2"] = false,
				["player-3"] = false,
			})
			expect(law.settle(declined.state, 105).outcome):toEqual({ status = "idle" })
			local reopened = law.begin(declined.state, "player-1", "check-1", 106)
			assert(reopened ~= nil)
			expect(reopened.check):toEqual({ id = "check-1", deadline = 136, accepted = { ["player-1"] = true } })
		end)

		it("expires exactly at the deadline, naming the idle members and clearing their ready flags", function()
			local open = checking({ "player-1", "player-2", "player-3" }, "check-1", 100)
			local marked = law.setReady(open, "player-3", true)
			assert(marked ~= nil)
			local step = answered(marked, "player-2", "check-1", true, 129.5)
			local before = law.settle(step.state, 129.5)
			expect(before.state):toBe(step.state)
			expect(before.outcome.status):toBe("waiting")
			local late, reason = law.respond(step.state, "player-3", "check-1", true, 130)
			expect(late):toBeNil()
			expect(reason):toBe("check_expired")
			local expired = law.settle(step.state, 130)
			expect(expired.outcome):toEqual({ status = "expired", checkId = "check-1", idle = { "player-3" } })
			expect(expired.state.check):toBeNil()
			expect(expired.state.launched):toBeNil()
			expect(expired.state.ready):toEqual({
				["player-1"] = true,
				["player-2"] = true,
				["player-3"] = false,
			})
			expect(law.settle(expired.state, 131).outcome):toEqual({ status = "idle" })
		end)

		it("cancels an open check when a member leaves and refuses answers to it", function()
			local open = checking({ "player-1", "player-2", "player-3" }, "check-1", 100)
			local step = answered(open, "player-2", "check-1", true, 101)
			local left = law.leave(step.state, "player-1")
			assert(left ~= nil)
			expect(left.check):toBeNil()
			expect(left.host):toBe("player-2")
			expect(left.ready):toEqual({ ["player-2"] = true, ["player-3"] = false })
			local stale, reason = law.respond(left, "player-3", "check-1", true, 102)
			expect(stale):toBeNil()
			expect(reason):toBe("check_stale")
			local gone, goneReason = law.respond(left, "player-1", "check-1", true, 102)
			expect(gone):toBeNil()
			expect(goneReason):toBe("not_member")
		end)

		it("refuses an answer that names another check", function()
			local open = checking({ "player-1", "player-2" }, "check-2", 100)
			local stale, reason = law.respond(open, "player-2", "check-1", true, 101)
			expect(stale):toBeNil()
			expect(reason):toBe("check_stale")
			local idle, idleReason = law.respond(seated({ "player-1" }), "player-1", "check-1", true, 101)
			expect(idle):toBeNil()
			expect(idleReason):toBe("check_stale")
		end)

		it("assigns teams in join order, balanced within one member, the same way every time", function()
			local function teamsOf(rules: Lobby.API, ids: { string }): { { string } }?
				local state = rules.empty()
				for _, id in ids do
					local joined = rules.join(state, id)
					assert(joined ~= nil)
					state = joined
				end
				local open = rules.begin(state, ids[1], "check-1", 0)
				assert(open ~= nil)
				for index = 2, #ids do
					local step = rules.respond(open, ids[index], "check-1", true, 1)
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
			local solo = none.begin(seated({ "player-1" }), "player-1", "check-1", 0)
			assert(solo ~= nil)
			expect(none.settle(solo, 0).outcome.status):toBe("launched")
		end)

		it("copies stored state into fresh tables", function()
			local open = checking({ "player-1", "player-2", "player-3" }, "check-1", 100)
			local copied = law.copy(open)
			assert(copied ~= nil)
			expect(copied):toEqual(open)
			expect(copied ~= open and copied.members ~= open.members and copied.check ~= open.check):toBe(true)
			local first = answered(open, "player-2", "check-1", true, 101)
			local launched = answered(first.state, "player-3", "check-1", true, 102)
			local stored = law.copy(launched.state)
			assert(stored ~= nil)
			expect(stored):toEqual(launched.state)
			expect(answered(stored, "player-2", "check-1", true, 300).outcome):toEqual(launched.outcome)
			expect(law.copy(law.empty())):toEqual(law.empty())
		end)

		it("refuses malformed stored state", function()
			local function broken(change: (raw: { [string]: unknown }) -> ()): Lobby.State?
				local open = checking({ "player-1", "player-2", "player-3" }, "check-1", 100)
				local first = answered(open, "player-2", "check-1", true, 101)
				local launched = answered(first.state, "player-3", "check-1", true, 102)
				local reopened = law.begin(launched.state, "player-1", "check-2", 200)
				assert(reopened ~= nil)
				local launch = reopened.launched
				local check = reopened.check
				assert(launch ~= nil and check ~= nil)
				local raw: { [string]: unknown } = {
					members = table.clone(reopened.members),
					ready = table.clone(reopened.ready),
					host = reopened.host,
					revision = reopened.revision,
					check = { id = check.id, deadline = check.deadline, accepted = table.clone(check.accepted) },
					launched = {
						checkId = launch.checkId,
						at = launch.at,
						roster = table.clone(launch.roster),
						teams = { { "player-1", "player-3" }, { "player-2" } },
					},
				}
				change(raw)
				return law.copy(raw)
			end
			expect(broken(function() end) ~= nil):toBe(true)
			expect(law.copy(nil)):toBeNil()
			expect(law.copy("lobby")):toBeNil()
			expect(law.copy({ members = {}, ready = {} })):toBeNil()
			expect(broken(function(raw)
				raw.extra = true
			end)):toBeNil()
			expect(broken(function(raw)
				raw.members = { "player-1", "player-1", "player-3" }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.members = { "player-1", "player-2", "player-3", "player-4", "player-5" }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.members = { "player-1", 2, "player-3" }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.host = "player-2"
			end)):toBeNil()
			expect(broken(function(raw)
				raw.ready = { ["player-1"] = true, ["player-2"] = true }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.ready = { ["player-1"] = true, ["player-2"] = true, ["player-3"] = 1 }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.ready = { ["player-1"] = true, ["player-2"] = true, ["player-9"] = true }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.revision = -1
			end)):toBeNil()
			expect(broken(function(raw)
				raw.revision = 1.5
			end)):toBeNil()
			expect(broken(function(raw)
				raw.check = { id = "check-2", deadline = math.nan, accepted = {} }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.check = { id = "check-2", deadline = 230, accepted = { ["player-9"] = true } }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.check = { id = "check-2", deadline = 230, accepted = { ["player-1"] = false } }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.check = { id = "check-1", deadline = 230, accepted = {} }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.members = { "player-1" }
				raw.ready = { ["player-1"] = true }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.launched =
					{ checkId = "check-1", at = 102, roster = { "player-1", "player-2", "player-3" }, teams = nil }
			end)):toBeNil()
			expect(broken(function(raw)
				raw.launched = {
					checkId = "check-1",
					at = 102,
					roster = { "player-1", "player-2", "player-3" },
					teams = { { "player-1", "player-2" }, { "player-3" } },
				}
			end)):toBeNil()
			expect(broken(function(raw)
				raw.launched =
					{ checkId = "check-1", at = 102, roster = { "player-1" }, teams = { { "player-1" }, {} } }
			end)):toBeNil()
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
			expect(function()
				law.settle(law.empty(), math.nan)
			end):toThrowMatching("invalid time")
			expect(function()
				law.begin(seated({ "player-1", "player-2" }), "player-1", "check-1", math.huge)
			end):toThrowMatching("invalid time")
		end)

		it("leaves borrowed state untouched by every operation", function()
			local frozen = Value.freezeDeep
			local state = frozen(seated({ "player-1", "player-2", "player-3" }))
			expect(law.join(state, "player-4") ~= nil):toBe(true)
			expect(law.leave(state, "player-1") ~= nil):toBe(true)
			expect(law.setReady(state, "player-2", true) ~= nil):toBe(true)
			local open = law.begin(state, "player-1", "check-1", 100)
			assert(open ~= nil)
			expect(state):toEqual(seated({ "player-1", "player-2", "player-3" }))
			local borrowed = frozen(open)
			local snapshot = law.copy(borrowed)
			expect(law.leave(borrowed, "player-2") ~= nil):toBe(true)
			expect(answered(borrowed, "player-2", "check-1", false, 101).outcome.status):toBe("declined")
			expect(law.settle(borrowed, 130).outcome.status):toBe("expired")
			local step = answered(borrowed, "player-2", "check-1", true, 101)
			local last = answered(frozen(step.state), "player-3", "check-1", true, 102)
			expect(last.outcome.status):toBe("launched")
			expect(borrowed):toEqual(snapshot)
		end)
	end)
end
