--!strict

local BankHub = require("./bank")
local Fellowship = require("./social-fellowship")
local Formation = require("./social-formation")
local GuildBank = require("./guild-bank")
local MailHub = require("./mail")
local Market = require("./market")
local Notes = require("./social-notes")
local Party = require("./social-party")
local Rally = require("../core/social/rally")
local TradeHub = require("./trade")
local Vault = require("../core/bank/vault")
local Warband = require("./social-warband")
local Whispers = require("./social-whispers")

export type CreedDraft = { read pursuits: { string }?, read pace: string?, read welcome: string? }
export type Creed = { pursuits: { string }, pace: string, welcome: string }
export type BankTransfer = Vault.Request
export type ItemFilters = {
	bookId: string?,
	slot: string?,
	rarity: string?,
	family: string?,
	minLevel: number?,
	maxLevel: number?,
	ceilingUnitPrice: number?,
	classId: string?,
	page: number?,
}
export type MarketItems = {
	read filters: ItemFilters,
	read rows: { read [number]: Market.ItemRow<string> },
	read total: number,
	read pageSize: number,
	read own: { read [number]: Market.ItemRow<string> },
	read inventory: { read [number]: Market.ListableItem<string> },
}
export type Projection = {
	read purse: number?,
	read candidates: { Party.CandidateView }?,
	read incoming: (Party.PendingPartyInvite | false)?,
	read party: Party.PartyView | false | nil,
	read joinedRallyObjectiveId: (string | false)?,
	read rallies: { Rally.Row }?,
	read warband: Warband.Projection?,
	read refusalId: (string | false)?,
	read fellowship: (Fellowship.FellowshipView | false)?,
	read pendingFellowshipInvite: (Fellowship.PendingFellowshipInviteView | false)?,
	read formation: (Formation.FormationView | false)?,
	read notes: (Notes.Projection | false)?,
	read noteRecipients: { Notes.Recipient }?,
	read market: Market.Projection?,
	read marketItems: MarketItems?,
	read guildBank: (GuildBank.Projection | false)?,
	read personalBank: BankHub.View?,
	read directTrade: TradeHub.View?,
	read mail: MailHub.HubView?,
	read whispers: { Whispers.View }?,
}
export type TradeOffer = { coin: number, items: { { itemId: string, count: number } } }
export type TradeCommand = {
	kind: string,
	tradeId: string?,
	revision: number?,
	targetUserId: number?,
	offer: TradeOffer?,
}
export type MailCommand =
	{ kind: "refresh" }
	| { kind: "lookup", characterName: string }
	| { kind: "claim" | "return" | "retry", id: string }
	| {
		kind: "send",
		requestId: string,
		recipientId: number,
		recipientCharacterId: string,
		attachments: { coin: number, items: { { itemId: string, count: number } } },
	}
export type MailIntent = { kind: "attachment_mail", command: MailCommand }
export type TradeIntent = { kind: "direct_trade", command: TradeCommand }
export type CreedIntent = { kind: "fellowship_creed", pursuits: { string }, pace: string, welcome: string }
export type MaterialIntent = {
	kind: "market_npc_sell" | "market_npc_buy" | "guild_bank_deposit" | "guild_bank_withdraw",
	materialId: string,
	count: number,
}
export type Intent =
	{
		kind: "refresh"
			| "market_refresh"
			| "party_accept"
			| "party_decline"
			| "party_leave"
			| "party_disband"
			| "party_accept_leader_transfer"
			| "rally_leave"
			| "fellowship_accept"
			| "fellowship_decline"
			| "fellowship_leave"
			| "fellowship_claim"
			| "formation_consent"
			| "formation_decline"
			| "formation_withdraw"
			| "formation_complete",
	}
	| {
		kind: "party_invite"
			| "party_remove"
			| "party_transfer_leader"
			| "fellowship_invite"
			| "fellowship_remove"
			| "fellowship_promote"
			| "fellowship_demote"
			| "fellowship_transfer"
			| "formation_invite"
			| "whisper_open",
		targetUserId: number,
	}
	| { kind: "fellowship_create" | "formation_start", nameId: string }
	| { kind: "rally_join", objectiveId: string }
	| {
		kind: "warband_command",
		command: string,
		targetUserId: number,
		expectedRevision: number,
		objectiveId: string,
	}
	| CreedIntent
	| { kind: "note_send", targetUserId: number, phraseId: string }
	| { kind: "note_read", noteId: string }
	| { kind: "personal_bank_transfer", transfer: BankTransfer }
	| TradeIntent
	| MailIntent
	| { kind: "market_list", materialId: string, count: number, unitPrice: number }
	| { kind: "market_buy", materialId: string, quantity: number, ceilingUnitPrice: number }
	| { kind: "market_cancel", materialId: string, listingId: string }
	| { kind: "market_item_list", itemId: string, count: number, unitPrice: number }
	| { kind: "market_item_buy", itemId: string, quantity: number, ceilingUnitPrice: number }
	| { kind: "market_item_search", filters: ItemFilters }
	| { kind: "market_search", materialId: string, ceilingUnitPrice: number }
	| MaterialIntent
export type Review = { pane: string, title: string, lines: { string }, confirm: string, commit: () -> () }
export type Slot = {
	key: string,
	itemId: string,
	label: string,
	count: number,
	selected: boolean?,
	activated: (() -> ())?,
}
export type TradeSide = {
	key: string,
	label: string,
	coin: number,
	locked: boolean,
	confirmed: boolean,
	slots: { Slot },
}
export type RowAction = { key: string, text: string, selected: boolean, activated: () -> () }
export type RowKind =
	"label"
	| "button"
	| "presetLabel"
	| "presetButton"
	| "input"
	| "navigation"
	| "slots"
	| "letter"
	| "exchange"
	| "progress"
export type Row = {
	key: string,
	kind: RowKind,
	section: string?,
	text: string,
	progress: number?,
	slots: { Slot }?,
	sides: { TradeSide }?,
	itemId: string?,
	detail: string?,
	aside: string?,
	actions: { RowAction }?,
	activated: (() -> ())?,
	changed: ((string) -> ())?,
	placeholder: string?,
	focused: ((boolean) -> ())?,
}
export type MailDraft = { userText: string?, characterId: string?, itemId: string?, count: number, coin: number }
export type State = {
	pane: string,
	chatScope: string,
	mailDraft: MailDraft,
	mailOpen: boolean,
	marketDrafts: { [string]: { count: number, price: number } },
	noteRecipientId: number | false,
	bankCategory: string,
	bankOpen: boolean,
	selectedMail: string,
	selectedBank: string,
	selectedTrade: string,
	review: Review?,
}
export type Host = {
	send: (Intent) -> (),
	review: (Review?) -> (),
	selectMail: (string) -> (),
	selectBank: (string) -> (),
	selectTrade: (string) -> (),
	selectNoteRecipient: (number) -> (),
	bankCategory: (string) -> (),
	toggleBank: () -> (),
	toggleMail: () -> (),
	mailDraft: (string, string | number | false | nil) -> (),
	mailFocus: (boolean) -> (),
	marketDraft: (string, number, number) -> (),
	chatScope: (string) -> (),
	selectAlly: ((number) -> ())?,
	muted: (number) -> boolean,
	toggleMute: (number, string) -> (),
	block: (number) -> (),
}
export type Builder = {
	section: (string) -> (),
	append: (Row) -> (),
	label: (string, string) -> (),
	button: (string, string, () -> ()) -> (),
	ask: (string, string, string, { string }, string, () -> ()) -> (),
	say: (string, string, ...string | number) -> string,
}
export type Content = {
	text: { [string]: string },
	coin: (number) -> string,
	purse: (number) -> string,
	guildNames: { string },
	creed: { pursuits: { string }, paces: { string }, welcomes: { string }, default: Creed },
	itemFilters: { [string]: { string | number } },
	extend: ((Builder) -> ())?,
}
export type Input = { projection: Projection, state: State, host: Host, content: Content }

type Listing = { read count: number, read unitPrice: number }
type MaterialDraft = { read held: number, read listings: { read [number]: Listing } }
type Offer = { quantity: number, ceilingUnitPrice: number, maxCoin: number }
type Search = { materialId: string, ceilingUnitPrice: number }
type Candidate = Party.CandidateView
type Member = { read userId: number }

local DEFAULT_MARKET_PRICE = 10
local MAIL_COIN_LIMIT = 1000000000
local SEARCH_CEILINGS = { 0, 5, 10, 20, 50, 100 }
local ITEM_LEVELS: { [string]: { number } } = { ["1-3"] = { 1, 3 }, ["4-6"] = { 4, 6 }, ["7-10"] = { 7, 10 } }
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local GENERIC_REFUSAL = "That did not go through. Refresh and try again in a moment."
local REPORT_POINTER = "To report someone, open the Roblox menu (Esc or ☰) and choose Report."

local Panel = {}

local function say(text: { [string]: string }, key: string, default: string, ...: string | number): string
	local pattern = text[key] or default
	if select("#", ...) == 0 then
		return pattern
	end
	return string.format(pattern, ...)
end
Panel.say = say

local function without(candidates: { Candidate }, ids: { [number]: boolean }): { Candidate }
	local result: { Candidate } = {}
	for _, candidate in candidates do
		if not ids[candidate.userId] then
			table.insert(result, candidate)
		end
	end
	return result
end

function Panel.inviteable(projection: Projection): { Candidate }?
	local candidates: { Candidate } = projection.candidates or {}
	local party = projection.party
	if type(party) ~= "table" then
		return candidates
	end
	if party.leaderUserId ~= party.viewerUserId then
		return nil
	end
	local ids: { [number]: boolean } = {}
	for _, member in party.members do
		ids[member.userId] = true
	end
	return without(candidates, ids)
end

function Panel.guildInviteable(projection: Projection): { Candidate }?
	local fellowship = projection.fellowship
	if type(fellowship) ~= "table" or not fellowship.isSteward then
		return nil
	end
	local ids: { [number]: boolean } = {}
	for _, member in fellowship.members do
		ids[member.userId] = true
	end
	return without(projection.candidates or {}, ids)
end

