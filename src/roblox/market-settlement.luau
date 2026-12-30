--!strict

local Book = require("../core/market/book")
local Claims = require("./internal/market-claims")
local Economy = require("./internal/economy-host")
local Ledger = require("./internal/market-ledger")
local Locker = require("../core/market/locker")
local Records = require("./social-records")
local Transfer = require("./profile-transfer")
local Types = require("./internal/market-settlement-types")
local Value = require("../kernel/value")
local Wallet = require("../core/market/wallet")

export type BookResult = Records.Settled<Book.State, Book.Receipt>
export type BookService = Types.BookService
export type LockerResult = Records.Settled<Locker.State, Book.Receipt>
export type LockerService = Types.LockerService
export type WalletAccess = Types.WalletAccess
export type Dependencies = Types.Dependencies
export type Outcome = Types.Outcome
export type Service = Types.Service
export type WalletOps = Types.WalletOps
export type Relief = Types.Relief
export type Config = Types.Config
export type Host = Types.Host
export type BookCore = Types.BookCore
export type LedgerDependencies = Types.LedgerDependencies
export type LockerCore = Types.LockerCore
export type LockerDependencies = Types.LockerDependencies

type Consign = (string, string, number, number, string?) -> Outcome

local function configure(config: Config): Host
	config = table.freeze(table.clone(config))
	assert(Value.finite(config.healRetentionSec) and config.healRetentionSec > 0, "invalid market recovery retention")
	local relief = config.relief
	if relief ~= nil then
		Economy.bounds("invalid market relief", relief.receipts, relief.owners, relief.unclaimed, relief.listings)
	end
	local claimBatch = config.claimBatch or 32
	assert(Value.whole(claimBatch, 1, 9007199254740991) ~= nil, "invalid market claim batch")
	local MarketWalletCore = config.wallet

	local MarketSettlement = {}

	local function outcome(ok: boolean, reason: string?, opId: string?, pending: boolean): Outcome
		return { ok = ok, reason = reason, opId = opId, pending = pending }
	end

	function MarketSettlement.create(raw: Dependencies?): (Service?, string?)
		if
			type(raw) ~= "table"
			or type(raw.book) ~= "table"
			or type(raw.wallet) ~= "table"
			or type(raw.wallet.read) ~= "function"
			or type(raw.wallet.write) ~= "function"
			or type(raw.clock) ~= "function"
			or type(raw.newOpId) ~= "function"
			or (raw.lockers ~= nil and type(raw.lockers) ~= "table")
			or (raw.characterId ~= nil and not Value.nonempty(raw.characterId))
		then
			return nil, "dependencies_invalid"
		end
		local deps = raw
		local busy: { [string]: boolean } = {}
		local lockers, characterId = deps.lockers, deps.characterId
		local claims = Claims.open(deps, MarketWalletCore.claim, claimBatch)
		local debts = claims.debts

		local function withWallet(pending: boolean, body: (Wallet.State) -> Outcome): Outcome
			return Transfer.exclusive(busy, "market", outcome(false, "market_busy", nil, false), function(): Outcome
				local wallet = deps.wallet.read()
				return if wallet == nil then outcome(false, "wallet_unavailable", nil, pending) else body(wallet)
			end)
		end

		local function commitWallet(result: Wallet.Result): boolean
			return result.ok and (result.replayed or debts.save(result.state))
		end

		local function relieve(realmId: string, bookId: string, observed: Book.State?): boolean
			local activeRelief = relief
			if lockers == nil or activeRelief == nil or observed == nil then
				return false
			end
			local state, eased = observed, false
			if #state.receipts >= activeRelief.receipts then
				local command = { kind = "spill", opId = deps.newOpId(), limit = activeRelief.owners }
				local spilled = deps.book.apply(realmId, bookId, command)
				if spilled.ok and spilled.state ~= nil then
					eased = #spilled.state.receipts < #state.receipts
					state = spilled.state
				end
			end
			if state.outbox ~= nil then
				debts.ship(realmId, bookId, state.outbox)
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
			local state = read.state
			if not read.ok or state == nil then
				return nil, if read.ok then "book_unavailable" else read.reason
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

		local function enter(
			wallet: Wallet.State,
			start: typeof(MarketWalletCore.beginBuy),
			realmId: string,
			bookId: string,
			amount: number,
			itemId: string?,
			terms: { [string]: unknown }
		): (string, Outcome, BookResult?)
			local opId = deps.newOpId()
			local held, bound = itemId or bookId, if itemId ~= nil then bookId else nil
			local begun = start(wallet, opId, realmId, held, amount, deps.clock(), bound)
			if not commitWallet(begun) then
				return opId, outcome(false, begun.reason or "wallet_not_durable", opId, false), nil
			end
			terms.opId, terms.actorId, terms.characterId = opId, wallet.userId, characterId
			terms.actorRealmId, terms.itemId = realmId, itemId
			local applied = trade(realmId, bookId, terms)
			return opId, resolve(opId, applied), applied
		end

		local function collect(realmId: string, bookId: string, userId: number, applied: BookResult): string?
			local problem = claims.fromBook(realmId, bookId, userId, Claims.rowsOf(bookId, applied.receipts))
			pcall(relieve, realmId, bookId, applied.state)
			return problem
		end

		local consign: Consign = function(realmId, materialId, count, unitPrice, itemId): Outcome
			return withWallet(false, function(wallet): Outcome
				local crowded = debts.admitListing(realmId, wallet.userId, relief)
				if crowded ~= nil then
					return outcome(false, crowded, nil, false)
				end
				local start, terms =
					MarketWalletCore.beginConsign, { kind = "list", count = count, unitPrice = unitPrice }
				local opId, resolved, applied = enter(wallet, start, realmId, materialId, count, itemId, terms)
				if applied == nil then
					return resolved
				end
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
						debts.acknowledge(realmId, materialId, held.userId, {}, { opId })
					end
				end
				pcall(relieve, realmId, materialId, applied.state)
				return resolved
			end)
		end

		local buy: Consign = function(realmId, materialId, quantity, ceilingUnitPrice, itemId): Outcome
			return withWallet(false, function(wallet): Outcome
				if debts.settleOwed(wallet.userId) ~= nil then
					return outcome(false, "market_settling", nil, false)
				end
				local held = deps.wallet.read()
				if held == nil then
					return outcome(false, "wallet_unavailable", nil, false)
				end
				local hold = quantity * ceilingUnitPrice
				local opId, resolved, applied =
					enter(held, MarketWalletCore.beginBuy, realmId, materialId, hold, itemId, {
						kind = "fill",
						quantity = quantity,
						ceilingUnitPrice = ceilingUnitPrice,
						holdCoin = hold,
					})
				if applied ~= nil and applied.ok then
					local problem = collect(realmId, materialId, held.userId, applied)
					if problem ~= nil then
						return outcome(false, problem, opId, true)
					end
				end
				return resolved
			end)
		end

		local function cancel(realmId: string, materialId: string, listingId: string): Outcome
			return withWallet(false, function(wallet): Outcome
				if debts.settleOwed(wallet.userId) ~= nil then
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
				local problem = collect(realmId, materialId, wallet.userId, applied)
				return outcome(problem == nil, problem, opId, problem ~= nil)
			end)
		end

		local function claimEvery(realmId: string, bookIds: { string }): Outcome
			return withWallet(true, function(wallet): Outcome
				local userId = wallet.userId
				local problem = debts.settleOwed(userId)
				local waiting: { { bookId: string, rows: { Locker.Row } } } = {}
				for _, bookId in bookIds do
					if problem ~= nil then
						break
					end
					local state, reason = current(realmId, bookId)
					if state == nil then
						return outcome(false, reason or "book_unavailable", nil, true)
					end
					problem = debts.shipOwn(realmId, bookId, userId, state)
					local known, fresh =
						debts.split(Claims.rowsOf(bookId, config.receiptsFor(state, userId, characterId)))
					if known == nil then
						problem = problem or "wallet_unavailable"
					elseif problem == nil then
						problem = debts.releaseBook(realmId, bookId, userId, known, {})
						table.insert(waiting, { bookId = bookId, rows = fresh })
					end
				end
				local held: { Locker.Row } = {}
				if problem == nil then
					problem, held = debts.settleLocker(realmId, userId)
				end
				for _, entry in waiting do
					if problem == nil then
						problem = claims.fromBook(realmId, entry.bookId, userId, entry.rows)
					end
				end
				if problem == nil and #held > 0 and lockers ~= nil then
					problem = claims.fromLocker(realmId, userId)
				end
				return outcome(problem == nil, problem, nil, problem ~= nil)
			end)
		end

		local function heal(): Outcome
			return withWallet(true, function(wallet): Outcome
				local problem: string? = nil
				for opId, pending in wallet.pending do
					if deps.clock() - pending.startedAtSec >= config.healRetentionSec then
						continue
					end
					local bookId = pending.bookId or pending.materialId
					local fenced = deps.book.apply(pending.realmId, bookId, { kind = "void", opId = opId })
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
						debts.acknowledge(
							pending.realmId,
							pending.bookId or pending.materialId,
							current.userId,
							{},
							{ opId }
						)
					end
				end
				return outcome(problem == nil, problem, nil, problem ~= nil)
			end)
		end

		return table.freeze({
			consign = consign,
			buy = buy,
			cancel = cancel,
			claimAll = function(realmId: string, materialId: string): Outcome
				return claimEvery(realmId, { materialId })
			end,
			claimEvery = claimEvery,
			heal = heal,
		}),
			nil
	end

	return table.freeze(MarketSettlement)
end

local function bookLedger(core: BookCore, deps: LedgerDependencies): (BookService?, string?)
	return Ledger(deps, {
		empty = function(realmId: string, materialId: string): Book.State?
			return core.emptyState(realmId, materialId, nil)
		end,
		project = core.projectState,
		apply = core.apply,
		invalid = "book_invalid",
	})
end

local function lockerLedger(core: LockerCore, deps: LockerDependencies): (LockerService?, string?)
	return Ledger(deps, {
		empty = core.emptyState,
		project = core.projectState,
		apply = function(state: Locker.State, command: unknown, _now: number): Locker.Result
			return core.apply(state, command)
		end,
		invalid = "locker_invalid",
	})
end

return table.freeze({ configure = configure, bookLedger = bookLedger, lockerLedger = lockerLedger })
