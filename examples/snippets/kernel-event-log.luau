--!strict

local Log = require("@play/src/kernel/event-log")
local Value = require("@play/src/kernel/value")

type Event = { id: string, actor: string, delta: number }
type Balances = { [string]: number }
local function decode(raw: unknown): (Event?, string?)
	local row = Value.record(raw, { id = true, actor = true, delta = true }, true)
	if row == nil then
		return nil, "event_invalid"
	end
	local id, actor, delta = Value.opaque(row.id, 16), Value.opaque(row.actor, 16), Value.whole(row.delta, -10, 10)
	if id == nil or actor == nil or delta == nil then
		return nil, "event_invalid"
	end
	return { id = id, actor = actor, delta = delta }, nil
end

local function identity(event: Event): string
	return event.id
end
local function equal(a: Event, b: Event): boolean
	return a.id == b.id and a.actor == b.actor and a.delta == b.delta
end
local function seed(): Balances
	return {}
end
local function apply(balances: Balances, event: Event): (Balances?, string?)
	local total = (balances[event.actor] or 0) + event.delta
	if total < 0 then
		return nil, "balance_negative"
	end
	local nextBalances = table.clone(balances)
	nextBalances[event.actor] = total
	return nextBalances, nil
end
local empty: Log.State<Event> = { events = {} }

local log = Log.create({ maxId = 16, decode = decode, identity = identity, equal = equal, seed = seed, apply = apply })
local credit = log.append(empty, { id = "event-1", actor = "actor-a", delta = 5 })
assert(credit.ok and credit.value.value["actor-a"] == 5 and not credit.value.replayed)
local retry = log.append(credit.value.state, { id = "event-1", actor = "actor-a", delta = 5 })
assert(retry.ok and retry.value.replayed and #retry.value.state.events == 1)
local conflict = log.append(credit.value.state, { id = "event-1", actor = "actor-a", delta = 6 })
assert(not conflict.ok and conflict.reason == "event_id_conflict")
local overdraw = log.append(credit.value.state, { id = "event-2", actor = "actor-a", delta = -6 })
assert(not overdraw.ok and overdraw.reason == "balance_negative")
local rebuilt = log.project({ events = credit.value.state.events })
assert(rebuilt.ok and rebuilt.value.value["actor-a"] == 5)

assert(#empty.events == 0)
local saved = log.snapshot(credit.value.state)
assert(saved.ok and saved.value ~= credit.value.state and #saved.value.events == 1)
local replayed =
	log.replay({ { id = "event-1", actor = "actor-a", delta = 5 }, { id = "event-1", actor = "actor-a", delta = 5 } })
assert(replayed.ok and #replayed.value.state.events == 1)
