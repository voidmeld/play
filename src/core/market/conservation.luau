--!strict
--!native

local Book = require("./book")
local Locker = require("./locker")
local Value = require("../../kernel/value")
local Wallet = require("./wallet")

export type Totals = { coin: number, goods: { [string]: number } }
export type Audit = { ok: boolean, coin: number, goods: { [string]: number }, reason: string? }

export type Config = {
	projectBook: (unknown) -> Book.State?,
	projectWallet: (unknown) -> Wallet.State?,
	projectLocker: ((unknown) -> Locker.State?)?,
}

local Conservation = {}

local function projectAll<T>(values: Value.Raw, project: ((unknown) -> T?)?): { T }?
	local rows: { T } = {}
	for _, value in values do
		local row = if project ~= nil then project(value) else nil
		if row == nil then
			return nil
		end
		table.insert(rows, row)
	end
	return rows
end

local function claimedBy(wallets: { Wallet.State }): { [string]: boolean }
	local claimed: { [string]: boolean } = {}
	for _, wallet in wallets do
		for _, receiptId in wallet.claimedOrder do
			claimed[wallet.userId .. "|" .. receiptId] = true
		end
	end
	return claimed
end

function Conservation.conservation(config: Config)
	local Audit = {}

	function Audit.measure(walletValues: unknown, bookValues: unknown, lockerValues: unknown?): (Totals?, string?)
		local walletRows, bookRows = Value.raw(walletValues), Value.raw(bookValues)
		local lockerRows = if lockerValues == nil then {} else Value.raw(lockerValues)
		if walletRows == nil or bookRows == nil or lockerRows == nil then
			return nil, "input_invalid"
		end
		local wallets = projectAll(walletRows, config.projectWallet)
		if wallets == nil then
			return nil, "wallet_invalid"
		end
		local books = projectAll(bookRows, config.projectBook)
		if books == nil then
			return nil, "book_invalid"
		end
		local lockers = projectAll(lockerRows, config.projectLocker)
		if lockers == nil then
			return nil, "locker_invalid"
		end
		local delivered: { [string]: number } = {}
		for _, locker in lockers do
			for bookId, serial in locker.applied do
				delivered[locker.realmId .. "|" .. bookId .. "|" .. tostring(locker.ownerId)] = serial
			end
		end
		local claimed = claimedBy(wallets)
		local coin = 0
		local goods: { [string]: number } = {}
		local function addGoods(materialId: string, count: number)
			goods[materialId] = (goods[materialId] or 0) + count
		end
		local function bookKnows(realmId: string, materialId: string, opId: string): boolean
			for _, book in books do
				if book.materialId == materialId and book.realmId == realmId and book.operations[opId] ~= nil then
					return true
				end
			end
			return false
		end
		local function addReceipt(materialId: string, receipt: Book.Receipt)
			if claimed[receipt.ownerId .. "|" .. receipt.receiptId] then
				return
			end
			coin += if receipt.kind == "purchase" then -receipt.coin else receipt.coin
			addGoods(materialId, receipt.goods)
		end
		for _, wallet in wallets do
			coin += wallet.coin
			for materialId, count in wallet.goods do
				addGoods(materialId, count)
			end
			for opId, pending in wallet.pending do
				if pending.kind == "buy" then
					coin += pending.hold
				elseif not bookKnows(pending.realmId, pending.materialId, opId) then
					addGoods(pending.materialId, pending.count)
				end
			end
		end
		for _, book in books do
			coin += book.burnedCoin
			for _, listing in book.listings do
				addGoods(book.materialId, listing.count)
			end
			for _, receipt in book.receipts do
				addReceipt(book.materialId, receipt)
			end
			for _, parcel in book.outbox or {} do
				local key = book.realmId .. "|" .. book.materialId .. "|" .. tostring(parcel.ownerId)
				if parcel.serial > (delivered[key] or 0) then
					for _, receipt in parcel.receipts do
						addReceipt(book.materialId, receipt)
					end
				end
			end
		end
		for _, locker in lockers do
			for _, row in locker.rows do
				addReceipt(row.bookId, row.receipt)
			end
		end
		return { coin = coin, goods = goods }, nil
	end

	function Audit.audit(walletValues: unknown, bookValues: unknown, expected: Totals, lockerValues: unknown?): Audit
		local measured, reason = Audit.measure(walletValues, bookValues, lockerValues)
		if measured == nil then
			return { ok = false, coin = 0, goods = {}, reason = reason }
		end
		local coin, goods = measured.coin, measured.goods
		local problem: string? = if coin ~= expected.coin then "coin_unbalanced" else nil
		for _, side in { goods, expected.goods } do
			for materialId in side do
				if (goods[materialId] or 0) ~= (expected.goods[materialId] or 0) then
					problem = problem or "goods_unbalanced:" .. materialId
				end
			end
		end
		return { ok = problem == nil, coin = coin, goods = goods, reason = problem }
	end

	Audit.BOUNDARY = table.concat({
		"coin=wallet-coin+buy-holds-unclaimed-purchase-spend+unclaimed-proceeds+burned",
		"goods=wallet-goods+consigns-the-book-does-not-know+open-listings+unclaimed-returns+unclaimed-purchases",
		"a-receipt-counts-once:-in-the-book-until-its-owner-claims-it,-in-the-wallet-after",
		"a-spilled-receipt-counts-in-the-outbox-until-its-parcel-serial-is-applied-to-the-owner's-locker,-in-the-locker-after",
	}, ";")

	return table.freeze(Audit)
end

return table.freeze(Conservation)
