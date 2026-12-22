--!strict

local Net = require("@play/src/core/net")

local budget = { capacity = 2, refillPerSec = 1 }
local request = { itemId = "copper_ore", count = 2 }

local payload = Net.payload.create({
	bounds = { maxArguments = 2, maxEntries = 8, maxDepth = 2, maxString = 16, maxKey = 16 },
})
local decoded = payload.decode("buy", request)
assert(decoded.ok and decoded.value.n == 2 and decoded.value[2] ~= request)
local oversized = payload.decode("buy", request, "extra")
assert(not oversized.ok and oversized.reason == "arguments_exceeded")
local first, afterFirst = Net.rate_limit.consume({}, "player-1", budget, 10)
local second, afterSecond = Net.rate_limit.consume(afterFirst, "player-1", budget, 10)
local third, afterThird = Net.rate_limit.consume(afterSecond, "player-1", budget, 10)
assert(first and second and not third)
local other = Net.rate_limit.consume(afterThird, "player-2", budget, 10)
local refilled = Net.rate_limit.consume(afterThird, "player-1", budget, 11)
assert(other and refilled)

assert(afterFirst["player-1"].tokens == 1 and afterSecond["player-1"].tokens == 0)
assert(afterThird["player-1"].tokens == 0 and afterThird["player-2"] == nil)
local looped: { [string]: unknown } = {}
looped.self = looped
local cyclic = payload.decode(looped)
assert(not cyclic.ok and cyclic.reason == "table_invalid")
local invalid = payload.decode(math.huge)
assert(not invalid.ok and invalid.reason == "number_invalid")
local absent = payload.decode(nil, "tail")
assert(absent.ok and absent.value.n == 2 and absent.value[1] == nil and absent.value[2] == "tail")
local bucket = Net.rate_limit.newBucket(budget, 0)
local spent, drained = Net.rate_limit.tryConsume(bucket, budget, 0, 2)
assert(spent and drained.tokens == 0 and bucket.tokens == 2)
local reversed, held = Net.rate_limit.tryConsume(drained, budget, -5)
assert(not reversed and held.tokens == 0)
