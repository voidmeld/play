--!strict

local Account = require("../core/identity/account")
local Atomic = require("../kernel/store")
local CreationRecord = require("../core/identity/creation-record")
local LeaseStore = require("../core/identity/character-lease-store")
local ProfileLayout = require("../core/persistence/profile-layout")
local Value = require("../kernel/value")

type Raw = { [unknown]: unknown }
type Seed = CreationRecord.Seed

export type Context = {
	read userId: number,
	read characterId: string,
	read key: string,
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}
export type Lease = {
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read revision: number,
}
export type Invalid = { reason: string, field: string? }
export type Outcome<F> = {
	read ok: boolean,
	read reason: string?,
	read profile: F?,
	read lease: Lease?,
	read context: Context?,
	read releaseReason: string?,
	read profileInvalid: Invalid?,
}
export type Request = {
	read userId: number,
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read account: unknown,
}
export type Carrier = { read userId: number, read characterId: string }
export type Released = { read ok: boolean, read reason: string? }
export type Admit<F> = (unknown, ((string) -> ())?) -> Outcome<F>
export type AccountKernel<E> = { read validate: (unknown) -> Account.Account<E>? }
export type Seeding<F> = {
	read offered: (Seed) -> boolean,
	read project: (F, Seed) -> F?,
	read matches: (unknown, Seed) -> boolean,
}
export type Profiles<F> = {
	read key: (string) -> string?,
	read context: (Context?) -> Context?,
	read normalize: (unknown, Context?, number) -> (F?, string?, Invalid?),
	read blank: (Context?, number) -> (F?, string?),
}
export type Ports<F> = {
	read loadAccount: (number) -> unknown,
	read acquireLease: (number, string, string, string) -> unknown,
	read releaseLease: (number, string, string, string, number) -> unknown,
	read readProfile: (Context) -> unknown,
	read createProfile: (Context, F) -> unknown,
	read clock: () -> number,
	read profiles: Profiles<F>,
}
export type StoreDependencies<F> = {
	read loadAccount: (number) -> unknown,
	read store: Atomic.Port,
	read layout: ProfileLayout.Layout?,
	read leaseKey: (string) -> string,
	read profiles: Profiles<F>,
	read liveHolder: (unknown, number) -> string?,
	read clock: () -> number,
}
export type LeaseBinding = {
	read acquire: (string, string, string, number, number) -> LeaseStore.Outcome,
	read renew: (string, string, string, number) -> LeaseStore.Outcome,
	read release: (string, string, string, number) -> LeaseStore.Outcome,
}
export type Binding<F> = {
	read admit: Admit<F>,
	read release: (number, string, string, string, number) -> Released,
	read fence: (unknown) -> Released,
	read lease: LeaseBinding,
}
export type Config<E, F> = {
	read account: AccountKernel<E>,
	read seed: Seeding<F>,
	read leases: LeaseStore.API,
	read leaseSeconds: number,
}
export type Family<F> = {
	read LEASE_SECONDS: number,
	read validateRequest: (unknown) -> Request?,
	read carrier: (unknown, unknown) -> (Carrier?, string?),
	read admitter: (Ports<F>) -> Admit<F>,
	read binding: (StoreDependencies<F>) -> Binding<F>,
}

local MAX_SAFE_INTEGER = 9007199254740991
local REQUEST = { userId = true, characterId = true, sessionId = true, acquisitionId = true, account = false }
local LEASE = { characterId = true, sessionId = true, acquisitionId = true, revision = true }
local ABSENT_REASON = "not_found"
local COLLISION_REASON = "already_exists"
local LAYOUT_REFUSALS: { [string]: boolean } = {
	record_foreign = true,
	record_invalid = true,
	envelope_unsupported = true,
	layout_failed = true,
	layout_invalid = true,
}
table.freeze(LAYOUT_REFUSALS)

local function exact(raw: unknown, fields: { [string]: boolean }): Raw?
	if type(raw) ~= "table" or getmetatable(raw) ~= nil then
		return nil
	end
	local values = assert(Value.raw(raw))
	for key in values do
		if type(key) ~= "string" or fields[key] == nil then
			return nil
		end
	end
	for key, required in fields do
		if required and values[key] == nil then
			return nil
		end
	end
	return values
end

local function checkedOutcome(raw: unknown): Raw?
	local success = exact(raw, { ok = true, value = true })
	if success ~= nil and success.ok == true then
		return success
	end
	local failure = exact(raw, { ok = true, reason = true })
	return if failure ~= nil and failure.ok == false and Value.opaque(failure.reason, 128) ~= nil then failure else nil
