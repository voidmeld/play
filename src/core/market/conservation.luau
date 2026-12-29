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

local function claimedBy(wallets: { Wallet.State }): { [number]: { [string]: boolean } }
	local claimed: { [number]: { [string]: boolean } } = {}
	for _, wallet in wallets do
		claimed[wallet.userId] = claimed[wallet.userId] or {}
		for _, receiptId in wallet.claimedOrder do
			claimed[wallet.userId][receiptId] = true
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
		local wallets: { Wallet.State } = {}
		for _, value in walletRows do
			local wallet = config.projectWallet(value)
			if wallet == nil then
				return nil, "wallet_invalid"
			end
			table.insert(wallets, wallet)
		end
		local books: { Book.State } = {}
		local bookByMaterial: { [string]: { Book.State } } = {}
		for _, value in bookRows do
			local book = config.projectBook(value)
			if book == nil then
				return nil, "book_invalid"
			end
			table.insert(books, book)
			bookByMaterial[book.materialId] = bookByMaterial[book.materialId] or {}
			table.insert(bookByMaterial[book.materialId], book)
		end
		local lockers: { Locker.State } = {}
		local delivered: { [string]: number } = {}
		local projectLocker = config.projectLocker
		for _, value in lockerRows do
			local locker = if projectLocker ~= nil then projectLocker(value) else nil
			if locker == nil then
				return nil, "locker_invalid"
			end
			table.insert(lockers, locker)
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
			for _, book in bookByMaterial[materialId] or {} do
				if book.realmId == realmId and book.operations[opId] ~= nil then
					return true
				end
			end
			return false
		end
		local function addReceipt(materialId: string, receipt: Book.Receipt)
			local ownerClaims = claimed[receipt.ownerId]
			if ownerClaims ~= nil and ownerClaims[receipt.receiptId] == true then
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
		if coin ~= expected.coin then
			return { ok = false, coin = coin, goods = goods, reason = "coin_unbalanced" }
		end
		local materials: { [string]: boolean } = {}
		for _, side in { goods, expected.goods } do
			for materialId in side do
				materials[materialId] = true
			end
		end
		for materialId in materials do
			if (goods[materialId] or 0) ~= (expected.goods[materialId] or 0) then
				return { ok = false, coin = coin, goods = goods, reason = "goods_unbalanced:" .. materialId }
			end
		end
		return { ok = true, coin = coin, goods = goods, reason = nil }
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
