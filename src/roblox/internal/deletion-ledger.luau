--!strict

local CreationRecord = require("../../core/identity/creation-record")
local Fields = require("../../core/internal/fields")
local Ops = require("./account-ops")
local Policy = require("../../core/identity/policy")
local Read = require("../../core/internal/read")
local Roster = require("../../core/identity/roster")
local Trust = require("../../core/internal/trust")
local Value = require("../../kernel/value")

type Character = Roster.CharacterIdentity
type Seed = CreationRecord.Seed
type Receipt = CreationRecord.Receipt
export type Tombstone = {
	read schemaVersion: number,
	read userId: number,
	read characterId: string,
	read deletedAtUnix: number,
	read operationId: string,
	read fingerprint: string,
	read fence: number,
	read character: Character,
	read profile: Seed,
	read receipt: Receipt,
}
export type Ledger = {
	read schemaVersion: number,
	read userId: number,
	read revision: number,
	read tombstones: { Tombstone },
}
export type Recent = {
	read characterId: string,
	read displayName: string,
	read realmId: string,
	read level: number,
	read deletedAtUnix: number,
	read restorableUntilUnix: number,
	read daysRemaining: number,
}
export type Config = {
	read policy: Policy.Policy,
	read retention: number,
	read limit: number,
	read sealed: (string) -> boolean,
}

local SCHEMA_VERSION = 1
local DAY = 86400
local MAX_REVISION = 1000000000
local MAX_SAFE_INTEGER = 9007199254740991
local TOMBSTONE_FIELDS = Fields.set(
	"schemaVersion",
	"userId",
	"characterId",
	"deletedAtUnix",
	"operationId",
	"fingerprint",
	"fence",
	"character",
	"profile",
	"receipt"
)
local LEDGER_FIELDS = Fields.set("schemaVersion", "userId", "revision", "tombstones")

local need = Read.need

local function moment(value: unknown): number?
	return Value.whole(value, 0, MAX_SAFE_INTEGER)
end

local function filled(value: unknown): string?
	return Value.opaque(value, math.huge)
end

local function ordered(left: Tombstone, right: Tombstone): boolean
	if left.deletedAtUnix ~= right.deletedAtUnix then
		return left.deletedAtUnix < right.deletedAtUnix
	end
	return left.characterId < right.characterId
end

