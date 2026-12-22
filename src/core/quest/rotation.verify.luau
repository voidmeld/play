--!strict

local Bdd = require("@verify/src/bdd")
local Rotation = require("./rotation")
local Verify = require("@verify/src/core")

local DAY = 86400
local WEEK = 604800
local OFFSET = 3600
local PERIOD_LIMIT = 9007199254740990
local GOLDEN_FIRST = -2
local GOLDEN: { [string]: { { string } } } = {
	all = {
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
		{ "all-02", "all-01" },
	},
	delve = {
		{ "delve-08", "delve-07", "delve-10" },
		{ "delve-05", "delve-06", "delve-01" },
		{ "delve-10", "delve-03", "delve-09" },
		{ "delve-06", "delve-07", "delve-04" },
		{ "delve-02", "delve-01", "delve-08" },
		{ "delve-05", "delve-10", "delve-03" },
		{ "delve-02", "delve-09", "delve-04" },
		{ "delve-07", "delve-01", "delve-06" },
		{ "delve-05", "delve-03", "delve-08" },
		{ "delve-10", "delve-09", "delve-04" },
		{ "delve-02", "delve-05", "delve-03" },
		{ "delve-08", "delve-01", "delve-10" },
	},
	gather = {
		{ "gather-03", "gather-01" },
		{ "gather-02", "gather-05" },
		{ "gather-04", "gather-03" },
		{ "gather-01", "gather-02" },
		{ "gather-05", "gather-04" },
		{ "gather-03", "gather-01" },
		{ "gather-02", "gather-05" },
		{ "gather-04", "gather-03" },
		{ "gather-01", "gather-02" },
		{ "gather-05", "gather-04" },
		{ "gather-03", "gather-01" },
		{ "gather-02", "gather-05" },
	},
	hunt = {
		{ "hunt-05", "hunt-07", "hunt-03" },
		{ "hunt-01", "hunt-06", "hunt-02" },
		{ "hunt-03", "hunt-08", "hunt-05" },
		{ "hunt-01", "hunt-06", "hunt-04" },
		{ "hunt-02", "hunt-07", "hunt-09" },
		{ "hunt-03", "hunt-05", "hunt-08" },
		{ "hunt-09", "hunt-01", "hunt-02" },
		{ "hunt-07", "hunt-04", "hunt-06" },
		{ "hunt-08", "hunt-02", "hunt-05" },
		{ "hunt-01", "hunt-09", "hunt-03" },
		{ "hunt-06", "hunt-07", "hunt-04" },
		{ "hunt-05", "hunt-08", "hunt-01" },
	},
	pair = {
		{ "pair-02" },
		{ "pair-01" },
		{ "pair-02" },
		{ "pair-01" },
		{ "pair-02" },
		{ "pair-01" },
		{ "pair-02" },
		{ "pair-01" },
		{ "pair-02" },
		{ "pair-01" },
		{ "pair-02" },
		{ "pair-01" },
	},
	trio = {
		{ "trio-02", "trio-03" },
		{ "trio-01", "trio-02" },
		{ "trio-03", "trio-01" },
		{ "trio-02", "trio-03" },
		{ "trio-01", "trio-02" },
		{ "trio-03", "trio-01" },
		{ "trio-02", "trio-03" },
		{ "trio-01", "trio-02" },
		{ "trio-03", "trio-01" },
		{ "trio-02", "trio-03" },
		{ "trio-01", "trio-02" },
		{ "trio-03", "trio-01" },
	},
}
local GOLDEN_QUESTS = {
	"all-02",
	"all-01",
	"delve-02",
	"delve-09",
	"delve-04",
	"gather-02",
	"gather-05",
	"hunt-09",
	"hunt-01",
	"hunt-02",
	"pair-02",
	"trio-02",
	"trio-03",
}

local function names(prefix: string, count: number): { string }
	local out: { string } = {}
	for index = 1, count do
		table.insert(out, string.format("%s-%02d", prefix, index))
	end
	return out
end

local function config(): Rotation.Config
	return {
		seed = "season-1",
		schedule = { length = WEEK, offset = OFFSET },
		pools = {
			hunt = { quests = names("hunt", 9), count = 3 },
			delve = { quests = names("delve", 10), count = 3 },
			gather = { quests = names("gather", 5), count = 2 },
			pair = { quests = names("pair", 2), count = 1 },
			trio = { quests = names("trio", 3), count = 2 },
			all = { quests = names("all", 2), count = 2 },
		},
		maxQuests = 16,
		cap = 2,
	}
end

local function with(change: (Rotation.Config) -> ()): () -> ()
	return function()
		local changed = config()
		change(changed)
		Rotation.rules(changed)
	end
end

local function scheduled(schedule: Rotation.Schedule): Rotation.Config
	local changed = config()
	changed.schedule = schedule
	return changed
end

local function offered(law: typeof(Rotation.rules(config())), now: number): Rotation.Offers
	local offers = law.offers(now)
	assert(offers ~= nil, "expected offers")
	return offers
end

