--!strict

local Value = require("../../kernel/value")

export type Criterion = { key: string, threshold: number }
export type Achievement = {
	criteria: { Criterion },
	points: number?,
	requires: { string }?,
	hidden: boolean?,
}
export type Config = {
	catalog: { [string]: Achievement },
	order: { string }?,
	maxAchievements: number,
	maxCounter: number,
	maxReceipts: number,
	ignoreUnknown: boolean?,
}
export type Record = {
	counters: { [string]: number },
	unlocked: { [string]: string },
	receipts: { string },
}
export type Outcome = { record: Record, unlocked: { string }, replayed: boolean, applied: number }
export type Progress = { key: string, value: number, threshold: number, met: boolean }
export type Row = {
	id: string?,
	masked: boolean,
	hidden: boolean,
	unlocked: boolean,
	available: boolean,
	receiptId: string?,
	points: number,
	criteria: { Progress },
}
export type Projection = { rows: { Row }, points: number, possible: number, unlocked: number, total: number }

type Entry = { id: string, criteria: { Criterion }, points: number, requires: { string }, hidden: boolean }

local ID_LIMIT = 128
local MAX_WHOLE = 9007199254740991
local MAX_CRITERIA = 32
local RECEIPT_LIMIT = 4096
local FIELDS: { [string]: boolean } = Value.freezeDeep({ counters = true, unlocked = true, receipts = true })

local Achievements = {}

function Achievements.empty(): Record
	return Value.freezeDeep({ counters = {}, unlocked = {}, receipts = {} })
end

local function clone(record: Record): Record
	return {
		counters = table.clone(record.counters),
		unlocked = table.clone(record.unlocked),
		receipts = table.clone(record.receipts),
	}
end

