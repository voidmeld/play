--!strict

local Codec = require("../../src/kernel/codec")
local Engine = require("./engine")
local PersistenceStore = require("../../src/roblox/persistence/store")
local ProfileStore = require("../../src/roblox/profile-store")

type DataStoreKeyInfo = Engine.DataStoreKeyInfo
type Player = Engine.Player

local function start(
	DataStoreService: Engine.DataStoreService,
	HttpService: Engine.HttpService,
	Players: Engine.Players,
	game: Engine.DataModel,
	Instance: Engine.Instances,
	task: Engine.Task
)
	local raw = DataStoreService:GetDataStore("Profiles")
	local uncached = Instance.new("DataStoreGetOptions")
	uncached.UseCache = false

	local store = PersistenceStore.new({
		getUncachedOutcome = function(key)
			local ok, value = pcall(raw.GetAsync, raw, key, uncached)
			if not ok then
				return { ok = false, value = nil, reason = "read_failed" }
			end
			return { ok = true, value = value }
		end,
		updateOutcome = function(key, transform)
			local cancelled = false
			local ok, value = pcall(
				raw.UpdateAsync,
				raw,
				key,
				function(current: unknown, keyInfo: DataStoreKeyInfo?): ...unknown
					local nextValue = transform(current)
					cancelled = nextValue == nil
					if nextValue == nil then
						return nil
					end
					if keyInfo == nil then
						return nextValue
					end
					return nextValue, keyInfo:GetUserIds(), keyInfo:GetMetadata()
				end
			)
			if not ok then
				return { ok = false, value = nil, reason = "store_failure" }
			end
			if cancelled or value == nil then
				return { ok = false, value = nil, reason = "callback_cancelled" }
			end
			return { ok = true, value = value }
		end,
	})

	type Profile = { coins: number }
	local profiles = ProfileStore.create({
		store = store,
		sessionId = if game.JobId ~= "" then game.JobId else HttpService:GenerateGUID(false),
		keyFor = function(subjectId)
			return "profile:" .. subjectId
		end,
		schedule = function(seconds, run)
			local cancelled = false
			task.delay(seconds, function()
				if not cancelled then
					run()
				end
			end)
			return function()
				cancelled = true
			end
		end,
		spawn = function(run)
			task.spawn(run)
			return function() end
		end,
		wait = function()
			task.wait(0.1)
		end,
		leaseSeconds = 120,
		renewalSeconds = 40,
		retrySeconds = 5,
		drainSeconds = 20,
		onLost = function(subjectId)
			local userId = tonumber(subjectId)
			local player = if userId ~= nil then Players:GetPlayerByUserId(userId) else nil
			if player ~= nil then
				player:Kick("Your saved data is in use on another server. Rejoin in a moment.")
			end
		end,
		schema = {
			version = 1,
			migrate = Codec.migrations({ version = 1, steps = {} }),
			decode = function(row): (Profile?, string?)
				local coins = row.coins
				if type(coins) ~= "number" then
					return nil, "profile_invalid"
				end
				return { coins = coins }, nil
			end,
			encode = function(profile: Profile)
				return { schemaVersion = 1, coins = profile.coins }
			end,
			create = function(): Profile
				return { coins = 0 }
			end,
		},
	})

	local function arrive(player: Player)
		local subjectId = tostring(player.UserId)
		local loaded = profiles.load(subjectId)
		if not loaded.ok then
			player:Kick("Your saved data could not be loaded. Rejoin in a moment.")
		elseif player.Parent == nil then
			profiles.release(subjectId)
		end
	end

	local function addCoins(player: Player, amount: number): boolean
		local result = profiles.commit(tostring(player.UserId), function(profile)
			profile.coins += amount
			return profile, nil
		end)
		return result.outcome == "committed"
	end

	Players.PlayerAdded:Connect(arrive)
	for _, player in Players:GetPlayers() do
		task.spawn(arrive, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		profiles.release(tostring(player.UserId))
	end)
	game:BindToClose(function()
		profiles.drain()
	end)

	return table.freeze({ store = store, profiles = profiles, addCoins = addCoins })
end

return table.freeze({ start = start })
