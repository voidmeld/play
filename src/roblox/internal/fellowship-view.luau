--!strict

local Fellowship = require("../../core/social/fellowship")
local Homes = require("../../core/social/guildhome")
local Views = require("./social-views")

type Request = {
	read state: Fellowship.State,
	read viewerUserId: number,
	read visible: { number },
	read slots: () -> { Homes.Slot }?,
	read nowSec: number,
	read stewardAbsenceSec: number,
	read realmFor: (number) -> string?,
}

return function(request: Request): Views.FellowshipView
	local state, viewerUserId = request.state, request.viewerUserId
	local shown: { [number]: boolean } = { [viewerUserId] = true }
	for _, userId in request.visible do
		shown[userId] = true
	end
	local officers: { [number]: boolean } = {}
	for _, userId in state.officers do
		officers[userId] = true
	end
	local stewardUserId, creed = state.stewardUserId, state.creed
	local isSteward, viewerOfficer = viewerUserId == stewardUserId, officers[viewerUserId] == true
	local members: { Views.FellowshipMemberView } = {}
	for _, member in state.members do
		local userId = member.userId
		if shown[userId] then
			local officer = officers[userId] == true
			local another, steward = userId ~= viewerUserId, userId == stewardUserId
			table.insert(
				members,
				table.freeze({
					userId = userId,
					displayName = member.name,
					steward = steward,
					officer = officer,
					present = request.realmFor(userId) ~= nil,
					canRemove = another and (isSteward or viewerOfficer and not steward and not officer),
					canPromote = isSteward and another,
					canAppoint = isSteward and another and not officer,
					canDemote = isSteward and another and officer,
				})
			)
		end
	end
	local audit: { Views.StewardAuditView } = {}
	for index, entry in state.audit do
		audit[index] = table.freeze({ userId = entry.userId, fromUserId = entry.fromUserId, atSec = entry.atSec })
	end
	local label: string | false = false
	for _, slot in request.slots() or {} do
		if slot.id == state.homeSlotId then
			label = slot.label
			break
		end
	end
	local view: Views.FellowshipView = {
		fellowshipId = state.fellowshipId,
		nameId = state.nameId,
		realmId = state.realmId,
		home = table.freeze({ slotId = state.homeSlotId, label = label }),
		foundedAtSec = state.foundedAtSec,
		stewardUserId = stewardUserId,
		viewerUserId = viewerUserId,
		isSteward = isSteward,
		isOfficer = viewerOfficer,
		creed = if creed.pace ~= nil
			then { pursuits = creed.pursuits, pace = creed.pace, welcome = creed.welcome }
			else false,
		canSetCreed = isSteward or viewerOfficer,
		canClaim = viewerOfficer and request.nowSec - state.stewardSeenAtSec >= request.stewardAbsenceSec,
		audit = table.freeze(audit),
		revision = state.revision,
		members = table.freeze(members),
	}
	return table.freeze(view)
end
