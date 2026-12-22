--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./roll")
local Verify = require("@verify/src/core")
local MobLootRoll = Module.roll({ receiptPrefix = "loot:" })
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	local TABLES = {
		{
			id = "test.loot",
			zoneId = "test",
			mobIds = { "test.husk", "test.binder" },
			rolls = {
				{ itemId = "material", weight = 1, minCount = 1, maxCount = 3 },
				{ itemId = "helmet", weight = 1, minCount = 1, maxCount = 1 },
			},
		},
	}

	describe("MobLootRoll", function()
		it("finds the authored table that names the defeated enemy", function()
			expect(assert(MobLootRoll.tableForMob(TABLES, "test.binder")).id):toBe("test.loot")
			expect(MobLootRoll.tableForMob(TABLES, "test.unnamed")):toBeNil()
			expect(MobLootRoll.tableForMob(nil, "test.husk")):toBeNil()
		end)

		it("hands the same defeat the same drop every time it is replayed", function()
			local first = assert(MobLootRoll.dropFor(TABLES, "test.husk", "7", 400))
			local again = assert(MobLootRoll.dropFor(TABLES, "test.husk", "7", 400))
			expect(again):toEqual(first)
		end)

		it("separates two players who felled their own copy of the same enemy", function()
			local mine = assert(MobLootRoll.dropFor(TABLES, "test.husk", "7", 400))
			local theirs = assert(MobLootRoll.dropFor(TABLES, "test.husk", "9", 400))
			local mineReceipt = MobLootRoll.receiptFor(mine, "test.husk", "7", 400)
			local theirsReceipt = MobLootRoll.receiptFor(theirs, "test.husk", "9", 400)
			expect(mineReceipt == theirsReceipt):toBe(false)
		end)

		it("only ever names an authored item and an authored count", function()
			local counts: { [number]: boolean } = {}
			local items: { [string]: boolean } = {}
			for tick = 1, 400 do
				local drop = assert(MobLootRoll.dropFor(TABLES, "test.husk", "7", tick))
				items[drop.itemId] = true
				counts[drop.count] = true
				if drop.itemId == "helmet" then
					expect(drop.count):toBe(1)
				end
				expect(drop.count >= 1):toBe(true)
				expect(drop.count <= 3):toBe(true)
			end
			local distinct = 0
			for _ in items do
				distinct += 1
			end
			expect(items.material):toBe(true)
			expect(items.helmet):toBe(true)
			expect(distinct):toBe(2)
			expect(counts[1]):toBe(true)
		end)

		it("rolls the same pinned drops on every host because the stream stays in exact integer range", function()
			local picks: { string } = {}
			for tick = 1, 4 do
				local drop = assert(MobLootRoll.dropFor(TABLES, "test.husk", "7", tick))
				table.insert(picks, `{drop.itemId}x{drop.count}`)
			end
			expect(picks):toEqual({ "materialx1", "materialx1", "helmetx1", "helmetx1" })
			local wide = assert(MobLootRoll.dropFor(TABLES, "test.husk", "123456789012", 2147483646))
			expect(wide.itemId):toBe("helmet")
		end)

		it("refuses a defeat it cannot place in the world", function()
			expect(MobLootRoll.dropFor(TABLES, "test.husk", "", 1)):toBeNil()
			expect(MobLootRoll.dropFor(TABLES, "test.husk", "7", -1)):toBeNil()
			expect(MobLootRoll.dropFor(TABLES, nil, "7", 1)):toBeNil()
		end)

		it("drops an authored roll whose numbers are not whole and positive", function()
			expect(MobLootRoll.validRoll({ itemId = "material", weight = 0, minCount = 1, maxCount = 1 })):toBeNil()
			expect(MobLootRoll.validRoll({ itemId = "material", weight = 1, minCount = 2, maxCount = 1 })):toBeNil()
			expect(MobLootRoll.validRoll({ itemId = "", weight = 1, minCount = 1, maxCount = 1 })):toBeNil()
			expect(MobLootRoll.validRoll({ itemId = "material", weight = 1.5, minCount = 1, maxCount = 1 })):toBeNil()
		end)

		it("draws several distinct items from a table that asks for picks", function()
			local pickTable = {
				{
					id = "test.boss",
					zoneId = "test",
					mobIds = { "test.boss" },
					picks = 3,
					rolls = {
						{ itemId = "material", weight = 1, minCount = 1, maxCount = 1 },
						{ itemId = "helmet", weight = 5, minCount = 1, maxCount = 1 },
						{ itemId = "armor", weight = 1, minCount = 1, maxCount = 1 },
						{ itemId = "tonic", weight = 3, minCount = 1, maxCount = 2 },
					},
				},
			}
			for tick = 1, 60 do
				local drops = MobLootRoll.dropsFor(pickTable, "test.boss", "7", tick)
				expect(#drops):toBe(3)
				local seen: { [string]: boolean } = {}
				local receipts: { [string]: boolean } = {}
				for pick, drop in drops do
					expect(seen[drop.itemId]):toBeNil()
					seen[drop.itemId] = true
					receipts[MobLootRoll.receiptFor(drop, "test.boss", "7", tick, nil, pick)] = true
				end
				local distinctReceipts = 0
				for _ in receipts do
					distinctReceipts += 1
				end
				expect(distinctReceipts):toBe(3)
				expect(MobLootRoll.dropsFor(pickTable, "test.boss", "7", tick)):toEqual(drops)
			end
		end)

		it("keeps a single roll for a table without picks and matches dropFor", function()
			for tick = 1, 20 do
				local single = MobLootRoll.dropsFor(TABLES, "test.husk", "7", tick)
				expect(#single):toBe(1)
				expect(single[1]):toEqual(assert(MobLootRoll.dropFor(TABLES, "test.husk", "7", tick)))
			end
		end)

		it("never promises more picks than the table can fill", function()
			local small = {
				{
					id = "test.small",
					zoneId = "test",
					mobIds = { "test.small" },
					picks = 5,
					rolls = {
						{ itemId = "material", weight = 1, minCount = 1, maxCount = 1 },
						{ itemId = "tonic", weight = 1, minCount = 1, maxCount = 1 },
					},
				},
			}
			expect(#MobLootRoll.dropsFor(small, "test.small", "7", 3)):toBe(2)
		end)
	end)
	it("uses the supplied receipt namespace and distinguishes epoch and pick identities", function()
		local law = Module.roll({ receiptPrefix = "drop:" })
		local drop = { tableId = "table", itemId = "item", count = 1 }
		expect(law.receiptFor(drop, "mob", "actor", 42)):toBe("drop:table:mob:actor:42")
		expect(law.receiptFor(drop, "mob", "actor", 42, 3, 1)):toBe("drop:epoch:3:table:mob:actor:42")
		expect(law.receiptFor(drop, "mob", "actor", 42, 3, 2)):toBe("drop:epoch:3:table:mob:actor:42:p2")
	end)
	it("joins the prefix straight onto the table id unless a receipt separator is configured", function()
		local drop = { tableId = "table", itemId = "item", count = 1 }
		local bare = Module.roll({ receiptPrefix = "drop" })
		expect(bare.receiptFor(drop, "mob", "actor", 42)):toBe("droptable:mob:actor:42")
		expect(bare.receiptFor(drop, "mob", "actor", 42, 3, 2)):toBe("dropepoch:3:table:mob:actor:42:p2")
		local empty = Module.roll({ receiptPrefix = "drop", receiptSeparator = "" })
		expect(empty.receiptFor(drop, "mob", "actor", 42)):toBe("droptable:mob:actor:42")
		local unnamed = Module.roll({ receiptPrefix = "" })
		expect(unnamed.receiptFor(drop, "mob", "actor", 42, 3)):toBe("epoch:3:table:mob:actor:42")
		local joined = Module.roll({ receiptPrefix = "drop", receiptSeparator = ":" })
		expect(joined.receiptFor(drop, "mob", "actor", 42)):toBe("drop:table:mob:actor:42")
		expect(joined.receiptFor(drop, "mob", "actor", 42, 3, 1)):toBe("drop:epoch:3:table:mob:actor:42")
		expect(joined.receiptFor(drop, "mob", "actor", 42, 3, 2)):toBe("drop:epoch:3:table:mob:actor:42:p2")
		local slashed = Module.roll({ receiptPrefix = "drop", receiptSeparator = "/" })
		expect(slashed.receiptFor(drop, "mob", "actor", 42, 0)):toBe("drop/epoch:0:table:mob:actor:42")
		local literal = Module.roll({ receiptPrefix = "100%s", receiptSeparator = "%d" })
		expect(literal.receiptFor(drop, "mob", "actor", 42)):toBe("100%s%dtable:mob:actor:42")
	end)
	it("keeps two prefixes apart once a separator joins them to the table id", function()
		local short = { tableId = "er.a", itemId = "item", count = 1 }
		local long = { tableId = ".a", itemId = "item", count = 1 }
		local collided = Module.roll({ receiptPrefix = "loot" }).receiptFor(short, "mob", "actor", 1)
		expect(Module.roll({ receiptPrefix = "looter" }).receiptFor(long, "mob", "actor", 1)):toBe(collided)
		local first = Module.roll({ receiptPrefix = "loot", receiptSeparator = ":" })
		local second = Module.roll({ receiptPrefix = "looter", receiptSeparator = ":" })
		expect(first.receiptFor(short, "mob", "actor", 1)):toBe("loot:er.a:mob:actor:1")
		expect(second.receiptFor(long, "mob", "actor", 1)):toBe("looter:.a:mob:actor:1")
	end)
	it("refuses a prefix or separator that could be read as the epoch marker", function()
		local function accepts(prefix: string, separator: string?): boolean
			return (pcall(Module.roll, { receiptPrefix = prefix, receiptSeparator = separator }))
		end
		expect(accepts("epoch:", nil)):toBe(false)
		expect(accepts("loot:epoch:3:", nil)):toBe(false)
		expect(accepts("epoch:loot:", nil)):toBe(false)
		expect(accepts("epoch", ":")):toBe(false)
		expect(accepts("loot", "epoch:")):toBe(false)
		expect(accepts("loot:epoch", ":")):toBe(false)
		expect(accepts("epoch", nil)):toBe(true)
		expect(accepts("epoch", "/")):toBe(true)
		expect(accepts("epochal:", nil)):toBe(true)
		expect(accepts("Epoch:", nil)):toBe(true)
		expect(accepts("", nil)):toBe(true)
		expect(accepts("loot.%d", ":")):toBe(true)
	end)
	it("reads the receipt namespace once, so a later edit to the configuration changes nothing", function()
		local config = { receiptPrefix = "drop", receiptSeparator = ":" }
		local law = Module.roll(config)
		local drop = { tableId = "table", itemId = "item", count = 1 }
		config.receiptPrefix = "epoch:"
		config.receiptSeparator = "epoch:"
		expect(law.receiptFor(drop, "mob", "actor", 42, 3)):toBe("drop:epoch:3:table:mob:actor:42")
		expect(config):toEqual({ receiptPrefix = "epoch:", receiptSeparator = "epoch:" })
	end)
	it("ignores invalid rows and falls back to one pick for invalid pick counts", function()
		local tables = {
			{
				id = "table",
				mobIds = { "mob" },
				picks = 0,
				rolls = {
					false,
					{ itemId = "bad", weight = math.huge, minCount = 1, maxCount = 1 },
					{ itemId = "good", weight = 1, minCount = 2, maxCount = 2 },
				},
			},
		}
		expect(MobLootRoll.dropsFor(tables, "mob", "actor", 0)):toEqual({
			{ tableId = "table", itemId = "good", count = 2 },
		})
		expect(MobLootRoll.dropsFor(tables, "mob", "", 0)):toEqual({})
		expect(MobLootRoll.dropsFor(tables, "mob", "actor", 0.5)):toEqual({})
		expect(MobLootRoll.dropsFor(tables, "mob", "actor", math.huge)):toEqual({})
		expect(MobLootRoll.dropFor({ { id = "empty", mobIds = { "mob" }, rolls = {} } }, "mob", "actor", 0)):toBeNil()
	end)
	it("returns the first matching source table with its metadata and identity intact", function()
		local first = { id = "first", mobIds = { "mob" }, rolls = {}, authoredTag = "retained" }
		local second = { id = "second", mobIds = { "mob" }, rolls = {}, authoredTag = "other" }
		local found = assert(MobLootRoll.tableForMob({ first, second }, "mob"))
		expect(found):toBe(first)
		expect(found.authoredTag):toBe("retained")
	end)

	it("returns a frozen loot roll rule set", function()
		expect(table.isfrozen(MobLootRoll)):toBe(true)
	end)
end
