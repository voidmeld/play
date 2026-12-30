--!strict
--!native

local Value = require("../../../kernel/value")

type Admitted<T> = { [unknown]: T }

local function steady(value: unknown, again: unknown): boolean
	if type(value) ~= "table" then
		return value == again
			and (value == nil or type(value) == "string" or type(value) == "boolean" or Value.finite(value))
	end
	local other = if value == again then nil else Value.raw(again)
	if not table.isfrozen(value) or (value ~= again and other == nil) then
		return false
	end
	local extra = 0
	for key, child in value do
		if type(key) == "table" or not steady(child, if other == nil then child else other[key]) then
			return false
		end
		extra -= 1
	end
	for _ in other or {} do
		extra += 1
	end
	return other == nil or extra == 0
end

return function<T>(
	decode: (raw: unknown, stored: boolean) -> T?,
	extended: boolean?
): (raw: unknown, stored: boolean?) -> T?
	local live: Admitted<T>, kept: Admitted<T> =
		setmetatable({}, { __mode = "kv" }), setmetatable({}, { __mode = "kv" })

	local function repeats(state: T, stored: boolean): boolean
		local ran, again = pcall(decode, state, stored)
		return ran and steady(state, again)
	end

	return function(raw: unknown, stored: boolean?): T?
		local known = (if stored == true then kept else live)[raw]
		if known ~= nil then
			return known
		end
		local state = decode(raw, stored == true)
		if state ~= nil and (extended ~= true or repeats(Value.freezeDeep(state), stored == true)) then
			kept[Value.freezeDeep(state)] = state
			if stored ~= true then
				live[state] = state
			end
		end
		return state
	end
end
