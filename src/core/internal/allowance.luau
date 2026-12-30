--!strict
--!native

export type Config = {
	read accountingPrefix: string,
	read allowanceUnits: number,
	read allowanceSec: number,
}
type Buckets = { [string]: number }

local Allowance = {}

local function accounting(config: Config, key: string, suffix: string): (string?, string?)
	local prefix = config.accountingPrefix
	if string.sub(key, 1, #prefix) ~= prefix then
		return nil, nil
	end
	local first, second = string.match(key, "^" .. suffix .. "$", #prefix + 1)
	return first, second
end

local function clock(config: Config, buckets: Buckets, atSec: number): number
	local current = atSec
	for key in buckets do
		current = math.max(current, tonumber((accounting(config, key, "clock:(%d+)"))) or current)
	end
	return current
end

function Allowance.remaining(config: Config, buckets: Buckets, group: string, atSec: number): number
	local current = clock(config, buckets, atSec)
	local spent = 0
	for key, count in buckets do
		local kind, stamp = accounting(config, key, "([^:]+):(%d+):%d+")
		local time = tonumber(stamp)
		if kind == group and time ~= nil and time > current - config.allowanceSec then
			spent += count
		end
	end
	return math.max(0, config.allowanceUnits - spent)
end

function Allowance.credit(
	config: Config,
	buckets: Buckets,
	limit: number,
	group: string,
	atSec: number,
	awarded: number
)
	local current = clock(config, buckets, atSec)
	for key in buckets do
		local stamp = tonumber((accounting(config, key, "[^:]+:(%d+):%d+")))
		if accounting(config, key, "clock:%d+") ~= nil or (stamp ~= nil and stamp <= current - config.allowanceSec) then
			buckets[key] = nil
		end
	end
	buckets[config.accountingPrefix .. "clock:" .. current] = 1
	local slot = 1
	while awarded > 0 do
		local key = config.accountingPrefix .. group .. ":" .. current .. ":" .. slot
		local held = buckets[key] or 0
		local credit = math.min(limit - held, awarded)
		if credit > 0 then
			buckets[key] = held + credit
			awarded -= credit
		end
		slot += 1
	end
end

return table.freeze(Allowance)
