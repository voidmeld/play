--!strict
--!native

local Read = require("../../internal/read")
local Receipts = require("../../internal/receipts")
local Trust = require("../../internal/trust")
local Value = require("../../../kernel/value")

export type Head = { revision: number, lastClockSec: number, receipts: Receipts.Marks, receiptOrder: { string } }
export type Result<S> = { ok: boolean, state: S?, replayed: boolean, reason: string? }
export type Limits = {
	read maxId: number,
	read maxRevision: number,
	read maxTime: number,
	read maxReceipts: number,
	read maxFingerprint: number,
}
export type Config<S> = {
	read limits: Limits,
	read events: { [string]: { [string]: boolean } },
	read decode: (unknown) -> S?,
	read sound: (S) -> boolean,
	read head: (S) -> Head,
	read mark: (Value.Raw) -> string,
	read apply: (S, Value.Raw, number) -> string?,
}

local Ledger = {}

function Ledger.without<T>(rows: { T }, index: number?): { T }
	local kept = table.clone(rows)
	if index ~= nil then
		table.remove(kept, index)
	end
	return kept
end

function Ledger.with<T>(rows: { T }, row: T): { T }
	local grown = table.clone(rows)
	table.insert(grown, row)
	return grown
end

function Ledger.outcome<S>(state: S?, replayed: boolean, reason: string?): Result<S>
	local result: Result<S> = { ok = reason == nil, state = state, replayed = replayed, reason = reason }
	return Value.freezeDeep(result)
end

function Ledger.trust<S>(config: unknown, decode: (unknown) -> S?, sound: ((S) -> boolean)?): ((unknown) -> S?, (S) -> S)
	local project, record = Trust(decode)
	local whole = true
	for _, bound in Value.raw(config) or {} do
		whole = whole and (type(bound) ~= "number" or Value.whole(bound, 0, 9007199254740991) ~= nil)
	end
	return project,
		function(state: S): S
			return if whole and (sound == nil or sound(state)) then record(state) else Value.freezeDeep(state)
		end
end

function Ledger.steps<S>(config: Config<S & {}>): ((unknown, unknown, unknown) -> Result<S>, (S) -> S)
	local outcome, limits = Ledger.outcome, table.clone(config.limits)
	local project, admit = Ledger.trust(limits, config.decode, config.sound)
	return function(previous: unknown, eventValue: unknown, nowSecValue: unknown): Result<S>
		local current = project(previous)
		if current == nil or not config.sound(current) then
			return outcome(nil, false, "invalid_state")
		end
		local held, candidate = config.head(current), Value.raw(eventValue)
		local fields = if candidate == nil then nil else Read.lookup(config.events, candidate.kind)
		local event = if fields == nil then nil else Value.record(candidate, fields, true)
		local eventId: string? = if event == nil then nil else Value.opaque(event.eventId, limits.maxId)
		local nowSec = Value.whole(nowSecValue, held.lastClockSec, limits.maxTime)
		if
			event == nil
			or eventId == nil
			or nowSec == nil
			or Value.whole(event.expectedRevision, 0, limits.maxRevision) == nil
		then
			return outcome(current, false, "invalid_event")
		end
		local mark, prior = config.mark(event), held.receipts[eventId]
		if prior ~= nil then
			return outcome(current, prior == mark, if prior == mark then nil else "receipt_conflict")
		elseif event.expectedRevision ~= held.revision then
			return outcome(current, false, "revision_conflict")
		end
		local state = table.clone(current)
		local refusal = config.apply(state, event, nowSec)
		if refusal ~= nil then
			return outcome(state, false, refusal)
		end
		local head = config.head(state)
		head.revision += 1
		head.lastClockSec = nowSec
		head.receipts, head.receiptOrder = table.clone(head.receipts), table.clone(head.receiptOrder)
		Receipts.remember(head, eventId, mark, limits.maxReceipts)
		local readable = head.revision <= limits.maxRevision and #mark <= limits.maxFingerprint
		return outcome(if readable then admit(state) else state, false)
	end,
		admit
end

return table.freeze(Ledger)
