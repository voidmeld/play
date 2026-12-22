--!strict

local MarketWallet = require("@play/src/roblox/market-profile-wallet")
local Stacks = require("@play/src/core/inventory/stacks")
local Wallets = require("@play/src/core/market/wallet")

type Profile = { coin: number, bag: MarketWallet.Inventory, ledger: Wallets.Ledger }
type Host = { profile: Profile, saves: number }

local rules = Wallets.wallet({
	claimedWindow = 10,
	healRetentionSec = 100,
	maxPending = 4,
	maxId = 32,
	maxCount = 100,
	maxCoin = 1000,
	maxTime = 10000,
	realms = { north = true },
})
local stacks = Stacks.stacks({ maxStack = 10, baseCapacity = 2, permanentItems = {}, bagBonus = {} })
local host: Host = { profile = { coin = 100, bag = { ore = 3 }, ledger = rules.emptyLedger() }, saves = 0 }

local config: MarketWallet.Config<Profile, string> = {
	wallet = rules,
	items = "catalog",
	goods = function(profile: Profile, _materials: { string }, _items: string): MarketWallet.Inventory
		return table.clone(profile.bag)
	end,
	coin = function(profile: Profile): number
		return profile.coin
	end,
	inventory = function(profile: Profile): MarketWallet.Inventory
		return profile.bag
	end,
	ledger = function(profile: Profile): unknown
		return profile.ledger
	end,
	withAccount = function(
		_profile: Profile,
		coin: number,
		bag: MarketWallet.Inventory,
		ledger: Wallets.Ledger
	): Profile
		return { coin = coin, bag = bag, ledger = ledger }
	end,
	capacity = function(_profile: Profile): number
		return 2
	end,
	entries = stacks.entries,
	fits = stacks.fits,
	unboundCount = function(profile: Profile, id: string): number
		return profile.bag[id] or 0
	end,
}

local function readProfile(): Profile?
	return host.profile
end

local function updateProfile(apply: (Profile) -> Profile)
	host.profile = apply(host.profile)
end

local function saveProfile(): boolean
	host.saves += 1
	return true
end

local wallets = MarketWallet.configure(config)
local wallet = assert(wallets.create({
	userId = 1,
	materials = { "ore" },
	maxItemCount = 10,
	maxInventoryEntries = 2,
	readProfile = readProfile,
	updateProfile = updateProfile,
	saveProfile = saveProfile,
}))
local base = assert(wallet.read())
local bought = rules.npcTrade(base, "buy", "ore", 1, 5)
assert(bought.ok and wallet.write(bought.state))
assert(host.profile.coin == 95 and host.profile.bag.ore == 4)
assert(wallet.room("ore") == 6)

assert(host.saves == 1)
assert(not wallet.write(bought.state) and host.saves == 1)
assert(wallet.room("bar") == 10)
local broke, reason =
	wallets.applyDelta({ coin = 0, bag = {}, ledger = rules.emptyLedger() }, base, bought.state, 10, 2)
assert(broke == nil and reason == "coin_negative")
