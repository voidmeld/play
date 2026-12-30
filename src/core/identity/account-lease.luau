--!strict
--!native

local Codec = require("../../kernel/codec")
local Fields = require("../internal/fields")
local Kernel = require("../../kernel/lease")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")

export type Lease = {
	schemaVersion: number,
	userId: number,
	revision: number,
	fence: number,
	sessionId: string | false,
	acquisitionId: string | false,
	expiresAtUnix: number,
}

local Record = {}

Record.SCHEMA_VERSION = 1
Record.MAX_REVISION = 1000000000
Record.MAX_FENCE = 1000000000
Record.MAX_SAFE_INTEGER = 9007199254740991
Record.MAX_ID_BYTES = 128

local FIELDS: { [string]: boolean } =
	Fields.set("schemaVersion", "userId", "revision", "fence", "sessionId", "acquisitionId", "expiresAtUnix")

local kernel = Kernel.configure({
	maxRevision = Record.MAX_REVISION,
	maxTime = Record.MAX_SAFE_INTEGER,
	sessionIdLimit = Record.MAX_ID_BYTES,
	acquisitionIdLimit = Record.MAX_ID_BYTES,
	integerTime = true,
})

local copyRecord = Codec.versioned({
	version = Record.SCHEMA_VERSION,
	fields = FIELDS,
	required = true,
	decode = function(source: Value.Raw): (Lease?, string?)
		local userId = Value.whole(source.userId, 1, Record.MAX_SAFE_INTEGER)
		local fence = Value.whole(source.fence, 0, Record.MAX_FENCE)
		local copied = kernel.copy({
			revision = source.revision,
			sessionId = if source.sessionId == false then nil else source.sessionId,
			acquisitionId = if source.acquisitionId == false then nil else source.acquisitionId,
			expiresAt = source.expiresAtUnix,
		})
		if userId == nil or fence == nil or not copied.ok or (copied.value.sessionId ~= nil and fence < 1) then
			return nil, "record_invalid"
		end
		local value: Lease = {
			schemaVersion = Record.SCHEMA_VERSION,
			userId = userId,
			revision = copied.value.revision,
			fence = fence,
			sessionId = copied.value.sessionId or false,
			acquisitionId = copied.value.acquisitionId or false,
			expiresAtUnix = copied.value.expiresAt,
		}
		return Value.freezeDeep(value), nil
	end,
})

function Record.validate(raw: unknown): Lease?
	local value = copyRecord(raw)
	return value
end

function Record.empty(userId: unknown): Lease?
	return Record.validate({
		schemaVersion = Record.SCHEMA_VERSION,
		userId = userId,
		revision = 0,
		fence = 0,
		sessionId = false,
		acquisitionId = false,
		expiresAtUnix = 0,
	})
end

function Record.copy(raw: unknown): Lease?
	return Record.validate(raw)
end

function Record.equal(leftRaw: unknown, rightRaw: unknown): boolean
	local left = Record.validate(leftRaw)
	local right = Record.validate(rightRaw)
	return left ~= nil and right ~= nil and Codec.equalData(left, right)
end

local function state(record: Lease): Kernel.State
	return {
		revision = record.revision,
		sessionId = if record.sessionId == false then nil else record.sessionId,
		acquisitionId = if record.acquisitionId == false then nil else record.acquisitionId,
		expiresAt = record.expiresAtUnix,
	}
end
local function withState(record: Lease, nextState: Kernel.State, fence: number): Lease
	local nextRecord = table.clone(record)
	nextRecord.fence = fence
	nextRecord.revision = nextState.revision
	nextRecord.sessionId = nextState.sessionId or false
	nextRecord.acquisitionId = nextState.acquisitionId or false
	nextRecord.expiresAtUnix = nextState.expiresAt
	return Value.freezeDeep(nextRecord)
end

local REASONS: { [string]: string } = {
	identity_invalid = "invalid",
	time_invalid = "invalid",
	revision_invalid = "invalid",
	lease_held = "held",
	lease_not_owned = "not_owned",
	lease_stale = "stale",
	lease_expired = "expired",
	revision_max = "exhausted",
}

local function reason(result: Result.Failure): string
	return REASONS[result.reason] or "record_invalid"
end

type Request = { sessionId: string, acquisitionId: string, revision: number, now: number, ttl: number }

local function requested(
	userId: unknown,
	sessionIdValue: unknown,
	acquisitionIdValue: unknown,
	revisionValue: unknown,
	fence: unknown,
	nowValue: unknown,
	ttlValue: unknown
): Request?
	local sessionId = Value.opaque(sessionIdValue, Record.MAX_ID_BYTES)
	local acquisitionId = Value.opaque(acquisitionIdValue, Record.MAX_ID_BYTES)
	local revision = Value.whole(revisionValue, 0, Record.MAX_REVISION)
	local now = Value.whole(nowValue, 0, Record.MAX_SAFE_INTEGER)
	local ttl = Value.whole(ttlValue, 1, Record.MAX_SAFE_INTEGER)
	if
		Value.whole(userId, 1, Record.MAX_SAFE_INTEGER) == nil
		or Value.whole(fence, 1, Record.MAX_FENCE) == nil
		or sessionId == nil
		or acquisitionId == nil
		or revision == nil
		or now == nil
		or ttl == nil
		or now > Record.MAX_SAFE_INTEGER - ttl
	then
		return nil
	end
	return { sessionId = sessionId, acquisitionId = acquisitionId, revision = revision, now = now, ttl = ttl }
