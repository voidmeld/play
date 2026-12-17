--!strict

local Bdd = require("@verify/src/bdd")
local DataStore = require("./data-store")
local Engine = require("../../tools/fixtures/engine")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("data store", function()
		it("opens the named map only on demand and propagates acquisition errors", function()
			local calls = 0
			local open = DataStore.hashMaps(function(name)
				expect(name):toBe("MemoryStoreService")
				calls += 1
				return {
					GetHashMap = function(_self, key: string): string
						if key == "missing" then
							error("offline", 0)
						end
						return "map-" .. key
					end,
				}
			end)
			expect(calls):toBe(0)
			expect(open("rooms")):toBe("map-rooms")
			local ok, failure = pcall(open, "missing")
			expect(ok):toBe(false)
			expect(failure):toBe("offline")
			expect(calls):toBe(2)
		end)

		it("finds the first live key without reading beyond the page budget", function()
			local read = 0
			local advanced = 0
			local function first(): string?
				read += 1
				return if read == 3 then "receipt" else nil
			end
			local function advance(): boolean
				advanced += 1
				return true
			end
			expect(DataStore.firstKey(2, first, advance)):toBeNil()
			expect(advanced):toBe(1)
			read = 0
			expect(DataStore.firstKey(3, first, advance)):toBe("receipt")
			expect(advanced):toBe(3)
			read = 0
			expect(DataStore.firstKey(5, first, function()
				return false
			end)):toBeNil()
			expect(read):toBe(1)
		end)
		it("retries transient failures on the fake host clock and returns the committed result", function()
			local clock = Engine.clock()
			local retry = DataStore.retryPolicy({ attempts = 4, baseDelay = 0.5, maxDelay = 8 })
			local calls = 0
			local ok, result = retry.run(
				function(): (boolean, string)
					calls += 1
					return calls == 3, if calls == 3 then "committed" else "offline"
				end,
				clock.advance,
				function(): number
					return 1
				end
			)
			expect(ok):toBe(true)
			expect(result):toBe("committed")
			expect(calls):toBe(3)
			expect(clock.clock()):toBe(1.5)
			expect(retry.delay(10, 0.5)):toBe(4)
		end)
		it("exhausted attempts preserve failure instead of claiming a save", function()
			local clock = Engine.clock()
			local retry = DataStore.retryPolicy({ attempts = 4, baseDelay = 0.5, maxDelay = 8 })
			local calls = 0
			local ok, result = retry.run(
				function(): (boolean, string)
					calls += 1
					return false, "offline"
				end,
				clock.advance,
				function(): number
					return 1
				end
			)
			expect(ok):toBe(false)
			expect(result):toBe("offline")
			expect(calls):toBe(4)
			expect(clock.clock()):toBe(3.5)
		end)
	end)
end
