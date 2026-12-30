--!strict

local FellowshipTypes = require("../core/social/fellowship")
local GroupCoreTypes = require("../core/social/group")
local Homes = require("../core/social/guildhome")
local Ops = require("./internal/social-ops")
local Read = require("../core/internal/read")
local RecordsTypes = require("./social-records")
local SocialHost = require("./social-host")
local Value = require("../kernel/value")
local View = require("./internal/fellowship-view")
local Views = require("./internal/social-views")

export type BankMembership = { fellowshipId: string, role: "member" | "steward", memberIds: { number } }
export type FellowshipMemberView = Views.FellowshipMemberView
export type StewardAuditView = Views.StewardAuditView
export type PendingFellowshipInviteView = Views.PendingFellowshipInviteView
export type FellowshipView = Views.FellowshipView

type RecordService = RecordsTypes.Service
type Membership = RecordsTypes.Membership
type FellowshipState = FellowshipTypes.State
export type FellowshipResponse = {
	read ok: boolean,
	read state: FellowshipState?,
	read replayed: boolean,
	read reason: string?,
}
export type Dependencies = {
	read fellowshipRecords: RecordService?,
	read realmFor: (number) -> string?,
	read clock: () -> number,
	read guildHomeCatalog: (() -> unknown)?,
	read relationsFor: ((number, { number }, number) -> GroupCoreTypes.Relations?)?,
}

export type Service = {
	read createFellowship: (number, string) -> FellowshipResponse,
	read fellowshipInvite: (number, number) -> FellowshipResponse,
	read pendingFellowshipInvite: (number) -> PendingFellowshipInviteView | false,
	read answerFellowshipInvite: (number, boolean) -> FellowshipResponse,
	read fellowshipMemberIntent: (number, string, number?, unknown?) -> FellowshipResponse,
	read bankMembership: (number, boolean) -> (BankMembership?, string?),
	read fellowshipProjection: (number) -> FellowshipView | false,
	read fellowshipAudience: (number) -> { number },
	read fellowshipNoticed: (string) -> { number },
	read fellowshipSeen: (number) -> FellowshipResponse,
	read fellowshipSettle: (number) -> string?,
	read fellowshipEnsureSettled: (number) -> (),
	read forgetPlayer: (number) -> (),
}

