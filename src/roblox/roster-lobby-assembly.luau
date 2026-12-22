--!strict

local Account = require("../core/identity/account")
local CharacterLease = require("../core/identity/character-lease")
local Creation = require("./character-creation")
local Deletion = require("./character-deletion")
local LeaseStore = require("../core/identity/character-lease-store")
local Lobby = require("./roster-lobby")
local ProfileAdmission = require("./character-profile-admission")
local ProfileLayout = require("../core/persistence/profile-layout")
local Result = require("../kernel/result")
local Roster = require("../core/identity/roster")
local Routing = require("../core/identity/routing")
local Store = require("../kernel/store")
local Value = require("../kernel/value")

export type Loaded<T> = { read ok: boolean, read value: T?, read reason: string? }
export type Keys = {
	read lease: (string) -> string,
	read tombstone: (number) -> string,
}
export type Profiles = {
	read key: (string) -> string?,
	read live: (unknown, number) -> boolean,
	read arrived: (unknown, number, string, string) -> boolean,
}
export type AdmitterPorts<F> = {
	read loadAccount: (number) -> unknown,
	read acquireLease: (number, string, string, string) -> Loaded<Lobby.Lease>,
	read releaseLease: (number, string, string, string, number) -> Loaded<unknown>,
	read readProfile: (ProfileAdmission.Context) -> Loaded<unknown>,
	read createProfile: (ProfileAdmission.Context, F) -> Loaded<unknown>,
	read clock: () -> number,
}
export type RosterKernel = {
	read validate: (unknown) -> Roster.Roster,
	read ACCOUNT_LIMIT: number,
	read REALM_LIMIT: number,
}
export type Retirement = {
	read prefix: string,
	read retiredId: (Roster.CharacterIdentity) -> string?,
	read refused: ((number, string, string) -> ())?,
	read retired: ((number, string, string) -> ())?,
}
export type RetiringDependencies<E> = {
	read loadAccount: (unknown) -> Result.Result<Account.Account<E>>,
	read submit: (unknown, unknown) -> Deletion.SubmitResult,
	read tombstoneFor: (unknown, unknown) -> Deletion.TombstoneResult,
	read accountLimit: number,
	read retirement: Retirement,
}
export type Destinations = {
	read destinations: { Routing.DestinationProjection },
	read resolve: (Lobby.Selected, { string }, string) -> unknown,
	read homeZone: (unknown) -> string?,
}
export type Config<E, S, F> = {
	read repository: Creation.Repository<E>,
	read store: Store.Port,
	read records: Store.Port?,
	read layout: ProfileLayout.Layout?,
	read keys: Keys,
	read leases: LeaseStore.API,
	read leaseRecord: CharacterLease.API,
	read leaseSeconds: number,
	read profiles: Profiles,
	read admitter: (AdmitterPorts<F>) -> ProfileAdmission.Admit<F>?,
	read creation: (Creation.AuthorityDependencies<E>) -> (Creation.Authority<S>?, string?),
	read approveName: (number, string) -> (boolean, string?),
	read persistence: (Deletion.PersistenceDependencies) -> (Deletion.Persistence?, string?),
	read deletion: (Deletion.AuthorityDependencies<E>) -> (Deletion.Authority?, string?),
	read retirement: Retirement?,
	read roster: RosterKernel,
	read guid: () -> string,
	read clock: () -> number,
}
export type Listed = {
	read characterId: string,
	read displayName: string,
	read realmId: string,
	read level: number,
	read daysRemaining: number,
}
export type Deleting = {
	read recent: (number) -> { unknown }?,
	read delete: (number, string) -> Deletion.SubmitResult,
	read restore: (number, string) -> Deletion.RestoreResult,
}
export type Assembly<E, S, F> = {
	read accounts: Lobby.Accounts<Account.Account<E>>,
	read admission: Lobby.Admission<Account.Account<E>>,
	read submit: (number, unknown) -> Creation.Outcome<S>,
	read deletion: Deleting,
	read admit: ProfileAdmission.Admit<F>,
	read persistence: Deletion.Persistence,
	read loadAccount: (number) -> Loaded<Account.Account<E>>,
}

local LAYOUT_REFUSALS: { [string]: boolean } = {
	record_foreign = true,
	record_invalid = true,
	envelope_unsupported = true,
	layout_failed = true,
	layout_invalid = true,
}
table.freeze(LAYOUT_REFUSALS)

