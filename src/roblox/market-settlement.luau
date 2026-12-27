--!strict

local Book = require("../core/market/book")
local Locker = require("../core/market/locker")
local Records = require("./social-records")
local Value = require("../kernel/value")
local Wallet = require("../core/market/wallet")

export type BookResult = Records.Settled<Book.State, Book.Receipt>
export type BookService = {
	read read: (string, string) -> BookResult,
	read apply: (string, string, unknown) -> BookResult,
}
export type LockerResult = Records.Settled<Locker.State, Book.Receipt>
export type LockerService = {
	read read: (string, number) -> LockerResult,
	read apply: (string, number, unknown) -> LockerResult,
}
export type WalletAccess = {
	read read: () -> Wallet.State?,
	read write: (Wallet.State) -> boolean,
	read room: ((string) -> number)?,
}
export type Dependencies = {
	book: BookService,
	wallet: WalletAccess,
	clock: () -> number,
	newOpId: () -> string,
	lockers: LockerService?,
	characterId: string?,
}
export type Outcome = { ok: boolean, reason: string?, opId: string?, pending: boolean }
export type Service = {
	read consign: (string, string, number, number, string?) -> Outcome,
	read buy: (string, string, number, number, string?) -> Outcome,
	read cancel: (string, string, string) -> Outcome,
	read claimAll: (string, string) -> Outcome,
	read claimEvery: (string, { string }) -> Outcome,
	read heal: () -> Outcome,
}
export type WalletOps = {
	read beginConsign: (unknown, unknown, unknown, unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read beginBuy: (unknown, unknown, unknown, unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read refund: (unknown, unknown) -> Wallet.Result,
	read settleConsign: (unknown, unknown) -> Wallet.Result,
	read claim: (unknown, unknown, unknown, unknown?) -> Wallet.Result,
	read heal: (unknown, unknown, unknown, unknown) -> Wallet.Result,
}
export type Relief = {
	read receipts: number,
	read owners: number,
	read unclaimed: number,
	read listings: number,
}
export type Config = {
	read wallet: WalletOps,
	read receiptsFor: (unknown, unknown, unknown?) -> { Book.Receipt }?,
	read healRetentionSec: number,
	read claimBatch: number?,
	read relief: Relief?,
}
export type Host = { read create: (Dependencies?) -> (Service?, string?) }
export type BookCore = {
	read emptyState: (unknown, unknown, unknown) -> Book.State?,
	read projectState: (unknown) -> Book.State?,
	read apply: (unknown, unknown, unknown) -> Book.Result,
}
export type LedgerDependencies = {
	read store: Records.Store,
	read keyFor: (string, string) -> string,
	read clock: () -> number,
}
export type LockerCore = {
	read emptyState: (unknown, unknown) -> Locker.State?,
	read projectState: (unknown) -> Locker.State?,
	read apply: (unknown, unknown) -> Locker.Result,
}
export type LockerDependencies = {
	read store: Records.Store,
	read keyFor: (string, number) -> string,
	read clock: () -> number,
}
type Subject = { realmId: string, materialId: string }
type LockerSubject = { realmId: string, ownerId: number }
type Row = Locker.Row
type Tally = { state: Wallet.State, credited: { Row }, bought: { Row }, changed: boolean }
type Stamp = ({ string }) -> BookResult | LockerResult
type Debt = { realmId: string, bookId: string, receiptIds: { string } }

local DEFAULT_CLAIM_BATCH = 32

local function configure(config: Config): Host
	config = table.freeze(table.clone(config))
	assert(Value.finite(config.healRetentionSec) and config.healRetentionSec > 0, "invalid market recovery retention")
	local relief = config.relief
	if relief ~= nil then
		for _, bound in { relief.receipts, relief.owners, relief.unclaimed, relief.listings } do
			assert(Value.whole(bound, 1, 9007199254740991) ~= nil, "invalid market relief")
		end
	end
	local claimBatch = config.claimBatch or DEFAULT_CLAIM_BATCH
	assert(Value.whole(claimBatch, 1, 9007199254740991) ~= nil, "invalid market claim batch")
	type Receipt = Book.Receipt
	type WalletResult = Wallet.Result
	local MarketWalletCore = config.wallet
	local MarketBookCore = { receiptsFor = config.receiptsFor }

	local MarketSettlement = {}

	local function outcome(ok: boolean, reason: string?, opId: string?, pending: boolean): Outcome
		return { ok = ok, reason = reason, opId = opId, pending = pending }
	end

	function MarketSettlement.create(raw: Dependencies?): (Service?, string?)
		if
			type(raw) ~= "table"
			or type((raw).book) ~= "table"
			or type((raw).wallet) ~= "table"
			or type(((raw).wallet).read) ~= "function"
			or type(((raw).wallet).write) ~= "function"
			or type((raw).clock) ~= "function"
			or type((raw).newOpId) ~= "function"
			or (raw.lockers ~= nil and type(raw.lockers) ~= "table")
			or (raw.characterId ~= nil and not Value.nonempty(raw.characterId))
		then
			return nil, "dependencies_invalid"
		end
		local deps = raw
		local busy = false
		local lockers = deps.lockers
		local characterId = deps.characterId
		local unreported: { [string]: { string } } = {}
		local owed: { [string]: Debt } = {}
		local lockerOwed: { [string]: boolean } = {}
		local lockerRows: { [string]: number } = {}
		local listedSince: { [string]: number } = {}
		local unsaved = false

		local function serially(body: () -> Outcome): Outcome
			if busy then
				return outcome(false, "market_busy", nil, false)
			end
			busy = true
			local ran, result = pcall(body)
			busy = false
			if not ran then
				error(result, 0)
			end
			return result
		end

		local function save(state: Wallet.State): boolean
			unsaved = not deps.wallet.write(state)
			return not unsaved
		end

		local function commitWallet(result: WalletResult): boolean
			return result.ok and (result.replayed or save(result.state))
		end

		local function confirmSaved(): string?
			if not unsaved then
				return nil
			end
			local state = deps.wallet.read()
			if state == nil then
				return "wallet_unavailable"
			end
			return if save(state) then nil else "wallet_not_durable"
		end

		local function keyOf(realmId: string, bookId: string): string
			return realmId .. "|" .. bookId
		end

		local function queueReports(realmId: string, bookId: string, settledOpIds: { string }): { string }
			local key = keyOf(realmId, bookId)
			local reports = table.clone(unreported[key] or {})
			table.move(settledOpIds, 1, #settledOpIds, #reports + 1, reports)
			unreported[key] = if #reports > 0 then reports else nil
			return reports
		end

		local function acknowledge(
			realmId: string,
			bookId: string,
			userId: number,
			receiptIds: { string },
			settledOpIds: { string }
		): BookResult
			local acked = deps.book.apply(realmId, bookId, {
				kind = "ack",
				opId = deps.newOpId(),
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
			local wallet = deps.wallet.read()
			if wallet == nil then
				return nil, {}
			end
			local known: { string } = {}
			local fresh: { Row } = {}
			for _, row in rows do
				if table.find(wallet.claimedOrder, row.receipt.receiptId) ~= nil then
					table.insert(known, row.receipt.receiptId)
				else
					table.insert(fresh, row)
				end
			end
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
				deps.book.apply(realmId, bookId, { kind = "clear", opId = deps.newOpId(), serials = serials })
			end
			return problem
		end

		local function shipOwn(realmId: string, bookId: string, userId: number, state: Book.State?): string?
			local own: { Book.Parcel } = {}
			for _, parcel in if state ~= nil and state.outbox ~= nil then state.outbox else {} do
				if parcel.ownerId == userId then
					table.insert(own, parcel)
				end
			end
			return if #own == 0 then nil else ship(realmId, bookId, own)
		end

		local function ownRows(state: Locker.State): { Row }
			local rows: { Row } = {}
			for _, row in state.rows do
				local owner = row.receipt.ownerCharacterId
				if characterId == nil or owner == nil or owner == characterId then
					table.insert(rows, row)
				end
			end
			return rows
		end

		local function openLocker(realmId: string, userId: number): ({ Row }?, string?)
			if lockers == nil then
				return {}, nil
			end
			local read = lockers.read(realmId, userId)
			local state = read.state
			if not read.ok or state == nil then
				return nil, read.reason or "locker_unavailable"
			end
			local rows = ownRows(state)
			lockerRows[realmId] = #rows
			listedSince[realmId] = 0
			return rows, nil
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
				lockerRows[realmId] = #ownRows(acked.state)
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
			local wallet = deps.wallet.read()
			if wallet == nil then
				return "wallet_unavailable"
			end
			local receiptIds: { string } = {}
			for _, receiptId in if debt ~= nil then debt.receiptIds else {} do
				if table.find(wallet.claimedOrder, receiptId) ~= nil then
					table.insert(receiptIds, receiptId)
				end
			end
			if #receiptIds == 0 then
				owed[key] = nil
				return nil
			end
			local acked = acknowledge(realmId, bookId, userId, receiptIds, settledOpIds)
			if not acked.ok then
				local reason = acked.reason
				return if type(reason) == "string" then reason else "book_unavailable"
			end
			local removed: { [string]: boolean } = {}
			for _, receipt in acked.receipts or {} do
				removed[receipt.receiptId] = true
			end
			local moved = false
			for _, receiptId in receiptIds do
				moved = moved or not removed[receiptId]
			end
			if moved and lockers ~= nil then
				local problem = shipOwn(realmId, bookId, userId, acked.state)
				if problem == nil then
					problem = settleLocker(realmId, userId)
				end
				if type(problem) == "string" then
					return problem
				end
			end
			owed[key] = nil
			return nil
		end

		local function owe(realmId: string, bookId: string, receiptIds: { string })
			local key = keyOf(realmId, bookId)
			local debt = owed[key]
			local ids: { string } = if debt ~= nil then table.clone(debt.receiptIds) else {}
			table.move(receiptIds, 1, #receiptIds, #ids + 1, ids)
			owed[key] = { realmId = realmId, bookId = bookId, receiptIds = ids }
		end

		local function releaseBook(
			realmId: string,
			bookId: string,
			userId: number,
			receiptIds: { string },
			settledOpIds: { string }
		): string?
			if #receiptIds == 0 then
				return nil
			end
			owe(realmId, bookId, receiptIds)
			return release(realmId, bookId, userId, settledOpIds)
		end

		local function settleOwed(userId: number): string?
			local undurable = confirmSaved()
			if undurable ~= nil then
				return undurable
			end
			for _, debt in table.clone(owed) do
				local problem = release(debt.realmId, debt.bookId, userId, {})
				if type(problem) == "string" then
					return problem
				end
			end
			for realmId in table.clone(lockerOwed) do
				local problem = settleLocker(realmId, userId)
				if type(problem) == "string" then
					return problem
				end
			end
			return nil
		end

		local function tally(rows: { Row }): Tally?
			local state = deps.wallet.read()
			if state == nil then
				return nil
			end
			local userId = state.userId
			local credited: { Row } = {}
			local bought: { Row } = {}
			local changed = false
			local rooms: { [string]: number } = {}
			for _, row in rows do
				local receipt = row.receipt
				local goodsId = receipt.itemId or row.bookId
				if rooms[goodsId] == nil then
					rooms[goodsId] = if deps.wallet.room ~= nil then deps.wallet.room(goodsId) else math.huge
				end
				local fits = receipt.goods <= rooms[goodsId] or table.find(state.claimedOrder, receipt.receiptId) ~= nil
				if receipt.ownerId == userId and fits then
					local claimed = MarketWalletCore.claim(state, receipt, goodsId, characterId)
					if claimed.ok then
						table.insert(credited, row)
						if not claimed.replayed then
							rooms[goodsId] -= receipt.goods
							state = claimed.state
							changed = true
							if receipt.kind == "purchase" then
								table.insert(bought, row)
							end
						end
					end
				end
			end
			return { state = state, credited = credited, bought = bought, changed = changed }
		end

		local function credit(rows: { Row }): (string?, { Row }, { Row })
			local counted = tally(rows)
			if counted == nil then
				return "wallet_unavailable", {}, {}
			end
			local undurable = counted.changed and not save(counted.state)
			return if undurable then "wallet_not_durable" else nil, counted.credited, counted.bought
		end

		local function bindRows(rows: { Row }, stamp: Stamp): ({ Row }?, string?)
			if characterId == nil then
				return rows, nil
			end
			local trial: { Row } = {}
			local unnamed: { [string]: boolean } = {}
			for _, row in rows do
				local receipt = row.receipt
				if receipt.ownerCharacterId == nil then
					local candidate: Receipt = table.clone(receipt)
					candidate.ownerCharacterId = characterId
					unnamed[receipt.receiptId] = true
					table.insert(trial, { bookId = row.bookId, receipt = candidate })
				else
					table.insert(trial, row)
				end
			end
			if next(unnamed) == nil then
				return rows, nil
			end
			local preview = tally(trial)
			if preview == nil then
				return nil, "wallet_unavailable"
			end
			local wanted: { string } = {}
			for _, row in preview.credited do
				if unnamed[row.receipt.receiptId] then
					table.insert(wanted, row.receipt.receiptId)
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

		local function claimBatchOf(
			batch: { Row },
			settle: ({ Row }, { Row }) -> string?,
			doubt: ({ Row }) -> ()
		): string?
			local problem, credited, bought = credit(batch)
			if problem == nil then
				return if #credited > 0 then settle(credited, bought) else nil
			end
			local known = split(credited)
			if #credited < 2 or known == nil or #known > 0 then
				doubt(credited)
				return problem
			end
			for _, row in batch do
				local refused = claimBatchOf({ row }, settle, doubt)
				if refused ~= nil then
					return refused
				end
			end
			return nil
		end

		local function claimRows(
			rows: { Row },
			stamp: Stamp,
			settle: ({ Row }, { Row }) -> string?,
			doubt: ({ Row }) -> ()
		): string?
			for first = 1, #rows, claimBatch do
				local batch: { Row } = {}
				for index = first, math.min(first + claimBatch - 1, #rows) do
					table.insert(batch, rows[index])
				end
				local payable, unbound = bindRows(batch, stamp)
				if payable == nil then
					return unbound
				end
				local problem = claimBatchOf(payable, settle, doubt)
				if type(problem) == "string" then
					return problem
				end
			end
			return nil
		end

		local function idsOf(rows: { Row }): { string }
			local ids: { string } = {}
			for _, row in rows do
				table.insert(ids, row.receipt.receiptId)
			end
			return ids
		end

		local function rowsOf(bookId: string, receipts: { Receipt }): { Row }
			local rows: { Row } = {}
			for _, receipt in receipts do
				table.insert(rows, { bookId = bookId, receipt = receipt })
			end
			return rows
		end

		local function claimFromBook(realmId: string, bookId: string, userId: number, rows: { Row }): string?
			return claimRows(rows, function(receiptIds: { string }): BookResult
				return deps.book.apply(realmId, bookId, {
					kind = "bind",
					opId = deps.newOpId(),
					actorId = userId,
					characterId = characterId,
					receiptIds = receiptIds,
				})
			end, function(credited: { Row }, bought: { Row }): string?
				local settledOpIds: { string } = {}
				for _, row in bought do
					table.insert(settledOpIds, row.receipt.opId)
				end
				return releaseBook(realmId, bookId, userId, idsOf(credited), settledOpIds)
			end, function(credited: { Row })
				owe(realmId, bookId, idsOf(credited))
			end)
		end

		local function claimFromLocker(realmId: string, userId: number, rows: { Row }, held: LockerService): string?
			return claimRows(rows, function(receiptIds: { string }): LockerResult
				return held.apply(realmId, userId, {
					kind = "bind",
					characterId = characterId,
					receiptIds = receiptIds,
				})
			end, function(credited: { Row }, bought: { Row }): string?
				for _, row in bought do
					queueReports(realmId, row.bookId, { row.receipt.opId })
				end
				return releaseLocker(realmId, userId, idsOf(credited))
			end, function(_credited: { Row })
				lockerOwed[realmId] = true
			end)
		end

		local function relieve(realmId: string, bookId: string, observed: Book.State?): boolean
			local activeRelief = relief
			if lockers == nil or activeRelief == nil or observed == nil then
				return false
			end
			local state = observed
			local eased = false
			if #state.receipts >= activeRelief.receipts then
				local spilled = deps.book.apply(
					realmId,
					bookId,
					{ kind = "spill", opId = deps.newOpId(), limit = activeRelief.owners }
				)
				if spilled.ok and spilled.state ~= nil then
					eased = #spilled.state.receipts < #state.receipts
					state = spilled.state
				end
			end
			if state.outbox ~= nil then
				ship(realmId, bookId, state.outbox)
			end
			return eased
		end

		local function trade(realmId: string, bookId: string, command: { [string]: unknown }): BookResult
			local applied = deps.book.apply(realmId, bookId, command)
			if applied.ok or applied.ambiguous or applied.reason ~= "book_saturated" or lockers == nil then
				return applied
			end
			local read = deps.book.read(realmId, bookId)
			return if read.ok and relieve(realmId, bookId, read.state)
				then deps.book.apply(realmId, bookId, command)
				else applied
		end

		local function current(realmId: string, bookId: string): (Book.State?, string?)
			local read = deps.book.read(realmId, bookId)
			if not read.ok then
				return nil, read.reason
			end
			local state = read.state
			if state == nil then
				return nil, "book_unavailable"
			end
			local nowSec = deps.clock()
			for _, listing in state.listings do
				if listing.expiresAtSec <= nowSec then
					local swept = deps.book.apply(realmId, bookId, { kind = "sweep", opId = deps.newOpId() })
					return if swept.ok and swept.state ~= nil then swept.state else state, nil
				end
			end
			return state, nil
		end

		local function resolve(opId: string, applied: BookResult): Outcome
			if applied.ok then
				return outcome(true, nil, opId, false)
			end
			if applied.ambiguous then
				return outcome(false, applied.reason, opId, true)
			end
			local wallet = deps.wallet.read()
			if wallet == nil then
				return outcome(false, "wallet_unavailable", opId, true)
			end
			local refunded = MarketWalletCore.refund(wallet, opId)
			if not commitWallet(refunded) then
				return outcome(false, "wallet_not_durable", opId, true)
			end
			return outcome(false, applied.reason, opId, false)
		end

		local function consign(
			realmId: string,
			materialId: string,
			count: number,
			unitPrice: number,
			itemId: string?
		): Outcome
			return serially(function(): Outcome
				local wallet = deps.wallet.read()
				if wallet == nil then
					return outcome(false, "wallet_unavailable", nil, false)
				end
				if lockers ~= nil and relief ~= nil then
					if lockerRows[realmId] == nil or (listedSince[realmId] or 0) >= relief.listings then
						if openLocker(realmId, wallet.userId) == nil then
							return outcome(false, "market_settling", nil, false)
						end
					end
					if (lockerRows[realmId] or 0) >= relief.unclaimed then
						return outcome(false, "receipts_unclaimed", nil, false)
					end
					listedSince[realmId] = (listedSince[realmId] or 0) + 1
				end
				local opId = deps.newOpId()
				local begun = MarketWalletCore.beginConsign(
					wallet,
					opId,
					realmId,
					if itemId ~= nil then itemId else materialId,
					count,
					deps.clock(),
					if itemId ~= nil then materialId else nil
				)
				if not commitWallet(begun) then
					return outcome(false, begun.reason or "wallet_not_durable", opId, false)
				end
				local applied = trade(realmId, materialId, {
					kind = "list",
					opId = opId,
					actorId = wallet.userId,
					characterId = characterId,
					actorRealmId = realmId,
					count = count,
					unitPrice = unitPrice,
					itemId = itemId,
				})
				if applied.ok then
					local held = deps.wallet.read()
					if held == nil then
						return outcome(false, "wallet_unavailable", opId, true)
					end
					local settled = MarketWalletCore.settleConsign(held, opId)
					if not commitWallet(settled) then
						return outcome(false, "wallet_not_durable", opId, true)
					end
					if not settled.replayed then
						acknowledge(realmId, materialId, held.userId, {}, { opId })
					end
				end
				local resolved = resolve(opId, applied)
				pcall(relieve, realmId, materialId, applied.state)
				return resolved
			end)
		end

		local function buy(
			realmId: string,
			materialId: string,
			quantity: number,
			ceilingUnitPrice: number,
			itemId: string?
		): Outcome
			return serially(function(): Outcome
				local wallet = deps.wallet.read()
				if wallet == nil then
					return outcome(false, "wallet_unavailable", nil, false)
				end
				if settleOwed(wallet.userId) ~= nil then
					return outcome(false, "market_settling", nil, false)
				end
				wallet = deps.wallet.read()
				if wallet == nil then
					return outcome(false, "wallet_unavailable", nil, false)
				end
				local opId = deps.newOpId()
				local hold = quantity * ceilingUnitPrice
				local begun = MarketWalletCore.beginBuy(
					wallet,
					opId,
					realmId,
					if itemId ~= nil then itemId else materialId,
					hold,
					deps.clock(),
					if itemId ~= nil then materialId else nil
				)
				if not commitWallet(begun) then
					return outcome(false, begun.reason or "wallet_not_durable", opId, false)
				end
				local applied = trade(realmId, materialId, {
					kind = "fill",
					opId = opId,
					actorId = wallet.userId,
					characterId = characterId,
					actorRealmId = realmId,
					quantity = quantity,
					ceilingUnitPrice = ceilingUnitPrice,
					holdCoin = hold,
					itemId = itemId,
				})
				local resolved = resolve(opId, applied)
				if applied.ok then
					local rows = rowsOf(materialId, applied.receipts or {})
					local problem = claimFromBook(realmId, materialId, wallet.userId, rows)
					pcall(relieve, realmId, materialId, applied.state)
					if problem ~= nil then
						return outcome(false, problem, opId, true)
					end
				end
				return resolved
			end)
		end

		local function cancel(realmId: string, materialId: string, listingId: string): Outcome
			return serially(function(): Outcome
				local wallet = deps.wallet.read()
				if wallet == nil then
					return outcome(false, "wallet_unavailable", nil, false)
				end
				if settleOwed(wallet.userId) ~= nil then
					return outcome(false, "market_settling", nil, false)
				end
				local opId = deps.newOpId()
				local applied = trade(realmId, materialId, {
					kind = "cancel",
					opId = opId,
					actorId = wallet.userId,
					characterId = characterId,
					listingId = listingId,
				})
				if not applied.ok then
					return outcome(false, applied.reason, opId, applied.ambiguous)
				end
				local rows = rowsOf(materialId, applied.receipts or {})
				local problem = claimFromBook(realmId, materialId, wallet.userId, rows)
				pcall(relieve, realmId, materialId, applied.state)
				return outcome(problem == nil, problem, opId, problem ~= nil)
			end)
		end

		local function claimEvery(realmId: string, bookIds: { string }): Outcome
			return serially(function(): Outcome
				local wallet = deps.wallet.read()
				if wallet == nil then
					return outcome(false, "wallet_unavailable", nil, true)
				end
				local userId = wallet.userId
				local problem = settleOwed(userId)
				local waiting: { { bookId: string, rows: { Row } } } = {}
				for _, bookId in bookIds do
					if problem ~= nil then
						break
					end
					local state, reason = current(realmId, bookId)
					if state == nil then
						return outcome(false, reason or "book_unavailable", nil, true)
					end
					problem = shipOwn(realmId, bookId, userId, state)
					local known, fresh =
						split(rowsOf(bookId, MarketBookCore.receiptsFor(state, userId, characterId) or {}))
					if known == nil then
						problem = problem or "wallet_unavailable"
					elseif problem == nil then
						problem = releaseBook(realmId, bookId, userId, known, {})
						table.insert(waiting, { bookId = bookId, rows = fresh })
					end
				end
				local held: { Row } = {}
				if problem == nil then
					problem, held = settleLocker(realmId, userId)
				end
				for _, entry in waiting do
					if problem == nil then
						problem = claimFromBook(realmId, entry.bookId, userId, entry.rows)
					end
				end
				if problem == nil and #held > 0 and lockers ~= nil then
					problem, held = settleLocker(realmId, userId)
					problem = problem or claimFromLocker(realmId, userId, held, lockers)
				end
				return outcome(problem == nil, problem, nil, problem ~= nil)
			end)
		end

		local function claimAll(realmId: string, materialId: string): Outcome
			return claimEvery(realmId, { materialId })
		end

		local function heal(): Outcome
			return serially(function(): Outcome
				local wallet = deps.wallet.read()
				if wallet == nil then
					return outcome(false, "wallet_unavailable", nil, true)
				end
				local problem: string? = nil
				for opId, pending in wallet.pending do
					if deps.clock() - pending.startedAtSec >= config.healRetentionSec then
						continue
					end
					local fenced = deps.book.apply(
						pending.realmId,
						pending.bookId or pending.materialId,
						{ kind = "void", opId = opId }
					)
					if not fenced.ok or (fenced.fence ~= "known" and fenced.fence ~= "voided") then
						problem = fenced.reason or "fence_unconfirmed"
						continue
					end
					local current = deps.wallet.read()
					if current == nil then
						return outcome(false, "wallet_unavailable", opId, true)
					end
					local healed = MarketWalletCore.heal(current, opId, fenced.fence == "known", deps.clock())
					if not commitWallet(healed) then
						problem = healed.reason or "wallet_not_durable"
					elseif fenced.fence == "known" and pending.kind == "consign" and not healed.replayed then
						acknowledge(pending.realmId, pending.bookId or pending.materialId, current.userId, {}, { opId })
					end
				end
				return outcome(problem == nil, problem, nil, problem ~= nil)
			end)
		end

		return table.freeze({
			consign = consign,
			buy = buy,
			cancel = cancel,
			claimAll = claimAll,
			claimEvery = claimEvery,
			heal = heal,
		}),
			nil
	end

	return table.freeze(MarketSettlement)
end

local function bookLedger(core: BookCore, deps: LedgerDependencies): (BookService?, string?)
	if type(deps) ~= "table" or type(deps.keyFor) ~= "function" then
		return nil, "dependencies_invalid"
	end
	local ledger, reason = Records.ledger({
		store = deps.store,
		keyFor = function(subject: Subject): string
			return deps.keyFor(subject.realmId, subject.materialId)
		end,
		clock = deps.clock,
		core = {
			empty = function(subject: Subject): Book.State?
				return core.emptyState(subject.realmId, subject.materialId, nil)
			end,
			project = core.projectState,
			apply = function(state: Book.State, command: unknown, now: number): Book.Result
				return core.apply(state, command, now)
			end,
			invalid = "book_invalid",
		},
	})
	if ledger == nil then
		return nil, reason
	end
	local service: BookService = {
		read = function(realmId: string, materialId: string): BookResult
			return ledger.read({ realmId = realmId, materialId = materialId })
		end,
		apply = function(realmId: string, materialId: string, command: unknown): BookResult
			return ledger.apply({ realmId = realmId, materialId = materialId }, command)
		end,
	}
	return table.freeze(service), nil
end

local function lockerLedger(core: LockerCore, deps: LockerDependencies): (LockerService?, string?)
	if type(deps) ~= "table" or type(deps.keyFor) ~= "function" then
		return nil, "dependencies_invalid"
	end
	local ledger, reason = Records.ledger({
		store = deps.store,
		keyFor = function(subject: LockerSubject): string
			return deps.keyFor(subject.realmId, subject.ownerId)
		end,
		clock = deps.clock,
		core = {
			empty = function(subject: LockerSubject): Locker.State?
				return core.emptyState(subject.realmId, subject.ownerId)
			end,
			project = core.projectState,
			apply = function(state: Locker.State, command: unknown, _now: number): Locker.Result
				return core.apply(state, command)
			end,
			invalid = "locker_invalid",
		},
	})
	if ledger == nil then
		return nil, reason
	end
	local service: LockerService = {
		read = function(realmId: string, ownerId: number): LockerResult
			return ledger.read({ realmId = realmId, ownerId = ownerId })
		end,
		apply = function(realmId: string, ownerId: number, command: unknown): LockerResult
			return ledger.apply({ realmId = realmId, ownerId = ownerId }, command)
		end,
	}
	return table.freeze(service), nil
end

return table.freeze({ configure = configure, bookLedger = bookLedger, lockerLedger = lockerLedger })
