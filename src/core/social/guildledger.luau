--!strict
--!native

local Fields = require("../internal/fields")
local Ledger = require("./internal/ledger")
local Read = require("../internal/read")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")
local Vault = require("../bank/vault")

export type Pending = { fellowshipId: string, materialId: string, count: number, startedAtSec: number }
export type Ledger = {
	schemaVersion: number,
	pending: { [string]: Pending },
	unacked: { [string]: string },
}
export type Limits = { maxItemCount: number, maxInventoryEntries: number }

export type Receipt = { receiptId: string, ownerId: number, materialId: string, count: number, issuedAtSec: number? }
export type ProfileInput = { inventory: unknown, guildBank: unknown }

export type Config<T> = {
	readProfile: (T) -> ProfileInput,
	writeProfile: (T, Vault.Inventory?, Ledger) -> T,
	maxUnacked: number,
	withdrawRoom: number,
	maxPending: number,
	maxId: number,
	maxCount: number,
	maxTime: number,
	healRetentionSec: number,
}

local need, check = Read.need, Read.check
local freezeDeep = SocialShape.freezeDeep

local PENDING_FIELDS = Fields.set("fellowshipId", "materialId", "count", "startedAtSec")
local LEDGER_FIELDS = Fields.set("schemaVersion", "pending", "unacked")

local function withGoods(value: unknown, materialId: string, delta: number, limits: Limits): (Vault.Inventory?, string?)
	local inventory = SocialShape.map(value, SocialShape.string, SocialShape.number)
	if inventory == nil then
		return nil, "profile_invalid"
	end
	return Vault.adjust(inventory, materialId, delta, limits.maxItemCount, limits.maxInventoryEntries)
end

local System = {}

