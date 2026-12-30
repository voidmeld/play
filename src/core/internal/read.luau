--!strict
--!native

local Codec = require("../../kernel/codec")
local Value = require("../../kernel/value")

export type Raw = Value.Raw
export type Decode<T> = (unknown) -> T?

local REFUSED = table.freeze({})

local Read = {}

function Read.need<V>(field: V?): V
	if field == nil then
		error(REFUSED, 0)
	end
	return field
end

function Read.check(accepted: boolean)
	if not accepted then
		error(REFUSED, 0)
	end
end

function Read.demand(needed: Codec.RequireField, accepted: boolean, reason: string)
	needed(if accepted then true else nil, reason)
end

function Read.from<T>(raw: Raw?, build: (Raw) -> T): T?
	if raw == nil then
		return nil
	end
	local ok, built = pcall(build, raw)
	if ok then
		return built
	end
	if built ~= REFUSED then
		error(built, 0)
	end
	return nil
end

function Read.recordWith(
	value: unknown,
	required: { [string]: boolean },
	optional: { [string]: boolean }?,
	plain: boolean?
): Raw?
	if plain ~= false and Value.hasMetatable(value) then
		return nil
	end
	local raw = Value.raw(value)
	local missing = Read.count(required)
	for key in raw or {} do
		if type(key) ~= "string" then
			return nil
		elseif required[key] == true then
			missing -= 1
		elseif optional == nil or optional[key] == nil then
			return nil
		end
	end
	return if missing > 0 then nil else raw
end

function Read.attempt<T>(build: (Codec.RequireField) -> T): (T?, string?)
	return Codec.project({}, "", function(_, needed): T
		return build(needed)
	end)
end

function Read.lookup<T>(choices: { [string]: T }, value: unknown): T?
	return if type(value) == "string" then choices[value] else nil
end

function Read.known(ids: { [string]: boolean }, value: unknown): string?
	return if type(value) == "string" and ids[value] == true then value else nil
end

function Read.records<T>(
	value: unknown,
	maximum: number,
	fields: { [string]: boolean },
	build: (Raw) -> T,
	plain: boolean?
): { T }
	local out: { T } = {}
	for index, row in Read.need(Value.dense(value, maximum, plain)) do
		out[index] = build(Read.need(Value.record(row, fields, true, plain)))
	end
	return out
end

function Read.optional<T>(value: unknown, decode: Decode<T>): T?
	return if value == nil then nil else Read.need(decode(value))
end

function Read.optText(value: unknown, limit: number): string?
	return if value == nil then nil else Read.need(Value.opaque(value, limit))
end

function Read.optWhole(value: unknown, low: number, high: number): number?
	return if value == nil then nil else Read.need(Value.whole(value, low, high))
end

function Read.finite(value: unknown): number?
	return if type(value) == "number" and Value.finite(value) then value else nil
end

function Read.arrayOf<T>(value: unknown, maximum: number, decode: Decode<T>, plain: boolean?): { T }?
	local rows = Value.dense(value, maximum, plain)
	if rows == nil then
		return nil
	end
	local out: { T } = table.create(#rows)
	for index, row in rows do
		local entry = decode(row)
		if entry == nil then
			return nil
		end
		out[index] = entry
	end
	return out
end

function Read.uniqueArrayOf<T>(
	value: unknown,
	maximum: number,
	decode: Decode<T>,
	keyOf: (T) -> unknown,
	plain: boolean?
): { T }?
	local rows = Read.arrayOf(value, maximum, decode, plain)
	local seen: { [unknown]: boolean } = {}
	for _, row in rows or {} do
		local key = keyOf(row)
		if seen[key] then
			return nil
		end
		seen[key] = true
	end
	return rows
end

function Read.uniqueStrings(value: unknown, maximum: number, limit: number, plain: boolean?): { string }?
	local rows = Value.dense(value, maximum, plain)
	if rows == nil then
		return nil
	end
	local out: { string } = table.create(#rows, "")
	local seen: { [string]: boolean } = {}
	for index, row in rows do
		local text = Value.opaque(row, limit)
		if text == nil or seen[text] then
			return nil
		end
		seen[text] = true
		out[index] = text
	end
	return out
end

function Read.sortedUniqueStrings(value: unknown, maximum: number, limit: number, plain: boolean?): { string }?
	local rows = Read.uniqueStrings(value, maximum, limit, plain)
	if rows ~= nil then
		table.sort(rows)
	end
	return rows
end

function Read.mapOf<K, V>(raw: Raw?, maximum: number, keyOf: Decode<K>, valueOf: Decode<V>): { [K]: V }?
	if raw == nil then
		return nil
	end
	local out: { [K]: V } = {}
	local count = 0
	for rawKey, rawValue in raw do
		local key, value = keyOf(rawKey), valueOf(rawValue)
		count += 1
		if key == nil or value == nil or count > maximum then
			return nil
		end
		out[key] = value
	end
	return out
end

function Read.cloneArray<T>(rows: { T }, copy: (T) -> T): { T }
	local out: { T } = table.create(#rows)
	for index, row in rows do
		out[index] = copy(row)
	end
	return out
end

function Read.cloneMap<K, V>(rows: { [K]: V }, copy: (V) -> V): { [K]: V }
	local out: { [K]: V } = {}
	for key, row in rows do
		out[key] = copy(row)
	end
	return out
end

function Read.sameStrings(left: { string }, right: { string }): boolean
	if #left ~= #right then
		return false
	end
	for index, value in left do
		if right[index] ~= value then
			return false
		end
	end
	return true
end

function Read.indexOf<T>(rows: { T }, matches: (T) -> boolean): number?
	for index, row in rows do
		if matches(row) then
			return index
		end
	end
	return nil
end

function Read.count<K, V>(rows: { [K]: V }): number
	local count = 0
	for _ in rows do
		count += 1
	end
	return count
end

return table.freeze(Read)
