--!strict

local Account = require("../core/identity/account")
local Atomic = require("../kernel/store")
local CreationRecord = require("../core/identity/creation-record")
local Fields = require("../core/internal/fields")
local LeaseLoop = require("./internal/lease-loop")
local LeaseStore = require("../core/identity/character-lease-store")
local Ops = require("./internal/account-ops")
local Read = require("../core/internal/read")
local Value = require("../kernel/value")

type Raw = Value.Raw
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
local MAX_ID_BYTES = 128
local REQUEST = Fields.set("userId", "characterId", "sessionId", "acquisitionId", "account")
local LEASE = Fields.set("characterId", "sessionId", "acquisitionId", "revision")
local SUCCESS = Fields.set("ok", "value")
local FAILURE = Fields.set("ok", "reason")
local RELEASED = Fields.set("ok")

local function checkedOutcome(called: boolean, raw: unknown): Raw?
	if not called then
		return nil
	end
	local success = Value.record(raw, SUCCESS, true)
	if success ~= nil and success.ok == true then
		return success
	end
	local failure = Value.record(raw, FAILURE, true)
	return if failure ~= nil and failure.ok == false and Value.opaque(failure.reason, 128) ~= nil then failure else nil
end

local function validRequest(raw: unknown): Request?
	return Read.from(Value.record(raw, REQUEST), function(values): Request
		return table.freeze({
			userId = Read.need(Ops.owner(values.userId)),
			characterId = Read.need(Value.opaque(values.characterId, MAX_ID_BYTES)),
			sessionId = Read.need(Value.opaque(values.sessionId, MAX_ID_BYTES)),
			acquisitionId = Read.need(Value.opaque(values.acquisitionId, MAX_ID_BYTES)),
			account = values.account,
		})
	end)
end

