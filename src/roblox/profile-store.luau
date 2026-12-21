--!strict

local Atomic = require("../kernel/store")
local Codec = require("../kernel/codec")
local Result = require("../kernel/result")
local SessionLock = require("../core/persistence/session-lock")
local Sessions = require("./profile-sessions")
local Transaction = require("./profile-transaction")
local Value = require("../kernel/value")

export type Schema<P> = {
	read migrate: (unknown) -> Result.Result<Codec.Migrated>,
	read decode: (Value.Raw) -> (P?, string?),
	read encode: (P) -> unknown,
	read create: (subjectId: string) -> P,
}
export type Config<P> = {
	read store: Atomic.Port,
	read owner: Sessions.Owner,
	read schema: Schema<P>,
	read sessionId: string,
	read keyFor: (subjectId: string) -> string,
	read clock: () -> number,
	read schedule: (number, () -> ()) -> () -> (),
	read spawn: ((() -> ()) -> () -> ())?,
	read wait: (() -> ())?,
	read report: ((kind: "write" | "drain" | "held", key: string, reason: string?) -> ())?,
	read leaseSeconds: number,
	read renewalSeconds: number,
	read retrySeconds: number,
	read drainSeconds: number,
	read jitter: (() -> number)?,
	read jitterFraction: number?,
}
export type Loaded<P> = { read profile: P, read created: boolean, read migratedFrom: number?, read revision: number }
export type Outcome = Sessions.Outcome
export type Commit = Transaction.Result

type Context = { read subjectId: string, read epoch: number }
type Entry<P> = { context: Context, profile: P, revision: number }

local ENVELOPE: { [string]: boolean } = { lock = true, revision = true, data = true }
table.freeze(ENVELOPE)

