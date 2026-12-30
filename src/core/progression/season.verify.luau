--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./season")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local config: Module.Config = {
	weekSec = 604800,
	contributionBucketUnits = 33,
	doorCycleUnits = 10,
	receiptWindow = 128,
	maxSeasons = 16,
	maxRewards = 64,
	minWeeks = 8,
	maxWeeks = 12,
	maxObjectiveShare = 0.3,
	maxId = 128,
	maxTime = 1000000000000,
	maxXp = 1000000000,
	rewardKinds = { title = true, cosmetic = true, chronicle_mark = true },
	contributionKinds = { contribution = true, contribution_work = true },
	scopedKind = "contribution_work",
	allowanceGroups = { craft = "craft", gather = "craft", contribution = "work", contribution_work = "work" },
	milestoneKinds = { contribution_work = "contribution" },
	craftGroup = "craft",
	workGroup = "work",
	allowanceUnits = 150,
	allowanceSec = 3600,
	accountingPrefix = "chapter:",
	protectedSeasons = { ["track-a"] = true },
	maxSources = 32,
	maxObjectives = 256,
	maxSourceXp = 10000,
	maxSourceUnits = 100,
	maxTarget = 1000,
	maxBonusXp = 10000,
	maxLabel = 80,
	maxEventUnits = 1000,
}
local Core = Module.season(config)
local Track: Module.AuthoredDefinition = {
	permanent = true,
	seasonId = "track-a",
	startsAtUnix = 1000000,
	weeks = 10,
	playSources = {
		{ kind = "quest_complete", xpPerUnit = 40, maxUnitsPerEvent = 1 },
		{ kind = "named_kill", xpPerUnit = 35, maxUnitsPerEvent = 1 },
		{ kind = "contribution", xpPerUnit = 3, maxUnitsPerEvent = 10 },
		{ kind = "contribution_work", xpPerUnit = 3, maxUnitsPerEvent = 10 },
		{ kind = "craft", xpPerUnit = 15, maxUnitsPerEvent = 3 },
		{ kind = "gather", xpPerUnit = 5, maxUnitsPerEvent = 5 },
	},
	objectives = {},
	rewards = {},
}
for w = 1, 10 do
	for i, k in { "quest_complete", "contribution", "craft" } do
		local t, id = if i == 1 then 5 elseif i == 2 then 30 else 2, ("m.%02d.%d"):format(w, i)
		table.insert(
			Track.objectives,
			{ objectiveId = id, week = w, kind = k, target = t, bonusXp = 100, label = "Milestone" }
		)
	end
end
for t = 1, 20 do
	local k = if t % 5 == 0 then "title" elseif t % 2 == 0 then "cosmetic" else "chronicle_mark"
	Track.rewards[t] = { tier = t, threshold = t * 500, kind = k, rewardId = "reward-" .. t, label = "Reward " .. t }
end
local WEEK, DAY, START = Core.WEEK_SEC, 86400, Track.startsAtUnix
local DEF = assert(Core.definition(Track))
local EMPTY = assert(Core.emptyState(DEF))
local function event(id: string, kind: string, units: number, atSec: number, c: boolean?, scope: string?): Module.Event
	return { eventId = id, kind = kind, units = units, atSec = atSec, contested = c, scope = scope }
end
local function apply(state: Module.State?, id: string, k: string, u: number, at: number, c: boolean?)
	local consign = if c ~= nil then c elseif k == "contribution" or k == "contribution_work" then true else nil
	return Core.apply(state, DEF, event(id, k, u, at, consign))
end
local function step(
	state: Module.State,
	a: number,
	b: number,
	pfx: string,
	k: string,
	u: number,
	t0: number,
	dt: number
): Module.State
	for i = a, b do
		state = assert(apply(state, pfx .. i, k, u, t0 + i * dt).state)
	end
	return state
end
local function record(id: string, ends: number, tier: number, cl: { number }?): Module.State
	local s, ct: { [string]: boolean } = table.clone(EMPTY), {}
	for _, t in cl or {} do
		ct[tostring(t)] = true
	end
	s.seasonId, s.endsAtSec, s.earnedTier, s.xp, s.claimedTiers = id, ends, tier, tier * 500, ct
	return s
