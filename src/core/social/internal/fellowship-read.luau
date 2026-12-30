--!strict
--!native

local Fields = require("../../internal/fields")
local Read = require("../../internal/read")
local Receipts = require("../../internal/receipts")
local Value = require("../../../kernel/value")

export type Member = { userId: number, joinedAtSec: number, name: string }
export type Invite = { userId: number, invitedByUserId: number, expiresAtSec: number }
export type Creed = { pursuits: { string }, pace: string, welcome: string }
export type CreedDraft = { pursuits: { string }?, pace: string?, welcome: string? }
export type Audit = { kind: string, userId: number, fromUserId: number, atSec: number }
export type State = {
	schemaVersion: number,
	fellowshipId: string,
	nameId: string,
	realmId: string,
	homeSlotId: string,
	foundedAtSec: number,
	stewardUserId: number,
	members: { Member },
	invites: { Invite },
	officers: { number },
	stewardSeenAtSec: number,
	audit: { Audit },
	creed: CreedDraft,
	revision: number,
	lastClockSec: number,
	receipts: { [string]: string },
	receiptOrder: { string },
}
export type Config = {
	inviteTtlSec: number,
	maxMembers: number,
	maxOfficers: number,
	maxAudit: number,
	stewardAbsenceSec: number,
	maxInvites: number,
	maxReceipts: number,
	maxTime: number,
	maxNameLength: number,
	realms: { [string]: boolean },
	nameIds: { [string]: boolean },
	pursuits: { [string]: boolean },
	paces: { [string]: boolean },
	welcomes: { [string]: boolean },
	maxId: number,
	maxRevision: number,
	maxFingerprint: number,
	maxPursuits: number,
	requiredFounders: number,
}

local need, check = Read.need, Read.check

local STATE_FIELDS = Fields.set(
	"schemaVersion",
	"fellowshipId",
	"nameId",
	"realmId",
	"homeSlotId",
	"foundedAtSec",
	"stewardUserId",
	"members",
	"invites",
	"officers",
	"stewardSeenAtSec",
	"audit",
	"creed",
	"revision",
	"lastClockSec",
	"receipts",
	"receiptOrder"
)
local MEMBER_FIELDS = Fields.set("userId", "joinedAtSec", "name")
local INVITE_FIELDS = Fields.set("userId", "invitedByUserId", "expiresAtSec")
local AUDIT_FIELDS = Fields.set("kind", "userId", "fromUserId", "atSec")
local CREED_FIELDS = Fields.set("pursuits", "pace", "welcome")

return function(config: Config)
	local SCHEMA_VERSION, MAX_TIME = 4, config.maxTime
	local REALMS = table.freeze(table.clone(config.realms))
	local NAME_IDS = table.freeze(table.clone(config.nameIds))
	local PURSUITS = table.freeze(table.clone(config.pursuits))
	local PACES = table.freeze(table.clone(config.paces))
	local WELCOMES = table.freeze(table.clone(config.welcomes))

	local function readChoice(pursuits: unknown, pace: unknown, welcome: unknown): Creed?
		local chosen = Read.uniqueArrayOf(pursuits, config.maxPursuits, function(id: unknown): string?
			return Read.known(PURSUITS, id)
		end, function(id: string): unknown
			return id
		end)
		local paceId, welcomeId = Read.known(PACES, pace), Read.known(WELCOMES, welcome)
		if chosen == nil or #chosen < 1 or paceId == nil or welcomeId == nil then
			return nil
		end
		table.sort(chosen)
		return { pursuits = chosen, pace = paceId, welcome = welcomeId }
	end

	local function creedDraft(value: Creed): CreedDraft
		return { pursuits = value.pursuits, pace = value.pace, welcome = value.welcome }
	end

	local function readUserId(value: unknown): number
		return need(Value.whole(value, 1, MAX_TIME))
	end

	local function readName(value: unknown): string?
		return Value.opaque(value, config.maxNameLength)
	end

	local function readTime(value: unknown): number
		return need(Value.whole(value, 0, MAX_TIME))
	end

	local function readCreed(value: unknown): CreedDraft
		local raw = need(Value.record(value, CREED_FIELDS, false, false))
		if next(raw) == nil then
			return {}
		end
		local pursuits = Value.dense(raw.pursuits, config.maxPursuits, false)
		return creedDraft(need(readChoice(pursuits, raw.pace, raw.welcome)))
	end

	local function copyState(value: unknown): State?
		return Read.from(Value.record(value, STATE_FIELDS, true), function(raw): State
			check(raw.schemaVersion == SCHEMA_VERSION)
			local stewardUserId = readUserId(raw.stewardUserId)
			local joined: { [number]: boolean } = {}
			local members = Read.records(raw.members, config.maxMembers, MEMBER_FIELDS, function(row): Member
				local member: Member = {
					userId = readUserId(row.userId),
					joinedAtSec = readTime(row.joinedAtSec),
					name = need(readName(row.name)),
				}
				check(not joined[member.userId])
				joined[member.userId] = true
				return member
			end, false)
			check(joined[stewardUserId] == true)
			local officers: { number } = {}
			for index, row in need(Value.dense(raw.officers, config.maxOfficers, false)) do
				local userId = readUserId(row)
				check(joined[userId] and userId ~= stewardUserId and table.find(officers, userId) == nil)
				officers[index] = userId
			end
			local order = Value.dense(raw.receiptOrder, config.maxReceipts, false)
			local ring =
				need(Receipts.ring(raw.receipts, order, config.maxReceipts, config.maxId, config.maxFingerprint))
			return {
				schemaVersion = SCHEMA_VERSION,
				fellowshipId = need(Value.opaque(raw.fellowshipId, config.maxId)),
				nameId = need(Read.known(NAME_IDS, raw.nameId)),
				realmId = need(Read.known(REALMS, raw.realmId)),
				homeSlotId = need(Value.opaque(raw.homeSlotId, config.maxId)),
				foundedAtSec = readTime(raw.foundedAtSec),
				stewardUserId = stewardUserId,
				members = members,
				invites = Read.records(raw.invites, config.maxInvites, INVITE_FIELDS, function(row): Invite
					local invite: Invite = {
						userId = readUserId(row.userId),
						invitedByUserId = readUserId(row.invitedByUserId),
						expiresAtSec = readTime(row.expiresAtSec),
					}
					check(not joined[invite.userId] and invite.userId ~= invite.invitedByUserId)
					return invite
				end, false),
				officers = officers,
				stewardSeenAtSec = readTime(raw.stewardSeenAtSec),
				audit = Read.records(raw.audit, config.maxAudit, AUDIT_FIELDS, function(row): Audit
					check(row.kind == "claim")
					return {
						kind = "claim",
						userId = readUserId(row.userId),
						fromUserId = readUserId(row.fromUserId),
						atSec = readTime(row.atSec),
					}
				end, false),
				creed = readCreed(raw.creed),
				revision = need(Value.whole(raw.revision, 0, config.maxRevision)),
				lastClockSec = readTime(raw.lastClockSec),
				receipts = ring.receipts,
				receiptOrder = ring.receiptOrder,
			}
		end)
	end

	return {
		realms = REALMS,
		nameIds = NAME_IDS,
		pursuits = PURSUITS,
		paces = PACES,
		welcomes = WELCOMES,
		userId = readUserId,
		time = readTime,
		name = readName,
		creed = readChoice,
		state = copyState,
	}
end
