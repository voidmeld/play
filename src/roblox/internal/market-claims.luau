--!strict

local Book = require("../../core/market/book")
local Debts = require("./market-debts")
local Locker = require("../../core/market/locker")
local Types = require("./market-settlement-types")
local Wallet = require("../../core/market/wallet")

type Receipt = Book.Receipt
type Row = Locker.Row
type Tally = { state: Wallet.State, credited: { Row }, bought: { Row }, changed: boolean }
type Stamp = ({ string }) -> Types.BookResult | Types.LockerResult
type Settle = ({ Row }, { Row }) -> string?
type Claim = (unknown, unknown, unknown, unknown?) -> Wallet.Result

local function idsOf(rows: { Row }): { string }
	local ids: { string } = {}
	for _, row in rows do
		table.insert(ids, row.receipt.receiptId)
	end
	return ids
end

local function rowsOf(bookId: string, receipts: { Receipt }?): { Row }
	local rows: { Row } = {}
	for _, receipt in receipts or {} do
		table.insert(rows, { bookId = bookId, receipt = receipt })
	end
	return rows
end

local function open(ports: Types.Dependencies, claim: Claim, claimBatch: number)
	local characterId = ports.characterId
	local debts = Debts.open(ports)

	local function tally(rows: { Row }): Tally?
		local state = ports.wallet.read()
		if state == nil then
			return nil
		end
		local out: Tally = { state = state, credited = {}, bought = {}, changed = false }
		local rooms: { [string]: number } = {}
		for _, row in rows do
			local receipt = row.receipt
			local goodsId = receipt.itemId or row.bookId
			if rooms[goodsId] == nil then
				rooms[goodsId] = if ports.wallet.room ~= nil then ports.wallet.room(goodsId) else math.huge
			end
			local fits = receipt.goods <= rooms[goodsId] or table.find(out.state.claimedOrder, receipt.receiptId) ~= nil
			if receipt.ownerId ~= state.userId or not fits then
				continue
			end
			local claimed = claim(out.state, receipt, goodsId, characterId)
			if not claimed.ok then
				continue
			end
			table.insert(out.credited, row)
			if not claimed.replayed then
				rooms[goodsId] -= receipt.goods
				out.state, out.changed = claimed.state, true
				if receipt.kind == "purchase" then
					table.insert(out.bought, row)
				end
			end
		end
		return out
	end

	local function bindRows(rows: { Row }, stamp: Stamp): ({ Row }?, string?)
		local trial: { Row } = {}
		local unnamed: { [string]: boolean } = {}
		for _, row in rows do
			local receipt = row.receipt
			if characterId ~= nil and receipt.ownerCharacterId == nil then
				receipt = table.clone(receipt)
				receipt.ownerCharacterId = characterId
				unnamed[receipt.receiptId] = true
			end
			table.insert(trial, { bookId = row.bookId, receipt = receipt })
		end
		if next(unnamed) == nil then
			return rows, nil
		end
		local preview = tally(trial)
		if preview == nil then
			return nil, "wallet_unavailable"
		end
		local wanted: { string } = {}
		for _, receiptId in idsOf(preview.credited) do
			if unnamed[receiptId] then
				table.insert(wanted, receiptId)
			end
		end
		local bound: { [string]: Receipt } = {}
		if #wanted > 0 then
			local stamped = stamp(wanted)
			if not stamped.ok then
				return nil, stamped.reason or "market_settling"
			end
			for _, receipt in stamped.receipts or {} do
				bound[receipt.receiptId] = receipt
			end
		end
		local payable: { Row } = {}
		for _, row in rows do
			local receipt = if unnamed[row.receipt.receiptId] then bound[row.receipt.receiptId] else row.receipt
			if receipt ~= nil then
				table.insert(payable, { bookId = row.bookId, receipt = receipt })
			end
		end
		return payable, nil
	end

	local function claimBatchOf(batch: { Row }, settle: Settle, doubt: ({ Row }) -> ()): string?
		local counted = tally(batch)
		local credited: { Row } = if counted ~= nil then counted.credited else {}
		if counted ~= nil and (not counted.changed or debts.save(counted.state)) then
			return if #credited > 0 then settle(credited, counted.bought) else nil
		end
		local known = debts.split(credited)
		if #credited < 2 or known == nil or #known > 0 then
			doubt(credited)
			return if counted == nil then "wallet_unavailable" else "wallet_not_durable"
		end
		for _, row in batch do
			local refused = claimBatchOf({ row }, settle, doubt)
			if refused ~= nil then
				return refused
			end
		end
		return nil
	end

	local function claimRows(rows: { Row }, stamp: Stamp, settle: Settle, doubt: ({ Row }) -> ()): string?
		for first = 1, #rows, claimBatch do
			local batch = table.move(rows, first, math.min(first + claimBatch - 1, #rows), 1, {})
			local payable, problem = bindRows(batch, stamp)
			if payable == nil then
				return problem
			end
			problem = claimBatchOf(payable, settle, doubt)
			if problem ~= nil then
				return problem
			end
		end
		return nil
	end

	local function fromBook(realmId: string, bookId: string, userId: number, rows: { Row }): string?
		return claimRows(rows, function(receiptIds: { string }): Types.BookResult
			return ports.book.apply(realmId, bookId, {
				kind = "bind",
				opId = ports.newOpId(),
				actorId = userId,
				characterId = characterId,
				receiptIds = receiptIds,
			})
		end, function(credited: { Row }, bought: { Row }): string?
			local settledOpIds: { string } = {}
			for _, row in bought do
				table.insert(settledOpIds, row.receipt.opId)
			end
			return debts.releaseBook(realmId, bookId, userId, idsOf(credited), settledOpIds)
		end, function(credited: { Row })
			debts.owe(realmId, bookId, idsOf(credited))
		end)
	end

	local function fromLocker(realmId: string, userId: number): string?
		local problem, rows = debts.settleLocker(realmId, userId)
		local lockers = ports.lockers
		if problem ~= nil or lockers == nil then
			return problem
		end
		return claimRows(rows, function(receiptIds: { string }): Types.LockerResult
			local command = { kind = "bind", characterId = characterId, receiptIds = receiptIds }
			return lockers.apply(realmId, userId, command)
		end, function(credited: { Row }, bought: { Row }): string?
			for _, row in bought do
				debts.queueReports(realmId, row.bookId, { row.receipt.opId })
			end
			return debts.releaseLocker(realmId, userId, idsOf(credited))
		end, function(_credited: { Row })
			debts.lockerOwed[realmId] = true
		end)
	end

	return { debts = debts, fromBook = fromBook, fromLocker = fromLocker }
end

return table.freeze({ open = open, rowsOf = rowsOf })
