--!strict

local Formation = require("../../core/social/formation")
local Ops = require("./social-ops")
local Records = require("../social-records")
local SocialHost = require("../social-host")
local Transfer = require("../profile-transfer")

type State = Formation.State
type Settled = { read ok: boolean, read state: State?, read replayed: boolean, read reason: string? }
type Charge = (number, string) -> Transfer.Result
type Fee = { read hold: Charge, read commit: Charge, read refund: Charge }

local function settled(state: State?): Settled
	return { ok = true, state = state, replayed = false, reason = nil }
end

local function returned(result: Transfer.Result): boolean
	return result.ok or (result.outcome == "rejected" and result.reason == "fee_not_held")
end

local function create(
	records: Records.Service,
	fee: Fee,
	clock: () -> number,
	host: SocialHost.Host,
	newEventId: () -> string,
	notify: (string) -> (),
	formationOfUser: { [number]: string }
)
	local function apply(formationId: string, event: Formation.EventDraft): Records.FormationResult
		event.eventId = event.eventId or newEventId()
		return records.applyFormation(formationId, event)
	end

	local function seat(state: State)
		for _, founder in state.founders do
			local confirmed = Ops.confirmSeat(records, founder.userId, state.fellowshipId)
			if confirmed.ok and confirmed.membership ~= nil then
				host.adopt(founder.userId, confirmed.membership)
			end
		end
	end

	local function refund(proposerId: number, formationId: string): (boolean, Transfer.Result)
		local result = fee.refund(proposerId, formationId)
		return returned(result), result
	end

	local function settleFee(formationId: string, state: State): (boolean, State)
		if state.phase == "completed" then
			return fee.commit(state.initiatorId, formationId).ok == true, state
		elseif state.phase ~= "cancelled" or state.feeState == "refunded" then
			return true, state
		elseif not refund(state.initiatorId, formationId) then
			return false, state
		elseif state.feeState ~= "held" then
			return true, state
		end
		local marked = apply(formationId, { kind = "fee_refunded", expectedRevision = state.revision })
		if marked.ok then
			return true, marked.state
		end
		return marked.reason == "nothing_to_refund" or marked.reason == "revision_conflict", state
	end

	local function abandon(proposerId: number, formationId: string): Settled
		local cleared, result = refund(proposerId, formationId)
		if not cleared then
			return Ops.refused(result.reason or "fee_unavailable")
		end
		local outcome = records.clearProposerFormation(proposerId, formationId)
		return if outcome.ok then settled(nil) else Ops.refused(outcome.reason or "formation_unavailable")
	end

	local function settle(proposerId: number): Settled
		local pointer = records.readProposerFormation(proposerId)
		local formationId = pointer.formationId
		if not pointer.ok or formationId == nil then
			return settled(nil)
		end
		local read = records.readFormation(formationId)
		if not read.ok then
			return if read.reason == "formation_unknown" then abandon(proposerId, formationId) else read
		end
		local state = read.state
		if state.phase == "forming" and clock() >= state.expiresAtSec then
			local swept = apply(formationId, { kind = "sweep", expectedRevision = state.revision })
			state = if swept.ok then swept.state else records.readFormation(formationId).state or state
		end
		if state.phase == "forming" then
			return settled(state)
		end
		if state.phase == "completed" and state.feeState == "consumed" then
			local founded = records.read(state.fellowshipId)
			if not founded.ok then
				if founded.reason == "fellowship_unknown" then
					founded = records.foundFromFormation(state)
				end
				if not founded.ok and founded.reason ~= "fellowship_exists" then
					return Ops.refused(founded.reason)
				end
				seat(state)
				notify(state.fellowshipId)
			end
		end
		local paid, final = settleFee(formationId, state)
		if paid then
			records.clearProposerFormation(proposerId, formationId)
			for _, founder in final.founders do
				if formationOfUser[founder.userId] == formationId then
					formationOfUser[founder.userId] = nil
				end
			end
		end
		return settled(final)
	end

	local function claim(state: State): (number?, () -> ())
		local claims: { { userId: number, membership: Records.Membership } } = {}
		local function release()
			for _, held in claims do
				records.releaseMembership(held.userId, held.membership)
			end
		end
		for _, founder in state.founders do
			local outcome = records.claimMembership(founder.userId, state.fellowshipId)
			if not outcome.ok or outcome.membership == nil then
				return founder.userId, release
			end
			table.insert(claims, { userId = founder.userId, membership = outcome.membership })
		end
		return nil, release
	end

	return {
		records = records,
		fee = fee,
		apply = apply,
		act = function(formationId: string, kind: string, revision: number, actorUserId: number)
			return apply(formationId, { kind = kind, expectedRevision = revision, actorUserId = actorUserId })
		end,
		refund = refund,
		seat = seat,
		settle = settle,
		claim = claim,
		expired = function(proposerId: number): Settled
			settle(proposerId)
			return Ops.refused("formation_expired")
		end,
		ofProposer = function(actorUserId: number): (string?, State?)
			local pointer = records.readProposerFormation(actorUserId)
			if not pointer.ok or pointer.formationId == nil then
				return nil, nil
			end
			return pointer.formationId, records.readFormation(pointer.formationId).state
		end,
	}
end

export type Charter = typeof(create(...))

return table.freeze({ create = create })
