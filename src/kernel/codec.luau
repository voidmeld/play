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
	local reason: string? = nil
	local function requireField<V>(field: V?, why: string): V
		if field == nil then
			reason = why
			error(requireField, 0)
		end
		return field
	end
	local ok, projected = pcall(build, raw, requireField)
	if not ok then
		if projected == requireField then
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

local SCALARS: { [string]: boolean } = { ["nil"] = true, boolean = true, string = true }

local function plain(value: unknown): boolean
	return SCALARS[type(value)] or Value.finite(value)
end

local function clone(value: unknown, copies: Value.Raw): (boolean, unknown)
	if type(value) ~= "table" then
		return plain(value), value
	end
	local known = copies[value]
	if known ~= nil or getmetatable(value) ~= nil then
		return type(known) == "table", known
	end
	local result: Value.Raw = {}
	copies[value] = false
	for key, child in value do
		if type(key) ~= "string" and not Value.finite(key) then
			return false, nil
		end
		local copiedOk, copied = clone(child, copies)
		if not copiedOk then
			return false, nil
		end
		result[key] = copied
	end
	copies[value] = result
	return true, result
end

local function copyData(value: unknown): Result.Result<unknown>
	local copiedOk, copied = clone(value, {})
	return if copiedOk then Result.ok(copied) else Result.fail("value_invalid")
end

local function equal(left: unknown, right: unknown, active: { [unknown]: boolean }): boolean
	if type(left) ~= "table" then
		return left == right and plain(left)
	end
	local other = if Value.hasMetatable(right) then nil else Value.raw(right)
	if other == nil or getmetatable(left) ~= nil or active[left] then
		return false
	end
	active[left] = true
	local extra = 0
	for key, child in left do
		if (type(key) ~= "string" and not Value.finite(key)) or not equal(child, other[key], active) then
			return false
		end
		extra -= 1
	end
	for _ in other do
		extra += 1
	end
	active[left] = nil
	return extra == 0
end

local function equalData(left: unknown, right: unknown): boolean
	return equal(left, right, {})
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
		local function visit(value: unknown, depth: number): (string?, unknown)
			if value == nil or type(value) == "boolean" then
				return nil, value
			elseif type(value) == "string" then
				bytes += #value
				return if #value > limits.maxString
					then "string_exceeded"
					elseif bytes > limits.maxBytes then "bytes_exceeded"
					else nil,
					value
			elseif type(value) == "number" then
				return if Value.finite(value) then nil else "value_invalid", value
			elseif type(value) ~= "table" or getmetatable(value) ~= nil or active[value] then
				return "value_invalid", nil
			elseif depth > limits.maxDepth then
				return "depth_exceeded", nil
			end
			active[value] = true
			local result: Value.Raw = {}
			local named, indexed, highest = 0, 0, 0
			for key, child in value do
				entries += 1
				if entries > limits.maxEntries then
					return "entries_exceeded", nil
				end
				if type(key) == "string" and #key > 0 and #key <= limits.maxKey then
					named += 1
					bytes += #key
				elseif Value.whole(key, 1, 9007199254740991) ~= nil and type(key) == "number" then
					indexed += 1
					highest = math.max(highest, key)
				else
					return "key_invalid", nil
				end
				local refusal, copied = visit(child, depth + 1)
				if refusal ~= nil then
					return refusal, nil
				end
				result[key] = copied
			end
			active[value] = nil
			if (named > 0 and indexed > 0) or highest ~= indexed then
				return "table_invalid", nil
			end
			return if bytes > limits.maxBytes then "bytes_exceeded" else nil, result
		end
		local refusal, copied = visit(root, 0)
		return if refusal ~= nil then Result.fail(refusal) else Result.ok(copied)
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
