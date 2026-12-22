--!strict

local PersistenceStore = require("@play/src/roblox/persistence/store")

local values: { [string]: unknown } = {}
local store = PersistenceStore.new({
	getUncachedOutcome = function(key)
		return { ok = true, value = values[key] }
	end,
	updateOutcome = function(key, transform)
		local nextValue = transform(values[key])
		if nextValue == nil then
			return { ok = false, value = nil, reason = "callback_cancelled" }
		end
		values[key] = nextValue
		return { ok = true, value = nextValue }
	end,
})
local written = store.update("profile:1", function(_current)
	return 5
end)
assert(written.ok and written.value == 5)
local cancelled = store.update("profile:1", function(_current)
	return nil
end)
assert(not cancelled.ok and cancelled.reason == "callback_cancelled")
local read = store.read("profile:1")
assert(read.ok and read.value == 5)
