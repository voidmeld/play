--!strict
--!native

local Fields = require("../internal/fields")
local Ledger = require("./internal/ledger")
local Read = require("../internal/read")
local Receipts = require("../internal/receipts")
local SocialShape = require("./shape")
local Value = require("../../kernel/value")
local Vault = require("../bank/vault")

export type Receipt = { receiptId: string, ownerId: number, materialId: string, count: number, issuedAtSec: number }
export type Operation = { fingerprint: string, atSec: number, actorId: number, keepUntilSec: number }
export type Entry = { atSec: number, actorId: number, kind: string, materialId: string, count: number }
export type Withdrawal = { actorId: number, atSec: number, count: number }
export type Command = {
	kind: string,
	opId: string,
	actorId: number,
	role: string,
	materialId: string,
	count: number,
	receiptIds: { string },
	memberIds: { number },
}
export type State = {
	schemaVersion: number,
	fellowshipId: string,
	stock: { [string]: number },
	receipts: { Receipt },
	withdrawals: { Withdrawal },
	log: { Entry },
	operations: { [string]: Operation },
	operationOrder: { string },
	lastClockSec: number,
}
export type Result = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Receipt }?,
	fence: string?,
}

export type Config = {
	maxKinds: number,
	maxStack: number,
	maxReceipts: number,
	maxReceiptsPerOwner: number,
	maxLog: number,
	maxWithdrawals: number,
	daySec: number,
	memberDailyWithdrawal: number,
	healRetentionSec: number,
	receiptTtlSec: number,
	maxOperations: number,
	maxOperationsPerActor: number,
	maxId: number,
	maxTime: number,
	maxMembers: number,
	roles: { [string]: boolean },
	privilegedRoles: { [string]: boolean },
}

local need, check = Read.need, Read.check
local freezeDeep = SocialShape.freezeDeep

local STATE_FIELDS = Fields.set(
	"schemaVersion",
	"fellowshipId",
	"stock",
	"receipts",
	"withdrawals",
	"log",
	"operations",
	"operationOrder",
	"lastClockSec"
)
local RECEIPT_FIELDS = Fields.set("receiptId", "ownerId", "materialId", "count", "issuedAtSec")
local OPERATION_FIELDS = Fields.set("fingerprint", "atSec", "actorId", "keepUntilSec")
local WITHDRAWAL_FIELDS = Fields.set("actorId", "atSec", "count")
local ENTRY_FIELDS = Fields.set("atSec", "actorId", "kind", "materialId", "count")
local ENTRY_KINDS = Fields.set("deposit", "withdraw", "return")
local MOVE_FIELDS = Fields.set("kind", "opId", "actorId", "role", "materialId", "count")
local COMMAND_FIELDS: { [string]: { [string]: boolean } } = {
	deposit = MOVE_FIELDS,
	withdraw = MOVE_FIELDS,
	ack = Fields.set("kind", "opId", "actorId", "receiptIds"),
	void = Fields.set("kind", "opId"),
	expire = Fields.set("kind", "opId", "memberIds"),
}
local VOID_MARK = "voidvoidvoidvoid"

local function outcome(state: State, replayed: boolean, receipts: { Receipt }, fence: string?): Result
	local result: Result =
		{ ok = true, state = state, replayed = replayed, reason = nil, receipts = receipts, fence = fence }
	return freezeDeep(result)
end

local function refused(reason: string): Result
	local result: Result = { ok = false, state = nil, replayed = false, reason = reason, receipts = nil, fence = nil }
	return freezeDeep(result)
end

local function hashText(text: string): string
	local first = 2166136261
	local second = 5381
	for index = 1, #text do
		local byte = string.byte(text, index)
		first = bit32.bxor(first, byte)
		first = (first * 16777619) % 4294967296
		second = (second * 33 + byte) % 4294967296
	end
	return string.format("%08x%08x", first, second)
end

