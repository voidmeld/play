--!strict

local Notes = require("../../../core/social/notes")
local Records = require("../../social-records")
local Spec = require("../../../../tools/fixtures/spec")
local Value = require("../../../kernel/value")

type Counter = { n: number, lastId: string? }
type Slip = { id: string, owner: number, payload: string? }

local function slip(id: string, owner: number, payload: string?): Slip
	return { id = id, owner = owner, payload = payload }
end

local function prefixed<T>(p: string): (T) -> string
	return function(x: T): string
		return p .. tostring(x)
	end
end

local function idOf(s: Slip): string
	return s.id
end

local function slipProject(v: unknown): Slip?
	local raw = Value.raw(v)
	return if raw ~= nil
			and type(raw.id) == "string"
			and type(raw.owner) == "number"
		then slip(raw.id, raw.owner, if type(raw.payload) == "string" then raw.payload else nil)
		else nil
end

local counterCore: Records.LedgerCore<string, Counter, string> = {
	empty = function(_s: string): Counter?
		return { n = 0 }
	end,
	project = function(v: unknown): Counter?
		local raw = Value.raw(v)
		return if raw ~= nil and type(raw.n) == "number"
			then { n = raw.n, lastId = if type(raw.lastId) == "string" then raw.lastId else nil }
			else nil
	end,
	apply = function(st: Counter, cmd: unknown, _now: number): Records.LedgerOutcome<Counter, string>
		local f = assert(Value.raw(cmd))
		local id = f.id
		if type(id) ~= "string" or f.kind == "refuse" then
			return {
				ok = false,
				replayed = false,
				reason = if type(id) == "string" then "no_supply" else "invalid_request",
			}
		elseif st.lastId == id then
			return { ok = true, state = st, replayed = true, fence = "f" }
		end
		return { ok = true, state = { n = st.n + 1, lastId = id }, replayed = false, receipts = { id } }
	end,
	invalid = "ledger_invalid",
}

local function failed(reason: string): Records.Outcome
	return { ok = false, reason = reason }
end

local function storeRig(mode: string?)
	local values: { [string]: unknown }, counters = {}, { writes = 0 }
	local store = {
		read = function(k: string): Records.Outcome
			return { ok = true, value = values[k], reason = nil }
		end,
		update = function(k: string, tx: (unknown) -> unknown): Records.Outcome
			if mode == "fail_before" then
				return failed("circuit_open")
			end
			local written = tx(values[k])
			if written == nil then
				return failed("callback_cancelled")
			end
			if mode == "speculative_retry" then
				assert(tx(written) == nil)
				return failed("callback_cancelled")
			end
			if mode ~= nil and string.sub(mode, 1, 6) == "index_" then
				values[k] = { a = { id = "a", owner = 3, payload = "other" } }
				if mode == "index_retry_conflict" then
					assert(tx(values[k]) == nil)
					return failed("callback_cancelled")
				end
				return if mode == "index_lost_reply"
					then failed("retry_exhausted")
					else { ok = true, value = values[k] }
			end
			counters.writes += 1
			values[k] = written
			return if mode == "commit_then_fail"
				then failed("retry_exhausted")
				else { ok = true, value = written, reason = nil }
		end,
	}
	return store, values, counters
end

local noteCore = Notes.notes({
	maxNotes = 40,
	maxNameLength = 64,
	maxIdLength = 128,
	maxPhraseIdLength = 64,
	maxPhraseTextLength = 80,
	maxReceipts = 80,
	maxPhrases = 12,
	noteTtlSec = 900,
	maxTime = 1000000000000,
	presetLabel = "System preset",
})

local function ledgerRig(mode: string?)
	local s, v, c = storeRig(mode)
	return assert(
		Records.ledger({ store = s, keyFor = prefixed("ledger/"), clock = Spec.always(1000), core = counterCore })
	),
		v,
		c
end

local function inboxRig(mode: string?)
	local s, _, c = storeRig(mode)
	return assert(Records.inbox({
		store = s,
		keyFor = prefixed("notes/"),
		clock = Spec.always(1000),
		guid = Spec.serial("note-"),
		core = noteCore,
		invalid = "inbox_invalid",
	})),
		c
end

local function keyedRig()
	local s, v = storeRig()
	return assert(Records.keyed({
		store = s,
		keyFor = prefixed("slip/"),
		project = slipProject,
		wire = function(s: Slip): unknown
			return if s.owner > 0 then { id = s.id, owner = s.owner } else nil
		end,
		idOf = idOf,
		prefix = "",
		invalid = "slip_invalid",
	})),
		v
end

local function indexRig(limit: number, mode: string?)
	local s, v = storeRig(mode)
	return assert(Records.index({
		store = s,
		keyFor = prefixed("index/"),
		read = slipProject,
		idOf = idOf,
		owns = function(s: Slip, u: number): boolean
			return s.owner == u
		end,
		same = function(l: Slip, r: Slip): boolean
			return l.owner == r.owner and l.payload == r.payload
		end,
		limit = limit,
	})),
		v
end

return table.freeze({ slip = slip, ledger = ledgerRig, inbox = inboxRig, keyed = keyedRig, index = indexRig })