local function create(config: Config)
	local retention, limit, sealed = config.retention, config.limit, config.sealed
	local roster, records = Roster.create(config.policy), CreationRecord.create(config.policy)

	local tombstone = Trust(function(raw: unknown): Tombstone?
		return Read.from(Value.record(raw, TOMBSTONE_FIELDS, true), function(row): Tombstone
			Read.check(
				row.schemaVersion == SCHEMA_VERSION
					and type(row.character) == "table"
					and not Value.hasMetatable(row.character)
			)
			local userId, characterId = need(Ops.owner(row.userId)), need(filled(row.characterId))
			local deletedAtUnix, fence = need(moment(row.deletedAtUnix)), need(Ops.owner(row.fence))
			local operationId, fingerprint = need(filled(row.operationId)), need(filled(row.fingerprint))
			local card = { schemaVersion = roster.SCHEMA_VERSION, userId = userId, characters = { row.character } }
			local rostered, held = pcall(roster.validateStored, card)
			Read.check(rostered)
			local character: Character = need(held.characters[1])
			local profile = need(records.validateStored(row.profile))
			local receipt = need(records.validateReceipt(row.receipt))
			Read.check(
				character.characterId == characterId
					and profile.userId == userId
					and profile.characterId == characterId
					and records.receiptMatchesSeed(receipt, profile, true)
			)
			return {
				schemaVersion = SCHEMA_VERSION,
				userId = userId,
				characterId = characterId,
				deletedAtUnix = deletedAtUnix,
				operationId = operationId,
				fingerprint = fingerprint,
				fence = fence,
				character = character,
				profile = profile,
				receipt = receipt,
			}
		end)
	end)

	local ledger, admit = Trust(function(raw: unknown): Ledger?
		return Read.from(Value.record(raw, LEDGER_FIELDS, true), function(held): Ledger
			Read.check(held.schemaVersion == SCHEMA_VERSION)
			local userId, revision = need(Ops.owner(held.userId)), need(Value.whole(held.revision, 0, MAX_REVISION))
			local rows = need(Read.uniqueArrayOf(held.tombstones, limit, tombstone, function(row: Tombstone): unknown
				return row.characterId
			end))
			for index, row in rows do
				Read.check(row.userId == userId and (index == 1 or not ordered(row, rows[index - 1])))
			end
			return { schemaVersion = SCHEMA_VERSION, userId = userId, revision = revision, tombstones = rows }
		end)
	end)

	local function emptyLedger(userId: unknown): Ledger?
		local owner = Ops.owner(userId)
		return if owner == nil
			then nil
			else admit({ schemaVersion = SCHEMA_VERSION, userId = owner, revision = 0, tombstones = {} })
	end

	local function rebuilt(current: Ledger, rows: { Tombstone }): Ledger?
		if current.revision >= MAX_REVISION then
			return nil
		end
		table.sort(rows, ordered)
		return ledger({
			schemaVersion = SCHEMA_VERSION,
			userId = current.userId,
			revision = current.revision + 1,
			tombstones = rows,
		})
	end

	local function restorable(row: Tombstone, nowUnix: unknown): boolean
		local now = moment(nowUnix)
		return now ~= nil and now < row.deletedAtUnix + retention
	end

	local function purged(rawLedger: unknown, nowUnix: unknown): (Ledger?, boolean)
		local current = ledger(rawLedger)
		if current == nil or moment(nowUnix) == nil then
			return nil, false
		end
		local rows: { Tombstone } = {}
		for _, row in current.tombstones do
			if restorable(row, nowUnix) then
				table.insert(rows, row)
			end
		end
		if #rows == #current.tombstones then
			return current, false
		end
		local nextLedger = rebuilt(current, rows)
		return nextLedger, nextLedger ~= nil
	end

	local function entombed(rawLedger: unknown, rawTombstone: unknown, nowUnix: unknown): (Ledger?, string?)
		local current = purged(rawLedger, nowUnix)
		local row = tombstone(rawTombstone)
		if current == nil then
			return nil, "ledger_invalid"
		end
		if row == nil or row.userId ~= current.userId then
			return nil, "tombstone_invalid"
		end
		local index = Ops.indexOf(current.tombstones, row.characterId)
		if index ~= nil then
			local held = current.tombstones[index]
			if held.operationId == row.operationId and held.fence == row.fence then
				return current, nil
			end
			return nil, "tombstone_conflict"
		end
		local rows = table.clone(current.tombstones)
		while #rows >= limit do
			table.remove(rows, 1)
		end
		table.insert(rows, row)
		local nextLedger = rebuilt(current, rows)
		return nextLedger, if nextLedger == nil then "revision_exhausted" else nil
	end

	local function exhumed(rawLedger: unknown, characterId: unknown, nowUnix: unknown): (Tombstone?, Ledger?, string?)
		local current = ledger(rawLedger)
		if current == nil or moment(nowUnix) == nil then
			return nil, nil, "ledger_invalid"
		end
		if filled(characterId) == nil then
			return nil, nil, "identity_invalid"
		end
		local index = Ops.indexOf(current.tombstones, characterId)
		local found = if index == nil then nil else current.tombstones[index]
		if index == nil or found == nil or not restorable(found, nowUnix) then
			return nil, (purged(current, nowUnix)), if found == nil then "tombstone_absent" else "tombstone_expired"
		end
		local rows = table.clone(current.tombstones)
		table.remove(rows, index)
		local nextLedger = rebuilt(current, rows)
		if nextLedger == nil then
			return nil, nil, "revision_exhausted"
		end
		return found, nextLedger, nil
	end

	local function recently(rawLedger: unknown, nowUnix: unknown): { Recent }
		local current, now = ledger(rawLedger), moment(nowUnix)
		local rows: { Recent } = {}
		if current == nil or now == nil then
			return table.freeze(rows)
		end
		for _, row in current.tombstones do
			if restorable(row, now) and not sealed(row.operationId) then
				local untilUnix = row.deletedAtUnix + retention
				local entry: Recent = {
					characterId = row.characterId,
					displayName = row.character.displayName,
					realmId = row.character.realmId,
					level = row.character.level,
					deletedAtUnix = row.deletedAtUnix,
					restorableUntilUnix = untilUnix,
					daysRemaining = math.max(1, math.ceil((untilUnix - now) / DAY)),
				}
				table.insert(rows, table.freeze(entry))
			end
		end
		return table.freeze(rows)
	end

	return table.freeze({
		tombstone = tombstone,
		emptyLedger = emptyLedger,
		ledger = ledger,
		restorable = restorable,
		purged = purged,
		entombed = entombed,
		exhumed = exhumed,
		recently = recently,
	})
end

return table.freeze({ SCHEMA_VERSION = SCHEMA_VERSION, DAY = DAY, filled = filled, create = create })
