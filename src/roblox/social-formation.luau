--!strict

local Charters = require("./internal/formation-charter")
local FellowshipFormationCoreTypes = require("../core/social/formation")
local GroupCoreTypes = require("../core/social/group")
local Homes = require("../core/social/guildhome")
local Ops = require("./internal/social-ops")
local RecordsTypes = require("./social-records")
local SocialHost = require("./social-host")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")
local Views = require("./internal/social-views")

export type FeePort = {
	read hold: (number, string) -> Transfer.Result,
	read commit: (number, string) -> Transfer.Result,
	read refund: (number, string) -> Transfer.Result,
}
export type FormationInviteView = Views.FormationInviteView
export type FounderView = Views.FounderView
export type ActiveFormationView = Views.ActiveFormationView
export type FormationView = Views.FormationView

type RecordService = RecordsTypes.Service
type FormationState = FellowshipFormationCoreTypes.State
export type FormationResponse = {
	read ok: boolean,
	read state: FormationState?,
	read replayed: boolean,
	read reason: string?,
	read fellowshipId: string?,
	read founderUserId: number?,
}
export type Dependencies = {
	read fellowshipRecords: RecordService?,
	read realmFor: (number) -> string?,
	read clock: () -> number,
	read guildHomeCatalog: (() -> unknown)?,
	read relationsFor: ((number, { number }, number) -> GroupCoreTypes.Relations?)?,
	read guildFee: FeePort?,
}

export type Service = {
	read start: (number, string) -> FormationResponse,
	read invite: (number, number) -> FormationResponse,
	read answer: (number, string) -> FormationResponse,
	read complete: (number) -> FormationResponse,
	read projection: (number) -> FormationView | false,
	read settle: (number) -> FormationResponse,
}

