--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Assembly = require("@play/src/roblox/roster-lobby-assembly")
local Roster = require("@play/src/core/identity/roster")
local Value = require("@play/src/kernel/value")

type Profile = Accounts.Profile

local time = 1000
local serial = 0
local function clock(): number
	return time
end
local world = Accounts.new(nil, clock)
local keys: Assembly.Keys = {
	lease = Accounts.leaseKey,
	tombstone = function(userId: number): string
		return "deleted/" .. userId
	end,
}
local profiles: Assembly.Profiles = {
	key = Accounts.profiles.key,
	live = function(record: unknown, at: number): boolean
		return Accounts.liveHolder(record, at) ~= nil
	end,
	arrived = function(record: unknown, userId: number, characterId: string, acquisitionId: string): boolean
		local fields = Value.raw(record)
		return fields ~= nil
			and fields.userId == userId
			and fields.characterId == characterId
			and fields.lock == nil
			and fields.admission == acquisitionId
	end,
}
local function admitter(ports: Assembly.AdmitterPorts<Profile>)
	return Accounts.admission.admitter({
		loadAccount = ports.loadAccount,
		acquireLease = ports.acquireLease,
		releaseLease = ports.releaseLease,
		readProfile = ports.readProfile,
		createProfile = ports.createProfile,
		clock = ports.clock,
		profiles = Accounts.profiles,
	})
end
local function approveName(_userId: number, _name: string): (boolean, string?)
	return true, nil
end
local function guid(): string
	serial += 1
	return "guid-" .. serial
end
local choice = {
	name = "Example One",
	realmId = "red",
	peopleId = "first",
	classId = "fighter",
	appearancePresetId = "preset.first",
}

local config: Assembly.Config<Accounts.Extra, Accounts.Selection, Profile> = {
	repository = world.repository,
	store = world.scene.store,
	keys = keys,
	leases = Accounts.leases,
	leaseRecord = Accounts.leaseRecord,
	leaseSeconds = 180,
	profiles = profiles,
	admitter = admitter,
	creation = Accounts.family.authority,
	approveName = approveName,
	persistence = Accounts.deletion.persistence,
	deletion = Accounts.deletion.authority,
	roster = Roster.create(Accounts.policy),
	guid = guid,
	clock = clock,
}

local lobby = assert(Assembly.assemble(config))
local created = lobby.submit(101, choice)
assert(created.ok and created.selection.characterId == "character:guid-1")
local characterId = created.selection.characterId
local admitted = lobby.admission.admit({
	userId = 101,
	characterId = characterId,
	sessionId = "session-1",
	acquisitionId = "acquire-1",
	account = assert(lobby.accounts.load(101).value),
})
assert(admitted.ok and assert(admitted.lease).acquisitionId == "acquire-1")

local profile = assert(Value.raw(world.scene.values[assert(Accounts.profiles.key(characterId))]))
assert(profile.name == "Example One" and lobby.admission.leaseHeldSeconds(characterId) == 180)
local lease = assert(admitted.lease)
assert(lobby.accounts.releaseLease(101, characterId, "session-1", "acquire-1", lease.revision).ok)
assert(assert(Value.raw(lobby.deletion.delete(101, characterId))).ok == true)
assert(#assert(lobby.accounts.load(101).value).roster.characters == 0)
local recent = assert(lobby.deletion.recent(101))
local listed = assert(Value.raw(recent[1]))
assert(#recent == 1 and listed.characterId == characterId and listed.displayName == "Example One")
assert(assert(Value.raw(lobby.deletion.restore(101, characterId))).ok == true)
assert(#assert(lobby.accounts.load(101).value).roster.characters == 1 and #assert(lobby.deletion.recent(101)) == 0)
