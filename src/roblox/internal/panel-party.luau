--!strict

local Party = require("../social-party")
local Pen = require("./panel-pen")
local Rally = require("../../core/social/rally")
local Types = require("./panel-types")
local Warband = require("../social-warband")

type Candidates = { Party.CandidateView }
type Rallies = { read [number]: Rally.Row }

local REPORT_POINTER = "To report someone, open the Roblox menu (Esc or ☰) and choose Report."

local View = {}

function View.without(candidates: Candidates, members: { read [number]: { read userId: number } }): Candidates
	local ids: { [number]: boolean } = {}
	for _, member in members do
		ids[member.userId] = true
	end
	local result: Candidates = {}
	for _, candidate in candidates do
		if not ids[candidate.userId] then
			table.insert(result, candidate)
		end
	end
	return result
end

function View.report(pen: Pen.Pen, key: string)
	pen.label(key, pen.t("ReportPointer", REPORT_POINTER))
end

function View.source(pen: Pen.Pen, source: "nearby" | "recent"): string
	return if source == "nearby" then pen.t("source.nearby", "Nearby") else pen.t("source.recent", "Recent Ally")
end

function View.inviteable(projection: Types.Projection): Candidates?
	local candidates, party = projection.candidates or {}, projection.party
	if type(party) ~= "table" then
		return candidates
	end
	return if party.leaderUserId == party.viewerUserId then View.without(candidates, party.members) else nil
end

local function roster(pen: Pen.Pen, party: Party.PartyView)
	local t, act, actOn, selectAlly = pen.t, pen.act, pen.actOn, pen.host.selectAlly
	pen.note("PartyHeading", "Group Members")
	local isLeader = party.leaderUserId == party.viewerUserId
	if not isLeader or #party.members > 2 then
		act("Leave", "Leave group", { kind = "party_leave" })
	end
	if isLeader then
		act("Disband", "Disband group", { kind = "party_disband" })
	end
	local transfer = party.leaderTransfer
	if type(transfer) == "table" and transfer.canAccept then
		pen.note("LeaderTransfer", "Your group leader offered you leadership. Accept within 30 seconds.")
		act("AcceptLeaderTransfer", "Accept group leadership", { kind = "party_accept_leader_transfer" })
	end
	for _, member in party.members do
		local userId, displayName = member.userId, member.displayName
		local role = if member.leader then t("role.leader", "Leader") else t("role.member", "Member")
		pen.member("Member_" .. userId, displayName, role, member.present)
		if selectAlly ~= nil then
			pen.button("TargetAlly_" .. userId, t("TargetAlly", "Target %s", displayName), function()
				selectAlly(userId)
			end)
		end
		if member.canPromote then
			actOn("Promote", "party_transfer_leader", userId, "Make %s Leader", displayName)
		end
		if member.canRemove then
			actOn("Remove", "party_remove", userId, "Remove %s", displayName)
		end
		if userId ~= party.viewerUserId then
			pen.safety(userId, displayName)
		end
	end
	View.report(pen, "PartyReportPointer")
end

local function board(pen: Pen.Pen, rallies: Rallies, joined: string | false | nil, grouped: boolean)
	local t, name = pen.t, pen.name
	pen.note("RallyHeading", "Realm rallies")
	local joinedLabel = t("RallyGone", "Your rally is no longer available.")
	local listed = false
	for _, rally in rallies do
		local title, place, objectiveId =
			name("rally.", rally.titleId), name("place.", rally.landmarkId), rally.objectiveId
		if title == nil or place == nil then
			continue
		end
		listed = true
		if objectiveId == joined then
			joinedLabel = t("RallyJoined", "Rally joined · %s · %s", title, place)
		else
			local intent: Types.Intent = { kind = "rally_join", objectiveId = objectiveId }
			pen.push("Rally_" .. objectiveId, t("RallyJoin", "Join %s · %s", title, place), intent)
		end
	end
	if joined ~= nil and joined ~= false then
		pen.label("RallyJoined", joinedLabel)
		pen.act("RallyLeave", "Leave rally", { kind = "rally_leave" })
	elseif not listed then
		pen.label(
			"RallyGuidance",
			if grouped
				then t("RallyGuidanceGroup", "No active rallies in this area. You can still adventure with your group.")
				else t(
					"RallyGuidance",
					"No active rallies in this area. Meet nearby realm allies to form a group."
				)
		)
	end
end

