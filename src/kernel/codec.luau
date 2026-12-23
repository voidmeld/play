--!strict
--!native

local Result = require("./result")
local Value = require("./value")

export type Decoder<T> = (unknown) -> (T?, string?)
export type Record<T> = { read copy: Decoder<T>, read equal: (T, T) -> boolean }
export type Versioned<T> = {
	read version: number,
	read fields: { [string]: boolean },
	read required: boolean?,
	read migrate: ((unknown) -> unknown)?,
	read decode: (Value.Raw) -> (T?, string?),
}

export type RequireField = <V>(V?, string) -> V

local function project<T>(value: unknown, invalidRecord: string, build: (Value.Raw, RequireField) -> T): (T?, string?)
	local raw = if Value.hasMetatable(value) then nil else Value.raw(value)
	if raw == nil then
		return nil, invalidRecord
	end
	local refusal = {}
	local reason: string? = nil
	local function requireField<V>(field: V?, why: string): V
		if field == nil then
			reason = why
			error(refusal, 0)
		end
		return field
	end
	local ok, projected = pcall(build, raw, requireField)
	if not ok then
		if projected == refusal then
			return nil, reason
		end
		error(projected, 0)
	end
	return projected, nil
end

local function versioned<T>(config: Versioned<T>): Decoder<T>
	config = table.freeze(table.clone(config))
	assert(Value.whole(config.version, 1, 9007199254740991) ~= nil, "invalid codec version")
	local fields = table.freeze(table.clone(config.fields))
	return function(raw: unknown): (T?, string?)
		local migrated = if config.migrate then config.migrate(raw) else raw
		local source = Value.record(migrated, fields, config.required)
		if source == nil then
			return nil, "record_invalid"
		end
		if source.schemaVersion ~= config.version then
			return nil, "schema_unsupported"
		end
		return config.decode(source)
	end
end

local function clone(value: unknown, copies: Value.Raw, active: { [unknown]: boolean }): (boolean, unknown)
	local kind = type(value)
	if value == nil or kind == "boolean" or kind == "string" then
		return true, value
	end
	if type(value) == "number" then
		return Value.finite(value), value
	end
	if type(value) ~= "table" or getmetatable(value) ~= nil or active[value] then
		return false, nil
	end
	if copies[value] ~= nil then
		return true, copies[value]
	end
	local result: Value.Raw = {}
	copies[value] = result
	active[value] = true
	for key, child in value do
		local keyType = type(key)
		if (keyType ~= "string" and keyType ~= "number") or (type(key) == "number" and not Value.finite(key)) then
			return false, nil
		end
		local copiedOk, copied = clone(child, copies, active)
		if not copiedOk then
			return false, nil
		end
		result[key] = copied
	end
	active[value] = nil
	return true, result
end

local function copyData(value: unknown): Result.Result<unknown>
	local copiedOk, copied = clone(value, {}, {})
	return if copiedOk then Result.ok(copied) else Result.fail("value_invalid")
end

local function equal(left: unknown, right: unknown): boolean
	local a, b = Value.raw(left), Value.raw(right)
	if a == nil or b == nil then
		return left == right
	end
	for key, value in a do
		if not equal(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local function equalData(left: unknown, right: unknown): boolean
	local leftOk, a = clone(left, {}, {})
	if not leftOk then
		return false
	end
	local rightOk, b = clone(right, {}, {})
	return rightOk and equal(a, b)
end

export type Limits = {
	read maxEntries: number,
	read maxDepth: number,
	read maxString: number,
	read maxKey: number,
	read maxBytes: number,
}

local function storable(limits: Limits): (unknown) -> Result.Result<unknown>
	limits = table.freeze(table.clone(limits))
	for _, limit in { limits.maxEntries, limits.maxDepth, limits.maxString, limits.maxKey, limits.maxBytes } do
		assert(Value.whole(limit, 0, 9007199254740991) ~= nil, "invalid storable limit")
	end
	return function(root: unknown): Result.Result<unknown>
		local entries, bytes = 0, 0
		local active: { [unknown]: boolean } = {}
		local function visit(value: unknown, depth: number): Result.Result<unknown>
			if value == nil or type(value) == "boolean" then
				return Result.ok(value)
			elseif type(value) == "string" then
				bytes += #value
				return if #value > limits.maxString
					then Result.fail("string_exceeded")
					elseif bytes > limits.maxBytes then Result.fail("bytes_exceeded")
					else Result.ok(value)
			elseif type(value) == "number" then
				return if Value.finite(value) then Result.ok(value) else Result.fail("value_invalid")
			elseif type(value) ~= "table" or getmetatable(value) ~= nil or active[value] then
				return Result.fail("value_invalid")
			elseif depth > limits.maxDepth then
				return Result.fail("depth_exceeded")
			end
			active[value] = true
			local result: Value.Raw = {}
			local named, indexed, highest = 0, 0, 0
			for key, child in value do
				entries += 1
				if entries > limits.maxEntries then
					return Result.fail("entries_exceeded")
				end
				if type(key) == "string" and #key > 0 and #key <= limits.maxKey then
					named += 1
					bytes += #key
				elseif Value.whole(key, 1, 9007199254740991) ~= nil and type(key) == "number" then
					indexed += 1
					highest = math.max(highest, key)
				else
					return Result.fail("key_invalid")
				end
				local copied = visit(child, depth + 1)
				if not copied.ok then
					return copied
				end
				result[key] = copied.value
			end
			active[value] = nil
			if (named > 0 and indexed > 0) or highest ~= indexed then
				return Result.fail("table_invalid")
			end
			return if bytes > limits.maxBytes then Result.fail("bytes_exceeded") else Result.ok(result)
		end
		return visit(root, 0)
	end
end

export type API = {
	read project: typeof(project),
	read versioned: typeof(versioned),
	read copyData: typeof(copyData),
	read equalData: typeof(equalData),
	read storable: typeof(storable),
}
local api: API =
	{ project = project, versioned = versioned, copyData = copyData, equalData = equalData, storable = storable }
return table.freeze(api)
