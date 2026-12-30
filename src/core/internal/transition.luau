--!strict
--!native

local Fields = require("./fields")
local Read = require("./read")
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
export type Phased = Held & { read phase: string }
export type Rejected<S> = { ok: false, state: S?, reason: string }
export type Accepted<S> = { ok: true, state: S, replayed: boolean, reason: nil }
export type Result<S> = Rejected<S> | Accepted<S>
export type Custodies = {
	read fingerprint: string,
	read revision: number,
	read fence: number,
	read leaseRevision: number,
	read initialFence: number,
	read initialLeaseRevision: number,
}
export type Newcomer = {
	read characterId: string,
	read displayName: string,
	read realmId: string,
	read peopleId: string,
	read classId: string,
	read appearancePresetId: string,
	read createdAtUnix: number,
}
export type Saga<S, P> = {
	read held: (S) -> Phased,
	read copy: (S) -> S,
	read validate: (unknown) -> S?,
	read revise: (S, P?, Custody) -> (),
	read busy: string,
	read committed: { [string]: boolean },
	read committedReason: string,
	read open: { [string]: boolean },
}

local MAX_REVISION = 1000000000
local MAX_FENCE = 1000000000

local HELD_FIELDS = Fields.set(
	"schemaVersion",
	"userId",
	"operationId",
	"fingerprint",
	"characterId",
	"displayName",
	"phase",
	"revision",
	"fence",
	"leaseRevision",
	"initialFence",
	"initialLeaseRevision"
)
local need = Read.need

local Transition = {
	MAX_REVISION = MAX_REVISION,
	MAX_FENCE = MAX_FENCE,
	MAX_SAFE_INTEGER = 9007199254740991,
	MAX_ID_BYTES = 128,
	MAX_FINGERPRINT_BYTES = 2048,
}

function Transition.fields(own: { [string]: boolean }): { [string]: boolean }
	local fields = table.clone(HELD_FIELDS)
	for name in own do
		fields[name] = true
	end
	return fields
end

function Transition.newcomer(source: Newcomer, level: number)
	local lastDestinationId: string | false = false
	return {
		characterId = source.characterId,
		displayName = source.displayName,
		realmId = source.realmId,
		peopleId = source.peopleId,
		classId = source.classId,
		appearancePresetId = source.appearancePresetId,
		createdAtUnix = source.createdAtUnix,
		lastPlayedAtUnix = source.createdAtUnix,
		level = level,
		lastDestinationId = lastDestinationId,
	}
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
			Value.whole(revision, state.revision + 1, MAX_REVISION) ~= nil
			or Value.whole(fence, state.fence + 1, MAX_FENCE) ~= nil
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
	local fence = Value.whole(event.fence, state.fence + 1, MAX_FENCE)
	if state.revision >= MAX_REVISION or fence == nil then
		return nil, "stale_fence"
	end
	local readback = Value.raw(event.readback)
	if
		readback == nil
		or not sameOperation(state, readback)
		or readback.revision ~= state.revision + 1
		or readback.fence ~= fence
		or readback.leaseRevision ~= event.leaseRevision
		or readback.acquired ~= true
	then
		return nil, "readback_mismatch"
	end
	local leaseRevision = Value.whole(event.leaseRevision, state.leaseRevision + 1, MAX_REVISION)
	if leaseRevision == nil then
		return nil, "stale_lease_revision"
	end
	return { fence = fence, leaseRevision = leaseRevision }, ""
end

function Transition.custodies(raw: Value.Raw): Custodies
	return {
		fingerprint = need(Value.opaque(raw.fingerprint, Transition.MAX_FINGERPRINT_BYTES)),
		revision = need(Value.whole(raw.revision, 0, MAX_REVISION)),
		fence = need(Value.whole(raw.fence, 1, MAX_FENCE)),
		leaseRevision = need(Value.whole(raw.leaseRevision, 1, MAX_REVISION)),
		initialFence = need(Value.whole(raw.initialFence, 1, MAX_FENCE)),
		initialLeaseRevision = need(Value.whole(raw.initialLeaseRevision, 1, MAX_REVISION)),
	}
