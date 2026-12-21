--!strict

local Membership = require("@play/src/core/social/membership")
local Party = require("@play/src/roblox/party")

local values: { [string]: unknown } = {}
local writes = 0
local store: Party.Store = {
	read = function(key: string): Party.StoreOutcome
		return { ok = true, value = values[key] }
	end,
	update = function(key: string, transform: (unknown) -> unknown): Party.StoreOutcome
		local proposed = transform(values[key])
		if proposed == nil then
			return { ok = false, value = values[key], reason = "callback_cancelled" }
		end
		values[key] = proposed
		writes += 1
		return { ok = true, value = proposed }
	end,
}

local function keyForParty(id: string): string
	return "party/" .. id
end

local function readMembership(_accountId: string): unknown
	return nil
end

local core = Membership.membership({
	maxMembers = 3,
	minimumPartyMembers = 2,
	disconnectGraceSec = 30,
	leaderSuccessionSec = 10,
	leaderTransferTtlSec = 5,
	inviteTtlSec = 10,
	maxText = 128,
	maxAt = 100000,
	realms = { realm = true },
	defaultLootMode = "need_greed",
})

local host = Party.party({ core = core, schemaVersion = 2, maxText = 128 })
local mounted = host.mount({ store = store, keyForParty = keyForParty, readMembership = readMembership })
local parties = assert(mounted.service, mounted.reason)
local opened = parties.open({ partyId = "party-1", realmId = "realm", founderId = "player-1", at = 0 })
assert(opened.ok and not opened.replayed)
local invited = parties.invite({
	partyId = "party-1",
	accountId = "player-2",
	invitedBy = "player-1",
	targetRealmId = "realm",
	at = 1,
})
assert(invited.ok and writes == 2)
local read = parties.read("party-1")
assert(read.ok and read.found and writes == 2)

assert(mounted.ok and values["party/party-1"] ~= nil)
local missing = parties.read("party-2")
assert(not missing.found and missing.party == nil)
local malformed = parties.open({ partyId = "party-3" })
assert(not malformed.ok and malformed.reason ~= nil)
assert(writes == 2 and values["party/party-3"] == nil)
local unmounted = host.mount(nil)
assert(not unmounted.ok and unmounted.reason == "dependencies_malformed")
