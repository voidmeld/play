--!strict

local Bdd = require("@verify/src/bdd")
local Rating = require("./rating")
local Verify = require("@verify/src/core")

local config: Rating.Config = {
	initial = 1000,
	floor = 600,
	maximumGames = 1000,
	maximumFactor = 40,
	factor = function(standing: Rating.Standing): number
		return if standing.games < 10 then 40 elseif standing.rating >= 1800 then 16 else 24
	end,
}

local function standing(rating: number, games: number, wins: number, losses: number, draws: number): Rating.Standing
	return { rating = rating, games = games, wins = wins, losses = losses, draws = draws }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("rating", function()
		it("starts every player at the initial rating with no results", function()
			local law = Rating.rules(config)
			expect(law.empty()):toEqual(standing(1000, 0, 0, 0, 0))
		end)

		it("gives equal players an even expectation and the favourite more", function()
			expect(Rating.expected(1200, 1200)):toBe(0.5)
			expect(Rating.expected(1400, 1000) > 0.9):toBe(true)
			expect(math.abs(Rating.expected(1400, 1000) + Rating.expected(1000, 1400) - 1) < 1e-9):toBe(true)
		end)

		it("moves both players by the same amount in opposite directions and counts the result", function()
			local law = Rating.rules(config)
			local changes = law.pair(law.empty(), law.empty(), 1)
			expect(changes[1].delta):toBe(20)
			expect(changes[2].delta):toBe(-20)
			expect(changes[1].after):toEqual(standing(1020, 1, 1, 0, 0))
			expect(changes[2].after):toEqual(standing(980, 1, 0, 1, 0))
			expect(changes[1].factor):toBe(40)
			expect(changes[1].clamped):toBe(false)
		end)

		it("scores a draw as half and leaves equal players where they were", function()
			local law = Rating.rules(config)
			local changes = law.pair(law.empty(), law.empty(), nil)
			expect(changes[1].delta):toBe(0)
			expect(changes[1].after.draws):toBe(1)
			expect(changes[2].after.draws):toBe(1)
		end)

		it("uses the smaller factor of the two players", function()
			local law = Rating.rules(config)
			local changes = law.pair(standing(1800, 50, 30, 20, 0), law.empty(), 2)
			expect(changes[1].factor):toBe(16)
			expect(changes[1].delta + changes[2].delta):toBe(0)
		end)

		it("never takes a rating below the floor and reports the clamp", function()
			local law = Rating.rules(config)
			local changes = law.pair(standing(610, 40, 0, 40, 0), standing(610, 40, 40, 0, 0), 2)
			expect(changes[1].after.rating):toBe(600)
			expect(changes[1].delta):toBe(-10)
			expect(changes[1].unclamped):toBe(-12)
			expect(changes[1].clamped):toBe(true)
			expect(changes[2].after.rating):toBe(620)
		end)

		it("reads a stored standing and refuses one whose counts or rating cannot be reached", function()
			local law = Rating.rules(config)
			expect(law.read(standing(1040, 1, 1, 0, 0))):toEqual(standing(1040, 1, 1, 0, 0))
			expect(law.read(standing(1000, 2, 1, 0, 0))):toBeNil()
			expect(law.read(standing(1081, 2, 2, 0, 0))):toBeNil()
			expect(law.read(standing(599, 30, 0, 30, 0))):toBeNil()
			expect(law.read({ rating = 1000, games = 0, wins = 0, losses = 0, draws = 0, extra = 1 })):toBeNil()
			expect(law.read("1000")):toBeNil()
		end)

		it("refuses a factor outside the configured maximum", function()
			local law = Rating.rules({
				initial = config.initial,
				floor = config.floor,
				maximumGames = config.maximumGames,
				maximumFactor = 20,
				factor = config.factor,
			})
			expect(function()
				law.pair(law.empty(), law.empty(), 1)
			end):toThrow()
		end)
	end)
end
