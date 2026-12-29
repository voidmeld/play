--!strict
--!native
local Value = require("../../kernel/value")

export type Roll = {
	itemId: string,
	weight: number,
	minCount: number,
	maxCount: number,
}

export type Table = {
	id: string,
	zoneId: string?,
	mobIds: { string },
	rolls: { Roll },
	picks: number?,
}

export type Drop = {
	tableId: string,
	itemId: string,
	count: number,
}

export type Config = { receiptPrefix: string }

local EPOCH_MARKER = "epoch:"

local System = {}
function System.roll(config: Config)
	local receiptPrefix = config.receiptPrefix
	assert(string.find(receiptPrefix, EPOCH_MARKER, 1, true) == nil, "receiptPrefix must not contain the epoch marker")
	local HASH_PRIME_A = 2654435761
	local HASH_PRIME_B = 40503
	local HASH_MODULUS = 2147483647
	local HASH_SPLIT = 65536

	local function multiplyModulo(left: number, right: number): number
		local high = math.floor(right / HASH_SPLIT)
		local low = right % HASH_SPLIT
		return ((left * high) % HASH_MODULUS * HASH_SPLIT + left * low) % HASH_MODULUS
	end

	local function wholeAtLeast(value: unknown, minimum: number): number?
		return Value.whole(value, minimum, math.huge)
	end

	local function validRoll(raw: unknown): Roll?
		local value = Value.raw(raw)
		if value == nil or type(value.itemId) ~= "string" or value.itemId == "" then
			return nil
		end
		local weight = wholeAtLeast(value.weight, 1)
		local minCount = wholeAtLeast(value.minCount, 1)
		local maxCount = wholeAtLeast(value.maxCount, 1)
		if weight == nil or minCount == nil or maxCount == nil or maxCount < minCount then
			return nil
		end
		return { itemId = value.itemId, weight = weight, minCount = minCount, maxCount = maxCount }
	end

	local function mixString(accumulator: number, text: string): number
		local hash = accumulator
		for index = 1, #text do
			hash = (hash * 31 + string.byte(text, index)) % HASH_MODULUS
		end
		return hash
	end

	local function streamFor(tableId: string, mobId: string, actorId: string, tickIndex: number): number
		local hash = multiplyModulo(tickIndex % HASH_MODULUS, HASH_PRIME_B)
		hash = mixString(hash, tableId)
		hash = mixString(hash, mobId)
		hash = mixString(hash, actorId)
		return multiplyModulo(hash, HASH_PRIME_A % HASH_MODULUS)
	end

	local function namesMob(value: unknown, mobId: unknown): boolean
		local raw = Value.raw(value)
		if raw == nil or type(raw.id) ~= "string" or type(raw.mobIds) ~= "table" then
			return false
		end
		for _, candidate in raw.mobIds do
			if candidate == mobId then
				return true
			end
		end
		return false
	end
	local function tableForMob<T>(tables: { T }?, mobId: unknown): T?
		if tables == nil or type(mobId) ~= "string" or mobId == "" then
			return nil
		end
		for _, entry in tables do
			if namesMob(entry, mobId) then
				return entry
			end
		end
		return nil
	end

	local function rollMany(
		id: string,
		pool: { Roll },
		mobId: string,
		actorId: string,
		tick: number,
		picks: number
	): { Drop }
		local drops: { Drop } = {}
		for pick = 1, picks do
			local total = 0
			for _, roll in pool do
				total += roll.weight
			end
			if total <= 0 then
				break
			end
			local stream = streamFor(if pick == 1 then id else ("%s#%d"):format(id, pick), mobId, actorId, tick)
			local target = stream % total
			local running = 0
			for index, roll in pool do
				running += roll.weight
				if target < running then
					local span = roll.maxCount - roll.minCount + 1
					local count = roll.minCount + (math.floor(stream / total) % span)
					table.insert(drops, { tableId = id, itemId = roll.itemId, count = count })
					table.remove(pool, index)
					break
				end
			end
		end
		return drops
	end

	local function rollTable(
		tables: unknown,
		mobId: unknown,
		actorId: unknown,
		tickIndex: unknown,
		single: boolean
	): { Drop }
		local tick = wholeAtLeast(tickIndex, 0)
		if type(actorId) ~= "string" or actorId == "" or type(mobId) ~= "string" or mobId == "" or tick == nil then
			return {}
		end
		for _, value in Value.raw(tables) or {} do
			local entry = if namesMob(value, mobId) then Value.raw(value) else nil
			if entry == nil or type(entry.id) ~= "string" then
				continue
			end
			local pool: { Roll } = {}
			for _, candidate in Value.raw(entry.rolls) or {} do
				local roll = validRoll(candidate)
				if roll ~= nil then
					table.insert(pool, roll)
				end
			end
			local picks = if single then 1 else wholeAtLeast(entry.picks, 1) or 1
			return rollMany(entry.id, pool, mobId, actorId, tick, picks)
		end
		return {}
	end

	local function dropFor(tables: unknown, mobId: unknown, actorId: unknown, tickIndex: unknown): Drop?
		return rollTable(tables, mobId, actorId, tickIndex, true)[1]
	end

	local function dropsFor(tables: unknown, mobId: unknown, actorId: unknown, tickIndex: unknown): { Drop }
		return rollTable(tables, mobId, actorId, tickIndex, false)
	end

	local function receiptFor(
		drop: Drop,
		mobId: string,
		actorId: string,
		tickIndex: number,
		epoch: number?,
		pick: number?
	): string
		local origin = if epoch ~= nil then ("%s%d:"):format(EPOCH_MARKER, epoch) else ""
		local base = ("%s%s%s:%s:%s:%d"):format(receiptPrefix, origin, drop.tableId, mobId, actorId, tickIndex)
		if pick ~= nil and pick > 1 then
			return ("%s:p%d"):format(base, pick)
		end
		return base
	end

	return table.freeze({
		validRoll = validRoll,
		tableForMob = tableForMob,
		dropFor = dropFor,
		dropsFor = dropsFor,
		receiptFor = receiptFor,
	})
end
return table.freeze(System)
