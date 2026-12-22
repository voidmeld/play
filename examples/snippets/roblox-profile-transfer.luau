--!strict

local Transfer = require("@play/src/roblox/profile-transfer")

type Profile = { coin: number }

local profile: Profile = { coin = 10 }
local function lease(revision: number): Transfer.Identity
	return {
		userId = 7,
		characterId = "character-1",
		key = "profile-7",
		sessionId = "session-1",
		acquisitionId = "acquisition-1",
		leaseRevision = revision,
	}
end

local session = lease(1)
local reader: Transfer.Reader<Profile> = {
	profile = function(identity: Transfer.Identity)
		if not Transfer.sameSession(identity, session) then
			return nil
		end
		return {
			peek = function(_self): Profile?
				return profile
			end,
		}
	end,
}
local busy: { [string]: boolean } = {}
local stored: Profile = { coin = 10 }
local durable = true
local function save(identity: Transfer.Identity, candidate: Profile): boolean
	if not durable or not Transfer.sameSession(identity, session) then
		return false
	end
	stored = { coin = candidate.coin }
	return true
end

local function contextFor(userId: number): Transfer.Identity?
	return if userId == session.userId then session else nil
end

local unavailable: Transfer.Result = { ok = false, outcome = "rejected", reason = "profile_unavailable" }
local contended: Transfer.Result = { ok = false, outcome = "rejected", reason = "busy" }

local function spend(userId: number, amount: number): Transfer.Result
	local current, identity = Transfer.profileFor(reader, contextFor, userId)
	if current == nil or identity == nil then
		return unavailable
	end
	return Transfer.exclusive(busy, identity.key, contended, function(): Transfer.Result
		return Transfer.settle(contextFor, userId, identity, true, function(): Transfer.Result
			if current.coin < amount then
				return { ok = false, outcome = "rejected", reason = "cannot_afford" }
			end
			local candidate: Profile = { coin = current.coin - amount }
			if not save(identity, candidate) then
				return { ok = false, outcome = "not_durable", reason = "save_failed" }
			end
			current.coin = candidate.coin
			return { ok = true, outcome = "committed" }
		end)
	end)
end
local paid = spend(7, 4)
assert(paid.ok and paid.outcome == "committed" and profile.coin == 6 and stored.coin == 6)
local poor = spend(7, 50)
assert(not poor.ok and poor.reason == "cannot_afford" and profile.coin == 6 and stored.coin == 6)

durable = false
local unsaved = spend(7, 1)
assert(not unsaved.ok and unsaved.outcome == "not_durable" and unsaved.reason == "save_failed")
assert(profile.coin == 6 and stored.coin == 6)
durable = true
local absent = spend(8, 1)
assert(not absent.ok and absent.reason == "profile_unavailable")
local stale = session
session = lease(2)
local replaced = Transfer.settle(contextFor, 7, stale, true, function(): Transfer.Result
	profile.coin -= 1
	return { ok = true, outcome = "committed" }
end)
assert(not replaced.ok and replaced.outcome == "not_durable" and replaced.reason == "session_replaced")
assert(profile.coin == 6 and stored.coin == 6)
busy["profile-7"] = true
local excluded = spend(7, 1)
assert(not excluded.ok and excluded.reason == "busy" and profile.coin == 6 and stored.coin == 6)