function System.guildledger<T>(config: Config<T>)
	local SCHEMA_VERSION = 1
	config = table.clone(config)

	local function readId(value: unknown): string?
		return Value.opaque(value, config.maxId)
	end

	local function readPending(value: unknown): Pending?
		return Read.from(Value.record(value, PENDING_FIELDS, false, false), function(raw): Pending
			return {
				fellowshipId = need(readId(raw.fellowshipId)),
				materialId = need(readId(raw.materialId)),
				count = need(Value.whole(raw.count, 1, config.maxCount)),
				startedAtSec = need(Value.whole(raw.startedAtSec, 0, config.maxTime)),
			}
		end)
	end

	local function copyLedger(value: unknown): Ledger?
		return Read.from(Value.record(value, LEDGER_FIELDS, true), function(raw): Ledger
			check(raw.schemaVersion == SCHEMA_VERSION)
			return {
				schemaVersion = SCHEMA_VERSION,
				pending = need(Read.mapOf(Value.raw(raw.pending), config.maxPending, readId, readPending)),
				unacked = need(Read.mapOf(Value.raw(raw.unacked), config.maxUnacked, readId, readId)),
			}
		end)
	end

	local project, admit = Ledger.trust(config, copyLedger)

	local function draft(value: unknown): Ledger?
		local ledger = project(value)
		return if ledger == nil
			then nil
			else {
				schemaVersion = SCHEMA_VERSION,
				pending = table.clone(ledger.pending),
				unacked = table.clone(ledger.unacked),
			}
	end

	local function ledgerOf(profile: T): Ledger?
		return project(config.readProfile(profile).guildBank)
	end

	local function updated(profile: T, inventory: Vault.Inventory?, ledger: Ledger): T
		return config.writeProfile(profile, inventory, admit(ledger))
	end

	local GuildBankLedgerCore = {
		SCHEMA_VERSION = SCHEMA_VERSION,
		MAX_UNACKED = config.maxUnacked,
		WITHDRAW_ROOM = config.withdrawRoom,
		MAX_PENDING = config.maxPending,
		HEAL_RETENTION_SEC = config.healRetentionSec,
	}

	function GuildBankLedgerCore.emptyLedger(): Ledger
		return freezeDeep({ schemaVersion = SCHEMA_VERSION, pending = {}, unacked = {} })
	end

	function GuildBankLedgerCore.projectLedger(value: unknown): Ledger?
		local ledger = copyLedger(value)
		return if ledger == nil then nil else admit(ledger)
	end

	function GuildBankLedgerCore.beginDeposit(
		profile: T,
		opId: string,
		fellowshipId: string,
		materialId: string,
		count: number,
		nowSec: number,
		limits: Limits
	): (T?, string?)
		local source = config.readProfile(profile)
		local ledger = draft(source.guildBank)
		local pending =
			readPending({ fellowshipId = fellowshipId, materialId = materialId, count = count, startedAtSec = nowSec })
		if ledger == nil or pending == nil or readId(opId) == nil then
			return nil, "request_invalid"
		end
		if ledger.pending[opId] ~= nil then
			return nil, "operation_conflict"
		end
		if Read.count(ledger.pending) >= config.maxPending then
			return nil, "pending_full"
		end
		local inventory, reason = withGoods(source.inventory, materialId, -count, limits)
		if inventory == nil then
			return nil, reason
		end
		ledger.pending[opId] = pending
		return updated(profile, inventory, ledger), nil
	end

	function GuildBankLedgerCore.settle(profile: T, opId: string): (T?, string?)
		local ledger = draft(config.readProfile(profile).guildBank)
		if ledger == nil then
			return nil, "ledger_invalid"
		end
		if ledger.pending[opId] == nil then
			return profile, nil
		end
		ledger.pending[opId] = nil
		return updated(profile, nil, ledger), nil
	end

	function GuildBankLedgerCore.refund(profile: T, opId: string, limits: Limits): (T?, string?)
		local source = config.readProfile(profile)
		local ledger = draft(source.guildBank)
		if ledger == nil then
			return nil, "ledger_invalid"
		end
		local pending = ledger.pending[opId]
		if pending == nil then
			return profile, nil
		end
		local inventory, reason = withGoods(source.inventory, pending.materialId, pending.count, limits)
		if inventory == nil then
			return nil, reason
		end
		ledger.pending[opId] = nil
		return updated(profile, inventory, ledger), nil
	end

	function GuildBankLedgerCore.claim(
		profile: T,
		receipt: unknown,
		ownerId: number,
		fellowshipId: string,
		limits: Limits
	): (T?, string?)
		local source = config.readProfile(profile)
		local ledger = draft(source.guildBank)
		if ledger == nil then
			return nil, "ledger_invalid"
		end
		local row: Value.Raw = Value.raw(receipt) or {}
		local receiptId, materialId = readId(row.receiptId), readId(row.materialId)
		local count = Value.whole(row.count, 1, config.maxCount)
		if
			receiptId == nil
			or materialId == nil
			or count == nil
			or row.ownerId ~= ownerId
			or readId(fellowshipId) == nil
		then
			return nil, "receipt_invalid"
		end
		if ledger.unacked[receiptId] ~= nil then
			return profile, nil
		end
		if Read.count(ledger.unacked) >= config.maxUnacked then
			return nil, "receipts_unacked"
		end
		local inventory, reason = withGoods(source.inventory, materialId, count, limits)
		if inventory == nil then
			return nil, reason
		end
		ledger.unacked[receiptId] = fellowshipId
		return updated(profile, inventory, ledger), nil
	end

	function GuildBankLedgerCore.acked(profile: T, receiptIds: { string }): (T?, string?)
		local ledger = draft(config.readProfile(profile).guildBank)
		if ledger == nil then
			return nil, "ledger_invalid"
		end
		local changed = false
		for _, receiptId in receiptIds do
			changed = changed or ledger.unacked[receiptId] ~= nil
			ledger.unacked[receiptId] = nil
		end
		return if changed then updated(profile, nil, ledger) else profile, nil
	end

	function GuildBankLedgerCore.claimed(profile: T, receiptId: string): boolean
		local ledger = ledgerOf(profile)
		return ledger ~= nil and ledger.unacked[receiptId] ~= nil
	end

	function GuildBankLedgerCore.canWithdraw(profile: T): boolean
		local ledger = ledgerOf(profile)
		return ledger ~= nil and Read.count(ledger.unacked) < config.withdrawRoom
	end

	return freezeDeep(GuildBankLedgerCore)
end

return table.freeze(System)
