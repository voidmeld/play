--!strict
local Bdd = require("@verify/src/bdd")
local Module = require("./debt")
local Verify = require("@verify/src/core")

local function xpForLevel(level: number): number
	return math.max(0, (level - 1) * (level - 1) * 100)
end

local Debt = Module.debt({ startLevel = 6, slice = 0.05 })

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("experience debt on defeat", function()
		it("spares characters below the configured starting level", function()
			for level = 1, 5 do
				expect(Debt.amount(level, xpForLevel(level + 1) - 1, xpForLevel)):toBe(0)
			end
		end)

		it("takes the configured slice of the level span and never drops below the level floor", function()
			for level = 6, 9 do
				local span = xpForLevel(level + 1) - xpForLevel(level)
				local expected = math.floor(span * 0.05 + 0.5)
				expect(expected > 0):toBe(true)
				expect(Debt.amount(level, xpForLevel(level + 1) - 1, xpForLevel)):toBe(expected)
				expect(Debt.amount(level, xpForLevel(level), xpForLevel)):toBe(0)
				expect(Debt.amount(level, xpForLevel(level) + 1, xpForLevel)):toBe(1)
			end
		end)

		it("measures a flat top level by the span below it", function()
			local function capped(level: number): number
				return xpForLevel(math.min(level, 10))
			end
			local span = capped(10) - capped(9)
			expect(Debt.amount(10, capped(10) + span, capped)):toBe(math.floor(span * 0.05 + 0.5))
		end)

		it("charges and refunds without crossing the level floor", function()
			expect(Debt.floor(7, xpForLevel(7) + 10, -50, xpForLevel)):toBe(xpForLevel(7))
			expect(Debt.floor(7, xpForLevel(7) + 10, 40, xpForLevel)):toBe(xpForLevel(7) + 50)
		end)

		it("settles only for a living character within reach of the echo", function()
			expect(Debt.settles(true, 4, 6)):toBe(true)
			expect(Debt.settles(true, 6, 6)):toBe(true)
			expect(Debt.settles(true, 7, 6)):toBe(false)
			expect(Debt.settles(false, 1, 6)):toBe(false)
			expect(Debt.settles(true, nil, 6)):toBe(false)
			expect(Debt.settles(true, math.nan, 6)):toBe(false)
		end)

		it("refuses malformed configuration and non-finite inputs", function()
			expect(pcall(Module.debt, { startLevel = 0, slice = 0.05 })):toBe(false)
			expect(pcall(Module.debt, { startLevel = 6, slice = 2 })):toBe(false)
			expect(Debt.amount(math.nan, 100, xpForLevel)):toBe(0)
			expect(Debt.amount(7, math.huge, xpForLevel)):toBe(0)
			expect(Debt.START_LEVEL):toBe(6)
			expect(Debt.SLICE):toBe(0.05)
		end)
	end)
end
