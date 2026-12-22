--!strict

local Account = require("../../src/core/identity/account")
local Creation = require("../../src/core/identity/creation")
local CreationHost = require("../../src/roblox/character-creation")
local CreationRecord = require("../../src/core/identity/creation-record")
local Deletion = require("../../src/roblox/character-deletion")
local Lease = require("../../src/core/identity/character-lease")
local LeaseStore = require("../../src/core/identity/character-lease-store")
local Policy = require("./identity")
local ProfileAdmission = require("../../src/roblox/character-profile-admission")
local ProfileLayout = require("../../src/core/persistence/profile-layout")
local Result = require("../../src/kernel/result")
local Retirement = require("../../src/core/identity/retirement")
local Roster = require("../../src/core/identity/roster")
local Scene = require("./persistence/store")
local SessionLock = require("../../src/core/persistence/session-lock")
local Value = require("../../src/kernel/value")

export type Extra = { note: string }
export type State = Account.Account<Extra>
export type Selection = { characterId: string, name: string, realmId: string, classId: string }
export type Profile = {
	read userId: number,
	read characterId: string,
	read name: string,
	read realmId: string,
	read classId: string,
	read level: number,
	read version: number,
	read lock: { read sessionId: string, read expiresAt: number }?,
	read admission: string?,
}
export type Context = ProfileAdmission.Context

local creation = Creation.create(Policy)
local roster = Roster.create(Policy)
local accounts = Account.create(Policy, {
	fields = { note = true },
	project = function(base: Account.Base, raw: unknown): State?
		local fields = Value.raw(raw)
		local note = if fields == nil then nil else fields.note
		if note ~= nil and type(note) ~= "string" then
			return nil
		end
		return {
			schemaVersion = base.schemaVersion,
			userId = base.userId,
			revision = base.revision,
			roster = base.roster,
			profiles = base.profiles,
			pendingProfile = base.pendingProfile,
			activeCreation = base.activeCreation,
			activeDeletion = base.activeDeletion,
			receipts = base.receipts,
			note = note or "kept",
		}
	end,
})

local function stepped(result: Creation.Result): Creation.State
	assert(result.ok, result.reason)
	return result.state
end

local CLASSES = { fighter = true, ranger = true, mystic = true }
local catalog: CreationHost.Catalog<Selection> = {
	offered = function(choice: CreationHost.Choice): boolean
		return Policy.realms[choice.realmId] == true
			and Policy.peoples[choice.peopleId] == true
			and CLASSES[choice.classId] == true
			and choice.appearancePresetId == "preset." .. choice.peopleId
	end,
	present = function(created: CreationHost.Created): Selection?
		return {
			characterId = created.characterId,
			name = created.displayName,
			realmId = created.realmId,
			classId = created.classId,
		}
	end,
}
local config: CreationHost.Config<Extra, Selection> = { policy = Policy, account = accounts, catalog = catalog }
local family = CreationHost.create(config)

local PROFILE_VERSION = 2
local PROFILE_FIELDS = {
	userId = true,
	characterId = true,
	name = true,
	realmId = true,
	classId = true,
	level = true,
	version = true,
	lock = true,
	admission = true,
}

local function profileKey(characterId: string): string?
	return if #characterId > 0 and #characterId <= 64 then "profile/" .. characterId else nil
end

local function profileContext(raw: Context?): Context?
	if raw == nil or profileKey(raw.characterId) ~= raw.key then
		return nil
	end
	return raw
end

local function normalizeProfile(
	raw: unknown,
	_context: Context?,
	_now: number
): (Profile?, string?, ProfileAdmission.Invalid?)
	local fields = Value.raw(raw)
	if fields == nil or Value.hasMetatable(raw) then
		return nil, "profile_invalid", { reason = "shape" }
	end
	for key in fields do
		if type(key) ~= "string" or PROFILE_FIELDS[key] == nil then
			return nil,
				"profile_invalid",
				{ reason = "unknown_field", field = if type(key) == "string" then key else nil }
		end
	end
	local userId, characterId, name, realmId, classId, level, version =
		fields.userId, fields.characterId, fields.name, fields.realmId, fields.classId, fields.level, fields.version
	if type(version) ~= "number" or version < PROFILE_VERSION then
		return nil, "profile_invalid", { reason = "below_floor", field = "version" }
	end
	if
		type(userId) ~= "number"
		or type(characterId) ~= "string"
		or type(name) ~= "string"
		or type(realmId) ~= "string"
		or type(classId) ~= "string"
		or type(level) ~= "number"
	then
		return nil, "profile_invalid", { reason = "shape" }
	end
	local lock = Value.raw(fields.lock)
	local sessionId, expiresAt = if lock then lock.sessionId else nil, if lock then lock.expiresAt else nil
	return table.freeze({
		userId = userId,
		characterId = characterId,
		name = name,
		realmId = realmId,
		classId = classId,
		level = level,
		version = version,
		lock = if type(sessionId) == "string" and type(expiresAt) == "number"
			then table.freeze({ sessionId = sessionId, expiresAt = expiresAt })
			else nil,
		admission = if type(fields.admission) == "string" then fields.admission else nil,
	}),
		nil,
		nil
