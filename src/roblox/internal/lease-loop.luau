--!strict

local Ops = require("./account-ops")
local Store = require("../../kernel/store")
local Value = require("../../kernel/value")

export type Loaded = { read ok: boolean, read value: unknown, read reason: string? }
export type Records<F> = {
	read read: (key: string) -> Loaded,
	read create: (key: string, record: F) -> Loaded,
}

local LeaseLoop = {
	ABSENT_REASON = "not_found",
	COLLISION_REASON = "already_exists",
}

local function failed(reason: string): Loaded
	return { ok = false, value = nil, reason = reason }
end

function LeaseLoop.records<F>(store: Store.Port, strict: boolean): Records<F>
	local function settled(outcome: { read ok: boolean }): boolean
		return if strict then Ops.accepted(outcome) and not Value.hasMetatable(outcome) else outcome.ok
	end
	return {
		read = function(key: string): Loaded
			local read = store.read(key)
			if not settled(read) or not read.ok then
				return failed("store_failure")
			end
			return if read.value == nil then failed(LeaseLoop.ABSENT_REASON) else { ok = true, value = read.value }
		end,
		create = function(key: string, record: F): Loaded
			local created = false
			local stored = store.update(key, function(current: unknown): unknown
				created = current == nil
				return if created then record else current
			end)
			if not settled(stored) or not stored.ok then
				return failed("store_failure")
			end
			return if created then { ok = true, value = stored.value } else failed(LeaseLoop.COLLISION_REASON)
		end,
	}
end

return table.freeze(LeaseLoop)
