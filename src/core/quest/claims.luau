--!strict
--!native
local Read = require("../internal/read")
local Shape = require("../internal/shape")
local Value = require("../../kernel/value")
type Raw = { [unknown]: unknown }
export type Invitation = {
	userId: number,
	priorId: string,
	leaderUserId: number?,
	expectedRevision: number,
	recoveryWindowSec: number,
	realmId: string?,
	entryLevel: number?,
	roleId: string?,
}
export type ReplacementIdentity = { userId: number, priorId: string, leaderUserId: number }

export type Member = {
	userId: number,
	characterId: string,
}

export type Record = {
	schemaVersion: number,
	runId: string,
	packageId: string,
	placeId: number,
	accessCode: string,
	privateServerId: string,
	partyId: string,
	leaderUserId: number,
	request: Raw,
	rows: Raw,
	members: { Member },
	createdAtSec: number,
	expiresAtSec: number,
	stateRevision: number,
	runState: Raw?,
	replacementInvitation: Raw?,
	status: "reserved" | "active" | "closed",
	claimedByJobId: string?,
	claimedAtSec: number?,
}

export type Target = {
	placeId: number,
	accessCode: string,
	privateServerId: string,
	runId: string,
}

export type Transform = (unknown) -> Record?

export type Config = {
	recordTtlSec: number,
	claimLeaseSec: number,
	carrierContract: string,
	memberCount: number,
	maxText: number,
	retryDelaysSec: { number },
}
local MAX_SAFE_INTEGER = 9007199254740991
local STATUSES: { [string]: "reserved" | "active" | "closed" } =
	{ reserved = "reserved", active = "active", closed = "closed" }
local need, check = Read.need, Read.check

local function positiveInteger(value: unknown): number?
	return Value.whole(value, 1, MAX_SAFE_INTEGER)
end

local function instant(value: unknown): number?
	local at = Shape.number(value)
	return if at ~= nil and at >= 0 and at <= MAX_SAFE_INTEGER then at else nil
end

local function copyRaw(value: Raw): Raw
	local function copy(entry: unknown): unknown
		local raw = Value.raw(entry)
		return if raw == nil then entry else copyRaw(raw)
	end
	local result: Raw = {}
	for key, child in value do
		result[copy(key)] = copy(child)
	end
	return table.freeze(result)
end

local function copyRecord(value: Record): Record
	local record = table.clone(value)
	record.request, record.rows = copyRaw(value.request), copyRaw(value.rows)
	record.members = Read.cloneArray(value.members, table.clone)
	record.runState = if value.runState == nil then nil else copyRaw(value.runState)
	record.replacementInvitation = if value.replacementInvitation == nil
		then nil
		else copyRaw(value.replacementInvitation)
	return Value.freezeDeep(record)
end