export type Config = {
	read slotFor: (unknown, unknown) -> Homes.Slot?,
	read admit: (unknown, unknown, unknown, GroupCoreTypes.Authority?) -> GroupCoreTypes.Decision,
	read requiredFounders: number,
	read fee: number,
	read proposerFallback: string,
}
export type API = {
	read create: (Dependencies, SocialHost.Host, (number) -> string?, () -> string, (string) -> ()) -> Service,
}
local function configure(config: Config): API
	config = table.freeze(table.clone(config))
	assert(Value.whole(config.requiredFounders, 1, 9007199254740991) ~= nil, "invalid founder bound")
	assert(Value.whole(config.fee, 0, 9007199254740991) ~= nil, "invalid formation fee")

	local function create(
		deps: Dependencies,
		host: SocialHost.Host,
		memberNameFor: (number) -> string?,
		newEventId: () -> string,
		notifyFellowship: (string) -> ()
	): Service
		local settle, membershipOf = host.settle, host.membershipOf
		local inviteByUser: { [number]: { formationId: string, proposerId: number } } = {}
		local formationOfUser: { [number]: string } = {}

		local function refuse(reason: string): FormationResponse
			return Ops.refused(reason)
		end

		local records, fee = deps.fellowshipRecords, deps.guildFee
		local charter = if records == nil or fee == nil
			then nil
			else Charters.create(records, fee, deps.clock, host, newEventId, notifyFellowship, formationOfUser)

		local function whenReady(actorUserId: number, body: (Charters.Charter) -> FormationResponse): FormationResponse
			local ready = charter
			return if ready == nil
				then refuse("formation_unavailable")
				else host.serially(actorUserId, function(): FormationResponse
					return body(ready)
				end)
		end

		local function startFormation(actorUserId: number, nameId: string): FormationResponse
			return whenReady(actorUserId, function(charter: Charters.Charter): FormationResponse
				local records = charter.records
				local realmId, name = deps.realmFor(actorUserId), memberNameFor(actorUserId)
				if realmId == nil or name == nil or settle(actorUserId) ~= nil then
					return refuse("creation_denied")
				end
				local catalog = deps.guildHomeCatalog
				local slot = if catalog ~= nil then config.slotFor(catalog(), realmId) else nil
				if slot == nil then
					return refuse("charter_requires_home_hub")
				end
				local settled = charter.settle(actorUserId)
				local existing = records.readProposerFormation(actorUserId)
				if not settled.ok or (existing.ok and existing.formationId ~= nil) then
					local forming = settled.state ~= nil and settled.state.phase == "forming"
					return refuse(if forming then "formation_active" else "formation_settling")
				end
				local formationId = newEventId()
				if not records.setProposerFormation(actorUserId, formationId).ok then
					return refuse("formation_unavailable")
				end
				local held = charter.fee.hold(actorUserId, formationId)
				if not held.ok then
					if held.outcome == "rejected" then
						records.clearProposerFormation(actorUserId, formationId)
					end
					return refuse(held.reason or "fee_unavailable")
				end
				local started = records.startFormation({
					formationId = formationId,
					nameId = nameId,
					realmId = realmId,
					homeSlotId = slot.id,
					initiatorId = actorUserId,
					initiatorName = name,
				})
				if not started.ok then
					if charter.refund(actorUserId, formationId) then
						records.clearProposerFormation(actorUserId, formationId)
					end
					return started
				end
				local marked = charter.act(formationId, "fee_held", started.state.revision, actorUserId)
				if marked.ok then
					formationOfUser[actorUserId] = formationId
					return marked
				end
				local seen = records.readFormation(formationId)
				if seen.ok and seen.state.phase == "forming" then
					if seen.state.feeState == "held" then
						formationOfUser[actorUserId] = formationId
						return seen
					end
					charter.act(formationId, "cancel", seen.state.revision, actorUserId)
				end
				charter.settle(actorUserId)
				return marked
			end)
		end

		local function admission(
			state: FormationState,
			inviter: number,
			candidate: number,
			consenting: boolean
		): string?
			local decision = Ops.admission(config.admit, {
				groupId = state.formationId,
				realmId = state.realmId,
				members = state.founders,
				inviterUserId = inviter,
				candidateUserId = candidate,
				accepting = consenting,
				nowSec = deps.clock(),
				realmFor = deps.realmFor,
				relationsFor = deps.relationsFor,
				mayInvite = function(userId: number): boolean
					return userId == state.initiatorId
				end,
			})
			return if decision.ok then nil else assert(decision.reason)
		end

		local function formationInvite(actorUserId: number, targetUserId: number): FormationResponse
			return whenReady(actorUserId, function(charter: Charters.Charter): FormationResponse
				local formationId, state = charter.ofProposer(actorUserId)
				if formationId == nil or state == nil or state.phase ~= "forming" then
					return refuse("formation_unknown")
				elseif deps.realmFor(targetUserId) ~= state.realmId then
					return refuse("realm_mismatch")
				elseif memberNameFor(targetUserId) == nil then
					return refuse("name_unavailable")
				elseif membershipOf(targetUserId, true) ~= nil then
					return refuse("already_member")
				end
				local denied = admission(state, actorUserId, targetUserId, false)
				if denied ~= nil then
					return refuse(denied)
				end
				local result = charter.apply(formationId, {
					kind = "invite",
					expectedRevision = state.revision,
					actorUserId = actorUserId,
					targetUserId = targetUserId,
					targetRealmId = state.realmId,
				})
				if result.ok and result.state.phase ~= "forming" then
					return charter.expired(actorUserId)
				elseif result.ok then
					inviteByUser[targetUserId] = { formationId = formationId, proposerId = actorUserId }
				end
				return result
			end)
		end

		local function routeFor(charter: Charters.Charter, actorUserId: number, kind: string): string?
			local pending = inviteByUser[actorUserId]
			local invitedTo = if pending ~= nil then pending.formationId else nil
			return if kind == "withdraw"
				then formationOfUser[actorUserId] or (charter.ofProposer(actorUserId)) or invitedTo
				else invitedTo
		end

		local function formationAnswer(actorUserId: number, kind: string): FormationResponse
			return whenReady(actorUserId, function(charter: Charters.Charter): FormationResponse
				local formationId = routeFor(charter, actorUserId, kind)
				if formationId == nil then
					return refuse("invite_unknown")
				end
				local read = charter.records.readFormation(formationId)
				if not read.ok then
					return read
				end
				local state = read.state
				local event: FellowshipFormationCoreTypes.EventDraft =
					{ kind = kind, expectedRevision = state.revision, actorUserId = actorUserId }
				if kind == "consent" then
					local name = memberNameFor(actorUserId)
					if name == nil then
						return refuse("name_unavailable")
					elseif settle(actorUserId) ~= nil then
						return refuse("already_member")
					end
					local realmId = deps.realmFor(actorUserId)
					if realmId == state.realmId and table.find(state.invited, actorUserId) ~= nil then
						local denied = admission(state, state.initiatorId, actorUserId, true)
						if denied ~= nil then
							return refuse(denied)
						end
					end
					event.actorRealmId = realmId
					event.actorName = name
				end
				local result = charter.apply(formationId, event)
				if not result.ok then
					return result
				end
				local pending = inviteByUser[actorUserId]
				if pending ~= nil and pending.formationId == formationId then
					inviteByUser[actorUserId] = nil
				end
				if kind == "consent" and result.state.phase == "forming" then
					formationOfUser[actorUserId] = formationId
					return result
				end
				if formationOfUser[actorUserId] == formationId then
					formationOfUser[actorUserId] = nil
				end
				if kind == "consent" then
					return charter.expired(result.state.initiatorId)
				end
				local settled = charter.settle(result.state.initiatorId).state
				return {
					ok = true,
					state = if settled ~= nil and settled.formationId == formationId then settled else result.state,
					replayed = result.replayed,
					reason = nil,
				}
			end)
		end

		local function completeFormation(actorUserId: number): FormationResponse
			return whenReady(actorUserId, function(charter: Charters.Charter): FormationResponse
				local records = charter.records
				local formationId, state = charter.ofProposer(actorUserId)
				if formationId == nil or state == nil then
					return refuse("formation_unknown")
				end
				if state.phase == "forming" and #state.founders == config.requiredFounders then
					local unavailable, release = charter.claim(state)
					if unavailable ~= nil then
						release()
						return {
							ok = false,
							state = nil,
							replayed = false,
							reason = "founder_unavailable",
							founderUserId = unavailable,
						}
					end
					local done = charter.act(formationId, "complete", state.revision, actorUserId)
					local landed = if done.ok then done else records.readFormation(formationId)
					if not landed.ok then
						return done
					end
					if landed.state.phase ~= "completed" then
						release()
						return if done.ok then charter.expired(actorUserId) else done
					end
					state = landed.state
				end
				if state.phase ~= "completed" then
					return refuse(if state.phase == "forming" then "founders_missing" else "formation_closed")
				end
				local founded = records.foundFromFormation(state)
				if not founded.ok and founded.reason ~= "fellowship_exists" then
					return founded
				end
				charter.seat(state)
				charter.settle(actorUserId)
				notifyFellowship(state.fellowshipId)
				return { ok = true, state = state, replayed = false, reason = nil, fellowshipId = state.fellowshipId }
			end)
		end

		local function formationProjection(userId: number): FormationView | false
			if charter == nil then
				return false
			end
			local formationId: string?, state: FormationState? = formationOfUser[userId], nil
			if formationId == nil then
				formationId, state = charter.ofProposer(userId)
			else
				state = charter.records.readFormation(formationId).state
			end
			local invite = inviteByUser[userId]
			local incoming: FormationInviteView | false = false
			if invite ~= nil then
				local read = charter.records.readFormation(invite.formationId)
				if read.ok and read.state.phase == "forming" then
					incoming = table.freeze({
						formationId = invite.formationId,
						nameId = read.state.nameId,
						proposerName = memberNameFor(invite.proposerId) or config.proposerFallback,
					})
				end
			end
			if state == nil then
				local empty: FormationView = { active = false, incoming = incoming, feeCopper = config.fee }
				return table.freeze(empty)
			end
			local founders: { FounderView } = {}
			for _, founder in state.founders do
				founders[#founders + 1] = table.freeze({ userId = founder.userId, displayName = founder.name })
			end
			local active, proposer, needed =
				state.phase == "forming", state.initiatorId == userId, config.requiredFounders - #state.founders
			return table.freeze({
				active = active,
				phase = state.phase,
				formationId = formationId,
				nameId = state.nameId,
				founders = table.freeze(founders),
				invitedCount = #state.invited,
				needed = needed,
				expiresAtSec = state.expiresAtSec,
				feeCopper = config.fee,
				feeState = state.feeState,
				isProposer = proposer,
				canComplete = proposer and active and needed == 0,
				incoming = incoming,
			})
		end

		return table.freeze({
			start = startFormation,
			invite = formationInvite,
			answer = formationAnswer,
			complete = completeFormation,
			projection = formationProjection,
			settle = function(proposerId: number): FormationResponse
				return if charter ~= nil then charter.settle(proposerId) else refuse("formation_unavailable")
			end,
		})
	end

	return table.freeze({ create = create })
end

return table.freeze({ configure = configure })