end

local function blankProfile(context: Context?, _now: number): (Profile?, string?)
	if context == nil then
		return nil, "context_invalid"
	end
	return table.freeze({
		userId = context.userId,
		characterId = context.characterId,
		name = "",
		realmId = "",
		classId = "",
		level = 1,
		version = PROFILE_VERSION,
		lock = nil,
	}),
		nil
end

local profiles: ProfileAdmission.Profiles<Profile> = {
	key = profileKey,
	context = profileContext,
	normalize = normalizeProfile,
	blank = blankProfile,
}

local flatLayout: ProfileLayout.Layout = table.freeze({
	read = function(raw: unknown): (ProfileLayout.Stored?, string?)
		local row = Value.raw(raw)
		local revision = if row ~= nil then Value.whole(row.__revision, 1, 9007199254740991) else nil
		if row == nil or revision == nil then
			return nil, "record_invalid"
		end
		local data: { [unknown]: unknown } = {}
		for key, value in row do
			if key ~= "__sessionLock" and key ~= "__revision" then
				data[key] = value
			end
		end
		return { lock = SessionLock.copy(row.__sessionLock), revision = revision, data = data, ext = nil }, nil
	end,
	write = function(stored: ProfileLayout.Stored): unknown
		local row = assert(Value.raw(stored.data))
		row.__revision = stored.revision
		if stored.lock.sessionId ~= nil then
			row.__sessionLock = { sessionId = stored.lock.sessionId, lockExpiry = stored.lock.lockExpiry }
		end
		return row
	end,
})

local function liveHolder(record: unknown, now: number): string?
	local fields = Value.raw(record)
	local lock = if fields == nil then nil else Value.raw(fields.lock)
	if lock == nil or type(lock.sessionId) ~= "string" or type(lock.expiresAt) ~= "number" then
		return nil
	end
	return if lock.expiresAt > now then lock.sessionId else nil
end

local seeding: ProfileAdmission.Seeding<Profile> = {
	offered = function(seed: CreationRecord.Seed): boolean
		return catalog.offered({
			displayName = seed.displayName,
			realmId = seed.realmId,
			peopleId = seed.peopleId,
			classId = seed.classId,
			appearancePresetId = seed.appearancePresetId,
		})
	end,
	project = function(blank: Profile, seed: CreationRecord.Seed): Profile?
		if blank.userId ~= seed.userId or blank.characterId ~= seed.characterId then
			return nil
		end
		return table.freeze({
			userId = blank.userId,
			characterId = blank.characterId,
			name = seed.displayName,
			realmId = seed.realmId,
			classId = seed.classId,
			level = blank.level,
			version = blank.version,
			lock = blank.lock,
		})
	end,
	matches = function(raw: unknown, seed: CreationRecord.Seed): boolean
		local fields = Value.raw(raw)
		return fields ~= nil
			and fields.userId == seed.userId
			and fields.characterId == seed.characterId
			and fields.name == seed.displayName
			and fields.realmId == seed.realmId
			and fields.classId == seed.classId
	end,
}

