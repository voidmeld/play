--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Deletion = require("@play/src/roblox/character-deletion")
local Result = require("@play/src/kernel/result")
local Retirement = require("@play/src/core/identity/retirement")

local world = Accounts.new()
world.commit(101, "character.a", "Example One")
local time = 50
local issued = 0
local function clock(): number
	return time
end
local function mint(): string
	issued += 1
	return "delete." .. issued
end
local function tombstoneKeyFor(userId: number): string
	return "deleted/" .. userId
end
local retirement = Retirement.create({
	maxFence = 1000,
	characterIdLimit = 64,
	operationIdLimit = 64,
	fingerprintLimit = 128,
	phaseLimit = 64,
	retiringPhases = { prepared = true, roster_removed = true, name_released = true, lease_released = true },
	restoringPhases = { rolling_back = true, aborted = true },
})
local repository = world.repository
local records: Deletion.PersistenceDependencies = {
	store = world.scene.store,
	leaseKeyFor = Accounts.leaseKey,
	tombstoneKeyFor = tombstoneKeyFor,
	clock = clock,
}

local family = Deletion.create({
	policy = Accounts.policy,
	account = Accounts.accounts,
	lease = Accounts.leaseRecord,
	leases = Accounts.leases,
	retirement = retirement,
})
local ledger = assert(family.persistence(records))
local authority =
	assert(family.authority({ repository = repository, persistence = ledger, now = clock, identity = mint }))
local deleted = authority.submit(101, { characterId = "character.a" })
assert(deleted.ok and deleted.deletion.name == "Example One")
local recent = authority.recentlyDeleted(101)
assert(recent.ok and #recent.entries == 1 and recent.entries[1].characterId == "character.a")
local restored = authority.restore(101, { characterId = "character.a" })
assert(restored.ok and restored.restoration.name == "Example One")

local account = Result.unwrap(repository.loadAccount(101))
assert(#account.roster.characters == 1 and account.roster.characters[1].characterId == "character.a")
assert(#assert(authority.recentlyDeleted(101).entries) == 0)
assert(authority.submit(101, { characterId = "character.b" }).error == "character_absent")
assert(authority.submit(101, { characterId = "character.a" }).ok)
time += family.RETENTION_SECONDS + 1
local expired = authority.restore(101, { characterId = "character.a" })
assert(not expired.ok)
