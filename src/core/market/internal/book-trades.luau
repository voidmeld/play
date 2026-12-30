--!strict
--!native

local BookState = require("./book-state")
local Ranking = require("./book-ranking")
local Read = require("../../internal/read")
local Value = require("../../../kernel/value")

type Listing = BookState.Listing
type Receipt = BookState.Receipt
type Turn = BookState.Turn

local demand = BookState.demand

local Trades = {}

local function issue(turn: Turn, receipt: Receipt)
	BookState.add(turn, receipt)
	table.insert(turn.issued, receipt)
end

local function returned(turn: Turn, listing: Listing, opId: string, ownerCharacterId: string?): Receipt
	return {
		receiptId = "return:" .. listing.listingId,
		itemId = listing.itemId,
		ownerId = listing.sellerId,
		ownerCharacterId = ownerCharacterId,
		kind = "return",
		opId = opId,
		coin = 0,
		goods = listing.count,
		issuedAtSec = turn.nowSec,
	}
end

local function whole(turn: Turn, name: string, maximum: number): number
	return turn.need(Value.whole(turn.raw[name], 1, maximum), "command_invalid")
end

local function tradedItem(turn: Turn): string?
	local config, materialId = turn.config, turn.state.materialId
	local itemId = Value.opaque(turn.raw.itemId, config.maxId)
	demand(turn, turn.raw.actorRealmId == turn.state.realmId, "realm_foreign")
	local categorized = string.sub(materialId, 1, #config.categoryPrefix) == config.categoryPrefix
	demand(turn, categorized == (turn.raw.itemId ~= nil) and categorized == (itemId ~= nil), "command_invalid")
	return itemId
end

function Trades.expire(turn: Turn)
	local state = turn.state
	local expired: { [Listing]: Listing | false } = {}
	for _, listing in state.listings do
		if listing.expiresAtSec <= turn.nowSec then
			expired[listing] = false
			BookState.add(turn, returned(turn, listing, listing.listingId, listing.sellerCharacterId))
		end
	end
	if next(expired) ~= nil then
		state.listings = Ranking.amend(state.listings, expired)
	end
end

function Trades.list(turn: Turn)
	local config, state = turn.config, turn.state
	local actorId = whole(turn, "actorId", config.maxTime)
	local count = whole(turn, "count", config.maxCount)
	local unitPrice = whole(turn, "unitPrice", config.maxPrice)
	local itemId = tradedItem(turn)
	demand(turn, #state.listings < config.maxListings, "book_full")
	local unclaimed = 0
	for _, receipt in state.receipts do
		unclaimed += if receipt.ownerId == actorId then 1 else 0
	end
	demand(turn, unclaimed < config.maxReceiptsPerOwner, "receipts_unclaimed")
	local held = 0
	for _, listing in state.listings do
		held += if listing.sellerId == actorId then 1 else 0
	end
	demand(turn, held < config.maxListingsPerSeller, "seller_listing_cap")
	local listing: Listing = {
		listingId = turn.opId,
		itemId = itemId,
		sellerId = actorId,
		sellerCharacterId = turn.characterId,
		count = count,
		unitPrice = unitPrice,
		listedAtSec = turn.nowSec,
		expiresAtSec = turn.nowSec + config.listingTtlSec,
	}
	Value.freezeDeep(listing)
	state.listings = Ranking.insert(state.listings, listing)
	table.insert(turn.touched, listing)
end

function Trades.cancel(turn: Turn)
	local listings, raw = turn.state.listings, turn.raw
	local index = Read.indexOf(listings, function(listing: Listing): boolean
		return listing.listingId == raw.listingId
	end)
	local listing = listings[turn.need(index, "listing_closed")]
	local owner = listing.sellerCharacterId
	demand(turn, listing.sellerId == raw.actorId and (owner == nil or owner == turn.characterId), "listing_not_owned")
	turn.state.listings = Ranking.amend(listings, { [listing] = false })
	issue(turn, returned(turn, listing, turn.opId, owner or turn.characterId))
end

function Trades.feeFor(gross: number, feeBps: number): number
	return math.ceil(gross * feeBps / 10000)
end

function Trades.fill(turn: Turn)
	local config, state, opId = turn.config, turn.state, turn.opId
	local actorId = whole(turn, "actorId", config.maxTime)
	local quantity = whole(turn, "quantity", config.maxCount)
	local ceiling = whole(turn, "ceilingUnitPrice", config.maxPrice)
	local holdCoin = whole(turn, "holdCoin", config.maxCoin)
	local itemId = tradedItem(turn)
	local unclaimed: { [number]: number } = {}
	for _, receipt in state.receipts do
		unclaimed[receipt.ownerId] = (unclaimed[receipt.ownerId] or 0) + 1
	end
	demand(turn, (unclaimed[actorId] or 0) < config.maxReceiptsPerOwner, "receipts_unclaimed")
	local changes: { [Listing]: Listing | false } = {}
	local remaining, spent, sales = quantity, 0, 0
	for _, listing in Ranking.of(state.listings) do
		if remaining == 0 or listing.unitPrice > ceiling then
			break
		end
		local sellerId = listing.sellerId
		if
			sellerId == actorId
			or listing.itemId ~= itemId
			or (unclaimed[sellerId] or 0) >= config.maxReceiptsPerOwner
		then
			continue
		end
		local take, sold = math.min(remaining, listing.count), listing.sold or 0
		local gross = take * listing.unitPrice
		local burned = Trades.feeFor((sold + take) * listing.unitPrice, state.feeBps)
			- Trades.feeFor(sold * listing.unitPrice, state.feeBps)
		remaining -= take
		spent += gross
		sales += 1
		state.burnedCoin += burned
		changes[listing] = false
		if take < listing.count then
			local rest = table.clone(listing)
			rest.count, rest.sold = listing.count - take, sold + take
			Value.freezeDeep(rest)
			changes[listing] = rest
			table.insert(turn.touched, rest)
		end
		issue(turn, {
			receiptId = ("%s:proceeds:%d"):format(opId, sales),
			ownerId = sellerId,
			ownerCharacterId = listing.sellerCharacterId,
			kind = "proceeds",
			opId = opId,
			coin = gross - burned,
			goods = 0,
			issuedAtSec = turn.nowSec,
		})
	end
	demand(turn, remaining < quantity, "no_supply")
	demand(turn, spent <= holdCoin, "hold_insufficient")
	state.listings = Ranking.amend(state.listings, changes)
	issue(turn, {
		receiptId = opId .. ":purchase",
		itemId = itemId,
		ownerId = actorId,
		ownerCharacterId = turn.characterId,
		kind = "purchase",
		opId = opId,
		coin = spent,
		goods = quantity - remaining,
		issuedAtSec = turn.nowSec,
	})
end

return table.freeze(Trades)