end

local function releaseConfirmed(raw: unknown): boolean
	local values = exact(raw, { ok = true })
	return values ~= nil and values.ok == true
end

local function layoutRefusal(result: Raw?, fallback: string): string
	local reason = if result ~= nil and result.ok ~= true then result.reason else nil
	return if type(reason) == "string" and LAYOUT_REFUSALS[reason] == true then reason else fallback
end

local function openStored(layout: ProfileLayout.Layout?, raw: unknown): (ProfileLayout.Stored?, string?)
	if layout == nil or raw == nil then
		return { lock = { sessionId = nil, lockExpiry = 0 }, revision = nil, data = raw, ext = nil }, nil
	end
	local stored, reason = ProfileLayout.open(layout, raw)
	if stored ~= nil then
		return stored, nil
	end
	return nil, if reason ~= nil and LAYOUT_REFUSALS[reason] == true then reason else "record_invalid"
end

local function sealCreated(layout: ProfileLayout.Layout?, profile: unknown): (unknown, string?)
	if layout == nil then
		return profile, nil
	end
	local sealed, reason = ProfileLayout.seal(
		layout,
		{ lock = { sessionId = nil, lockExpiry = 0 }, revision = 1, data = profile, ext = nil }
	)
	if sealed ~= nil then
		return sealed, nil
	end
	return nil, if reason == "layout_failed" then reason else "layout_invalid"
end

local function sessionHeld(stored: ProfileLayout.Stored, now: number): boolean
	return stored.lock.sessionId ~= nil and stored.lock.lockExpiry > now
end

local function validRequest(raw: unknown): Request?
	local values = exact(raw, REQUEST)
	if values == nil then
		return nil
	end
	local userId, characterId, sessionId, acquisitionId =
		values.userId, values.characterId, values.sessionId, values.acquisitionId
	if
		type(userId) ~= "number"
		or Value.whole(userId, 1, MAX_SAFE_INTEGER) == nil
		or type(characterId) ~= "string"
		or Value.opaque(characterId, 128) == nil
		or type(sessionId) ~= "string"
		or Value.opaque(sessionId, 128) == nil
		or type(acquisitionId) ~= "string"
		or Value.opaque(acquisitionId, 128) == nil
	then
		return nil
	end
	return table.freeze({
		userId = userId,
		characterId = characterId,
		sessionId = sessionId,
		acquisitionId = acquisitionId,
		account = values.account,
	})
end

local function validLease(raw: unknown, request: Request): Lease?
	local values = exact(raw, LEASE)
	if values == nil then
		return nil
	end
	local revision = values.revision
	if
		values.characterId ~= request.characterId
		or values.sessionId ~= request.sessionId
		or values.acquisitionId ~= request.acquisitionId
		or type(revision) ~= "number"
		or Value.whole(revision, 1, MAX_SAFE_INTEGER) == nil
	then
		return nil
	end
	return table.freeze({
		characterId = request.characterId,
		sessionId = request.sessionId,
		acquisitionId = request.acquisitionId,
		revision = revision,
	})
end

