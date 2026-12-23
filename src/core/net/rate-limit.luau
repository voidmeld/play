--!strict
--!native

local RateLimit = {}

export type Config = {
	capacity: number,
	refillPerSec: number,
}

export type Bucket = {
	tokens: number,
	lastRefill: number,
}

export type KeyedState = { [string]: Bucket }

local function rl_newBucket(cfg: Config, now: number): Bucket
	return { tokens = cfg.capacity, lastRefill = now }
end
RateLimit.newBucket = rl_newBucket

local function rl_tryConsume(bucket: Bucket, cfg: Config, now: number, n: number?): (boolean, Bucket)
	local cost = if n ~= nil then n else 1
	local advanced = now == now and now ~= math.huge and now > bucket.lastRefill
	local at = if advanced then now else bucket.lastRefill
	local refilled = math.min(cfg.capacity, bucket.tokens + (at - bucket.lastRefill) * cfg.refillPerSec)
	if cost ~= cost or cost < 0 or refilled < cost then
		return false, { tokens = refilled, lastRefill = at }
	end
	return true, { tokens = refilled - cost, lastRefill = at }
end
RateLimit.tryConsume = rl_tryConsume

local function rl_consume(state: KeyedState, key: string, cfg: Config, now: number, n: number?): (boolean, KeyedState)
	local bucket = state[key] or rl_newBucket(cfg, now)
	local ok, nextBucket = rl_tryConsume(bucket, cfg, now, n)
	local nextState = table.clone(state)
	nextState[key] = nextBucket
	return ok, nextState
end
RateLimit.consume = rl_consume

return table.freeze(RateLimit)