function Achievements.rules(config: Config)
	local maxAchievements, maxCounter, maxReceipts = config.maxAchievements, config.maxCounter, config.maxReceipts
	local ignoreUnknown = config.ignoreUnknown == true
	assert(Value.whole(maxAchievements, 1, MAX_WHOLE) ~= nil, "invalid achievement bound")
	assert(Value.whole(maxCounter, 1, MAX_WHOLE) ~= nil, "invalid counter bound")
	assert(Value.whole(maxReceipts, 1, RECEIPT_LIMIT) ~= nil, "invalid receipt bound")
	assert(config.ignoreUnknown == nil or type(config.ignoreUnknown) == "boolean", "invalid unknown key flag")
	local maxUntracked = maxAchievements * MAX_CRITERIA

	local ids: { string } = {}
	for id in config.catalog do
		assert(Value.identifier(id, ID_LIMIT) ~= nil, "invalid achievement id")
		table.insert(ids, id)
	end
	assert(#ids <= maxAchievements, "catalog passes the achievement bound")
	local listed = config.order
	if listed ~= nil then
		local dense = Value.dense(listed, #ids)
		assert(dense ~= nil and #dense == #ids, "order must list every achievement once")
		local placed: { [string]: boolean } = {}
		ids = {}
		for _, rawId in dense do
			local id = Value.identifier(rawId, ID_LIMIT)
			assert(id ~= nil and config.catalog[id] ~= nil and not placed[id], "order must list every achievement once")
			placed[id] = true
			table.insert(ids, id)
		end
	else
		table.sort(ids)
	end

	local tracked: { [string]: boolean } = {}
	local entries: { [string]: Entry } = {}
	local ordered: { Entry } = {}
	for _, id in ids do
		local achievement = config.catalog[id]
		local rawCriteria = Value.dense(achievement.criteria, MAX_CRITERIA)
		assert(rawCriteria ~= nil, "invalid criteria of achievement " .. id)
		local criteria: { Criterion } = {}
		local keyed: { [string]: boolean } = {}
		for _, criterion in achievement.criteria do
			local key = Value.identifier(criterion.key, ID_LIMIT)
			assert(key ~= nil and not keyed[key], "invalid criterion key of achievement " .. id)
			assert(Value.whole(criterion.threshold, 1, maxCounter) ~= nil, "invalid threshold of achievement " .. id)
			keyed[key] = true
			tracked[key] = true
			table.insert(criteria, { key = key, threshold = criterion.threshold })
		end
		local points = achievement.points
		assert(points == nil or Value.whole(points, 0, MAX_WHOLE) ~= nil, "invalid points of achievement " .. id)
		local hidden = achievement.hidden
		assert(hidden == nil or type(hidden) == "boolean", "invalid hidden flag of achievement " .. id)
		local requires: { string } = {}
		local rawRequires = Value.dense(achievement.requires or {}, maxAchievements)
		assert(rawRequires ~= nil, "invalid prerequisites of achievement " .. id)
		for _, rawId in rawRequires do
			local required = Value.identifier(rawId, ID_LIMIT)
			assert(required ~= nil and config.catalog[required] ~= nil, "unknown prerequisite of achievement " .. id)
			assert(table.find(requires, required) == nil, "repeated prerequisite of achievement " .. id)
			table.insert(requires, required)
		end
		assert(#criteria > 0 or #requires > 0, "achievement " .. id .. " needs a criterion or a prerequisite")
		local entry: Entry = {
			id = id,
			criteria = criteria,
			points = points or 0,
			requires = requires,
			hidden = hidden == true,
		}
		entries[id] = entry
		table.insert(ordered, entry)
	end

	local visit: { [string]: number } = {}
	local function walk(id: string)
		assert(visit[id] ~= 1, "prerequisite cycle through achievement " .. id)
		if visit[id] == 2 then
			return
		end
		visit[id] = 1
		for _, required in entries[id].requires do
			walk(required)
		end
		visit[id] = 2
	end
	for _, id in ids do
		walk(id)
	end

	local function available(unlocked: { [string]: string }, entry: Entry): boolean
		for _, required in entry.requires do
			if unlocked[required] == nil then
				return false
			end
		end
		return true
	end

	local function met(counters: { [string]: number }, entry: Entry): boolean
		for _, criterion in entry.criteria do
			if (counters[criterion.key] or 0) < criterion.threshold then
				return false
			end
		end
		return true
	end

	local function settle(out: Record, receiptId: string): { string }
		local fresh: { [string]: boolean } = {}
		local changed = true
		while changed do
			changed = false
			for _, entry in ordered do
				if out.unlocked[entry.id] == nil and met(out.counters, entry) and available(out.unlocked, entry) then
					out.unlocked[entry.id] = receiptId
					fresh[entry.id] = true
					changed = true
				end
			end
		end
		local list: { string } = {}
		for _, entry in ordered do
			if fresh[entry.id] then
				table.insert(list, entry.id)
			end
		end
		return list
	end

	local function outcome(record: Record, unlocked: { string }, replayed: boolean, applied: number): Outcome
		return Value.freezeDeep({ record = record, unlocked = unlocked, replayed = replayed, applied = applied })
	end

	local function copy(raw: unknown): (Record?, string?)
		local data = Value.record(raw, FIELDS, true)
		if data == nil or Value.hasMetatable(data.counters) or Value.hasMetatable(data.unlocked) then
			return nil, "record_invalid"
		end
		local rawCounters, rawUnlocked = Value.raw(data.counters), Value.raw(data.unlocked)
		local rawReceipts = Value.dense(data.receipts, RECEIPT_LIMIT)
		if rawCounters == nil or rawUnlocked == nil then
			return nil, "record_invalid"
		end
		if rawReceipts == nil then
			return nil, "receipts_invalid"
		end
		local counters: { [string]: number } = {}
		local untracked = 0
		for rawKey, rawValue in rawCounters do
			local key = Value.identifier(rawKey, ID_LIMIT)
			local value = Value.whole(rawValue, 0, MAX_WHOLE)
			if key == nil or value == nil then
				return nil, "counter_invalid"
			end
			if value > 0 then
				counters[key] = value
				if not tracked[key] then
					untracked += 1
				end
			end
		end
		local unlocked: { [string]: string } = {}
		local unlisted = 0
		for rawId, rawReceipt in rawUnlocked do
			local id = Value.identifier(rawId, ID_LIMIT)
			local receiptId = Value.opaque(rawReceipt, ID_LIMIT)
			if id == nil or receiptId == nil then
				return nil, "unlocked_invalid"
			end
			unlocked[id] = receiptId
			if entries[id] == nil then
				unlisted += 1
			end
		end
		local receipts: { string } = {}
		local seen: { [string]: boolean } = {}
		for _, rawReceipt in rawReceipts do
			local receiptId = Value.opaque(rawReceipt, ID_LIMIT)
			if receiptId == nil or seen[receiptId] then
				return nil, "receipts_invalid"
			end
			seen[receiptId] = true
			table.insert(receipts, receiptId)
		end
		if untracked > maxUntracked then
			return nil, "counters_full"
		end
		if unlisted > maxAchievements then
			return nil, "unlocked_full"
		end
		local surplus = #receipts - maxReceipts
		if surplus > 0 then
			receipts = table.move(receipts, surplus + 1, #receipts, 1, {})
		end
		return Value.freezeDeep({ counters = counters, unlocked = unlocked, receipts = receipts }), nil
	end

	local function prune(source: Record): Record
		local out: Record = { counters = {}, unlocked = {}, receipts = table.clone(source.receipts) }
		for key, value in source.counters do
			if tracked[key] then
				out.counters[key] = value
			end
		end
		for id, receiptId in source.unlocked do
			if entries[id] ~= nil then
				out.unlocked[id] = receiptId
			end
		end
		return Value.freezeDeep(out)
	end

	local function record(source: Record, key: string, amount: number, receiptId: string): (Outcome?, string?)
		if Value.opaque(receiptId, ID_LIMIT) == nil then
			return nil, "receipt_invalid"
		end
		if Value.whole(amount, 1, MAX_WHOLE) == nil then
			return nil, "amount_invalid"
		end
		if not tracked[key] then
			if ignoreUnknown then
				return outcome(clone(source), {}, false, 0), nil
			end
			return nil, "key_unknown"
		end
		if table.find(source.receipts, receiptId) ~= nil then
			return outcome(clone(source), {}, true, 0), nil
		end
		local out = clone(source)
		local held = out.counters[key] or 0
		local applied = math.min(amount, math.max(0, maxCounter - held))
		out.counters[key] = held + applied
		table.insert(out.receipts, receiptId)
		while #out.receipts > maxReceipts do
			table.remove(out.receipts, 1)
		end
		return outcome(out, settle(out, receiptId), false, applied), nil
	end

	local function set(source: Record, key: string, value: number, receiptId: string): (Outcome?, string?)
		if Value.opaque(receiptId, ID_LIMIT) == nil then
			return nil, "receipt_invalid"
		end
		if Value.whole(value, 0, MAX_WHOLE) == nil then
			return nil, "value_invalid"
		end
		if not tracked[key] then
			if ignoreUnknown then
				return outcome(clone(source), {}, false, 0), nil
			end
			return nil, "key_unknown"
		end
		local out = clone(source)
		local held = out.counters[key] or 0
		local raised = math.max(held, math.min(value, maxCounter))
		if raised > held then
			out.counters[key] = raised
		end
		return outcome(out, settle(out, receiptId), false, raised - held), nil
	end

	local function points(source: Record): number
		local total = 0
		for _, entry in ordered do
			if source.unlocked[entry.id] ~= nil then
				total += entry.points
			end
		end
		return total
	end

	local function project(source: Record): Projection
		local rows: { Row } = {}
		local possible, count = 0, 0
		for _, entry in ordered do
			local receiptId = source.unlocked[entry.id]
			if entry.hidden and receiptId == nil then
				table.insert(rows, {
					masked = true,
					hidden = true,
					unlocked = false,
					available = false,
					points = 0,
					criteria = {},
				})
				continue
			end
			local criteria: { Progress } = {}
			for _, criterion in entry.criteria do
				local value = source.counters[criterion.key] or 0
				table.insert(criteria, {
					key = criterion.key,
					value = value,
					threshold = criterion.threshold,
					met = value >= criterion.threshold,
				})
			end
			possible += entry.points
			if receiptId ~= nil then
				count += 1
			end
			table.insert(rows, {
				id = entry.id,
				masked = false,
				hidden = entry.hidden,
				unlocked = receiptId ~= nil,
				available = available(source.unlocked, entry),
				receiptId = receiptId,
				points = entry.points,
				criteria = criteria,
			})
		end
		return Value.freezeDeep({
			rows = rows,
			points = points(source),
			possible = possible,
			unlocked = count,
			total = #ordered,
		})
	end

	return table.freeze({
		empty = Achievements.empty,
		copy = copy,
		prune = prune,
		record = record,
		set = set,
		project = project,
		points = points,
	})
end

return table.freeze(Achievements)
