--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("./codec")
local Result = require("./result")
local Value = require("./value")
local Verify = require("@verify/src/core")

type Row = { schemaVersion: number, amount: number }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("record and persisted-data codecs", function()
		it("projects typed fields and returns the first requested refusal", function()
			local function decode(value: unknown)
				return Codec.project(value, "row_invalid", function(row, need)
					local count = need(Value.whole(row.count, 0, 5), "count_invalid")
					local active = need(if type(row.active) == "boolean" then row.active else nil, "active_invalid")
					return { count = count, active = active }
				end)
			end
			expect(decode({ count = 0, active = false, extra = 123 })):toEqual({ count = 0, active = false })
			expect(select(2, decode({ count = 6 }))):toBe("count_invalid")
			expect(select(2, decode({ count = 5 }))):toBe("active_invalid")
			expect(select(2, decode(setmetatable({}, {})))):toBe("row_invalid")
			expect(select(2, decode(false))):toBe("row_invalid")
			local token = {}
			local ok, thrown = pcall(function()
				Codec.project({}, "row_invalid", function(_row: Value.Raw, _need: Codec.RequireField): number
					error(token, 0)
				end)
			end)
			expect(ok):toBe(false)
			expect(thrown):toBe(token)
		end)
		it("admits one version after game-owned migration and keeps its field policy detached", function()
			local fields = { schemaVersion = true, amount = true }
			local calls = 0
			local copy = Codec.versioned({
				version = 2,
				fields = fields,
				required = true,
				migrate = function(raw: unknown): unknown
					calls += 1
					local old = Value.record(raw, { schemaVersion = true, amountText = true }, true)
					if old and old.schemaVersion == 1 and type(old.amountText) == "string" then
						return { schemaVersion = 2, amount = tonumber(old.amountText) }
					end
					return raw
				end,
				decode = function(raw: Value.Raw): (Row?, string?)
					local amount = Value.whole(raw.amount, 0, 100)
					if amount == nil then
						return nil, "amount_invalid"
					end
					return { schemaVersion = 2, amount = amount }, nil
				end,
			})
			local migrated, reason = copy({ schemaVersion = 1, amountText = "7" })
			expect(migrated):toEqual({ schemaVersion = 2, amount = 7 })
			expect(reason):toBeNil()
			expect(calls):toBe(1)
			fields.extra = true
			expect(select(2, copy({ schemaVersion = 2, amount = 7, extra = true }))):toBe("record_invalid")
			expect(select(2, copy({ schemaVersion = 3, amount = 7 }))):toBe("schema_unsupported")
			expect(select(2, copy({ schemaVersion = 2, amount = -1 }))):toBe("amount_invalid")
			expect(select(2, copy(setmetatable({ schemaVersion = 2, amount = 7 }, {})))):toBe("record_invalid")
		end)
		it("copies shared acyclic data without retaining the original graph", function()
			local shared = { amount = 7 }
			local original = { first = shared, second = shared }
			local copied = assert(Value.raw(Result.unwrap(Codec.copyData(original))))
			expect(copied.first):toBe(copied.second)
			expect(copied.first).never:toBe(shared)
			local child = copied.first
			assert(type(child) == "table")
			table.clear(child)
			expect(shared.amount):toBe(7)
			expect(Result.unwrap(Codec.copyData(nil))):toBeNil()
			expect(Result.unwrap(Codec.copyData(false))):toBe(false)
		end)
		it("refuses cycles, metatables, nonfinite values and executable leaves", function()
			local cycle: Value.Raw = {}
			cycle.self = cycle
			for _, invalid in { cycle, setmetatable({}, {}), { amount = math.huge }, { run = function() end } } do
				expect(Result.reason(Codec.copyData(invalid))):toBe("value_invalid")
			end
			expect(Result.reason(Codec.copyData({ [math.huge] = "invalid" }))):toBe("value_invalid")
		end)
		it("copies data a key-value store can serialize and refuses shapes it would drop or reject", function()
			local copy = Codec.storable({ maxEntries = 8, maxDepth = 2, maxString = 6, maxKey = 4, maxBytes = 16 })
			local original = { door = { hp = 9, list = { "a", "b" } }, ok = true }
			local copied = Result.unwrap(copy(original))
			expect(copied):toEqual(original)
			expect(copied).never:toBe(original)
			local cycle: Value.Raw = {}
			cycle.self = cycle
			local cases: { { value: unknown, reason: string } } = {
				{ value = { [1] = "a", name = "b" }, reason = "table_invalid" },
				{ value = { [2] = "hole" }, reason = "table_invalid" },
				{ value = { [1.5] = "a" }, reason = "key_invalid" },
				{ value = { [""] = "a" }, reason = "key_invalid" },
				{ value = { toolong = 1 }, reason = "key_invalid" },
				{ value = { a = "seven77" }, reason = "string_exceeded" },
				{ value = { a = "aaaaaa", b = "bbbbbb", c = "cc" }, reason = "bytes_exceeded" },
				{ value = { a = { b = { c = { d = 1 } } } }, reason = "depth_exceeded" },
				{ value = { 1, 2, 3, 4, 5, 6, 7, 8, 9 }, reason = "entries_exceeded" },
				{ value = { a = math.huge }, reason = "value_invalid" },
				{ value = { a = function() end }, reason = "value_invalid" },
				{ value = setmetatable({}, {}), reason = "value_invalid" },
				{ value = cycle, reason = "value_invalid" },
			}
			for _, case in cases do
				expect(Result.reason(copy(case.value))):toBe(case.reason)
			end
			expect(Result.unwrap(copy("text"))):toBe("text")
		end)
		it("compares all admitted fields and refuses invalid data even against itself", function()
			expect(Codec.equalData({ amount = 7 }, { amount = 7 })):toBe(true)
			expect(Codec.equalData({ amount = 7 }, { amount = 8 })):toBe(false)
			expect(Codec.equalData({ amount = 7 }, { amount = 7, extra = true })):toBe(false)
			local invalid = setmetatable({ amount = 7 }, {})
			expect(Codec.equalData(invalid, invalid)):toBe(false)
		end)

		it("runs ordered migration steps with a normalization hook at every version", function()
			local seen: { number } = {}
			local migrate = Codec.migrations({
				version = 3,
				steps = {
					[1] = function(row)
						row.coins = row.gold
						row.gold = nil
						return row, nil
					end,
					[2] = function(row)
						row.bag = {}
						return row, nil
					end,
				},
				normalize = function(version, row)
					table.insert(seen, version)
					if version >= 2 and type(row.coins) ~= "number" then
						row.coins = 0
					end
					return row, nil
				end,
			})
			local stored = { schemaVersion = 1, gold = 7 }
			local upgraded = migrate(stored)
			assert(upgraded.ok)
			expect(upgraded.value.from):toBe(1)
			expect(upgraded.value.to):toBe(3)
			expect(upgraded.value.value):toEqual({ schemaVersion = 3, coins = 7, bag = {} })
			expect(seen):toEqual({ 1, 2, 3 })
			expect(stored):toEqual({ schemaVersion = 1, gold = 7 })
			local current = migrate({ schemaVersion = 3, bag = {} })
			assert(current.ok)
			expect(current.value.from):toBe(3)
			expect(current.value.value.coins):toBe(0)
		end)

		it("refuses unsupported versions, malformed records and refused steps", function()
			local migrate = Codec.migrations({
				version = 3,
				oldest = 2,
				steps = {
					[2] = function(row)
						if row.broken == true then
							return nil, "broken_row"
						end
						return row, nil
					end,
				},
			})
			local newer = migrate({ schemaVersion = 4 })
			expect(newer.ok):toBe(false)
			expect(Result.reason(newer)):toBe("schema_unsupported")
			expect(Result.reason(migrate({ schemaVersion = 1 }))):toBe("schema_unsupported")
			expect(Result.reason(migrate("text"))):toBe("record_invalid")
			expect(Result.reason(migrate({ schemaVersion = 2.5 }))):toBe("record_invalid")
			local refused = migrate({ schemaVersion = 2, broken = true })
			expect(Result.reason(refused)):toBe("migration_refused")
			assert(not refused.ok)
			expect(refused.detail):toBe("broken_row")
			expect(function()
				Codec.migrations({ version = 3, steps = {} })
			end):toThrow("missing migration step from version 1")
			expect(function()
				Codec.migrations({
					version = 2,
					steps = {
						[1] = function(row)
							return row, nil
						end,
						[2] = function(row)
							return row, nil
						end,
					},
				})
			end):toThrow("migration step outside the supported versions")
		end)

		it("turns a throwing migration step or normalizer into a refusal with its message", function()
			local migrate = Codec.migrations({
				version = 2,
				steps = {
					[1] = function(row)
						if row.explode == true then
							error("step exploded", 0)
						end
						return row, nil
					end,
				},
				normalize = function(version, row)
					if version == 2 and row.shatter == true then
						error("normalizer exploded", 0)
					end
					return row, nil
				end,
			})
			local stepped = migrate({ schemaVersion = 1, explode = true })
			assert(not stepped.ok)
			expect(stepped.reason):toBe("migration_failed")
			expect(stepped.detail):toBe("step exploded")
			local shattered = migrate({ schemaVersion = 1, shatter = true })
			assert(not shattered.ok)
			expect(shattered.reason):toBe("normalize_failed")
			expect(shattered.detail):toBe("normalizer exploded")
			expect(migrate({ schemaVersion = 1 }).ok):toBe(true)
		end)

		it("reads and writes the version under a configured field name", function()
			local migrate = Codec.migrations({
				version = 3,
				oldest = 2,
				versionField = "__version",
				steps = {
					[2] = function(row)
						row.coins = 0
						return row, nil
					end,
				},
			})
			local moved = migrate({ __version = 2, name = "ash" })
			assert(moved.ok)
			expect(moved.value.value):toEqual({ __version = 3, name = "ash", coins = 0 })
			expect(moved.value.from):toBe(2)
			expect(Result.reason(migrate({ schemaVersion = 2 }))):toBe("record_invalid")
			expect(function()
				Codec.migrations({ version = 1, steps = {}, versionField = "" })
			end):toThrow("invalid version field")
		end)
	end)
end
