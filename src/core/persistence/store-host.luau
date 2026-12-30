--!strict
--!native
local Codec = require("../../kernel/codec")
local Tagged = require("./internal/tagged-update")
local Value = require("../../kernel/value")
local WriteQueue = require("./internal/write-queue")
export type Outcome = { ok: boolean, value: unknown, reason: string? }
export type DrainOutcome = { ok: boolean, flushed: number, remaining: number, reason: string? }
export type Operation = "Get" | "Set" | "Update"
export type Observation = {
	store: string,
	operation: Operation,
	durationMs: number,
	budgetWaitMs: number,
	budgetSleeps: number,
	retries: number,
}
export type Observer = (Observation) -> ()
export type BudgetKind = "get" | "set" | "update"
export type QueuedWrite = WriteQueue.QueuedWrite
export type Circuit = WriteQueue.Circuit
export type RawKeyInfo = Tagged.RawKeyInfo
export type RawTransform = Tagged.RawTransform
export type RawStore = {
	GetAsync: (RawStore, string, unknown?) -> unknown,
	SetAsync: (RawStore, string, unknown, { number }?) -> (),
	UpdateAsync: (RawStore, string, RawTransform) -> ...unknown,
}
export type RealDependencies = {
	raw: RawStore,
	sleep: (number) -> (),
	jitter: () -> number,
	now: () -> number,
	clock: () -> number,
	requestBudget: ((BudgetKind) -> number)?,
	waitForBudget: ((BudgetKind) -> (boolean, number?))?,
	observer: (() -> Observer?)?,
	uncachedOptions: () -> unknown,
	validUncachedOptions: (unknown) -> boolean,
	userIdsOf: ((key: string, value: unknown) -> { number }?)?,
}
export type MemoryStore = {
	name: string,
	get: (string) -> unknown,
	set: (string, unknown) -> (),
	update: (string, (unknown) -> unknown) -> unknown,
}
export type TestOptions = { rerun: boolean?, fault: (() -> string?)? }
export type Store = {
	read name: string,
	read backend: "real" | "memory",
	read get: (string) -> unknown,
	read getOutcome: (string) -> Outcome,
	read getUncachedOutcome: (string) -> Outcome,
	read set: (string, unknown) -> Outcome,
	read update: (string, (unknown) -> unknown) -> unknown,
	read updateOutcome: (string, (unknown) -> unknown) -> Outcome,
	read flushQueuedWrites: () -> number,
	read hasPendingWrite: (string) -> boolean,
	read isReadOnly: () -> boolean,
	read readBudget: (() -> number)?,
	read writeBudget: (() -> number)?,
}
export type Config = {
	clock: () -> number,
	maxKeyBytes: number,
	maxAttempts: number,
	backoff: (number, number) -> number,
	retry: <T>(() -> (boolean, T), (number) -> (), () -> number) -> (boolean, T),
	warning: (string) -> (),
}
local StoreHost = {}
local function drainQueuedWrites(
	flush: () -> number,
	remaining: () -> number,
	deadline: number,
	clock: () -> number,
	sleep: (number) -> ()
): DrainOutcome
	if deadline ~= deadline or deadline <= -math.huge or deadline >= math.huge then
		return { ok = false, flushed = 0, remaining = remaining(), reason = "deadline_invalid" }
	end
	local flushed = 0
	local passes = 0
	while true do
		local pending = remaining()
		if pending == 0 then
			return { ok = true, flushed = flushed, remaining = 0, reason = nil }
		end
		local current = clock()
		if current >= deadline then
			return { ok = false, flushed = flushed, remaining = pending, reason = "deadline_exceeded" }
		end
		passes += 1
		if passes > 1000 then
			return { ok = false, flushed = flushed, remaining = pending, reason = "drain_stalled" }
		end
		local ok, count = pcall(flush)
		if not ok then
			return { ok = false, flushed = flushed, remaining = remaining(), reason = "flush_failed" }
		end
		flushed += count
		if remaining() > 0 then
			sleep(math.min(0.05, math.max(0, deadline - current)))
		end
	end
end
StoreHost.drain = drainQueuedWrites

