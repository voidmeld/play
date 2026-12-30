--!strict
--!native

export type Kind = "set" | "update"
export type Call = () -> ...unknown
export type Run = {
	read kind: Kind,
	read call: Call,
	read retained: boolean,
	completed: boolean,
	ok: boolean,
	result: unknown,
}
export type QueuedWrite = { id: string, storeName: string, key: string, nextAttemptAt: number }
export type Circuit = {
	success: () -> (),
	failure: (number, unknown) -> (),
	canAttempt: (number) -> boolean,
	begin: (number) -> (),
	enqueue: (
		{ storeName: string, key: string, kind: "set" | "update", payload: unknown },
		number
	) -> (boolean, string?, QueuedWrite?),
	markFailure: (string, number, unknown) -> (),
	markSuccess: (string) -> (),
	hasQueued: (string, string) -> boolean,
	isReadOnly: () -> boolean,
	list: () -> { QueuedWrite },
}

local MAX_ATTEMPTS_PER_FLUSH = 10
type Held = { runs: { [string]: Run }, inFlight: { [string]: boolean } }
local heldByState: { [unknown]: Held } = setmetatable({}, { __mode = "k" })

local function create(
	name: string,
	state: unknown,
	circuit: Circuit,
	now: () -> number,
	execute: (Kind, Call) -> (boolean, unknown),
	warn: (string) -> ()
)
	local held = heldByState[state] or { runs = {}, inFlight = {} }
	heldByState[state] = held
	local runs, inFlight = held.runs, held.inFlight

	local function enqueue(
		key: string,
		kind: Kind,
		payload: unknown,
		allowed: boolean,
		retained: boolean,
		call: Call
	): (Run?, string?)
		local queued, reason, item =
			circuit.enqueue({ storeName = name, key = key, kind = kind, payload = payload }, now())
		if not queued then
			warn(string.format("[DataStoreResource] %s:%s(%s) queue failed: %s", name, kind, key, tostring(reason)))
			return nil, reason
		end
		if item == nil then
			return nil, "queue_item_missing"
		end
		local run: Run = { kind = kind, call = call, retained = retained, completed = false, ok = false, result = nil }
		runs[item.id] = run
		if not allowed then
			circuit.markFailure(item.id, now(), "datastore_circuit_open")
		end
		return run, nil
	end

	local function settle(run: Run, ok: boolean, result: unknown)
		if not run.completed then
			run.completed, run.ok, run.result = true, ok, result
		end
	end

	local function attempt(id: string, run: Run): boolean
		inFlight[id] = true
		local executed, ok, result = pcall(execute, run.kind, run.call)
		inFlight[id] = nil
		if not executed then
			ok, result = false, ok
		end
		if ok then
			runs[id] = nil
			circuit.markSuccess(id)
			circuit.success()
			settle(run, true, result)
			return true
		end
		if run.retained then
			circuit.markFailure(id, now(), result)
		else
			runs[id] = nil
			circuit.markSuccess(id)
		end
		local failed = result ~= "budget_exhausted"
		if failed then
			circuit.failure(now(), result)
		end
		settle(run, false, result)
		if failed then
			warn(string.format("[DataStoreResource] %s queued write failed: %s", name, tostring(result)))
		end
		return false
	end

	local function flush(targetKey: string?): number
		local currentTime = now()
		if not circuit.canAttempt(currentTime) then
			return 0
		end
		circuit.begin(currentTime)
		local flushed, attempted = 0, 0
		local blockedKeys: { [string]: boolean } = {}
		for _, queued in table.clone(circuit.list()) do
			local id, key = queued.id, queued.key
			if queued.storeName ~= name or (targetKey ~= nil and key ~= targetKey) or blockedKeys[key] then
				continue
			end
			if inFlight[id] or queued.nextAttemptAt > currentTime then
				blockedKeys[key] = true
				continue
			end
			if attempted >= MAX_ATTEMPTS_PER_FLUSH then
				break
			end
			attempted += 1
			local run = runs[id]
			if run == nil then
				circuit.markFailure(id, currentTime, "queued_callback_missing")
				circuit.failure(now(), "queued_callback_missing")
				warn(string.format("[DataStoreResource] %s queued write callback missing", name))
				blockedKeys[key] = true
			elseif attempt(id, run) then
				flushed += 1
			else
				blockedKeys[key] = true
				if not circuit.canAttempt(currentTime) then
					break
				end
			end
		end
		return flushed
	end

	return enqueue, flush
end

return table.freeze({ create = create })