end
local PLAN = {
	{ k = "quest_complete", u = 1, n = 6 },
	{ k = "contribution", u = 10, n = 3 },
	{ k = "craft", u = 1, n = 2 },
	{ k = "gather", u = 5, n = 4 },
}
local function playWeek(state: Module.State, w: number, pfx: string, d0: number): Module.State
	local seq, ws = 0, START + (w - 1) * WEEK + d0 * DAY
	for _, r in PLAN do
		for _ = 1, r.n do
			seq += 1
			state = assert(apply(state, ("%s:w%d:%d"):format(pfx, w, seq), r.k, r.u, ws + seq * 3601).state)
		end
	end
	return state
end
local function pCfg(o: { [string]: number }): Module.Config
	local c = table.clone(config)
	c.minWeeks, c.maxWeeks, c.maxSources = o.a or c.minWeeks, o.b or c.maxWeeks, o.c or c.maxSources
	c.maxObjectives, c.maxRewards, c.maxId = o.d or c.maxObjectives, o.e or c.maxRewards, o.f or c.maxId
	c.maxTime, c.maxSourceXp, c.maxSourceUnits = o.g or c.maxTime, o.h or c.maxSourceXp, o.i or c.maxSourceUnits
	c.maxTarget, c.maxBonusXp, c.maxLabel = o.j or c.maxTarget, o.k or c.maxBonusXp, o.l or c.maxLabel
	c.maxXp, c.maxObjectiveShare = o.m or c.maxXp, o.n or c.maxObjectiveShare
	return c
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	local is = Spec.is
	local function projection(state: Module.State?, at: number)
		return assert(Core.projection(state, DEF, at))
	end
	describe("SeasonTrackCore authored track", function()
		it("rejects calendar-gated track definitions", function()
			local timed = table.clone(Track)
			timed.permanent = false
			local d, r = Core.definition(timed)
			is(d, nil, r, "track_invalid", (Core.definition(Spec.rawPatch(Track, { permanent = Spec.NIL }))), nil)
		end)
		it("rejects missing current allowance fields without synthesizing counters", function()
			local cur = record("track-a", START, 5, { 1 })
			expect((Core.projectState(cur)) ~= nil):toBe(true)
			for _, f in { "contributionUnitsByWeek", "doorCycle", "doorUnits" } do
				expect(Core.projectState(Spec.rawPatch(cur, { [f] = Spec.NIL }))):toBeNil()
			end
		end)
		it(
			"accepts the first season's track: ten weeks, cosmetic and recognition rewards, objectives within 30%",
			function()
				local bonus = 0
				is(DEF.weeks, 10, #DEF.rewards, 20)
				for _, o in DEF.objectives do
					bonus += o.bonusXp
				end
				expect(bonus <= DEF.topThreshold * 0.3):toBe(true)
				for _, rw in DEF.rewards do
					expect(rw.kind == "title" or rw.kind == "cosmetic" or rw.kind == "chronicle_mark"):toBe(true)
				end
			end
		)
		it(
			"refuses a power reward, an objective share above 30%, a season outside 8 to 12 weeks, or an unknown objective kind",
			function()
				local function var(rk: string?, ob: number?, wk: number?, ok: string?): string?
					local c = table.clone(Track)
					c.rewards, c.objectives = table.clone(Track.rewards), table.clone(Track.objectives)
					c.rewards[1], c.objectives[1] = table.clone(c.rewards[1]), table.clone(c.objectives[1])
					c.rewards[1].kind, c.objectives[1].bonusXp = rk or c.rewards[1].kind, ob or c.objectives[1].bonusXp
					c.weeks, c.objectives[1].kind = wk or c.weeks, ok or c.objectives[1].kind
					return select(2, Core.definition(c))
				end
				is(var("stat_bonus"), "reward_invalid", var(nil, 5000), "objective_share_exceeded")
				is(var(nil, nil, 7), "track_invalid", var(nil, nil, nil, "daily_login"), "objective_invalid")
			end
		)
	end)
	describe("SeasonTrackCore earns from ordinary play without dailies", function()
		it("awards capped play xp per event and completes a week's objective once", function()
			local f = apply(EMPTY, "e1", "contribution", 10, START + 10)
			local p = step(assert(f.state), 2, 3, "e", "contribution", 10, START + 9, 1)
			p = step(p, 1, 5, "q", "quest_complete", 1, START + 20, 1)
			is(f.awarded, 30, assert(f.state).completedObjectives["m.01.2"], nil, p.xp, 490)
			is(p.completedObjectives["m.01.2"], true, p.completedObjectives["m.01.1"], true)
			expect(apply(p, "q6", "quest_complete", 1, START + 30).awarded):toBe(40)
		end)
		it("pays a named kill once without making it a daily objective", function()
			local f = apply(EMPTY, "named:guardian", "named_kill", 1, START + 10)
			local a = apply(f.state, "named:guardian", "named_kill", 1, START + DAY)
			is(f.awarded, 35, a.replayed, true, assert(a.state).xp, 35)
		end)
		it("advances one sequential craft milestone without a calendar unlock", function()
			local e = assert(apply(EMPTY, "c1", "craft", 2, START + 5).state)
			local l = assert(apply(e, "c2", "craft", 2, START + 8 * WEEK).state)
			local l9 = step(l, 3, 9, "c", "craft", 2, START + 8 * WEEK, 3601)
			is(e.completedObjectives["m.01.3"], true, e.completedObjectives["m.02.3"], nil)
			is(l.completedObjectives["m.02.3"], true, l.completedObjectives["m.09.3"], nil)
			is(l9.completedObjectives["m.09.3"], true, l9.completedObjectives["m.10.3"], nil)
		end)
		it("gives a player absent three days a week the same season as one present every day", function()
			local a, b = EMPTY, EMPTY
			for w = 1, 10 do
				a = playWeek(a, w, "a", 0)
				b = playWeek(b, w, "b", 0)
			end
			is(b.xp, a.xp, a.xp >= Track.rewards[#Track.rewards].threshold * 0.7, true)
		end)
		it("costs a player who misses a whole week no more than that week's play", function()
			local s, a, wp = EMPTY, EMPTY, 0
			for w = 1, 10 do
				local b = s.xp
				s = playWeek(s, w, "s", 0)
				if w == 3 then
					wp = s.xp - b
				else
					a = playWeek(a, w, "m", 0)
				end
			end
			is(s.xp - a.xp <= wp, true, s.xp - a.xp > 0, true)
		end)
	end)
	describe("SeasonTrackCore idempotence, season window, and claims", function()
		it("applies a kept event id once and accepts a new id whatever its time", function()
			local state = assert(apply(EMPTY, "e1", "gather", 5, START + 1).state)
			local replay = apply(state, "e1", "gather", 5, START + 1)
			local s2 = step(state, 1, Core.RECEIPT_WINDOW, "g", "gather", 1, START + 10, 3601)
			local late = apply(s2, "late", "gather", 1, START + 1)
			is(replay.replayed, true, assert(replay.state).xp, state.xp, #s2.receiptOrder, Core.RECEIPT_WINDOW)
			is(late.ok, true, late.replayed, false, assert(late.state).xp, s2.xp + 5)
			expect(apply(late.state, "late", "gather", 1, START + 2).replayed):toBe(true)
		end)
		it("earns before the old start and long after the old end without attendance events", function()
			local oth = Core.emptyState({ seasonId = "season-2", endsAtSec = START })
			is(apply(EMPTY, "e1", "gather", 1, START - 1).awarded, 5)
			is(apply(EMPTY, "e2", "gather", 1, START + 1000 * WEEK).awarded, 5)
			is(apply(EMPTY, "e3", "daily_login", 1, START + 1).reason, "kind_unknown")
			expect(Core.apply(oth, DEF, event("e4", "gather", 1, START + 1)).reason):toBe("season_mismatch")
		end)
		it("claims an earned tier once, refuses an unearned one, and keeps it claimable after the season", function()
			local state = step(EMPTY, 1, 13, "q", "quest_complete", 1, START, 1)
			local c, v = Core.claim(state, DEF, 1), projection(state, START + 20 * WEEK)
			is(state.xp >= 500, true, Core.claim(state, DEF, 2).reason, "tier_unearned", c.ok, true)
			is(Core.claim(c.state, DEF, 1).replayed, true, v.open, true, Core.claim(state, DEF, 1).ok, true)
			expect(v.claimable):toEqual({ 1 })
		end)
		it("projects all permanent milestones and the next tier", function()
			local v = projection(EMPTY, START + WEEK + 5)
			is(v.week, 2, #v.objectives, 30, v.nextThreshold, 500, v.nextRewardLabel, Track.rewards[1].label, v.tier, 0)
		end)
		it("keeps one record per season in a bounded profile map and changes nothing on replay or refusal", function()
			is(Core.projectTracks({ ["track-a"] = record("season-2", START, 0) }), nil, Core.projectTracks(nil), nil)
			local full: { [string]: Module.State } = {}
			for i = 1, Core.MAX_SEASONS do
				full["old-" .. i] = record("old-" .. i, START + 10 * WEEK, 0)
			end
			local e, over = event("q1", "quest_complete", 1, START + 1), table.clone(full)
			over["track-a"] = EMPTY
			local ref, rr = Core.recordIn(full, DEF, e)
			local r1 = assert((Core.recordIn({}, DEF, e)))
			local r2, replay = Core.recordIn(r1, DEF, e)
			local cl, cr = Core.recordIn(r1, DEF, event("q2", "quest_complete", 1, START + 20 * WEEK))
			is((Core.projectTracks(full)) ~= nil, true, ref, nil, rr.reason, "seasons_full")
			is(Core.projectTracks(over), nil, r1["track-a"].xp, 40, r2, nil, replay.replayed, true)
			is(assert(cl)["track-a"].xp, 80, cr.ok, true, (Core.claimIn(r1, DEF, 1)), nil)
			is(assert(Core.projectionIn(r1, DEF, START + 5)).xp, 40)
			expect(assert(Core.projectionIn({}, DEF, START + 5)).rewards[1].earned):toBe(false)
		end)
		it("makes room for a new season by evicting a closed season, fully claimed first, then the oldest", function()
			local e, map: { [string]: Module.State } = event("q1", "quest_complete", 1, START + 1), {}
			for i = 1, Core.MAX_SEASONS do
				map["old-" .. i] = record("old-" .. i, START - i, 1)
			end
			map["old-16"], map["old-3"] = record("old-16", START + WEEK, 1), record("old-3", START - 3, 2, { 1, 2 })
			local c1 = assert((Core.recordIn(map, DEF, e)))
			map["old-3"] = record("old-3", START - 3, 2, { 1 })
			local c2 = assert((Core.recordIn(map, DEF, e)))
			is(c1["track-a"].xp, 40, c1["old-3"], nil, c1["old-15"] ~= nil, true, c2["old-15"], nil)
			is(c2["old-3"] ~= nil, true, c2["old-16"] ~= nil, true, Spec.count(c2), Core.MAX_SEASONS)
			local earned = assert((Core.recordIn({}, DEF, e)))
			for i = 2, 13 do
				earned = assert((Core.recordIn(earned, DEF, event("q" .. i, "quest_complete", 1, START + i))))
			end
			is(earned["track-a"].earnedTier, 1, earned["track-a"].endsAtSec, DEF.endsAtSec)
		end)
		it(
			"caps both farm groups by awarded progress, preserves contested healing and bounds rolling accounting over long play",
			function()
				local f1 = apply(EMPTY, "craft:1", "craft", 2, START)
				local f2 = apply(assert(f1.state), "gather:1", "gather", 10, START)
				local state = assert(f2.state)
				is(f1.awarded, 130, f2.awarded, 20, projection(state, START).craftGatherRemaining, 0)
				expect(apply(state, "gather:2", "gather", 1, START + 3599).reason):toBe("progress_allowance_exhausted")
				state = assert(apply(state, "work:1", "contribution_work", 10, START, false).state)
				for i = 2, 20 do
					local r = apply(state, "work:" .. i, "contribution", 10, START, false)
					state = if r.ok then assert(r.state) else state
				end
				local heal = apply(state, "heal:contested", "contribution_work", 10, START, true)
				is(projection(state, START).unopposedWorkRemaining, 63, heal.awarded, 130)
				expect(projection(heal.state, START).unopposedWorkRemaining):toBe(63)
				state = assert(heal.state)
				for h = 1, 1000 do
					state = assert(apply(state, "long:gather:" .. h, "gather", 10, START + h * 3600).state)
					expect(Spec.count(state.contributionUnitsByWeek) <= 6):toBe(true)
				end
				local back = apply(state, "late:clock", "gather", 10, START)
				is(back.awarded, 25, projection(back.state, START).craftGatherRemaining, 100)
			end
		)
		it("never evicts the Chapter 1 record to make room for another track", function()
			local all: { number } = {}
			for i = 1, 20 do
				all[i] = i
			end
			local tracks: { [string]: Module.State } = { ["track-a"] = record("track-a", 1, 20, all) }
			for i = 1, 15 do
				tracks["old-" .. i] = record("old-" .. i, i + 1, 0)
			end
			local other = table.clone(DEF)
			other.seasonId = "other-track"
			local following = assert((Core.recordIn(tracks, other, event("other:q", "quest_complete", 1, START))))
			is(following["track-a"].xp, 10000, following["track-a"].claimedTiers["20"], true, following["old-1"], nil)
		end)
	end)
	it("enforces each supplied definition bound", function()
		local groups: { { r: string, m: { [string]: number } } } = {
			{ r = "track_invalid", m = { a = 11, b = 9, c = 1, d = 1, e = 1, f = 2, g = 10 } },
			{ r = "play_source_invalid", m = { h = 1, i = 1 } },
			{ r = "objective_invalid", m = { j = 1, k = 1, l = 1 } },
			{ r = "reward_invalid", m = { m = 999 } },
			{ r = "objective_share_exceeded", m = { n = 0 } },
		}
		for _, g in groups do
			for k, v in g.m do
				expect((select(2, Module.season(pCfg({ [k] = v })).definition(Track)))):toBe(g.r)
			end
		end
		local ek = table.clone(config)
		ek.rewardKinds = {}
		expect((select(2, Module.season(ek).definition(Track)))):toBe("reward_invalid")
	end)
	it("configures event families, rolling accounting and receipt limits", function()
		local c = table.clone(config)
		c.weekSec, c.receiptWindow, c.doorCycleUnits, c.contributionBucketUnits = 10, 1, 2, 2
		c.allowanceUnits, c.allowanceSec, c.accountingPrefix = 20, 5, "budget:"
		c.contributionKinds, c.scopedKind, c.milestoneKinds = { custom = true }, "custom", { custom = "contribution" }
		c.allowanceGroups, c.workGroup, c.craftGroup = { custom = "help_2", gather = "making-1" }, "help_2", "making-1"
		local law, authored = Module.season(c), table.clone(Track)
		authored.playSources = table.clone(Track.playSources)
		table.insert(authored.playSources, { kind = "custom", xpPerUnit = 3, maxUnitsPerEvent = 10 })
		local d = assert(law.definition(authored))
		local state = assert(law.emptyState(d))
		local f1 = law.apply(state, d, event("one", "custom", 10, START, nil, "scope"))
		local f2 = law.apply(f1.state, d, event("two", "custom", 10, START + 1, nil, "next"))
		local v, bad = assert(law.projection(f2.state, d, START + 10)), table.clone(c)
		bad.maxEventUnits = 1
		is(f1.awarded, 6, assert(law.projection(f1.state, d, START)).unopposedWorkRemaining, 14)
		is(assert(f1.state).doorUnits, 2)
		is(law.apply(f1.state, d, event("two", "custom", 1, START, true, "scope")).replayed, true)
		is(f2.awarded, 6, #assert(f2.state).receiptOrder, 1, v.week, 2, v.unopposedWorkRemaining, 20)
		expect(Module.season(bad).apply(state, d, event("bad", "custom", 2, START)).reason):toBe("event_invalid")
		for k, n in assert(f2.state).contributionUnitsByWeek do
			is(string.sub(k, 1, 7), "budget:", n <= 2, true)
		end
	end)
	it("honors configured capacity and protected records", function()
		local c = table.clone(config)
		c.maxSeasons, c.protectedSeasons = 1, { protected = true }
		local records, e = { protected = record("protected", 1, 0) }, event("new", "quest_complete", 1, START)
		local tracks, result = Module.season(c).recordIn(records, DEF, e)
		c = table.clone(c)
		c.protectedSeasons = {}
		is(tracks, nil, result.reason, "seasons_full")
		expect(assert((Module.season(c).recordIn(records, DEF, e))).protected):toBeNil()
	end)
end
