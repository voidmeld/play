--!strict

local Economy = require("./economy-host")
local Exchange = require("../../core/trade/exchange")
local Read = require("../../core/internal/read")
local ReceiptTypes = require("../../core/trade/receipt")
local Transfer = require("../profile-transfer")
local Value = require("../../kernel/value")

type Offer = Exchange.Offer
type Pointers = { [string]: ReceiptTypes.Pointer }
export type Context = Transfer.Identity
export type Subject = { read UserId: number }
export type Location = { read x: number, read y: number, read z: number }
export type Account = {
	coin: number,
	inventory: { [string]: number },
	pending: { [string]: ReceiptTypes.Pointer }?,
}
export type ReceiptOutcome = { read ok: boolean, read value: unknown, read reason: string? }
export type Dependencies<P, Surface> = {
	read profiles: Surface,
	read receipts: {
		read getOutcome: (string) -> ReceiptOutcome,
		read updateOutcome: (string, (ReceiptTypes.Projected?) -> ReceiptTypes.Projected?) -> ReceiptOutcome,
	},
	read contextFor: (number) -> Context?,
	read playerFor: (number) -> Subject?,
	read positionFor: (number) -> Location?,
	read allowed: (number) -> boolean,
	read tradeable: (number, P, string, number) -> boolean,
	read newId: () -> string,
	read clock: () -> number,
	read identity: ((Subject) -> unknown)?,
	read schedule: ((number, () -> ()) -> ())?,
}
export type ExchangeOps = {
	read offer: (unknown) -> Exchange.Offer?,
	read empty: (string, number, number) -> Exchange.State?,
	read step: (Exchange.State, number, unknown) -> (Exchange.State?, string?),
	read settled: (Exchange.State) -> Exchange.State?,
}
export type ReceiptOps = {
	read project: (unknown) -> ReceiptTypes.Projected?,
	read wire: (unknown) -> ReceiptTypes.Wire?,
}
export type Effect<P> = (P) -> (P?, string?)
export type Config<P, Surface> = {
	read exchange: ExchangeOps,
	read receipts: ReceiptOps,
	read account: (P) -> Account,
	read withAccount: (P, Account) -> P,
	read capacity: (P) -> number,
	read entries: ({ [string]: number }) -> number,
	read unboundCount: (P, string) -> number,
	read related: (P, P) -> boolean,
	read recorded: (P, string) -> boolean,
	read profileFor: (Surface, (number) -> Context?, number) -> (P?, Context?),
	read commit: (Surface, Context, string, Effect<P>) -> Transfer.Result,
	read receiptKey: (string) -> string,
	read transactionId: (string, string, number) -> string,
	read maxCoin: number,
	read maxUserId: number,
	read maxStack: number,
	read maxDistance: number,
	read idLimit: number,
	read maxRecoverySlots: number,
	read maxCompleted: number,
	read rateWindowSec: number,
	read rateLimit: number,
	read tradeTtlSec: number,
	read intentRemote: string?,
}

local sameSession = Transfer.sameSession

local function located(point: Location): boolean
	return type(point.x) == "number" and type(point.y) == "number" and type(point.z) == "number"
end

