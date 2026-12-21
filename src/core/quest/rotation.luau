--!strict

local Lockout = require("./lockout")
local Value = require("../../kernel/value")

export type Calendar = Lockout.Calendar
export type Schedule = Lockout.Schedule
export type Window = Lockout.Window
export type Pick = (seed: string, poolId: string, period: number, slot: number) -> number
export type Index = (periodStart: number) -> number
export type Pool = { quests: { string }, count: number }
export type Config = {
	seed: string,
	schedule: Schedule,
	pools: { [string]: Pool },
	maxQuests: number,
	cap: number?,
	index: Index?,
	pick: Pick?,
}
export type Offers = {
	period: number,
	periodStart: number,
	resetsAt: number,
	pools: { [string]: { string } },
	quests: { string },
}
export type Record = {
	periodStart: number?,
	accepted: { string },
	completed: { string },
	claimed: { string },
}
export type Roll = {
	record: Record,
	rolled: boolean,
	lapsed: { string },
	abandoned: { string },
	periodStart: number,
	resetsAt: number,
}

type Resolved = { id: string, quests: { string }, domain: { string }, count: number }

local ID_LIMIT = 128
local MAX_WHOLE = 9007199254740991
local PERIOD_LIMIT = MAX_WHOLE - 1
local WORD = 4294967296
local HALF = 65536
local FIELDS: { [string]: boolean } = Value.freezeDeep({
	periodStart = true,
	accepted = true,
	completed = true,
	claimed = true,
})

local Rotation = {}

local function multiply(left: number, right: number): number
	local low = left % HALF
	local high = (left - low) / HALF
	return (low * right + (high * right % HALF) * HALF) % WORD
end

function Rotation.pick(seed: string, poolId: string, period: number, slot: number): number
	local text = string.format("%s|%d|%d|%s", poolId, period, slot, seed)
	local hash = 2166136261
	for index = 1, #text do
		hash = multiply(bit32.bxor(hash, string.byte(text, index)), 16777619)
	end
	hash = multiply(bit32.bxor(hash, bit32.rshift(hash, 16)), 2246822507)
	hash = multiply(bit32.bxor(hash, bit32.rshift(hash, 13)), 3266489909)
	return bit32.bxor(hash, bit32.rshift(hash, 16))
end

function Rotation.empty(): Record
	local record: Record = { accepted = {}, completed = {}, claimed = {} }
	return Value.freezeDeep(record)
end

local function clone(record: Record): Record
	return {
		periodStart = record.periodStart,
		accepted = table.clone(record.accepted),
		completed = table.clone(record.completed),
		claimed = table.clone(record.claimed),
	}
end

