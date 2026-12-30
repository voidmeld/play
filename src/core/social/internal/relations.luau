--!strict
--!native

local Fields = require("../../internal/fields")
local Read = require("../../internal/read")
local SocialShape = require("../shape")
local Value = require("../../../kernel/value")

export type Relations = {
	readAtSec: number,
	memberUserId: number,
	moderationEligible: boolean,
	blockedUserIds: { number },
	moderationDeniedUserIds: { number },
	optedOutUserIds: { number },
}
export type Config = {
	recoveryTtlSec: number,
	relationsMaxAgeSec: number,
	maxTickets: number,
	maxRoster: number,
	maxRevision: number,
	maxTime: number,
	maxId: number,
	maxFingerprint: number,
}

local need, check = Read.need, Read.check

local RELATIONS_FIELDS = Fields.set(
	"readAtSec",
	"memberUserId",
	"moderationEligible",
	"blockedUserIds",
	"moderationDeniedUserIds",
	"optedOutUserIds"
)
local ADMISSION_FIELDS = Fields.set("members", "subject")

local function lists(ascending: { number }, userId: number): boolean
	local low, high = 1, #ascending
	while low <= high do
		local middle = (low + high) // 2
		local listed = ascending[middle]
		if listed == userId then
			return true
		elseif listed < userId then
			low = middle + 1
		else
			high = middle - 1
		end
	end
	return false
end

local function denies(member: Relations, userId: number): boolean
	return lists(member.blockedUserIds, userId)
		or lists(member.moderationDeniedUserIds, userId)
		or lists(member.optedOutUserIds, userId)
end

local function evaluate(
	members: { Relations },
	subject: Relations,
	candidateUserId: number,
	inviterUserId: number?
): string?
	if subject.memberUserId ~= candidateUserId then
		return "relations_conflict"
	end
	local present, blocked, optedOut = false, false, false
	local moderationDenied = not subject.moderationEligible
	for _, member in members do
		local userId = member.memberUserId
		if userId == candidateUserId then
			return "already_member"
		end
		present = present or userId == inviterUserId
		blocked = blocked or lists(member.blockedUserIds, candidateUserId) or lists(subject.blockedUserIds, userId)
		moderationDenied = moderationDenied
			or lists(member.moderationDeniedUserIds, candidateUserId)
			or lists(subject.moderationDeniedUserIds, userId)
		optedOut = optedOut or lists(member.optedOutUserIds, candidateUserId) or lists(subject.optedOutUserIds, userId)
	end
	return if inviterUserId == candidateUserId
		then "self_target"
		elseif inviterUserId ~= nil and not present then "inviter_unknown"
		elseif blocked then "blocked"
		elseif moderationDenied then "moderation_denied"
		elseif optedOut then "privacy_denied"
		else nil
end

return function(limits: Config)
	local MAX_TIME, MAX_AGE_SEC = limits.maxTime, limits.relationsMaxAgeSec

	local function readUserIds(value: unknown): { number }
		local rows = need(Value.dense(value, math.huge, false))
		local listed, previous = table.create(#rows, 0), 0
		for position, row in rows do
			local userId = need(Value.whole(row, 1, MAX_TIME))
			check(userId > previous)
			listed[position], previous = userId, userId
		end
		return listed
	end

	local function readRelations(raw: Value.Raw): Relations
		return {
			blockedUserIds = readUserIds(raw.blockedUserIds),
			moderationDeniedUserIds = readUserIds(raw.moderationDeniedUserIds),
			optedOutUserIds = readUserIds(raw.optedOutUserIds),
			readAtSec = need(Value.whole(raw.readAtSec, 0, MAX_TIME)),
			memberUserId = need(Value.whole(raw.memberUserId, 1, MAX_TIME)),
			moderationEligible = need(SocialShape.boolean(raw.moderationEligible)),
		}
	end

	local function read(value: unknown, nowSec: number): (Relations?, string?)
		local relations = Read.from(Value.record(value, RELATIONS_FIELDS, false, false), readRelations)
		if relations == nil then
			return nil, "invalid_relations"
		end
		local age = nowSec - relations.readAtSec
		if age < 0 or age > MAX_AGE_SEC then
			return nil, if age < 0 then "relations_unread" else "relations_stale"
		end
		return relations, nil
	end

	local function rowsOf(value: unknown): Value.Raw?
		local count = SocialShape.denseLength(value)
		return if count == nil or count > limits.maxRoster then nil else Value.raw(value)
	end

	local function admission(value: unknown, nowSec: number): ({ Relations }?, Relations?, string)
		local raw = Value.record(value, ADMISSION_FIELDS, false, false)
		local rows = if raw == nil then nil else rowsOf(raw.members)
		if raw == nil or rows == nil then
			return nil, nil, "invalid_relations"
		elseif next(rows) == nil then
			return nil, nil, "relations_missing"
		end
		local members: { Relations } = {}
		local seen: { [number]: boolean } = {}
		for _, candidate in rows do
			local relations, reason = read(candidate, nowSec)
			if relations == nil or seen[relations.memberUserId] then
				return nil, nil, reason or "relations_conflict"
			end
			seen[relations.memberUserId] = true
			table.insert(members, relations)
		end
		if raw.subject == nil then
			return members, nil, "relations_missing"
		end
		local subject, reason = read(raw.subject, nowSec)
		return if subject == nil then nil else members, subject, reason or ""
	end

	return { read = read, rowsOf = rowsOf, admission = admission, evaluate = evaluate, denies = denies }
end
