--!strict

local Ops = require("./social-ops")
local ResultEnvelope = require("../../kernel/result")
local StorePort = require("../../kernel/store")
local Value = require("../../kernel/value")

export type Membership = { read fellowshipId: string, read pending: boolean, read revision: number }
export type MembershipResult = { ok: boolean, membership: Membership?, reason: string? }
export type Status = { ok: boolean, reason: string? }
export type ProposerResult = Status & { formationId: string? }
type Stored = { schemaVersion: number, fellowshipId: string | false, pending: boolean, revision: number }
type Decision = (Membership?, number) -> (string?, Stored?)
export type Pointer = { id: string?, pending: boolean, revision: number }

local SCHEMA_VERSION = 1
local MAX_ID = 128

local function pointer(value: unknown, field: string, owner: string, expected: unknown): Pointer?
	if value == nil then
		return { id = nil, pending = false, revision = 0 }
	end
	local raw = Value.raw(value)
	if raw == nil or raw[owner] ~= expected then
		return nil
	end
	local pending, revision, held = raw.pending, raw.revision, raw[field]
	local id = Value.opaque(held, MAX_ID)
	if
		type(pending) ~= "boolean"
		or type(revision) ~= "number"
		or revision ~= math.floor(revision)
		or revision < 1
		or (id == nil and held ~= false)
	then
		return nil
	end
	return { id = id, pending = pending, revision = revision }
end

local function project(value: unknown): (Pointer?, Membership?)
	local held = pointer(value, "fellowshipId", "schemaVersion", SCHEMA_VERSION)
	if held == nil or held.id == nil then
		return held, nil
	end
	return held, table.freeze({ fellowshipId = held.id, pending = held.pending, revision = held.revision })
end

local function stored(fellowshipId: string | false, pending: boolean, revision: number): Stored
	return { schemaVersion = SCHEMA_VERSION, fellowshipId = fellowshipId, pending = pending, revision = revision }
end

local function create(store: StorePort.Port, keyFor: (number) -> string)
	local function write(userId: number, decide: Decision): MembershipResult
		local settled = Ops.transact(store, keyFor, userId, function(current: unknown): Ops.Decision<Membership>
			local held, membership = project(current)
			if held == nil then
				return { write = nil, refusal = "membership_invalid" }
			end
			local reason, nextValue = decide(membership, held.revision)
			local keep = reason == nil and nextValue == nil
			return { write = nextValue, refusal = reason, keep = keep, held = membership }
		end)
		if settled.kept or not settled.ok then
			return { ok = settled.ok, membership = settled.held, reason = settled.reason }
		end
		local _, membership = project(settled.value)
		return { ok = true, membership = membership, reason = nil }
	end

	return {
		read = function(userId: number): MembershipResult
			local outcome = store.read(keyFor(userId))
			if not outcome.ok then
				return { ok = false, membership = nil, reason = ResultEnvelope.reason(outcome) or "not_durable" }
			end
			local held, membership = project(outcome.value)
			return if held == nil
				then { ok = false, membership = nil, reason = "membership_invalid" }
				else { ok = true, membership = membership, reason = nil }
		end,
		claim = function(userId: number, fellowshipId: string): MembershipResult
			return write(userId, function(current: Membership?, revision: number): (string?, Stored?)
				if current == nil then
					return nil, stored(fellowshipId, true, revision + 1)
				end
				return if current.fellowshipId == fellowshipId then nil else "membership_held", nil
			end)
		end,
		confirm = function(userId: number, fellowshipId: string): MembershipResult
			return write(userId, function(current: Membership?, revision: number): (string?, Stored?)
				if current == nil or current.fellowshipId ~= fellowshipId then
					return "membership_moved", nil
				end
				return nil, if current.pending then stored(fellowshipId, false, revision + 1) else nil
			end)
		end,
		release = function(userId: number, seen: Membership): MembershipResult
			return write(userId, function(current: Membership?, revision: number): (string?, Stored?)
				if current == nil or current.fellowshipId ~= seen.fellowshipId or current.revision ~= seen.revision then
					return nil, nil
				end
				return nil, stored(false, false, revision + 1)
			end)
		end,
	}
end

local function pointsTo(current: unknown, formationId: string): boolean
	local held = Value.raw(current)
	return held ~= nil and held.formationId == formationId
end

local function proposers(store: StorePort.Port, keyFor: (number) -> string)
	return {
		read = function(userId: number): ProposerResult
			local outcome = store.read(keyFor(userId))
			if not outcome.ok then
				return { ok = false, formationId = nil, reason = ResultEnvelope.reason(outcome) or "not_durable" }
			elseif outcome.value == nil or outcome.value == false then
				return { ok = true, formationId = nil, reason = nil }
			end
			local held = Value.raw(outcome.value)
			local formationId = if held ~= nil then held.formationId else nil
			if type(formationId) ~= "string" or #formationId == 0 then
				return { ok = false, formationId = nil, reason = "pointer_invalid" }
			end
			return { ok = true, formationId = formationId, reason = nil }
		end,
		set = function(userId: number, formationId: string): Status
			local settled = Ops.transact(store, keyFor, userId, function(current: unknown): Ops.Decision<nil>
				if current == nil or current == false then
					return { write = { formationId = formationId } }
				end
				return if pointsTo(current, formationId)
					then { write = nil, keep = true }
					else { write = nil, refusal = "pointer_exists" }
			end)
			return { ok = settled.ok, reason = settled.reason }
		end,
		clear = function(userId: number, formationId: string): Status
			local outcome = store.update(keyFor(userId), function(current: unknown): unknown
				return if pointsTo(current, formationId) then false else nil
			end)
			return { ok = outcome.ok, reason = ResultEnvelope.reason(outcome) }
		end,
	}
end

return table.freeze({ create = create, proposers = proposers, pointer = pointer })
