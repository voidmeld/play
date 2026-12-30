--!strict

local Codec = require("../../kernel/codec")
local Ops = require("./social-ops")
local ResultEnvelope = require("../../kernel/result")
local Seats = require("./records-seats")
local StorePort = require("../../kernel/store")
local Warband = require("../../core/social/warband")

export type WarbandPort = {
	project: (unknown) -> Warband.State?,
	found: (string, string, Warband.Party, number, number) -> Warband.Result,
	transition: (Warband.State, Warband.Event, Warband.Parties, number) -> Warband.Result,
}
export type WarbandMembership = { warbandId: string, revision: number, pending: boolean }
export type WarbandMembershipResult = { ok: boolean, membership: WarbandMembership?, reason: string? }
local function membershipOf(value: unknown, partyId: string): (Seats.Pointer?, WarbandMembership?)
	local held = Seats.pointer(value, "warbandId", "partyId", partyId)
	if held == nil or held.revision == math.huge then
		return nil, nil
	elseif held.id == nil then
		return held, nil
	end
	return held, { warbandId = held.id, revision = held.revision, pending = held.pending }
end

return function(store: StorePort.Port, clock: () -> number, core: WarbandPort, keyFor: (string, string) -> string)
	local function recordKey(id: string): string
		return keyFor("record", id)
	end

	local function memberKey(partyId: string): string
		return keyFor("member", partyId)
	end

	local function failed<T>(outcome: ResultEnvelope.Result<T>): string
		return ResultEnvelope.reason(outcome) or "not_durable"
	end

	local function read(id: string): Warband.Result
		local outcome = store.read(recordKey(id))
		if not outcome.ok then
			return { ok = false, reason = failed(outcome) }
		end
		local state = core.project(outcome.value)
		if state == nil or state.warbandId ~= id then
			return { ok = false, reason = if outcome.value == nil then "warband_unknown" else "warband_invalid" }
		end
		return { ok = true, state = state }
	end

	local function landed(id: string, result: Warband.Result, outcome: ResultEnvelope.Result<unknown>): Warband.Result
		if outcome.ok then
			return read(id)
		end
		return { ok = false, reason = if result.ok then failed(outcome) else result.reason }
	end

	local function readMembership(partyId: string): WarbandMembershipResult
		local outcome = store.read(memberKey(partyId))
		if not outcome.ok then
			return { ok = false, reason = failed(outcome) }
		end
		local held, membership = membershipOf(outcome.value, partyId)
		return if held == nil
			then { ok = false, reason = "warband_membership_invalid" }
			else { ok = true, membership = membership }
	end

	local function writeMembership(partyId: string, kind: string, seen: WarbandMembership): WarbandMembershipResult
		local settled = Ops.transact(
			store,
			memberKey,
			partyId,
			function(value: unknown): Ops.Decision<WarbandMembership>
				local held, current = membershipOf(value, partyId)
				local id, revision = seen.warbandId, if held ~= nil then held.revision else 0
				local function write(
					warbandId: string | false,
					at: number,
					pending: boolean
				): Ops.Decision<WarbandMembership>
					local entry = { partyId = partyId, warbandId = warbandId, revision = at, pending = pending }
					return { write = entry }
				end
				if held == nil then
					return { write = nil, refusal = "warband_membership_invalid" }
				elseif kind == "claim" then
					if current == nil then
						return write(id, revision + 1, true)
					end
					return if current.warbandId == id
						then { write = nil, keep = true, held = current }
						else { write = nil, refusal = "warband_membership_held" }
				elseif current == nil or current.warbandId ~= id or current.revision ~= seen.revision then
					return { write = nil, refusal = "warband_membership_moved" }
				end
				return if kind == "release" then write(false, revision + 1, false) else write(id, revision, false)
			end
		)
		return if settled.kept or not settled.ok
			then { ok = settled.ok, membership = settled.held, reason = settled.reason }
			else readMembership(partyId)
	end

	return {
		read = read,
		found = function(id: string, partyId: string, party: Warband.Party, revision: number): Warband.Result
			local result: Warband.Result = { ok = false, reason = "not_durable" }
			local outcome = store.update(recordKey(id), function(current: unknown): unknown
				if current ~= nil then
					result = { ok = false, reason = "warband_exists" }
					return nil
				end
				result = core.found(id, partyId, party, revision, clock())
				return if result.ok then result.state else nil
			end)
			return landed(id, result, outcome)
		end,
		apply = function(id: string, event: Warband.Event, parties: Warband.Parties): Warband.Result
			local result: Warband.Result = { ok = false, reason = "not_durable" }
			local unchanged = false
			local expected: ResultEnvelope.Result<unknown> = ResultEnvelope.ok(nil)
			local outcome = store.update(recordKey(id), function(current: unknown): unknown
				unchanged = false
				local state = core.project(current)
				if state == nil or state.warbandId ~= id then
					result = { ok = false, reason = "warband_invalid" }
					return nil
				end
				result = core.transition(state, event, parties, math.max(clock(), state.lastClockSec))
				unchanged = result.ok and result.state == state
				if unchanged then
					expected = Codec.copyData(current)
				end
				return if result.ok and not unchanged then result.state else nil
			end)
			if unchanged and ResultEnvelope.reason(outcome) == "callback_cancelled" then
				local observed = StorePort.confirm(store, recordKey(id), expected)
				return if observed.ok then result else { ok = false, reason = ResultEnvelope.reason(observed) }
			end
			return landed(id, result, outcome)
		end,
		readMembership = readMembership,
		writeMembership = writeMembership,
	}
end
