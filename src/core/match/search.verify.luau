--!strict
local Bdd = require("@verify/src/bdd")
local Search = require("./search")
local Verify = require("@verify/src/core")

type Entry = Search.Ticket & { pool: string }
local function ticket(id: string, player: number, rating: number, created: number): Entry
	return { id = id, userId = player, rating = rating, createdAt = created, expiresAt = created + 600, pool = "a" }
end
local config: Search.Config<Entry> = {
	maximumCandidates = 4,
	initialWindow = 100,
	step = 50,
	interval = 30,
	unrestrictedAfter = 180,
	ticket = function(entry: Entry): Search.Ticket
		return entry
	end,
	samePool = function(a: Entry, b: Entry): boolean
		return a.pool == b.pool
	end,
}

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("ranked search", function()
		local law = Search.rules(config)
		it("widens in steps on the longer wait, including the exact distance", function()
			local a, b = ticket("a", 1, 1000, 100), ticket("b", 2, 1150, 110)
			expect(law.window(-1)):toBe(100)
			expect(law.window(179)):toBe(350)
			expect(law.compatible(a, b, 129)):toBe(false)
			expect(law.compatible(a, b, 130)):toBe(true)
			expect(law.compatible(b, a, 130)):toBe(true)
			b.rating = 9000
			expect(law.compatible(a, b, 279)):toBe(false)
			expect(law.compatible(a, b, 280)):toBe(true)
		end)
		it("admits only active, distinct tickets and players from the same pool", function()
			local a, b = ticket("a", 1, 1000, 100), ticket("b", 2, 1000, 110)
			expect(law.active(a, 99)):toBe(false)
			expect(law.active(a, 100)):toBe(true)
			expect(law.compatible(a, b, 109)):toBe(false)
			expect(law.compatible(a, b, 699)):toBe(true)
			expect(law.compatible(a, b, 700)):toBe(false)
			b.pool = "b"
			expect(law.choose(a, { b, ticket("a", 3, 1000, 100), ticket("c", 1, 1000, 100) }, 125, {})):toBe(nil)
		end)
		it("orders by distance, age, player and ticket id without mutating the page", function()
			local a = ticket("a", 1, 1000, 100)
			local near, young, old, tie =
				ticket("n", 4, 1010, 100), ticket("y", 2, 1020, 98), ticket("o", 3, 980, 97), ticket("t", 2, 1020, 97)
			local page = { young, old, tie, near }
			expect(law.choose(a, page, 120, {})):toBe(near)
			expect(law.choose(a, page, 120, { [4] = true })):toBe(tie)
			expect(law.choose(a, { tie, old, young }, 120, {})):toBe(tie)
			expect(law.choose(a, { young, old }, 120, {})):toBe(old)
			local duplicate = ticket("s", 2, 1020, 97)
			expect(law.choose(a, { tie, duplicate }, 120, {})):toBe(duplicate)
			expect(page[1]):toBe(young)
		end)
		it("rejects invalid limits and oversized pages", function()
			local bad = table.clone(config)
			bad.interval = 0
			expect(function()
				Search.rules(bad)
			end):toThrow()
			local a = ticket("a", 1, 1000, 100)
			expect(function()
				law.choose(a, { a, a, a, a, a }, 120, {})
			end):toThrow()
		end)
	end)
end
