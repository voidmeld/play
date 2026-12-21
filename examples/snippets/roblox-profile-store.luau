--!strict

local Codec = require("@play/src/kernel/codec")
local ProfileStore = require("@play/src/roblox/profile-store")
local Result = require("@play/src/kernel/result")
local Sessions = require("@play/src/roblox/profile-sessions")
local Store = require("@play/src/kernel/store")
local Value = require("@play/src/kernel/value")

type Profile = { coins: number }

local values: { [string]: unknown } = {}
local store: Store.Port = {
	read = function(key: string)
		return Result.ok(values[key])
	end,
	update = function(key: string, transform: (unknown) -> unknown)
		local nextValue = transform(values[key])
		if nextValue == nil then
			return Result.fail("callback_cancelled")
		end
		values[key] = nextValue
		return Result.ok(nextValue)
	end,
}
local function owner(): Sessions.Owner
	return {
		own = function(_cleanup: () -> ()): () -> ()
			return function() end
		end,
		createChild = owner,
		dispose = function() end,
		size = function(): number
			return 0
		end,
	}
end
local function schedule(_seconds: number, _run: () -> ()): () -> ()
	return function() end
end
local function decode(row: Value.Raw): (Profile?, string?)
	local coins = Value.whole(row.coins, 0, 1000000)
	return if coins ~= nil then { coins = coins } else nil, "profile_invalid"
end

local profiles = ProfileStore.create({
	store = store,
	owner = owner(),
	sessionId = "server-a",
	keyFor = function(subjectId: string): string
		return "profile:" .. subjectId
	end,
	clock = os.clock,
	schedule = schedule,
	leaseSeconds = 30,
	renewalSeconds = 10,
	retrySeconds = 2,
	drainSeconds = 20,
	schema = {
		migrate = Codec.migrations({
			version = 2,
			steps = {
				[1] = function(row: Value.Raw): (unknown, string?)
					row.coins, row.gold = row.gold, nil
					return row, nil
				end,
			},
		}),
		decode = decode,
		encode = function(profile: Profile): unknown
			return { schemaVersion = 2, coins = profile.coins }
		end,
		create = function(_subjectId: string): Profile
			return { coins = 0 }
		end,
	},
})
local loaded = Result.unwrap(profiles.load("player-1"))
local paid = profiles.commit("player-1", function(profile: Profile): (Profile?, string?)
	profile.coins += 25
	return profile, nil
end)
assert(loaded.created and paid.outcome == "committed")
assert(profiles.drain()["player-1"].ok)

local envelope = assert(Value.raw(values["profile:player-1"]))
assert(assert(Value.raw(envelope.data)).coins == 25)
assert(assert(Value.raw(envelope.lock)).sessionId == nil)
