--!strict

local Books = require("../../core/market/book")
local SettlementHost = require("../market-settlement")
local Types = require("./market-types")

type Outcome = SettlementHost.Outcome
type Settlement = SettlementHost.Service

local function accepted(): Outcome
	return { ok = true, reason = nil, pending = false }
end

local function refused(reason: string?, pending: boolean?): Outcome
	return { ok = false, reason = reason, pending = pending == true }
end

local function open<R>(host: SettlementHost.Host, ports: Types.Dependencies<R>, bookIds: { string }, retrySec: number)
	local settlements: { [number]: Settlement } = {}
	local books: { [string]: Books.State } = {}
	local joined: { [number]: boolean } = {}
	local joinTriedAt: { [number]: number } = {}
	local characters: { [number]: string? } = {}

	local function reset(userId: number)
		settlements[userId] = nil
		joined[userId] = nil
		joinTriedAt[userId] = nil
	end

	local function characterOf(userId: number): (boolean, string?)
		local characterFor = ports.characterFor
		if characterFor == nil then
			return true, nil
		end
		local characterId = characterFor(userId)
		if characters[userId] ~= characterId then
			characters[userId] = characterId
			reset(userId)
		end
		return characterId ~= nil, characterId
	end

	local function settlementFor(userId: number): Settlement?
		local present, characterId = characterOf(userId)
		if not present or settlements[userId] ~= nil then
			return if present then settlements[userId] else nil
		end
		local wallet = ports.walletFor(userId)
		if wallet == nil or wallet.read() == nil then
			return nil
		end
		local settlement = host.create({
			book = ports.book,
			wallet = wallet,
			clock = ports.clock,
			newOpId = ports.newOpId,
			lockers = ports.lockers,
			characterId = characterId,
		})
		settlements[userId] = settlement
		return settlement
	end

	local function load(realmId: string, bookId: string)
		local read = ports.book.read(realmId, bookId)
		if read.ok and read.state ~= nil then
			books[realmId .. "|" .. bookId] = read.state
		end
	end

	local function reconcile(settlement: Settlement, realmId: string): string?
		local healed = settlement.heal()
		local claimed = settlement.claimEvery(realmId, bookIds)
		for _, bookId in bookIds do
			load(realmId, bookId)
		end
		if claimed.ok then
			return if healed.ok then nil else healed.reason
		end
		return claimed.reason
	end

	local function join(userId: number): Outcome
		if characterOf(userId) and joined[userId] then
			return accepted()
		end
		local triedAt = joinTriedAt[userId]
		if triedAt ~= nil and ports.clock() - triedAt < retrySec then
			return refused("market_settling", true)
		end
		local realmId = ports.realmFor(userId)
		local settlement = settlementFor(userId)
		if realmId == nil or settlement == nil then
			return refused("market_unavailable")
		end
		joinTriedAt[userId] = ports.clock()
		local problem = reconcile(settlement, realmId)
		if problem ~= nil or settlements[userId] ~= settlement then
			return refused(problem or "market_settling", true)
		end
		joined[userId] = true
		joinTriedAt[userId] = nil
		return accepted()
	end

	return {
		characterOf = characterOf,
		settlementFor = settlementFor,
		join = join,
		ready = function(userId: number): boolean
			return joined[userId] or join(userId).ok
		end,
		bookAt = function(realmId: string, bookId: string): Books.State?
			return books[realmId .. "|" .. bookId]
		end,
		settled = function(applied: Outcome, realmId: string, bookId: string): Outcome
			load(realmId, bookId)
			return { ok = applied.ok, reason = applied.reason, pending = applied.pending }
		end,
		refresh = function(userId: number): Outcome
			local realmId = ports.realmFor(userId)
			local settlement = settlementFor(userId)
			if realmId == nil or settlement == nil then
				return refused("market_unavailable")
			end
			local problem = reconcile(settlement, realmId)
			return { ok = problem == nil, reason = problem, pending = problem ~= nil }
		end,
		forget = function(userId: number)
			reset(userId)
			characters[userId] = nil
		end,
	}
end

return table.freeze({ open = open, refused = refused, accepted = accepted })