local function create<E, F>(config: Config<E, F>): Family<F>
	local account, seeding, leases = config.account, config.seed, config.leases
	local leaseSeconds = config.leaseSeconds
	assert(
		type(account) == "table" and type(account.validate) == "function",
		"profile admission needs an account kernel"
	)
	assert(
		type(seeding) == "table"
			and type(seeding.offered) == "function"
			and type(seeding.project) == "function"
			and type(seeding.matches) == "function",
		"profile admission needs seed hooks"
	)
	assert(type(leases) == "table" and type(leases.acquire) == "function", "profile admission needs a lease store")
	assert(
		type(leaseSeconds) == "number" and Value.whole(leaseSeconds, 1, MAX_SAFE_INTEGER) ~= nil,
		"profile admission needs a whole lease duration"
	)

	type State = Account.Account<E>
	type Result = Outcome<F>

	local function outcome(
		ok: boolean,
		reason: string,
		profile: F?,
		lease: Lease?,
		context: Context?,
		releaseReason: string?,
		profileInvalid: Invalid?
	): Result
		return table.freeze({
			ok = ok,
			reason = if ok then nil else reason,
			profile = profile,
			lease = lease,
			context = context,
			releaseReason = releaseReason,
			profileInvalid = profileInvalid,
		})
	end

	local function unsettled(state: State): boolean
		return state.activeCreation ~= false or state.activeDeletion ~= false or state.pendingProfile ~= false
	end

	local function rosterOwns(state: State, characterId: string): boolean
		if unsettled(state) then
			return false
		end
		for _, character in state.roster.characters do
			if character.characterId == characterId then
				return true
			end
		end
		return false
	end

	local function selectedSeed(state: State, characterId: string): Seed?
		if unsettled(state) then
			return nil
		end
		local found: Seed? = nil
		for index, seed in state.profiles do
			if seed.characterId == characterId then
				if found ~= nil or state.roster.characters[index].characterId ~= characterId then
					return nil
				end
				found = seed
			end
		end
		return found
	end

	local function carrier(rawAccount: unknown, storedProfile: unknown): (Carrier?, string?)
		local validated, state = pcall(account.validate, rawAccount)
		if not validated or state == nil then
			return nil, "account_invalid"
		end
		if unsettled(state) then
			return nil, "account_unsettled"
		end
		if
			type(storedProfile) ~= "table"
			or getmetatable(storedProfile) ~= nil
			or not table.isfrozen(storedProfile)
		then
			return nil, "profile_invalid"
		end
		local found: Seed? = nil
		for index, seed in state.profiles do
			local character = state.roster.characters[index]
			if character == nil or seed.characterId ~= character.characterId then
				return nil, "selection_invalid"
			end
			local compared, matches = pcall(seeding.matches, storedProfile, seed)
			if compared and matches == true then
				if found ~= nil then
					return nil, "selection_invalid"
				end
				found = seed
			end
		end
		if found == nil then
			return nil, "selection_invalid"
		end
		return table.freeze({ userId = state.userId, characterId = found.characterId }), nil
	end

	local function admitter(ports: Ports<F>): Admit<F>
		local profiles = ports.profiles
		assert(type(profiles) == "table", "profile admission needs profile ports")
		local deps = table.freeze({
			loadAccount = ports.loadAccount,
			acquireLease = ports.acquireLease,
			releaseLease = ports.releaseLease,
			readProfile = ports.readProfile,
			createProfile = ports.createProfile,
			clock = ports.clock,
			key = profiles.key,
			context = profiles.context,
			normalize = profiles.normalize,
			blank = profiles.blank,
		})
		for _, port in
			{
				deps.loadAccount,
				deps.acquireLease,
				deps.releaseLease,
				deps.readProfile,
				deps.createProfile,
				deps.clock,
				deps.key,
				deps.context,
				deps.normalize,
				deps.blank,
			}
		do
			assert(type(port) == "function", "profile admission ports must be functions")
		end
		return function(rawRequest: unknown, phase: ((string) -> ())?): Result
			local request = validRequest(rawRequest)
			if request == nil then
				return outcome(false, "request_invalid")
			end
			local held = request.account
			if held == nil then
				local called, rawLoaded = pcall(deps.loadAccount, request.userId)
				local loaded = if called then checkedOutcome(rawLoaded) else nil
				if loaded == nil or loaded.ok ~= true then
					return outcome(false, "account_read_failed")
				end
				held = loaded.value
			end
			local validated, state = pcall(account.validate, held)
			if not validated or state == nil or state.userId ~= request.userId then
				return outcome(false, "account_invalid")
			end
			if state.activeCreation == false and state.pendingProfile == false then
				if not rosterOwns(state, request.characterId) then
					return outcome(false, "character_unowned")
				end
			end
			local seed = selectedSeed(state, request.characterId)
			if seed == nil then
				return outcome(false, "selection_invalid")
			end
			local offeredCalled, offered = pcall(seeding.offered, seed)
			if not offeredCalled or offered ~= true then
				return outcome(false, "selection_invalid")
			end
			local acquired, rawAcquired =
				pcall(deps.acquireLease, request.userId, request.characterId, request.sessionId, request.acquisitionId)
			if phase then
				pcall(phase, "lease_acquire")
			end
			local acquiredResult = if acquired then checkedOutcome(rawAcquired) else nil
			if acquiredResult == nil or acquiredResult.ok ~= true then
				return outcome(
					false,
					if acquiredResult and acquiredResult.reason == "lease_held"
						then "lease_held"
						else "lease_unavailable"
				)
			end
			local lease = validLease(acquiredResult.value, request)
			if lease == nil then
				return outcome(false, "lease_invalid")
			end
			local function release(): string?
				local released, releaseResult = pcall(
					deps.releaseLease,
					request.userId,
					request.characterId,
					request.sessionId,
					request.acquisitionId,
					lease.revision
				)
				return if released and releaseConfirmed(releaseResult) then nil else "release_failed"
			end
			local keyCalled, key = pcall(deps.key, request.characterId)
			local proposed: Context? = nil
			if keyCalled and type(key) == "string" then
				proposed = table.freeze({
					userId = request.userId,
					characterId = request.characterId,
					key = key,
					sessionId = request.sessionId,
					acquisitionId = request.acquisitionId,
					leaseRevision = lease.revision,
				})
			end
			local contextCalled, context = pcall(deps.context, proposed)
			if not contextCalled or context == nil or context ~= proposed then
				return outcome(false, "context_invalid", nil, lease, nil, release())
			end
			local profileInvalid: Invalid? = nil
			local normalizationFailure: string? = nil
			local function fail(reason: string): Result
				return outcome(false, reason, nil, lease, context, release(), profileInvalid)
			end
			local nowCalled, now = pcall(deps.clock)
			if not nowCalled or Value.whole(now, 0, MAX_SAFE_INTEGER) == nil then
				return fail("clock_invalid")
			end
			local function normalize(value: unknown): F?
				profileInvalid = nil
				normalizationFailure = nil
				local fields = Value.raw(value)
				if fields ~= nil and (fields.userId ~= seed.userId or fields.characterId ~= seed.characterId) then
					normalizationFailure = "profile_mismatch"
					return nil
				end
				local normalizedCalled, normalized, normalizationReason, detail =
					pcall(deps.normalize, value, context, now)
				local profile = if normalizedCalled and normalizationReason == nil then normalized else nil
				if profile == nil then
					normalizationFailure = "profile_invalid"
					if
						normalizedCalled
						and type(detail) == "table"
						and type(detail.reason) == "string"
						and (detail.field == nil or type(detail.field) == "string")
					then
						profileInvalid = { reason = detail.reason, field = detail.field }
					end
					return nil
				end
				local compared, matches = pcall(seeding.matches, profile, seed)
				if not compared or matches ~= true then
					normalizationFailure = "profile_mismatch"
					return nil
				end
				return profile
			end
			local readCalled, rawRead = pcall(deps.readProfile, context)
			local read = if readCalled then checkedOutcome(rawRead) else nil
			if read == nil then
				return fail("profile_read_failed")
			end
			if read.ok == true then
				local profile = normalize(read.value)
				return if profile == nil
					then fail(normalizationFailure or "profile_invalid")
					else outcome(true, "", profile, lease, context)
			end
			if read.reason ~= ABSENT_REASON then
				return fail(layoutRefusal(read, "profile_read_failed"))
			end
			local blankCalled, blank, blankReason = pcall(deps.blank, context, now)
			local projected: F? = nil
			if blankCalled and blankReason == nil and blank ~= nil then
				local projectedCalled, value = pcall(seeding.project, blank, seed)
				projected = if projectedCalled then value else nil
			end
			if projected == nil then
				return fail("profile_projection_failed")
			end
			local createdCalled, rawCreated = pcall(deps.createProfile, context, projected)
			local created = if createdCalled then checkedOutcome(rawCreated) else nil
			if created == nil then
				return fail("profile_create_failed")
			end
			local profile = if created.ok == true then normalize(created.value) else nil
			if profile ~= nil then
				return outcome(true, "", profile, lease, context)
			end
			if created.ok == true or created.reason ~= COLLISION_REASON then
				return fail(
					if normalizationFailure == "profile_invalid"
						then "profile_invalid"
						else layoutRefusal(created, "profile_create_failed")
				)
			end
			local collisionCalled, rawCollision = pcall(deps.readProfile, context)
			local collision = if collisionCalled then checkedOutcome(rawCollision) else nil
			if collision == nil or collision.ok ~= true then
				return fail(layoutRefusal(collision, "profile_collision"))
			end
			profile = normalize(collision.value)
			return if profile == nil
				then fail(if normalizationFailure == "profile_invalid" then "profile_invalid" else "profile_collision")
				else outcome(true, "", profile, lease, context)
		end
	end

	local function binding(deps: StoreDependencies<F>): Binding<F>
		local store, leaseKey, profiles, liveHolder, clock =
			deps.store, deps.leaseKey, deps.profiles, deps.liveHolder, deps.clock
		local layout = deps.layout
		assert(
			type(store) == "table" and type(store.read) == "function" and type(store.update) == "function",
			"profile admission needs an atomic store"
		)
		assert(
			type(leaseKey) == "function" and type(liveHolder) == "function" and type(clock) == "function",
			"profile admission store dependencies must be functions"
		)
		local lease: LeaseBinding = table.freeze({
			acquire = function(
				characterId: string,
				sessionId: string,
				acquisitionId: string,
				now: number,
				ttl: number
			): LeaseStore.Outcome
				local profileKey = profiles.key(characterId)
				local profileRead = if profileKey ~= nil then Value.raw(store.read(profileKey)) else nil
				local stored: ProfileLayout.Stored? = nil
				if profileRead ~= nil and profileRead.ok == true then
					stored = openStored(layout, profileRead.value)
				end
				local unreadable = profileKey == nil or stored == nil
				local held = stored ~= nil and sessionHeld(stored, now)
				local data = if stored ~= nil then stored.data else nil
				return leases.acquire(
					store,
					leaseKey,
					characterId,
					sessionId,
					acquisitionId,
					now,
					ttl,
					nil,
					function(holderSessionId: string): boolean
						if unreadable or held then
							return true
						end
						local called, holder = pcall(liveHolder, data, now)
						return not called or (holder ~= nil and holder == holderSessionId)
					end
				)
			end,
			renew = function(
				characterId: string,
				sessionId: string,
				acquisitionId: string,
				revision: number
			): LeaseStore.Outcome
				return leases.renew(
					store,
					leaseKey,
					characterId,
					sessionId,
					acquisitionId,
					revision,
					clock(),
					leaseSeconds
				)
			end,
			release = function(
				characterId: string,
				sessionId: string,
				acquisitionId: string,
				revision: number
			): LeaseStore.Outcome
				return leases.release(store, leaseKey, characterId, sessionId, acquisitionId, revision)
			end,
		})
		local function release(
			_userId: number,
			characterId: string,
			sessionId: string,
			acquisitionId: string,
			revision: number
		): Released
			local released = lease.release(characterId, sessionId, acquisitionId, revision)
			return if released.ok
				then table.freeze({ ok = true })
				else table.freeze({ ok = false, reason = "release_failed" })
		end
		local function fence(claim: unknown): Released
			local fenced = leases.arrive(store, leaseKey, claim)
			return if fenced.ok
				then table.freeze({ ok = true })
				else table.freeze({ ok = false, reason = fenced.reason or "fence_refused" })
		end
		local admit = admitter({
			loadAccount = deps.loadAccount,
			acquireLease = function(_userId: number, characterId: string, sessionId: string, acquisitionId: string)
				local acquired = lease.acquire(characterId, sessionId, acquisitionId, clock(), leaseSeconds)
				if not acquired.ok then
					return {
						ok = false,
						reason = if acquired.reason == "lease_held" then "lease_held" else "lease_unavailable",
					}
				end
				return {
					ok = true,
					value = {
						characterId = acquired.value.characterId,
						sessionId = acquired.value.sessionId,
						acquisitionId = acquired.value.acquisitionId,
						revision = acquired.value.revision,
					},
				}
			end,
			releaseLease = release,
			readProfile = function(context: Context)
				local rawRead = store.read(context.key)
				local read = Value.raw(rawRead)
				if read == nil or Value.hasMetatable(rawRead) or read.ok ~= true then
					return { ok = false, reason = "store_failure" }
				end
				if read.value == nil then
					return { ok = false, reason = ABSENT_REASON }
				end
				local stored, refusal = openStored(layout, read.value)
				return if stored == nil then { ok = false, reason = refusal } else { ok = true, value = stored.data }
			end,
			createProfile = function(context: Context, profile: F)
				local sealed, unsealed = sealCreated(layout, profile)
				if unsealed ~= nil then
					return { ok = false, reason = unsealed }
				end
				local created = false
				local written = store.update(context.key, function(current: unknown): unknown
					created = current == nil
					return if created then sealed else current
				end)
				local fields = Value.raw(written)
				if fields == nil or Value.hasMetatable(written) or fields.ok ~= true then
					return { ok = false, reason = "store_failure" }
				end
				if not created then
					return { ok = false, reason = COLLISION_REASON }
				end
				local stored, refusal = openStored(layout, fields.value)
				return if stored == nil then { ok = false, reason = refusal } else { ok = true, value = stored.data }
			end,
			clock = clock,
			profiles = profiles,
		})
		return table.freeze({ admit = admit, release = release, fence = fence, lease = lease })
	end

	return table.freeze({
		LEASE_SECONDS = leaseSeconds,
		validateRequest = validRequest,
		carrier = carrier,
		admitter = admitter,
		binding = binding,
	})
end

export type API = { read create: typeof(create) }
local api: API = { create = create }
return table.freeze(api)
