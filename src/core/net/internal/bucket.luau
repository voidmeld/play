--!strict
--!native

export type Config = { capacity: number, refillPerSec: number }
export type Bucket = { tokens: number, lastRefill: number }

local function spend(bucket: Bucket, config: Config, now: number, cost: number): boolean
	local last = bucket.lastRefill
	local at = if now == now and now ~= math.huge and now > last then now else last
	local refilled = math.min(config.capacity, bucket.tokens + (at - last) * config.refillPerSec)
	local allowed = not (cost ~= cost or cost < 0 or refilled < cost)
	bucket.tokens = if allowed then refilled - cost else refilled
	bucket.lastRefill = at
	return allowed
end

return spend
