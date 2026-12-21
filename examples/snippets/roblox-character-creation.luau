--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Creation = require("@play/src/roblox/character-creation")
local Result = require("@play/src/kernel/result")

local world = Accounts.new()
local stores = world.scene.backend
local issued = 0
local function now(): number
	return 50
end
local function identity(): (string, string)
	issued += 1
	return "character." .. issued, "create." .. issued
end
local function approve(_userId: number, name: string): (boolean, string?)
	return name ~= "Blocked Name", nil
end
local function request(name: string)
	return { name = name, realmId = "red", peopleId = "first", classId = "fighter", appearancePresetId = "preset.first" }
end

local family = Creation.create({ policy = Accounts.policy, account = Accounts.accounts, catalog = Accounts.catalog })
local repository = assert(family.repository({
	accounts = stores,
	names = stores,
	leases = stores,
	accountKeyFor = world.accountKey,
	nameKeyFor = world.nameKey,
	leaseKeyFor = world.leaseKey,
}))
local authority =
	assert(family.authority({ repository = repository, now = now, identity = identity, approveName = approve }))
local created = authority.submit(101, request(" Example One "))
assert(created.ok and created.selection.name == "Example One" and created.selection.characterId == "character.1")
local taken = authority.submit(102, request("example one"))
assert(not taken.ok and taken.error == "name_taken")

local replayed = authority.submit(101, request("Example One"))
assert(replayed.ok and replayed.selection.characterId == "character.1")
local account = Result.unwrap(repository.loadAccount(101))
assert(#account.roster.characters == 1 and account.activeCreation == false)
local blocked = authority.submit(101, request("Blocked Name"))
assert(not blocked.ok)
local unoffered =
	authority.submit(101, { name = "Example Two", realmId = "grey", peopleId = "first", classId = "fighter" })
assert(not unoffered.ok and unoffered.error == "invalid_authorship")
