--!strict

local BankTypes = require("../core/social/guildbank")
local Claims = require("./internal/bank-guild-claims")
local Economy = require("./internal/economy-host")
local Records = require("./social-records")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")

export type Bank = Records.Ledger<string, BankTypes.State, BankTypes.Receipt>
export type BankResult = Records.Settled<BankTypes.State, BankTypes.Receipt>
export type Material = Claims.Material
export type MaterialRow = { read materialId: string, read label: string, read held: number, read stock: number }
export type LogRow = { read kind: string, read actorId: number, read materialId: string, read count: number }
export type Projection = {
	read available: boolean,
	read role: "member" | "steward",
	read dailyLimit: number,
	read materials: { MaterialRow },
	read log: { LogRow },
}
export type ProfileAccess<P> = Claims.ProfileAccess<P>
export type Membership = Claims.Membership
export type Dependencies<P> = Claims.Dependencies<P>
export type Outcome = { ok: boolean, reason: string?, pending: boolean }
export type Handle = {
	read join: (number) -> Outcome,
	read deposit: (number, unknown, unknown) -> Outcome,
	read withdraw: (number, unknown, unknown) -> Outcome,
	read projection: (number) -> Projection | false,
	read refresh: (number) -> Outcome,
	read forget: (number) -> (),
}
export type ProfileLedger<P> = Claims.ProfileLedger<P>
export type Config<P> = Claims.Config<P>
export type API<P> = { read mount: (Dependencies<P>) -> (Handle?, string?) }
export type BankCore = {
	read emptyState: (unknown) -> BankTypes.State?,
	read projectState: (unknown) -> BankTypes.State?,
	read apply: (unknown, unknown, unknown) -> BankTypes.Result,
}
export type LedgerDependencies = {
	read store: Records.Store,
	read keyFor: (string) -> string,
	read clock: () -> number,
}
local function configure<P>(config: Config<P>): API<P>
	config = table.freeze(table.clone(config))
	Economy.bounds("invalid guild-bank bound", config.maxItemCount, config.maxMove, config.logRows)
	for _, value in { config.healRetentionSec, config.receiptTtlSec } do
		assert(Value.finite(value) and value > 0, "invalid guild-bank retention")
	end
	assert(Value.finite(config.joinRetrySec) and config.joinRetrySec >= 0, "invalid guild-bank retry")
	assert(Value.whole(config.memberDailyWithdrawal, 0, 9007199254740991) ~= nil, "invalid guild-bank allowance")
	type Profile = P
	local Ledger = config.ledger

	local GuildBankService = {}

	local function outcome(ok: boolean, reason: string?, pending: boolean): Outcome
		return { ok = ok, reason = reason, pending = pending }
	end

	local function settled(problem: string?): Outcome
		return outcome(problem == nil, problem, problem ~= nil)
	end

	function GuildBankService.mount(deps: Dependencies<P>): (Handle?, string?)
		if
			type(deps) ~= "table"
			or type(deps.bank) ~= "table"
			or type(deps.materials) ~= "table"
			or not Economy.callable(deps.profileFor, deps.membershipFor, deps.clock, deps.newOpId)
		then
			return nil, "dependencies_invalid"
		end
		local materialById: { [string]: Material } = {}
		for _, material in deps.materials do
			materialById[material.id] = material
		end
		local claims = Claims.create(config, deps)
		local busy: { [number]: boolean } = {}
		local joined: { [number]: boolean } = {}
		local joinTriedAt: { [number]: number } = {}

		local function serially(userId: number, body: () -> Outcome): Outcome
			return Transfer.exclusive(busy, userId, outcome(false, "guild_bank_busy", false), body)
		end

		local function join(userId: number): Outcome
			if joined[userId] then
				return outcome(true, nil, false)
			end
			local triedAt = joinTriedAt[userId]
			if triedAt ~= nil and deps.clock() - triedAt < config.joinRetrySec then
				return outcome(false, "guild_bank_settling", true)
			end
			local access = deps.profileFor(userId)
			if access == nil or access.read() == nil then
				return outcome(false, "guild_bank_unavailable", false)
			end
			joinTriedAt[userId] = deps.clock()
			return serially(userId, function(): Outcome
				local problem = claims.heal(access)
				local membership = deps.membershipFor(userId, false)
				local banks: { [string]: boolean } = {}
				local profile = access.read()
				if profile == nil then
					return outcome(false, "guild_bank_unavailable", false)
				end
				local ledger = Ledger.projectLedger(config.profileLedger(profile))
				for _, fellowshipId in (if ledger ~= nil then ledger.unacked else {}) do
					banks[fellowshipId] = true
				end
				if membership ~= nil then
					banks[membership.fellowshipId] = true
				end
				for fellowshipId in banks do
					local current = membership ~= nil and membership.fellowshipId == fellowshipId
					local bankProblem = claims.settle(userId, access, fellowshipId, current)
					if bankProblem ~= nil then
						problem = bankProblem
					end
				end
				if membership ~= nil then
					claims.expireStale(membership)
				end
				if type(problem) == "string" then
					return outcome(false, problem, true)
				end
				joined[userId] = true
				joinTriedAt[userId] = nil
				return outcome(true, nil, false)
			end)
		end

		type Move = (ProfileAccess<P>, Membership, string, number) -> Outcome
		local function moving(userId: number, materialId: unknown, amount: unknown, move: Move): Outcome
			if type(materialId) ~= "string" or materialById[materialId] == nil then
				return outcome(false, "material_unknown", false)
			end
			local count = Value.whole(amount, 1, config.maxMove)
			if count == nil then
				return outcome(false, "guild_bank_request_invalid", false)
			end
			local membership, problem = deps.membershipFor(userId, true)
			if membership == nil then
				return outcome(false, problem or "fellowship_unknown", false)
			end
			local access = deps.profileFor(userId)
			if access == nil then
				return outcome(false, "guild_bank_unavailable", false)
			end
			if not joined[userId] and not join(userId).ok then
				return outcome(false, "guild_bank_settling", false)
			end
			return serially(userId, function(): Outcome
				return move(access, membership, materialId, count)
			end)
		end

		local function deposit(userId: number, material: unknown, amount: unknown): Outcome
			return moving(userId, material, amount, function(access, membership, materialId, count): Outcome
				local opId = deps.newOpId()
				local begun = claims.step(access, function(profile): (Profile?, string?)
					return Ledger.beginDeposit(
						profile,
						opId,
						membership.fellowshipId,
						materialId,
						count,
						deps.clock(),
						claims.limits(profile)
					)
				end)
				if begun ~= nil then
					return outcome(false, begun, begun == "guild_bank_not_durable")
				end
				local applied = claims.apply(membership.fellowshipId, {
					kind = "deposit",
					opId = opId,
					actorId = userId,
					role = membership.role,
					materialId = materialId,
					count = count,
				})
				if applied.ok then
					return settled(claims.step(access, function(profile): (Profile?, string?)
						return Ledger.settle(profile, opId)
					end))
				end
				if applied.ambiguous then
					return outcome(false, applied.reason, true)
				end
				local refunded = claims.step(access, function(profile): (Profile?, string?)
					return Ledger.refund(profile, opId, claims.limits(profile))
				end)
				return outcome(false, if refunded ~= nil then refunded else applied.reason, refunded ~= nil)
			end)
		end

		local function withdraw(userId: number, material: unknown, amount: unknown): Outcome
			return moving(userId, material, amount, function(access, membership, materialId, count): Outcome
				local profile = access.read()
				if profile == nil then
					return outcome(false, "guild_bank_unavailable", true)
				end
				if not Ledger.canWithdraw(profile) then
					return outcome(false, "receipts_unacked", false)
				end
				local roomy = Ledger.claim(
					profile,
					{ receiptId = "room-check", ownerId = userId, materialId = materialId, count = count },
					userId,
					membership.fellowshipId,
					claims.limits(profile)
				)
				if roomy == nil then
					return outcome(false, "inventory_full", false)
				end
				local applied = claims.apply(membership.fellowshipId, {
					kind = "withdraw",
					opId = deps.newOpId(),
					actorId = userId,
					role = membership.role,
					materialId = materialId,
					count = count,
				})
				if not applied.ok then
					return outcome(false, applied.reason, applied.ambiguous == true)
				end
				return settled(claims.claim(userId, access, membership.fellowshipId, applied.receipts or {}))
			end)
		end

		local function projection(userId: number): Projection | false
			local membership = deps.membershipFor(userId, false)
			local access = deps.profileFor(userId)
			local profile: Profile? = if access ~= nil then access.read() else nil
			if membership == nil or profile == nil then
				return false
			end
			local bank = claims.cache[membership.fellowshipId]
			local rows: { MaterialRow } = {}
			for _, material in deps.materials do
				local held = config.inventory(profile)[material.id]
				rows[#rows + 1] = table.freeze({
					materialId = material.id,
					label = material.label,
					held = if type(held) == "number" then held else 0,
					stock = if bank ~= nil then bank.stock[material.id] or 0 else 0,
				})
			end
			local log: { LogRow } = {}
			if bank ~= nil then
				for index = #bank.log, math.max(1, #bank.log - config.logRows + 1), -1 do
					local entry = bank.log[index]
					log[#log + 1] = table.freeze({
						kind = entry.kind,
						actorId = entry.actorId,
						materialId = entry.materialId,
						count = entry.count,
					})
				end
			end
			return table.freeze({
				available = bank ~= nil,
				role = membership.role,
				dailyLimit = config.memberDailyWithdrawal,
				materials = table.freeze(rows),
				log = table.freeze(log),
			})
		end

		local function forget(userId: number)
			joined[userId], joinTriedAt[userId] = nil, nil
		end

		local function refresh(userId: number): Outcome
			forget(userId)
			return join(userId)
		end

		return table.freeze({
			join = join,
			deposit = deposit,
			withdraw = withdraw,
			projection = projection,
			refresh = refresh,
			forget = forget,
		}),
			nil
	end

	GuildBankService.BOUNDARY = table.concat({
		"deposit=the-goods-leave-the-profile-into-a-pending-entry-that-is-saved-before-the-bank-write;the-bank-write-settles-it,a-definitive-refusal-refunds-it,and-an-ambiguous-outcome-stays-pending-for-heal",
		"heal=at-join,each-pending-deposit-writes-a-void-fence-on-its-own-guild's-bank;known-settles,voided-refunds,anything-else-waits;an-entry-older-than-40-days-is-left-for-audit",
		"withdraw=membership-and-role-are-reread-fresh-from-the-guild-record-first,failing-closed;the-profile-must-have-room;the-bank-write-issues-a-receipt-that-is-claimed-into-the-profile,saved,then-acked,and-the-ledger-drops-its-id-only-after-the-ack",
		"join=every-bank-the-ledger-still-owes-an-ack-is-read,even-a-former-guild's;a-claimed-receipt-replays-and-is-acked,an-id-the-bank-no-longer-holds-is-dropped,and-only-the-current-guild's-unclaimed-receipts-are-claimed",
		"expire=a-join-asks-the-current-guild's-bank-to-return-receipts-of-non-members-older-than-30-days;a-member-who-claimed-one-but-never-acked-it-and-stayed-away-30-days-after-leaving-is-the-one-case-that-can-duplicate-a-receipt",
		"deposit-membership=a-deposit-rereads-membership-fresh-from-the-guild-record;only-catalogued-base-materials-move,at-most-100-per-action",
		"serial=one-bank-call-at-a-time-per-player;a-concurrent-call-refuses-as-guild_bank_busy",
	}, ";")

	return table.freeze(GuildBankService)
end

local function bankLedger(core: BankCore, deps: LedgerDependencies): (Bank?, string?)
	if type(deps) ~= "table" then
		return nil, "dependencies_invalid"
	end
	return Records.ledger({
		store = deps.store,
		keyFor = deps.keyFor,
		clock = deps.clock,
		core = {
			empty = function(fellowshipId: string): BankTypes.State?
				return core.emptyState(fellowshipId)
			end,
			project = core.projectState,
			apply = function(state: BankTypes.State, command: unknown, now: number): BankTypes.Result
				return core.apply(state, command, now)
			end,
			invalid = "bank_invalid",
		},
	})
end

return table.freeze({ configure = configure, bankLedger = bankLedger })
