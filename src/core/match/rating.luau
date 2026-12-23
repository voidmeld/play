--!strict
--!native

local Value = require("../../kernel/value")

export type Standing = { rating: number, games: number, wins: number, losses: number, draws: number }
export type Change = {
	before: Standing,
	after: Standing,
	delta: number,
	unclamped: number,
	clamped: boolean,
	factor: number,
	expected: number,
}
export type Config = {
	initial: number,
	floor: number,
	maximumGames: number,
	maximumFactor: number,
	factor: (standing: Standing) -> number,
}

local Rating = {}

local function whole(value: number, low: number, name: string)
	assert(Value.whole(value, low, math.huge) ~= nil and value < math.huge, "invalid " .. name)
end

function Rating.expected(first: number, second: number): number
	return 1 / (1 + 10 ^ ((second - first) / 400))
end

function Rating.rules(config: Config)
	whole(config.floor, -math.huge, "floor")
	whole(config.initial, config.floor, "initial rating")
	whole(config.maximumGames, 1, "maximum games")
	whole(config.maximumFactor, 1, "maximum factor")

	local function empty(): Standing
		return { rating = config.initial, games = 0, wins = 0, losses = 0, draws = 0 }
	end

	local function read(value: unknown): Standing?
		local data =
			Value.record(value, { rating = true, games = true, wins = true, losses = true, draws = true }, true)
		if data == nil then
			return nil
		end
		local games = Value.whole(data.games, 0, config.maximumGames)
		if games == nil then
			return nil
		end
		local wins = Value.whole(data.wins, 0, games)
		local losses = Value.whole(data.losses, 0, games)
		local draws = Value.whole(data.draws, 0, games)
		local reach = config.maximumFactor * games
		local rating = Value.whole(data.rating, math.max(config.floor, config.initial - reach), config.initial + reach)
		if wins == nil or losses == nil or draws == nil or rating == nil or wins + losses + draws ~= games then
			return nil
		end
		return { rating = rating, games = games, wins = wins, losses = losses, draws = draws }
	end

	local function factorOf(standing: Standing): number
		local factor = config.factor(standing)
		assert(Value.whole(factor, 1, config.maximumFactor) ~= nil, "factor must be a whole number up to the maximum")
		return factor
	end

	local function change(
		standing: Standing,
		expected: number,
		score: number,
		factor: number,
		unclamped: number,
		delta: number
	): Change
		assert(standing.games < config.maximumGames, "the standing has reached the maximum games")
		local after = table.clone(standing)
		after.rating = standing.rating + delta
		after.games += 1
		after.wins += if score == 1 then 1 else 0
		after.draws += if score == 0.5 then 1 else 0
		after.losses += if score == 0 then 1 else 0
		return {
			before = table.clone(standing),
			after = after,
			delta = delta,
			unclamped = unclamped,
			clamped = delta ~= unclamped,
			factor = factor,
			expected = expected,
		}
	end

	local function pair(first: Standing, second: Standing, winner: number?): { Change }
		assert(winner == nil or winner == 1 or winner == 2, "winner must be 1, 2 or nil for a draw")
		local expectation = Rating.expected(first.rating, second.rating)
		local score = if winner == nil then 0.5 elseif winner == 1 then 1 else 0
		local factor = math.min(factorOf(first), factorOf(second))
		local difference = factor * (score - expectation)
		local unclamped = math.sign(difference) * math.round(math.abs(difference))
		local delta = math.clamp(unclamped, config.floor - first.rating, second.rating - config.floor)
		return {
			change(first, expectation, score, factor, unclamped, delta),
			change(second, 1 - expectation, 1 - score, factor, -unclamped, -delta),
		}
	end

	return table.freeze({ empty = empty, read = read, pair = pair, expected = Rating.expected })
end

return table.freeze(Rating)