local function warbands(pen: Pen.Pen, warband: Warband.Projection, rallies: Rallies, grouped: boolean)
	local t, note, noteFor, act, actFor, push = pen.t, pen.note, pen.noteFor, pen.act, pen.actFor, pen.push
	local places: { [string]: string } = {}
	for _, rally in rallies do
		places[rally.objectiveId] = places[rally.objectiveId] or pen.name("place.", rally.landmarkId)
	end
	local function destination(objectiveId: string): string
		return places[objectiveId] or t("WarbandInactive", "Order location currently inactive")
	end
	local function command(kind: string, targetUserId: number?, objectiveId: string?): Types.Intent
		return {
			kind = "warband_command",
			command = kind,
			targetUserId = targetUserId or 0,
			expectedRevision = warband.revision,
			objectiveId = objectiveId or "",
		}
	end
	note("WarbandHeading", "Warband coordination")
	if warband.warbandId == nil and not warband.isLeader then
		pen.label(
			"WarbandGuidance",
			if grouped
				then t("WarbandGuidance", "Your group leader can form a warband or accept an invitation.")
				else t("WarbandGuidanceSolo", "Form a group with realm allies to join a warband.")
		)
	end
	if warband.canAccept then
		act("WarbandAccept", "Accept whole-group invitation", command("accept"))
	end
	if warband.warbandId == nil then
		if warband.isLeader then
			for _, host in warband.rallyHosts or {} do
				local userId, objectiveId = host.leaderUserId, host.objectiveId
				local intent, place = command("request_invite", userId, objectiveId), destination(objectiveId)
				actFor("WarbandRequest", userId, intent, "Request invitation · %s · %s", host.leaderName, place)
			end
			act("WarbandFound", "Form warband with this group", command("found"))
		end
		return
	end
	note("WarbandCredit", "Groups keep their own combat, loot and earned credit.")
	for _, unit in warband.units do
		local id, leaderUserId, leaderName = unit.partyId, unit.leaderUserId, unit.leaderName
		local role = if unit.commander
			then t("role.commander", "Commander")
			elseif unit.assistant then t("role.assistant", "Assistant")
			else t("role.groupLeader", "Group leader")
		local present = pen.presence(unit.connected)
		noteFor("WarbandUnit", id, "%s · %s · %d members · %s", leaderName, role, unit.members, present)
		if warband.isCommander and not unit.commander then
			local appoint = if unit.assistant
				then t("WarbandDismiss", "Dismiss assistant")
				else t("WarbandAppoint", "Appoint assistant")
			push("WarbandAssistant_" .. id, appoint, command("assistant", leaderUserId))
			actFor("WarbandTransfer", id, command("transfer", leaderUserId), "Offer command to %s", leaderName)
			actFor("WarbandRemove", id, command("remove", leaderUserId), "Remove this group")
		end
	end
	if warband.canAcceptTransfer then
		act("WarbandAcceptTransfer", "Accept warband command", command("accept_transfer"))
	end
	if warband.isLeader then
		act("WarbandLeave", "Leave warband with this group", command("leave"))
	end
	local order = warband.order
	if order ~= nil then
		pen.label("WarbandOrder", order.kind .. " · " .. destination(order.objectiveId))
	end
	if warband.rallyObjectiveId ~= nil then
		note("WarbandRally", "Shared rally · %s", destination(warband.rallyObjectiveId))
	end
	if warband.targetObjectiveId ~= nil then
		note("WarbandTarget", "Target marker · %s", destination(warband.targetObjectiveId))
	end
	if not warband.canCommand then
		return
	end
	local function invite(key: string, userId: number, leaderName: string)
		push(key .. userId, t("WarbandInvite", "Invite %s's group", leaderName), command("invite", userId))
	end
	for _, request in warband.requests or {} do
		local userId, leaderName, place = request.leaderUserId, request.leaderName, destination(request.objectiveId)
		noteFor("WarbandRequestFrom", userId, "%s requests a group invitation at %s", leaderName, place)
		invite("WarbandRequestedInvite_", userId, leaderName)
	end
	for _, candidate in pen.projection.candidates or {} do
		invite("WarbandInvite_", candidate.userId, candidate.displayName)
	end
	for _, rally in rallies do
		local objectiveId = rally.objectiveId
		local title = pen.name("rally.", rally.titleId) or rally.titleId
		for _, verb in { "Attack", "Defend", "Regroup", "NeedAid" } do
			local label = t("order." .. verb, if verb == "NeedAid" then "Need Aid" else verb) .. " · " .. title
			push("WarbandOrder_" .. verb .. "_" .. objectiveId, label, command("order:" .. verb, nil, objectiveId))
		end
		local shared = t("WarbandSetRally", "Set shared rally · %s", title)
		push("WarbandRally_" .. objectiveId, shared, command("rally", nil, objectiveId))
		actFor("WarbandMarker", objectiveId, command("marker", nil, objectiveId), "Mark target · %s", title)
	end
end

function View.draw(pen: Pen.Pen)
	local projection = pen.projection
	local incoming, party, warband = projection.incoming, projection.party, projection.warband
	local rallies, grouped = projection.rallies or {}, type(party) == "table"
	if type(incoming) == "table" then
		pen.note("Incoming", "%s invited you to a group.", incoming.inviterName)
		pen.act("Accept", "Accept group invitation", { kind = "party_accept" })
		pen.act("Decline", "Decline group invitation", { kind = "party_decline" })
	end
	if type(party) == "table" then
		roster(pen, party)
	end
	local candidates = View.inviteable(projection)
	if type(warband) == "table" and warband.available then
		warbands(pen, warband, rallies, grouped)
	end
	if candidates ~= nil then
		pen.note("CandidatesHeading", "Nearby & Recent Realm Allies")
		for _, candidate in candidates do
			local source = View.source(pen, candidate.source)
			pen.actOn("Invite", "party_invite", candidate.userId, "Invite %s · %s", candidate.displayName, source)
		end
	end
	board(pen, rallies, projection.joinedRallyObjectiveId, grouped)
end

return table.freeze(View)