function Rotation.rules(config: Config)
	local seed, schedule, maxQuests, cap = config.seed, config.schedule, config.maxQuests, config.cap
	local pick: Pick = config.pick or Rotation.pick
	local index = config.index
	assert(Value.opaque(seed, ID_LIMIT) ~= nil, "invalid seed")
	assert(type(schedule) == "table", "invalid schedule")
	Lockout.window(schedule, 0)
	assert(Value.whole(maxQuests, 1, MAX_WHOLE) ~= nil, "invalid quest bound")
	assert(cap == nil or Value.whole(cap, 1, MAX_WHOLE) ~= nil, "invalid cap")
	assert(type(pick) == "function", "invalid pick")
	assert(index == nil or type(index) == "function", "invalid index")
	assert(schedule.calendar == nil or index ~= nil, "calendar schedule needs index")
	local length, offset = schedule.length or 1, schedule.offset or 0

	local function shuffle(ids: { string }, poolId: string, period: number, base: number): { string }?
		local out = table.clone(ids)
		for slot = #out, 2, -1 do
			local roll = Value.whole(pick(seed, poolId, period, base + slot), 0, MAX_WHOLE)
			if roll == nil then
				return nil
			end
			local other = roll % slot + 1
			out[slot], out[other] = out[other], out[slot]
		end
		return out
	end

	local poolIds: { string } = {}
	for id in config.pools do
		assert(Value.identifier(id, ID_LIMIT) ~= nil, "invalid pool id")
		table.insert(poolIds, id)
	end
	table.sort(poolIds)

	local pools: { Resolved } = {}
	local owner: { [string]: string } = {}
	local offered = 0
	for _, id in poolIds do
		local pool = config.pools[id]
		local listed = Value.dense(pool.quests, MAX_WHOLE)
		assert(listed ~= nil and #listed > 0, "invalid quests of pool " .. id)
		local quests: { string } = {}
		for _, rawQuest in listed do
			local questId = Value.identifier(rawQuest, ID_LIMIT)
			assert(questId ~= nil, "invalid quest id in pool " .. id)
			assert(owner[questId] == nil, "quest " .. questId .. " is pooled twice")
			owner[questId] = id
			table.insert(quests, questId)
		end
		table.sort(quests)
		local count = pool.count
		assert(Value.whole(count, 1, #quests) ~= nil, "invalid count of pool " .. id)
		offered += count
		local domain = quests
		if #quests < count * 3 then
			local order = shuffle(quests, id, 0, #quests)
			assert(order ~= nil, "invalid pick")
			domain = table.move(order, 1, math.max(count, math.ceil(#quests / 2)), 1, {})
			table.sort(domain)
		end
		table.insert(pools, { id = id, quests = quests, domain = domain, count = count })
	end
	assert(#pools > 0, "rotation needs a pool")
	assert(offered <= maxQuests, "pools offer more than the quest bound")

	local function free(pool: Resolved, period: number): { string }?
		local order = shuffle(pool.domain, pool.id, period, 0)
		if order == nil then
			return nil
		end
		return table.move(order, 1, pool.count, 1, {})
	end

	local function chosen(pool: Resolved, period: number): { string }?
		if period % 2 == 0 then
			return free(pool, period)
		end
		local before, after = free(pool, period - 1), free(pool, period + 1)
		local order = shuffle(pool.quests, pool.id, period, 0)
		if before == nil or after == nil or order == nil then
			return nil
		end
		local out: { string } = {}
		for _, questId in order do
			if #out < pool.count and table.find(before, questId) == nil and table.find(after, questId) == nil then
				table.insert(out, questId)
			end
		end
		for _, questId in order do
			if #out < pool.count and table.find(out, questId) == nil then
				table.insert(out, questId)
			end
		end
		return out
	end

	local function periodOf(periodStart: number): number?
		if index ~= nil then
			return Value.whole(index(periodStart), -PERIOD_LIMIT, PERIOD_LIMIT)
		end
		return Value.whole(math.floor((periodStart - offset) / length + 0.5), -PERIOD_LIMIT, PERIOD_LIMIT)
	end

	local function offers(now: number): (Offers?, string?)
		local window, reason = Lockout.window(schedule, now)
		if window == nil then
			return nil, reason
		end
		local period = periodOf(window.periodStart)
		if period == nil then
			return nil, "period_invalid"
		end
		local byPool: { [string]: { string } } = {}
		local quests: { string } = {}
		for _, pool in pools do
			local picks = chosen(pool, period)
			if picks == nil then
				return nil, "pick_invalid"
			end
			byPool[pool.id] = picks
			table.move(picks, 1, #picks, #quests + 1, quests)
		end
		return Value.freezeDeep({
			period = period,
			periodStart = window.periodStart,
			resetsAt = window.resetsAt,
			pools = byPool,
			quests = quests,
		}),
			nil
	end

	local function current(record: Record, questId: string, now: number): string?
		local offer, reason = offers(now)
		if offer == nil then
			return reason
		end
		if record.periodStart ~= offer.periodStart then
			return "period_stale"
		end
		if table.find(offer.quests, questId) == nil then
			return "not_offered"
		end
		return nil
	end

	local function copy(raw: unknown): (Record?, string?)
		local data = Value.record(raw, FIELDS)
		if data == nil then
			return nil, "record_invalid"
		end
		local seen: { [string]: boolean } = {}
		local total = 0
		local function list(value: unknown): ({ string }?, string?)
			local dense = Value.dense(value, maxQuests)
			if dense == nil then
				return nil, "record_invalid"
			end
			local out: { string } = {}
			for _, rawQuest in dense do
				local questId = Value.identifier(rawQuest, ID_LIMIT)
				if questId == nil or seen[questId] then
					return nil, "quest_invalid"
				end
				seen[questId] = true
				total += 1
				table.insert(out, questId)
			end
			return out, nil
		end
		local accepted, acceptedReason = list(data.accepted)
		if accepted == nil then
			return nil, acceptedReason
		end
		local completed, completedReason = list(data.completed)
		if completed == nil then
			return nil, completedReason
		end
		local claimed, claimedReason = list(data.claimed)
		if claimed == nil then
			return nil, claimedReason
		end
		if total > maxQuests then
			return nil, "quests_full"
		end
		local periodStart: number? = nil
		local rawStart = data.periodStart
		if type(rawStart) == "number" and Value.finite(rawStart) then
			periodStart = rawStart
		elseif rawStart ~= nil or total > 0 then
			return nil, "record_invalid"
		end
		return Value.freezeDeep({
			periodStart = periodStart,
			accepted = accepted,
			completed = completed,
			claimed = claimed,
		}),
			nil
	end

	local function roll(record: Record, now: number): (Roll?, string?)
		local window, reason = Lockout.window(schedule, now)
		if window == nil then
			return nil, reason
		end
		if record.periodStart == window.periodStart then
			return Value.freezeDeep({
				record = clone(record),
				rolled = false,
				lapsed = {},
				abandoned = {},
				periodStart = window.periodStart,
				resetsAt = window.resetsAt,
			}),
				nil
		end
		local fresh: Record = { periodStart = window.periodStart, accepted = {}, completed = {}, claimed = {} }
		return Value.freezeDeep({
			record = fresh,
			rolled = true,
			lapsed = table.clone(record.completed),
			abandoned = table.clone(record.accepted),
			periodStart = window.periodStart,
			resetsAt = window.resetsAt,
		}),
			nil
	end

	local function accept(record: Record, questId: string, now: number): (Record?, string?)
		local reason = current(record, questId, now)
		if reason ~= nil then
			return nil, reason
		end
		if table.find(record.accepted, questId) ~= nil then
			return nil, "already_accepted"
		end
		if table.find(record.completed, questId) ~= nil or table.find(record.claimed, questId) ~= nil then
			return nil, "already_completed"
		end
		if #record.accepted + #record.completed + #record.claimed >= maxQuests then
			return nil, "quests_full"
		end
		local out = clone(record)
		table.insert(out.accepted, questId)
		return Value.freezeDeep(out), nil
	end

	local function complete(record: Record, questId: string, now: number): (Record?, string?)
		local reason = current(record, questId, now)
		if reason ~= nil then
			return nil, reason
		end
		if table.find(record.completed, questId) ~= nil or table.find(record.claimed, questId) ~= nil then
			return nil, "already_completed"
		end
		local held = table.find(record.accepted, questId)
		if held == nil then
			return nil, "not_accepted"
		end
		if cap ~= nil and #record.completed + #record.claimed >= cap then
			return nil, "cap_reached"
		end
		local out = clone(record)
		table.remove(out.accepted, held)
		table.insert(out.completed, questId)
		return Value.freezeDeep(out), nil
	end

	local function claim(record: Record, questId: string, now: number): (Record?, string?)
		local reason = current(record, questId, now)
		if reason ~= nil then
			return nil, reason
		end
		if table.find(record.claimed, questId) ~= nil then
			return nil, "already_claimed"
		end
		local held = table.find(record.completed, questId)
		if held == nil then
			return nil, "not_completed"
		end
		local out = clone(record)
		table.remove(out.completed, held)
		table.insert(out.claimed, questId)
		return Value.freezeDeep(out), nil
	end

	return table.freeze({
		empty = Rotation.empty,
		copy = copy,
		offers = offers,
		roll = roll,
		accept = accept,
		complete = complete,
		claim = claim,
	})
end

return table.freeze(Rotation)
