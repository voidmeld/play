--!strict

local Account = require("../../src/core/identity/account")
local Creation = require("../../src/core/identity/creation")
local CreationHost = require("../../src/roblox/character-creation")
local Policy = require("./identity")
local Result = require("../../src/kernel/result")
local Roster = require("../../src/core/identity/roster")
local Scene = require("./persistence/store")
local Value = require("../../src/kernel/value")

export type Extra = { note: string }
export type State = Account.Account<Extra>
export type Selection = { characterId: string, name: string, realmId: string, classId: string }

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

	return {
		repository = repository,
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
	new = new,
})
