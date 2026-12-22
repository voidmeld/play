--!strict

local Atomic = require("../kernel/store")
local Codec = require("../kernel/codec")
local Layout = require("../core/persistence/profile-layout")
local Result = require("../kernel/result")
local SessionLock = require("../core/persistence/session-lock")
local Sessions = require("./profile-sessions")
local Transaction = require("./profile-transaction")
local Value = require("../kernel/value")

export type Imported = { read data: unknown, read lock: unknown }
export type Schema<P> = {
	read version: number,
	read versionField: string?,
	read migrate: (unknown) -> Result.Result<Codec.Migrated>,
	read decode: (Value.Raw) -> (P?, string?),
	read encode: (P) -> unknown,
	read create: (subjectId: string) -> P,
	read import: ((subjectId: string, stored: unknown) -> (Imported?, string?))?,
}
export type Config<P> = {
	read store: Atomic.Port,
	read owner: Sessions.Owner?,
	read schema: Schema<P>,
	read layout: Layout.Layout?,
	read sessionId: string,
	read keyFor: (subjectId: string) -> string,
	read clock: (() -> number)?,
	read clockTolerance: number?,
	read schedule: (number, () -> ()) -> () -> (),
	read spawn: (() -> ()) -> () -> (),
	read wait: () -> (),
	read report: ((kind: "write" | "drain" | "held", key: string, reason: string?) -> ())?,
	read onLost: ((subjectId: string, reason: string, profile: P) -> ())?,
	read leaseSeconds: number,
	read renewalSeconds: number,
	read retrySeconds: number,
	read drainSeconds: number,
	read jitter: (() -> number)?,
	read jitterFraction: number?,
	read limits: Codec.Limits?,
}
export type Loaded<P> = {
	read profile: P,
	read created: boolean,
	read imported: boolean,
	read migratedFrom: number?,
	read revision: number,
}
export type Outcome = Sessions.Outcome
export type Commit = {
	read ok: boolean,
	read outcome: Transaction.Outcome,
	read restoration: Transaction.Restoration,
	read reason: string?,
	read saveReason: string?,
}

type Context = { read subjectId: string, read epoch: number }
type Released = { read revision: number, read data: unknown, read leaseExpiry: number }
type Entry<P> = {
	context: Context,
	profile: P,
	revision: number,
	writes: number,
	installedAt: number?,
	released: Released?,
}

local MAX_REVISION = 9007199254740991
local DEFAULT_TOLERANCE = 5
local DEFAULT_LIMITS: Codec.Limits = {
	maxEntries = 200000,
	maxDepth = 32,
	maxString = 3500000,
	maxKey = 3500000,
	maxBytes = 3500000,
}

local function wallClock(): number
	return os.time()
end

