--!strict
--!native

local Bucket = require("../../core/net/internal/bucket")
local RateLimit = require("../../core/net/rate-limit")
local Value = require("../../kernel/value")

type Cost<P> = number | ((P, ...unknown) -> number)
type Options<P> = { lane: RateLimit.Config?, cost: Cost<P>? }
type Arguments = { n: number, [number]: unknown }
export type Notices = { notices: { [string]: number? }, refusing: boolean }
export type Sender = {
	bucket: RateLimit.Bucket,
	lanes: { [number]: RateLimit.Bucket },
	notices: { [string]: number? },
	refusing: boolean,
}
type Roster = { budget: RateLimit.Config, senders: { [string]: Sender }, senderCount: number }

local MIN_COST = 1
local Lanes = {}

local function validBudget(config: RateLimit.Config): boolean
	return Value.finite(config.capacity)
		and config.capacity >= 1
		and Value.finite(config.refillPerSec)
		and config.refillPerSec >= 0
end
Lanes.validBudget = validBudget

local function validCost(cost: unknown, lane: RateLimit.Config): boolean
	return type(cost) == "number" and cost >= MIN_COST and cost <= lane.capacity
end

function Lanes.adopt<P>(options: Options<P>, budget: RateLimit.Config)
	local lane, cost = options.lane, options.cost
	if lane ~= nil then
		lane = table.clone(lane)
		assert(
			validBudget(lane) and lane.capacity <= budget.capacity and lane.refillPerSec <= budget.refillPerSec,
			"lane_invalid"
		)
		options.lane = lane
	end
	assert(cost == nil or (lane ~= nil and (type(cost) ~= "number" or validCost(cost, lane))), "cost_invalid")
end

function Lanes.spend<P>(
	sender: Sender,
	id: number,
	lane: RateLimit.Config,
	cost: Cost<P>?,
	player: P,
	args: Arguments,
	now: number
): string?
	local bucket = sender.lanes[id] or RateLimit.newBucket(lane, now)
	local spend: number? = MIN_COST
	if type(cost) == "function" then
		bucket = table.clone(bucket)
		local ok, weighed = pcall(cost, player, table.unpack(args, 1, args.n))
		spend = if ok and validCost(weighed, lane) then weighed else nil
	elseif cost ~= nil then
		spend = cost
	end
	local accepted = Bucket(bucket, lane, now, spend or MIN_COST)
	sender.lanes[id] = bucket
	if spend == nil then
		return "cost_invalid"
	end
	return if accepted then nil else "lane_limited"
end

function Lanes.senderFor(roster: Roster, key: string, now: number, limit: number): Sender?
	local sender = roster.senders[key]
	if sender ~= nil or roster.senderCount >= limit then
		return sender
	end
	local created: Sender =
		{ bucket = RateLimit.newBucket(roster.budget, now), lanes = {}, notices = {}, refusing = false }
	roster.senders[key] = created
	roster.senderCount += 1
	return created
end

return table.freeze(Lanes)