local function rolled(law: typeof(Rotation.rules(config())), record: Rotation.Record, now: number): Rotation.Roll
	local roll = law.roll(record, now)
	assert(roll ~= nil, "expected a roll")
	return roll
end

local function must(record: Rotation.Record?): Rotation.Record
	assert(record ~= nil, "expected a record")
	return record
end

local function shared(left: { string }, right: { string }): number
	local count = 0
	for _, id in left do
		if table.find(right, id) ~= nil then
			count += 1
		end
	end
	return count
end

local function distinct(list: { string }): boolean
	for index, id in list do
		if table.find(list, id) ~= index then
			return false
		end
	end
	return true
end

local function key(list: { string }): string
	local sorted = table.clone(list)
	table.sort(sorted)
	return table.concat(sorted, " ")
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("quest rotation", function()
		it("hashes with exact integers, the same on every call", function()
			local first = Rotation.pick("season-1", "hunt", 7, 3)
			expect(first):toBe(Rotation.pick("season-1", "hunt", 7, 3))
			expect(first == math.floor(first) and first >= 0 and first < 4294967296):toBe(true)
			expect(Rotation.pick("", "", 0, 0)):toBe(755990451)
			expect(first):toBe(3777326440)
			expect(Rotation.pick("season-1", "hunt", 7, 4) ~= first):toBe(true)
			expect(Rotation.pick("season-1", "hunt", 8, 3) ~= first):toBe(true)
			expect(Rotation.pick("season-2", "hunt", 7, 3) ~= first):toBe(true)
			expect(Rotation.pick("season-1", "gather", 7, 3) ~= first):toBe(true)
			expect(Rotation.pick("season-1", "hunt", -9007199254740990, 3) >= 0):toBe(true)
		end)

		it("offers the configured count from each pool for the period holding now", function()
			local law = Rotation.rules(config())
			local offers = offered(law, OFFSET + WEEK * 4 + 50)
			expect(offers.period):toBe(4)
			expect(offers.periodStart):toBe(OFFSET + WEEK * 4)
			expect(offers.resetsAt):toBe(OFFSET + WEEK * 5)
			expect(#offers.pools.hunt):toBe(3)
			expect(#offers.pools.delve):toBe(3)
			expect(#offers.pools.gather):toBe(2)
			expect(#offers.pools.pair):toBe(1)
			expect(#offers.quests):toBe(13)
			expect(distinct(offers.quests)):toBe(true)
			for _, id in offers.pools.hunt do
				expect(string.sub(id, 1, 5)):toBe("hunt-")
			end
		end)

		it("keeps the golden offers of a fixed seed, pool by pool and period by period", function()
			local law = Rotation.rules(config())
			for poolId, hands in GOLDEN do
				expect(#hands >= 8):toBe(true)
				for position, hand in hands do
					local period = GOLDEN_FIRST + position - 1
					local offers = offered(law, OFFSET + WEEK * period + 9)
					expect(offers.period):toBe(period)
					expect(offers.pools[poolId]):toEqual(hand)
				end
			end
			expect(offered(law, OFFSET + WEEK * 4).quests):toEqual(GOLDEN_QUESTS)
		end)

		it("gives the same offers for the same inputs on separately built rules", function()
			local first, second = Rotation.rules(config()), Rotation.rules(config())
			local reordered = config()
			reordered.pools.hunt.quests = { "hunt-09", "hunt-03", "hunt-01", "hunt-07", "hunt-05" }
			table.move({ "hunt-02", "hunt-08", "hunt-04", "hunt-06" }, 1, 4, 6, reordered.pools.hunt.quests)
			reordered.pools.trio.quests = { "trio-03", "trio-01", "trio-02" }
			local third = Rotation.rules(reordered)
			for period = -3, 12 do
				local now = OFFSET + WEEK * period + 17
				expect(offered(first, now)):toEqual(offered(second, now))
				expect(offered(first, now)):toEqual(offered(third, now))
				expect(offered(first, now)):toEqual(offered(first, now + WEEK - 18))
			end
		end)

		it("changes the offers with the seed and with the period", function()
			local law = Rotation.rules(config())
			local other = Rotation.rules((function()
				local changed = config()
				changed.seed = "season-2"
				return changed
			end)())
			local seedDiffers, periodDiffers = 0, 0
			for period = 0, 19 do
				local now = OFFSET + WEEK * period
				if shared(offered(law, now).pools.hunt, offered(other, now).pools.hunt) < 3 then
					seedDiffers += 1
				end
				if shared(offered(law, now).pools.hunt, offered(law, now + WEEK).pools.hunt) < 3 then
					periodDiffers += 1
				end
			end
			expect(seedDiffers > 10):toBe(true)
			expect(periodDiffers):toBe(20)
		end)

		it("never repeats a pick in the next period when the pool holds twice the count", function()
			local law = Rotation.rules(config())
			for period = -40, 80 do
				local now = OFFSET + WEEK * period
				local here, after = offered(law, now), offered(law, now + WEEK)
				expect(shared(here.pools.hunt, after.pools.hunt)):toBe(0)
				expect(shared(here.pools.delve, after.pools.delve)):toBe(0)
				expect(shared(here.pools.gather, after.pools.gather)):toBe(0)
				expect(shared(here.pools.pair, after.pools.pair)):toBe(0)
				expect(distinct(here.pools.hunt) and distinct(here.pools.delve)):toBe(true)
			end
		end)

		it("brings every quest of every pool round within two laps of the pool", function()
			local base = config()
			local law = Rotation.rules(base)
			for poolId, pool in base.pools do
				local span = 2 * math.ceil(#pool.quests / pool.count) - 1
				local missed = 0
				for first = -30, 30 do
					local seen: { [string]: boolean } = {}
					for period = first, first + span - 1 do
						for _, id in offered(law, OFFSET + WEEK * period).pools[poolId] do
							seen[id] = true
						end
					end
					for _, id in pool.quests do
						if not seen[id] then
							missed += 1
						end
					end
				end
				expect(missed):toBe(0)
			end
		end)

		it("deals a large pool afresh each lap and turns a small pool through every set it has", function()
			local law = Rotation.rules(config())
			local sets: { [string]: { [string]: boolean } } =
				{ hunt = {}, delve = {}, gather = {}, trio = {}, pair = {} }
			for period = 0, 59 do
				local offers = offered(law, OFFSET + WEEK * period)
				for poolId, seen in sets do
					seen[key(offers.pools[poolId])] = true
				end
			end
			local counts: { [string]: number } = {}
			for poolId, seen in sets do
				counts[poolId] = 0
				for _ in seen do
					counts[poolId] += 1
				end
			end
			expect(counts.hunt > 12):toBe(true)
			expect(counts.delve > 12):toBe(true)
			expect(counts.gather):toBe(5)
			expect(counts.trio):toBe(3)
			expect(counts.pair):toBe(2)
			for lap = 0, 18 do
				local dealt: { [string]: number } = {}
				for period = lap * 3, lap * 3 + 2 do
					for _, id in offered(law, OFFSET + WEEK * period).pools.hunt do
						dealt[id] = (dealt[id] or 0) + 1
					end
				end
				for _, id in names("hunt", 9) do
					expect(dealt[id]):toBe(1)
				end
			end
		end)

		it("repeats as little as a small pool allows and offers a whole pool when asked for all of it", function()
			local law = Rotation.rules(config())
			for period = -4, 20 do
				local now = OFFSET + WEEK * period
				local here, after = offered(law, now), offered(law, now + WEEK)
				expect(#here.pools.trio):toBe(2)
				expect(distinct(here.pools.trio)):toBe(true)
				expect(shared(here.pools.trio, after.pools.trio)):toBe(1)
				expect(shared(here.pools.all, { "all-01", "all-02" })):toBe(2)
			end
		end)

		it("alternates the two halves of a pool that holds exactly twice the count", function()
			local law = Rotation.rules({
				seed = "season-1",
				schedule = { length = WEEK, offset = 0 },
				pools = { half = { quests = names("half", 6), count = 3 } },
				maxQuests = 6,
			})
			for period = -5, 9 do
				local here = offered(law, WEEK * period).pools.half
				local after = offered(law, WEEK * (period + 1)).pools.half
				local again = offered(law, WEEK * (period + 2)).pools.half
				expect(shared(here, after)):toBe(0)
				expect(again):toEqual(here)
			end
		end)

		it("opens the next period exactly at the reset instant", function()
			local law = Rotation.rules(config())
			local last = offered(law, OFFSET + WEEK * 3 - 1)
			local first = offered(law, OFFSET + WEEK * 3)
			expect(last.period):toBe(2)
			expect(last.resetsAt):toBe(OFFSET + WEEK * 3)
			expect(first.period):toBe(3)
			expect(first.periodStart):toBe(OFFSET + WEEK * 3)
			expect(offered(law, 0).period):toBe(-1)
			local absent, reason = law.offers(math.nan)
			expect(absent):toBeNil()
			expect(reason):toBe("clock_invalid")
		end)

		it("numbers a period by the nearest whole count of lengths from the offset", function()
			local law = Rotation.rules(scheduled({ length = 0.1, offset = 0.25 }))
			expect(offered(law, 0.3).period):toBe(0)
			expect(offered(law, 0.4).period):toBe(1)
			expect(offered(law, 0.4).periodStart < 0.4):toBe(true)
			expect(rolled(law, law.empty(), 0.4).record.period):toBe(1)
		end)

		it("follows a calendar with the game's period index and its own pick", function()
			local function calendar(now: number): (number, number)
				local start = math.floor(now / 1000) * 1000
				return start, start + 1000
			end
			local function index(periodStart: number): number
				return periodStart / 1000
			end
			local function first(_seed: string, _poolId: string, _lap: number, _slot: number): number
				return 0
			end
			local base = config()
			base.schedule = { calendar = calendar }
			base.index = index
			local law = Rotation.rules(base)
			expect(offered(law, 4500).period):toBe(4)
			expect(offered(law, 4500).resetsAt):toBe(5000)
			expect(shared(offered(law, 4999).pools.hunt, offered(law, 5000).pools.hunt)):toBe(0)

			base.pick = first
			local fixed = Rotation.rules(base)
			expect(offered(fixed, 4500)):toEqual(offered(fixed, 4900))
			for now = 500, 12500, 1000 do
				expect(shared(offered(fixed, now).pools.hunt, offered(fixed, now + 1000).pools.hunt)):toBe(0)
				expect(shared(offered(fixed, now).pools.delve, offered(fixed, now + 1000).pools.delve)):toBe(0)
			end

			local sound = true
			base.pick = function(_seed: string, _poolId: string, _lap: number, _slot: number): number
				return if sound then 0 else -1
			end
			local broken = Rotation.rules(base)
			sound = false
			for _, now in { 4500, 7500 } do
				local absent, reason = broken.offers(now)
				expect(absent):toBeNil()
				expect(reason):toBe("pick_invalid")
			end

			base.pick = nil
			base.index = function(_periodStart: number): number
				return 0.5
			end
			local _, periodReason = Rotation.rules(base).offers(4500)
			expect(periodReason):toBe("period_invalid")
			local unrolled, rollReason = Rotation.rules(base).roll(Rotation.empty(), 4500)
			expect(unrolled):toBeNil()
			expect(rollReason):toBe("period_invalid")

			base.index = index
			base.schedule = {
				calendar = function(now: number): (number, number)
					return now + 1, now + 2
				end,
			}
			local _, calendarReason = Rotation.rules(base).offers(4500)
			expect(calendarReason):toBe("calendar_invalid")
		end)

		it("deals at the largest period numbers and refuses a number past them", function()
			local function calendar(now: number): (number, number)
				local start = math.floor(now / 1000) * 1000
				return start, start + 1000
			end
			for _, edge in { PERIOD_LIMIT, 2 - PERIOD_LIMIT } do
				local base = config()
				base.schedule = { calendar = calendar }
				base.index = function(periodStart: number): number
					return edge + (periodStart / 1000 - 5)
				end
				local law = Rotation.rules(base)
				local before, last = offered(law, 3500), offered(law, 4500)
				local here = offered(law, 5500)
				expect(here.period):toBe(edge)
				expect(before.period):toBe(edge - 2)
				expect(#here.quests):toBe(13)
				expect(distinct(here.quests) and distinct(last.quests) and distinct(before.quests)):toBe(true)
				expect(shared(here.pools.hunt, last.pools.hunt)):toBe(0)
				expect(shared(here.pools.delve, last.pools.delve)):toBe(0)
				expect(shared(before.pools.hunt, last.pools.hunt)):toBe(0)
				expect(shared(before.pools.delve, last.pools.delve)):toBe(0)
				expect(shared(here.pools.gather, last.pools.gather)):toBe(0)
			end
			local past = config()
			past.schedule = { calendar = calendar }
			past.index = function(periodStart: number): number
				return PERIOD_LIMIT + (periodStart / 1000 - 5)
			end
			local absent, reason = Rotation.rules(past).offers(6500)
			expect(absent):toBeNil()
			expect(reason):toBe("period_invalid")
			past.index = function(periodStart: number): number
				return (periodStart / 1000 - 5) - PERIOD_LIMIT
			end
			local low, lowReason = Rotation.rules(past).offers(4500)
			expect(low):toBeNil()
			expect(lowReason):toBe("period_invalid")
		end)

		it("rolls a record into the current period and reports what lapsed", function()
			local law = Rotation.rules(config())
			local now = OFFSET + WEEK * 4
			local offers = offered(law, now)
			local started = rolled(law, law.empty(), now + 7)
			expect(started.rolled):toBe(true)
			expect(started.lapsed):toEqual({})
			expect(started.abandoned):toEqual({})
			expect(started.record):toEqual({
				period = 4,
				resetsAt = now + WEEK,
				accepted = {},
				completed = {},
				claimed = {},
			})
			expect(started.period):toBe(4)
			expect(started.periodStart):toBe(now)
			expect(started.resetsAt):toBe(now + WEEK)

			local one, two, three = offers.pools.hunt[1], offers.pools.hunt[2], offers.pools.gather[1]
			local record = must(law.accept(started.record, one, now))
			record = must(law.accept(record, two, now))
			record = must(law.accept(record, three, now))
			record = must(law.complete(record, one, now))
			record = must(law.complete(record, two, now))
			record = must(law.claim(record, one, now))
			expect(record):toEqual({
				period = 4,
				resetsAt = now + WEEK,
				accepted = { three },
				completed = { two },
				claimed = { one },
			})

			local same = rolled(law, record, now + WEEK - 1)
			expect(same.rolled):toBe(false)
			expect(same.record):toEqual(record)
			expect(same.record == record):toBe(false)
			expect(same.lapsed):toEqual({})
			expect(same.abandoned):toEqual({})
			expect(same.period):toBe(4)
			expect(same.periodStart):toBe(now)
			expect(same.resetsAt):toBe(now + WEEK)

			local nextRoll = rolled(law, record, now + WEEK)
			expect(nextRoll.rolled):toBe(true)
			expect(nextRoll.lapsed):toEqual({ two })
			expect(nextRoll.abandoned):toEqual({ three })
			expect(nextRoll.record):toEqual({
				period = 5,
				resetsAt = now + WEEK * 2,
				accepted = {},
				completed = {},
				claimed = {},
			})
			expect(nextRoll.period):toBe(5)
			local absent, reason = law.roll(record, math.huge)
			expect(absent):toBeNil()
			expect(reason):toBe("clock_invalid")
		end)

		it("refuses an earlier clock rather than erase a newer record or reopen its claims", function()
			local law = Rotation.rules(config())
			local now = OFFSET + WEEK * 5
			local offers = offered(law, now)
			local one, two = offers.pools.hunt[1], offers.pools.hunt[2]
			local record = rolled(law, law.empty(), now).record
			record = must(law.accept(record, one, now))
			record = must(law.accept(record, two, now))
			record = must(law.complete(record, one, now))
			record = must(law.claim(record, one, now))
			local function refusal(changed: Rotation.Record?, reason: string?): string?
				expect(changed):toBeNil()
				return reason
			end

			for _, early in { now - 1, now - WEEK, OFFSET - WEEK * 40 } do
				local roll, rollReason = law.roll(record, early)
				expect(roll):toBeNil()
				expect(rollReason):toBe("period_ahead")
				expect(refusal(law.accept(record, offered(law, early).pools.hunt[1], early))):toBe("period_ahead")
				expect(refusal(law.complete(record, two, early))):toBe("period_ahead")
				expect(refusal(law.claim(record, one, early))):toBe("period_ahead")
			end

			expect(refusal(law.claim(record, one, now + 9))):toBe("already_claimed")
			expect(refusal(law.accept(record, one, now + 9))):toBe("already_completed")
			local same = rolled(law, record, now)
			expect(same.rolled):toBe(false)
			expect(same.record):toEqual(record)
		end)

		it("keeps a record through a moved reset, so one period's quests are never claimed twice", function()
			local base = Rotation.rules(config())
			local start = OFFSET + WEEK * 5
			local one = offered(base, start).pools.hunt[1]
			local record = rolled(base, base.empty(), start).record
			record = must(base.accept(record, one, start))
			record = must(base.complete(record, one, start))
			record = must(base.claim(record, one, start))
			local function refusal(changed: Rotation.Record?, reason: string?): string?
				expect(changed):toBeNil()
				return reason
			end

			local later = Rotation.rules(scheduled({ length = WEEK, offset = OFFSET + DAY }))
			local held, heldReason = later.roll(record, start + DAY - 1)
			expect(held):toBeNil()
			expect(heldReason):toBe("period_ahead")
			expect(refusal(later.claim(record, one, start + DAY - 1))):toBe("period_ahead")
			for _, now in { start + DAY, start + WEEK - 1, start + WEEK, start + WEEK + DAY - 1 } do
				expect(offered(later, now).period):toBe(5)
				local same = rolled(later, record, now)
				expect(same.rolled):toBe(false)
				expect(same.record):toEqual(record)
				expect(same.periodStart):toBe(start + DAY)
				expect(same.resetsAt):toBe(start + WEEK + DAY)
				expect(refusal(later.claim(record, one, now))):toBe("already_claimed")
				expect(refusal(later.accept(record, one, now))):toBe("already_completed")
			end
			local moved = rolled(later, record, start + WEEK + DAY)
			expect(moved.rolled):toBe(true)
			expect(moved.record.period):toBe(6)

			local earlier = Rotation.rules(scheduled({ length = WEEK, offset = OFFSET - DAY }))
			expect(rolled(earlier, record, start + WEEK - DAY - 1).rolled):toBe(false)
			local short = rolled(earlier, record, start + WEEK - DAY)
			expect(short.rolled):toBe(true)
			expect(short.record):toEqual({
				period = 6,
				resetsAt = start + WEEK * 2 - DAY,
				accepted = {},
				completed = {},
				claimed = {},
			})
		end)

		it("holds a record ahead of a renumbered schedule only until the record's own reset", function()
			local base = Rotation.rules(config())
			local start = OFFSET + WEEK * 5
			local one = offered(base, start).pools.hunt[1]
			local record = must(base.accept(rolled(base, base.empty(), start).record, one, start))
			local doubled = Rotation.rules(scheduled({ length = WEEK * 2, offset = OFFSET }))
			expect(offered(doubled, start).period):toBe(2)
			local held, heldReason = doubled.roll(record, start + WEEK - 1)
			expect(held):toBeNil()
			expect(heldReason):toBe("period_ahead")
			local freed = rolled(doubled, record, start + WEEK)
			expect(freed.rolled):toBe(true)
			expect(freed.abandoned):toEqual({ one })
			expect(freed.record):toEqual({
				period = 3,
				resetsAt = OFFSET + WEEK * 8,
				accepted = {},
				completed = {},
				claimed = {},
			})
			local plain: Rotation.Record = { period = 9, accepted = { one }, completed = {}, claimed = {} }
			expect(rolled(base, plain, start).rolled):toBe(true)
		end)

		it("completes and claims an accepted quest after its pool changes inside the period", function()
			local law = Rotation.rules(config())
			local now = OFFSET + WEEK * 4
			local offers = offered(law, now)
			local one, two, three = offers.pools.hunt[1], offers.pools.hunt[2], offers.pools.hunt[3]
			local record = rolled(law, law.empty(), now).record
			record = must(law.accept(record, one, now))
			record = must(law.accept(record, two, now))
			record = must(law.complete(record, two, now))

			local changed = config()
			changed.pools.hunt = { quests = names("stalk", 9), count = 3 }
			local sound = true
			changed.pick = function(seed: string, poolId: string, lap: number, slot: number): number
				return if sound then Rotation.pick(seed, poolId, lap, slot) else -1
			end
			local edited = Rotation.rules(changed)
			expect(table.find(offered(edited, now).quests, one)):toBeNil()
			local function refusal(next: Rotation.Record?, reason: string?): string?
				expect(next):toBeNil()
				return reason
			end
			expect(refusal(edited.accept(record, three, now))):toBe("not_offered")
			expect(refusal(edited.accept(record, one, now))):toBe("already_accepted")
			expect(refusal(edited.accept(record, two, now))):toBe("already_completed")

			sound = false
			expect(refusal(edited.accept(record, three, now))):toBe("pick_invalid")
			local completed = must(edited.complete(record, one, now))
			local claimed = must(edited.claim(completed, two, now))
			claimed = must(edited.claim(claimed, one, now + WEEK - 1))
			expect(claimed):toEqual({
				period = 4,
				resetsAt = now + WEEK,
				accepted = {},
				completed = {},
				claimed = { two, one },
			})
		end)

		it("refuses a stale period, a quest that is not offered and every repeat", function()
			local law = Rotation.rules(config())
			local now = OFFSET + WEEK * 4
			local offers = offered(law, now)
			local one = offers.pools.hunt[1]
			local outside = ""
			for _, id in names("hunt", 9) do
				if table.find(offers.pools.hunt, id) == nil then
					outside = id
				end
			end
			local function refusal(record: Rotation.Record?, reason: string?): string?
				expect(record):toBeNil()
				return reason
			end

			expect(refusal(law.accept(law.empty(), one, now))):toBe("period_stale")
			expect(refusal(law.complete(law.empty(), one, now))):toBe("period_stale")
			expect(refusal(law.claim(law.empty(), one, now))):toBe("period_stale")
			local record = rolled(law, law.empty(), now).record
			expect(refusal(law.accept(record, one, now + WEEK))):toBe("period_stale")
			expect(refusal(law.accept(record, one, math.nan))):toBe("clock_invalid")
			expect(refusal(law.complete(record, one, math.nan))):toBe("clock_invalid")
			expect(refusal(law.claim(record, one, math.huge))):toBe("clock_invalid")
			expect(refusal(law.accept(record, outside, now))):toBe("not_offered")
			expect(refusal(law.accept(record, "absent", now))):toBe("not_offered")
			expect(refusal(law.complete(record, outside, now))):toBe("not_accepted")
			expect(refusal(law.claim(record, outside, now))):toBe("not_completed")
			expect(refusal(law.complete(record, one, now))):toBe("not_accepted")
			expect(refusal(law.claim(record, one, now))):toBe("not_completed")

			record = must(law.accept(record, one, now))
			expect(refusal(law.accept(record, one, now))):toBe("already_accepted")
			expect(refusal(law.claim(record, one, now))):toBe("not_completed")
			expect(refusal(law.complete(record, one, now + WEEK))):toBe("period_stale")
			record = must(law.complete(record, one, now + WEEK - 1))
			expect(refusal(law.accept(record, one, now))):toBe("already_completed")
			expect(refusal(law.complete(record, one, now))):toBe("already_completed")
			expect(refusal(law.claim(record, one, now + WEEK))):toBe("period_stale")
			record = must(law.claim(record, one, now))
			expect(refusal(law.claim(record, one, now))):toBe("already_claimed")
			expect(refusal(law.complete(record, one, now))):toBe("already_completed")
			expect(refusal(law.accept(record, one, now))):toBe("already_completed")
		end)

		it("caps completions in a period and lifts the cap at the reset", function()
			local law = Rotation.rules(config())
			local now = OFFSET + WEEK * 4
			local offers = offered(law, now)
			local record = rolled(law, law.empty(), now).record
			for _, id in offers.pools.hunt do
				record = must(law.accept(record, id, now))
			end
			record = must(law.complete(record, offers.pools.hunt[1], now))
			record = must(law.claim(record, offers.pools.hunt[1], now))
			record = must(law.complete(record, offers.pools.hunt[2], now))
			local refused, reason = law.complete(record, offers.pools.hunt[3], now)
			expect(refused):toBeNil()
			expect(reason):toBe("cap_reached")

			local later = rolled(law, record, now + WEEK)
			local fresh = offered(law, now + WEEK).pools.hunt[1]
			local reopened = must(law.accept(later.record, fresh, now + WEEK))
			expect(must(law.complete(reopened, fresh, now + WEEK)).completed):toEqual({ fresh })

			local uncapped = Rotation.rules((function()
				local changed = config()
				changed.cap = nil
				return changed
			end)())
			expect(must(uncapped.complete(record, offers.pools.hunt[3], now)).completed):toEqual({
				offers.pools.hunt[2],
				offers.pools.hunt[3],
			})
		end)

		it("copies stored data defensively and refuses malformed records", function()
			local law = Rotation.rules(config())
			local stored = {
				period = 4,
				resetsAt = 90000.5,
				accepted = { "hunt-01" },
				completed = { "hunt-02" },
				claimed = {},
			}
			local record = must(law.copy(stored))
			expect(record):toEqual(stored)
			expect(record ~= stored and table.isfrozen(record) and table.isfrozen(record.accepted)):toBe(true)
			table.insert(stored.accepted, "hunt-03")
			expect(record.accepted):toEqual({ "hunt-01" })
			expect(law.copy({ accepted = {}, completed = {}, claimed = {} })):toEqual(law.empty())
			expect(
				must(law.copy({ period = -PERIOD_LIMIT, resetsAt = -5, accepted = {}, completed = {}, claimed = {} })).period
			):toBe(-PERIOD_LIMIT)

			local function refusal(raw: unknown): string?
				local copied, reason = law.copy(raw)
				expect(copied):toBeNil()
				return reason
			end
			local function stamped(period: unknown, resetsAt: unknown): unknown
				return { period = period, resetsAt = resetsAt, accepted = {}, completed = {}, claimed = {} }
			end
			expect(refusal(nil)):toBe("record_invalid")
			expect(refusal("record")):toBe("record_invalid")
			expect(refusal(setmetatable({ accepted = {}, completed = {}, claimed = {} }, {}))):toBe("record_invalid")
			expect(refusal({ accepted = {}, completed = {}, claimed = {}, extra = 1 })):toBe("record_invalid")
			expect(refusal({ accepted = {}, completed = {}, claimed = {}, periodStart = 1 })):toBe("record_invalid")
			expect(refusal({ accepted = {}, completed = {} })):toBe("record_invalid")
			expect(refusal(stamped("1", 1))):toBe("record_invalid")
			expect(refusal(stamped(1.5, 1))):toBe("record_invalid")
			expect(refusal(stamped(PERIOD_LIMIT + 1, 1))):toBe("record_invalid")
			expect(refusal(stamped(1, nil))):toBe("record_invalid")
			expect(refusal(stamped(nil, 1))):toBe("record_invalid")
			expect(refusal(stamped(1, "1"))):toBe("record_invalid")
			expect(refusal(stamped(1, math.huge))):toBe("record_invalid")
			expect(refusal(stamped(1, math.nan))):toBe("record_invalid")
			expect(refusal({ accepted = { "hunt-01" }, completed = {}, claimed = {} })):toBe("record_invalid")
			expect(refusal({ period = 1, resetsAt = 1, accepted = { a = "hunt-01" }, completed = {}, claimed = {} })):toBe(
				"record_invalid"
			)
			expect(refusal({ period = 1, resetsAt = 1, accepted = { 7 }, completed = {}, claimed = {} })):toBe(
				"quest_invalid"
			)
			expect(refusal({ period = 1, resetsAt = 1, accepted = { "bad id" }, completed = {}, claimed = {} })):toBe(
				"quest_invalid"
			)
			expect(
				refusal({ period = 1, resetsAt = 1, accepted = { "hunt-01" }, completed = {}, claimed = { "hunt-01" } })
			):toBe("quest_invalid")
			expect(refusal({ period = 1, resetsAt = 1, accepted = names("a", 17), completed = {}, claimed = {} })):toBe(
				"record_invalid"
			)
			expect(
				refusal({ period = 1, resetsAt = 1, accepted = names("a", 9), completed = names("b", 8), claimed = {} })
			):toBe("quests_full")
		end)

		it("refuses to hold more quests than the bound", function()
			local tight = Rotation.rules({
				seed = "s",
				schedule = { length = WEEK, offset = 0 },
				pools = { hunt = { quests = names("hunt", 4), count = 2 } },
				maxQuests = 2,
			})
			local offers = offered(tight, 10)
			local record = must(tight.copy({
				period = 0,
				resetsAt = WEEK,
				accepted = {},
				completed = {},
				claimed = { "old-1", "old-2" },
			}))
			local refused, reason = tight.accept(record, offers.quests[1], 10)
			expect(refused):toBeNil()
			expect(reason):toBe("quests_full")
		end)

		it("rejects invalid configuration", function()
			expect(with(function(_changed) end)).never:toThrow()
			expect(with(function(changed)
				changed.seed = ""
			end)):toThrow()
			expect(with(function(changed)
				changed.schedule = { length = 0, offset = 0 }
			end)):toThrow()
			expect(with(function(changed)
				changed.schedule = {
					calendar = function(now: number): (number, number)
						return now, now + 1
					end,
				}
			end)):toThrow()
			expect(with(function(changed)
				changed.pools = {}
			end)):toThrow()
			expect(with(function(changed)
				changed.pools["bad id"] = { quests = { "x-1" }, count = 1 }
			end)):toThrow()
			expect(with(function(changed)
				changed.pools.hunt.count = 0
			end)):toThrow()
			expect(with(function(changed)
				changed.pools.hunt.count = 10
			end)):toThrow()
			expect(with(function(changed)
				changed.pools.hunt.quests = {}
			end)):toThrow()
			expect(with(function(changed)
				changed.pools.hunt.quests = { "hunt-01", "bad id" }
			end)):toThrow()
			expect(with(function(changed)
				changed.pools.gather.quests = { "hunt-01", "gather-02" }
			end)):toThrow()
			expect(with(function(changed)
				changed.maxQuests = 12
			end)):toThrow()
			expect(with(function(changed)
				changed.maxQuests = 13
			end)).never:toThrow()
			expect(with(function(changed)
				changed.maxQuests = 1.5
			end)):toThrow()
			expect(with(function(changed)
				changed.cap = 0
			end)):toThrow()
			expect(with(function(changed)
				changed.pick = function(_seed: string, _poolId: string, _lap: number, _slot: number): number
					return 0.5
				end
			end)):toThrow()
			expect(function()
				Rotation.rules({
					seed = "s",
					schedule = { length = WEEK, offset = 0 },
					pools = { hunt = { quests = names("hunt", 9), count = 3 } },
					maxQuests = 3,
					pick = function(_seed: string, _poolId: string, _lap: number, _slot: number): number
						return -1
					end,
				})
			end):toThrow()
		end)

		it("freezes every offers and roll table it returns", function()
			local law = Rotation.rules(config())
			local now = OFFSET + WEEK * 4
			local offers = offered(law, now)
			expect(table.isfrozen(offers) and table.isfrozen(offers.pools) and table.isfrozen(offers.quests)):toBe(true)
			for _, picks in offers.pools do
				expect(table.isfrozen(picks)):toBe(true)
			end
			local started = rolled(law, law.empty(), now)
			local record = must(law.accept(started.record, offers.pools.hunt[1], now))
			for _, roll in { started, rolled(law, record, now), rolled(law, record, now + WEEK) } do
				expect(table.isfrozen(roll) and table.isfrozen(roll.record)):toBe(true)
				expect(table.isfrozen(roll.record.accepted) and table.isfrozen(roll.record.completed)):toBe(true)
				expect(table.isfrozen(roll.record.claimed)):toBe(true)
				expect(table.isfrozen(roll.lapsed) and table.isfrozen(roll.abandoned)):toBe(true)
			end
		end)

		it("never mutates a config, a record or an offer it is given", function()
			local base = config()
			local law = Rotation.rules(base)
			base.pools.hunt.quests[1] = "changed"
			base.pools.hunt.count = 1
			base.schedule.length = DAY
			base.schedule.offset = 0
			expect(#offered(law, OFFSET).pools.hunt):toBe(3)
			expect(table.find(offered(law, OFFSET).quests, "changed")):toBeNil()
			expect(offered(law, OFFSET + WEEK * 4 + 50).periodStart):toBe(OFFSET + WEEK * 4)
			expect(offered(law, OFFSET + WEEK * 4 + 50).resetsAt):toBe(OFFSET + WEEK * 5)
			expect(table.isfrozen(base.schedule)):toBe(false)

			local now = OFFSET + WEEK * 4
			local offers = offered(law, now)
			local one = offers.pools.hunt[1]
			local function blank(): Rotation.Record
				return { period = 4, resetsAt = now + WEEK, accepted = {}, completed = {}, claimed = {} }
			end
			local plain = blank()
			local accepted = must(law.accept(plain, one, now))
			expect(plain):toEqual(blank())
			expect(table.isfrozen(plain) or table.isfrozen(plain.accepted)):toBe(false)
			local completed = must(law.complete(accepted, one, now))
			expect(accepted.accepted):toEqual({ one })
			expect(accepted.completed):toEqual({})
			local claimed = must(law.claim(completed, one, now))
			expect(completed.completed):toEqual({ one })
			expect(claimed.claimed):toEqual({ one })
			expect(claimed.completed):toEqual({})
			rolled(law, completed, now + WEEK)
			expect(completed.completed):toEqual({ one })
			expect(table.isfrozen(claimed) and table.isfrozen(claimed.claimed)):toBe(true)
			expect(table.isfrozen(law) and table.isfrozen(Rotation)):toBe(true)
			expect(table.isfrozen(law.empty())):toBe(true)
		end)
	end)
end