local function validLease(raw: unknown, request: Request): Lease?
	local values = Value.record(raw, LEASE, true)
	local revision = if values ~= nil then Ops.owner(values.revision) else nil
	if
		values == nil
		or revision == nil
		or values.characterId ~= request.characterId
		or values.sessionId ~= request.sessionId
		or values.acquisitionId ~= request.acquisitionId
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
	assert(Ops.owner(leaseSeconds) ~= nil, "profile admission needs a whole lease duration")

	type State = Account.Account<E>
	type Result = Outcome<F>

	local function outcome(
		reason: string?,
		profile: F?,
		lease: Lease?,
		context: Context?,
		releaseReason: string?,
		profileInvalid: Invalid?
	): Result
		return table.freeze({
			ok = reason == nil,
			reason = reason,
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
		local loadAccount, acquireLease, releaseLease = ports.loadAccount, ports.acquireLease, ports.releaseLease
		local readProfile, createProfile, clock = ports.readProfile, ports.createProfile, ports.clock
		local keyFor, contextFor = profiles.key, profiles.context
		local normalizeProfile, blankFor = profiles.normalize, profiles.blank
		for _, port in
			{
				loadAccount,
				acquireLease,
				releaseLease,
				readProfile,
				createProfile,
				clock,
				keyFor,
				contextFor,
				normalizeProfile,
				blankFor,
			}
		do
			assert(type(port) == "function", "profile admission ports must be functions")
		end
		return function(rawRequest: unknown, phase: ((string) -> ())?): Result
			local lease: Lease? = nil
			local context: Context? = nil
			local profileInvalid: Invalid? = nil

			local function released(held: Lease, userId: number): string?
				local called, raw =
					pcall(releaseLease, userId, held.characterId, held.sessionId, held.acquisitionId, held.revision)
				local values = if called then Value.record(raw, RELEASED, true) else nil
				return if values ~= nil and values.ok == true then nil else "release_failed"
			end

			local function admitted(need: Ops.Need, request: Request): Result
				local held = request.account
				if held == nil then
					local loaded = checkedOutcome(pcall(loadAccount, request.userId))
					local value = if loaded ~= nil and loaded.ok == true then loaded.value else nil
					held = need(value, "account_read_failed")
				end
				local validated, state = pcall(account.validate, held)
				if not validated or state == nil or state.userId ~= request.userId then
					return outcome("account_invalid")
				end
				if
					state.activeCreation == false
					and state.pendingProfile == false
					and (
						state.activeDeletion ~= false
						or Ops.indexOf(state.roster.characters, request.characterId) == nil
					)
				then
					return outcome("character_unowned")
				end
				local seed = need(selectedSeed(state, request.characterId), "selection_invalid")
				local offeredCalled, offered = pcall(seeding.offered, seed)
				if not offeredCalled or offered ~= true then
					return outcome("selection_invalid")
				end
				local called, rawAcquired =
					pcall(acquireLease, request.userId, request.characterId, request.sessionId, request.acquisitionId)
				if phase then
					pcall(phase, "lease_acquire")
				end
				local acquired = checkedOutcome(called, rawAcquired)
				if acquired == nil or acquired.ok ~= true then
					return outcome(
						if acquired ~= nil and acquired.reason == "lease_held"
							then "lease_held"
							else "lease_unavailable"
					)
				end
				local granted = need(validLease(acquired.value, request), "lease_invalid")
				lease = granted
				local keyCalled, key = pcall(keyFor, request.characterId)
				local proposed: Context? = nil
				if keyCalled and type(key) == "string" then
					proposed = table.freeze({
						userId = request.userId,
						characterId = request.characterId,
						key = key,
						sessionId = request.sessionId,
						acquisitionId = request.acquisitionId,
						leaseRevision = granted.revision,
					})
				end
				local contextCalled, accepted = pcall(contextFor, proposed)
				local bound = need(if contextCalled and accepted == proposed then accepted else nil, "context_invalid")
				context = bound
				local nowCalled, rawNow = pcall(clock)
				local now = need(if nowCalled then Value.whole(rawNow, 0, MAX_SAFE_INTEGER) else nil, "clock_invalid")
				local function normalize(value: unknown): (F?, string)
					profileInvalid = nil
					local fields = Value.raw(value)
					if fields ~= nil and (fields.userId ~= seed.userId or fields.characterId ~= seed.characterId) then
						return nil, "profile_mismatch"
					end
					local normalizedCalled, profile, reason, detail = pcall(normalizeProfile, value, bound, now)
					if not normalizedCalled or reason ~= nil or profile == nil then
						if
							normalizedCalled
							and type(detail) == "table"
							and type(detail.reason) == "string"
							and (detail.field == nil or type(detail.field) == "string")
						then
							profileInvalid = { reason = detail.reason, field = detail.field }
						end
						return nil, "profile_invalid"
					end
					local compared, matches = pcall(seeding.matches, profile, seed)
					if not compared or matches ~= true then
						return nil, "profile_mismatch"
					end
					return profile, ""
				end
				local function settled(value: unknown, mismatch: string): Result
					local profile, reason = normalize(value)
					local kept = need(profile, if reason == "profile_mismatch" then mismatch else reason)
					return outcome(nil, kept, granted, bound)
				end
				local read = need(checkedOutcome(pcall(readProfile, bound)), "profile_read_failed")
				if read.ok == true then
					return settled(read.value, "profile_mismatch")
				end
				need(if read.reason == LeaseLoop.ABSENT_REASON then true else nil, "profile_read_failed")
				local blankCalled, blank, blankReason = pcall(blankFor, bound, now)
				local projected: F? = nil
				if blankCalled and blankReason == nil and blank ~= nil then
					local projectedCalled, value = pcall(seeding.project, blank, seed)
					projected = if projectedCalled then value else nil
				end
				local proposal = need(projected, "profile_projection_failed")
				local created = need(checkedOutcome(pcall(createProfile, bound, proposal)), "profile_create_failed")
				if created.ok == true then
					return settled(created.value, "profile_create_failed")
				end
				need(if created.reason == LeaseLoop.COLLISION_REASON then true else nil, "profile_create_failed")
				local collision = checkedOutcome(pcall(readProfile, bound))
				local collided = if collision ~= nil and collision.ok == true then collision.value else nil
				return settled(need(collided, "profile_collision"), "profile_collision")
			end

			local request = validRequest(rawRequest)
			if request == nil then
				return outcome("request_invalid")
			end
			return Ops.attempt(
				function(reason: string?): Result
					local releaseReason = if lease ~= nil then released(lease, request.userId) else nil
					return outcome(reason, nil, lease, context, releaseReason, profileInvalid)
				end,
				nil,
				function(need: Ops.Need): Result
					return admitted(need, request)
				end
			)
		end
	end

	local function binding(deps: StoreDependencies<F>): Binding<F>
		local store, leaseKey, profiles, liveHolder, clock =
			deps.store, deps.leaseKey, deps.profiles, deps.liveHolder, deps.clock
		assert(
			type(store) == "table" and type(store.read) == "function" and type(store.update) == "function",
			"profile admission needs an atomic store"
		)
		assert(
			type(leaseKey) == "function" and type(liveHolder) == "function" and type(clock) == "function",
			"profile admission store dependencies must be functions"
		)
		local records: LeaseLoop.Records<F> = LeaseLoop.records(store, true)
		local lease: LeaseBinding = table.freeze({
			acquire = function(
				characterId: string,
				sessionId: string,
				acquisitionId: string,
				now: number,
				ttl: number
			): LeaseStore.Outcome
				local profileKey = profiles.key(characterId)
				local read = if profileKey ~= nil then Value.raw(store.read(profileKey)) else nil
				local function lapsedLive(holderSessionId: string): boolean
					if read == nil or read.ok ~= true then
						return true
					end
					local called, holder = pcall(liveHolder, read.value, now)
					return not called or (holder ~= nil and holder == holderSessionId)
				end
				return leases.acquire(store, leaseKey, characterId, sessionId, acquisitionId, now, ttl, nil, lapsedLive)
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
		local function settled(ok: boolean, reason: string): Released
			return if ok then table.freeze({ ok = true }) else table.freeze({ ok = false, reason = reason })
		end
		local function release(
			_userId: number,
			characterId: string,
			sessionId: string,
			acquisitionId: string,
			revision: number
		): Released
			return settled(lease.release(characterId, sessionId, acquisitionId, revision).ok, "release_failed")
		end
		local function fence(claim: unknown): Released
			local fenced = leases.arrive(store, leaseKey, claim)
			return settled(fenced.ok, fenced.reason or "fence_refused")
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
				local held = acquired.value
				return {
					ok = true,
					value = {
						characterId = held.characterId,
						sessionId = held.sessionId,
						acquisitionId = held.acquisitionId,
						revision = held.revision,
					},
				}
			end,
			releaseLease = release,
			readProfile = function(context: Context)
				return records.read(context.key)
			end,
			createProfile = function(context: Context, profile: F)
				return records.create(context.key, profile)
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