local function create<P>(config: Config<P>)
	config = table.freeze(table.clone(config))
	assert(Value.nonempty(config.sessionId), "profile store needs a session id")
	assert(Value.finite(config.leaseSeconds) and config.leaseSeconds > 0, "invalid lease seconds")
	assert(
		Value.finite(config.renewalSeconds)
			and config.renewalSeconds > 0
			and config.renewalSeconds + config.retrySeconds < config.leaseSeconds,
		"renewal and one retry must fall inside the lease"
	)
	assert(Value.finite(config.retrySeconds) and config.retrySeconds >= 0, "invalid retry seconds")
	assert(Value.finite(config.drainSeconds) and config.drainSeconds >= 0, "invalid drain seconds")
	assert(type(config.spawn) == "function" and type(config.wait) == "function", "profile store needs spawn and wait")
	local supplied = config.owner
	local scope: Sessions.Owner? = if supplied == nil then Sessions.scope() else nil
	local owner: Sessions.Owner = supplied or assert(scope)
	assert(
		type(owner) == "table"
			and type(owner.own) == "function"
			and type(owner.createChild) == "function"
			and type(owner.dispose) == "function"
			and type(owner.size) == "function",
		"invalid owner"
	)
	local schema = config.schema
	assert(Value.whole(schema.version, 1, MAX_REVISION) ~= nil, "invalid schema version")
	local versionField = schema.versionField or "schemaVersion"
	assert(Value.nonempty(versionField), "invalid version field")
	local tolerance = config.clockTolerance or DEFAULT_TOLERANCE
	assert(Value.finite(tolerance) and tolerance >= 0, "invalid clock tolerance")
	local sessionId = config.sessionId
	local layout: Layout.Layout = config.layout or Layout.envelope
	local source: () -> number = config.clock or wallClock
	local latest = -math.huge
	local function clock(): number
		local reading = source()
		if reading < latest and latest - reading <= tolerance then
			return latest
		end
		if reading > latest then
			latest = reading
		end
		return reading
	end
	local store = config.store
	local storable = Codec.storable(config.limits or DEFAULT_LIMITS)
	local transact = Atomic.transactor(store, clock, tolerance)
	local entries: { [string]: Entry<P> } = {}
	local loading: { [string]: boolean } = {}
	local stranded: { [string]: number } = {}
	local epoch = 0
	local draining = false
	local disposed = false

	local function expiry(now: number): number
		return math.ceil(now + config.leaseSeconds)
	end

	local function versionOf(row: Value.Raw): unknown
		return row[versionField]
	end

	local function decodeCurrent(row: Value.Raw): (P?, string?, string?)
		local ran, profile, refusal = pcall(schema.decode, row)
		if not ran then
			return nil, "decode_failed", tostring(profile)
		end
		if profile == nil then
			return nil, refusal or "record_invalid", nil
		end
		return profile, nil, nil
	end

	local function fromCurrent(data: unknown): (P?, string?, string?)
		local copied = Codec.copyData(data)
		local row = if copied.ok then Value.raw(copied.value) else nil
		if row == nil or versionOf(row) ~= schema.version then
			return nil, "record_invalid", nil
		end
		return decodeCurrent(row)
	end

	local function fromStored(data: unknown): (P?, string?, string?, number?)
		local ran, migrated = pcall(schema.migrate, data)
		if not ran then
			return nil, "migration_failed", tostring(migrated), nil
		end
		if not migrated.ok then
			return nil, migrated.reason, migrated.detail, nil
		end
		local moved = migrated.value
		if moved.to ~= schema.version then
			return nil, "migration_failed", "migrate stopped at version " .. tostring(moved.to), nil
		end
		local profile, refusal, detail = decodeCurrent(moved.value)
		if profile == nil then
			return nil, refusal, detail, nil
		end
		return profile, nil, nil, if moved.from ~= moved.to then moved.from else nil
	end

	local function encoded(profile: P): (unknown, string?, string?)
		local ran, data = pcall(schema.encode, profile)
		if not ran then
			return nil, "encode_failed", tostring(data)
		end
		local kept = storable(data)
		if not kept.ok then
			return nil, "encode_invalid", kept.reason
		end
		local row = Value.raw(kept.value)
		if row == nil or versionOf(row) ~= schema.version then
			return nil, "encode_invalid", versionField
		end
		return kept.value, nil, nil
	end

	local function copy(profile: P): P
		local data, invalid = encoded(profile)
		assert(data ~= nil, invalid or "encode_invalid")
		local copied, refusal = fromCurrent(data)
		return assert(copied, refusal or "record_invalid")
	end

	local function equal(left: P, right: P): boolean
		local first, second = encoded(left), encoded(right)
		return first ~= nil and second ~= nil and Codec.equalData(first, second)
	end

	local function unreadable(reason: string?): string
		return if reason == "envelope_unsupported" or reason == "layout_failed" then reason else "record_invalid"
	end

	local function entryOf(context: Context): Entry<P>?
		local entry = entries[context.subjectId]
		return if entry ~= nil and entry.context == context then entry else nil
	end

	local function releaseLanded(entry: Entry<P>, stored: Layout.Stored, now: number): boolean
		local released = entry.released
		local holder = stored.lock.sessionId
		if released == nil or holder == sessionId then
			return false
		end
		if Codec.equalData(stored.data, released.data) then
			return holder ~= nil or stored.revision == nil or stored.revision == released.revision
		end
		return holder ~= nil and now + tolerance < released.leaseExpiry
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
		entry.writes += 1
		local data, invalid = encoded(profile)
		if data == nil then
			return { ok = false, reason = invalid }
		end
		local key = config.keyFor(context.subjectId)
		local expiresAt = 0
		local refused: string? = nil
		local ran = false
		local base: number? = nil
		local wrote = 0
		local sealedBefore: unknown = nil
		local baseBefore: number? = nil
		local wroteBefore, expiresBefore = 0, 0
		local result = transact(key, function(current: unknown, now: number): (unknown, string?)
			refused, base, ran, wrote = nil, nil, true, 0
			if sealedBefore ~= nil and Codec.equalData(current, sealedBefore) then
				base, wrote, expiresAt = baseBefore, wroteBefore, expiresBefore
				return current, nil
			end
			local stored, bad = Layout.open(layout, current)
			if stored == nil then
				refused = unreadable(bad)
				return nil, refused
			end
			local known = stored.revision
			base = known
			local lock = stored.lock
			if lock.sessionId ~= sessionId then
				if releaseAfterSave and releaseLanded(entry, stored, now) then
					expiresAt = now
					refused = "already_released"
				else
					refused = "lock_lost"
				end
				return nil, refused
			end
			if not stillCurrent() then
				refused = "operation_cancelled"
				return nil, refused
			end
			local revision = (known or entry.revision) + 1
			if revision > MAX_REVISION then
				refused = "revision_max"
				return nil, refused
			end
			local nextLock: SessionLock.LockState = { sessionId = nil, lockExpiry = 0 }
			expiresAt = now
			if not releaseAfterSave then
				expiresAt = expiry(now)
				local held: SessionLock.LockState = { sessionId = sessionId, lockExpiry = expiresAt }
				nextLock = held
			end
			local sealed, broken =
				Layout.seal(layout, { lock = nextLock, revision = revision, data = data, ext = stored.ext })
			if sealed == nil then
				refused = broken or "layout_invalid"
				return nil, refused
			end
			wrote = revision
			if releaseAfterSave then
				entry.released = { revision = revision, data = data, leaseExpiry = lock.lockExpiry }
			end
			sealedBefore, baseBefore, wroteBefore, expiresBefore = sealed, base, wrote, expiresAt
			return sealed, nil
		end)
		local decided = refused
		if result.ok then
			entry.revision = math.max(entry.revision, wrote)
			return { ok = true, expiresAt = expiresAt }
		end
		if decided == "already_released" then
			return { ok = true, expiresAt = expiresAt }
		end
		if decided == "lock_lost" or decided == "record_invalid" or decided == "envelope_unsupported" then
			return { ok = false, reason = decided, lost = true }
		end
		if decided ~= nil then
			return { ok = false, reason = decided }
		end
		if not ran then
			return { ok = false, reason = result.reason }
		end
		local seen = base
		entry.revision = math.max(entry.revision, seen or 0)
		local read = store.read(key)
		local stored = if read.ok then Layout.open(layout, read.value) else nil
		if stored ~= nil and releaseAfterSave then
			local now = clock()
			if releaseLanded(entry, stored, now) then
				entry.revision = math.max(entry.revision, wrote)
				return { ok = true, expiresAt = now }
			end
		elseif stored ~= nil then
			local held = stored.lock.sessionId == sessionId and stored.lock.lockExpiry == expiresAt
			local advanced = stored.revision == nil or seen == nil or stored.revision == seen + 1
			if held and advanced and Codec.equalData(stored.data, data) then
				entry.revision = math.max(entry.revision, wrote)
				return { ok = true, expiresAt = expiresAt }
			end
		end
		return { ok = false, reason = result.reason }
	end

	local function abandon(subjectId: string)
		local sealedBefore: unknown = nil
		local settled = false
		stranded[subjectId] = math.huge
		local ran, result = pcall(
			transact,
			config.keyFor(subjectId),
			function(current: unknown, _now: number): (unknown, string?)
				settled = false
				if sealedBefore ~= nil and Codec.equalData(current, sealedBefore) then
					return current, nil
				end
				local stored = Layout.open(layout, current)
				if stored == nil or stored.lock.sessionId ~= sessionId then
					settled = true
					return nil, "lock_lost"
				end
				local revision = (stored.revision or 0) + 1
				if revision > MAX_REVISION then
					settled = true
					return nil, "revision_max"
				end
				local free: SessionLock.LockState = { sessionId = nil, lockExpiry = 0 }
				local sealed, broken =
					Layout.seal(layout, { lock = free, revision = revision, data = stored.data, ext = stored.ext })
				sealedBefore = sealed
				settled = sealed == nil
				return sealed, broken
			end
		)
		if settled or (ran and result.ok) then
			stranded[subjectId] = nil
		else
			stranded[subjectId] = clock() + config.retrySeconds
		end
	end

	local function freeStranded(now: number)
		for subjectId, due in table.clone(stranded) do
			if due <= now and due < math.huge and not loading[subjectId] then
				stranded[subjectId] = math.huge
				owner.own(config.spawn(function()
					abandon(subjectId)
				end))
			end
		end
	end

	local function pause()
		freeStranded(clock())
		config.wait()
	end

	local dependencies: Sessions.Dependencies<Context, P> = {
		clock = clock,
		schedule = config.schedule,
		spawn = config.spawn,
		wait = pause,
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
		writeAfterExpiry = true,
		lost = function(context: Context, reason: string?)
			local entry = entryOf(context)
			if entry == nil then
				return
			end
			entries[context.subjectId] = nil
			if config.onLost ~= nil then
				config.onLost(context.subjectId, reason or "lock_lost", entry.profile)
			end
		end,
	}
	local sessions = Sessions.new(owner, dependencies)

	local function readback(context: Context): (P?, string?)
		local read = store.read(config.keyFor(context.subjectId))
		if not read.ok then
			return nil, read.reason
		end
		local stored, bad = Layout.open(layout, read.value)
		if stored == nil then
			return nil, unreadable(bad)
		end
		local profile, refusal = fromCurrent(stored.data)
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
			local installedAt = entry.installedAt
			if installedAt == nil then
				entry.installedAt = entry.writes
			elseif entry.writes > installedAt + 1 then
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

	local function acquire(subjectId: string): Result.Result<Loaded<P>>
		local key = config.keyFor(subjectId)
		local created, imported = false, false
		local migratedFrom: number? = nil
		local refused: string? = nil
		local detail: string? = nil
		local sealedBefore: unknown = nil
		local createdBefore, importedBefore = false, false
		local migratedBefore: number? = nil
		local ran, result = pcall(transact, key, function(current: unknown, now: number): (unknown, string?)
			created, imported, migratedFrom, refused, detail = false, false, nil, nil, nil
			if sealedBefore ~= nil and Codec.equalData(current, sealedBefore) then
				created, imported, migratedFrom = createdBefore, importedBefore, migratedBefore
				return current, nil
			end
			local function refuse(reason: string, why: string?): (unknown, string?)
				refused, detail = reason, why
				return nil, reason
			end
			local lock: SessionLock.LockState = { sessionId = nil, lockExpiry = 0 }
			local revision = 0
			local ext: unknown = nil
			local data: unknown, invalid: string?, why: string? = nil, nil, nil
			if current == nil then
				created = true
				local made, profile = pcall(schema.create, subjectId)
				if not made then
					return refuse("create_failed", tostring(profile))
				end
				data, invalid, why = encoded(profile)
			else
				local origin: unknown = nil
				local stored, bad = Layout.open(layout, current)
				if stored ~= nil then
					lock = stored.lock
					revision = stored.revision or 0
					origin = stored.data
					ext = stored.ext
				elseif bad ~= "record_foreign" then
					return refuse(unreadable(bad), nil)
				else
					local import = schema.import
					if import == nil then
						return refuse("record_invalid", nil)
					end
					local brought, legacy, declined = pcall(import, subjectId, current)
					if not brought then
						return refuse("import_failed", tostring(legacy))
					end
					if legacy == nil or declined ~= nil then
						return refuse("import_refused", declined)
					end
					imported = true
					origin = legacy.data
					lock = SessionLock.copy(legacy.lock)
				end
				local profile, refusal, cause, from = fromStored(origin)
				if profile == nil then
					return refuse(refusal or "record_invalid", cause)
				end
				migratedFrom = from
				data, invalid, why = encoded(assert(profile))
			end
			if data == nil then
				return refuse(invalid or "encode_invalid", why)
			end
			local acquired = SessionLock.tryAcquire(lock, sessionId, now, config.leaseSeconds)
			if not acquired.granted then
				return refuse("session_held", lock.sessionId)
			end
			if revision >= MAX_REVISION then
				return refuse("revision_max", nil)
			end
			local held: SessionLock.LockState = { sessionId = sessionId, lockExpiry = expiry(now) }
			local sealed, broken = Layout.seal(layout, { lock = held, revision = revision + 1, data = data, ext = ext })
			if sealed == nil then
				return refuse(broken or "layout_invalid", nil)
			end
			sealedBefore, createdBefore, importedBefore, migratedBefore = sealed, created, imported, migratedFrom
			return sealed, nil
		end)
		local decided = refused
		if decided ~= nil then
			return Result.fail(decided, detail)
		end
		local written: unknown = nil
		local failure = "load_failed"
		if ran then
			if result.ok then
				written = result.value
			else
				failure = result.reason
			end
		end
		if written == nil then
			local read = store.read(key)
			local recovered = if read.ok then Layout.open(layout, read.value) else nil
			if
				not read.ok
				or recovered == nil
				or recovered.lock.sessionId ~= sessionId
				or not SessionLock.isLocked(recovered.lock, sessionId, clock())
			then
				if sealedBefore ~= nil and (not read.ok or recovered ~= nil) then
					abandon(subjectId)
				end
				return Result.fail(failure)
			end
			written = read.value
		end
		local stored = Layout.open(layout, written)
		local profile = if stored ~= nil then fromCurrent(stored.data) else nil
		if stored == nil or profile == nil then
			abandon(subjectId)
			return Result.fail("readback_mismatch")
		end
		if draining or disposed then
			abandon(subjectId)
			return Result.fail("draining")
		end
		local kept: P = assert(profile)
		epoch += 1
		local context: Context = table.freeze({ subjectId = subjectId, epoch = epoch })
		local entry: Entry<P> = {
			context = context,
			profile = kept,
			revision = stored.revision or 1,
			writes = 0,
			installedAt = nil,
			released = nil,
		}
		entries[subjectId] = entry
		stranded[subjectId] = nil
		local admitted, raised = pcall(sessions.admit, context, stored.lock.lockExpiry, function(): P?
			local current = entryOf(context)
			return if current ~= nil then current.profile else nil
		end, function()
			if entries[subjectId] == entry then
				entries[subjectId] = nil
			end
		end)
		if not admitted then
			if entries[subjectId] == entry then
				entries[subjectId] = nil
			end
			abandon(subjectId)
			return Result.fail("load_failed", tostring(raised))
		end
		return Result.ok({
			profile = copy(kept),
			created = created,
			imported = imported,
			migratedFrom = migratedFrom,
			revision = entry.revision,
		})
	end

	local function load(subjectId: string): Result.Result<Loaded<P>>
		if disposed then
			return Result.fail("disposed")
		end
		if draining then
			return Result.fail("draining")
		end
		if not Value.nonempty(subjectId) then
			return Result.fail("subject_invalid")
		end
		if entries[subjectId] ~= nil or loading[subjectId] then
			return Result.fail("already_loaded")
		end
		loading[subjectId] = true
		local finished, result = pcall(acquire, subjectId)
		loading[subjectId] = nil
		if not finished then
			return Result.fail("load_failed", tostring(result))
		end
		return result
	end

	local function read(subjectId: string): P?
		local entry = entries[subjectId]
		return if entry ~= nil then copy(entry.profile) else nil
	end

	local function commit(subjectId: string, change: (P) -> (P?, string?)): Commit
		local entry = entries[subjectId]
		local result: Transaction.Result = if entry == nil
			then { outcome = "rejected", restoration = "not_applied", reason = "not_admitted" }
			else transactions.commit(entry.context, function(profile: P): (P?, string?)
				entry.installedAt = nil
				return change(profile)
			end)
		local answer: Commit = {
			ok = result.outcome == "committed",
			outcome = result.outcome,
			restoration = result.restoration,
			reason = result.reason,
			saveReason = result.saveReason,
		}
		return table.freeze(answer)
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
		draining = true
		local deadline = clock() + config.drainSeconds
		freeStranded(math.huge)
		local outcomes = sessions.drain()
		while (next(loading) ~= nil or next(stranded) ~= nil) and clock() < deadline do
			pause()
		end
		return outcomes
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
		table.clear(stranded)
		if scope ~= nil then
			scope.dispose()
		end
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
