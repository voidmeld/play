--!strict

local Ops = require("./social-ops")
local ResultEnvelope = require("../../kernel/result")
local StorePort = require("../../kernel/store")

type Outcome<S> = { ok: true, state: S, replayed: boolean, reason: nil } | Ops.Refused
type CoreResult<S> = { ok: boolean, state: S?, replayed: boolean, reason: string? }
export type Kind<S> = {
	read name: string,
	read keyFor: (string) -> string,
	read project: (unknown) -> S?,
	read identity: (S) -> string,
	read clockOf: (S) -> number,
	read transition: (S, unknown, number) -> CoreResult<S>,
}

local function refused(reason: string?): Ops.Refused
	return Ops.refused(reason or "not_durable")
end

local function accepted<S>(state: S?, replayed: boolean, invalid: string): Outcome<S>
	return if state == nil
		then Ops.refused(invalid)
		else { ok = true, state = state, replayed = replayed, reason = nil }
end

return function<S>(store: StorePort.Port, clock: () -> number, kind: Kind<S>)
	local function stateOf(value: unknown, id: string): S?
		local state = kind.project(value)
		return if state ~= nil and kind.identity(state) == id then state else nil
	end

	local function read(id: string): Outcome<S>
		local outcome = store.read(kind.keyFor(id))
		if not outcome.ok then
			return refused(ResultEnvelope.reason(outcome))
		elseif outcome.value == nil then
			return Ops.refused(kind.name .. "_unknown")
		end
		return accepted(stateOf(outcome.value, id), false, "record_invalid")
	end

	local function create(id: string, build: (number) -> CoreResult<S>): Outcome<S>
		local created = false
		local settled = Ops.transact(store, kind.keyFor, id, function(current: unknown): Ops.Decision<S>
			created = false
			if current ~= nil then
				return { write = nil, refusal = kind.name .. "_exists" }
			end
			local result = build(clock())
			if not result.ok then
				return { write = nil, refusal = result.reason }
			end
			created = result.state ~= nil
			return { write = result.state }
		end)
		if not settled.ok or not created then
			return refused(settled.reason)
		end
		return accepted(stateOf(settled.value, id), false, "readback_mismatch")
	end

	local function apply(id: string, event: unknown): Outcome<S>
		local key = kind.keyFor(id)
		local settled = Ops.transact(
			store,
			function(_id: string): string
				return key
			end,
			id,
			function(current: unknown): Ops.Decision<S>
				local state = stateOf(current, id)
				if state == nil then
					local refusal = if current == nil then kind.name .. "_unknown" else "record_invalid"
					return { write = nil, refusal = refusal }
				end
				local result = kind.transition(state, event, math.max(clock(), kind.clockOf(state)))
				if not result.ok then
					return { write = nil, refusal = result.reason }
				elseif result.replayed then
					return { write = nil, keep = result.state ~= nil, held = result.state }
				end
				return { write = result.state }
			end
		)
		if not settled.ok then
			return refused(settled.reason)
		end
		local state = if settled.kept then settled.held else stateOf(settled.value, id)
		return accepted(state, settled.kept, "record_invalid")
	end

	return { read = read, create = create, apply = apply }
end