end

local function owned(currentRaw: unknown, userId: unknown, fence: unknown): (Lease?, string?)
	local current = Record.validate(currentRaw)
	if current == nil then
		return nil, if currentRaw == nil then "absent" else "record_invalid"
	end
	return current,
		if current.userId ~= userId then "identity_mismatch" elseif current.fence ~= fence then "not_owned" else nil
end

function Record.acquire(
	currentRaw: unknown,
	userIdValue: unknown,
	sessionIdValue: unknown,
	acquisitionIdValue: unknown,
	nowValue: unknown,
	ttlValue: unknown
): (Lease?, string)
	local request = requested(userIdValue, sessionIdValue, acquisitionIdValue, 0, 1, nowValue, ttlValue)
	if request == nil then
		return nil, "invalid"
	end
	local current = if currentRaw == nil then Record.empty(userIdValue) else Record.validate(currentRaw)
	if current == nil then
		return nil, "record_invalid"
	end
	if current.userId ~= userIdValue then
		return current, "identity_mismatch"
	end
	local acquired = kernel.acquire(state(current), request)
	if not acquired.ok then
		return current, reason(acquired)
	end
	if acquired.value.kind == "owned" then
		return current, "owned"
	end
	if current.fence >= Record.MAX_FENCE then
		return current, "exhausted"
	end
	return withState(current, acquired.value.state, current.fence + 1), "acquired"
end

function Record.renew(
	currentRaw: unknown,
	userIdValue: unknown,
	sessionIdValue: unknown,
	acquisitionIdValue: unknown,
	expectedRevisionValue: unknown,
	expectedFenceValue: unknown,
	nowValue: unknown,
	ttlValue: unknown
): (Lease?, string)
	local request = requested(
		userIdValue,
		sessionIdValue,
		acquisitionIdValue,
		expectedRevisionValue,
		expectedFenceValue,
		nowValue,
		ttlValue
	)
	if request == nil then
		return nil, "invalid"
	end
	local current, refusal = owned(currentRaw, userIdValue, expectedFenceValue)
	if current == nil or refusal ~= nil then
		return current, refusal or "record_invalid"
	end
	local renewed = kernel.renew(state(current), request)
	if not renewed.ok then
		return current, reason(renewed)
	end
	return withState(current, renewed.value.state, current.fence), "renewed"
end

function Record.release(
	currentRaw: unknown,
	userIdValue: unknown,
	sessionIdValue: unknown,
	acquisitionIdValue: unknown,
	expectedRevisionValue: unknown,
	expectedFenceValue: unknown
): (Lease?, string)
	local request =
		requested(userIdValue, sessionIdValue, acquisitionIdValue, expectedRevisionValue, expectedFenceValue, 0, 1)
	if request == nil then
		return nil, "invalid"
	end
	local current, refusal = owned(currentRaw, userIdValue, expectedFenceValue)
	if current == nil or refusal ~= nil then
		return current, refusal or "record_invalid"
	end
	if current.sessionId == false then
		return current, if current.revision == request.revision + 1 then "absent" else "stale"
	end
	local released = kernel.release(state(current), request)
	if not released.ok then
		return current, reason(released)
	end
	return withState(current, released.value.state, current.fence), "released"
end

local function readback(outcome: unknown): (Lease?, string?)
	local row = Value.raw(outcome)
	if row == nil or Value.hasMetatable(outcome) then
		return nil, "lease_readback_invalid"
	end
	if row.ok ~= true then
		return nil, if type(row.reason) == "string" then row.reason else "lease_readback_invalid"
	end
	local lease = Record.validate(row.value)
	if lease == nil then
		return nil, "lease_readback_invalid"
	end
	return lease, nil
end

function Record.held(outcome: unknown, userId: number, operationId: string, now: number): (Lease?, string?)
	local lease, reason = readback(outcome)
	if lease == nil then
		return nil, reason
	end
	if
		lease.userId ~= userId
		or lease.revision < 1
		or lease.fence < 1
		or lease.sessionId ~= operationId
		or lease.acquisitionId ~= operationId
		or lease.expiresAtUnix <= now
	then
		return nil, "lease_readback_invalid"
	end
	return lease, nil
end

function Record.cleared(outcome: unknown, userId: number, revision: number, fence: number): (boolean, string?)
	local lease, reason = readback(outcome)
	if lease == nil then
		return false, reason
	end
	if
		lease.userId ~= userId
		or lease.revision ~= revision + 1
		or lease.fence ~= fence
		or lease.sessionId ~= false
		or lease.acquisitionId ~= false
		or lease.expiresAtUnix ~= 0
	then
		return false, "lease_readback_invalid"
	end
	return true, nil
end

return table.freeze(Record)