local leaseRecord = Lease.create({
	schemaVersion = 1,
	maxRevision = 1000,
	maxTime = 9007199254740991,
	maxFence = 1000,
	characterIdLimit = 64,
	zoneIdLimit = 32,
	sessionIdLimit = 64,
	acquisitionIdLimit = 64,
	operationIdLimit = 64,
	fingerprintLimit = 128,
	migrate = function(value: unknown): unknown
		return value
	end,
})
local leases = LeaseStore.create({ record = leaseRecord, identityLimit = 64, zoneIdLimit = 32 })
local SEALED = "sealed:"
local deletion = Deletion.create({
	policy = Policy,
	account = accounts,
	lease = leaseRecord,
	leases = leases,
	retirement = Retirement.create({
		maxFence = 1000,
		characterIdLimit = 64,
		operationIdLimit = 64,
		fingerprintLimit = 128,
		phaseLimit = 64,
		retiringPhases = { prepared = true, roster_removed = true, name_released = true, lease_released = true },
		restoringPhases = { rolling_back = true, aborted = true },
	}),
	sealed = function(operationId: string): boolean
		return string.sub(operationId, 1, #SEALED) == SEALED
	end,
})
local admission = ProfileAdmission.create({
	account = accounts,
	seed = seeding,
	leases = leases,
	leaseSeconds = 180,
})

local function selectedLeaseKey(characterId: string): string
	return "selected/" .. characterId
end

local function keyOf(prefix: string): (unknown) -> string?
	return function(value: unknown): string?
		if type(value) == "number" then
			return prefix .. tostring(value)
		end
		local key = Policy.registryKey(value)
		return if key == nil then nil else prefix .. key
	end
end

local accountKey, nameKey, leaseKey = keyOf("account/"), keyOf("name/"), keyOf("lease/")

local function new(options: Scene.Options?, clock: (() -> number)?)
	local scene = Scene.new(clock or function(): number
		return 10
	end, options)
	local repository = assert(family.repository({
		accounts = scene.backend,
		names = scene.backend,
		leases = scene.backend,
		accountKeyFor = accountKey,
		nameKeyFor = nameKey,
		leaseKeyFor = leaseKey,
	}))
	local function loadAccount(userId: number): State
		return Result.unwrap(repository.loadAccount(userId))
	end
	local function store(userId: number, value: State)
		scene.values[assert(accountKey(userId))] = value
	end

	local commits = 0
	local function begin(userId: number, characterId: string, displayName: string, realmId: string?)
		commits += 1
		local current = loadAccount(userId)
		local state = stepped(creation.prepare(nil, {
			userId = userId,
			operationId = "create." .. tostring(commits),
			characterId = characterId,
			displayName = displayName,
			realmId = realmId or "red",
			peopleId = "first",
			classId = "fighter",
			appearancePresetId = "preset.first",
			createdAtUnix = 10,
			fence = commits,
			leaseRevision = commits,
		}))
		local value = assert(accounts.transition(current, state))
		store(userId, value)
		return value, state
	end

	local function commit(userId: number, characterId: string, displayName: string, realmId: string?)
		local value, state = begin(userId, characterId, displayName, realmId)
		local claim = assert(creation.plan(state)).claim
		assert(repository.claimName(claim).ok, "name claim refused")
		state = stepped(creation.observeName(state, {
			expectedRevision = state.revision,
			expectedFence = state.fence,
			readback = claim,
		}))
		value = assert(accounts.transition(value, state))
		state = stepped(creation.observeProfile(state, {
			expectedRevision = state.revision,
			expectedFence = state.fence,
			readback = {
				operationId = state.operationId,
				fingerprint = state.fingerprint,
				characterId = state.characterId,
				revision = state.revision,
				fence = state.fence,
				prepared = true,
			},
		}))
		value = assert(accounts.transition(value, state))
		local base = value.roster
		state = stepped(creation.observeRoster(state, {
			expectedRevision = state.revision,
			expectedFence = state.fence,
			base = base,
			readback = roster.add(base, assert(creation.plan(state)).character),
		}))
		value = assert(accounts.transition(value, state))
		state = stepped(creation.observeLeaseRelease(state, {
			expectedRevision = state.revision,
			expectedFence = state.fence,
			readback = {
				operationId = state.operationId,
				fingerprint = state.fingerprint,
				characterId = state.characterId,
				revision = state.revision,
				fence = state.fence,
				released = true,
			},
		}))
		value = assert(accounts.transition(value, state))
		store(userId, assert(accounts.clearTerminal(value)))
	end

	local function admissionBinding(loadAccount: ((number) -> unknown)?, layout: ProfileLayout.Layout?)
		return admission.binding({
			loadAccount = loadAccount or function(userId: number): unknown
				return repository.loadAccount(userId)
			end,
			store = scene.store,
			layout = layout,
			leaseKey = selectedLeaseKey,
			profiles = profiles,
			liveHolder = liveHolder,
			clock = clock or function(): number
				return 10
			end,
		})
	end

	return {
		repository = repository,
		admission = admissionBinding,
		commit = commit,
		begin = begin,
		scene = scene,
		accountKey = accountKey,
		nameKey = nameKey,
		leaseKey = leaseKey,
	}
end

return table.freeze({
	accounts = accounts,
	policy = Policy,
	catalog = catalog,
	config = config,
	family = family,
	admission = admission,
	profiles = profiles,
	seeding = seeding,
	liveHolder = liveHolder,
	flatLayout = flatLayout,
	leases = leases,
	leaseRecord = leaseRecord,
	deletion = deletion,
	sealed = SEALED,
	leaseKey = selectedLeaseKey,
	new = new,
})