local System = {}
function System.claims(config: Config)
	local Core = {
		SCHEMA_VERSION = 1,
		RECORD_TTL_SEC = config.recordTtlSec,
		CLAIM_LEASE_SEC = config.claimLeaseSec,
		CARRIER_CONTRACT = config.carrierContract,
	}
	local RETRY_DELAYS_SEC = config.retryDelaysSec
	local MAX_TEXT = config.maxText
	local function text(value: unknown): string?
		return Value.opaque(value, MAX_TEXT)
	end

	function Core.runKey(runId: string): string
		return "run:" .. runId
	end

	function Core.userKey(userId: number): string
		return ("user:%d"):format(userId)
	end

	function Core.serverKey(privateServerId: string): string
		return "server:" .. privateServerId
	end

	function Core.isReservedServer(privateServerId: unknown, privateServerOwnerId: unknown): boolean
		return text(privateServerId) ~= nil and privateServerOwnerId == 0
	end

	function Core.retryDelaysSec(): { number }
		return table.clone(RETRY_DELAYS_SEC)
	end

	local function readMembers(value: unknown): { Member }
		check(type(value) == "table" and #value >= 1)
		local seen: { [unknown]: boolean } = {}
		local members: { Member } = {}
		for _, candidate in need(Value.raw(value)) do
			local row = need(Value.raw(candidate))
			local userId, characterId = need(positiveInteger(row.userId)), need(text(row.characterId))
			check(not seen[userId] and not seen[characterId])
			seen[userId], seen[characterId] = true, true
			table.insert(members, { userId = userId, characterId = characterId })
		end
		return members
	end

	function Core.readRecord(value: unknown): Record?
		return Read.from(Value.raw(value), function(raw): Record
			check(raw.schemaVersion == Core.SCHEMA_VERSION)
			return {
				schemaVersion = Core.SCHEMA_VERSION,
				runId = need(text(raw.runId)),
				packageId = need(text(raw.packageId)),
				accessCode = need(text(raw.accessCode)),
				privateServerId = need(text(raw.privateServerId)),
				partyId = need(text(raw.partyId)),
				placeId = need(positiveInteger(raw.placeId)),
				leaderUserId = need(positiveInteger(raw.leaderUserId)),
				createdAtSec = need(instant(raw.createdAtSec)),
				expiresAtSec = need(instant(raw.expiresAtSec)),
				stateRevision = need(Shape.number(raw.stateRevision)),
				request = need(Value.raw(raw.request)),
				rows = need(Value.raw(raw.rows)),
				members = readMembers(raw.members),
				runState = Read.optional(raw.runState, Value.raw),
				replacementInvitation = Read.optional(raw.replacementInvitation, Value.raw),
				status = need(Read.lookup(STATUSES, raw.status)),
				claimedByJobId = Read.optional(raw.claimedByJobId, Shape.string),
				claimedAtSec = Read.optional(raw.claimedAtSec, Shape.number),
			}
		end)
	end

	function Core.validRecord(value: unknown): boolean
		return Core.readRecord(value) ~= nil
	end

	function Core.newRecord(input: unknown, nowSec: number): (Record?, string?)
		local raw = Value.raw(input)
		local state = if raw == nil then nil else Value.raw(raw.runState)
		if
			raw == nil
			or state == nil
			or instant(nowSec) == nil
			or state.runId ~= raw.runId
			or type(state.revision) ~= "number"
			or state.revision < 1
		then
			return nil, "record_invalid"
		end
		raw.schemaVersion, raw.status = Core.SCHEMA_VERSION, "reserved"
		raw.createdAtSec, raw.expiresAtSec = nowSec, nowSec + Core.RECORD_TTL_SEC
		raw.runState, raw.stateRevision = state, state.revision
		raw.replacementInvitation, raw.claimedByJobId, raw.claimedAtSec = nil, nil, nil
		local record = Core.readRecord(raw)
		for _, member in if record ~= nil then record.members else {} do
			if record ~= nil and member.userId == record.leaderUserId then
				return copyRecord(record), nil
			end
		end
		return nil, "record_invalid"
	end

	function Core.readReplacementIdentity(value: unknown): ReplacementIdentity?
		return Read.from(Value.raw(value), function(row): ReplacementIdentity
			return {
				userId = need(Shape.number(row.userId)),
				priorId = need(Shape.string(row.priorId)),
				leaderUserId = need(Shape.number(row.leaderUserId)),
			}
		end)
	end

	function Core.createTransform(record: Record): Transform
		return function(currentValue: unknown): Record?
			return if currentValue ~= nil then nil else record
		end
	end

	local function leased(current: Record, nowSec: number): boolean
		return nowSec <= (current.claimedAtSec or 0) + Core.CLAIM_LEASE_SEC
	end

	local function claimHeld(current: Record, jobId: string, nowSec: number): boolean
		return current.claimedByJobId == jobId and leased(current, nowSec)
	end

	local function readRun(value: unknown, runId: string): Record?
		local current = Core.readRecord(value)
		return if current ~= nil and current.runId == runId then current else nil
	end

	function Core.claimTransform(privateServerId: string, jobId: string, nowSec: number): Transform
		return function(currentValue: unknown): Record?
			local current = Core.readRecord(currentValue)
			if
				current == nil
				or current.privateServerId ~= privateServerId
				or current.status == "closed"
				or text(jobId) == nil
				or current.claimedByJobId ~= nil and current.claimedByJobId ~= jobId and leased(current, nowSec)
			then
				return nil
			end
			current.claimedByJobId, current.claimedAtSec = jobId, nowSec
			return copyRecord(current)
		end
	end

	function Core.renewTransform(runId: string, jobId: string, nowSec: number): Transform
		return function(currentValue: unknown): Record?
			local current = readRun(currentValue, runId)
			if current == nil or current.status == "closed" or not claimHeld(current, jobId, nowSec) then
				return nil
			end
			current.claimedAtSec = nowSec
			return copyRecord(current)
		end
	end

	function Core.closeTransform(runId: string): Transform
		return function(currentValue: unknown): Record?
			local current = readRun(currentValue, runId)
			if current == nil or current.status == "closed" then
				return nil
			end
			current.status = "closed"
			return copyRecord(current)
		end
	end

	function Core.writeThroughTransform(runId: string, runStateValue: unknown, jobId: string, nowSec: number): Transform
		return function(currentValue: unknown): Record?
			local runState, current = Value.raw(runStateValue), readRun(currentValue, runId)
			if
				current == nil
				or current.status == "closed"
				or not claimHeld(current, jobId, nowSec)
				or runState == nil
				or runState.runId ~= runId
				or type(runState.revision) ~= "number"
				or runState.revision <= current.stateRevision
			then
				return nil
			end
			current.runState, current.stateRevision = runState, runState.revision
			current.status = if runState.status == "completed" then "closed" else "active"
			current.claimedAtSec = nowSec
			return copyRecord(current)
		end
	end

	function Core.inviteReplacementTransform(invitationValue: unknown, jobId: string, nowSec: number): Transform
		return function(currentValue: unknown): Record?
			local current = Core.readRecord(currentValue)
			if current == nil or not claimHeld(current, jobId, nowSec) or current.status == "closed" then
				return nil
			end
			return Read.from(Value.raw(invitationValue), function(invitation): Record
				local state = need(current.runState)
				local userId, priorId = need(positiveInteger(invitation.userId)), need(text(invitation.priorId))
				local window = need(Shape.number(invitation.recoveryWindowSec))
				check(
					state.status == "active"
						and state.checkpointId ~= nil
						and state.revision == invitation.expectedRevision
				)
				local lapsed = false
				for _, candidate in need(Value.raw(state.members)) do
					local member = need(Value.raw(candidate))
					if
						member.id == priorId
						and not member.connected
						and type(member.disconnectedAtSec) == "number"
						and nowSec > member.disconnectedAtSec + window
					then
						lapsed = true
					end
				end
				for _, member in current.members do
					check(member.userId ~= userId)
				end
				check(lapsed)
				current.replacementInvitation = invitation
				return copyRecord(current)
			end)
		end
	end

	function Core.replaceRosterTransform(
		runId: string,
		rawPlan: unknown,
		rawRows: unknown,
		jobId: string,
		nowSec: number
	): Transform
		return function(currentValue: unknown): Record?
			return Read.from(Value.raw(rawPlan), function(plan): Record
				local state, accepted = need(Value.raw(plan.state)), need(Value.raw(plan.acceptance))
				local members, current = readMembers(rawRows), need(readRun(currentValue, runId))
				check(claimHeld(current, jobId, nowSec))
				local invitation = need(current.replacementInvitation)
				check(
					current.status ~= "closed"
						and current.stateRevision == plan.expectedRevision
						and state.revision == current.stateRevision + 1
						and accepted.runId == runId
						and accepted.packageId == current.packageId
						and #members == config.memberCount
				)
				local selected: { [string]: boolean } = {}
				for _, value in need(Value.raw(state.members)) do
					selected[need(Shape.string(need(Value.raw(value)).id))] = true
				end
				local invited = false
				for _, row in members do
					check(selected[row.characterId] == true and row.characterId ~= invitation.priorId)
					invited = invited or row.userId == invitation.userId
				end
				check(invited)
				current.request = {
					requestId = accepted.requestId,
					runId = runId,
					packageId = accepted.packageId,
					leaderId = accepted.leaderId,
					members = accepted.members,
				}
				current.members, current.rows = members, need(Value.raw(rawRows))
				current.runState, current.stateRevision = state, current.stateRevision + 1
				current.replacementInvitation, current.claimedAtSec = nil, nowSec
				return copyRecord(current)
			end)
		end
	end

	local function rejoinRefusal(current: Record, userId: number): string?
		local characterId: string? = nil
		for _, member in current.members do
			if member.userId == userId then
				characterId = member.characterId
			end
		end
		local invitation = current.replacementInvitation
		if characterId == nil then
			return if invitation == nil or invitation.userId ~= userId then "not_member" else nil
		elseif invitation ~= nil and invitation.priorId == characterId then
			return "recovery_expired"
		end
		local members = if current.runState == nil then nil else Value.raw(current.runState.members)
		local found = members == nil
		for _, value in members or {} do
			local member = Value.raw(value)
			if member == nil then
				return "not_member"
			elseif member.id == characterId then
				found = true
				if member.departed then
					return "member_departed"
				end
			end
		end
		return if found then nil else "not_member"
	end

	function Core.rejoinTarget(record: unknown, userId: number, nowSec: number): (Target?, string?)
		local current = Core.readRecord(record)
		if current == nil then
			return nil, "run_missing"
		elseif nowSec > current.expiresAtSec then
			return nil, "run_expired"
		elseif current.status == "closed" then
			return nil, "run_closed"
		end
		local refusal = rejoinRefusal(current, userId)
		if refusal ~= nil then
			return nil, refusal
		end
		local target: Target = {
			placeId = current.placeId,
			accessCode = current.accessCode,
			privateServerId = current.privateServerId,
			runId = current.runId,
		}
		Value.freezeDeep(target)
		return target, nil
	end

	function Core.teleportData<T>(carriers: { [number]: T }): { contract: string, carriers: { [string]: T } }
		local byUser: { [string]: T } = {}
		for userId, carrier in carriers do
			byUser[tostring(userId)] = carrier
		end
		return { contract = Core.CARRIER_CONTRACT, carriers = byUser }
	end

	function Core.carrierFor(teleportData: unknown, userId: number): unknown
		local data = Value.raw(teleportData)
		if data == nil or data.contract ~= Core.CARRIER_CONTRACT then
			return nil
		end
		local carriers = Value.raw(data.carriers)
		return if carriers == nil then nil else carriers[tostring(userId)]
	end

	return table.freeze(Core)
end
return table.freeze(System)