local function create<P>(config: Config<P>)
	config = table.freeze(table.clone(config))
	assert(Value.nonempty(config.sessionId), "profile store needs a session id")
	assert(Value.finite(config.leaseSeconds) and config.leaseSeconds > 0, "invalid lease seconds")
	assert(
		Value.finite(config.renewalSeconds)
			and config.renewalSeconds > 0
			and config.renewalSeconds < config.leaseSeconds,
		"renewal must fall inside the lease"
	)
	assert(Value.finite(config.retrySeconds) and config.retrySeconds >= 0, "invalid retry seconds")
	assert(Value.finite(config.drainSeconds) and config.drainSeconds >= 0, "invalid drain seconds")
	local schema = config.schema
	local sessionId = config.sessionId
	local transact = Atomic.transactor(config.store, config.clock)
	local entries: { [string]: Entry<P> } = {}
	local loading: { [string]: boolean } = {}
	local epoch = 0
	local disposed = false

	local function decoded(data: unknown): (P?, string?, number?)
		local migrated = schema.migrate(data)
		if not migrated.ok then
			return nil, migrated.reason, nil
		end
		local profile, refusal = schema.decode(migrated.value.value)
		if profile == nil then
			return nil, refusal or "record_invalid", nil
		end
		return profile, nil, if migrated.value.from ~= migrated.value.to then migrated.value.from else nil
	end

	local function encoded(profile: P): (unknown, string?)
		local data = schema.encode(profile)
		local checked = schema.migrate(data)
		if not checked.ok or checked.value.from ~= checked.value.to then
			return nil, "encode_invalid"
		end
		return data, nil
	end

	local function copy(profile: P): P
		local data = assert((encoded(profile)), "encode_invalid")
		return assert((decoded(data)), "encode_invalid")
	end

	local function equal(left: P, right: P): boolean
		return Codec.equalData(schema.encode(left), schema.encode(right))
	end

	local function envelope(raw: unknown): (SessionLock.LockState?, number?, unknown)
		local row = Value.record(raw, ENVELOPE, true)
		if row == nil then
			return nil, nil, nil
		end
		local revision = Value.whole(row.revision, 1, 9007199254740991)
		if revision == nil then
			return nil, nil, nil
		end
		return SessionLock.copy(row.lock), revision, row.data
	end

	local function entryOf(context: Context): Entry<P>?
		local entry = entries[context.subjectId]
		return if entry ~= nil and entry.context == context then entry else nil
	end

	local function write(
		profile: P,
		context: Context,
		_leaseExpiresAt: number,
		stillCurrent: () -> boolean,
		releaseAfterSave: boolean,
		_generation: number
	): Outcome
		local entry = entryOf(context)
		if entry == nil then
			return { ok = false, reason = "not_admitted" }
		end
		local data, invalid = encoded(profile)
		if data == nil then
			return { ok = false, reason = invalid }
		end
		local expiresAt = 0
		local result = transact(
			config.keyFor(context.subjectId),
			function(current: unknown, now: number): (unknown, string?)
				local lock, revision = envelope(current)
				if lock == nil or revision == nil then
					return nil, "record_invalid"
				end
				if not SessionLock.isLocked(lock, sessionId, now) then
					return nil, "lock_lost"
				end
				if not stillCurrent() then
					return nil, "operation_cancelled"
				end
				if revision >= 9007199254740991 then
					return nil, "revision_max"
				end
				local nextLock: SessionLock.LockState?
				if releaseAfterSave then
					nextLock = SessionLock.release(lock, sessionId)
					expiresAt = now
				else
					nextLock = SessionLock.tryAcquire(lock, sessionId, now, config.leaseSeconds).newState
					expiresAt = now + config.leaseSeconds
				end
				if nextLock == nil then
					return nil, "lock_lost"
				end
				return { lock = nextLock, revision = revision + 1, data = data }, nil
			end
		)
		if not result.ok then
			return { ok = false, reason = result.reason }
		end
		local _, revision = envelope(result.value)
		entry.revision = revision or entry.revision
		return { ok = true, expiresAt = expiresAt }
	end

	local dependencies: Sessions.Dependencies<Context, P> = {
		clock = config.clock,
		schedule = config.schedule,
		spawn = config.spawn,
		wait = config.wait,
		report = function(kind: "write" | "drain" | "held", key: string, reason: string?)
			if config.report ~= nil then
				config.report(kind, key, reason)
			end
		end,
		renewalDelay = config.renewalSeconds,
		retryDelay = config.retrySeconds,
		drainBudget = config.drainSeconds,
		jitter = config.jitter or function(): number
			return 0
		end,
		jitterFraction = config.jitterFraction or 0,
		keyFor = function(context: Context): string
			return context.subjectId
		end,
		same = function(left: Context, right: Context): boolean
			return left == right
		end,
		write = write,
	}
	local sessions = Sessions.new(config.owner, dependencies)

	local function readback(context: Context): (P?, string?)
		local read = config.store.read(config.keyFor(context.subjectId))
		if not read.ok then
			return nil, read.reason
		end
		local lock, _, data = envelope(read.value)
		if lock == nil then
			return nil, "record_invalid"
		end
		local profile, refusal = decoded(data)
		return profile, refusal
	end

	local transactionDependencies: Transaction.Dependencies<Context, P> = {
		sessions = {
			isAdmitted = function(context: Context): boolean
				return sessions.isAdmitted(context)
			end,
			save = function(context: Context): Outcome
				return sessions.save(context)
			end,
		},
		keyFor = function(context: Context): string
			return context.subjectId
		end,
		live = function(context: Context): P?
			local entry = entryOf(context)
			return if entry ~= nil then entry.profile else nil
		end,
		replace = function(context: Context, expected: P, nextProfile: P): boolean
			local entry = entryOf(context)
			if entry == nil or not equal(entry.profile, expected) then
				return false
			end
			entry.profile = nextProfile
			return true
		end,
		readback = readback,
		copy = copy,
		equal = equal,
		verify = equal,
	}
	local transactions = Transaction.new(transactionDependencies)

	local function load(subjectId: string): Result.Result<Loaded<P>>
		if disposed then
			return Result.fail("disposed")
		end
		if not Value.nonempty(subjectId) then
			return Result.fail("subject_invalid")
		end
		if entries[subjectId] ~= nil or loading[subjectId] then
			return Result.fail("already_loaded")
		end
		loading[subjectId] = true
		local created = false
		local migratedFrom: number? = nil
		local expiresAt = 0
		local ran, result = pcall(
			transact,
			config.keyFor(subjectId),
			function(current: unknown, now: number): (unknown, string?)
				created, migratedFrom = false, nil
				local lock: SessionLock.LockState = { sessionId = nil, lockExpiry = 0 }
				local revision = 0
				local data: unknown, invalid: string? = nil, nil
				if current == nil then
					created = true
					data, invalid = encoded(schema.create(subjectId))
				else
					local storedLock, storedRevision, storedData = envelope(current)
					if storedLock == nil or storedRevision == nil then
						return nil, "record_invalid"
					end
					lock, revision = storedLock, storedRevision
					local stored, refusal, from = decoded(storedData)
					if stored == nil then
						return nil, refusal or "record_invalid"
					end
					data, invalid = encoded(assert(stored))
					migratedFrom = from
				end
				local acquired = SessionLock.tryAcquire(lock, sessionId, now, config.leaseSeconds)
				if not acquired.granted or acquired.newState == nil then
					return nil, "session_held"
				end
				if revision >= 9007199254740991 then
					return nil, "revision_max"
				end
				if data == nil then
					return nil, invalid or "encode_invalid"
				end
				expiresAt = now + config.leaseSeconds
				return { lock = acquired.newState, revision = revision + 1, data = data }, nil
			end
		)
		loading[subjectId] = nil
		if not ran then
			return Result.fail("load_failed")
		end
		if not result.ok then
			return result
		end
		local lock, revision, data = envelope(result.value)
		local stored = if lock ~= nil then decoded(data) else nil
		if stored == nil or revision == nil or disposed then
			return Result.fail("readback_mismatch")
		end
		local profile: P = assert(stored)
		epoch += 1
		local context: Context = table.freeze({ subjectId = subjectId, epoch = epoch })
		local entry: Entry<P> = { context = context, profile = profile, revision = revision }
		entries[subjectId] = entry
		sessions.admit(context, expiresAt, function(): P?
			local current = entryOf(context)
			return if current ~= nil then current.profile else nil
		end, function()
			if entries[subjectId] == entry then
				entries[subjectId] = nil
			end
		end)
		return Result.ok({
			profile = copy(profile),
			created = created,
			migratedFrom = migratedFrom,
			revision = revision,
		})
	end

	local function read(subjectId: string): P?
		local entry = entries[subjectId]
		return if entry ~= nil then copy(entry.profile) else nil
	end

	local function commit(subjectId: string, change: (P) -> (P?, string?)): Commit
		local entry = entries[subjectId]
		if entry == nil then
			return { outcome = "rejected", restoration = "not_applied", reason = "not_admitted" }
		end
		return transactions.commit(entry.context, change)
	end

	local function save(subjectId: string): Outcome
		local entry = entries[subjectId]
		if entry == nil then
			return { ok = false, reason = "not_admitted" }
		end
		return sessions.save(entry.context)
	end

	local function release(subjectId: string): Outcome
		local entry = entries[subjectId]
		if entry == nil then
			return { ok = false, reason = "not_admitted" }
		end
		return sessions.unload(entry.context)
	end

	local function drain(): { [string]: Outcome }
		return sessions.drain()
	end

	local function isLoaded(subjectId: string): boolean
		return entries[subjectId] ~= nil
	end

	local function revisionOf(subjectId: string): number?
		local entry = entries[subjectId]
		return if entry ~= nil then entry.revision else nil
	end

	local function dispose()
		if disposed then
			return
		end
		disposed = true
		sessions.dispose()
		table.clear(entries)
	end

	return table.freeze({
		load = load,
		read = read,
		commit = commit,
		save = save,
		release = release,
		drain = drain,
		isLoaded = isLoaded,
		revision = revisionOf,
		dispose = dispose,
	})
end

export type API = { read create: typeof(create) }
local api: API = { create = create }
return table.freeze(api)