export type Config = {
	read slots: (unknown) -> { Homes.Slot }?,
	read slotFor: (unknown, unknown) -> Homes.Slot?,
	read admit: (unknown, unknown, unknown, GroupCoreTypes.Authority?) -> GroupCoreTypes.Decision,
	read visibleRoster: (unknown, unknown, unknown) -> { number }?,
	read inviteTtlSec: number,
	read stewardAbsenceSec: number,
	read seenRefreshSec: number,
	read fellowshipId: (string) -> string,
	read memberFallback: (number) -> string,
}
export type API = {
	read create: (Dependencies, SocialHost.Host, (number) -> string?, () -> string, (string) -> ()) -> Service,
}
local function configure(config: Config): API
	config = table.freeze(table.clone(config))
	for _, value in { config.inviteTtlSec, config.stewardAbsenceSec, config.seenRefreshSec } do
		assert(Value.finite(value) and value > 0, "invalid fellowship lifetime")
	end

	local function create(
		deps: Dependencies,
		host: SocialHost.Host,
		memberNameFor: (number) -> string?,
		newEventId: () -> string,
		notifyFellowship: (string) -> ()
	): Service
		local pendingGuildInviteByUser: { [number]: { fellowshipId: string, invitedByUserId: number, expiresAtSec: number } } =
			{}
		local reconciledUsers: { [number]: boolean } = {}
		local function refuse(reason: string?, state: FellowshipState?): FellowshipResponse
			return { ok = false, state = state, replayed = false, reason = reason }
		end
		local isMember, membershipOf = host.isMember, host.membershipOf
		local loadRecord, commitRecord, claimThenCommit = host.loadRecord, host.commitRecord, host.claimThenCommit
		local settle, settleUnlessBusy = host.settle, host.settleUnlessBusy
		local function whenRecorded(actorUserId: number, body: () -> FellowshipResponse): FellowshipResponse
			return if deps.fellowshipRecords == nil
				then refuse("fellowship_unavailable")
				else host.serially(actorUserId, body)
		end
		local function resident(state: FellowshipState, userId: number): boolean
			return isMember(state, userId) and deps.realmFor(userId) == state.realmId
		end
		local function createFellowship(actorUserId: number, nameId: string): FellowshipResponse
			return whenRecorded(actorUserId, function(): FellowshipResponse
				local realmId = deps.realmFor(actorUserId)
				local name = memberNameFor(actorUserId)
				if realmId == nil or name == nil or settle(actorUserId) ~= nil then
					return refuse("creation_denied")
				end
				local slot = if deps.guildHomeCatalog ~= nil
					then config.slotFor(deps.guildHomeCatalog(), realmId)
					else nil
				if slot == nil then
					return refuse("charter_requires_home_hub")
				end
				local fellowshipId = config.fellowshipId(newEventId())
				return claimThenCommit(actorUserId, fellowshipId, function()
					local result = assert(deps.fellowshipRecords).found({
						fellowshipId = fellowshipId,
						nameId = nameId,
						realmId = realmId,
						homeSlotId = slot.id,
						stewardUserId = actorUserId,
						stewardName = name,
					})
					if result.ok then
						host.remember(result.state)
					end
					return result
				end)
			end)
		end

		local function admission(
			state: FellowshipState,
			inviterUserId: number,
			candidateUserId: number,
			nowSec: number,
			accepting: boolean
		): GroupCoreTypes.Decision
			return Ops.admission(config.admit, {
				groupId = state.fellowshipId,
				realmId = state.realmId,
				members = state.members,
				prefer = inviterUserId,
				inviterUserId = inviterUserId,
				candidateUserId = candidateUserId,
				accepting = accepting,
				nowSec = nowSec,
				realmFor = deps.realmFor,
				relationsFor = deps.relationsFor,
				mayInvite = function(inviter: number): boolean
					return inviter == state.stewardUserId or table.find(state.officers, inviter) ~= nil
				end,
			})
		end

		local function heldRecord(actorUserId: number): (string?, RecordsTypes.Result)
			local fellowshipId = settle(actorUserId)
			if fellowshipId == nil then
				return nil, Ops.refused("fellowship_unknown")
			end
			return fellowshipId, loadRecord(fellowshipId, true)
		end

		local function fellowshipInvite(actorUserId: number, targetUserId: number): FellowshipResponse
			return whenRecorded(actorUserId, function(): FellowshipResponse
				local fellowshipId, outcome = heldRecord(actorUserId)
				if fellowshipId == nil or not outcome.ok then
					return outcome
				end
				local state = outcome.state
				if deps.realmFor(targetUserId) ~= state.realmId then
					return refuse("realm_mismatch", state)
				end
				local nowSec = deps.clock()
				local decision = admission(state, actorUserId, targetUserId, nowSec, false)
				if not decision.ok then
					return refuse(decision.reason, state)
				end
				local result = commitRecord(state.fellowshipId, {
					kind = "invite",
					eventId = newEventId(),
					expectedRevision = state.revision,
					actorUserId = actorUserId,
					targetUserId = targetUserId,
					targetRealmId = state.realmId,
				})
				if result.ok then
					pendingGuildInviteByUser[targetUserId] = {
						fellowshipId = state.fellowshipId,
						invitedByUserId = actorUserId,
						expiresAtSec = nowSec + config.inviteTtlSec,
					}
				end
				return result
			end)
		end

		local function pendingFellowshipInvite(actorUserId: number): PendingFellowshipInviteView | false
			local pending = pendingGuildInviteByUser[actorUserId]
			if pending == nil then
				return false
			end
			if pending.expiresAtSec <= deps.clock() then
				pendingGuildInviteByUser[actorUserId] = nil
				return false
			end
			local state = host.cachedRecord(pending.fellowshipId)
			local view: PendingFellowshipInviteView = {
				fellowshipId = pending.fellowshipId,
				nameId = if state ~= nil then state.nameId else false,
				creed = if state ~= nil and state.creed.pace ~= nil then state.creed else false,
				inviterDisplayName = memberNameFor(pending.invitedByUserId)
					or config.memberFallback(pending.invitedByUserId),
			}
			return table.freeze(view)
		end

		local function answerFellowshipInvite(actorUserId: number, accept: boolean): FellowshipResponse
			return whenRecorded(actorUserId, function(): FellowshipResponse
				if pendingFellowshipInvite(actorUserId) == false then
					return refuse("invite_unknown")
				end
				local pending = pendingGuildInviteByUser[actorUserId]
				local outcome = loadRecord(pending.fellowshipId, true)
				if not outcome.ok then
					return outcome
				end
				local result: FellowshipResponse
				if accept then
					local name = memberNameFor(actorUserId)
					if name == nil then
						return refuse("name_unavailable", outcome.state)
					end
					if settle(actorUserId) ~= nil then
						return refuse("already_member", outcome.state)
					end
					local realmId = deps.realmFor(actorUserId)
					local index = if realmId == outcome.state.realmId
						then Read.indexOf(outcome.state.invites, function(invite: FellowshipTypes.Invite): boolean
							return invite.userId == actorUserId
						end)
						else nil
					if index ~= nil then
						local invitedBy = outcome.state.invites[index].invitedByUserId
						local decision = admission(outcome.state, invitedBy, actorUserId, deps.clock(), true)
						if not decision.ok then
							return refuse(decision.reason, outcome.state)
						end
					end
					result = claimThenCommit(actorUserId, pending.fellowshipId, function()
						return commitRecord(pending.fellowshipId, {
							kind = "accept",
							eventId = newEventId(),
							expectedRevision = outcome.state.revision,
							actorUserId = actorUserId,
							actorRealmId = realmId,
							actorName = name,
						})
					end)
				else
					result = commitRecord(pending.fellowshipId, {
						kind = "decline",
						eventId = newEventId(),
						expectedRevision = outcome.state.revision,
						actorUserId = actorUserId,
					})
				end
				if
					(result.ok or result.reason == "invite_unknown")
					and pendingGuildInviteByUser[actorUserId] == pending
				then
					pendingGuildInviteByUser[actorUserId] = nil
				end
				if result.ok then
					notifyFellowship(pending.fellowshipId)
				end
				return result
			end)
		end

		local function fellowshipMemberIntent(
			actorUserId: number,
			kind: string,
			targetUserId: number?,
			extra: unknown
		): FellowshipResponse
			return whenRecorded(actorUserId, function(): FellowshipResponse
				local fellowshipId, outcome = heldRecord(actorUserId)
				if fellowshipId == nil or not outcome.ok then
					return outcome
				end
				local event: FellowshipTypes.EventDraft = {
					kind = kind,
					eventId = newEventId(),
					expectedRevision = outcome.state.revision,
					actorUserId = actorUserId,
				}
				if kind ~= "leave" and kind ~= "claim" and kind ~= "seen" and kind ~= "creed" then
					event.targetUserId = targetUserId
				end
				if kind == "creed" and type(extra) == "table" then
					local creed = assert(Value.raw(extra))
					event.pursuits, event.pace, event.welcome = creed.pursuits, creed.pace, creed.welcome
				end
				local result = commitRecord(fellowshipId, event)
				if not result.ok then
					return result
				end
				if kind == "leave" then
					settle(actorUserId)
				elseif kind == "remove" and targetUserId ~= nil and deps.realmFor(targetUserId) ~= nil then
					settleUnlessBusy(targetUserId)
				end
				notifyFellowship(fellowshipId)
				return result
			end)
		end

		local function bankMembership(userId: number, fresh: boolean): (BankMembership?, string?)
			if deps.fellowshipRecords == nil then
				return nil, "guild_bank_unavailable"
			end
			local membership: Membership? = nil
			if fresh then
				local outcome = assert(deps.fellowshipRecords).readMembership(userId)
				if not outcome.ok then
					return nil, "guild_bank_unavailable"
				end
				host.adopt(userId, outcome.membership)
				membership = outcome.membership
			else
				membership = membershipOf(userId, false)
			end
			if membership == nil then
				return nil, "fellowship_unknown"
			end
			local record = loadRecord(membership.fellowshipId, fresh)
			if not record.ok and fresh then
				return nil, "guild_bank_unavailable"
			end
			local state = record.state
			if not record.ok or state == nil or not resident(state, userId) then
				return nil, "fellowship_unknown"
			end
			return {
				fellowshipId = state.fellowshipId,
				role = if state.stewardUserId == userId then "steward" else "member",
				memberIds = Ops.userIds(state.members),
			},
				nil
		end

		local function fellowshipProjection(viewerUserId: number): FellowshipView | false
			local membership = membershipOf(viewerUserId, false)
			if membership == nil then
				return false
			end
			local outcome = loadRecord(membership.fellowshipId, false)
			if not outcome.ok or not resident(outcome.state, viewerUserId) then
				return false
			end
			local state: FellowshipState = outcome.state
			local rosterIds = Ops.userIds(state.members)
			local nowSec = deps.clock()
			local visible = config.visibleRoster(
				Ops.relations(deps.relationsFor, viewerUserId, rosterIds, nowSec),
				rosterIds,
				nowSec
			)
			return View({
				state = state,
				viewerUserId = viewerUserId,
				visible = visible or {},
				slots = function(): { Homes.Slot }?
					return if deps.guildHomeCatalog ~= nil then config.slots(deps.guildHomeCatalog()) else nil
				end,
				nowSec = nowSec,
				stewardAbsenceSec = config.stewardAbsenceSec,
				realmFor = deps.realmFor,
			})
		end

		local function fellowshipAudience(userId: number): { number }
			local projected: FellowshipView | false = fellowshipProjection(userId)
			return Ops.audience(userId, if projected ~= false then projected.members else {})
		end

		local function fellowshipNoticed(fellowshipId: string): { number }
			local affected: { [number]: boolean } = {}
			local function mark(state: FellowshipState?)
				for _, userId in Ops.userIds(if state ~= nil then state.members else {}) do
					affected[userId] = true
				end
			end
			mark(host.cachedRecord(fellowshipId))
			local after = loadRecord(fellowshipId, true)
			mark(if after.ok then after.state else nil)
			local rows: { number } = {}
			for userId in affected do
				if deps.realmFor(userId) ~= nil then
					settleUnlessBusy(userId)
					rows[#rows + 1] = userId
				end
			end
			table.sort(rows)
			return rows
		end

		local function fellowshipSettle(userId: number): string?
			if deps.fellowshipRecords == nil or deps.realmFor(userId) == nil then
				return nil
			end
			reconciledUsers[userId] = true
			return settleUnlessBusy(userId)
		end

		return table.freeze({
			createFellowship = createFellowship,
			fellowshipInvite = fellowshipInvite,
			pendingFellowshipInvite = pendingFellowshipInvite,
			answerFellowshipInvite = answerFellowshipInvite,
			fellowshipMemberIntent = fellowshipMemberIntent,
			bankMembership = bankMembership,
			fellowshipProjection = fellowshipProjection,
			fellowshipAudience = fellowshipAudience,
			fellowshipNoticed = fellowshipNoticed,
			fellowshipSeen = function(actorUserId: number): FellowshipResponse
				local membership = membershipOf(actorUserId, false)
				local cached = if membership ~= nil then host.cachedRecord(membership.fellowshipId) else nil
				if membership ~= nil and cached == nil then
					local loaded = loadRecord(membership.fellowshipId, false)
					cached = if loaded.ok then loaded.state else nil
				end
				if
					cached == nil
					or cached.stewardUserId ~= actorUserId
					or deps.clock() - cached.stewardSeenAtSec < config.seenRefreshSec
				then
					return { ok = true, state = nil, replayed = false, reason = nil }
				end
				return fellowshipMemberIntent(actorUserId, "seen", nil)
			end,
			fellowshipSettle = fellowshipSettle,
			fellowshipEnsureSettled = function(userId: number)
				if not reconciledUsers[userId] then
					fellowshipSettle(userId)
				end
			end,
			forgetPlayer = function(userId: number)
				reconciledUsers[userId] = nil
				pendingGuildInviteByUser[userId] = nil
				host.forget(userId)
			end,
		})
	end

	return table.freeze({ create = create })
end

return table.freeze({ configure = configure })
