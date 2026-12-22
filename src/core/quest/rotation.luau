--!strict

local Lockout = require("./lockout")
local Value = require("../../kernel/value")

export type Calendar = Lockout.Calendar
export type Schedule = Lockout.Schedule
export type Window = Lockout.Window
export type Pick = (seed: string, poolId: string, lap: number, slot: number) -> number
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
	period: number?,
	resetsAt: number?,
	accepted: { string },
	completed: { string },
	claimed: { string },
}
export type Roll = {
	record: Record,
	rolled: boolean,
	lapsed: { string },
	abandoned: { string },
	period: number,
	periodStart: number,
	resetsAt: number,
}

type Resolved = { id: string, quests: { string }, count: number, hands: number, spare: number, order: { string }? }

local ID_LIMIT = 128
local MAX_WHOLE = 9007199254740991
local PERIOD_LIMIT = MAX_WHOLE - 1
local WORD = 4294967296
local HALF = 65536
local FIELDS: { [string]: boolean } = Value.freezeDeep({
	period = true,
	resetsAt = true,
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

function Rotation.pick(seed: string, poolId: string, lap: number, slot: number): number
	local text = string.format("%s|%d|%d|%s", poolId, lap, slot, seed)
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
		period = record.period,
		resetsAt = record.resetsAt,
		accepted = table.clone(record.accepted),
		completed = table.clone(record.completed),
		claimed = table.clone(record.claimed),
	}
end

function Rotation.rules(config: Config)
	local seed, maxQuests, cap = config.seed, config.maxQuests, config.cap
	local pick: Pick = config.pick or Rotation.pick
	local index = config.index
	assert(Value.opaque(seed, ID_LIMIT) ~= nil, "invalid seed")
	assert(type(config.schedule) == "table", "invalid schedule")
	local schedule: Schedule = table.clone(config.schedule)
	Lockout.window(schedule, 0)
	assert(Value.whole(maxQuests, 1, MAX_WHOLE) ~= nil, "invalid quest bound")
	assert(cap == nil or Value.whole(cap, 1, MAX_WHOLE) ~= nil, "invalid cap")
	assert(type(pick) == "function", "invalid pick")
	assert(index == nil or type(index) == "function", "invalid index")
	assert(schedule.calendar == nil or index ~= nil, "calendar schedule needs index")
	local length, offset = schedule.length or 1, schedule.offset or 0

	local function shuffle(ids: { string }, poolId: string, lap: number): { string }?
		local out = table.clone(ids)
		for slot = #out, 2, -1 do
			local roll = Value.whole(pick(seed, poolId, lap, slot), 0, MAX_WHOLE)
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
		local order = shuffle(quests, id, 0)
		assert(order ~= nil, "invalid pick")
		local hands = math.ceil(#quests / count)
		table.insert(pools, {
			id = id,
			quests = quests,
			count = count,
			hands = hands,
			spare = hands * count - #quests,
			order = if #quests < count * 3 then order else nil,
		})
	end
	assert(#pools > 0, "rotation needs a pool")
	assert(offered <= maxQuests, "pools offer more than the quest bound")

	local function even(pool: Resolved, lap: number): { string }?
		local slots = shuffle(pool.quests, pool.id, lap)
		if slots == nil then
			return nil
		end
		return table.move(slots, 1, pool.spare, #slots + 1, slots)
	end

	local function odd(pool: Resolved, lap: number): { string }?
		local before, after = even(pool, lap - 1), even(pool, lap + 1)
		local order = shuffle(pool.quests, pool.id, lap)
		if before == nil or after == nil or order == nil then
			return nil
		end
		local count, total = pool.count, pool.hands * pool.count
		local leading: { [string]: boolean } = {}
		local trailing: { [string]: boolean } = {}
		for slot = 1, count do
			leading[before[total - count + slot]] = true
			trailing[after[slot]] = true
		end
		local last: { string } = {}
		local placed: { [string]: boolean } = {}
		for position = #order, 1, -1 do
			local questId = order[position]
			if #last < count - pool.spare and not trailing[questId] then
				table.insert(last, questId)
				placed[questId] = true
			end
		end
		local slots: { string } = {}
		for _, questId in order do
			if #slots < count and not leading[questId] and not placed[questId] then
				table.insert(slots, questId)
				placed[questId] = true
			end
		end
		for _, questId in order do
			if not placed[questId] then
				table.insert(slots, questId)
			end
		end
		table.move(last, 1, #last, #slots + 1, slots)
		for position = 1, #order do
			local questId = slots[position]
			if #slots < total and not trailing[questId] then
				table.insert(slots, questId)
			end
		end
		return slots
	end

	local function deal(pool: Resolved, period: number): { string }?
		local count, order = pool.count, pool.order
		local picks: { string } = {}
		if order ~= nil then
			local start = (period % #order) * count
			for slot = 1, count do
				picks[slot] = order[(start + slot - 1) % #order + 1]
			end
			return picks
		end
		local hand = period % pool.hands
		local lap = (period - hand) / pool.hands
		local slots = if lap % 2 == 0 then even(pool, lap) else odd(pool, lap)
		if slots == nil then
			return nil
		end
		return table.move(slots, hand * count + 1, hand * count + count, 1, picks)
	end

	local function locate(now: number): (Window?, number, string?)
		local window, reason = Lockout.window(schedule, now)
		if window == nil then
			return nil, 0, reason
		end
		local period: number?
		if index ~= nil then
			period = Value.whole(index(window.periodStart), -PERIOD_LIMIT, PERIOD_LIMIT)
		else
			local number = math.floor((window.periodStart - offset) / length + 0.5)
			period = Value.whole(number, -PERIOD_LIMIT, PERIOD_LIMIT)
		end
		if period == nil then
			return nil, 0, "period_invalid"
		end
		return window, period, nil
	end

	local function offers(now: number): (Offers?, string?)
		local window, period, reason = locate(now)
		if window == nil then
			return nil, reason
		end
		local byPool: { [string]: { string } } = {}
		local quests: { string } = {}
		for _, pool in pools do
			local picks = deal(pool, period)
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

	local function standing(record: Record, now: number): (Window?, number, string?, boolean)
		local window, period, reason = locate(now)
		if window == nil then
			return nil, 0, reason, false
		end
		local held, resetsAt = record.period, record.resetsAt
		if held == nil or resetsAt == nil or held < period then
			return window, period, nil, false
		end
		if held == period then
			return window, period, nil, true
		end
		if now < resetsAt then
			return nil, 0, "period_ahead", false
		end
		return window, period, nil, false
	end

	local function current(record: Record, now: number): string?
		local window, _, reason, live = standing(record, now)
		if window == nil then
			return reason or "clock_invalid"
		end
		return if live then nil else "period_stale"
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
		local period: number? = nil
		local resetsAt: number? = nil
		local rawPeriod, rawReset = data.period, data.resetsAt
		if rawPeriod ~= nil or rawReset ~= nil then
			period = Value.whole(rawPeriod, -PERIOD_LIMIT, PERIOD_LIMIT)
			if period == nil or type(rawReset) ~= "number" or not Value.finite(rawReset) then
				return nil, "record_invalid"
			end
			resetsAt = rawReset
		elseif total > 0 then
			return nil, "record_invalid"
		end
		return Value.freezeDeep({
			period = period,
			resetsAt = resetsAt,
			accepted = accepted,
			completed = completed,
			claimed = claimed,
		}),
			nil
	end

	local function roll(record: Record, now: number): (Roll?, string?)
		local window, period, reason, live = standing(record, now)
		if window == nil then
			return nil, reason
		end
		if live then
			return Value.freezeDeep({
				record = clone(record),
				rolled = false,
				lapsed = {},
				abandoned = {},
				period = period,
				periodStart = window.periodStart,
				resetsAt = window.resetsAt,
			}),
				nil
		end
		local fresh: Record = {
			period = period,
			resetsAt = window.resetsAt,
			accepted = {},
			completed = {},
			claimed = {},
		}
		return Value.freezeDeep({
			record = fresh,
			rolled = true,
			lapsed = table.clone(record.completed),
			abandoned = table.clone(record.accepted),
			period = period,
			periodStart = window.periodStart,
			resetsAt = window.resetsAt,
		}),
			nil
	end

	local function accept(record: Record, questId: string, now: number): (Record?, string?)
		local reason = current(record, now)
		if reason ~= nil then
			return nil, reason
		end
		if table.find(record.accepted, questId) ~= nil then
			return nil, "already_accepted"
		end
		if table.find(record.completed, questId) ~= nil or table.find(record.claimed, questId) ~= nil then
			return nil, "already_completed"
		end
		local offer, offerReason = offers(now)
		if offer == nil then
			return nil, offerReason
		end
		if table.find(offer.quests, questId) == nil then
			return nil, "not_offered"
		end
		if #record.accepted + #record.completed + #record.claimed >= maxQuests then
			return nil, "quests_full"
		end
		local out = clone(record)
		table.insert(out.accepted, questId)
		return Value.freezeDeep(out), nil
	end

	local function complete(record: Record, questId: string, now: number): (Record?, string?)
		local reason = current(record, now)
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
		local reason = current(record, now)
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
