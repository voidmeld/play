--!strict
--!native

local Result = require("../../kernel/result")
local Value = require("../../kernel/value")

export type Bounds = { maxArguments: number, maxEntries: number, maxDepth: number, maxString: number, maxKey: number }
export type Arguments = { n: number, [number]: unknown }
export type Config = { bounds: Bounds, atom: ((unknown) -> boolean)? }

type Walk = (unknown, number) -> (unknown, string?)

local function create(config: Config)
	local bounds = table.clone(config.bounds)
	for _, limit in { bounds.maxArguments, bounds.maxEntries, bounds.maxString, bounds.maxKey } do
		assert(Value.whole(limit, 0, 1000000) ~= nil, "invalid payload bound")
	end
	assert(Value.whole(bounds.maxDepth, 0, 128) ~= nil, "invalid depth bound")
	local function fault(value: unknown): string?
		local kind = type(value)
		if value == nil or kind == "boolean" then
			return nil
		elseif type(value) == "string" then
			return if #value <= bounds.maxString then nil else "string_exceeded"
		elseif kind == "number" then
			return if Value.finite(value) then nil else "number_invalid"
		elseif kind == "function" or kind == "thread" then
			return "value_invalid"
		end
		return if config.atom ~= nil and config.atom(value) then nil else "value_invalid"
	end
	local function scalar(value: unknown, _depth: number): (unknown, string?)
		return value, fault(value)
	end
	local function copier(): Walk
		local entries = 0
		local copies: { [unknown]: Value.Raw | false } = {}
		local function copy(value: unknown, depth: number): (unknown, string?)
			if type(value) ~= "table" then
				return value, fault(value)
			end
			local prior = copies[value]
			if prior == false or getmetatable(value) ~= nil then
				return nil, "table_invalid"
			elseif depth >= bounds.maxDepth then
				return nil, "depth_exceeded"
			elseif prior ~= nil then
				return prior, nil
			end
			local owned: Value.Raw = {}
			copies[value] = false
			for key, child in value do
				entries += 1
				if entries > bounds.maxEntries then
					return nil, "entries_exceeded"
				end
				local valid = if type(key) == "string"
					then #key <= bounds.maxKey
					else type(key) == "number" and Value.finite(key)
				if not valid then
					return nil, "key_invalid"
				end
				local decoded, reason = copy(child, depth + 1)
				if reason ~= nil then
					return nil, reason
				end
				owned[key] = decoded
			end
			copies[value] = owned
			return owned, nil
		end
		return copy
	end
	local function decode(...: unknown): Result.Result<Arguments>
		if select("#", ...) > bounds.maxArguments then
			return Result.fail("arguments_exceeded")
		end
		local result: Arguments = table.pack(...)
		local walk: Walk = scalar
		for index = 1, result.n do
			local value = result[index]
			if walk == scalar and type(value) == "table" then
				walk = copier()
			end
			local decoded, reason = walk(value, 0)
			if reason ~= nil then
				return Result.fail(reason)
			end
			result[index] = decoded
		end
		return Result.ok(result)
	end
	return table.freeze({ decode = decode })
end

return table.freeze({ create = create })