local function fingerprint(command: Value.Raw): string
	local keys: { string } = {}
	for key in command do
		assert(type(key) == "string")
		table.insert(keys, key)
	end
	table.sort(keys)
	local parts: { string } = {}
	for _, key in keys do
		local value = command[key]
		if type(value) == "table" then
			local items = assert(SocialShape.array(value, function(item: unknown): (string | number)?
				return if type(item) == "string" or type(item) == "number" then item else nil
			end))
			table.sort(items)
			value = table.concat(items, ",")
		end
		table.insert(parts, key .. "=" .. tostring(value))
	end
	return hashText(table.concat(parts, "|"))
end

local System = {}

function System.guildbank(config: Config)
	local SCHEMA_VERSION = 1
	config = table.clone(config)
	local MAX_TIME = config.maxTime

	local function readId(value: unknown): string?
		return Value.opaque(value, config.maxId)
	end

	local function readUser(value: unknown): number?
		return Value.whole(value, 1, MAX_TIME)
	end

	local function readTime(value: unknown): number?
		return Value.whole(value, 0, MAX_TIME)
	end

	local function readCount(value: unknown): number?
		return Value.whole(value, 1, config.maxStack)
	end

	local function readOperation(value: unknown): Operation?
		local raw = need(Value.record(value, OPERATION_FIELDS, false, false))
		return {
			fingerprint = need(Value.opaque(raw.fingerprint, 16)),
			atSec = need(readTime(raw.atSec)),
			actorId = need(Value.whole(raw.actorId, 0, MAX_TIME)),
			keepUntilSec = need(Value.whole(raw.keepUntilSec, 0, MAX_TIME + config.healRetentionSec)),
		}
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, true), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local operations = need(Read.mapOf(Value.raw(raw.operations), math.huge, readId, readOperation))
			local operationOrder =
				need(Read.uniqueStrings(raw.operationOrder, config.maxOperations, config.maxId, false))
			for _, opId in operationOrder do
				need(operations[opId])
			end
			check(Read.count(operations) == #operationOrder)
			return {
				schemaVersion = SCHEMA_VERSION,
				fellowshipId = need(readId(raw.fellowshipId)),
				stock = need(Read.mapOf(Value.raw(raw.stock), config.maxKinds, readId, readCount)),
				receipts = Read.records(raw.receipts, config.maxReceipts, RECEIPT_FIELDS, function(row): Receipt
					return {
						receiptId = need(readId(row.receiptId)),
						ownerId = need(readUser(row.ownerId)),
						materialId = need(readId(row.materialId)),
						count = need(readCount(row.count)),
						issuedAtSec = need(readTime(row.issuedAtSec)),
					}
				end, false),
				withdrawals = Read.records(
					raw.withdrawals,
					config.maxWithdrawals,
					WITHDRAWAL_FIELDS,
					function(row): Withdrawal
						return {
							actorId = need(readUser(row.actorId)),
							atSec = need(readTime(row.atSec)),
							count = need(readCount(row.count)),
						}
					end,
					false
				),
				log = Read.records(raw.log, config.maxLog, ENTRY_FIELDS, function(row): Entry
					return {
						atSec = need(readTime(row.atSec)),
						actorId = need(readUser(row.actorId)),
						kind = need(Read.known(ENTRY_KINDS, row.kind)),
						materialId = need(readId(row.materialId)),
						count = need(readCount(row.count)),
					}
				end, false),
				operations = operations,
				operationOrder = operationOrder,
				lastClockSec = need(readTime(raw.lastClockSec)),
			}
		end)
	end

	local function remember(
		state: State,
		opId: string,
		mark: string,
		nowSec: number,
		actorId: number,
		keepSec: number
	): string?
		local kept: { string } = {}
		local recent = 0
		for _, keptId in state.operationOrder do
			local operation = state.operations[keptId]
			if operation.keepUntilSec > nowSec then
				table.insert(kept, keptId)
				recent += if operation.actorId == actorId and nowSec - operation.atSec < config.daySec then 1 else 0
			else
				state.operations[keptId] = nil
			end
		end
		state.operationOrder = kept
		if actorId ~= 0 and recent >= config.maxOperationsPerActor then
			return "actor_saturated"
		elseif #kept >= config.maxOperations then
			return "bank_saturated"
		end
		state.operations[opId] =
			{ fingerprint = mark, atSec = nowSec, actorId = actorId, keepUntilSec = nowSec + keepSec }
		table.insert(kept, opId)
		return nil
	end

	local function withdraw(
		state: State,
		opId: string,
		actorId: number,
		role: string,
		materialId: string,
		count: number,
		nowSec: number
	): string?
		local recent: { Withdrawal } = {}
		local withdrawn, owned = 0, 0
		for _, withdrawal in state.withdrawals do
			if nowSec - withdrawal.atSec < config.daySec then
				table.insert(recent, withdrawal)
				withdrawn += if withdrawal.actorId == actorId then withdrawal.count else 0
			end
		end
		for _, receipt in state.receipts do
			owned += if receipt.ownerId == actorId then 1 else 0
		end
		local refusal = if (state.stock[materialId] or 0) < count
			then "stock_insufficient"
			elseif
				config.privilegedRoles[role] ~= true and withdrawn + count > config.memberDailyWithdrawal
			then "withdrawal_limit"
			elseif #state.receipts >= config.maxReceipts then "receipts_full"
			elseif owned >= config.maxReceiptsPerOwner then "receipts_unclaimed"
			elseif #recent >= config.maxWithdrawals then "bank_saturated"
			else nil
		if refusal ~= nil then
			return refusal
		end
		state.stock = assert(Vault.adjust(state.stock, materialId, -count, config.maxStack, math.huge))
		table.insert(recent, { actorId = actorId, atSec = nowSec, count = count })
		state.withdrawals = recent
		table.insert(
			state.receipts,
			{ receiptId = opId, ownerId = actorId, materialId = materialId, count = count, issuedAtSec = nowSec }
		)
		return nil
	end

	local project, admit = Ledger.trust(config, copyState, function(state: State): boolean
		local newest = state.operations[state.operationOrder[#state.operationOrder]]
		return Read.count(state.stock) <= config.maxKinds
			and (newest == nil or newest.keepUntilSec <= MAX_TIME + config.healRetentionSec)
	end)

	local GuildBankCore = {
		SCHEMA_VERSION = SCHEMA_VERSION,
		MEMBER_DAILY_WITHDRAWAL = config.memberDailyWithdrawal,
		MAX_KINDS = config.maxKinds,
		MAX_STACK = config.maxStack,
		MAX_RECEIPTS_PER_OWNER = config.maxReceiptsPerOwner,
		HEAL_RETENTION_SEC = config.healRetentionSec,
		RECEIPT_TTL_SEC = config.receiptTtlSec,
		DAY_SEC = config.daySec,
	}

	function GuildBankCore.emptyState(fellowshipId: unknown): State?
		local id = readId(fellowshipId)
		if id == nil then
			return nil
		end
		return freezeDeep({
			schemaVersion = SCHEMA_VERSION,
			fellowshipId = id,
			stock = {},
			receipts = {},
			withdrawals = {},
			log = {},
			operations = {},
			operationOrder = {},
			lastClockSec = 0,
		})
	end

	function GuildBankCore.projectState(value: unknown): State?
		local state = copyState(value)
		return if state == nil then nil else admit(state)
	end

	function GuildBankCore.knowsOperation(value: unknown, opId: unknown): boolean
		local state = project(value)
		return state ~= nil and type(opId) == "string" and state.operations[opId] ~= nil
	end

	function GuildBankCore.receiptsFor(value: unknown, ownerId: unknown): { Receipt }?
		local state = project(value)
		if state == nil then
			return nil
		end
		local rows: { Receipt } = {}
		for _, receipt in state.receipts do
			if receipt.ownerId == ownerId then
				table.insert(rows, receipt)
			end
		end
		return freezeDeep(rows)
	end

	function GuildBankCore.apply(previous: unknown, commandValue: unknown, nowSecValue: unknown): Result
		local current = project(previous)
		if current == nil then
			return refused("state_invalid")
		end
		local source = Value.raw(commandValue)
		local kind = if source == nil then nil else SocialShape.string(source.kind)
		local fields = Read.lookup(COMMAND_FIELDS, kind)
		local command = if fields == nil then nil else Value.record(commandValue, fields, true)
		local opId: string? = if command == nil then nil else readId(command.opId)
		if kind == nil or command == nil or opId == nil then
			return refused("command_invalid")
		end
		local nowSec = readTime(nowSecValue)
		if nowSec == nil then
			return refused("clock_invalid")
		end
		local mark = if kind == "void" then VOID_MARK else fingerprint(command)
		local prior = current.operations[opId]
		if prior ~= nil then
			local voided = prior.fingerprint == VOID_MARK
			if kind == "void" then
				return outcome(current, true, {}, if voided then "voided" else "known")
			elseif prior.fingerprint == mark then
				return outcome(current, true, {})
			end
			return refused(if voided then "operation_void" else "operation_conflict")
		end
		if nowSec < current.lastClockSec then
			return refused("clock_regressed")
		end
		local state = table.clone(current)
		state.stock, state.receipts = table.clone(state.stock), table.clone(state.receipts)
		state.log, state.operations = table.clone(state.log), table.clone(state.operations)
		local function record(entryKind: string, actorId: number, materialId: string, count: number)
			Receipts.push(state.log, {
				atSec = nowSec,
				actorId = actorId,
				kind = entryKind,
				materialId = materialId,
				count = count,
			}, config.maxLog)
		end
		local issued: { Receipt } = {}
		local actorId = 0
		if kind == "deposit" or kind == "withdraw" then
			local mover, role = readUser(command.actorId), SocialShape.string(command.role) or ""
			local materialId, count = readId(command.materialId), readCount(command.count)
			if mover == nil or config.roles[role] ~= true or materialId == nil or count == nil then
				return refused("command_invalid")
			end
			actorId = mover
			if kind == "deposit" then
				local held = state.stock[materialId] or 0
				if held == 0 and Read.count(state.stock) >= config.maxKinds or held + count > config.maxStack then
					return refused("bank_full")
				end
				state.stock = assert(Vault.adjust(state.stock, materialId, count, config.maxStack, config.maxKinds))
			else
				local refusal = withdraw(state, opId, actorId, role, materialId, count, nowSec)
				if refusal ~= nil then
					return refused(refusal)
				end
				issued[1] = state.receipts[#state.receipts]
			end
			record(kind, actorId, materialId, count)
		elseif kind == "ack" then
			local owner, acked = readUser(command.actorId), Read.arrayOf(command.receiptIds, config.maxReceipts, readId)
			if owner == nil or acked == nil then
				return refused("command_invalid")
			end
			local kept: { Receipt } = {}
			for _, receipt in state.receipts do
				if receipt.ownerId ~= owner or table.find(acked, receipt.receiptId) == nil then
					table.insert(kept, receipt)
				end
			end
			state.receipts = kept
			state.lastClockSec = nowSec
			return outcome(admit(state), false, {})
		elseif kind == "expire" then
			local members = Read.arrayOf(command.memberIds, config.maxMembers, readUser)
			if members == nil then
				return refused("command_invalid")
			end
			local kept: { Receipt } = {}
			for _, receipt in state.receipts do
				local restored = (state.stock[receipt.materialId] or 0) + receipt.count
				if
					table.find(members, receipt.ownerId) == nil
					and nowSec - receipt.issuedAtSec >= config.receiptTtlSec
					and restored <= config.maxStack
				then
					state.stock[receipt.materialId] = restored
					record("return", receipt.ownerId, receipt.materialId, receipt.count)
				else
					table.insert(kept, receipt)
				end
			end
			if #kept == #state.receipts then
				return refused("nothing_expired")
			end
			state.receipts = kept
		end
		local keepSec = if kind == "deposit" or kind == "void" then config.healRetentionSec else config.daySec
		local saturated = remember(state, opId, mark, nowSec, actorId, keepSec)
		if saturated ~= nil then
			return refused(saturated)
		end
		state.lastClockSec = nowSec
		return outcome(admit(state), false, issued, if kind == "void" then "voided" else nil)
	end

	return freezeDeep(GuildBankCore)
end

return table.freeze(System)
