--!strict

local Exchange = require("@play/src/core/trade/exchange")
local Receipt = require("@play/src/core/trade/receipt")
local Trade = require("@play/src/roblox/trade")
local Transfer = require("@play/src/roblox/profile-transfer")

type Profile = { account: Trade.Account, recorded: { [string]: boolean } }
type Surface = { [number]: Profile }

local exchange =
	Exchange.exchange({ maxItems = 3, maxCount = 10, maxCoin = 100, maxUserId = 100, maxRevision = 100, idLimit = 32 })
local receipts = Receipt.receipts({
	offer = exchange.offer,
	tradeIdLimit = 32,
	characterIdLimit = 32,
	maxUserId = 100,
	maxRevision = 100,
	maxTimestamp = 10000,
	maxPointers = 8,
})
local profiles: Surface = {
	{ account = { coin = 20, inventory = { copper_ore = 3 }, pending = {} }, recorded = {} },
	{ account = { coin = 20, inventory = { oak_log = 2 }, pending = {} }, recorded = {} },
}
local first: Trade.Subject = { UserId = 1 }
local second: Trade.Subject = { UserId = 2 }
local players = { first, second }
local contexts: { Trade.Context } = {}
for userId in players do
	contexts[userId] = {
		userId = userId,
		characterId = "character-" .. userId,
		key = "profile-" .. userId,
		sessionId = "session-" .. userId,
		acquisitionId = "acquisition-" .. userId,
		leaseRevision = 1,
	}
end
local stored: { [string]: Receipt.Projected } = {}
local serial = 0

local policy: Trade.Config<Profile, Surface> = {
	exchange = exchange,
	receipts = receipts,
	account = function(profile: Profile): Trade.Account
		return profile.account
	end,
	withAccount = function(profile: Profile, account: Trade.Account): Profile
		return { account = account, recorded = profile.recorded }
	end,
	capacity = function(_profile: Profile): number
		return 3
	end,
	entries = function(bag: { [string]: number }): number
		local count = 0
		for _ in bag do
			count += 1
		end
		return count
	end,
	unboundCount = function(profile: Profile, itemId: string): number
		return profile.account.inventory[itemId] or 0
	end,
	related = function(_first: Profile, _second: Profile): boolean
		return true
	end,
	recorded = function(profile: Profile, transactionId: string): boolean
		return profile.recorded[transactionId] == true
	end,
	profileFor = function(
		surface: Surface,
		resolve: (number) -> Trade.Context?,
		userId: number
	): (Profile?, Trade.Context?)
		local context = resolve(userId)
		return if context ~= nil then surface[userId] else nil, context
	end,
	commit = function(
		surface: Surface,
		context: Trade.Context,
		transactionId: string,
		effect: Trade.Effect<Profile>
	): Transfer.Result
		if not Transfer.sameSession(contexts[context.userId], context) then
			return { ok = false, outcome = "rejected", reason = "session_replaced" }
		end
		local profile = surface[context.userId]
		if profile.recorded[transactionId] then
			return { ok = true, outcome = "replayed" }
		end
		local nextProfile, reason = effect(profile)
		if nextProfile == nil then
			return { ok = false, outcome = "rejected", reason = reason }
		end
		local recorded = table.clone(nextProfile.recorded)
		recorded[transactionId] = true
		surface[context.userId] = { account = nextProfile.account, recorded = recorded }
		return { ok = true, outcome = "committed" }
	end,
	receiptKey = function(tradeId: string): string
		return "receipt:" .. tradeId
	end,
	transactionId = function(tradeId: string, phase: string, userId: number): string
		return tradeId .. ":" .. phase .. ":" .. userId
	end,
	maxCoin = 100,
	maxUserId = 100,
	maxStack = 10,
	maxDistance = 8,
	idLimit = 32,
	maxRecoverySlots = 8,
	maxCompleted = 4,
	rateWindowSec = 1,
	rateLimit = 20,
	tradeTtlSec = 20,
}
local deps: Trade.Dependencies<Profile, Surface> = {
	profiles = profiles,
	receipts = {
		getOutcome = function(key: string): Trade.ReceiptOutcome
			return { ok = true, value = stored[key] }
		end,
		updateOutcome = function(key: string, apply: (Receipt.Projected?) -> Receipt.Projected?): Trade.ReceiptOutcome
			local nextReceipt = apply(stored[key])
			if nextReceipt == nil then
				return { ok = false, value = nil }
			end
			stored[key] = nextReceipt
			return { ok = true, value = nextReceipt }
		end,
	},
	contextFor = function(userId: number): Trade.Context?
		return contexts[userId]
	end,
	playerFor = function(userId: number): Trade.Subject?
		return players[userId]
	end,
	positionFor = function(_userId: number): Trade.Location?
		return { x = 0, y = 0, z = 0 }
	end,
	allowed = function(_userId: number): boolean
		return true
	end,
	tradeable = function(_userId: number, _profile: Profile, _itemId: string, _count: number): boolean
		return true
	end,
	newId = function(): string
		serial += 1
		return "exchange-" .. serial
	end,
	clock = function(): number
		return 100
	end,
}

local trade = assert(Trade.configure(policy).create(deps))
local opened = trade.intent(first, { kind = "open", targetUserId = 2 })
local tradeId = assert(opened.tradeId)
local offered = trade.intent(first, {
	kind = "offer",
	tradeId = tradeId,
	revision = 0,
	offer = { coin = 5, items = { { itemId = "copper_ore", count = 2 } } },
})
local stale = trade.intent(second, { kind = "lock", tradeId = tradeId, revision = 0 })
local current = assert(trade.stateFor(2))

assert(opened.ok and offered.ok and tradeId == "exchange-1")
assert(not stale.ok and current.revision == 1 and current.tradeId == tradeId)
assert(trade.intent(second, {
	kind = "offer",
	tradeId = tradeId,
	revision = 1,
	offer = { coin = 2, items = { { itemId = "oak_log", count = 1 } } },
}).ok)
for _, kind in { "lock", "confirm" } do
	for _, player in players do
		assert(trade.intent(player, { kind = kind, tradeId = tradeId, revision = 2 }).ok)
	end
end
assert(profiles[1].account.coin == 17 and profiles[2].account.coin == 23)
assert(profiles[1].account.inventory.copper_ore == 1 and profiles[1].account.inventory.oak_log == 1)
assert(profiles[2].account.inventory.copper_ore == 2 and profiles[2].account.inventory.oak_log == 1)
assert(trade.stateFor(1) == nil and stored["receipt:exchange-1"] ~= nil)
assert(trade.recover(tradeId).ok and profiles[1].account.coin == 17)
