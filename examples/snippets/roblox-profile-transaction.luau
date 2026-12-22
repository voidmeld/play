--!strict

local Sessions = require("@play/src/roblox/profile-sessions")
local Transaction = require("@play/src/roblox/profile-transaction")

type Profile = { revision: number, balance: number }
type Host = { live: Profile, stored: Profile, admitted: boolean, online: boolean, saves: number }

local host: Host = {
	live = { revision = 0, balance = 10 },
	stored = { revision = 0, balance = 10 },
	admitted = true,
	online = true,
	saves = 0,
}

local function equal(left: Profile, right: Profile): boolean
	return left.revision == right.revision and left.balance == right.balance
end

local sessions: Transaction.SessionPort<string> = {
	isAdmitted = function(_key: string): boolean
		return host.admitted
	end,
	save = function(_key: string): Sessions.Outcome
		host.saves += 1
		if not host.online then
			return { ok = false, reason = "offline" }
		end
		host.stored = table.clone(host.live)
		return { ok = true }
	end,
}

local function spend(amount: number): (Profile) -> (Profile?, string?)
	return function(profile: Profile): (Profile?, string?)
		if profile.balance < amount then
			return nil, "cannot_afford"
		end
		profile.revision += 1
		profile.balance -= amount
		return profile, nil
	end
end

local function keyFor(key: string): string
	return key
end

local function live(_key: string): Profile?
	return host.live
end

local function replace(_key: string, expected: Profile, candidate: Profile): boolean
	if not host.admitted or not equal(host.live, expected) then
		return false
	end
	host.live = candidate
	return true
end

local function readback(_key: string): (Profile?, string?)
	return table.clone(host.stored), nil
end

local function copy(profile: Profile): Profile
	return table.clone(profile)
end

local transactions = Transaction.new({
	sessions = sessions,
	keyFor = keyFor,
	live = live,
	replace = replace,
	readback = readback,
	copy = copy,
	equal = equal,
	verify = equal,
})
local paid = transactions.commit("profile-1", spend(4))
assert(paid.outcome == "committed" and host.stored.balance == 6)
local refused = transactions.commit("profile-1", spend(50))
assert(refused.outcome == "rejected" and refused.reason == "cannot_afford")

assert(paid.restoration == "not_applied" and host.live.revision == 1 and host.saves == 1)
assert(refused.restoration == "not_applied" and host.live.balance == 6 and host.saves == 1)
host.online = false
local undone = transactions.commit("profile-1", spend(1))
assert(undone.outcome == "rolled_back" and undone.restoration == "restored" and undone.saveReason == "offline")
assert(host.live.balance == 6 and host.stored.balance == 6)
host.admitted = false
local closed = transactions.commit("profile-1", spend(1))
assert(closed.outcome == "rejected" and closed.reason == "not_admitted")
