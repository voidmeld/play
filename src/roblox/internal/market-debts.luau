--!strict

local Book = require("../../core/market/book")
local Locker = require("../../core/market/locker")
local Types = require("./market-settlement-types")
local Wallet = require("../../core/market/wallet")

type Row = Locker.Row
type Release<T> = (string, string, number, { string }, { string }) -> T
type Debt = { realmId: string, bookId: string, receiptIds: { string } }

local function filter<T>(rows: { T }, keep: (T) -> boolean): { T }
	local kept: { T } = {}
	for _, row in rows do
		if keep(row) then
			table.insert(kept, row)
		end
	end
	return kept
end

local function joined(first: { string }?, second: { string }): { string }
	local ids: { string } = table.clone(first or {})
	return table.move(second, 1, #second, #ids + 1, ids)
end

local function keyOf(realmId: string, bookId: string): string
	return realmId .. "|" .. bookId
end

local function open(ports: Types.Dependencies)
	local lockers, characterId = ports.lockers, ports.characterId
	local unreported: { [string]: { string } } = {}
	local owed: { [string]: Debt } = {}
	local lockerOwed: { [string]: boolean } = {}
	local lockerRows: { [string]: number } = {}
	local listedSince: { [string]: number } = {}
	local unsaved = false

	local function save(state: Wallet.State): boolean
		unsaved = not ports.wallet.write(state)
		return not unsaved
	end

	local function confirmSaved(): string?
		if not unsaved then
			return nil
		end
		local state = ports.wallet.read()
		if state == nil then
			return "wallet_unavailable"
		end
		return if save(state) then nil else "wallet_not_durable"
	end

	local function queueReports(realmId: string, bookId: string, settledOpIds: { string }): { string }
		local key = keyOf(realmId, bookId)
		local reports = joined(unreported[key], settledOpIds)
		unreported[key] = if #reports > 0 then reports else nil
		return reports
	end

	local acknowledge: Release<Types.BookResult> = function(realmId, bookId, userId, receiptIds, settledOpIds)
		local acked = ports.book.apply(realmId, bookId, {
			kind = "ack",
			opId = ports.newOpId(),
			actorId = userId,
			characterId = characterId,
			receiptIds = receiptIds,
			settledOpIds = queueReports(realmId, bookId, settledOpIds),
		})
		if acked.ok then
			unreported[keyOf(realmId, bookId)] = nil
		end
		return acked
	end

	local function split(rows: { Row }): ({ string }?, { Row })
		local wallet = ports.wallet.read()
		if wallet == nil then
			return nil, {}
		end
		local known: { string } = {}
		local fresh = filter(rows, function(row: Row): boolean
			local receiptId = row.receipt.receiptId
			local claimed = table.find(wallet.claimedOrder, receiptId) ~= nil
			if claimed then
				table.insert(known, receiptId)
			end
			return not claimed
		end)
		return known, fresh
	end

	local function ship(realmId: string, bookId: string, parcels: { Book.Parcel }): string?
		if lockers == nil then
			return "locker_unavailable"
		end
		local serials: { number } = {}
		local problem: string? = nil
		for _, parcel in parcels do
			local delivered = lockers.apply(realmId, parcel.ownerId, {
				kind = "deliver",
				bookId = bookId,
				serial = parcel.serial,
				receipts = parcel.receipts,
			})
			if delivered.ok then
				table.insert(serials, parcel.serial)
			else
				problem = delivered.reason or "locker_unavailable"
			end
		end
		if #serials > 0 then
			ports.book.apply(realmId, bookId, { kind = "clear", opId = ports.newOpId(), serials = serials })
		end
		return problem
	end

	local function shipOwn(realmId: string, bookId: string, userId: number, state: Book.State?): string?
		local outbox = if state ~= nil then state.outbox else nil
		local own = filter(outbox or {}, function(parcel: Book.Parcel): boolean
			return parcel.ownerId == userId
		end)
		return if #own == 0 then nil else ship(realmId, bookId, own)
	end

	local function ownRows(realmId: string, state: Locker.State): { Row }
		local rows = filter(state.rows, function(row: Row): boolean
			local owner = row.receipt.ownerCharacterId
			return characterId == nil or owner == nil or owner == characterId
		end)
		lockerRows[realmId] = #rows
		return rows
	end

	local function openLocker(realmId: string, userId: number): ({ Row }?, string?)
		if lockers == nil then
			return {}, nil
		end
		local read = lockers.read(realmId, userId)
		if not read.ok or read.state == nil then
			return nil, read.reason or "locker_unavailable"
		end
		listedSince[realmId] = 0
		return ownRows(realmId, read.state), nil
	end

	local function releaseLocker(realmId: string, userId: number, receiptIds: { string }): string?
		if lockers == nil then
			return nil
		end
		if #receiptIds > 0 then
			lockerOwed[realmId] = true
			local acked = lockers.apply(realmId, userId, {
				kind = "ack",
				characterId = characterId,
				receiptIds = receiptIds,
			})
			if not acked.ok or acked.state == nil then
				return acked.reason or "locker_unavailable"
			end
			ownRows(realmId, acked.state)
		end
		lockerOwed[realmId] = nil
		return nil
	end

	local function settleLocker(realmId: string, userId: number): (string?, { Row })
		local rows, problem = openLocker(realmId, userId)
		if rows == nil then
			return problem or "locker_unavailable", {}
		end
		local known, fresh = split(rows)
		if known == nil then
			return "wallet_unavailable", {}
		end
		local refused = if #known > 0 then confirmSaved() else nil
		refused = refused or releaseLocker(realmId, userId, known)
		return refused, if refused == nil then fresh else {}
	end

	local function release(realmId: string, bookId: string, userId: number, settledOpIds: { string }): string?
		local key = keyOf(realmId, bookId)
		local debt = owed[key]
		local undurable = confirmSaved()
		if undurable ~= nil then
			return undurable
		end
		local wallet = ports.wallet.read()
		if wallet == nil then
			return "wallet_unavailable"
		end
		local receiptIds = filter(if debt ~= nil then debt.receiptIds else {}, function(receiptId: string): boolean
			return table.find(wallet.claimedOrder, receiptId) ~= nil
		end)
		if #receiptIds > 0 then
			local acked = acknowledge(realmId, bookId, userId, receiptIds, settledOpIds)
			if not acked.ok then
				return acked.reason or "book_unavailable"
			end
			local removed: { [string]: boolean } = {}
			for _, receipt in acked.receipts or {} do
				removed[receipt.receiptId] = true
			end
			local moved = filter(receiptIds, function(receiptId: string): boolean
				return not removed[receiptId]
			end)
			if #moved > 0 and lockers ~= nil then
				local problem = shipOwn(realmId, bookId, userId, acked.state) or settleLocker(realmId, userId)
				if problem ~= nil then
					return problem
				end
			end
		end
		owed[key] = nil
		return nil
	end

	local function owe(realmId: string, bookId: string, receiptIds: { string })
		local key = keyOf(realmId, bookId)
		local debt = owed[key]
		local held = if debt ~= nil then debt.receiptIds else nil
		owed[key] = { realmId = realmId, bookId = bookId, receiptIds = joined(held, receiptIds) }
	end

	local releaseBook: Release<string?> = function(realmId, bookId, userId, receiptIds, settledOpIds)
		if #receiptIds == 0 then
			return nil
		end
		owe(realmId, bookId, receiptIds)
		return release(realmId, bookId, userId, settledOpIds)
	end

	local function settleOwed(userId: number): string?
		local problem = confirmSaved()
		for _, debt in table.clone(owed) do
			problem = problem or release(debt.realmId, debt.bookId, userId, {})
		end
		for realmId in table.clone(lockerOwed) do
			problem = problem or settleLocker(realmId, userId)
		end
		return problem
	end

	local function admitListing(realmId: string, userId: number, relief: Types.Relief?): string?
		if lockers == nil or relief == nil then
			return nil
		end
		if lockerRows[realmId] == nil or (listedSince[realmId] or 0) >= relief.listings then
			if openLocker(realmId, userId) == nil then
				return "market_settling"
			end
		end
		if (lockerRows[realmId] or 0) >= relief.unclaimed then
			return "receipts_unclaimed"
		end
		listedSince[realmId] = (listedSince[realmId] or 0) + 1
		return nil
	end

	return {
		save = save,
		queueReports = queueReports,
		acknowledge = acknowledge,
		split = split,
		ship = ship,
		shipOwn = shipOwn,
		releaseLocker = releaseLocker,
		settleLocker = settleLocker,
		owe = owe,
		lockerOwed = lockerOwed,
		releaseBook = releaseBook,
		settleOwed = settleOwed,
		admitListing = admitListing,
	}
end

return table.freeze({ open = open })