function StoreHost.create(config: Config)
	local MAX_ATTEMPTS = config.maxAttempts
	local backoff = config.backoff
	local retry = config.retry
	local emitWarning = config.warning
	local function success(value: unknown): Outcome
		return { ok = true, value = value, reason = nil }
	end

	local function failure(reason: string): Outcome
		return { ok = false, value = nil, reason = reason }
	end

	local function noObserver(): Observer?
		return nil
	end

	local function report(
		observer: Observer,
		store: string,
		operation: Operation,
		startedAt: number,
		budgetedAt: number,
		endedAt: number,
		sleeps: number,
		attempts: number
	)
		pcall(
			observer,
			Value.freezeDeep({
				store = store,
				operation = operation,
				durationMs = math.floor((endedAt - startedAt) * 1000 + 0.5),
				budgetWaitMs = math.floor((budgetedAt - startedAt) * 1000 + 0.5),
				budgetSleeps = sleeps,
				retries = math.max(attempts - 1, 0),
			})
		)
	end

	local function copied(value: unknown): Outcome
		local copy = Codec.copyData(value)
		return if copy.ok then success(copy.value) else failure("value_invalid")
	end

	local function makeMemoryStore(store: MemoryStore, options: TestOptions?, observerOf: () -> Observer?): Store
		local function boundedKey(key: string)
			if #key > config.maxKeyBytes then
				error(("data store key exceeds %d bytes"):format(config.maxKeyBytes), 2)
			end
		end
		local rerun = options ~= nil and options.rerun == true
		local fault = if options ~= nil then options.fault else nil

		local function injected(): Outcome?
			local reason = if fault ~= nil then fault() else nil
			return if reason ~= nil then failure(reason) else nil
		end

		local function observed<T>(operation: Operation, run: () -> T): T
			local observer = observerOf()
			if observer == nil then
				return run()
			end
			local startedAt = config.clock()
			local value = run()
			report(observer, store.name, operation, startedAt, startedAt, config.clock(), 0, 0)
			return value
		end

		local function updateOutcome(key: string, transform: (unknown) -> unknown): Outcome
			boundedKey(key)
			local staged = copied(store.get(key))
			for _ = 1, if rerun then 2 else 1 do
				if not staged.ok then
					return staged
				end
				local ran, nextValue = pcall(transform, staged.value)
				if not ran then
					return failure("retry_exhausted")
				end
				staged = copied(nextValue)
				if nextValue == nil then
					break
				end
			end
			if not staged.ok then
				return staged
			end
			if staged.value ~= nil then
				store.set(key, staged.value)
			end
			return injected() or if staged.value == nil then failure("callback_cancelled") else copied(staged.value)
		end

		local function getOutcome(key: string): Outcome
			boundedKey(key)
			return observed("Get", function(): Outcome
				return injected() or copied(store.get(key))
			end)
		end
		local facade: Store = {
			name = store.name,
			backend = "memory",
			get = function(key: string): unknown
				boundedKey(key)
				return observed("Get", function(): unknown
					return store.get(key)
				end)
			end,
			getOutcome = getOutcome,
			getUncachedOutcome = getOutcome,
			set = function(key: string, value): Outcome
				boundedKey(key)
				return observed("Set", function(): Outcome
					local refused = injected()
					if refused ~= nil then
						return refused
					end
					store.set(key, value)
					return success(nil)
				end)
			end,
			update = function(key: string, transform: (unknown) -> unknown): unknown
				boundedKey(key)
				return observed("Update", function(): unknown
					return store.update(key, transform)
				end)
			end,
			updateOutcome = function(key: string, transform: (unknown) -> unknown): Outcome
				return observed("Update", function(): Outcome
					return updateOutcome(key, transform)
				end)
			end,
			flushQueuedWrites = function(): number
				return 0
			end,
			hasPendingWrite = function(_key: string): boolean
				return false
			end,
			isReadOnly = function(): boolean
				return false
			end,
		}
		return table.freeze(facade)
	end

	local function makeRealStore(name: string, state: unknown, circuit: Circuit, dependencies: RealDependencies): Store
		local raw, sleep, jitter = dependencies.raw, dependencies.sleep, dependencies.jitter
		local now, clock = dependencies.now, dependencies.clock
		local requestBudget = dependencies.requestBudget
		local function awaitBudget(kind: BudgetKind): (boolean, number?)
			if requestBudget == nil then
				return false, 0
			end
			local waited = 0
			while requestBudget(kind) < 1 and waited < MAX_ATTEMPTS do
				sleep(backoff(waited, 1))
				waited += 1
			end
			return requestBudget(kind) >= 1, waited
		end
		local waitForBudget = dependencies.waitForBudget or awaitBudget
		local observerOf = dependencies.observer or noObserver
		local userIdsOf = dependencies.userIdsOf

		local function updating(key: string, transform: (unknown) -> unknown): WriteQueue.Call
			local tagged = Tagged.transform(key, transform, userIdsOf)
			return function(): ...unknown
				return raw:UpdateAsync(key, tagged)
			end
		end

		local function perform(
			operation: Operation,
			kind: BudgetKind,
			gated: boolean,
			call: () -> ...unknown
		): (boolean, boolean, unknown)
			local observer = observerOf()
			local startedAt = if observer ~= nil then clock() else 0
			local budgeted, sleeps = (if gated then waitForBudget else awaitBudget)(kind)
			local budgetedAt = if observer ~= nil then clock() else 0
			local attempts = 0
			local ok: boolean, result: unknown = false, nil
			if budgeted or not gated then
				ok, result = retry(function()
					attempts += 1
					local ran, value = pcall(call)
					return ran, value
				end, sleep, jitter)
			end
			if observer ~= nil then
				report(observer, name, operation, startedAt, budgetedAt, clock(), sleeps or 0, attempts)
			end
			return budgeted, ok, result
		end

		local function canAttempt(): boolean
			return circuit.canAttempt(now())
		end

		local enqueueWrite, flushQueuedWrites = WriteQueue.create(
			name,
			state,
			circuit,
			now,
			function(kind: WriteQueue.Kind, call: WriteQueue.Call): (boolean, unknown)
				local budgeted, ok, result = perform(if kind == "set" then "Set" else "Update", kind, true, call)
				if not budgeted then
					return false, "budget_exhausted"
				end
				return ok, result
			end,
			emitWarning
		)

		local function writeFailure(result: unknown): Outcome
			return failure(if result == "budget_exhausted" then "budget_exhausted" else "retry_exhausted")
		end

		local function getOutcome(key: string, uncached: boolean): Outcome
			if not canAttempt() then
				return failure("circuit_open")
			end
			local options: unknown = nil
			if uncached then
				local made, value = pcall(dependencies.uncachedOptions)
				if not made or value == nil or not dependencies.validUncachedOptions(value) then
					return failure("uncached_read_unavailable")
				end
				options = value
			end
			circuit.begin(now())
			local budgeted, ok, result = perform("Get", "get", true, function(): unknown
				return raw:GetAsync(key, options)
			end)
			if not budgeted then
				circuit.failure(now(), "budget_exhausted")
				return failure("budget_exhausted")
			end
			if not ok then
				circuit.failure(now(), result)
				return failure("retry_exhausted")
			end
			circuit.success()
			return success(result)
		end
		local facade: Store = {
			name = name,
			backend = "real",
			get = function(key: string): unknown
				if not canAttempt() then
					emitWarning(
						string.format("[DataStoreResource] %s:get(%s) skipped: datastore circuit open", name, key)
					)
					return nil
				end
				circuit.begin(now())
				local _, ok, result = perform("Get", "get", false, function(): unknown
					return raw:GetAsync(key)
				end)
				if not ok then
					circuit.failure(now(), result)
					emitWarning(string.format("[DataStoreResource] %s:get(%s) failed: %s", name, key, tostring(result)))
					return nil
				end
				circuit.success()
				return result
			end,
			getOutcome = function(key: string): Outcome
				return getOutcome(key, false)
			end,
			getUncachedOutcome = function(key: string): Outcome
				return getOutcome(key, true)
			end,
			set = function(key: string, value): Outcome
				local function write(allowed: boolean): (WriteQueue.Run?, string?)
					return enqueueWrite(key, "set", value, allowed, true, function()
						local userIds = if userIdsOf ~= nil then userIdsOf(key, value) else nil
						if userIds == nil then
							raw:SetAsync(key, value)
						else
							raw:SetAsync(key, value, userIds)
						end
					end)
				end
				local allowed = canAttempt()
				local settled, refusal = write(allowed)
				if settled == nil and refusal == "queue_full" then
					flushQueuedWrites(nil)
					allowed = canAttempt()
					settled, refusal = write(allowed)
				end
				if settled == nil then
					return failure(refusal or "queue_failed")
				end
				if allowed then
					flushQueuedWrites(key)
				end
				if not settled.completed then
					return failure(if allowed then "write_pending" else "circuit_open")
				end
				return if settled.ok then success(nil) else writeFailure(settled.result)
			end,
			update = function(key: string, transform: (unknown) -> unknown): unknown
				local allowed = canAttempt()
				local settled = enqueueWrite(key, "update", transform, allowed, true, updating(key, transform))
				if allowed then
					flushQueuedWrites(nil)
				end
				return if settled ~= nil and settled.ok then settled.result else nil
			end,
			updateOutcome = function(key: string, transform: (unknown) -> unknown): Outcome
				if circuit.hasQueued(name, key) then
					return failure("write_pending")
				end
				if not canAttempt() then
					return failure("circuit_open")
				end
				local settled, refusal = enqueueWrite(key, "update", transform, true, false, updating(key, transform))
				if settled == nil then
					return failure(refusal or "queue_failed")
				end
				flushQueuedWrites(key)
				if not settled.completed then
					return failure("write_pending")
				end
				if not settled.ok then
					return writeFailure(settled.result)
				end
				return if settled.result == nil then failure("callback_cancelled") else success(settled.result)
			end,
			flushQueuedWrites = function(): number
				return flushQueuedWrites(nil)
			end,
			readBudget = function(): number
				return if requestBudget ~= nil then requestBudget("get") else math.huge
			end,
			writeBudget = function(): number
				return if requestBudget ~= nil then requestBudget("update") else math.huge
			end,
			hasPendingWrite = function(key: string): boolean
				return circuit.hasQueued(name, key)
			end,
			isReadOnly = function(): boolean
				return circuit.isReadOnly()
			end,
		}
		return table.freeze(facade)
	end

	return table.freeze({ memory = makeMemoryStore, real = makeRealStore, drain = drainQueuedWrites })
end
return table.freeze(StoreHost)