function Panel.noteComposer(projection: Projection, recipientUserId: number | false)
	local recipients: { Notes.Recipient } = {}
	local selected: Notes.Recipient | false = false
	for _, recipient in projection.noteRecipients or {} do
		table.insert(recipients, recipient)
		if recipient.userId == recipientUserId then
			selected = recipient
		end
	end
	local notes = projection.notes
	local phrases = if type(notes) == "table"
			and notes.available
			and not notes.hidden
			and selected ~= false
		then notes.phrases
		else {}
	return { recipients = recipients, selected = selected, phrases = phrases }
end

function Panel.founded(epochSec: number?): string?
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

function Panel.creedText(content: Content, value: CreedDraft | false | nil): string
	local none = say(content.text, "creed.none", "No creed set")
	if not value or value.pursuits == nil or value.pace == nil or value.welcome == nil then
		return none
	end
	local pursuits: { string } = {}
	for _, id in value.pursuits do
		local label = content.text["pursuit." .. id]
		if label == nil then
			return none
		end
		table.insert(pursuits, label)
	end
	local pace, welcome = content.text["pace." .. value.pace], content.text["welcome." .. value.welcome]
	if pace == nil or welcome == nil then
		return none
	end
	return ("%s · %s · %s"):format(table.concat(pursuits, ", "), pace, welcome)
end