local function failed<T>(reason: string?): Loaded<T>
	return { ok = false, value = nil, reason = reason }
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

local function prefixed(value: string, prefix: string): boolean
	return string.sub(value, 1, #prefix) == prefix
end

local function unsettled<E>(account: Account.Account<E>): Account.Account<E>
	local view = table.clone(account)
	view.activeDeletion = false
	return view
end

local function retiring<E>(deps: RetiringDependencies<E>): (number) -> Result.Result<Account.Account<E>>
	local retirement = deps.retirement
	local prefix = retirement.prefix
	local function refused(userId: number, characterId: string, reason: string)
		if retirement.refused ~= nil then
			local hook = retirement.refused
			pcall(function()
				hook(userId, characterId, reason)
			end)
		end
	end
	local function retiredRow(account: Account.Account<E>, userId: number): (Roster.CharacterIdentity?, boolean)
		local pending = account.activeDeletion
		if pending == false then
			for _, row in account.roster.characters do
				if retirement.retiredId(row) ~= nil then
					return row, true
				end
			end
			return nil, false
		end
		for _, row in account.roster.characters do
			if row.characterId == pending.characterId then
				return row, true
			end
		end
		if not prefixed(pending.operationId, prefix) then
			return nil, true
		end
		local held = deps.tombstoneFor(userId, pending.characterId)
		if not held.ok or held.tombstone == nil then
			refused(account.userId, pending.characterId, held.reason)
			return nil, false
		end
		return held.tombstone.character, true
	end
	return function(userId: number): Result.Result<Account.Account<E>>
		for _ = 1, deps.accountLimit + 1 do
			local read = deps.loadAccount(userId)
			if not read.ok then
				return read
			end
			local account = read.value
			local row, pending = retiredRow(account, userId)
			local deletionState = account.activeDeletion
			if not pending then
				return Result.ok(if deletionState == false then account else unsettled(account))
			end
			local characterId = if deletionState ~= false then deletionState.characterId else assert(row).characterId
			local outcome = deps.submit(userId, { characterId = characterId })
			if not outcome.ok and outcome.error == "deletion_aborted" then
				continue
			end
			if not outcome.ok then
				refused(account.userId, characterId, outcome.error or "retirement_refused")
				return Result.ok(unsettled(account))
			end
			local retired = retirement.retired
			if row ~= nil and retired ~= nil then
				local userIdOf, characterIdOf = account.userId, row.characterId
				local named = retirement.retiredId(row)
				if named ~= nil then
					pcall(retired, userIdOf, characterIdOf, named)
				end
			end
		end
		return Result.fail("retirement_incomplete")
	end
end

local function unlocksFor(
	rows: { Routing.DestinationProjection },
	destinationId: string,
	saved: string | false | nil
): { string }
	local unlocks: { string } = {}
	for _, row in rows do
		if row.id == destinationId and row.requiresUnlock and saved == destinationId and row.unlockId ~= "" then
			table.insert(unlocks, row.unlockId)
		end
	end
	return table.freeze(unlocks)
end

local function chooseDestination(
	config: Destinations,
	selected: Lobby.Selected,
	saved: string | false | nil,
	profile: unknown,
	requested: string
): string?
	local rows = config.destinations
	local function resolved(destinationId: string): boolean
		return config.resolve(selected, unlocksFor(rows, destinationId, saved), destinationId) ~= nil
	end
	if saved == false then
		return requested
	end
	if saved == requested and resolved(requested) then
		return requested
	end
	local home = config.homeZone(profile)
	if home ~= nil then
		for _, row in rows do
			if row.isStarter and string.lower(row.zoneId) == string.lower(home) and resolved(row.id) then
				return row.id
			end
		end
	end
	for _, row in rows do
		if row.isStarter and resolved(row.id) then
			return row.id
		end
	end
	return nil
end

local function destinations(config: Destinations): Lobby.Destinations
	local function saved(card: Lobby.Card?): string | false | nil
		return if card ~= nil then card.lastDestinationId else nil
	end
	return table.freeze({
		choose = function(selected: Lobby.Selected, card: Lobby.Card?, profile: unknown, requested: string): string?
			return chooseDestination(config, selected, saved(card), profile, requested)
		end,
		resolve = function(selected: Lobby.Selected, card: Lobby.Card?, destinationId: string): unknown
			return config.resolve(selected, unlocksFor(config.destinations, destinationId, saved(card)), destinationId)
		end,
	})
end

local function assemble<E, S, F>(config: Config<E, S, F>): (Assembly<E, S, F>?, string?)
	local repository, store, keys, clock = config.repository, config.store, config.keys, config.clock
	local records = config.records or store
	local profiles, leases, roster = config.profiles, config.leases, config.roster
	local layout = config.layout

	local function releaseLease(
		_userId: number,
		characterId: string,
		sessionId: string,
		operationId: string,
		revision: number
	): Lobby.Released
		local released = leases.release(store, keys.lease, characterId, sessionId, operationId, revision)
		return { ok = released.ok == true }
	end

	local function releaseArrival(userId: number, characterId: string, profileKey: string): boolean
		local held = store.read(keys.lease(characterId))
		local lease = if held.ok then config.leaseRecord.copy(held.value) else nil
		if lease == nil or lease.characterId ~= characterId or lease.retirement ~= false or lease.arrival == false then
			return false
		end
		local arrival = lease.arrival
		if lease.sessionId ~= arrival.sessionId or lease.acquisitionId ~= arrival.acquisitionId then
			return false
		end
		local saved = records.read(profileKey)
		local stored: ProfileLayout.Stored? = nil
		if saved.ok then
			stored = openStored(layout, saved.value)
		end
		if
			stored == nil
			or (layout ~= nil and sessionHeld(stored, clock()))
			or not profiles.arrived(stored.data, userId, characterId, arrival.acquisitionId)
		then
			return false
		end
		return leases.release(store, keys.lease, characterId, arrival.sessionId, arrival.acquisitionId, lease.revision).ok
	end

	local function acquireLease(
		userId: number,
		characterId: string,
		sessionId: string,
		operationId: string
	): Loaded<Lobby.Lease>
		local keyed, profileKey = pcall(profiles.key, characterId)
		local holderLive = true
		if keyed and profileKey ~= nil then
			local read = records.read(profileKey)
			if read.ok then
				local now = clock()
				local stored = openStored(layout, read.value)
				holderLive = stored == nil or sessionHeld(stored, now) or profiles.live(stored.data, now) == true
			end
		end
		local function acquire(): LeaseStore.Outcome
			return leases.acquire(
				store,
				keys.lease,
				characterId,
				sessionId,
				operationId,
				clock(),
				config.leaseSeconds,
				nil,
				function(): boolean
					return holderLive
				end
			)
		end
		local acquired = acquire()
		if
			not acquired.ok
			and acquired.reason == "lease_held"
			and keyed
			and profileKey ~= nil
			and releaseArrival(userId, characterId, profileKey)
		then
			acquired = acquire()
		end
		if not acquired.ok then
			local refused: Loaded<Lobby.Lease> = { ok = false, reason = acquired.reason }
			return refused
		end
		local lease = acquired.value
		local held: Lobby.Lease = {
			characterId = lease.characterId,
			sessionId = lease.sessionId or sessionId,
			acquisitionId = lease.acquisitionId or operationId,
			revision = lease.revision,
		}
		return { ok = true, value = held }
	end

	local admit = config.admitter({
		loadAccount = repository.loadAccount,
		acquireLease = acquireLease,
		releaseLease = function(
			userId: number,
			characterId: string,
			sessionId: string,
			operationId: string,
			revision: number
		): Loaded<unknown>
			local released = releaseLease(userId, characterId, sessionId, operationId, revision)
			return if released.ok then { ok = true } else failed("release_failed")
		end,
		readProfile = function(context: ProfileAdmission.Context): Loaded<unknown>
			local read = records.read(context.key)
			if not read.ok then
				return failed("store_failure")
			end
			if read.value == nil then
				return failed("not_found")
			end
			local stored, refusal = openStored(layout, read.value)
			return if stored == nil then failed(refusal) else { ok = true, value = stored.data }
		end,
		createProfile = function(context: ProfileAdmission.Context, profile: F): Loaded<unknown>
			local sealed, unsealed = sealCreated(layout, profile)
			if unsealed ~= nil then
				return failed(unsealed)
			end
			local created = false
			local written = records.update(context.key, function(current: unknown): unknown
				created = current == nil
				return if created then sealed else current
			end)
			if not written.ok then
				return failed("store_failure")
			end
			if not created then
				return failed("already_exists")
			end
			local stored, refusal = openStored(layout, written.value)
			return if stored == nil then failed(refusal) else { ok = true, value = stored.data }
		end,
		clock = clock,
	})
	if admit == nil then
		return nil, "character"
	end
	local creation, creationReason = config.creation({
		approveName = config.approveName,
		repository = repository,
		now = clock,
		identity = function(): (string, string)
			return "character:" .. string.lower(config.guid()), "create:" .. config.guid()
		end,
	})
	if creation == nil then
		return nil, creationReason or "authorship"
	end
	local persistence, persistenceReason = config.persistence({
		store = store,
		leaseKeyFor = keys.lease,
		tombstoneKeyFor = keys.tombstone,
		clock = clock,
	})
	if persistence == nil then
		return nil, persistenceReason or "deletion_persistence"
	end
	local deletion, deletionReason = config.deletion({
		repository = repository,
		persistence = persistence,
		now = clock,
		identity = function(): string
			return "delete:" .. config.guid()
		end,
	})
	if deletion == nil then
		return nil, deletionReason or "deletion_authority"
	end

	local load: (number) -> Result.Result<Account.Account<E>> = repository.loadAccount
	local retirement = config.retirement
	if retirement ~= nil then
		local prefix = retirement.prefix
		local retirer = config.deletion({
			repository = repository,
			persistence = persistence,
			now = clock,
			identity = function(): string
				return prefix .. config.guid()
			end,
		})
		if retirer == nil then
			return nil, "retirement_authority"
		end
		load = retiring({
			loadAccount = repository.loadAccount,
			submit = retirer.submit,
			tombstoneFor = persistence.tombstoneFor,
			accountLimit = roster.ACCOUNT_LIMIT,
			retirement = retirement,
		})
	end

	local function loadAccount(userId: number): Loaded<Account.Account<E>>
		local read = load(userId)
		if not read.ok then
			local refused: Loaded<Account.Account<E>> = { ok = false, reason = read.reason }
			return refused
		end
		local account: Account.Account<E> = read.value
		return { ok = true, value = account }
	end

	local function listed(userId: number): { unknown }?
		local result = deletion.recentlyDeleted(userId)
		local entries = if result.ok then result.entries else nil
		if entries == nil then
			return nil
		end
		local rows: { unknown } = {}
		for index, row in entries do
			local entry: Listed = {
				characterId = row.characterId,
				displayName = row.displayName,
				realmId = row.realmId,
				level = row.level,
				daysRemaining = row.daysRemaining,
			}
			rows[index] = entry
		end
		return rows
	end

	local assembly: Assembly<E, S, F> = {
		accounts = table.freeze({
			load = loadAccount,
			validate = roster.validate,
			releaseLease = releaseLease,
			acknowledgeRetirement = function(account: Account.Account<E>): (Account.Account<E>?, string?)
				local desired = assert(Value.raw(account))
				desired.revision = account.revision + 1
				desired.retirementNotice = nil
				local saved = repository.compareAndSwapAccount(account, desired)
				if not saved.ok then
					return nil, saved.reason
				end
				return saved.value, nil
			end,
			accountLimit = roster.ACCOUNT_LIMIT,
			realmLimit = roster.REALM_LIMIT,
		}),
		admission = table.freeze({
			admit = admit,
			leaseHeldSeconds = function(characterId: string): number?
				local held = store.read(keys.lease(characterId))
				local lease = if held.ok then config.leaseRecord.copy(held.value) else nil
				if lease == nil or lease.characterId ~= characterId or lease.sessionId == nil then
					return nil
				end
				return math.max(0, math.floor(lease.expiresAt - clock()))
			end,
		}),
		submit = creation.submit,
		deletion = table.freeze({
			recent = listed,
			delete = function(userId: number, characterId: string): Deletion.SubmitResult
				return deletion.submit(userId, { characterId = characterId })
			end,
			restore = function(userId: number, characterId: string): Deletion.RestoreResult
				return deletion.restore(userId, { characterId = characterId })
			end,
		}),
		admit = admit,
		persistence = persistence,
		loadAccount = loadAccount,
	}
	return table.freeze(assembly), nil
end

export type API = {
	read assemble: typeof(assemble),
	read retiring: typeof(retiring),
	read destinations: typeof(destinations),
	read chooseDestination: typeof(chooseDestination),
}
local api: API = {
	assemble = assemble,
	retiring = retiring,
	destinations = destinations,
	chooseDestination = chooseDestination,
}
return table.freeze(api)
