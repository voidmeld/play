--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local ProfileAdmission = require("@play/src/roblox/character-profile-admission")

local accounts, seeding, leases = Accounts.accounts, Accounts.seeding, Accounts.leases
local world = Accounts.new()
world.commit(101, "character.a", "Example One")
local function loadAccount(userId: number): unknown
	return world.repository.loadAccount(userId)
end
local function clock(): number
	return 10
end
local request = { userId = 101, characterId = "character.a", sessionId = "session.1", acquisitionId = "acquire.1" }
local rival = { userId = 101, characterId = "character.a", sessionId = "session.2", acquisitionId = "acquire.2" }

local family = ProfileAdmission.create({ account = accounts, seed = seeding, leases = leases, leaseSeconds = 180 })
local binding = family.binding({
	loadAccount = loadAccount,
	store = world.scene.store,
	leaseKey = Accounts.leaseKey,
	profiles = Accounts.profiles,
	liveHolder = Accounts.liveHolder,
	clock = clock,
})
local admitted = binding.admit(request)
assert(admitted.ok and assert(admitted.profile).name == "Example One")
assert(binding.admit(rival).reason == "lease_held")
assert(binding.release(101, "character.a", "session.1", "acquire.1", assert(admitted.lease).revision).ok)

local context = assert(admitted.context)
assert(context.userId == 101 and context.key == Accounts.profiles.key("character.a") and context.leaseRevision == 1)
assert(family.LEASE_SECONDS == 180 and family.validateRequest(request) ~= nil)
assert(family.validateRequest({ userId = 101 }) == nil)
assert(
	binding.admit({ userId = 101, characterId = "character.b", sessionId = "s", acquisitionId = "a" }).reason
		== "character_unowned"
)
local again = binding.admit(rival)
assert(again.ok and assert(again.profile).name == "Example One" and assert(again.lease).sessionId == "session.2")
