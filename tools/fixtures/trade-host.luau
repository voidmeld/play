--!strict

local Economy = require("./economy")
local Exchange = require("../../src/core/trade/exchange")
local Receipt = require("../../src/core/trade/receipt")
local Spec = require("./spec")
local Trade = require("../../src/roblox/trade")
local Transfer = require("../../src/roblox/profile-transfer")

export type Profile = { account: Trade.Account, recorded: { [string]: boolean }, group: string }
type Resolve = (number) -> Trade.Context?
export type Surface = {
	read profileOf: (Trade.Context) -> Profile?,
	read update: (Trade.Context, (Profile) -> Profile?) -> (),
	read save: (Trade.Context) -> boolean,
}
local CAPACITY = 8

local exchange = Exchange.exchange({
	maxItems = 8,
	maxCount = 9999,
	maxCoin = 1000000,
	maxUserId = 1000,
	maxRevision = 1000,
	idLimit = 64,
})
local receipts = Receipt.receipts({
	offer = exchange.offer,
	tradeIdLimit = 64,
	characterIdLimit = 64,
	maxUserId = 1000,
	maxRevision = 1000,
	maxTimestamp = 10000000000,
	maxPointers = 1,
})

local function profile(coin: number, inventory: { [string]: number }, group: string?): Profile
	return {
		account = { coin = coin, inventory = inventory, pending = {} },
		recorded = {},
		group = group or "alpha",
	}
end
local function commit(
	surface: Surface,
	context: Trade.Context,
	id: string,
	effect: Trade.Effect<Profile>
): Transfer.Result
	if surface.profileOf(context) == nil then
		return { ok = false, outcome = "rejected", reason = "session_replaced" }
	end
	local result: Transfer.Result = { ok = false, outcome = "rejected", reason = "no_profile" }
	surface.update(context, function(current: Profile): Profile?
		local recorded, installed: Profile? = table.clone(current.recorded), nil
		result = Economy.commit(recorded, id, current, effect, function(updated: Profile)
			installed = { account = updated.account, recorded = recorded, group = updated.group }
		end)
		return installed
	end)
	if result.outcome ~= "rejected" and not surface.save(context) then
		return { ok = false, outcome = "not_durable", reason = "save_failed" }
	end
	return result
end
local host = Trade.configure({
	exchange = exchange,
	receipts = receipts,
	account = function(current: Profile): Trade.Account
		return current.account
	end,
	withAccount = function(current: Profile, account: Trade.Account): Profile
		return { account = account, recorded = current.recorded, group = current.group }
	end,
	capacity = Spec.always(CAPACITY),
	entries = Spec.count,
	unboundCount = function(current: Profile, id: string): number
		return current.account.inventory[id] or 0
	end,
	related = function(first: Profile, second: Profile): boolean
		return first.group == second.group
	end,
	recorded = function(current: Profile, id: string): boolean
		return current.recorded[id] == true
	end,
	profileFor = function(surface: Surface, resolve: Resolve, id: number): (Profile?, Trade.Context?)
		local context = resolve(id)
		return if context ~= nil then surface.profileOf(context) else nil, context
	end,
	commit = commit,
	receiptKey = function(id: string): string
		return "trade:" .. id
	end,
	transactionId = function(id: string, phase: string, user: number): string
		return ("trade:%s:%s:%d"):format(id, phase, user)
	end,
	maxCoin = 1000000,
	maxUserId = 1000,
	maxStack = 9999,
	maxDistance = 12,
	idLimit = 64,
	maxRecoverySlots = 32,
	maxCompleted = 8,
	rateWindowSec = 1,
	rateLimit = 20,
	tradeTtlSec = 120,
})

return table.freeze({ host = host, receipts = receipts, profile = profile, CAPACITY = CAPACITY })
