--!strict

local Books = require("../../src/core/market/book")
local Ports = require("./ports")
local Scene = require("./persistence/store")
local Transfer = require("../../src/roblox/profile-transfer")
local Wallets = require("../../src/core/market/wallet")

export type Goods = { [string]: number }
export type Access = {
	read: () -> Wallets.State?,
	write: (Wallets.State) -> boolean,
	room: (string) -> number,
}

local realms = { north = true }
local bookConfig: Books.Config = {
	listingTtlSec = 50,
	minFeeBps = 0,
	maxFeeBps = 1000,
	defaultFeeBps = 500,
	maxListings = 20,
	maxReceipts = 40,
	operationRetentionSec = 1000,
	actorWindowSec = 100,
	maxReceiptsPerOwner = 20,
	maxOperations = 100,
	maxOperationsPerActor = 50,
	maxListingsPerSeller = 5,
	maxCount = 100,
	maxPrice = 100,
	maxId = 64,
	maxTime = 100000,
	maxCoin = 10000,
	categoryPrefix = "category.",
	maxSearch = 10,
	realms = realms,
}
local walletConfig: Wallets.Config = {
	claimedWindow = 50,
	healRetentionSec = 500,
	maxPending = 8,
	maxId = 64,
	maxCount = 100,
	maxCoin = 10000,
	maxTime = 100000,
	realms = realms,
}

local function market(accounts: { [number]: Wallets.State }, room: number)
	local clock = Ports.always(100)
	local scene = Scene.new(clock)
	return {
		accounts = accounts,
		store = scene.store,
		clock = clock,
		newOpId = Ports.serial("operation-"),
		keyFor = function(realm: string, material: string): string
			return "book/" .. realm .. "/" .. material
		end,
		walletFor = function(userId: number): Access
			return {
				read = function(): Wallets.State?
					return accounts[userId]
				end,
				write = function(updated: Wallets.State): boolean
					accounts[userId] = updated
					return true
				end,
				room = Ports.always(room),
			}
		end,
	}
end

local function context(userId: number): Transfer.Identity
	return {
		userId = userId,
		characterId = "character-" .. userId,
		key = "profile-" .. userId,
		sessionId = "session-" .. userId,
		acquisitionId = "acquisition-" .. userId,
		leaseRevision = 1,
	}
end

local function entries(bag: Goods): number
	local count = 0
	for _ in bag do
		count += 1
	end
	return count
end

local function commit<P>(
	recorded: { [string]: boolean },
	id: string,
	current: P,
	effect: (P) -> (P?, string?),
	install: (P) -> ()
): Transfer.Result
	if recorded[id] then
		return { ok = true, outcome = "replayed" }
	end
	local updated, reason = effect(current)
	if updated == nil then
		return { ok = false, outcome = "rejected", reason = reason }
	end
	recorded[id] = true
	install(updated)
	return { ok = true, outcome = "committed" }
end

return table.freeze({
	book = bookConfig,
	wallet = walletConfig,
	market = market,
	context = context,
	entries = entries,
	commit = commit,
})
