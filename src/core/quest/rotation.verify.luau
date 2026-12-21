--!strict

local Bdd = require("@verify/src/bdd")
local Rotation = require("./rotation")
local Verify = require("@verify/src/core")

local WEEK = 604800
local OFFSET = 3600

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
			gather = { quests = names("gather", 5), count = 2 },
			pair = { quests = names("pair", 2), count = 1 },
			trio = { quests = names("trio", 3), count = 2 },
			all = { quests = names("all", 2), count = 2 },
		},
		maxQuests = 12,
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

local function offered(law: typeof(Rotation.rules(config())), now: number): Rotation.Offers
	local offers = law.offers(now)
	assert(offers ~= nil, "expected offers")
	return offers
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
			expect(#offers.pools.gather):toBe(2)
			expect(#offers.pools.pair):toBe(1)
			expect(#offers.quests):toBe(10)
			expect(distinct(offers.quests)):toBe(true)
			for _, id in offers.pools.hunt do
				expect(string.sub(id, 1, 5)):toBe("hunt-")
			end
			expect(table.isfrozen(offers) and table.isfrozen(offers.pools.hunt)):toBe(true)
		end)

		it("gives the same offers for the same inputs on separately built rules", function()
			local first, second = Rotation.rules(config()), Rotation.rules(config())
			local reordered = config()
			reordered.pools.hunt.quests = { "hunt-09", "hunt-03", "hunt-01", "hunt-07", "hunt-05" }
			table.move({ "hunt-02", "hunt-08", "hunt-04", "hunt-06" }, 1, 4, 6, reordered.pools.hunt.quests)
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
			local seen: { [string]: boolean } = {}
			for period = -20, 60 do
				local now = OFFSET + WEEK * period
				local here, after = offered(law, now), offered(law, now + WEEK)
				expect(shared(here.pools.hunt, after.pools.hunt)):toBe(0)
				expect(shared(here.pools.gather, after.pools.gather)):toBe(0)
				expect(shared(here.pools.pair, after.pools.pair)):toBe(0)
				for _, id in here.pools.hunt do
					seen[id] = true
				end
				for _, id in here.pools.gather do
					seen[id] = true
				end
			end
			for _, id in names("hunt", 9) do
				expect(seen[id]):toBe(true)
			end
			for _, id in names("gather", 5) do
				expect(seen[id]):toBe(true)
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

		it("follows a calendar with the game's period index and its own pick", function()
			local function calendar(now: number): (number, number)
				local start = math.floor(now / 1000) * 1000
				return start, start + 1000
			end
			local function index(periodStart: number): number
				return periodStart / 1000
			end
			local function first(_seed: string, _poolId: string, _period: number, _slot: number): number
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
			expect(shared(offered(fixed, 4999).pools.hunt, offered(fixed, 5000).pools.hunt)):toBe(0)

			local sound = true
			base.pick = function(_seed: string, _poolId: string, _period: number, _slot: number): number
				return if sound then 0 else -1
			end
			local broken = Rotation.rules(base)
			sound = false
			local absent, reason = broken.offers(4500)
			expect(absent):toBeNil()
			expect(reason):toBe("pick_invalid")

			base.pick = nil
			base.index = function(_periodStart: number): number
				return 0.5
			end
			local _, periodReason = Rotation.rules(base).offers(4500)
			expect(periodReason):toBe("period_invalid")

			base.index = index
			base.schedule = {
				calendar = function(now: number): (number, number)
					return now + 1, now + 2
				end,
			}
			local _, calendarReason = Rotation.rules(base).offers(4500)
			expect(calendarReason):toBe("calendar_invalid")
		end)

		it("rolls a record into the current period and reports what lapsed", function()
			local law = Rotation.rules(config())
			local now = OFFSET + WEEK * 4
			local offers = offered(law, now)
			local started = law.roll(law.empty(), now)
			assert(started ~= nil, "expected a roll")
			expect(started.rolled):toBe(true)
			expect(started.lapsed):toEqual({})
			expect(started.record):toEqual({ periodStart = now, accepted = {}, completed = {}, claimed = {} })
			expect(started.resetsAt):toBe(now + WEEK)

			local one, two, three = offers.pools.hunt[1], offers.pools.hunt[2], offers.pools.gather[1]
			local record = must(law.accept(started.record, one, now))
			record = must(law.accept(record, two, now))
			record = must(law.accept(record, three, now))
			record = must(law.complete(record, one, now))
			record = must(law.complete(record, two, now))
			record = must(law.claim(record, one, now))
			expect(record):toEqual({ periodStart = now, accepted = { three }, completed = { two }, claimed = { one } })

			local same = law.roll(record, now + WEEK - 1)
			assert(same ~= nil, "expected a roll")
			expect(same.rolled):toBe(false)
			expect(same.record):toEqual(record)
			expect(same.lapsed):toEqual({})
			expect(same.abandoned):toEqual({})

			local nextRoll = law.roll(record, now + WEEK)
			assert(nextRoll ~= nil, "expected a roll")
			expect(nextRoll.rolled):toBe(true)
			expect(nextRoll.lapsed):toEqual({ two })
			expect(nextRoll.abandoned):toEqual({ three })
			expect(nextRoll.record):toEqual({
				periodStart = now + WEEK,
				accepted = {},
				completed = {},
				claimed = {},
			})
			expect(table.isfrozen(nextRoll) and table.isfrozen(nextRoll.record.accepted)):toBe(true)
			local absent, reason = law.roll(record, math.huge)
			expect(absent):toBeNil()
			expect(reason):toBe("clock_invalid")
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
			local started = law.roll(law.empty(), now)
			assert(started ~= nil, "expected a roll")
			local record = started.record
			expect(refusal(law.accept(record, one, now + WEEK))):toBe("period_stale")
			expect(refusal(law.accept(record, one, math.nan))):toBe("clock_invalid")
			expect(refusal(law.accept(record, outside, now))):toBe("not_offered")
			expect(refusal(law.accept(record, "absent", now))):toBe("not_offered")
			expect(refusal(law.complete(record, outside, now))):toBe("not_offered")
			expect(refusal(law.claim(record, outside, now))):toBe("not_offered")
			expect(refusal(law.complete(record, one, now))):toBe("not_accepted")
			expect(refusal(law.claim(record, one, now))):toBe("not_completed")

			record = must(law.accept(record, one, now))
			expect(refusal(law.accept(record, one, now))):toBe("already_accepted")
			expect(refusal(law.claim(record, one, now))):toBe("not_completed")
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
			local started = law.roll(law.empty(), now)
			assert(started ~= nil, "expected a roll")
			local record = started.record
			for _, id in offers.pools.hunt do
				record = must(law.accept(record, id, now))
			end
			record = must(law.complete(record, offers.pools.hunt[1], now))
			record = must(law.claim(record, offers.pools.hunt[1], now))
			record = must(law.complete(record, offers.pools.hunt[2], now))
			local refused, reason = law.complete(record, offers.pools.hunt[3], now)
			expect(refused):toBeNil()
			expect(reason):toBe("cap_reached")

			local later = law.roll(record, now + WEEK)
			assert(later ~= nil, "expected a roll")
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
			local stored = { periodStart = 90000, accepted = { "hunt-01" }, completed = { "hunt-02" }, claimed = {} }
			local record = must(law.copy(stored))
			expect(record):toEqual(stored)
			expect(record ~= stored and table.isfrozen(record) and table.isfrozen(record.accepted)):toBe(true)
			table.insert(stored.accepted, "hunt-03")
			expect(record.accepted):toEqual({ "hunt-01" })
			expect(law.copy({ accepted = {}, completed = {}, claimed = {} })):toEqual(law.empty())

			local function refusal(raw: unknown): string?
				local copied, reason = law.copy(raw)
				expect(copied):toBeNil()
				return reason
			end
			expect(refusal(nil)):toBe("record_invalid")
			expect(refusal("record")):toBe("record_invalid")
			expect(refusal(setmetatable({ accepted = {}, completed = {}, claimed = {} }, {}))):toBe("record_invalid")
			expect(refusal({ accepted = {}, completed = {}, claimed = {}, extra = 1 })):toBe("record_invalid")
			expect(refusal({ accepted = {}, completed = {} })):toBe("record_invalid")
			expect(refusal({ periodStart = "1", accepted = {}, completed = {}, claimed = {} })):toBe("record_invalid")
			expect(refusal({ periodStart = math.huge, accepted = {}, completed = {}, claimed = {} })):toBe(
				"record_invalid"
			)
			expect(refusal({ accepted = { "hunt-01" }, completed = {}, claimed = {} })):toBe("record_invalid")
			expect(refusal({ periodStart = 1, accepted = { a = "hunt-01" }, completed = {}, claimed = {} })):toBe(
				"record_invalid"
			)
			expect(refusal({ periodStart = 1, accepted = { 7 }, completed = {}, claimed = {} })):toBe("quest_invalid")
			expect(refusal({ periodStart = 1, accepted = { "bad id" }, completed = {}, claimed = {} })):toBe(
				"quest_invalid"
			)
			expect(refusal({ periodStart = 1, accepted = { "hunt-01" }, completed = {}, claimed = { "hunt-01" } })):toBe(
				"quest_invalid"
			)
			expect(refusal({ periodStart = 1, accepted = names("a", 13), completed = {}, claimed = {} })):toBe(
				"record_invalid"
			)
			expect(refusal({ periodStart = 1, accepted = names("a", 7), completed = names("b", 6), claimed = {} })):toBe(
				"quests_full"
			)
		end)

		it("refuses to hold more quests than the bound", function()
			local tight = Rotation.rules({
				seed = "s",
				schedule = { length = WEEK, offset = 0 },
				pools = { hunt = { quests = names("hunt", 4), count = 2 } },
				maxQuests = 2,
			})
			local offers = offered(tight, 10)
			local record =
				must(tight.copy({ periodStart = 0, accepted = {}, completed = {}, claimed = { "old-1", "old-2" } }))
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
				changed.maxQuests = 9
			end)):toThrow()
			expect(with(function(changed)
				changed.maxQuests = 1.5
			end)):toThrow()
			expect(with(function(changed)
				changed.cap = 0
			end)):toThrow()
			expect(with(function(changed)
				changed.pick = function(_seed: string, _poolId: string, _period: number, _slot: number): number
					return 0.5
				end
			end)):toThrow()
		end)

		it("never mutates a config, a record or an offer it is given", function()
			local base = config()
			local law = Rotation.rules(base)
			base.pools.hunt.quests[1] = "changed"
			base.pools.hunt.count = 1
			expect(#offered(law, OFFSET).pools.hunt):toBe(3)
			expect(table.find(offered(law, OFFSET).quests, "changed")):toBeNil()

			local now = OFFSET + WEEK * 4
			local offers = offered(law, now)
			local one = offers.pools.hunt[1]
			local plain: Rotation.Record = { periodStart = now, accepted = {}, completed = {}, claimed = {} }
			local accepted = must(law.accept(plain, one, now))
			expect(plain):toEqual({ periodStart = now, accepted = {}, completed = {}, claimed = {} })
			local completed = must(law.complete(accepted, one, now))
			expect(accepted):toEqual({ periodStart = now, accepted = { one }, completed = {}, claimed = {} })
			local claimed = must(law.claim(completed, one, now))
			expect(completed):toEqual({ periodStart = now, accepted = {}, completed = { one }, claimed = {} })
			expect(claimed):toEqual({ periodStart = now, accepted = {}, completed = {}, claimed = { one } })
			local rolled = law.roll(completed, now + WEEK)
			assert(rolled ~= nil, "expected a roll")
			expect(completed.completed):toEqual({ one })
			expect(table.isfrozen(claimed) and table.isfrozen(claimed.claimed)):toBe(true)
			expect(table.isfrozen(law) and table.isfrozen(Rotation)):toBe(true)
			expect(table.isfrozen(law.empty())):toBe(true)
		end)
	end)
end