local function cycle<T>(order: { T }, current: T?): T
	local index = if current == nil then 0 else table.find(order, current) or 0
	return order[index % #order + 1]
end

function Panel.creedNext(content: Content, value: CreedDraft | false | nil, field: string): Creed
	local orders = content.creed
	local draft: CreedDraft = value or {}
	local out: Creed = {
		pursuits = table.clone(draft.pursuits or orders.default.pursuits),
		pace = draft.pace or orders.default.pace,
		welcome = draft.welcome or orders.default.welcome,
	}
	if field == "pace" then
		out.pace = cycle(orders.paces, out.pace)
	elseif field == "welcome" then
		out.welcome = cycle(orders.welcomes, out.welcome)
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

function Panel.amount(text: string, current: number, minimum: number, maximum: number): number
	local value = tonumber(text)
	if value == nil or value ~= value or math.abs(value) == math.huge then
		return current
	end
	return math.clamp(math.floor(value), minimum, maximum)
end

function Panel.marketDraft(
	material: MaterialDraft,
	draft: { read count: number?, read price: number? }?,
	market: { read maxQuantity: number?, read maxUnitPrice: number? }
): { count: number, price: number, canList: boolean }
	local cheapest = if material.listings[1] ~= nil then material.listings[1].unitPrice else DEFAULT_MARKET_PRICE
	local count = if draft ~= nil and draft.count ~= nil then draft.count else 1
	local price = if draft ~= nil and draft.price ~= nil then draft.price else cheapest
	local countCap = math.min(material.held, market.maxQuantity or 1)
	return {
		count = math.clamp(count, 1, math.max(countCap, 1)),
		price = math.clamp(price, 1, market.maxUnitPrice or 1),
		canList = countCap >= 1,
	}
end

function Panel.marketOffer(listings: { read [number]: Listing }, quantity: number): Offer?
	local remaining = quantity
	local ceiling = 0
	for _, listing in listings do
		if remaining <= 0 then
			break
		end
		remaining -= listing.count
		ceiling = listing.unitPrice
	end
	if remaining > 0 or ceiling == 0 then
		return nil
	end
	return { quantity = quantity, ceilingUnitPrice = ceiling, maxCoin = quantity * ceiling }
end

function Panel.marketSearchOffer(
	row: { read own: boolean, read count: number, read unitPrice: number },
	quantity: number,
	coin: number
): Offer?
	if row.own or row.count < quantity or quantity * row.unitPrice > coin then
		return nil
	end
	return { quantity = quantity, ceilingUnitPrice = row.unitPrice, maxCoin = quantity * row.unitPrice }
end

function Panel.marketSearchNext(
	search: Search,
	materialIds: { string },
	maxUnitPrice: number,
	field: "material" | "ceiling"
): Search
	if field == "material" then
		local ids: { string } = { "" }
		for _, id in materialIds do
			table.insert(ids, id)
		end
		return { materialId = cycle(ids, search.materialId), ceilingUnitPrice = search.ceilingUnitPrice }
	end
	local steps: { number } = {}
	for _, step in SEARCH_CEILINGS do
		if step <= maxUnitPrice then
			table.insert(steps, step)
		end
	end
	return { materialId = search.materialId, ceilingUnitPrice = cycle(steps, search.ceilingUnitPrice) }
end

local function filterValue(filters: ItemFilters, field: string): string | number
	if field == "level" then
		return if filters.minLevel == nil
			then ""
			else ("%d-%d"):format(filters.minLevel, filters.maxLevel or filters.minLevel)
	elseif field == "price" then
		return filters.ceilingUnitPrice or 0
	end
	local values: { [string]: string? } = {
		bookId = filters.bookId,
		slot = filters.slot,
		rarity = filters.rarity,
		family = filters.family,
		classId = filters.classId,
	}
	return values[field] or ""
end

function Panel.itemFilterLabel(content: Content, filters: ItemFilters, field: string): string
	local text = content.text
	if field == "level" then
		if filters.minLevel == nil then
			return say(text, "filter.anyLevel", "Any level")
		end
		return say(text, "filter.level", "Level %d-%d", filters.minLevel, filters.maxLevel or filters.minLevel)
	elseif field == "price" then
		return if filters.ceilingUnitPrice == nil
			then say(text, "filter.anyPrice", "Any price")
			else say(text, "filter.price", "At most %s", content.coin(filters.ceilingUnitPrice))
	elseif field == "classId" then
		if filters.classId == nil or filters.classId == "" then
			return say(text, "filter.anyClass", "Any class")
		end
		return text["class." .. filters.classId] or say(text, "filter.unknownClass", "Unknown class")
	end
	local value = filterValue(filters, field)
	if value == "" then
		return say(text, "filter.any", "Any %s", if field == "bookId" then "category" else field)
	end
	return (string.gsub(string.gsub(tostring(value), "^category%.", ""), "_", " "))
end

function Panel.itemFilterNext(content: Content, filters: ItemFilters?, field: string): ItemFilters
	local empty: ItemFilters = {}
	local out: ItemFilters = table.clone(filters or empty)
	out.page = nil
	local order = content.itemFilters[field]
	if order == nil then
		return out
	end
	local chosen = cycle(order, filterValue(out, field))
	if field == "level" and type(chosen) == "string" then
		local band = ITEM_LEVELS[chosen]
		out.minLevel, out.maxLevel = if band ~= nil then band[1] else nil, if band ~= nil then band[2] else nil
	elseif field == "price" and type(chosen) == "number" then
		out.ceilingUnitPrice = if chosen == 0 then nil else chosen
	elseif type(chosen) == "string" then
		local value = if chosen == "" then nil else chosen
		if field == "bookId" then
			out.bookId = value
		elseif field == "slot" then
			out.slot = value
		elseif field == "rarity" then
			out.rarity = value
		elseif field == "family" then
			out.family = value
		elseif field == "classId" then
			out.classId = value
		end
	end
	return out
end

function Panel.itemFilterPage(filters: ItemFilters?, delta: number, total: number, pageSize: number): ItemFilters?
	local page = (filters and filters.page) or 1
	local target = page + delta
	if target < 1 or target > math.max(1, math.ceil(total / pageSize)) then
		return nil
	end
	local empty: ItemFilters = {}
	local out: ItemFilters = table.clone(filters or empty)
	out.page = if target == 1 then nil else target
	return out
end

function Panel.itemDraft(
	row: { read count: number, read suggestedPrice: number },
	draft: { read count: number?, read price: number? }?
): { count: number, price: number }
	local price = if draft ~= nil and draft.price ~= nil then draft.price else row.suggestedPrice
	local count = if draft ~= nil and draft.count ~= nil then draft.count else 1
	return { count = math.clamp(count, 1, row.count), price = math.clamp(price, 1, 1000000) }
end

function Panel.summary(what: string, whom: string?, price: string?, fee: string?): { string }
	local lines: { string } = { what }
	for _, line in { whom, price, fee } do
		if line ~= nil and line ~= "" then
			table.insert(lines, line)
		end
	end
	return lines
end
local summary = Panel.summary

local function mailIntent(command: MailCommand): MailIntent
	return { kind = "attachment_mail", command = command }
end

local function tradeIntent(command: TradeCommand): TradeIntent
	return { kind = "direct_trade", command = command }
end

function Panel.rows(input: Input): { Row }
	local projection, state, host, content = input.projection, input.state, input.host, input.content
	local text = content.text
	local coinText, purseText = content.coin, content.purse
	local pane = state.pane
	local nearby: { Candidate } = projection.candidates or {}
	local rallies: { Rally.Row } = projection.rallies or {}
	local whispers: { Whispers.View } = projection.whispers or {}
	local purse = projection.purse
	local send = host.send
	local rows: { Row } = {}
	local section = "global"
	local function t(key: string, default: string, ...: string | number): string
		return say(text, key, default, ...)
	end
	local function refusal(reason: string?): string
		return if reason ~= nil and text[reason] ~= nil then text[reason] else t("refusal", GENERIC_REFUSAL)
	end
	local function append(row: Row)
		row.section = row.section or section
		table.insert(rows, row)
	end
	local function label(key: string, value: string)
		append({ key = key, kind = "label", text = value })
	end
	local function button(key: string, value: string, activated: () -> ())
		append({ key = key, kind = "button", text = value, activated = activated })
	end
	local function ask(key: string, value: string, title: string, lines: { string }, confirm: string, commit: () -> ())
		local captured = pane
		button(key, value, function()
			host.review({ pane = captured, title = title, lines = lines, confirm = confirm, commit = commit })
		end)
	end
	local function sends(intent: Intent): () -> ()
		return function()
			send(intent)
		end
	end
	local function slots(key: string, items: { Slot })
		append({ key = key, kind = "slots", text = "", slots = items })
	end
	local function navigation(key: string, actions: { RowAction })
		append({ key = key, kind = "navigation", text = "", actions = actions })
	end
	local function personSafety(userId: number, displayName: string)
		local key = tostring(userId)
		button(
			"Mute_" .. key,
			(if host.muted(userId) then t("Unmute", "Unmute ") else t("Mute", "Mute ")) .. displayName,
			function()
				host.toggleMute(userId, displayName)
			end
		)
		button("Block_" .. key, t("Block", "Block ") .. displayName, function()
			host.block(userId)
		end)
	end
	local function name(prefix: string, id: string): string?
		return text[prefix .. id]
	end
	local function guildName(nameId: string | false): string
		return if nameId == false
			then t("guild.unnamed", "Unnamed Guild")
			else name("guild.", nameId) or t("guild.unnamed", "Unnamed Guild")
	end
	local function destination(objectiveId: string): string
		for _, rally in rallies do
			local place = name("place.", rally.landmarkId)
			if rally.objectiveId == objectiveId and place ~= nil then
				return place
			end
		end
		return t("WarbandInactive", "Order location currently inactive")
	end

	if projection.refusalId ~= false and projection.refusalId ~= nil then
		label("Refusal", refusal(projection.refusalId))
		button("RefusalRefresh", t("RefusalRefresh", "Try again"), sends({ kind = "refresh" }))
	end
	section = "party"
	local incoming = projection.incoming
	if type(incoming) == "table" then
		label("Incoming", t("Incoming", "%s invited you to a group.", incoming.inviterName))
		button("Accept", t("Accept", "Accept group invitation"), sends({ kind = "party_accept" }))
		button("Decline", t("Decline", "Decline group invitation"), sends({ kind = "party_decline" }))
	end
	local party = projection.party
	if type(party) == "table" then
		label("PartyHeading", t("PartyHeading", "Group Members"))
		local isLeader = party.leaderUserId == party.viewerUserId
		if not isLeader or #party.members > 2 then
			button("Leave", t("Leave", "Leave group"), sends({ kind = "party_leave" }))
		end
		if isLeader then
			button("Disband", t("Disband", "Disband group"), sends({ kind = "party_disband" }))
		end
		local transfer = party.leaderTransfer
		if type(transfer) == "table" and transfer.canAccept then
			label(
				"LeaderTransfer",
				t("LeaderTransfer", "Your group leader offered you leadership. Accept within 30 seconds.")
			)
			button(
				"AcceptLeaderTransfer",
				t("AcceptLeaderTransfer", "Accept group leadership"),
				sends({ kind = "party_accept_leader_transfer" })
			)
		end
		for _, member in party.members do
			local memberKey = tostring(member.userId)
			append({
				key = "Member_" .. memberKey,
				kind = "label",
				text = member.displayName,
				detail = (if member.leader then t("role.leader", "Leader") else t("role.member", "Member"))
					.. " · "
					.. (if member.present then t("presence.here", "Here") else t("presence.away", "Away")),
			})
			local selectAlly = host.selectAlly
			if selectAlly ~= nil then
				button("TargetAlly_" .. memberKey, t("TargetAlly", "Target %s", member.displayName), function()
					selectAlly(member.userId)
				end)
			end
			if member.canPromote then
				button(
					"Promote_" .. memberKey,
					t("Promote", "Make %s Leader", member.displayName),
					sends({ kind = "party_transfer_leader", targetUserId = member.userId })
				)
			end
			if member.canRemove then
				button(
					"Remove_" .. memberKey,
					t("Remove", "Remove %s", member.displayName),
					sends({ kind = "party_remove", targetUserId = member.userId })
				)
			end
			if member.userId ~= party.viewerUserId then
				personSafety(member.userId, member.displayName)
			end
		end
		label("PartyReportPointer", t("ReportPointer", REPORT_POINTER))
	end
	local candidates = Panel.inviteable(projection)
	local warband = projection.warband
	if type(warband) == "table" and warband.available then
		local function command(kind: string, targetUserId: number?, objectiveId: string?): () -> ()
			return sends({
				kind = "warband_command",
				command = kind,
				targetUserId = targetUserId or 0,
				expectedRevision = warband.revision,
				objectiveId = objectiveId or "",
			})
		end
		label("WarbandHeading", t("WarbandHeading", "Warband coordination"))
		if warband.warbandId == nil and not warband.isLeader then
			label(
				"WarbandGuidance",
				if type(party) ~= "table"
					then t("WarbandGuidanceSolo", "Form a group with realm allies to join a warband.")
					else t("WarbandGuidance", "Your group leader can form a warband or accept an invitation.")
			)
		end
		if warband.canAccept then
			button("WarbandAccept", t("WarbandAccept", "Accept whole-group invitation"), command("accept"))
		end
		if warband.warbandId == nil and warband.isLeader then
			for _, rallyHost in warband.rallyHosts or {} do
				button(
					"WarbandRequest_" .. tostring(rallyHost.leaderUserId),
					t(
						"WarbandRequest",
						"Request invitation · %s · %s",
						rallyHost.leaderName,
						destination(rallyHost.objectiveId)
					),
					command("request_invite", rallyHost.leaderUserId, rallyHost.objectiveId)
				)
			end
			button("WarbandFound", t("WarbandFound", "Form warband with this group"), command("found"))
		elseif warband.warbandId ~= nil then
			label("WarbandCredit", t("WarbandCredit", "Groups keep their own combat, loot and earned credit."))
			for _, unit in warband.units do
				local role = if unit.commander
					then t("role.commander", "Commander")
					elseif unit.assistant then t("role.assistant", "Assistant")
					else t("role.groupLeader", "Group leader")
				label(
					"WarbandUnit_" .. unit.partyId,
					t(
						"WarbandUnit",
						"%s · %s · %d members · %s",
						unit.leaderName,
						role,
						unit.members,
						if unit.connected then t("presence.here", "Here") else t("presence.away", "Away")
					)
				)
				if warband.isCommander and not unit.commander then
					button(
						"WarbandAssistant_" .. unit.partyId,
						if unit.assistant
							then t("WarbandDismiss", "Dismiss assistant")
							else t("WarbandAppoint", "Appoint assistant"),
						command("assistant", unit.leaderUserId)
					)
					button(
						"WarbandTransfer_" .. unit.partyId,
						t("WarbandTransfer", "Offer command to %s", unit.leaderName),
						command("transfer", unit.leaderUserId)
					)
					button(
						"WarbandRemove_" .. unit.partyId,
						t("WarbandRemove", "Remove this group"),
						command("remove", unit.leaderUserId)
					)
				end
			end
			if warband.canAcceptTransfer then
				button(
					"WarbandAcceptTransfer",
					t("WarbandAcceptTransfer", "Accept warband command"),
					command("accept_transfer")
				)
			end
			if warband.isLeader then
				button("WarbandLeave", t("WarbandLeave", "Leave warband with this group"), command("leave"))
			end
			local order = warband.order
			if order ~= nil then
				label("WarbandOrder", order.kind .. " · " .. destination(order.objectiveId))
			end
			if warband.rallyObjectiveId ~= nil then
				label("WarbandRally", t("WarbandRally", "Shared rally · %s", destination(warband.rallyObjectiveId)))
			end
			if warband.targetObjectiveId ~= nil then
				label(
					"WarbandTarget",
					t("WarbandTarget", "Target marker · %s", destination(warband.targetObjectiveId))
				)
			end
			if warband.canCommand then
				for _, request in warband.requests or {} do
					label(
						"WarbandRequestFrom_" .. tostring(request.leaderUserId),
						t(
							"WarbandRequestFrom",
							"%s requests a group invitation at %s",
							request.leaderName,
							destination(request.objectiveId)
						)
					)
					button(
						"WarbandRequestedInvite_" .. tostring(request.leaderUserId),
						t("WarbandInvite", "Invite %s's group", request.leaderName),
						command("invite", request.leaderUserId)
					)
				end
				for _, candidate in nearby do
					button(
						"WarbandInvite_" .. candidate.userId,
						t("WarbandInvite", "Invite %s's group", candidate.displayName),
						command("invite", candidate.userId)
					)
				end
				for _, rally in rallies do
					local title = name("rally.", rally.titleId) or rally.titleId
					for _, verb in { "Attack", "Defend", "Regroup", "NeedAid" } do
						button(
							"WarbandOrder_" .. verb .. "_" .. rally.objectiveId,
							t("order." .. verb, if verb == "NeedAid" then "Need Aid" else verb) .. " · " .. title,
							command("order:" .. verb, nil, rally.objectiveId)
						)
					end
					button(
						"WarbandRally_" .. rally.objectiveId,
						t("WarbandSetRally", "Set shared rally · %s", title),
						command("rally", nil, rally.objectiveId)
					)
					button(
						"WarbandMarker_" .. rally.objectiveId,
						t("WarbandMarker", "Mark target · %s", title),
						command("marker", nil, rally.objectiveId)
					)
				end
			end
		end
	end
	if candidates ~= nil then
		label("CandidatesHeading", t("CandidatesHeading", "Nearby & Recent Realm Allies"))
		for _, candidate in candidates do
			button(
				"Invite_" .. tostring(candidate.userId),
				t(
					"Invite",
					"Invite %s · %s",
					candidate.displayName,
					if candidate.source == "nearby"
						then t("source.nearby", "Nearby")
						else t("source.recent", "Recent Ally")
				),
				sends({ kind = "party_invite", targetUserId = candidate.userId })
			)
		end
	end

	section = "mail"
	local mail = projection.mail
	if type(mail) == "table" then
		local function mailCommand(command: MailCommand): () -> ()
			return sends(mailIntent(command))
		end
		label(
			"MailCapacity",
			t("MailCapacity", "Mailbox · %d/%d envelopes · %s", mail.used, mail.maxEntries, coinText(mail.coin))
		)
		button(
			"MailBrowse",
			if state.mailOpen then t("MailInbox", "Inbox") else t("MailCompose", "Write a letter"),
			function()
				host.toggleMail()
				send(mailIntent({ kind = "refresh" }))
			end
		)
		button("MailRefresh", t("MailRefresh", "Refresh mail"), mailCommand({ kind = "refresh" }))
		local reply = mail.reply
		if type(reply) == "table" and reply.action ~= "refresh" then
			label(
				if reply.action == "lookup" then "MailLookupRefusal" else "MailReply",
				if reply.pending
					then t("MailPending", "Mail is still being recorded. Refresh or retry the same envelope.")
					elseif reply.ok then (if reply.action == "lookup"
						then t("MailFound", "Character found.")
						else t("MailRecorded", "Mail action recorded."))
					else refusal(reply.reason)
			)
		end
		if not mail.available then
			label("MailUnavailable", t("MailUnavailable", "Mailbox unavailable. Refresh to check its status."))
		elseif not state.mailOpen then
			local opened: MailHub.HubRow? = nil
			for _, envelope in mail.rows do
				if envelope.id == state.selectedMail then
					opened = envelope
				end
			end
			local function correspondent(envelope: MailHub.HubRow): string
				return if envelope.incoming
					then t("MailFrom", "From %s", envelope.senderName)
					else t("MailTo", "To %s", envelope.recipientName)
			end
			if opened ~= nil then
				local envelope = opened
				button("MailBack", t("MailBack", "Back to inbox and sent mail"), function()
					host.selectMail("")
				end)
				label("MailSender", correspondent(envelope))
				label("MailSubject", envelope.subject)
				label(
					"MailValue",
					t("MailValue", "%s · %d days until return", coinText(envelope.coin), envelope.daysLeft)
				)
				local attachments: { Slot } = {}
				for _, item in envelope.items do
					table.insert(
						attachments,
						{ key = item.itemId, itemId = item.itemId, label = item.label, count = item.count }
					)
				end
				if #attachments > 0 then
					slots("MailAttachments", attachments)
				end
				if envelope.canClaim then
					button(
						"MailClaim_" .. envelope.id,
						t("MailClaim", "Take attachments"),
						mailCommand({ kind = "claim", id = envelope.id })
					)
				end
				if envelope.canReclaim then
					button(
						"MailReclaim_" .. envelope.id,
						if envelope.stored
							then t("MailCollect", "Collect stored mail")
							else t("MailReclaim", "Take back expired mail"),
						mailCommand({ kind = "return", id = envelope.id })
					)
				end
				if envelope.incoming and envelope.phase == "in_transit" then
					button(
						"MailReturn_" .. envelope.id,
						t("MailReturn", "Return to sender"),
						mailCommand({ kind = "return", id = envelope.id })
					)
				end
				button(
					"MailRetry_" .. envelope.id,
					t("MailRetry", "Retry this envelope"),
					mailCommand({ kind = "retry", id = envelope.id })
				)
			else
				if #mail.rows == 0 then
					label(
						"MailEmpty",
						t("MailEmpty", "No mail. Items and coin sent to this character will appear here.")
					)
				end
				for _, envelope in mail.rows do
					append({
						key = "MailEnvelope_" .. envelope.id,
						kind = "letter",
						text = correspondent(envelope),
						detail = envelope.subject .. " · " .. coinText(envelope.coin),
						aside = tostring(envelope.daysLeft) .. "d",
						itemId = if #envelope.items > 0 then envelope.items[1].itemId else nil,
						activated = function()
							host.selectMail(envelope.id)
						end,
					})
				end
			end
		else
			local draft = state.mailDraft
			append({
				key = "MailRecipientName",
				kind = "input",
				text = draft.userText or "",
				placeholder = t("MailRecipientName", "Recipient character name"),
				focused = host.mailFocus,
				changed = function(value: string)
					host.mailDraft("userText", string.sub(value, 1, 20))
					host.mailDraft("characterId", nil)
				end,
			})
			button(
				"MailLookup",
				t("MailLookup", "Find character"),
				mailCommand({ kind = "lookup", characterName = draft.userText or "" })
			)
			local selected: MailHub.HubRecipient? = nil
			for _, recipient in mail.recipients do
				if recipient.characterId == draft.characterId then
					selected = recipient
				end
				button(
					"MailRecipient_" .. recipient.characterId,
					recipient.displayName
						.. (
							if recipient.characterId == draft.characterId then t("MailSelected", " · selected") else ""
						),
					function()
						host.mailDraft("characterId", recipient.characterId)
					end
				)
			end
			local selectedItem: MailHub.HubItem? = nil
			local inventory: { Slot } = {}
			for _, item in mail.items do
				if item.itemId == draft.itemId then
					selectedItem = item
				end
				table.insert(inventory, {
					key = item.itemId,
					itemId = item.itemId,
					label = item.label,
					count = item.count,
					selected = item.itemId == draft.itemId,
					activated = function()
						host.mailDraft("itemId", item.itemId)
					end,
				})
			end
			label("MailAttachmentHeading", t("MailAttachmentHeading", "Choose an attachment"))
			if #inventory > 0 then
				slots("MailBagSlots", inventory)
			else
				label("MailNoAttachments", t("MailNoAttachments", "Your bags contain no tradeable attachments."))
			end
			button("MailNoItem", t("MailNoItem", "Remove item attachment"), function()
				host.mailDraft("itemId", false)
			end)
			local count = math.clamp(draft.count, 1, if selectedItem ~= nil then selectedItem.count else 1)
			if selectedItem ~= nil then
				local item = selectedItem
				append({
					key = "MailCountInput",
					kind = "input",
					text = tostring(count),
					placeholder = t("MailCountInput", "Item quantity"),
					focused = host.mailFocus,
					changed = function(value: string)
						host.mailDraft("count", Panel.amount(value, count, 1, item.count))
					end,
				})
			end
			local coinCap = math.min(mail.coin, MAIL_COIN_LIMIT)
			local coin = math.clamp(draft.coin, 0, coinCap)
			label("MailCoinAmount", t("MailCoinAmount", "Coin to enclose"))
			append({
				key = "MailCoinInput",
				kind = "input",
				text = tostring(coin),
				placeholder = t("MailCoinInput", "Coin amount"),
				focused = host.mailFocus,
				changed = function(value: string)
					host.mailDraft("coin", Panel.amount(value, coin, 0, coinCap))
				end,
			})
			if selected ~= nil and (selectedItem ~= nil or coin > 0) then
				local recipient = selected
				local item = selectedItem
				local attached: { string } = {}
				if item ~= nil then
					table.insert(attached, ("%d %s"):format(count, item.label))
				end
				if coin > 0 then
					table.insert(attached, coinText(coin))
				end
				ask(
					"MailSend",
					t("MailSend", "Review mail to %s", recipient.displayName),
					t("MailSendTitle", "Send this mail"),
					summary(
						t("MailSending", "Sending · %s", table.concat(attached, t("and", " and "))),
						t("To", "To · %s", recipient.displayName),
						nil,
						t("MailSendNote", "It leaves your bags now and returns to you if it is not claimed in time.")
					),
					t("MailSendConfirm", "Send mail"),
					mailCommand({
						kind = "send",
						requestId = mail.requestId,
						recipientId = recipient.userId,
						recipientCharacterId = recipient.characterId,
						attachments = {
							coin = coin,
							items = if item ~= nil then { { itemId = item.itemId, count = count } } else {},
						},
					})
				)
			end
		end
	end

	section = "bank"
	local bank = projection.personalBank
	if type(bank) == "table" then
		label(
			"PersonalBankHeading",
			t("PersonalBankHeading", "%s · %d/%d slots", bank.bankerLabel, bank.slotsUsed, bank.slotCap)
		)
		if bank.available ~= true then
			label("PersonalBankReach", t("PersonalBankReach", "Visit the bank keeper, then refresh."))
		end
		local reply = bank.reply
		if type(reply) == "table" then
			label(
				"PersonalBankResult",
				if reply.ok
					then t(
						"PersonalBankResult",
						"%s %d %s.",
						if reply.kind == "deposit" then t("BankStored", "Stored") else t("BankWithdrew", "Withdrew"),
						reply.count,
						reply.label or t("BankItems", "items")
					)
					elseif reply.reason ~= nil and text[reply.reason] ~= nil then text[reply.reason]
					else t(
						"PersonalBankUnexplained",
						"The bank could not explain why this transfer was refused. Refresh and try again."
					)
			)
		end
		navigation("PersonalBankTools", {
			{
				key = "PersonalBankBrowse",
				text = if state.bankOpen then t("BankClose", "Close bank") else t("BankOpen", "Open bank"),
				selected = false,
				activated = function()
					host.toggleBank()
					send({ kind = "refresh" })
				end,
			},
			{
				key = "PersonalBankRefresh",
				text = t("BankRefresh", "Refresh"),
				selected = false,
				activated = sends({ kind = "refresh" }),
			},
		})
		if state.bankOpen then
			local pending = bank.pending
			if type(pending) == "table" then
				label(
					"PersonalBankPending",
					t("PersonalBankPending", "Save unconfirmed. Confirm the same transfer before moving other items.")
				)
				button(
					"PersonalBankRetry",
					t("PersonalBankRetry", "Confirm pending transfer"),
					sends({ kind = "personal_bank_transfer", transfer = pending })
				)
			else
				local categories: { RowAction } = {}
				for _, category in { "all", "materials", "items" } do
					table.insert(categories, {
						key = "PersonalBankCategory_" .. category,
						text = t(
							"bank." .. category,
							if category == "all" then "All" elseif category == "materials" then "Materials" else "Items"
						),
						selected = state.bankCategory == category,
						activated = function()
							host.bankCategory(category)
						end,
					})
				end
				navigation("PersonalBankCategories", categories)
				local bags: { Slot } = {}
				local stored: { Slot } = {}
				local selectedItem: BankHub.ItemRow? = nil
				local shown = 0
				for _, item in bank.items do
					if state.bankCategory ~= "all" and state.bankCategory ~= item.category then
						continue
					end
					shown += 1
					if item.itemId == state.selectedBank then
						selectedItem = item
					end
					for _, location in { "bags", "bank" } do
						local count = if location == "bags" then item.carried else item.stored
						if count > 0 then
							table.insert(if location == "bags" then bags else stored, {
								key = (if location == "bags" then "PersonalBankBag_" else "PersonalBankStored_")
									.. item.itemId,
								itemId = item.itemId,
								label = item.label,
								count = count,
								selected = item.itemId == state.selectedBank,
								activated = function()
									host.selectBank(item.itemId)
								end,
							})
						end
					end
				end
				if #bags > 0 then
					label("PersonalBankBagsHeading", t("BagsHeading", "Your bags"))
					slots("PersonalBankBags", bags)
				end
				if #stored > 0 then
					label(
						"PersonalBankStoredHeading",
						t("PersonalBankStoredHeading", "Stored with %s", bank.bankerLabel)
					)
					slots("PersonalBankStored", stored)
				end
				if selectedItem ~= nil then
					local item = selectedItem
					label(
						"PersonalBankItem_" .. item.itemId,
						t("PersonalBankItem", "%s · bags %d · bank %d", item.label, item.carried, item.stored)
					)
					if bank.available then
						for _, kind in { "deposit", "withdraw" } do
							local count = if kind == "deposit" then item.carried else item.stored
							for _, quantity in { 1, 5 } do
								if count < quantity then
									continue
								end
								local transfer: BankTransfer = {
									kind = if kind == "deposit" then "deposit" else "withdraw",
									itemId = item.itemId,
									count = quantity,
									bankerId = bank.bankerId,
									requestId = bank.requestId,
								}
								local verb = if kind == "deposit"
									then t("BankStore", "Store")
									else t("BankTake", "Take")
								local place = if kind == "deposit" then t("BankBank", "bank") else t("BankBags", "bags")
								ask(
									"PersonalBank_" .. kind .. "_" .. item.itemId .. "_" .. quantity,
									t("PersonalBankMove", "%s %d %s → %s", verb, quantity, item.label, place),
									t("PersonalBankMoveTitle", "%s these items", verb),
									summary(
										("%s · %d %s"):format(verb, quantity, item.label),
										t("PersonalBankMoveTo", "To · your %s with %s", place, bank.bankerLabel),
										nil,
										nil
									),
									verb,
									sends({ kind = "personal_bank_transfer", transfer = transfer })
								)
							end
						end
					end
				elseif shown > 0 then
					label("PersonalBankSelection", t("PersonalBankSelection", "Choose a stack to store or take items."))
				end
				if shown == 0 then
					label("PersonalBankEmpty", t("PersonalBankEmpty", "No items in this category."))
				end
			end
		end
	end

	section = "trade"
	local trade = projection.directTrade
	if type(trade) == "table" then
		label("TradeHeading", purseText(trade.coin))
		local tradeState = trade.state
		if type(tradeState) ~= "table" then
			button("TradeRefresh", t("TradeRefresh", "Refresh trade and bags"), sends({ kind = "refresh" }))
			label(
				"TradeGuidance",
				t(
					"TradeGuidance",
					"Both offers must be reviewed and confirmed. Changing an offer resets both confirmations."
				)
			)
		end
		local response = trade.reply
		if type(response) == "table" and (not response.ok or response.pending or type(tradeState) ~= "table") then
			local reason = response.reason
			label(
				"TradeResult",
				if response.pending
					then t("TradePending", "Exchange unconfirmed. Retry to finish recording it.")
					elseif response.phase == "settled" then t("TradeSettled", "Exchange complete.")
					elseif response.phase == "cancelled" then t("TradeCancelled", "Exchange cancelled.")
					elseif response.ok then t("TradeRecorded", "Trade request recorded. Review both offers.")
					elseif reason ~= nil and text["trade." .. reason] ~= nil then text["trade." .. reason]
					elseif reason ~= nil and text[reason] ~= nil then text[reason]
					else t(
						"TradeUnexplained",
						"The trade could not explain this refusal. Refresh and review before trying again."
					)
			)
		end
		if type(tradeState) == "table" then
			local current = tradeState
			local viewer = tostring(trade.viewerUserId)
			local otherLocked = false
			for key, locked in current.locks do
				if key ~= viewer and locked then
					otherLocked = true
				end
			end
			label(
				"TradeStatus",
				if current.phase == "settled"
					then t("TradeSettled", "Exchange complete.")
					elseif current.phase == "cancelled" then t("TradeStatusCancelled", "Trade cancelled.")
					elseif current.phase == "confirmed" then t(
						"TradeConfirmed",
						"Both confirmed. Finishing the exchange."
					)
					elseif current.phase == "locked" then if current.confirms[viewer]
						then t("TradeWaiting", "You confirmed. Waiting for the other player.")
						else t("TradeLocked", "Both offers are locked. Review and confirm.")
					elseif current.locks[viewer] then t(
						"TradeOwnLocked",
						"Your offer is locked. Waiting for the other player."
					)
					elseif otherLocked then t(
						"TradeOtherLocked",
						"The other offer is locked. Review yours, then lock it."
					)
					elseif current.revision > 0 then t(
						"TradeChanged",
						"Offers changed. Review both and lock again."
					)
					else t("TradeChoose", "Choose your offer, then lock it.")
			)
			local ownOffer: TradeHub.HubOffer? = nil
			local sides: { TradeSide } = {}
			for _, participant in current.players do
				local key = tostring(participant.userId)
				local offer = current.offers[key]
				if participant.userId == trade.viewerUserId then
					ownOffer = offer
				end
				local offered: { Slot } = {}
				for _, stack in offer.items do
					table.insert(offered, {
						key = "TradeStack_" .. key .. "_" .. stack.itemId,
						itemId = stack.itemId,
						label = stack.label,
						count = stack.count,
					})
				end
				if #offered == 0 then
					table.insert(
						offered,
						{ key = "Empty", itemId = "", label = t("TradeNoItems", "No items offered"), count = 0 }
					)
				end
				table.insert(sides, if participant.userId == trade.viewerUserId then 1 else #sides + 1, {
					key = key,
					label = participant.displayName,
					coin = offer.coin,
					locked = current.locks[key] == true,
					confirmed = current.confirms[key] == true,
					slots = offered,
				})
			end
			append({ key = "TradeOffers", kind = "exchange", text = "", sides = sides })
			local function command(kind: string, offer: TradeOffer?)
				send(
					tradeIntent({ kind = kind, tradeId = current.tradeId, revision = current.revision, offer = offer })
				)
			end
			if current.phase == "confirmed" then
				button(
					"TradeRetry",
					t("TradeRetry", "Finish recording this exchange"),
					sends(tradeIntent({ kind = "retry", tradeId = current.tradeId }))
				)
			elseif current.phase == "open" or current.phase == "locked" then
				if current.phase == "locked" and not current.confirms[viewer] then
					button("TradeConfirm", t("TradeConfirm", "Confirm the full exchange"), function()
						command("confirm", nil)
					end)
				end
				button("TradeCancel", t("TradeCancel", "Cancel this trade"), function()
					command("cancel", nil)
				end)
				if ownOffer ~= nil then
					local offer = ownOffer
					local function change(itemId: string?, delta: number, coin: number)
						local items: { { itemId: string, count: number } } = {}
						local found = false
						for _, stack in offer.items do
							local count = stack.count
							if stack.itemId == itemId then
								count += delta
								found = true
							end
							if count > 0 then
								table.insert(items, { itemId = stack.itemId, count = count })
							end
						end
						if itemId ~= nil and not found and delta > 0 then
							table.insert(items, { itemId = itemId, count = delta })
						end
						command("offer", { coin = coin, items = items })
					end
					local coinActions: { RowAction } = {}
					for _, amount in { 1, 10, 100 } do
						if offer.coin + amount <= trade.coin then
							table.insert(coinActions, {
								key = "TradeCoinAdd_" .. amount,
								text = "+ " .. coinText(amount),
								selected = false,
								activated = function()
									change(nil, 0, offer.coin + amount)
								end,
							})
						end
					end
					if offer.coin > 0 then
						table.insert(coinActions, {
							key = "TradeCoinClear",
							text = t("TradeCoinClear", "Clear coin"),
							selected = false,
							activated = function()
								change(nil, 0, 0)
							end,
						})
					end
					if #coinActions > 0 then
						navigation("TradeCoinActions", coinActions)
					end
					local tradeSlots: { Slot } = {}
					local selectedItem: TradeHub.HubItem? = nil
					for _, item in trade.items do
						table.insert(tradeSlots, {
							key = "TradeInventory_" .. item.itemId,
							itemId = item.itemId,
							label = item.label,
							count = item.count,
							selected = state.selectedTrade == item.itemId,
							activated = function()
								host.selectTrade(item.itemId)
							end,
						})
						if item.itemId == state.selectedTrade then
							selectedItem = item
						end
					end
					label("TradeBagsHeading", t("BagsHeading", "Your bags"))
					if #tradeSlots > 0 then
						slots("TradeInventory", tradeSlots)
					else
						label("TradeBagsEmpty", t("TradeBagsEmpty", "No unworn, tradeable items in your bags."))
					end
					if selectedItem ~= nil then
						local item = selectedItem
						local offered = 0
						for _, stack in offer.items do
							if stack.itemId == item.itemId then
								offered = stack.count
							end
						end
						label(
							"TradeBag_" .. item.itemId,
							t("TradeBag", "%s · bags %d · offered %d", item.label, item.count, offered)
						)
						for _, amount in { 1, 5 } do
							if offered + amount <= item.count then
								button(
									"TradeAdd_" .. item.itemId .. "_" .. amount,
									t("TradeAdd", "Offer %d %s", amount, item.label),
									function()
										change(item.itemId, amount, offer.coin)
									end
								)
							end
						end
						if offered > 0 then
							button(
								"TradeRemove_" .. item.itemId,
								t("TradeRemove", "Remove %s from offer", item.label),
								function()
									change(item.itemId, -offered, offer.coin)
								end
							)
						end
					end
				end
				if current.phase == "open" and not current.locks[viewer] then
					button("TradeLock", t("TradeLock", "Lock this offer"), function()
						command("lock", nil)
					end)
				end
			end
		elseif trade.pendingId ~= false then
			button(
				"TradeRecover",
				t("TradeRecover", "Finish your pending exchange"),
				sends(tradeIntent({ kind = "retry", tradeId = trade.pendingId }))
			)
		else
			for _, candidate in nearby do
				if candidate.source == "nearby" then
					button(
						"TradeOpen_" .. candidate.userId,
						t("TradeOpen", "Trade with %s", candidate.displayName),
						sends(tradeIntent({ kind = "open", targetUserId = candidate.userId }))
					)
				end
			end
		end
	end

	section = "chat"
	local chatScope = state.chatScope
	local fellowship = projection.fellowship
	local audience = if chatScope == "party"
		then t("chat.party", "Group")
		elseif chatScope == "realm" then t("chat.realm", "Realm")
		elseif chatScope == "guild" then t("chat.guild", "Guild")
		elseif chatScope == "lfg" then t("chat.lfg", "LFG")
		elseif string.sub(chatScope, 1, 8) == "whisper:" then t("chat.whisper", "Private")
		else t("chat.local", "Local")
	label("ChatAudience", t("ChatAudience", "Chat Audience · %s", audience))
	local function scope(value: string): () -> ()
		return function()
			host.chatScope(value)
		end
	end
	button("ChatLocal", t("ChatLocal", "Use local chat"), scope("local"))
	button("ChatRealm", t("ChatRealm", "Use realm chat"), scope("realm"))
	button("ChatLFG", t("ChatLFG", "Find a group in this zone"), scope("lfg"))
	if type(party) == "table" then
		button("ChatParty", t("ChatParty", "Use group chat"), scope("party"))
	end
	if type(fellowship) == "table" then
		button("ChatGuild", t("ChatGuild", "Use guild chat"), scope("guild"))
	end
	local whispering: { [number]: boolean } = {}
	for _, whisper in whispers do
		whispering[whisper.userId] = true
		button(
			"WhisperChat_" .. tostring(whisper.userId),
			t("WhisperChat", "Talk Privately with %s", whisper.displayName),
			scope("whisper:" .. whisper.channelName)
		)
	end
	for _, candidate in nearby do
		if not whispering[candidate.userId] then
			button(
				"WhisperOpen_" .. tostring(candidate.userId),
				t("WhisperOpen", "Open a Private Chat with %s", candidate.displayName),
				sends({ kind = "whisper_open", targetUserId = candidate.userId })
			)
		end
		personSafety(candidate.userId, candidate.displayName)
	end
	label("ChatReportPointer", t("ReportPointer", REPORT_POINTER))

	section = "guild"
	label("GuildHeading", t("GuildHeading", "Guild"))
	local pendingGuildInvite = projection.pendingFellowshipInvite
	if type(pendingGuildInvite) == "table" then
		label(
			"GuildIncoming",
			if pendingGuildInvite.nameId ~= false
				then t(
					"GuildIncomingNamed",
					"%s invited you to the %s.",
					pendingGuildInvite.inviterDisplayName,
					guildName(pendingGuildInvite.nameId)
				)
				else t("GuildIncoming", "%s invited you to their guild.", pendingGuildInvite.inviterDisplayName)
		)
		label("GuildIncomingCreed", Panel.creedText(content, pendingGuildInvite.creed))
		button("GuildAccept", t("GuildAccept", "Accept guild invitation"), sends({ kind = "fellowship_accept" }))
		button("GuildDecline", t("GuildDecline", "Decline guild invitation"), sends({ kind = "fellowship_decline" }))
	end
	local formation = projection.formation
	if type(fellowship) ~= "table" and purse ~= nil then
		label("GuildPurse", purseText(purse))
	end
	if type(fellowship) ~= "table" and type(formation) == "table" then
		local invite = formation.incoming
		if type(invite) == "table" then
			label(
				"FormationIncoming",
				t(
					"FormationIncoming",
					"%s asks you to be a founder of the %s.",
					invite.proposerName,
					guildName(invite.nameId)
				)
			)
			button(
				"FormationConsent",
				t("FormationConsent", "Sign the guild charter"),
				sends({ kind = "formation_consent" })
			)
			button("FormationDecline", t("FormationDecline", "Decline charter"), sends({ kind = "formation_decline" }))
		end
		if formation.active then
			label(
				"FormationStatus",
				t(
					"FormationStatus",
					"Forming the %s · %d founders · %d fee held until the guild is founded",
					guildName(formation.nameId),
					#formation.founders,
					formation.feeCopper
				)
			)
			for _, founder in formation.founders do
				label(
					"FormationFounder_" .. tostring(founder.userId),
					t("FormationFounder", "Founder · %s", founder.displayName)
				)
			end
			if formation.isProposer then
				if formation.needed > formation.invitedCount then
					for _, candidate in nearby do
						button(
							"FormationInvite_" .. tostring(candidate.userId),
							t("FormationInvite", "Invite %s as a founder", candidate.displayName),
							sends({ kind = "formation_invite", targetUserId = candidate.userId })
						)
					end
				end
				if formation.canComplete then
					button(
						"FormationComplete",
						t("FormationComplete", "Found guild"),
						sends({ kind = "formation_complete" })
					)
				end
			end
			button(
				"FormationWithdraw",
				t("FormationWithdraw", "Withdraw and refund the fee"),
				sends({ kind = "formation_withdraw" })
			)
		elseif formation.phase == "cancelled" then
			label(
				"FormationCancelled",
				t("FormationCancelled", "The founding was cancelled. The fee is returned to the proposer.")
			)
		end
		if not formation.active and type(invite) ~= "table" then
			label(
				"GuildNone",
				t("GuildNoneFormation", "You have no guild. Found one with founders and a %d fee.", formation.feeCopper)
			)
			for _, nameId in content.guildNames do
				button(
					"GuildFound_" .. nameId,
					t("GuildFound", "Found the %s", guildName(nameId)),
					sends({ kind = "formation_start", nameId = nameId })
				)
			end
		end
	elseif type(fellowship) ~= "table" then
		label("GuildNone", t("GuildNone", "You have no guild."))
		for _, nameId in content.guildNames do
			button(
				"GuildFound_" .. nameId,
				t("GuildFound", "Found the %s", guildName(nameId)),
				sends({ kind = "fellowship_create", nameId = nameId })
			)
		end
	else
		label("GuildName", guildName(fellowship.nameId))
		local home = fellowship.home.label
		local founded = Panel.founded(fellowship.foundedAtSec)
		label(
			"GuildHome",
			(
				if home ~= false
					then t("GuildHome", "Banner · %s", home)
					else t("GuildHomeDefault", "Banner · home settlement")
			)
				.. " · "
				.. (
					if founded ~= nil
						then t("GuildFounded", "Founded %s", founded)
						else t("GuildFoundedUnknown", "Founded long ago")
				)
		)
		label("GuildCreed", t("GuildCreed", "Creed · %s", Panel.creedText(content, fellowship.creed)))
		if fellowship.canSetCreed then
			local function creed(field: string): () -> ()
				local nextCreed = Panel.creedNext(content, fellowship.creed, field)
				return sends({
					kind = "fellowship_creed",
					pursuits = nextCreed.pursuits,
					pace = nextCreed.pace,
					welcome = nextCreed.welcome,
				})
			end
			for _, id in content.creed.pursuits do
				button(
					"GuildCreedPursuit_" .. id,
					t("GuildCreedPursuit", "Pursuit · %s", text["pursuit." .. id] or id),
					creed(id)
				)
			end
			button("GuildCreedPace", t("GuildCreedPace", "Change pace"), creed("pace"))
			button("GuildCreedWelcome", t("GuildCreedWelcome", "Change welcome"), creed("welcome"))
		end
		local memberNames: { [number]: string } = {}
		for _, member in fellowship.members do
			local key = tostring(member.userId)
			memberNames[member.userId] = member.displayName
			append({
				key = "GuildMember_" .. key,
				kind = "label",
				text = member.displayName,
				detail = (if member.steward
					then t("role.steward", "Steward")
					elseif member.officer then t("role.officer", "Officer")
					else t("role.member", "Member")) .. " · " .. (if member.present
					then t("presence.here", "Here")
					else t("presence.away", "Away")),
			})
			if member.canRemove then
				button(
					"GuildRemove_" .. key,
					t("Remove", "Remove %s", member.displayName),
					sends({ kind = "fellowship_remove", targetUserId = member.userId })
				)
			end
			if member.canAppoint then
				button(
					"GuildAppoint_" .. key,
					t("GuildAppoint", "Make %s Officer", member.displayName),
					sends({ kind = "fellowship_promote", targetUserId = member.userId })
				)
			end
			if member.canDemote then
				button(
					"GuildDemote_" .. key,
					t("GuildDemote", "Return %s to Member", member.displayName),
					sends({ kind = "fellowship_demote", targetUserId = member.userId })
				)
			end
			if member.canPromote then
				button(
					"GuildTransfer_" .. key,
					t("GuildTransfer", "Make %s Steward", member.displayName),
					sends({ kind = "fellowship_transfer", targetUserId = member.userId })
				)
			end
		end
		if fellowship.canClaim then
			label(
				"GuildClaimNotice",
				t("GuildClaimNotice", "The steward has been away too long. As an officer you may claim stewardship.")
			)
			button("GuildClaim", t("GuildClaim", "Claim stewardship"), sends({ kind = "fellowship_claim" }))
		end
		local former = t("GuildFormerMember", "a former member")
		for index, entry in fellowship.audit do
			label(
				"GuildAudit_" .. tostring(index),
				t(
					"GuildAudit",
					"Stewardship claimed by %s from %s",
					memberNames[entry.userId] or former,
					memberNames[entry.fromUserId] or former
				)
			)
		end
		for _, candidate in Panel.guildInviteable(projection) or {} do
			button(
				"GuildInvite_" .. tostring(candidate.userId),
				t("GuildInvite", "Invite %s to the Guild", candidate.displayName),
				sends({ kind = "fellowship_invite", targetUserId = candidate.userId })
			)
		end
		button("GuildLeave", t("GuildLeave", "Leave guild"), sends({ kind = "fellowship_leave" }))
	end

	section = "mail"
	label("NotesHeading", t("NotesHeading", "Notes"))
	local notes = projection.notes
	if type(notes) ~= "table" or notes.available ~= true then
		label("NotesUnavailable", t("NotesUnavailable", "Notes are unavailable right now."))
	elseif notes.hidden == true then
		label("NotesHidden", t("NotesHidden", "Your chat settings hide notes."))
	else
		local noteLabel = notes.label or ""
		if notes.loaded == true and #notes.notes == 0 then
			label("NotesEmpty", t("NotesEmpty", "No notes yet."))
		end
		for _, note in notes.notes do
			append({
				key = "Note_" .. note.id,
				kind = "presetLabel",
				text = noteLabel
					.. " · "
					.. (if note.read then "" else t("NoteNew", "New · "))
					.. note.fromName
					.. ": "
					.. note.text,
			})
			if not note.read then
				button(
					"NoteRead_" .. note.id,
					t("NoteRead", "Mark Read"),
					sends({ kind = "note_read", noteId = note.id })
				)
			end
		end
		local composer = Panel.noteComposer(projection, state.noteRecipientId)
		local selected = composer.selected
		if #composer.recipients == 0 then
			label("NoteNoRecipients", t("NoteNoRecipients", "Send notes to guildmates or allies near you."))
		else
			label(
				"NoteTo",
				if selected ~= false
					then t("To", "To · %s", selected.displayName)
					else t("NoteChoose", "Choose who to send a note to")
			)
			for _, recipient in composer.recipients do
				button(
					"NoteTo_" .. tostring(recipient.userId),
					t(
						"NoteToRecipient",
						"Note to %s · %s",
						recipient.displayName,
						if recipient.source == "guild"
							then t("source.guild", "Guild")
							elseif recipient.source == "nearby" then t("source.nearby", "Nearby")
							else t("source.recent", "Recent Ally")
					),
					function()
						host.selectNoteRecipient(recipient.userId)
					end
				)
			end
			if selected ~= false then
				for _, phrase in composer.phrases do
					append({
						key = "NotePhrase_" .. phrase.id,
						kind = "presetButton",
						text = noteLabel .. " · " .. phrase.text,
						activated = sends({ kind = "note_send", targetUserId = selected.userId, phraseId = phrase.id }),
					})
				end
			end
		end
	end

	section = "market"
	local market = projection.market
	if type(market) == "table" and market.available == true then
		local coin = market.coin or 0
		local realm = if market.realmId ~= false then name("realm.", market.realmId) else nil
		local burned = t("MarketBurned", "%s%% of each sale is burned", tostring(market.feeBps / 100))
		local feeLine = t("MarketFee", "The seller receives the price minus the market fee.")
		label(
			"MarketHeading",
			if realm ~= nil
				then t("MarketHeadingRealm", "Market · %s realm · %s", realm, burned)
				else t("MarketHeading", "Market · %s", burned)
		)
		label("MarketCoin", purseText(coin))
		local function listing(key: string, count: number, itemName: string, price: number, commit: () -> ())
			ask(
				key,
				t("MarketList", "List %d %s at %s each", count, itemName, coinText(price)),
				t("MarketListTitle", "List for sale"),
				summary(
					t("MarketListing", "Listing · %d %s", count, itemName),
					t("MarketListPrice", "Price · %s each, %s in all", coinText(price), coinText(count * price)),
					nil,
					t("MarketListNote", "%s. You can take an unsold listing back.", burned)
				),
				t("MarketListTitle", "List for sale"),
				commit
			)
		end
		local function buy(key: string, value: string, what: string, from: string, price: string, commit: () -> ())
			ask(
				key,
				value,
				t("MarketBuyTitle", "Buy from the market"),
				summary(what, from, price, feeLine),
				t("Buy", "Buy"),
				commit
			)
		end
		for _, material in market.materials do
			local id = material.materialId
			label("Market_" .. id, t("MarketHeld", "%s · you hold %d", material.label, material.held))
			if #material.listings == 0 then
				label("MarketEmpty_" .. id, t("MarketEmpty", "No one is selling %s right now.", material.label))
			end
			for index, offer in material.listings do
				label(
					"MarketOffer_" .. id .. "_" .. tostring(index),
					t("MarketOffer", "%d at %s each", offer.count, coinText(offer.unitPrice))
				)
			end
			for _, quantity in { 1, 5 } do
				local offer = Panel.marketOffer(material.listings, quantity)
				if offer ~= nil and offer.maxCoin <= coin then
					buy(
						("MarketBuy%d_%s"):format(quantity, id),
						t("MarketBuy", "Buy %d %s for up to %s", quantity, material.label, coinText(offer.maxCoin)),
						t("MarketBuying", "Buying · %d %s", offer.quantity, material.label),
						t(
							"MarketBuyFrom",
							"From · the cheapest sellers at or under %s each",
							coinText(offer.ceilingUnitPrice)
						),
						t("MarketPayUpTo", "You pay up to %s", coinText(offer.maxCoin)),
						sends({
							kind = "market_buy",
							materialId = id,
							quantity = offer.quantity,
							ceilingUnitPrice = offer.ceilingUnitPrice,
						})
					)
				end
			end
			label(
				"MarketMerchant_" .. id,
				t(
					"MarketMerchant",
					"Merchant buys at %s, sells at %s",
					coinText(material.npcFloor),
					coinText(material.npcCeiling)
				)
			)
			if material.held >= 1 then
				ask(
					"MarketNpcSell_" .. id,
					t("MarketNpcSell", "Sell 1 %s to the merchant for %s", material.label, coinText(material.npcFloor)),
					t("MarketNpcSellTitle", "Sell to the merchant"),
					summary(
						t("MarketSelling", "Selling · 1 %s", material.label),
						t("MarketToMerchant", "To · the merchant"),
						t("MarketReceive", "You receive · %s", coinText(material.npcFloor)),
						nil
					),
					t("Sell", "Sell"),
					sends({ kind = "market_npc_sell", materialId = id, count = 1 })
				)
			end
			if coin >= material.npcCeiling then
				ask(
					"MarketNpcBuy_" .. id,
					t(
						"MarketNpcBuy",
						"Buy 1 %s from the merchant for %s",
						material.label,
						coinText(material.npcCeiling)
					),
					t("MarketNpcBuyTitle", "Buy from the merchant"),
					summary(
						t("MarketBuyingOne", "Buying · 1 %s", material.label),
						t("MarketFromMerchant", "From · the merchant"),
						t("MarketPay", "You pay · %s", coinText(material.npcCeiling)),
						nil
					),
					t("Buy", "Buy"),
					sends({ kind = "market_npc_buy", materialId = id, count = 1 })
				)
			end
			for _, own in material.own do
				button(
					"MarketCancel_" .. own.listingId,
					t(
						"MarketCancel",
						"Take back your %d %s listed at %s",
						own.count,
						material.label,
						coinText(own.unitPrice)
					),
					sends({ kind = "market_cancel", materialId = id, listingId = own.listingId })
				)
			end
			local draft = Panel.marketDraft(material, state.marketDrafts[id], market)
			if draft.canList then
				label(
					"MarketDraft_" .. id,
					t("MarketDraft", "Sell %d %s at %s each", draft.count, material.label, coinText(draft.price))
				)
				local function adjust(key: string, value: string, count: number, price: number)
					button(key .. id, value, function()
						host.marketDraft(id, count, price)
					end)
				end
				adjust("MarketFewer_", t("MarketFewer", "Sell Fewer"), draft.count - 1, draft.price)
				adjust("MarketMore_", t("MarketMore", "Sell More"), draft.count + 1, draft.price)
				adjust("MarketLower_", t("MarketLower", "Lower Price"), draft.count, draft.price - 1)
				adjust("MarketHigher_", t("MarketHigher", "Raise Price"), draft.count, draft.price + 1)
				listing(
					"MarketList_" .. id,
					draft.count,
					material.label,
					draft.price,
					sends({ kind = "market_list", materialId = id, count = draft.count, unitPrice = draft.price })
				)
			end
		end
		local search = market.search
		if type(search) == "table" then
			local query: Search = { materialId = search.materialId, ceilingUnitPrice = search.ceilingUnitPrice }
			local searchLabel = t("MarketSearchAll", "All materials")
			local materialIds: { string } = {}
			for _, material in market.materials do
				table.insert(materialIds, material.materialId)
				if material.materialId == search.materialId then
					searchLabel = material.label
				end
			end
			local function step(field: "material" | "ceiling"): () -> ()
				local nextQuery = Panel.marketSearchNext(query, materialIds, market.maxUnitPrice or 1, field)
				return sends({
					kind = "market_search",
					materialId = nextQuery.materialId,
					ceilingUnitPrice = nextQuery.ceilingUnitPrice,
				})
			end
			button("MarketSearchMaterial", t("MarketSearchMaterial", "Search · %s", searchLabel), step("material"))
			button(
				"MarketSearchCeiling",
				if search.ceilingUnitPrice == 0
					then t("filter.anyPrice", "Any price")
					else t("MarketSearchCeiling", "At most %s each", coinText(search.ceilingUnitPrice)),
				step("ceiling")
			)
			if #search.rows == 0 then
				label("MarketSearchEmpty", t("MarketSearchEmpty", "No listings match this search."))
			end
			for index, row in search.rows do
				label(
					"MarketSearchRow_" .. tostring(index),
					t(
						"MarketSearchRow",
						"%d %s at %s each%s",
						row.count,
						row.label,
						coinText(row.unitPrice),
						if row.own then t("Yours", " · yours") else ""
					)
				)
				for _, quantity in { 1, 5 } do
					local offer = Panel.marketSearchOffer(row, quantity, coin)
					if offer ~= nil then
						buy(
							("MarketSearchBuy%d_%d"):format(quantity, index),
							t("MarketSearchBuy", "Buy %d %s · up to %s", quantity, row.label, coinText(offer.maxCoin)),
							t("MarketBuying", "Buying · %d %s", offer.quantity, row.label),
							t(
								"MarketSearchFrom",
								"From · listings at or under %s each",
								coinText(offer.ceilingUnitPrice)
							),
							t("MarketPayUpTo", "You pay up to %s", coinText(offer.maxCoin)),
							sends({
								kind = "market_buy",
								materialId = row.materialId,
								quantity = offer.quantity,
								ceilingUnitPrice = offer.ceilingUnitPrice,
							})
						)
					end
				end
			end
		end
		local gear = projection.marketItems
		if type(gear) == "table" then
			local function filtered(filters: ItemFilters): () -> ()
				return sends({ kind = "market_item_search", filters = filters })
			end
			label("GearHeading", t("GearHeading", "Equipment, goods and recipes"))
			label("GearGuidance", t("GearGuidance", "Bound or equipped items cannot be sold."))
			for _, field in { "bookId", "slot", "level", "rarity", "family", "classId", "price" } do
				button(
					"GearFilter_" .. field,
					t("GearFilter", "Filter · %s", Panel.itemFilterLabel(content, gear.filters, field)),
					filtered(Panel.itemFilterNext(content, gear.filters, field))
				)
			end
			if gear.total == 0 then
				label("GearEmpty", t("GearEmpty", "No listings match these filters."))
			end
			for index, row in gear.rows do
				label(
					"GearRow_" .. tostring(index),
					t(
						"GearRow",
						"%s · %s · level %d · %s · %d at %s each%s",
						row.name,
						row.slot or row.family or "goods",
						row.levelReq or 0,
						row.rarity or "common",
						row.count,
						coinText(row.unitPrice),
						if row.own then t("Yours", " · yours") else ""
					)
				)
				local listingId = row.listingId
				if row.own then
					if listingId then
						button(
							"GearCancel_" .. tostring(index),
							t("GearCancel", "Cancel this listing"),
							sends({ kind = "market_cancel", materialId = row.bookId, listingId = listingId })
						)
					end
				elseif coin >= row.unitPrice then
					buy(
						"GearBuy_" .. tostring(index),
						t("GearBuy", "Buy 1 %s · %s", row.name, coinText(row.unitPrice)),
						t("MarketBuyingOne", "Buying · 1 %s", row.name),
						t("GearBuyFrom", "From · a market listing"),
						t("MarketPay", "You pay · %s", coinText(row.unitPrice)),
						sends({
							kind = "market_item_buy",
							itemId = row.itemId,
							quantity = 1,
							ceilingUnitPrice = row.unitPrice,
						})
					)
				end
			end
			local previous = Panel.itemFilterPage(gear.filters, -1, gear.total, gear.pageSize)
			local following = Panel.itemFilterPage(gear.filters, 1, gear.total, gear.pageSize)
			if previous ~= nil then
				button("GearPrevious", t("GearPrevious", "Previous page"), filtered(previous))
			end
			if following ~= nil then
				button("GearNext", t("GearNext", "Next page"), filtered(following))
			end
			for index, row in gear.own do
				label(
					"GearOwn_" .. tostring(index),
					t("GearOwn", "Your listing · %s · %d at %s each", row.name, row.count, coinText(row.unitPrice))
				)
				local listingId = row.listingId
				if listingId then
					button(
						"GearOwnCancel_" .. tostring(index),
						t("GearOwnCancel", "Cancel your %s", row.name),
						sends({ kind = "market_cancel", materialId = row.bookId, listingId = listingId })
					)
				end
			end
			label("GearSellHeading", t("GearSellHeading", "List an item from your bags"))
			if #gear.inventory == 0 then
				label("GearSellEmpty", t("GearSellEmpty", "You carry nothing the market accepts."))
			end
			for index, row in gear.inventory do
				if index > 8 then
					break
				end
				local key = tostring(index)
				local draft = Panel.itemDraft(row, state.marketDrafts[row.itemId])
				label(
					"GearSell_" .. key,
					t(
						"GearSell",
						"%s · you hold %d · listing %d at %s each",
						row.name,
						row.count,
						draft.count,
						coinText(draft.price)
					)
				)
				local step = math.max(1, draft.price // 10)
				local function adjust(prefix: string, value: string, count: number, price: number)
					button(prefix .. key, value, function()
						host.marketDraft(row.itemId, count, price)
					end)
				end
				adjust("GearFewer_", t("GearFewer", "Sell fewer %s", row.name), draft.count - 1, draft.price)
				adjust("GearMore_", t("GearMore", "Sell more %s", row.name), draft.count + 1, draft.price)
				adjust("GearLower_", t("GearLower", "Lower price"), draft.count, math.max(1, draft.price - step))
				adjust("GearHigher_", t("GearHigher", "Raise price"), draft.count, draft.price + step)
				ask(
					"GearList_" .. key,
					t("GearList", "List %d %s for %s each", draft.count, row.name, coinText(draft.price)),
					t("MarketListTitle", "List for sale"),
					summary(
						t("MarketListing", "Listing · %d %s", draft.count, row.name),
						t(
							"MarketListPrice",
							"Price · %s each, %s in all",
							coinText(draft.price),
							coinText(draft.count * draft.price)
						),
						nil,
						t("MarketListNote", "%s. You can take an unsold listing back.", burned)
					),
					t("MarketListTitle", "List for sale"),
					sends({
						kind = "market_item_list",
						itemId = row.itemId,
						count = draft.count,
						unitPrice = draft.price,
					})
				)
			end
		end
		button("MarketRefresh", t("MarketRefresh", "Refresh market"), sends({ kind = "market_refresh" }))
	elseif type(market) == "table" and market.available == false then
		label("MarketUnavailable", t("MarketUnavailable", "The market is unavailable right now. Refresh to try again."))
		button("MarketRefresh", t("MarketRefresh", "Refresh market"), sends({ kind = "market_refresh" }))
	end

	section = "guild"
	local guildBank = projection.guildBank
	if type(guildBank) == "table" and guildBank.available == true then
		local steward = guildBank.role == "steward"
		label(
			"GuildBankHeading",
			if steward
				then t("GuildBankSteward", "Guild bank · as steward you take without limit")
				else t("GuildBankHeading", "Guild bank · members take up to %d a day", guildBank.dailyLimit)
		)
		local labels: { [string]: string } = {}
		for _, material in guildBank.materials do
			local id = material.materialId
			labels[id] = material.label
			label(
				"GuildBank_" .. id,
				t("GuildBankRow", "%s · bank %d · you hold %d", material.label, material.stock, material.held)
			)
			if material.held >= 1 then
				ask(
					"GuildBankDeposit_" .. id,
					t("GuildBankDeposit", "Deposit 1 %s", material.label),
					t("GuildBankDepositTitle", "Deposit to the guild bank"),
					summary(
						t("GuildBankDepositing", "Depositing · 1 %s", material.label),
						t("GuildBankTo", "To · the guild bank"),
						nil,
						nil
					),
					t("GuildBankDepositConfirm", "Deposit"),
					sends({ kind = "guild_bank_deposit", materialId = id, count = 1 })
				)
			end
			if material.stock >= 1 then
				ask(
					"GuildBankWithdraw_" .. id,
					t("GuildBankWithdraw", "Take 1 %s", material.label),
					t("GuildBankWithdrawTitle", "Take from the guild bank"),
					summary(
						t("GuildBankTaking", "Taking · 1 %s", material.label),
						t("GuildBankFrom", "From · the guild bank"),
						nil,
						if steward
							then nil
							else t("GuildBankLimit", "Members take up to %d a day.", guildBank.dailyLimit)
					),
					t("GuildBankWithdrawConfirm", "Take"),
					sends({ kind = "guild_bank_withdraw", materialId = id, count = 1 })
				)
			end
		end
		for index, entry in guildBank.log do
			local material = labels[entry.materialId]
			if material ~= nil then
				label(
					"GuildBankLog_" .. tostring(index),
					t(
						"GuildBankLog",
						"A member %s %d %s",
						if entry.kind == "deposit"
							then t("GuildBankDeposited", "deposited")
							else t("GuildBankTook", "took"),
						entry.count,
						material
					)
				)
			end
		end
	end

	section = "party"
	label("RallyHeading", t("RallyHeading", "Realm rallies"))
	local joinedRally = projection.joinedRallyObjectiveId
	local joinedLabel = t("RallyGone", "Your rally is no longer available.")
	local listedRallies = 0
	for _, rally in rallies do
		local title, place = name("rally.", rally.titleId), name("place.", rally.landmarkId)
		if title ~= nil and place ~= nil then
			listedRallies += 1
			if rally.objectiveId == joinedRally then
				joinedLabel = t("RallyJoined", "Rally joined · %s · %s", title, place)
			else
				button(
					"Rally_" .. rally.objectiveId,
					t("RallyJoin", "Join %s · %s", title, place),
					sends({ kind = "rally_join", objectiveId = rally.objectiveId })
				)
			end
		end
	end
	if joinedRally ~= nil and joinedRally ~= false then
		label("RallyJoined", joinedLabel)
		button("RallyLeave", t("RallyLeave", "Leave rally"), sends({ kind = "rally_leave" }))
	elseif listedRallies == 0 then
		label(
			"RallyGuidance",
			if type(party) == "table"
				then t("RallyGuidanceGroup", "No active rallies in this area. You can still adventure with your group.")
				else t(
					"RallyGuidance",
					"No active rallies in this area. Meet nearby realm allies to form a group."
				)
		)
	end

	local extend = content.extend
	if extend ~= nil then
		extend({
			section = function(value: string)
				section = value
			end,
			append = append,
			label = label,
			button = button,
			ask = ask,
			say = t,
		})
	end

	local pending = state.review
	if pending ~= nil and pending.pane == pane then
		local review = pending
		local confirmRows: { Row } = {}
		local function put(key: string, kind: RowKind, value: string, activated: (() -> ())?)
			table.insert(confirmRows, { key = key, kind = kind, section = pane, text = value, activated = activated })
		end
		put("ReviewHeading", "label", review.title)
		local balance = if pane == "market" and type(market) == "table"
			then market.coin
			elseif pane == "mail" and type(mail) == "table" then mail.coin
			elseif pane == "trade" and type(trade) == "table" then trade.coin
			elseif pane == "guild" then purse
			else nil
		if balance ~= nil then
			put("ReviewPurse", "label", purseText(balance))
		end
		for index, line in review.lines do
			put("ReviewLine_" .. index, "label", line)
		end
		put("ReviewConfirm", "button", review.confirm, function()
			host.review(nil)
			review.commit()
		end)
		put("ReviewBack", "button", t("ReviewBack", "Back"), function()
			host.review(nil)
		end)
		return confirmRows
	end
	local selected: { Row } = {}
	for _, row in rows do
		if row.section == pane or row.section == "global" then
			table.insert(selected, row)
		end
	end
	return selected
end

return table.freeze(Panel)
