--!strict
--!native

local Shape = require("./shape")
local Value = require("../../kernel/value")

export type Held = {
	read operationId: string,
	read fingerprint: string,
	read characterId: string,
	read revision: number,
	read fence: number,
	read leaseRevision: number,
}
export type Custody = { read fence: number, read leaseRevision: number }

local MAX_REVISION = 1000000000
local MAX_FENCE = 1000000000

local Transition = {
	MAX_REVISION = MAX_REVISION,
	MAX_FENCE = MAX_FENCE,
	MAX_SAFE_INTEGER = 9007199254740991,
	MAX_ID_BYTES = 128,
	MAX_FINGERPRINT_BYTES = 2048,
}

function Transition.segment(value: string): string
	return #value .. ":" .. value
end

function Transition.futureVersion(value: unknown, current: number): boolean
	local readback = Value.raw(value)
	return readback ~= nil and type(readback.schemaVersion) == "number" and readback.schemaVersion > current
end

function Transition.matches(state: Held, event: Value.Raw?): string?
	if event == nil then
		return "malformed_event"
	end
	if event.expectedRevision ~= state.revision then
		return "stale_revision"
	end
	return if event.expectedFence ~= state.fence then "stale_fence" else nil
end

local function sameOperation(state: Held, raw: Value.Raw): boolean
	return raw.operationId == state.operationId
		and raw.fingerprint == state.fingerprint
		and raw.characterId == state.characterId
end

function Transition.receiptMatches(state: Held, candidate: unknown, field: string): string?
	local raw = Value.raw(candidate)
	if raw == nil then
		return "malformed_readback"
	end
	local revision, fence = raw.revision, raw.fence
	if revision ~= state.revision or fence ~= state.fence then
		if
			type(revision) == "number" and Shape.whole(revision, 0, MAX_REVISION) and revision > state.revision
			or type(fence) == "number" and Shape.whole(fence, 1, MAX_FENCE) and fence > state.fence
		then
			return "future_readback"
		end
		return "readback_mismatch"
	end
	if not sameOperation(state, raw) then
		return "foreign_collision"
	end
	return if raw[field] ~= true then "readback_mismatch" else nil
end

function Transition.releaseMatches(state: Held, candidate: unknown): string?
	local released = Value.raw(candidate)
	if released == nil then
		return "readback_absent"
	end
	local receipt = Transition.receiptMatches(state, candidate, "released")
	if receipt ~= nil and released.expired == true then
		return Transition.receiptMatches(state, candidate, "expired")
	end
	return receipt
end

function Transition.takeover(state: Held, event: Value.Raw): (Custody?, string)
	local fence, leaseRevision = event.fence, event.leaseRevision
	if
		state.revision >= MAX_REVISION
		or type(fence) ~= "number"
		or not Shape.whole(fence, state.fence + 1, MAX_FENCE)
	then
		return nil, "stale_fence"
	end
	local readback = Value.raw(event.readback)
	if
		readback == nil
		or not sameOperation(state, readback)
		or readback.revision ~= state.revision + 1
		or readback.fence ~= fence
		or readback.leaseRevision ~= leaseRevision
		or readback.acquired ~= true
	then
		return nil, "readback_mismatch"
	end
	if type(leaseRevision) ~= "number" or not Shape.whole(leaseRevision, state.leaseRevision + 1, MAX_REVISION) then
		return nil, "stale_lease_revision"
	end
	return { fence = fence, leaseRevision = leaseRevision }, ""
end

return table.freeze(Transition)