local function create<P, Surface>(config: Config<P, Surface>, deps: Dependencies<P, Surface>)
	local accountOf = config.account

	local function profileFor(userId: number): (P?, Context?)
		return config.profileFor(deps.profiles, deps.contextFor, userId)
	end

	local function held(inventory: { [string]: number }, itemId: string): number?
		return Value.whole(rawget(inventory, itemId) or 0, 0, config.maxStack)
	end

	local function funded(account: Account): boolean
		return Value.whole(account.coin, 0, config.maxCoin) ~= nil
	end

	local function pendingOf(profile: P?): Pointers
		local pending = if profile ~= nil then accountOf(profile).pending else nil
		return if type(pending) == "table" then pending else {}
	end

	local function withPending(profile: P, pointers: Pointers): P
		local account = table.clone(accountOf(profile))
		account.pending = pointers
		return config.withAccount(profile, account)
	end

	local function settled(target: P, source: P, tradeId: string): P
		local pointers = table.clone(accountOf(source).pending or {})
		pointers[tradeId] = nil
		return withPending(target, pointers)
	end

	local function moved(profile: P, coin: number, inventory: { [string]: number }): P
		local account = table.clone(accountOf(profile))
		account.coin += coin
		account.inventory = inventory
		return config.withAccount(profile, account)
	end

	local function debit(profile: P, offer: Offer): (P?, string?)
		local account = accountOf(profile)
		if type(account.inventory) ~= "table" or not funded(account) or account.coin < offer.coin then
			return nil, "coin_insufficient"
		end
		local inventory = table.clone(account.inventory)
		for _, stack in offer.items do
			local before = held(inventory, stack.itemId)
			if before == nil or before < stack.count or config.unboundCount(profile, stack.itemId) < stack.count then
				return nil, "goods_insufficient"
			end
			inventory[stack.itemId] = if before == stack.count then nil else before - stack.count
		end
		return moved(profile, -offer.coin, inventory), nil
	end

	local function credit(profile: P, offer: Offer): (P?, string?)
		local account = accountOf(profile)
		if type(account.inventory) ~= "table" or not funded(account) or account.coin + offer.coin > config.maxCoin then
			return nil, "coin_overflow"
		end
		local inventory = table.clone(account.inventory)
		local entries = Read.count(inventory)
		for _, stack in offer.items do
			local before = held(inventory, stack.itemId)
			if before == nil or before + stack.count > config.maxStack then
				return nil, "goods_overflow"
			end
			entries += if before == 0 then 1 else 0
			inventory[stack.itemId] = before + stack.count
		end
		if entries > config.maxRecoverySlots then
			return nil, "inventory_full"
		end
		return moved(profile, offer.coin, inventory), nil
	end

	local function hold(profile: P, offer: Offer, receipt: ReceiptTypes.Projected): (P?, string?)
		local pending, tradeId = accountOf(profile).pending, receipt.tradeId
		if pending ~= nil and type(pending) ~= "table" then
			return nil, "pending_trade_invalid"
		end
		local pointers = table.clone(pending or {})
		pointers[tradeId] = nil
		if next(pointers) ~= nil then
			return nil, "pending_trade"
		end
		local updated, reason = debit(profile, offer)
		if updated == nil then
			return nil, reason
		end
		pointers[tradeId] = { tradeId = tradeId, receipt = assert(config.receipts.wire(receipt)) }
		return withPending(updated, pointers), nil
	end

	local function roomy(profile: P, outgoing: Offer, incoming: Offer): boolean
		local inventory = accountOf(profile).inventory
		if type(inventory) ~= "table" then
			return false
		end
		local deltas: { [string]: number } = {}
		for _, stack in outgoing.items do
			deltas[stack.itemId] = (deltas[stack.itemId] or 0) - stack.count
		end
		for _, stack in incoming.items do
			deltas[stack.itemId] = (deltas[stack.itemId] or 0) + stack.count
		end
		local entries = 0
		for itemId, count in inventory do
			if type(itemId) ~= "string" or Value.whole(count, 1, config.maxStack) == nil then
				return false
			end
			entries += 1
		end
		for itemId, delta in deltas do
			local before = held(inventory, itemId)
			if before == nil or before + delta < 0 or before + delta > config.maxStack then
				return false
			end
			if before == 0 and delta > 0 then
				entries += 1
			elseif before > 0 and before + delta == 0 then
				entries -= 1
			end
		end
		return entries <= math.max(config.capacity(profile), config.entries(inventory))
	end

	local function present(firstId: number, secondId: number): boolean
		local first, second = deps.playerFor(firstId), deps.playerFor(secondId)
		local firstProfile, firstContext = profileFor(firstId)
		local secondProfile, secondContext = profileFor(secondId)
		if
			first == nil
			or second == nil
			or firstProfile == nil
			or secondProfile == nil
			or not config.related(firstProfile, secondProfile)
			or not deps.allowed(firstId)
			or not deps.allowed(secondId)
			or deps.playerFor(firstId) ~= first
			or deps.playerFor(secondId) ~= second
			or not sameSession(firstContext, deps.contextFor(firstId))
			or not sameSession(secondContext, deps.contextFor(secondId))
		then
			return false
		end
		firstProfile = profileFor(firstId)
		secondProfile = profileFor(secondId)
		local from, to = deps.positionFor(firstId), deps.positionFor(secondId)
		return firstProfile ~= nil
			and secondProfile ~= nil
			and config.related(firstProfile, secondProfile)
			and from ~= nil
			and to ~= nil
			and located(from)
			and located(to)
			and Economy.within(from, to, config.maxDistance)
	end

	local function inadmissible(state: Exchange.State): string?
		local firstId, secondId = state.players[1], state.players[2]
		if not present(firstId, secondId) then
			return "trade_unavailable"
		end
		for _, userId in state.players do
			local profile = profileFor(userId)
			if profile == nil then
				return "trade_unavailable"
			end
			local offer = state.offers[userId]
			local incoming = state.offers[if userId == firstId then secondId else firstId]
			if not roomy(profile, offer, incoming) then
				return "capacity_or_ownership"
			end
			local account = accountOf(profile)
			if
				not funded(account)
				or account.coin < offer.coin
				or account.coin - offer.coin + incoming.coin > config.maxCoin
			then
				return "coin_insufficient"
			end
			for _, stack in offer.items do
				if not deps.tradeable(userId, profile, stack.itemId, stack.count) then
					return "item_bound"
				end
			end
		end
		return nil
	end

	return {
		profileFor = profileFor,
		pendingOf = pendingOf,
		settled = settled,
		credit = credit,
		hold = hold,
		present = present,
		inadmissible = inadmissible,
	}
end

return table.freeze({ create = create })
