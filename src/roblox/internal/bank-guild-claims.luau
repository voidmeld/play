--!strict

local BankTypes = require("../../core/social/guildbank")
local LedgerTypes = require("../../core/social/guildledger")
local Records = require("../social-records")

export type Bank = Records.Ledger<string, BankTypes.State, BankTypes.Receipt>
export type BankResult = Records.Settled<BankTypes.State, BankTypes.Receipt>
export type Material = { read id: string, read label: string }
export type ProfileAccess<P> = { read read: () -> P?, read update: ((P) -> P) -> (), read save: () -> boolean }
export type Membership = { fellowshipId: string, role: "member" | "steward", memberIds: { number } }
export type Dependencies<P> = {
	bank: Bank,
	materials: { Material },
	profileFor: (number) -> ProfileAccess<P>?,
	membershipFor: (number, boolean) -> (Membership?, string?),
	clock: () -> number,
	newOpId: () -> string,
}
export type ProfileLedger<P> = {
	read projectLedger: (unknown) -> LedgerTypes.Ledger?,
	read beginDeposit: (P, string, string, string, number, number, LedgerTypes.Limits) -> (P?, string?),
	read settle: (P, string) -> (P?, string?),
	read refund: (P, string, LedgerTypes.Limits) -> (P?, string?),
	read claim: (P, unknown, number, string, LedgerTypes.Limits) -> (P?, string?),
	read acked: (P, { string }) -> (P?, string?),
	read claimed: (P, string) -> boolean,
	read canWithdraw: (P) -> boolean,
}
export type Config<P> = {
	read ledger: ProfileLedger<P>,
	read copy: (P) -> P,
	read profileLedger: (P) -> unknown,
	read inventory: (P) -> { [string]: number },
	read capacity: (P?) -> number,
	read receiptsFor: (unknown, unknown) -> { BankTypes.Receipt }?,
	read maxItemCount: number,
	read maxMove: number,
	read joinRetrySec: number,
	read healRetentionSec: number,
	read receiptTtlSec: number,
	read memberDailyWithdrawal: number,
	read logRows: number,
}
type Receipt = BankTypes.Receipt

local function create<P>(config: Config<P>, deps: Dependencies<P>)
	local Ledger = config.ledger
	local bankCache: { [string]: BankTypes.State } = {}

	local function limits(profile: P?): LedgerTypes.Limits
		return {
			maxItemCount = config.maxItemCount,
			maxInventoryEntries = config.capacity(profile),
		}
	end

	local function step(access: ProfileAccess<P>, change: (P) -> (P?, string?)): string?
		local refusal: string? = nil
		local accepted = false
		access.update(function(profile): P
			refusal = nil
			accepted = false
			local nextProfile, reason = change(config.copy(profile))
			if nextProfile == nil then
				refusal = reason
				return profile
			end
			accepted = true
			return nextProfile
		end)
		if not accepted then
			return refusal or "guild_bank_unavailable"
		end
		return if access.save() then nil else "guild_bank_not_durable"
	end

	local function remember(fellowshipId: string, result: BankResult): BankResult
		if result.ok and result.state ~= nil then
			bankCache[fellowshipId] = result.state
		end
		return result
	end

	local function applyBank(fellowshipId: string, command: unknown): BankResult
		return remember(fellowshipId, deps.bank.apply(fellowshipId, command))
	end

	local function claimFrom(
		userId: number,
		access: ProfileAccess<P>,
		fellowshipId: string,
		receipts: { Receipt }
	): string?
		local acknowledged: { string } = {}
		for _, receipt in receipts do
			if receipt.ownerId == userId then
				local problem = step(access, function(profile): (P?, string?)
					return Ledger.claim(profile, receipt, userId, fellowshipId, limits(profile))
				end)
				if problem == nil then
					acknowledged[#acknowledged + 1] = receipt.receiptId
				elseif problem == "guild_bank_not_durable" then
					return problem
				end
			end
		end
		if #acknowledged == 0 then
			return nil
		end
		local acked = applyBank(fellowshipId, {
			kind = "ack",
			opId = deps.newOpId(),
			actorId = userId,
			receiptIds = acknowledged,
		})
		if not acked.ok then
			return acked.reason
		end
		return step(access, function(profile): (P?, string?)
			return Ledger.acked(profile, acknowledged)
		end)
	end

	local function settleBank(userId: number, access: ProfileAccess<P>, fellowshipId: string, current: boolean): string?
		local read = remember(fellowshipId, deps.bank.read(fellowshipId))
		if not read.ok or read.state == nil then
			return read.reason or "guild_bank_unavailable"
		end
		local receipts: { BankTypes.Receipt } = config.receiptsFor(read.state, userId) or {}
		local present: { [string]: boolean } = {}
		for _, receipt in receipts do
			present[receipt.receiptId] = true
		end
		local profile = access.read()
		if profile == nil then
			return "guild_bank_unavailable"
		end
		local ledger = Ledger.projectLedger(config.profileLedger(profile))
		local gone: { string } = {}
		for receiptId, bankId in (if ledger ~= nil then ledger.unacked else {}) do
			if bankId == fellowshipId and not present[receiptId] then
				gone[#gone + 1] = receiptId
			end
		end
		if #gone > 0 then
			local problem = step(access, function(profile): (P?, string?)
				return Ledger.acked(profile, gone)
			end)
			if problem ~= nil then
				return problem
			end
		end
		local owed: { Receipt } = {}
		for _, receipt in receipts do
			local latest = access.read()
			if current or (latest ~= nil and Ledger.claimed(latest, receipt.receiptId)) then
				owed[#owed + 1] = receipt
			end
		end
		return claimFrom(userId, access, fellowshipId, owed)
	end

	local function expireStale(membership: Membership)
		local bank = bankCache[membership.fellowshipId]
		if bank == nil then
			return
		end
		local members: { [number]: boolean } = {}
		for _, memberId in membership.memberIds do
			members[memberId] = true
		end
		for _, receipt in bank.receipts do
			if not members[receipt.ownerId] and deps.clock() - receipt.issuedAtSec >= config.receiptTtlSec then
				applyBank(
					membership.fellowshipId,
					{ kind = "expire", opId = deps.newOpId(), memberIds = membership.memberIds }
				)
				return
			end
		end
	end

	local function heal(access: ProfileAccess<P>): string?
		local profile = access.read()
		local ledger = if profile ~= nil then Ledger.projectLedger(config.profileLedger(profile)) else nil
		if ledger == nil then
			return "ledger_invalid"
		end
		local problem: string? = nil
		for opId, pending in ledger.pending do
			if deps.clock() - pending.startedAtSec >= config.healRetentionSec then
				continue
			end
			local fenced = deps.bank.apply(pending.fellowshipId, { kind = "void", opId = opId })
			if not fenced.ok or (fenced.fence ~= "known" and fenced.fence ~= "voided") then
				problem = fenced.reason or "fence_unconfirmed"
				continue
			end
			local healProblem = step(access, function(current): (P?, string?)
				if fenced.fence == "known" then
					return Ledger.settle(current, opId)
				end
				return Ledger.refund(current, opId, limits(current))
			end)
			if healProblem ~= nil then
				problem = healProblem
			end
		end
		return problem
	end

	return {
		cache = bankCache,
		limits = limits,
		step = step,
		apply = applyBank,
		claim = claimFrom,
		settle = settleBank,
		expireStale = expireStale,
		heal = heal,
	}
end

return table.freeze({ create = create })
