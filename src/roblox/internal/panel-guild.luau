--!strict

local Party = require("../social-party")
local PartyView = require("./panel-party")
local Pen = require("./panel-pen")
local Types = require("./panel-types")
local Views = require("./social-views")

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

local View = {}

function View.founded(epochSec: number?): string?
	if type(epochSec) ~= "number" or epochSec < 0 or epochSec ~= math.floor(epochSec) then
		return nil
	end
	local days = math.floor(epochSec / 86400) + 719468
	local era = math.floor(days / 146097)
	local dayOfEra = days - era * 146097
	local yearOfEra = math.floor(
		(dayOfEra - math.floor(dayOfEra / 1460) + math.floor(dayOfEra / 36524) - math.floor(dayOfEra / 146096)) / 365
	)
	local dayOfYear = dayOfEra - (365 * yearOfEra + math.floor(yearOfEra / 4) - math.floor(yearOfEra / 100))
	local monthPrime = math.floor((5 * dayOfYear + 2) / 153)
	local day = dayOfYear - math.floor((153 * monthPrime + 2) / 5) + 1
	local month = if monthPrime < 10 then monthPrime + 3 else monthPrime - 9
	local year = yearOfEra + era * 400 + (if month <= 2 then 1 else 0)
	return ("%s %d, %d"):format(MONTHS[month], day, year)
end

function View.creedText(content: Types.Content, value: Types.CreedDraft | false | nil): string
	local text = content.text
	local none = Pen.say(text, "creed.none", "No creed set")
	if not value or value.pursuits == nil or value.pace == nil or value.welcome == nil then
		return none
	end
	local pursuits: { string } = {}
	for _, id in value.pursuits do
		local label = text["pursuit." .. id]
		if label == nil then
			return none
		end
		table.insert(pursuits, label)
	end
	local pace, welcome = text["pace." .. value.pace], text["welcome." .. value.welcome]
	if pace == nil or welcome == nil then
		return none
	end
	return ("%s · %s · %s"):format(table.concat(pursuits, ", "), pace, welcome)
end

function View.creedNext(content: Types.Content, value: Types.CreedDraft | false | nil, field: string): Types.Creed
	local orders = content.creed
	local draft: Types.CreedDraft = value or {}
	local out: Types.Creed = {
		pursuits = table.clone(draft.pursuits or orders.default.pursuits),
		pace = draft.pace or orders.default.pace,
		welcome = draft.welcome or orders.default.welcome,
	}
	if field == "pace" then
		out.pace = Pen.cycle(orders.paces, out.pace)
	elseif field == "welcome" then
		out.welcome = Pen.cycle(orders.welcomes, out.welcome)
	else
		local chosen = table.find(out.pursuits, field)
		if chosen ~= nil then
			if #out.pursuits > 1 then
				table.remove(out.pursuits, chosen)
			end
		elseif #out.pursuits < 3 then
			table.insert(out.pursuits, field)
		else
			out.pursuits = { field }
		end
	end
	return out
end

function View.inviteable(projection: Types.Projection): { Party.CandidateView }?
	local fellowship = projection.fellowship
	if type(fellowship) ~= "table" or not fellowship.isSteward then
		return nil
	end
	return PartyView.without(projection.candidates or {}, fellowship.members)
end

local function guildName(pen: Pen.Pen, nameId: string | false): string
	return (if nameId == false then nil else pen.name("guild.", nameId)) or pen.t("guild.unnamed", "Unnamed Guild")
end

local function foundable(pen: Pen.Pen, kind: "fellowship_create" | "formation_start")
	for _, nameId in pen.content.guildNames do
		pen.actFor("GuildFound", nameId, { kind = kind, nameId = nameId }, "Found the %s", guildName(pen, nameId))
	end
end

