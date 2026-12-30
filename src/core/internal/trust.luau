--!strict
--!native

local Value = require("../../kernel/value")

return function<T>(decode: (unknown) -> T?): ((unknown) -> T?, (T) -> T, (unknown) -> T?)
	local admitted: { [unknown]: T } = setmetatable({}, { __mode = "kv" })
	local function admit(state: T): T
		admitted[Value.freezeDeep(state)] = state
		return state
	end
	local function view(value: unknown): T?
		return admitted[value] or decode(value)
	end
	local function project(value: unknown): T?
		local state = view(value)
		return if state == nil or admitted[state] ~= nil then state else admit(state)
	end
	return project, admit, view
end
