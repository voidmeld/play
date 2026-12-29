--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./roll")
local Spec = require("../../../tools/fixtures/spec")
local Verify = require("@verify/src/core")

local Loot = Module.roll({ receiptPrefix = "loot:" })
local dropFor, dsf, rf = Loot.dropFor, Loot.dropsFor, Loot.receiptFor
local equal = Spec.equal
local function rollOf(id: string, w: number, lo: number, hi: number)
	return { itemId = id, weight = w, minCount = lo, maxCount = hi }
end
local function tbl(id: string, mobs: { string }, rolls: { unknown }, picks: number?)
	return { { id = id, zoneId = "test", mobIds = mobs, picks = picks, rolls = rolls } }
end
local H = "test.husk"
local T = tbl("test.loot", { H, "test.binder" }, { rollOf("material", 1, 1, 3), rollOf("helmet", 1, 1, 1) })

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it = test.describe, test.it
	describe("MobLootRoll", function()
		it("finds the authored table that names the defeated enemy", function()
			equal(assert(Loot.tableForMob(T, "test.binder")).id, "test.loot", Loot.tableForMob(T, "test.unnamed"), nil)
			equal(Loot.tableForMob(nil, H), nil)
		end)
		it("hands the same defeat the same drop every time it is replayed", function()
			equal(assert(dropFor(T, H, "7", 400)), assert(dropFor(T, H, "7", 400)))
		end)
		it("separates two players who felled their own copy of the same enemy", function()
			local a, b = assert(dropFor(T, H, "7", 400)), assert(dropFor(T, H, "9", 400))
			equal(rf(a, H, "7", 400) == rf(b, H, "9", 400), false)
		end)
		it("only ever names an authored item and an authored count", function()
			local counts: { [number]: boolean }, items: { [string]: boolean } = {}, {}
			for tick = 1, 400 do
				local d = assert(dropFor(T, H, "7", tick))
				items[d.itemId], counts[d.count] = true, true
				equal(d.count >= 1, true, d.count <= 3, true)
				if d.itemId == "helmet" then
					equal(d.count, 1)
				end
			end
			equal(items.material, true, items.helmet, true, Spec.count(items), 2, counts[1], true)
		end)
		it("rolls the same pinned drops on every host because the stream stays in exact integer range", function()
			local picks: { string } = {}
			for tick = 1, 4 do
				local d = assert(dropFor(T, H, "7", tick))
				table.insert(picks, `{d.itemId}x{d.count}`)
			end
			equal(picks, { "materialx1", "materialx1", "helmetx1", "helmetx1" })
			equal(assert(dropFor(T, H, "123456789012", 2147483646)).itemId, "helmet")
		end)
		it("refuses a defeat it cannot place in the world", function()
			equal(dropFor(T, H, "", 1), nil, dropFor(T, H, "7", -1), nil, dropFor(T, nil, "7", 1), nil)
		end)
		it("drops an authored roll whose numbers are not whole and positive", function()
			for _, bad in
				{
					rollOf("material", 0, 1, 1),
					rollOf("material", 1, 2, 1),
					rollOf("", 1, 1, 1),
					rollOf("material", 1.5, 1, 1),
				}
			do
				equal(Loot.validRoll(bad), nil)
			end
		end)
		it("draws several distinct items from a table that asks for picks", function()
			local r1, r2 = rollOf("material", 1, 1, 1), rollOf("helmet", 5, 1, 1)
			local boss = tbl(
				"test.boss",
				{ "test.boss" },
				{ r1, r2, rollOf("armor", 1, 1, 1), rollOf("tonic", 3, 1, 2) },
				3
			)
			for tick = 1, 60 do
				local drops = dsf(boss, "test.boss", "7", tick)
				local seen: { [string]: boolean }, recs: { [string]: boolean } = {}, {}
				for pick, d in drops do
					equal(seen[d.itemId], nil)
					seen[d.itemId], recs[rf(d, "test.boss", "7", tick, nil, pick)] = true, true
				end
				equal(#drops, 3, Spec.count(recs), 3, dsf(boss, "test.boss", "7", tick), drops)
			end
		end)
		it("keeps a single roll for a table without picks and matches dropFor", function()
			for tick = 1, 20 do
				equal(dsf(T, H, "7", tick), { assert(dropFor(T, H, "7", tick)) })
			end
		end)
		it("never promises more picks than the table can fill", function()
			local small = tbl(
				"test.small",
				{ "test.small" },
				{ rollOf("material", 1, 1, 1), rollOf("tonic", 1, 1, 1) },
				5
			)
			equal(#dsf(small, "test.small", "7", 3), 2)
		end)
	end)
	it("uses the supplied receipt namespace and distinguishes epoch and pick identities", function()
		local law, d = Module.roll({ receiptPrefix = "drop:" }), { tableId = "table", itemId = "item", count = 1 }
		equal(law.receiptFor(d, "mob", "actor", 42), "drop:table:mob:actor:42")
		equal(law.receiptFor(d, "mob", "actor", 42, 3, 1), "drop:epoch:3:table:mob:actor:42")
		equal(law.receiptFor(d, "mob", "actor", 42, 3, 2), "drop:epoch:3:table:mob:actor:42:p2")
	end)
	it("refuses a prefix that could be read as the epoch marker", function()
		for _, p in { "epoch:", "loot:epoch:3:", "epoch:loot:" } do
			equal((pcall(Module.roll, { receiptPrefix = p })), false)
		end
		for _, p in { "epoch", "epochal:", "Epoch:", "" } do
			equal((pcall(Module.roll, { receiptPrefix = p })), true)
		end
	end)
	it("reads the receipt prefix once, so a later edit to the configuration changes nothing", function()
		local config, d = { receiptPrefix = "drop:" }, { tableId = "table", itemId = "item", count = 1 }
		local law = Module.roll(config)
		config.receiptPrefix = "epoch:"
		equal(law.receiptFor(d, "mob", "actor", 42, 3), "drop:epoch:3:table:mob:actor:42")
	end)
	it("ignores invalid rows and falls back to one pick for invalid pick counts", function()
		local t = tbl("table", { "mob" }, { false, rollOf("bad", math.huge, 1, 1), rollOf("good", 1, 2, 2) }, 0)
		equal(dsf(t, "mob", "actor", 0), { { tableId = "table", itemId = "good", count = 2 } })
		equal(dsf(t, "mob", "", 0), {}, dsf(t, "mob", "actor", 0.5), {}, dsf(t, "mob", "actor", math.huge), {})
		equal(dropFor(tbl("empty", { "mob" }, {}), "mob", "actor", 0), nil)
	end)
	it("returns the first matching source table with its metadata and identity intact", function()
		local a = { id = "first", mobIds = { "mob" }, rolls = {}, authoredTag = "retained" }
		local b = { id = "second", mobIds = { "mob" }, rolls = {}, authoredTag = "other" }
		local found = assert(Loot.tableForMob({ a, b }, "mob"))
		equal(found == a, true, found.authoredTag, "retained")
	end)
end