local function charter(pen: Pen.Pen, formation: Views.FormationView)
	local note, act, invite = pen.note, pen.act, formation.incoming
	if type(invite) == "table" then
		local name = guildName(pen, invite.nameId)
		note("FormationIncoming", "%s asks you to be a founder of the %s.", invite.proposerName, name)
		act("FormationConsent", "Sign the guild charter", { kind = "formation_consent" })
		act("FormationDecline", "Decline charter", { kind = "formation_decline" })
	end
	if formation.active then
		local pattern = "Forming the %s · %d founders · %d fee held until the guild is founded"
		local name = guildName(pen, formation.nameId)
		note("FormationStatus", pattern, name, #formation.founders, formation.feeCopper)
		for _, founder in formation.founders do
			pen.noteFor("FormationFounder", founder.userId, "Founder · %s", founder.displayName)
		end
		if formation.isProposer then
			local open = formation.needed > formation.invitedCount
			for _, candidate in if open then pen.projection.candidates or {} else {} do
				local userId, displayName = candidate.userId, candidate.displayName
				pen.actOn("FormationInvite", "formation_invite", userId, "Invite %s as a founder", displayName)
			end
			if formation.canComplete then
				act("FormationComplete", "Found guild", { kind = "formation_complete" })
			end
		end
		act("FormationWithdraw", "Withdraw and refund the fee", { kind = "formation_withdraw" })
		return
	elseif formation.phase == "cancelled" then
		note("FormationCancelled", "The founding was cancelled. The fee is returned to the proposer.")
	end
	if type(invite) ~= "table" then
		local none = "You have no guild. Found one with founders and a %d fee."
		pen.label("GuildNone", pen.t("GuildNoneFormation", none, formation.feeCopper))
		foundable(pen, "formation_start")
	end
end

local function hall(pen: Pen.Pen, fellowship: Views.FellowshipView)
	local t, note, act, actOn, content = pen.t, pen.note, pen.act, pen.actOn, pen.content
	pen.label("GuildName", guildName(pen, fellowship.nameId))
	local home, founded = fellowship.home.label, View.founded(fellowship.foundedAtSec)
	local banner = if home ~= false
		then t("GuildHome", "Banner · %s", home)
		else t("GuildHomeDefault", "Banner · home settlement")
	local since = if founded ~= nil
		then t("GuildFounded", "Founded %s", founded)
		else t("GuildFoundedUnknown", "Founded long ago")
	pen.label("GuildHome", banner .. " · " .. since)
	note("GuildCreed", "Creed · %s", View.creedText(content, fellowship.creed))
	if fellowship.canSetCreed then
		local function creed(id: string): Types.Intent
			local chosen = View.creedNext(content, fellowship.creed, id)
			return {
				kind = "fellowship_creed",
				pursuits = chosen.pursuits,
				pace = chosen.pace,
				welcome = chosen.welcome,
			}
		end
		for _, id in content.creed.pursuits do
			pen.actFor("GuildCreedPursuit", id, creed(id), "Pursuit · %s", pen.name("pursuit.", id) or id)
		end
		act("GuildCreedPace", "Change pace", creed("pace"))
		act("GuildCreedWelcome", "Change welcome", creed("welcome"))
	end
	local memberNames: { [number]: string } = {}
	for _, member in fellowship.members do
		local userId, displayName = member.userId, member.displayName
		memberNames[userId] = displayName
		local role = if member.steward
			then t("role.steward", "Steward")
			elseif member.officer then t("role.officer", "Officer")
			else t("role.member", "Member")
		pen.member("GuildMember_" .. userId, displayName, role, member.present)
		if member.canRemove then
			local remove: Types.Intent = { kind = "fellowship_remove", targetUserId = userId }
			pen.push("GuildRemove_" .. userId, t("Remove", "Remove %s", displayName), remove)
		end
		if member.canAppoint then
			actOn("GuildAppoint", "fellowship_promote", userId, "Make %s Officer", displayName)
		end
		if member.canDemote then
			actOn("GuildDemote", "fellowship_demote", userId, "Return %s to Member", displayName)
		end
		if member.canPromote then
			actOn("GuildTransfer", "fellowship_transfer", userId, "Make %s Steward", displayName)
		end
	end
	if fellowship.canClaim then
		note("GuildClaimNotice", "The steward has been away too long. As an officer you may claim stewardship.")
		act("GuildClaim", "Claim stewardship", { kind = "fellowship_claim" })
	end
	local former = t("GuildFormerMember", "a former member")
	for index, entry in fellowship.audit do
		local claimant, previous = memberNames[entry.userId] or former, memberNames[entry.fromUserId] or former
		pen.noteFor("GuildAudit", index, "Stewardship claimed by %s from %s", claimant, previous)
	end
	for _, candidate in View.inviteable(pen.projection) or {} do
		local userId, displayName = candidate.userId, candidate.displayName
		actOn("GuildInvite", "fellowship_invite", userId, "Invite %s to the Guild", displayName)
	end
	act("GuildLeave", "Leave guild", { kind = "fellowship_leave" })
end

function View.draw(pen: Pen.Pen)
	local t, projection = pen.t, pen.projection
	local pending, fellowship, formation, purse =
		projection.pendingFellowshipInvite, projection.fellowship, projection.formation, projection.purse
	pen.note("GuildHeading", "Guild")
	if type(pending) == "table" then
		local nameId, inviter = pending.nameId, pending.inviterDisplayName
		local value = if nameId ~= false
			then t("GuildIncomingNamed", "%s invited you to the %s.", inviter, guildName(pen, nameId))
			else t("GuildIncoming", "%s invited you to their guild.", inviter)
		pen.label("GuildIncoming", value)
		pen.label("GuildIncomingCreed", View.creedText(pen.content, pending.creed))
		pen.act("GuildAccept", "Accept guild invitation", { kind = "fellowship_accept" })
		pen.act("GuildDecline", "Decline guild invitation", { kind = "fellowship_decline" })
	end
	if type(fellowship) == "table" then
		hall(pen, fellowship)
		return
	end
	if purse ~= nil then
		pen.label("GuildPurse", pen.content.purse(purse))
	end
	if type(formation) == "table" then
		charter(pen, formation)
	else
		pen.note("GuildNone", "You have no guild.")
		foundable(pen, "fellowship_create")
	end
end

return table.freeze(View)
