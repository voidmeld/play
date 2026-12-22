--!strict

local Achievements = require("./achievements")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")

local function config(): Achievements.Config
	return {
		catalog = {
			miner = { criteria = { { key = "ore_mined", threshold = 3 } }, points = 5 },
			smith = {
				criteria = { { key = "ore_mined", threshold = 2 }, { key = "bars_forged", threshold = 2 } },
				points = 10,
			},
			master = {
				criteria = { { key = "bars_forged", threshold = 4 } },
				points = 20,
				requires = { "miner", "smith" },
			},
			secret = { criteria = { { key = "doors_found", threshold = 1 } }, points = 7, hidden = true },
			crown = { criteria = {}, requires = { "master" } },
		},
		maxAchievements = 8,
		maxCounter = 100,
		maxReceipts = 3,
	}
end

local function with(change: (Achievements.Config) -> ()): () -> ()
	return function()
		local changed = config()
		change(changed)
		Achievements.rules(changed)
	end
end

local function must(outcome: Achievements.Outcome?): Achievements.Outcome
	assert(outcome ~= nil, "expected an outcome")
	return outcome
end

local function row(projection: Achievements.Projection, id: string): Achievements.Row
	for _, entry in projection.rows do
		if entry.id == id then
			return entry
		end
	end
	error("row " .. id .. " is absent")
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("progression achievements", function()
		it("unlocks exactly when a counter reaches its threshold", function()
			local law = Achievements.rules(config())
			local two = must(law.record(law.empty(), "ore_mined", 2, "r1"))
			expect(two.unlocked):toEqual({})
			expect(two.applied):toBe(2)
			expect(two.replayed):toBe(false)
			expect(two.record.counters.ore_mined):toBe(2)
			local three = must(law.record(two.record, "ore_mined", 1, "r2"))
			expect(three.unlocked):toEqual({ "miner" })
			expect(three.record.unlocked):toEqual({ miner = "r2" })
			local four = must(law.record(three.record, "ore_mined", 1, "r3"))
			expect(four.unlocked):toEqual({})
			expect(four.record.unlocked):toEqual({ miner = "r2" })
			expect(law.points(four.record)):toBe(5)
			expect(table.isfrozen(four) and table.isfrozen(four.record.counters)):toBe(true)
		end)

		it("needs every criterion of an achievement", function()
			local law = Achievements.rules(config())
			local ore = must(law.record(law.empty(), "ore_mined", 2, "r1"))
			local one = must(law.record(ore.record, "bars_forged", 1, "r2"))
			expect(one.unlocked):toEqual({})
			local both = must(law.record(one.record, "bars_forged", 1, "r3"))
			expect(both.unlocked):toEqual({ "smith" })
			expect(both.record.unlocked):toEqual({ smith = "r3" })
		end)

		it("holds an achievement until its prerequisites unlock and then cascades in catalog order", function()
			local law = Achievements.rules(config())
			local bars = must(law.record(law.empty(), "bars_forged", 9, "r1"))
			expect(bars.unlocked):toEqual({})
			local projected = law.project(bars.record)
			expect(row(projected, "master").available):toBe(false)
			expect(row(projected, "master").criteria[1].met):toBe(true)
			local ore = must(law.record(bars.record, "ore_mined", 3, "r2"))
			expect(ore.unlocked):toEqual({ "crown", "master", "miner", "smith" })
			expect(ore.record.unlocked):toEqual({ crown = "r2", master = "r2", miner = "r2", smith = "r2" })
			expect(law.points(ore.record)):toBe(35)

			local listed = config()
			listed.order = { "smith", "miner", "secret", "master", "crown" }
			local ordered = Achievements.rules(listed)
			local again = must(ordered.record(bars.record, "ore_mined", 3, "r2"))
			expect(again.unlocked):toEqual({ "smith", "miner", "master", "crown" })
			local ids: { string } = {}
			for _, entry in ordered.project(again.record).rows do
				table.insert(ids, entry.id or "masked")
			end
			expect(ids):toEqual({ "smith", "miner", "masked", "master", "crown" })
		end)

		it("counts a replayed receipt once and unlocks once", function()
			local law = Achievements.rules(config())
			local first = must(law.record(law.empty(), "ore_mined", 3, "r1"))
			expect(first.unlocked):toEqual({ "miner" })
			local replay = must(law.record(first.record, "ore_mined", 3, "r1"))
			expect(replay.replayed):toBe(true)
			expect(replay.applied):toBe(0)
			expect(replay.unlocked):toEqual({})
			expect(replay.record):toEqual(first.record)
			local other = must(law.record(first.record, "bars_forged", 5, "r1"))
			expect(other.replayed):toBe(true)
			expect(other.record.counters.bars_forged):toBeNil()
		end)

		it("forgets the oldest receipt once the window is full", function()
			local law = Achievements.rules(config())
			local record = law.empty()
			for index = 1, 3 do
				record = must(law.record(record, "doors_found", 1, "r" .. index)).record
			end
			expect(record.receipts):toEqual({ "r1", "r2", "r3" })
			expect(must(law.record(record, "doors_found", 1, "r1")).replayed):toBe(true)
			record = must(law.record(record, "doors_found", 1, "r4")).record
			expect(record.receipts):toEqual({ "r2", "r3", "r4" })
			expect(record.counters.doors_found):toBe(4)
			expect(must(law.record(record, "doors_found", 1, "r2")).replayed):toBe(true)
			local evicted = must(law.record(record, "doors_found", 1, "r1"))
			expect(evicted.replayed):toBe(false)
			expect(evicted.record.counters.doors_found):toBe(5)
			expect(evicted.record.receipts):toEqual({ "r3", "r4", "r1" })
		end)

		it("saturates a counter at the configured maximum", function()
			local law = Achievements.rules(config())
			local near = must(law.record(law.empty(), "doors_found", 98, "r1"))
			local full = must(law.record(near.record, "doors_found", 5, "r2"))
			expect(full.applied):toBe(2)
			expect(full.record.counters.doors_found):toBe(100)
			local over = must(law.record(full.record, "doors_found", 9007199254740991, "r3"))
			expect(over.applied):toBe(0)
			expect(over.record.counters.doors_found):toBe(100)
			expect(must(law.set(law.empty(), "doors_found", 5000, "r4")).record.counters.doors_found):toBe(100)
		end)

		it("never lowers a stored counter that is already past the maximum", function()
			local law = Achievements.rules(config())
			local stored =
				assert(law.copy({ counters = { doors_found = 150, ore_mined = 2 }, unlocked = {}, receipts = {} }))
			expect(stored.counters):toEqual({ doors_found = 150, ore_mined = 2 })
			local counted = must(law.record(stored, "doors_found", 5, "r1"))
			expect(counted.applied):toBe(0)
			expect(counted.replayed):toBe(false)
			expect(counted.record.counters.doors_found):toBe(150)
			expect(counted.record.receipts):toEqual({ "r1" })
			expect(counted.unlocked):toEqual({ "secret" })
			local raised = must(law.set(stored, "doors_found", 5000, "s1"))
			expect(raised.applied):toBe(0)
			expect(raised.record.counters.doors_found):toBe(150)
			local lowered = must(law.set(stored, "doors_found", 120, "s2"))
			expect(lowered.applied):toBe(0)
			expect(lowered.record.counters.doors_found):toBe(150)
			expect(law.project(counted.record).rows[4].criteria):toEqual({
				{ key = "doors_found", value = 150, threshold = 1, met = true },
			})
		end)

		it("sets an absolute stat that only ever rises", function()
			local law = Achievements.rules(config())
			local raised = must(law.set(law.empty(), "ore_mined", 3, "s1"))
			expect(raised.applied):toBe(3)
			expect(raised.unlocked):toEqual({ "miner" })
			expect(raised.record.unlocked):toEqual({ miner = "s1" })
			expect(raised.record.receipts):toEqual({})
			local lower = must(law.set(raised.record, "ore_mined", 1, "s2"))
			expect(lower.applied):toBe(0)
			expect(lower.unlocked):toEqual({})
			expect(lower.record):toEqual(raised.record)
			local same = must(law.set(raised.record, "ore_mined", 3, "s1"))
			expect(same.record):toEqual(raised.record)
			local zero = must(law.set(law.empty(), "ore_mined", 0, "s3"))
			expect(zero.record):toEqual(law.empty())
		end)

		it("refuses an unknown key, a bad amount, a bad value and a bad receipt", function()
			local law = Achievements.rules(config())
			local function refusal(outcome: Achievements.Outcome?, reason: string?): string?
				expect(outcome):toBeNil()
				return reason
			end
			expect(refusal(law.record(law.empty(), "absent", 1, "r1"))):toBe("key_unknown")
			expect(refusal(law.set(law.empty(), "absent", 1, "r1"))):toBe("key_unknown")
			expect(refusal(law.record(law.empty(), "ore_mined", 0, "r1"))):toBe("amount_invalid")
			expect(refusal(law.record(law.empty(), "ore_mined", -1, "r1"))):toBe("amount_invalid")
			expect(refusal(law.record(law.empty(), "ore_mined", 1.5, "r1"))):toBe("amount_invalid")
			expect(refusal(law.record(law.empty(), "ore_mined", math.nan, "r1"))):toBe("amount_invalid")
			expect(refusal(law.record(law.empty(), "ore_mined", math.huge, "r1"))):toBe("amount_invalid")
			expect(refusal(law.set(law.empty(), "ore_mined", -1, "r1"))):toBe("value_invalid")
			expect(refusal(law.set(law.empty(), "ore_mined", 0.5, "r1"))):toBe("value_invalid")
			expect(refusal(law.record(law.empty(), "ore_mined", 1, ""))):toBe("receipt_invalid")
			expect(refusal(law.record(law.empty(), "ore_mined", 1, string.rep("r", 129)))):toBe("receipt_invalid")
			expect(refusal(law.set(law.empty(), "ore_mined", 1, ""))):toBe("receipt_invalid")
		end)

		it("ignores an unknown key when configured to", function()
			local lenient = config()
			lenient.ignoreUnknown = true
			local law = Achievements.rules(lenient)
			local held = must(law.record(law.empty(), "ore_mined", 1, "r1"))
			local ignored = must(law.record(held.record, "absent", 4, "r2"))
			expect(ignored.applied):toBe(0)
			expect(ignored.replayed):toBe(false)
			expect(ignored.unlocked):toEqual({})
			expect(ignored.record):toEqual(held.record)
			expect(must(law.set(held.record, "absent", 4, "r3")).record):toEqual(held.record)
		end)

		it("projects progress, points and masks hidden achievements until they unlock", function()
			local law = Achievements.rules(config())
			local record = must(law.record(law.empty(), "ore_mined", 3, "r1")).record
			local projected = law.project(record)
			expect(#projected.rows):toBe(5)
			expect(projected.total):toBe(5)
			expect(projected.unlocked):toBe(1)
			expect(projected.points):toBe(5)
			expect(projected.possible):toBe(35)
			expect(projected.rows[2]):toEqual({
				id = "master",
				masked = false,
				hidden = false,
				unlocked = false,
				available = false,
				points = 20,
				criteria = { { key = "bars_forged", value = 0, threshold = 4, met = false } },
			})
			expect(projected.rows[3]):toEqual({
				id = "miner",
				masked = false,
				hidden = false,
				unlocked = true,
				available = true,
				receiptId = "r1",
				points = 5,
				criteria = { { key = "ore_mined", value = 3, threshold = 3, met = true } },
			})
			expect(projected.rows[4]):toEqual({
				masked = true,
				hidden = true,
				unlocked = false,
				available = false,
				points = 0,
				criteria = {},
			})
			expect(row(projected, "smith").criteria):toEqual({
				{ key = "ore_mined", value = 3, threshold = 2, met = true },
				{ key = "bars_forged", value = 0, threshold = 2, met = false },
			})

			local found = must(law.record(record, "doors_found", 1, "r2"))
			expect(found.unlocked):toEqual({ "secret" })
			local revealed = law.project(found.record)
			expect(revealed.rows[4]):toEqual({
				id = "secret",
				masked = false,
				hidden = true,
				unlocked = true,
				available = true,
				receiptId = "r2",
				points = 7,
				criteria = { { key = "doors_found", value = 1, threshold = 1, met = true } },
			})
			expect(revealed.points):toBe(12)
			expect(revealed.possible):toBe(42)
			expect(table.isfrozen(revealed) and table.isfrozen(revealed.rows[4].criteria)):toBe(true)
		end)

		it("copies stored data defensively and refuses malformed records", function()
			local law = Achievements.rules(config())
			local stored = {
				counters = { ore_mined = 3, retired_key = 9, doors_found = 5000, bars_forged = 0 },
				unlocked = { miner = "r1", retired = "r0" },
				receipts = { "r0", "r1", "r2", "r3", "r4" },
			}
			local record, reason = law.copy(stored)
			assert(record ~= nil, reason)
			expect(record):toEqual({
				counters = { ore_mined = 3, retired_key = 9, doors_found = 5000 },
				unlocked = { miner = "r1", retired = "r0" },
				receipts = { "r2", "r3", "r4" },
			})
			expect(table.isfrozen(record) and table.isfrozen(record.receipts)):toBe(true)
			stored.counters.ore_mined = 50
			expect(record.counters.ore_mined):toBe(3)
			expect(law.copy({ counters = {}, unlocked = {}, receipts = {} })):toEqual(law.empty())

			local function refusal(raw: unknown): string?
				local copied, why = law.copy(raw)
				expect(copied):toBeNil()
				return why
			end
			expect(refusal(nil)):toBe("record_invalid")
			expect(refusal(7)):toBe("record_invalid")
			expect(refusal({ counters = {}, unlocked = {} })):toBe("record_invalid")
			expect(refusal({ counters = {}, unlocked = {}, receipts = {}, extra = true })):toBe("record_invalid")
			expect(refusal(setmetatable({ counters = {}, unlocked = {}, receipts = {} }, {}))):toBe("record_invalid")
			expect(refusal({ counters = setmetatable({}, {}), unlocked = {}, receipts = {} })):toBe("record_invalid")
			expect(refusal({ counters = 1, unlocked = {}, receipts = {} })):toBe("record_invalid")
			expect(refusal({ counters = {}, unlocked = "x", receipts = {} })):toBe("record_invalid")
			expect(refusal({ counters = { ore_mined = -1 }, unlocked = {}, receipts = {} })):toBe("counter_invalid")
			expect(refusal({ counters = { ore_mined = 1.5 }, unlocked = {}, receipts = {} })):toBe("counter_invalid")
			expect(refusal({ counters = { ore_mined = "3" }, unlocked = {}, receipts = {} })):toBe("counter_invalid")
			expect(refusal({ counters = { [1] = 3 }, unlocked = {}, receipts = {} })):toBe("counter_invalid")
			expect(refusal({ counters = {}, unlocked = { miner = true }, receipts = {} })):toBe("unlocked_invalid")
			expect(refusal({ counters = {}, unlocked = { miner = "" }, receipts = {} })):toBe("unlocked_invalid")
			expect(refusal({ counters = {}, unlocked = { ["bad id"] = "r1" }, receipts = {} })):toBe("unlocked_invalid")
			expect(refusal({ counters = {}, unlocked = {}, receipts = { a = "r1" } })):toBe("receipts_invalid")
			expect(refusal({ counters = {}, unlocked = {}, receipts = { "r1", "r1" } })):toBe("receipts_invalid")
			expect(refusal({ counters = {}, unlocked = {}, receipts = { 4 } })):toBe("receipts_invalid")
			expect(refusal({ counters = {}, unlocked = {}, receipts = table.create(4097, "r") })):toBe(
				"receipts_invalid"
			)
		end)

		it("keeps what a newer catalog earned when an older catalog loads and saves the record", function()
			local newer = config()
			newer.catalog.delver = { criteria = { { key = "depth_reached", threshold = 2 } }, points = 50 }
			local ahead = Achievements.rules(newer)
			local behind = Achievements.rules(config())
			local earned = must(ahead.record(ahead.empty(), "depth_reached", 3, "n1")).record
			expect(earned.unlocked):toEqual({ delver = "n1" })
			expect(ahead.points(earned)):toBe(50)

			local loaded, reason = behind.copy(earned)
			assert(loaded ~= nil, reason)
			expect(loaded):toEqual(earned)
			expect(behind.points(loaded)):toBe(0)
			local projected = behind.project(loaded)
			expect(projected.points):toBe(0)
			expect(projected.possible):toBe(35)
			expect(projected.unlocked):toBe(0)
			expect(projected.total):toBe(5)
			expect(#projected.rows):toBe(5)
			for _, entry in projected.rows do
				expect(entry.id == "delver"):toBe(false)
				expect(entry.unlocked):toBe(false)
			end

			local counted = must(behind.record(loaded, "ore_mined", 3, "o1"))
			expect(counted.unlocked):toEqual({ "miner" })
			expect(counted.record.unlocked):toEqual({ delver = "n1", miner = "o1" })
			expect(counted.record.counters):toEqual({ depth_reached = 3, ore_mined = 3 })
			local raised = must(behind.set(counted.record, "bars_forged", 2, "o2"))
			expect(raised.record.unlocked):toEqual({ delver = "n1", miner = "o1", smith = "o2" })
			expect(raised.record.counters):toEqual({ depth_reached = 3, ore_mined = 3, bars_forged = 2 })
			local replay = must(behind.record(raised.record, "ore_mined", 3, "o1"))
			expect(replay.record):toEqual(raised.record)
			local saved = assert(behind.copy(raised.record))
			expect(saved):toEqual(raised.record)
			expect(behind.points(saved)):toBe(15)

			local returned = assert(ahead.copy(saved))
			expect(returned.unlocked.delver):toBe("n1")
			expect(returned.counters.depth_reached):toBe(3)
			expect(ahead.points(returned)):toBe(65)
			local again = must(ahead.record(returned, "depth_reached", 1, "n2"))
			expect(again.unlocked):toEqual({})
			expect(again.record.counters.depth_reached):toBe(4)
			expect(again.record.unlocked.delver):toBe("n1")
		end)

		it("loads a record that holds any number of unlocks and counters its catalog does not know", function()
			local law = Achievements.rules(config())
			local function stored(unlisted: number, untracked: number, zeroes: number)
				local counters: { [string]: number } = { ore_mined = 3, bars_forged = 4, doors_found = 1 }
				local unlocked: { [string]: string } =
					{ miner = "r1", smith = "r1", master = "r1", secret = "r1", crown = "r1" }
				for index = 1, unlisted do
					unlocked["later_" .. index] = "r2"
				end
				for index = 1, untracked do
					counters["later_key_" .. index] = index
				end
				for index = 1, zeroes do
					counters["idle_key_" .. index] = 0
				end
				return { counters = counters, unlocked = unlocked, receipts = { "r1", "r2" } }
			end
			local function count<V>(map: { [string]: V }): number
				local total = 0
				for _ in map do
					total += 1
				end
				return total
			end

			for _, size in { { 8, 256 }, { 9, 0 }, { 0, 257 }, { 9, 257 }, { 1000, 10000 } } do
				local raw = stored(size[1], size[2], 40)
				local full, reason = law.copy(raw)
				assert(full ~= nil, reason)
				expect(reason):toBeNil()
				expect(count(full.unlocked)):toBe(5 + size[1])
				expect(count(full.counters)):toBe(3 + size[2])
				for id, receiptId in raw.unlocked do
					expect(full.unlocked[id]):toBe(receiptId)
				end
				for key, value in raw.counters do
					expect(full.counters[key]):toBe(if value > 0 then value else nil)
				end
				expect(law.points(full)):toBe(42)
				expect(law.project(full).unlocked):toBe(5)

				local outcome = must(law.record(full, "ore_mined", 1, "r3"))
				expect(count(outcome.record.unlocked)):toBe(5 + size[1])
				expect(count(outcome.record.counters)):toBe(3 + size[2])
				expect(law.copy(outcome.record)):toEqual(outcome.record)
				local raised = must(law.set(full, "ore_mined", 50, "r4")).record
				expect(law.copy(raised)):toEqual(raised)
				local pruned = law.prune(full)
				expect(pruned.unlocked):toEqual({
					miner = "r1",
					smith = "r1",
					master = "r1",
					secret = "r1",
					crown = "r1",
				})
				expect(pruned.counters):toEqual({ ore_mined = 3, bars_forged = 4, doors_found = 1 })
			end

			local function refusal(raw: unknown): string?
				local copied, why = law.copy(raw)
				expect(copied):toBeNil()
				return why
			end
			local broken = stored(9, 257, 0)
			table.insert(broken.receipts, "r1")
			expect(refusal(broken)):toBe("receipts_invalid")
			broken.unlocked.later_3 = ""
			expect(refusal(broken)):toBe("unlocked_invalid")
			broken.counters.later_key_200 = -1
			expect(refusal(broken)):toBe("counter_invalid")
		end)

		it("loads a veteran's record in every season after the earlier seasons' achievements retired", function()
			local function season(number: number): Achievements.Config
				local catalog: { [string]: Achievements.Achievement } = {}
				for slot = 1, 3 do
					catalog[`s{number}_{slot}`] =
						{ criteria = { { key = `s{number}_stat_{slot}`, threshold = 1 } }, points = 1 }
				end
				return { catalog = catalog, maxAchievements = 4, maxCounter = 100, maxReceipts = 8 }
			end
			local function count<V>(map: { [string]: V }): number
				local total = 0
				for _ in map do
					total += 1
				end
				return total
			end
			local stored: unknown = Achievements.empty()
			for number = 1, 6 do
				local law = Achievements.rules(season(number))
				local loaded, reason = law.copy(stored)
				assert(loaded ~= nil, reason)
				local record: Achievements.Record = loaded
				for slot = 1, 3 do
					record = must(law.record(record, `s{number}_stat_{slot}`, 1, `e{number}_{slot}`)).record
				end
				expect(law.points(record)):toBe(3)
				expect(count(record.unlocked)):toBe(3 * number)
				expect(count(record.counters)):toBe(3 * number)
				for earlier = 1, number do
					for slot = 1, 3 do
						expect(record.unlocked[`s{earlier}_{slot}`]):toBe(`e{earlier}_{slot}`)
						expect(record.counters[`s{earlier}_stat_{slot}`]):toBe(1)
					end
				end
				stored = record
			end
			local last = Achievements.rules(season(6))
			local veteran = assert(last.copy(stored))
			local pruned = last.prune(veteran)
			expect(pruned.unlocked):toEqual({ s6_1 = "e6_1", s6_2 = "e6_2", s6_3 = "e6_3" })
			expect(pruned.counters):toEqual({ s6_stat_1 = 1, s6_stat_2 = 1, s6_stat_3 = 1 })
			expect(last.points(pruned)):toBe(3)
		end)

		it("loses nothing either version knows while two catalogs take turns with one record", function()
			local function version(listed: { string }): Achievements.Config
				local catalog: { [string]: Achievements.Achievement } = {}
				for _, id in listed do
					catalog[id] = { criteria = { { key = id .. "_stat", threshold = 2 } }, points = 1 }
				end
				return { catalog = catalog, maxAchievements = 2, maxCounter = 100, maxReceipts = 4 }
			end
			local old = Achievements.rules(version({ "shared", "retiring" }))
			local new = Achievements.rules(version({ "shared", "arriving" }))
			local stored: { [string]: unknown } = {
				counters = { shared_stat = 1, retiring_stat = 1, arriving_stat = 1 },
				unlocked = {},
				receipts = {},
			}
			local unlocked: { [string]: string } = {}
			local counters: { [string]: number } = { shared_stat = 1, retiring_stat = 1, arriving_stat = 1 }
			for index = 1, 40 do
				unlocked["gone_" .. index] = "old"
				counters["gone_stat_" .. index] = index
			end
			stored.unlocked, stored.counters = unlocked, table.clone(counters)
			local turns = {
				{ law = old, key = "retiring_stat", receiptId = "t1", unlocks = { "retiring" } },
				{ law = new, key = "arriving_stat", receiptId = "t2", unlocks = { "arriving" } },
				{ law = old, key = "shared_stat", receiptId = "t3", unlocks = { "shared" } },
				{ law = new, key = "shared_stat", receiptId = "t4", unlocks = {} },
			}
			local record: unknown = stored
			for _, turn in turns do
				local loaded, reason = turn.law.copy(record)
				assert(loaded ~= nil, reason)
				local outcome = must(turn.law.record(loaded, turn.key, 1, turn.receiptId))
				expect(outcome.unlocked):toEqual(turn.unlocks)
				counters[turn.key] += 1
				for _, id in turn.unlocks do
					unlocked[id] = turn.receiptId
				end
				expect(outcome.record.counters):toEqual(counters)
				expect(outcome.record.unlocked):toEqual(unlocked)
				record = outcome.record
			end
			local final = assert(new.copy(record))
			expect(final.unlocked.retiring):toBe("t1")
			expect(final.unlocked.arriving):toBe("t2")
			expect(final.unlocked.shared):toBe("t3")
			expect(final.counters.shared_stat):toBe(3)
			expect(final.receipts):toEqual({ "t1", "t2", "t3", "t4" })
			expect(new.points(final)):toBe(2)
			expect(old.points(assert(old.copy(record)))):toBe(2)
		end)

		it("drops what the catalog does not know only when asked to prune", function()
			local law = Achievements.rules(config())
			local stored: Achievements.Record = {
				counters = { ore_mined = 3, retired_key = 9, doors_found = 150 },
				unlocked = { miner = "r1", retired = "r0" },
				receipts = { "r0", "r1" },
			}
			local kept = assert(law.copy(stored))
			expect(kept.unlocked.retired):toBe("r0")
			local pruned = law.prune(kept)
			expect(pruned):toEqual({
				counters = { ore_mined = 3, doors_found = 150 },
				unlocked = { miner = "r1" },
				receipts = { "r0", "r1" },
			})
			expect(table.isfrozen(pruned) and table.isfrozen(pruned.counters) and table.isfrozen(pruned.receipts)):toBe(
				true
			)
			expect(law.prune(stored)):toEqual(pruned)
			expect(stored.unlocked.retired):toBe("r0")
			expect(stored.counters.retired_key):toBe(9)
			expect(table.isfrozen(stored) or table.isfrozen(stored.receipts) or table.isfrozen(stored.counters)):toBe(
				false
			)
			expect(law.prune(pruned)):toEqual(pruned)
			expect(law.prune(law.empty())):toEqual(law.empty())
		end)

		it("rejects invalid configuration", function()
			expect(with(function(_changed) end)).never:toThrow()
			expect(with(function(changed)
				changed.catalog.master.requires = { "absent" }
			end)):toThrowMatching("unknown prerequisite")
			expect(with(function(changed)
				changed.catalog.miner.requires = { "crown" }
			end)):toThrowMatching("prerequisite cycle")
			expect(with(function(changed)
				changed.catalog.miner.requires = { "miner" }
			end)):toThrowMatching("prerequisite cycle")
			expect(with(function(changed)
				changed.catalog.master.requires = { "miner", "miner" }
			end)):toThrow()
			expect(with(function(changed)
				changed.maxAchievements = 4
			end)):toThrow()
			expect(with(function(changed)
				changed.maxCounter = 0
			end)):toThrow()
			expect(with(function(changed)
				changed.maxReceipts = 0
			end)):toThrow()
			expect(with(function(changed)
				changed.maxReceipts = 4097
			end)):toThrow()
			expect(with(function(changed)
				changed.catalog["bad id"] = { criteria = { { key = "ore_mined", threshold = 1 } } }
			end)):toThrow()
			expect(with(function(changed)
				changed.catalog.miner.criteria = {}
			end)):toThrow()
			expect(with(function(changed)
				changed.catalog.miner.criteria = { { key = "ore_mined", threshold = 0 } }
			end)):toThrow()
			expect(with(function(changed)
				changed.catalog.miner.criteria = { { key = "ore_mined", threshold = 101 } }
			end)):toThrow()
			expect(with(function(changed)
				changed.catalog.miner.criteria = { { key = "bad key", threshold = 1 } }
			end)):toThrow()
			expect(with(function(changed)
				changed.catalog.miner.criteria =
					{ { key = "ore_mined", threshold = 1 }, { key = "ore_mined", threshold = 2 } }
			end)):toThrow()
			expect(with(function(changed)
				changed.catalog.miner.points = -1
			end)):toThrow()
			expect(with(function(changed)
				changed.order = { "miner", "smith" }
			end)):toThrow()
			expect(with(function(changed)
				changed.order = { "miner", "miner", "smith", "master", "crown" }
			end)):toThrow()
		end)

		it("never mutates a config or a record it is given", function()
			local base = config()
			local law = Achievements.rules(base)
			base.catalog.miner.criteria[1].threshold = 99
			base.catalog.master.requires = {}
			local plain: Achievements.Record = { counters = { ore_mined = 2 }, unlocked = {}, receipts = { "r0" } }
			local outcome = must(law.record(plain, "ore_mined", 1, "r1"))
			expect(outcome.unlocked):toEqual({ "miner" })
			expect(plain):toEqual({ counters = { ore_mined = 2 }, unlocked = {}, receipts = { "r0" } })
			local replay = must(law.record(outcome.record, "ore_mined", 1, "r1"))
			expect(replay.record ~= outcome.record):toBe(true)
			must(law.set(plain, "bars_forged", 9, "s1"))
			law.project(plain)
			expect(plain):toEqual({ counters = { ore_mined = 2 }, unlocked = {}, receipts = { "r0" } })
			expect(must(law.set(outcome.record, "bars_forged", 9, "s1")).unlocked):toEqual({
				"crown",
				"master",
				"smith",
			})
			expect(table.isfrozen(law) and table.isfrozen(Achievements) and table.isfrozen(law.empty())):toBe(true)
		end)
	end)
end