end

function Transition.opening(fingerprint: string, held: Custody): Custodies
	return {
		fingerprint = fingerprint,
		revision = 0,
		fence = held.fence,
		leaseRevision = held.leaseRevision,
		initialFence = held.fence,
		initialLeaseRevision = held.leaseRevision,
	}
end

function Transition.saga<S, P>(saga: Saga<S, P>)
	local held, copy, validate = saga.held, saga.copy, saga.validate

	local function rejected(state: S?, reason: string): Result<S>
		return { ok = false, state = if state == nil then nil else copy(state), reason = reason }
	end

	local function accepted(state: S, replayed: boolean): Result<S>
		return { ok = true, state = copy(state), replayed = replayed, reason = nil }
	end

	local function advance(state: S, phase: P): Result<S>
		local current = held(state)
		if current.revision >= MAX_REVISION then
			return rejected(state, "revision_exhausted")
		end
		local value = copy(state)
		saga.revise(value, phase, current)
		return accepted(value, false)
	end

	local function guarded(
		raw: unknown,
		candidate: unknown,
		order: (string) -> string?,
		apply: (S, Value.Raw) -> Result<S>
	): Result<S>
		local state, event = validate(raw), Value.raw(candidate)
		if state == nil then
			return rejected(nil, "malformed_state")
		end
		local current = held(state)
		local mismatch = order(current.phase) or Transition.matches(current, event)
		if mismatch ~= nil or event == nil then
			return rejected(state, mismatch or "malformed_event")
		end
		return apply(state, event)
	end

	local function step(raw: unknown, candidate: unknown, phase: string, apply: (S, Value.Raw) -> Result<S>): Result<S>
		return guarded(raw, candidate, function(current: string): string?
			return if current ~= phase then "phase_order" else nil
		end, apply)
	end

	local function acknowledge(state: S, readback: unknown, field: string, phase: P): Result<S>
		local refusal = Transition.receiptMatches(held(state), readback, field)
		return if refusal ~= nil then rejected(state, refusal) else advance(state, phase)
	end

	return {
		rejected = rejected,
		accepted = accepted,
		advance = advance,
		step = step,
		acknowledge = acknowledge,
		prepare = function(existing: unknown, request: unknown, start: (unknown) -> S?): Result<S>
			local candidate = if type(request) == "table" then start(request) else nil
			if candidate == nil then
				return rejected(nil, "malformed_request")
			end
			local current = validate(existing)
			if current == nil then
				return if existing ~= nil then rejected(nil, "malformed_state") else accepted(candidate, false)
			end
			local before, after = held(current), held(candidate)
			if before.operationId ~= after.operationId then
				return rejected(current, saga.busy)
			end
			return if before.fingerprint ~= after.fingerprint
				then rejected(current, "receipt_conflict")
				else accepted(current, true)
		end,
		rollback = function(raw: unknown, candidate: unknown, phase: P): Result<S>
			return guarded(raw, candidate, function(from: string): string?
				return if saga.committed[from]
					then saga.committedReason
					elseif not saga.open[from] then "phase_order"
					else nil
			end, function(state: S, event: Value.Raw): Result<S>
				return acknowledge(state, event.readback, "acknowledged", phase)
			end)
		end,
		release = function(raw: unknown, candidate: unknown, from: string, released: P): Result<S>
			return step(raw, candidate, from, function(state: S, event: Value.Raw): Result<S>
				local refusal = Transition.releaseMatches(held(state), event.readback)
				return if refusal ~= nil then rejected(state, refusal) else advance(state, released)
			end)
		end,
		takeover = function(raw: unknown, candidate: unknown): Result<S>
			return guarded(raw, candidate, function(phase: string): string?
				return if phase == "lease_released" then "phase_order" else nil
			end, function(state: S, event: Value.Raw): Result<S>
				local custody, refusal = Transition.takeover(held(state), event)
				if custody == nil then
					return rejected(state, refusal)
				end
				local value = copy(state)
				saga.revise(value, nil, custody)
				return accepted(value, false)
			end)
		end,
	}
end

return table.freeze(Transition)
