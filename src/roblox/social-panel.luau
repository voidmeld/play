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
type Targeted =
	"party_invite"
	| "party_remove"
	| "party_transfer_leader"
	| "fellowship_invite"
	| "fellowship_remove"
	| "fellowship_promote"
	| "fellowship_demote"
	| "fellowship_transfer"
	| "formation_invite"
	| "whisper_open"
type Draft = { read count: number, read price: number }

local DEFAULT_MARKET_PRICE = 10
local MAIL_COIN_LIMIT = 1000000000
local SEARCH_CEILINGS = { 0, 5, 10, 20, 50, 100 }
local ITEM_LEVELS: { [string]: { number } } = { ["1-3"] = { 1, 3 }, ["4-6"] = { 4, 6 }, ["7-10"] = { 7, 10 } }
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local GENERIC_REFUSAL = "That did not go through. Refresh and try again in a moment."
local REPORT_POINTER = "To report someone, open the Roblox menu (Esc or ☰) and choose Report."
local AUDIENCE_LABELS: { [string]: string } =
	{ party = "Group", realm = "Realm", guild = "Guild", lfg = "LFG", whisper = "Private", ["local"] = "Local" }
local TRADE_STATUS: { [string]: string } = {
	TradeSettled = "Exchange complete.",
	TradeStatusCancelled = "Trade cancelled.",
	TradeConfirmed = "Both confirmed. Finishing the exchange.",
	TradeWaiting = "You confirmed. Waiting for the other player.",
	TradeLocked = "Both offers are locked. Review and confirm.",
	TradeOwnLocked = "Your offer is locked. Waiting for the other player.",
	TradeOtherLocked = "The other offer is locked. Review yours, then lock it.",
	TradeChanged = "Offers changed. Review both and lock again.",
	TradeChoose = "Choose your offer, then lock it.",
}

local Panel = {}

local function say(text: { [string]: string }, key: string, default: string, ...: string | number): string
	local pattern = text[key] or default
	if select("#", ...) == 0 then
		return pattern
	end
	return string.format(pattern, ...)
end
Panel.say = say

local function without(candidates: { Candidate }, members: { read [number]: Member }): { Candidate }
	local ids: { [number]: boolean } = {}
	for _, member in members do
		ids[member.userId] = true
	end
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
	return without(candidates, party.members)
end

function Panel.guildInviteable(projection: Projection): { Candidate }?
	local fellowship = projection.fellowship
	if type(fellowship) ~= "table" or not fellowship.isSteward then
		return nil
	end
	return without(projection.candidates or {}, fellowship.members)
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
	local count, price = (draft and draft.count) or 1, (draft and draft.price) or cheapest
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

local function textFilters(filters: ItemFilters): { [string]: string? }
	return {
		bookId = filters.bookId,
		slot = filters.slot,
		rarity = filters.rarity,
		family = filters.family,
		classId = filters.classId,
	}
end

local function filterValue(filters: ItemFilters, field: string): string | number
	if field == "level" then
		return if filters.minLevel == nil
			then ""
			else ("%d-%d"):format(filters.minLevel, filters.maxLevel or filters.minLevel)
	elseif field == "price" then
		return filters.ceilingUnitPrice or 0
	end
	return textFilters(filters)[field] or ""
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
		local values = textFilters(out)
		values[field] = if chosen == "" then nil else chosen
		out.bookId, out.slot, out.rarity = values.bookId, values.slot, values.rarity
		out.family, out.classId = values.family, values.classId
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
	local count, price = (draft and draft.count) or 1, (draft and draft.price) or row.suggestedPrice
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

local function slot(
	key: string,
	item: { read itemId: string, read label: string },
	count: number,
	selected: boolean?,
	activated: (() -> ())?
): Slot
	return {
		key = key,
		itemId = item.itemId,
		label = item.label,
		count = count,
		selected = selected,
		activated = activated,
	}
end

local function mailIntent(command: MailCommand): MailIntent
	return { kind = "attachment_mail", command = command }
end

local function tradeIntent(command: TradeCommand): TradeIntent
	return { kind = "direct_trade", command = command }
end
function Panel.rows(input: Input): { Row }
	local projection, state, host, content = input.projection, input.state, input.host, input.content
	local text, coinText, purseText = content.text, content.coin, content.purse
	local pane = state.pane
	local nearby: { Candidate } = projection.candidates or {}
	local rallies: { Rally.Row } = projection.rallies or {}
	local purse = projection.purse
	local send = host.send
	local rows: { Row } = {}
	local section = "global"
	local function t(key: string, default: string, ...: string | number): string
		return say(text, key, default, ...)
	end
	local function refusal(reason: string?, key: string?, default: string?): string
		local known = if reason ~= nil then text[reason] else nil
		return known or t(key or "refusal", default or GENERIC_REFUSAL)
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
	local function note(key: string, default: string, ...: string | number)
		label(key, t(key, default, ...))
	end
	local function noteFor(key: string, id: string | number, default: string, ...: string | number)
		label(key .. "_" .. id, t(key, default, ...))
	end
	local function act(key: string, default: string, intent: Intent)
		button(key, t(key, default), sends(intent))
	end
	local function actFor(key: string, id: string | number, intent: Intent, default: string, ...: string | number)
		button(key .. "_" .. id, t(key, default, ...), sends(intent))
	end
	local function actOn(key: string, kind: Targeted, userId: number, default: string, ...: string | number)
		actFor(key, userId, { kind = kind, targetUserId = userId }, default, ...)
	end
	local function slots(key: string, items: { Slot })
		append({ key = key, kind = "slots", text = "", slots = items })
	end
	local function navigation(key: string, actions: { RowAction })
		append({ key = key, kind = "navigation", text = "", actions = actions })
	end
	local function field(key: string, value: string, default: string, changed: (string) -> ())
		append({
			key = key,
			kind = "input",
			text = value,
			placeholder = t(key, default),
			focused = host.mailFocus,
			changed = changed,
		})
	end
	local function presence(present: boolean): string
		return if present then t("presence.here", "Here") else t("presence.away", "Away")
	end
	local function memberRow(key: string, displayName: string, role: string, present: boolean)
		append({ key = key, kind = "label", text = displayName, detail = role .. " · " .. presence(present) })
	end
	local function personSafety(userId: number, displayName: string)
		button(
			"Mute_" .. userId,
			(if host.muted(userId) then t("Unmute", "Unmute ") else t("Mute", "Mute ")) .. displayName,
			function()
				host.toggleMute(userId, displayName)
			end
		)
		button("Block_" .. userId, t("Block", "Block ") .. displayName, function()
			host.block(userId)
		end)
	end
	local function name(prefix: string, id: string): string?
		return text[prefix .. id]
	end
	local function guildName(nameId: string | false): string
		return (if nameId == false then nil else name("guild.", nameId)) or t("guild.unnamed", "Unnamed Guild")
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
		act("RefusalRefresh", "Try again", { kind = "refresh" })
	end
	section = "party"
	local incoming = projection.incoming
	if type(incoming) == "table" then
		note("Incoming", "%s invited you to a group.", incoming.inviterName)
		act("Accept", "Accept group invitation", { kind = "party_accept" })
		act("Decline", "Decline group invitation", { kind = "party_decline" })
	end
	local party = projection.party
	if type(party) == "table" then
		note("PartyHeading", "Group Members")
		local isLeader = party.leaderUserId == party.viewerUserId
		if not isLeader or #party.members > 2 then
			act("Leave", "Leave group", { kind = "party_leave" })
		end
		if isLeader then
			act("Disband", "Disband group", { kind = "party_disband" })
		end
		local transfer = party.leaderTransfer
		if type(transfer) == "table" and transfer.canAccept then
			note("LeaderTransfer", "Your group leader offered you leadership. Accept within 30 seconds.")
			act("AcceptLeaderTransfer", "Accept group leadership", { kind = "party_accept_leader_transfer" })
		end
		for _, member in party.members do
			local userId, displayName = member.userId, member.displayName
			memberRow(
				"Member_" .. userId,
				displayName,
				if member.leader then t("role.leader", "Leader") else t("role.member", "Member"),
				member.present
			)
			local selectAlly = host.selectAlly
			if selectAlly ~= nil then
				button("TargetAlly_" .. userId, t("TargetAlly", "Target %s", displayName), function()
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
				personSafety(userId, displayName)
			end
		end
		label("PartyReportPointer", t("ReportPointer", REPORT_POINTER))
	end
	local candidates = Panel.inviteable(projection)
	local warband = projection.warband
	if type(warband) == "table" and warband.available then
		local function command(kind: string, targetUserId: number?, objectiveId: string?): Intent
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
			label(
				"WarbandGuidance",
				if type(party) ~= "table"
					then t("WarbandGuidanceSolo", "Form a group with realm allies to join a warband.")
					else t("WarbandGuidance", "Your group leader can form a warband or accept an invitation.")
			)
		end
		if warband.canAccept then
			act("WarbandAccept", "Accept whole-group invitation", command("accept"))
		end
		if warband.warbandId == nil and warband.isLeader then
			for _, rallyHost in warband.rallyHosts or {} do
				actFor(
					"WarbandRequest",
					rallyHost.leaderUserId,
					command("request_invite", rallyHost.leaderUserId, rallyHost.objectiveId),
					"Request invitation · %s · %s",
					rallyHost.leaderName,
					destination(rallyHost.objectiveId)
				)
			end
			act("WarbandFound", "Form warband with this group", command("found"))
		elseif warband.warbandId ~= nil then
			note("WarbandCredit", "Groups keep their own combat, loot and earned credit.")
			for _, unit in warband.units do
				noteFor(
					"WarbandUnit",
					unit.partyId,
					"%s · %s · %d members · %s",
					unit.leaderName,
					if unit.commander
						then t("role.commander", "Commander")
						elseif unit.assistant then t("role.assistant", "Assistant")
						else t("role.groupLeader", "Group leader"),
					unit.members,
					presence(unit.connected)
				)
				if warband.isCommander and not unit.commander then
					button(
						"WarbandAssistant_" .. unit.partyId,
						if unit.assistant
							then t("WarbandDismiss", "Dismiss assistant")
							else t("WarbandAppoint", "Appoint assistant"),
						sends(command("assistant", unit.leaderUserId))
					)
					actFor(
						"WarbandTransfer",
						unit.partyId,
						command("transfer", unit.leaderUserId),
						"Offer command to %s",
						unit.leaderName
					)
					actFor("WarbandRemove", unit.partyId, command("remove", unit.leaderUserId), "Remove this group")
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
				label("WarbandOrder", order.kind .. " · " .. destination(order.objectiveId))
			end
			if warband.rallyObjectiveId ~= nil then
				note("WarbandRally", "Shared rally · %s", destination(warband.rallyObjectiveId))
			end
			if warband.targetObjectiveId ~= nil then
				note("WarbandTarget", "Target marker · %s", destination(warband.targetObjectiveId))
			end
			if warband.canCommand then
				local function invite(key: string, userId: number, leaderName: string)
					button(
						key .. userId,
						t("WarbandInvite", "Invite %s's group", leaderName),
						sends(command("invite", userId))
					)
				end
				for _, request in warband.requests or {} do
					noteFor(
						"WarbandRequestFrom",
						request.leaderUserId,
						"%s requests a group invitation at %s",
						request.leaderName,
						destination(request.objectiveId)
					)
					invite("WarbandRequestedInvite_", request.leaderUserId, request.leaderName)
				end
				for _, candidate in nearby do
					invite("WarbandInvite_", candidate.userId, candidate.displayName)
				end
				for _, rally in rallies do
					local objectiveId = rally.objectiveId
					local title = name("rally.", rally.titleId) or rally.titleId
					for _, verb in { "Attack", "Defend", "Regroup", "NeedAid" } do
						button(
							"WarbandOrder_" .. verb .. "_" .. objectiveId,
							t("order." .. verb, if verb == "NeedAid" then "Need Aid" else verb) .. " · " .. title,
							sends(command("order:" .. verb, nil, objectiveId))
						)
					end
					button(
						"WarbandRally_" .. objectiveId,
						t("WarbandSetRally", "Set shared rally · %s", title),
						sends(command("rally", nil, objectiveId))
					)
					actFor(
						"WarbandMarker",
						objectiveId,
						command("marker", nil, objectiveId),
						"Mark target · %s",
						title
					)
				end
			end
		end
	end
	if candidates ~= nil then
		note("CandidatesHeading", "Nearby & Recent Realm Allies")
		for _, candidate in candidates do
			actOn(
				"Invite",
				"party_invite",
				candidate.userId,
				"Invite %s · %s",
				candidate.displayName,
				if candidate.source == "nearby" then t("source.nearby", "Nearby") else t("source.recent", "Recent Ally")
			)
		end
	end

	section = "mail"
	local mail = projection.mail
	if type(mail) == "table" then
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
		act("MailRefresh", "Refresh mail", mailIntent({ kind = "refresh" }))
		local reply = mail.reply
		if type(reply) == "table" and reply.action ~= "refresh" then
			local lookup = reply.action == "lookup"
			label(
				if lookup then "MailLookupRefusal" else "MailReply",
				if reply.pending
					then t("MailPending", "Mail is still being recorded. Refresh or retry the same envelope.")
					elseif not reply.ok then refusal(reply.reason)
					elseif lookup then t("MailFound", "Character found.")
					else t("MailRecorded", "Mail action recorded.")
			)
		end
		if not mail.available then
			note("MailUnavailable", "Mailbox unavailable. Refresh to check its status.")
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
				local id = envelope.id
				button("MailBack", t("MailBack", "Back to inbox and sent mail"), function()
					host.selectMail("")
				end)
				label("MailSender", correspondent(envelope))
				label("MailSubject", envelope.subject)
				note("MailValue", "%s · %d days until return", coinText(envelope.coin), envelope.daysLeft)
				local attachments: { Slot } = {}
				for _, item in envelope.items do
					table.insert(attachments, slot(item.itemId, item, item.count))
				end
				if #attachments > 0 then
					slots("MailAttachments", attachments)
				end
				if envelope.canClaim then
					actFor("MailClaim", id, mailIntent({ kind = "claim", id = id }), "Take attachments")
				end
				if envelope.canReclaim then
					button(
						"MailReclaim_" .. id,
						if envelope.stored
							then t("MailCollect", "Collect stored mail")
							else t("MailReclaim", "Take back expired mail"),
						sends(mailIntent({ kind = "return", id = id }))
					)
				end
				if envelope.incoming and envelope.phase == "in_transit" then
					actFor("MailReturn", id, mailIntent({ kind = "return", id = id }), "Return to sender")
				end
				actFor("MailRetry", id, mailIntent({ kind = "retry", id = id }), "Retry this envelope")
			else
				if #mail.rows == 0 then
					note("MailEmpty", "No mail. Items and coin sent to this character will appear here.")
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
			field("MailRecipientName", draft.userText or "", "Recipient character name", function(value: string)
				host.mailDraft("userText", string.sub(value, 1, 20))
				host.mailDraft("characterId", nil)
			end)
			act("MailLookup", "Find character", mailIntent({ kind = "lookup", characterName = draft.userText or "" }))
			local selected: MailHub.HubRecipient? = nil
			for _, recipient in mail.recipients do
				local chosen = recipient.characterId == draft.characterId
				if chosen then
					selected = recipient
				end
				button(
					"MailRecipient_" .. recipient.characterId,
					recipient.displayName .. (if chosen then t("MailSelected", " · selected") else ""),
					function()
						host.mailDraft("characterId", recipient.characterId)
					end
				)
			end
			local selectedItem: MailHub.HubItem? = nil
			local inventory: { Slot } = {}
			for _, item in mail.items do
				local chosen = item.itemId == draft.itemId
				if chosen then
					selectedItem = item
				end
				table.insert(
					inventory,
					slot(item.itemId, item, item.count, chosen, function()
						host.mailDraft("itemId", item.itemId)
					end)
				)
			end
			note("MailAttachmentHeading", "Choose an attachment")
			if #inventory > 0 then
				slots("MailBagSlots", inventory)
			else
				note("MailNoAttachments", "Your bags contain no tradeable attachments.")
			end
			button("MailNoItem", t("MailNoItem", "Remove item attachment"), function()
				host.mailDraft("itemId", false)
			end)
			local countCap = if selectedItem ~= nil then selectedItem.count else 1
			local count = math.clamp(draft.count, 1, countCap)
			if selectedItem ~= nil then
				field("MailCountInput", tostring(count), "Item quantity", function(value: string)
					host.mailDraft("count", Panel.amount(value, count, 1, countCap))
				end)
			end
			local coinCap = math.min(mail.coin, MAIL_COIN_LIMIT)
			local coin = math.clamp(draft.coin, 0, coinCap)
			note("MailCoinAmount", "Coin to enclose")
			field("MailCoinInput", tostring(coin), "Coin amount", function(value: string)
				host.mailDraft("coin", Panel.amount(value, coin, 0, coinCap))
			end)
			if selected ~= nil and (selectedItem ~= nil or coin > 0) then
				local attached: { string } = {}
				if selectedItem ~= nil then
					table.insert(attached, ("%d %s"):format(count, selectedItem.label))
				end
				if coin > 0 then
					table.insert(attached, coinText(coin))
				end
				ask(
					"MailSend",
					t("MailSend", "Review mail to %s", selected.displayName),
					t("MailSendTitle", "Send this mail"),
					summary(
						t("MailSending", "Sending · %s", table.concat(attached, t("and", " and "))),
						t("To", "To · %s", selected.displayName),
						nil,
						t("MailSendNote", "It leaves your bags now and returns to you if it is not claimed in time.")
					),
					t("MailSendConfirm", "Send mail"),
					sends(mailIntent({
						kind = "send",
						requestId = mail.requestId,
						recipientId = selected.userId,
						recipientCharacterId = selected.characterId,
						attachments = {
							coin = coin,
							items = if selectedItem ~= nil
								then { { itemId = selectedItem.itemId, count = count } }
								else {},
						},
					}))
				)
			end
		end
	end

	section = "bank"
	local bank = projection.personalBank
	if type(bank) == "table" then
		note("PersonalBankHeading", "%s · %d/%d slots", bank.bankerLabel, bank.slotsUsed, bank.slotCap)
		if bank.available ~= true then
			note("PersonalBankReach", "Visit the bank keeper, then refresh.")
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
					else refusal(
						reply.reason,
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
		local pending = bank.pending
		if state.bankOpen and type(pending) == "table" then
			note("PersonalBankPending", "Save unconfirmed. Confirm the same transfer before moving other items.")
			act(
				"PersonalBankRetry",
				"Confirm pending transfer",
				{ kind = "personal_bank_transfer", transfer = pending }
			)
		elseif state.bankOpen then
			local categories: { RowAction } = {}
			for _, category in { "all", "materials", "items" } do
				table.insert(categories, {
					key = "PersonalBankCategory_" .. category,
					text = t("bank." .. category, string.upper(string.sub(category, 1, 1)) .. string.sub(category, 2)),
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
				local chosen = item.itemId == state.selectedBank
				if chosen then
					selectedItem = item
				end
				local function stack(into: { Slot }, prefix: string, count: number)
					if count > 0 then
						table.insert(
							into,
							slot(prefix .. item.itemId, item, count, chosen, function()
								host.selectBank(item.itemId)
							end)
						)
					end
				end
				stack(bags, "PersonalBankBag_", item.carried)
				stack(stored, "PersonalBankStored_", item.stored)
			end
			if #bags > 0 then
				label("PersonalBankBagsHeading", t("BagsHeading", "Your bags"))
				slots("PersonalBankBags", bags)
			end
			if #stored > 0 then
				note("PersonalBankStoredHeading", "Stored with %s", bank.bankerLabel)
				slots("PersonalBankStored", stored)
			end
			if selectedItem ~= nil then
				local item = selectedItem
				noteFor(
					"PersonalBankItem",
					item.itemId,
					"%s · bags %d · bank %d",
					item.label,
					item.carried,
					item.stored
				)
				local function move(kind: "deposit" | "withdraw", held: number, verb: string, place: string)
					for _, quantity in { 1, 5 } do
						if held < quantity then
							continue
						end
						ask(
							"PersonalBank_" .. kind .. "_" .. item.itemId .. "_" .. quantity,
							t("PersonalBankMove", "%s %d %s → %s", verb, quantity, item.label, place),
							t("PersonalBankMoveTitle", "%s these items", verb),
							summary(
								("%s · %d %s"):format(verb, quantity, item.label),
								t("PersonalBankMoveTo", "To · your %s with %s", place, bank.bankerLabel)
							),
							verb,
							sends({
								kind = "personal_bank_transfer",
								transfer = {
									kind = kind,
									itemId = item.itemId,
									count = quantity,
									bankerId = bank.bankerId,
									requestId = bank.requestId,
								},
							})
						)
					end
				end
				if bank.available then
					move("deposit", item.carried, t("BankStore", "Store"), t("BankBank", "bank"))
					move("withdraw", item.stored, t("BankTake", "Take"), t("BankBags", "bags"))
				end
			elseif shown > 0 then
				note("PersonalBankSelection", "Choose a stack to store or take items.")
			end
			if shown == 0 then
				note("PersonalBankEmpty", "No items in this category.")
			end
		end
	end

	section = "trade"
	local trade = projection.directTrade
	if type(trade) == "table" then
		label("TradeHeading", purseText(trade.coin))
		local tradeState = trade.state
		if type(tradeState) ~= "table" then
			act("TradeRefresh", "Refresh trade and bags", { kind = "refresh" })
			note(
				"TradeGuidance",
				"Both offers must be reviewed and confirmed. Changing an offer resets both confirmations."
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
					else refusal(
						reason,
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
				otherLocked = otherLocked or (key ~= viewer and locked)
			end
			local status = if current.phase == "settled"
				then "TradeSettled"
				elseif current.phase == "cancelled" then "TradeStatusCancelled"
				elseif current.phase == "confirmed" then "TradeConfirmed"
				elseif current.phase == "locked" then (if current.confirms[viewer]
					then "TradeWaiting"
					else "TradeLocked")
				elseif current.locks[viewer] then "TradeOwnLocked"
				elseif otherLocked then "TradeOtherLocked"
				elseif current.revision > 0 then "TradeChanged"
				else "TradeChoose"
			label("TradeStatus", t(status, TRADE_STATUS[status]))
			local ownOffer: TradeHub.HubOffer? = nil
			local sides: { TradeSide } = {}
			for _, participant in current.players do
				local key = tostring(participant.userId)
				local offer = current.offers[key]
				local own = participant.userId == trade.viewerUserId
				if own then
					ownOffer = offer
				end
				local offered: { Slot } = {}
				for _, stack in offer.items do
					table.insert(offered, slot("TradeStack_" .. key .. "_" .. stack.itemId, stack, stack.count))
				end
				if #offered == 0 then
					local none = { itemId = "", label = t("TradeNoItems", "No items offered") }
					table.insert(offered, slot("Empty", none, 0))
				end
				table.insert(sides, if own then 1 else #sides + 1, {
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
			local function commands(key: string, default: string, kind: string)
				button(key, t(key, default), function()
					command(kind)
				end)
			end
			if current.phase == "confirmed" then
				act(
					"TradeRetry",
					"Finish recording this exchange",
					tradeIntent({ kind = "retry", tradeId = current.tradeId })
				)
			elseif current.phase == "open" or current.phase == "locked" then
				if current.phase == "locked" and not current.confirms[viewer] then
					commands("TradeConfirm", "Confirm the full exchange", "confirm")
				end
				commands("TradeCancel", "Cancel this trade", "cancel")
				if ownOffer ~= nil then
					local offer = ownOffer
					local function change(itemId: string?, delta: number, coin: number): () -> ()
						return function()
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
					end
					local coinActions: { RowAction } = {}
					local function coinAction(key: string, value: string, coin: number)
						table.insert(
							coinActions,
							{ key = key, text = value, selected = false, activated = change(nil, 0, coin) }
						)
					end
					for _, amount in { 1, 10, 100 } do
						if offer.coin + amount <= trade.coin then
							coinAction("TradeCoinAdd_" .. amount, "+ " .. coinText(amount), offer.coin + amount)
						end
					end
					if offer.coin > 0 then
						coinAction("TradeCoinClear", t("TradeCoinClear", "Clear coin"), 0)
					end
					if #coinActions > 0 then
						navigation("TradeCoinActions", coinActions)
					end
					local tradeSlots: { Slot } = {}
					local selectedItem: TradeHub.HubItem? = nil
					for _, item in trade.items do
						local chosen = state.selectedTrade == item.itemId
						table.insert(
							tradeSlots,
							slot("TradeInventory_" .. item.itemId, item, item.count, chosen, function()
								host.selectTrade(item.itemId)
							end)
						)
						if chosen then
							selectedItem = item
						end
					end
					label("TradeBagsHeading", t("BagsHeading", "Your bags"))
					if #tradeSlots > 0 then
						slots("TradeInventory", tradeSlots)
					else
						note("TradeBagsEmpty", "No unworn, tradeable items in your bags.")
					end
					if selectedItem ~= nil then
						local item = selectedItem
						local offered = 0
						for _, stack in offer.items do
							if stack.itemId == item.itemId then
								offered = stack.count
							end
						end
						noteFor("TradeBag", item.itemId, "%s · bags %d · offered %d", item.label, item.count, offered)
						for _, amount in { 1, 5 } do
							if offered + amount <= item.count then
								button(
									"TradeAdd_" .. item.itemId .. "_" .. amount,
									t("TradeAdd", "Offer %d %s", amount, item.label),
									change(item.itemId, amount, offer.coin)
								)
							end
						end
						if offered > 0 then
							button(
								"TradeRemove_" .. item.itemId,
								t("TradeRemove", "Remove %s from offer", item.label),
								change(item.itemId, -offered, offer.coin)
							)
						end
					end
				end
				if current.phase == "open" and not current.locks[viewer] then
					commands("TradeLock", "Lock this offer", "lock")
				end
			end
		elseif trade.pendingId ~= false then
			act(
				"TradeRecover",
				"Finish your pending exchange",
				tradeIntent({ kind = "retry", tradeId = trade.pendingId })
			)
		else
			for _, candidate in nearby do
				if candidate.source == "nearby" then
					local intent = tradeIntent({ kind = "open", targetUserId = candidate.userId })
					actFor("TradeOpen", candidate.userId, intent, "Trade with %s", candidate.displayName)
				end
			end
		end
	end

	section = "chat"
	local chatScope = state.chatScope
	local fellowship = projection.fellowship
	local audience = if chatScope ~= "whisper" and AUDIENCE_LABELS[chatScope] ~= nil
		then chatScope
		elseif string.sub(chatScope, 1, 8) == "whisper:" then "whisper"
		else "local"
	note("ChatAudience", "Chat Audience · %s", t("chat." .. audience, AUDIENCE_LABELS[audience]))
	local function scope(key: string, value: string, chosen: string)
		button(key, value, function()
			host.chatScope(chosen)
		end)
	end
	scope("ChatLocal", t("ChatLocal", "Use local chat"), "local")
	scope("ChatRealm", t("ChatRealm", "Use realm chat"), "realm")
	scope("ChatLFG", t("ChatLFG", "Find a group in this zone"), "lfg")
	if type(party) == "table" then
		scope("ChatParty", t("ChatParty", "Use group chat"), "party")
	end
	if type(fellowship) == "table" then
		scope("ChatGuild", t("ChatGuild", "Use guild chat"), "guild")
	end
	local whispers: { Whispers.View } = projection.whispers or {}
	local whispering: { [number]: boolean } = {}
	for _, whisper in whispers do
		whispering[whisper.userId] = true
		scope(
			"WhisperChat_" .. whisper.userId,
			t("WhisperChat", "Talk Privately with %s", whisper.displayName),
			"whisper:" .. whisper.channelName
		)
	end
	for _, candidate in nearby do
		local userId = candidate.userId
		if not whispering[userId] then
			actOn("WhisperOpen", "whisper_open", userId, "Open a Private Chat with %s", candidate.displayName)
		end
		personSafety(userId, candidate.displayName)
	end
	label("ChatReportPointer", t("ReportPointer", REPORT_POINTER))

	section = "guild"
	note("GuildHeading", "Guild")
	local pendingGuildInvite = projection.pendingFellowshipInvite
	if type(pendingGuildInvite) == "table" then
		local nameId, inviter = pendingGuildInvite.nameId, pendingGuildInvite.inviterDisplayName
		label(
			"GuildIncoming",
			if nameId ~= false
				then t("GuildIncomingNamed", "%s invited you to the %s.", inviter, guildName(nameId))
				else t("GuildIncoming", "%s invited you to their guild.", inviter)
		)
		label("GuildIncomingCreed", Panel.creedText(content, pendingGuildInvite.creed))
		act("GuildAccept", "Accept guild invitation", { kind = "fellowship_accept" })
		act("GuildDecline", "Decline guild invitation", { kind = "fellowship_decline" })
	end
	local formation = projection.formation
	if type(fellowship) ~= "table" and purse ~= nil then
		label("GuildPurse", purseText(purse))
	end
	local function foundable(kind: "fellowship_create" | "formation_start")
		for _, nameId in content.guildNames do
			actFor("GuildFound", nameId, { kind = kind, nameId = nameId }, "Found the %s", guildName(nameId))
		end
	end
	if type(fellowship) ~= "table" and type(formation) == "table" then
		local invite = formation.incoming
		if type(invite) == "table" then
			note(
				"FormationIncoming",
				"%s asks you to be a founder of the %s.",
				invite.proposerName,
				guildName(invite.nameId)
			)
			act("FormationConsent", "Sign the guild charter", { kind = "formation_consent" })
			act("FormationDecline", "Decline charter", { kind = "formation_decline" })
		end
		if formation.active then
			note(
				"FormationStatus",
				"Forming the %s · %d founders · %d fee held until the guild is founded",
				guildName(formation.nameId),
				#formation.founders,
				formation.feeCopper
			)
			for _, founder in formation.founders do
				noteFor("FormationFounder", founder.userId, "Founder · %s", founder.displayName)
			end
			if formation.isProposer then
				if formation.needed > formation.invitedCount then
					for _, candidate in nearby do
						actOn(
							"FormationInvite",
							"formation_invite",
							candidate.userId,
							"Invite %s as a founder",
							candidate.displayName
						)
					end
				end
				if formation.canComplete then
					act("FormationComplete", "Found guild", { kind = "formation_complete" })
				end
			end
			act("FormationWithdraw", "Withdraw and refund the fee", { kind = "formation_withdraw" })
		elseif formation.phase == "cancelled" then
			note("FormationCancelled", "The founding was cancelled. The fee is returned to the proposer.")
		end
		if not formation.active and type(invite) ~= "table" then
			label(
				"GuildNone",
				t("GuildNoneFormation", "You have no guild. Found one with founders and a %d fee.", formation.feeCopper)
			)
			foundable("formation_start")
		end
	elseif type(fellowship) ~= "table" then
		note("GuildNone", "You have no guild.")
		foundable("fellowship_create")
	else
		label("GuildName", guildName(fellowship.nameId))
		local home = fellowship.home.label
		local founded = Panel.founded(fellowship.foundedAtSec)
		local banner = if home ~= false
			then t("GuildHome", "Banner · %s", home)
			else t("GuildHomeDefault", "Banner · home settlement")
		local since = if founded ~= nil
			then t("GuildFounded", "Founded %s", founded)
			else t("GuildFoundedUnknown", "Founded long ago")
		label("GuildHome", banner .. " · " .. since)
		note("GuildCreed", "Creed · %s", Panel.creedText(content, fellowship.creed))
		if fellowship.canSetCreed then
			local function creed(id: string): Intent
				local chosen = Panel.creedNext(content, fellowship.creed, id)
				return {
					kind = "fellowship_creed",
					pursuits = chosen.pursuits,
					pace = chosen.pace,
					welcome = chosen.welcome,
				}
			end
			for _, id in content.creed.pursuits do
				actFor("GuildCreedPursuit", id, creed(id), "Pursuit · %s", text["pursuit." .. id] or id)
			end
			act("GuildCreedPace", "Change pace", creed("pace"))
			act("GuildCreedWelcome", "Change welcome", creed("welcome"))
		end
		local memberNames: { [number]: string } = {}
		for _, member in fellowship.members do
			local userId, displayName = member.userId, member.displayName
			memberNames[userId] = displayName
			memberRow(
				"GuildMember_" .. userId,
				displayName,
				if member.steward
					then t("role.steward", "Steward")
					elseif member.officer then t("role.officer", "Officer")
					else t("role.member", "Member"),
				member.present
			)
			if member.canRemove then
				button(
					"GuildRemove_" .. userId,
					t("Remove", "Remove %s", displayName),
					sends({ kind = "fellowship_remove", targetUserId = userId })
				)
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
			noteFor(
				"GuildAudit",
				index,
				"Stewardship claimed by %s from %s",
				memberNames[entry.userId] or former,
				memberNames[entry.fromUserId] or former
			)
		end
		for _, candidate in Panel.guildInviteable(projection) or {} do
			actOn("GuildInvite", "fellowship_invite", candidate.userId, "Invite %s to the Guild", candidate.displayName)
		end
		act("GuildLeave", "Leave guild", { kind = "fellowship_leave" })
	end

	section = "mail"
	note("NotesHeading", "Notes")
	local notes = projection.notes
	if type(notes) ~= "table" or notes.available ~= true then
		note("NotesUnavailable", "Notes are unavailable right now.")
	elseif notes.hidden == true then
		note("NotesHidden", "Your chat settings hide notes.")
	else
		local noteLabel = (notes.label or "") .. " · "
		if notes.loaded == true and #notes.notes == 0 then
			note("NotesEmpty", "No notes yet.")
		end
		for _, entry in notes.notes do
			append({
				key = "Note_" .. entry.id,
				kind = "presetLabel",
				text = noteLabel
					.. (if entry.read then "" else t("NoteNew", "New · "))
					.. entry.fromName
					.. ": "
					.. entry.text,
			})
			if not entry.read then
				actFor("NoteRead", entry.id, { kind = "note_read", noteId = entry.id }, "Mark Read")
			end
		end
		local composer = Panel.noteComposer(projection, state.noteRecipientId)
		local selected = composer.selected
		if #composer.recipients == 0 then
			note("NoteNoRecipients", "Send notes to guildmates or allies near you.")
		else
			label(
				"NoteTo",
				if selected ~= false
					then t("To", "To · %s", selected.displayName)
					else t("NoteChoose", "Choose who to send a note to")
			)
			for _, recipient in composer.recipients do
				local source = if recipient.source == "guild"
					then t("source.guild", "Guild")
					elseif recipient.source == "nearby" then t("source.nearby", "Nearby")
					else t("source.recent", "Recent Ally")
				button(
					"NoteTo_" .. recipient.userId,
					t("NoteToRecipient", "Note to %s · %s", recipient.displayName, source),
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
						text = noteLabel .. phrase.text,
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
		local realm: string? = if market.realmId ~= false then name("realm.", market.realmId) else nil
		local burned = t("MarketBurned", "%s%% of each sale is burned", tostring(market.feeBps / 100))
		local feeLine = t("MarketFee", "The seller receives the price minus the market fee.")
		label(
			"MarketHeading",
			if realm ~= nil
				then t("MarketHeadingRealm", "Market · %s realm · %s", realm, burned)
				else t("MarketHeading", "Market · %s", burned)
		)
		label("MarketCoin", purseText(coin))
		local function listing(key: string, value: string, itemName: string, draft: Draft, intent: Intent)
			local count, price = draft.count, draft.price
			ask(
				key,
				value,
				t("MarketListTitle", "List for sale"),
				summary(
					t("MarketListing", "Listing · %d %s", count, itemName),
					t("MarketListPrice", "Price · %s each, %s in all", coinText(price), coinText(count * price)),
					nil,
					t("MarketListNote", "%s. You can take an unsold listing back.", burned)
				),
				t("MarketListTitle", "List for sale"),
				sends(intent)
			)
		end
		local function buy(key: string, value: string, what: string, from: string, price: string, intent: Intent)
			ask(
				key,
				value,
				t("MarketBuyTitle", "Buy from the market"),
				summary(what, from, price, feeLine),
				t("Buy", "Buy"),
				sends(intent)
			)
		end
		local function buyOffer(key: string, value: string, id: string, itemName: string, from: string, offer: Offer)
			buy(
				key,
				value,
				t("MarketBuying", "Buying · %d %s", offer.quantity, itemName),
				from,
				t("MarketPayUpTo", "You pay up to %s", coinText(offer.maxCoin)),
				{
					kind = "market_buy",
					materialId = id,
					quantity = offer.quantity,
					ceilingUnitPrice = offer.ceilingUnitPrice,
				}
			)
		end
		local function adjuster(id: string, itemId: string)
			return function(key: string, value: string, count: number, price: number)
				button(key .. "_" .. id, value, function()
					host.marketDraft(itemId, count, price)
				end)
			end
		end
		for _, material in market.materials do
			local id, itemName = material.materialId, material.label
			label("Market_" .. id, t("MarketHeld", "%s · you hold %d", itemName, material.held))
			if #material.listings == 0 then
				noteFor("MarketEmpty", id, "No one is selling %s right now.", itemName)
			end
			for index, offer in material.listings do
				noteFor("MarketOffer", id .. "_" .. index, "%d at %s each", offer.count, coinText(offer.unitPrice))
			end
			for _, quantity in { 1, 5 } do
				local offer = Panel.marketOffer(material.listings, quantity)
				if offer ~= nil and offer.maxCoin <= coin then
					buyOffer(
						("MarketBuy%d_%s"):format(quantity, id),
						t("MarketBuy", "Buy %d %s for up to %s", quantity, itemName, coinText(offer.maxCoin)),
						id,
						itemName,
						t(
							"MarketBuyFrom",
							"From · the cheapest sellers at or under %s each",
							coinText(offer.ceilingUnitPrice)
						),
						offer
					)
				end
			end
			local floor, ceiling = coinText(material.npcFloor), coinText(material.npcCeiling)
			noteFor("MarketMerchant", id, "Merchant buys at %s, sells at %s", floor, ceiling)
			if material.held >= 1 then
				ask(
					"MarketNpcSell_" .. id,
					t("MarketNpcSell", "Sell 1 %s to the merchant for %s", itemName, floor),
					t("MarketNpcSellTitle", "Sell to the merchant"),
					summary(
						t("MarketSelling", "Selling · 1 %s", itemName),
						t("MarketToMerchant", "To · the merchant"),
						t("MarketReceive", "You receive · %s", floor)
					),
					t("Sell", "Sell"),
					sends({ kind = "market_npc_sell", materialId = id, count = 1 })
				)
			end
			if coin >= material.npcCeiling then
				ask(
					"MarketNpcBuy_" .. id,
					t("MarketNpcBuy", "Buy 1 %s from the merchant for %s", itemName, ceiling),
					t("MarketNpcBuyTitle", "Buy from the merchant"),
					summary(
						t("MarketBuyingOne", "Buying · 1 %s", itemName),
						t("MarketFromMerchant", "From · the merchant"),
						t("MarketPay", "You pay · %s", ceiling)
					),
					t("Buy", "Buy"),
					sends({ kind = "market_npc_buy", materialId = id, count = 1 })
				)
			end
			for _, own in material.own do
				actFor(
					"MarketCancel",
					own.listingId,
					{ kind = "market_cancel", materialId = id, listingId = own.listingId },
					"Take back your %d %s listed at %s",
					own.count,
					itemName,
					coinText(own.unitPrice)
				)
			end
			local draft = Panel.marketDraft(material, state.marketDrafts[id], market)
			if draft.canList then
				local count, price = draft.count, draft.price
				noteFor("MarketDraft", id, "Sell %d %s at %s each", count, itemName, coinText(price))
				local adjust = adjuster(id, id)
				adjust("MarketFewer", t("MarketFewer", "Sell Fewer"), count - 1, price)
				adjust("MarketMore", t("MarketMore", "Sell More"), count + 1, price)
				adjust("MarketLower", t("MarketLower", "Lower Price"), count, price - 1)
				adjust("MarketHigher", t("MarketHigher", "Raise Price"), count, price + 1)
				listing(
					"MarketList_" .. id,
					t("MarketList", "List %d %s at %s each", count, itemName, coinText(price)),
					itemName,
					draft,
					{ kind = "market_list", materialId = id, count = count, unitPrice = price }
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
			local function step(axis: "material" | "ceiling"): () -> ()
				local following = Panel.marketSearchNext(query, materialIds, market.maxUnitPrice or 1, axis)
				return sends({
					kind = "market_search",
					materialId = following.materialId,
					ceilingUnitPrice = following.ceilingUnitPrice,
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
				note("MarketSearchEmpty", "No listings match this search.")
			end
			for index, row in search.rows do
				noteFor(
					"MarketSearchRow",
					index,
					"%d %s at %s each%s",
					row.count,
					row.label,
					coinText(row.unitPrice),
					if row.own then t("Yours", " · yours") else ""
				)
				for _, quantity in { 1, 5 } do
					local offer = Panel.marketSearchOffer(row, quantity, coin)
					if offer ~= nil then
						buyOffer(
							("MarketSearchBuy%d_%d"):format(quantity, index),
							t("MarketSearchBuy", "Buy %d %s · up to %s", quantity, row.label, coinText(offer.maxCoin)),
							row.materialId,
							row.label,
							t(
								"MarketSearchFrom",
								"From · listings at or under %s each",
								coinText(offer.ceilingUnitPrice)
							),
							offer
						)
					end
				end
			end
		end
		local gear = projection.marketItems
		if type(gear) == "table" then
			local filters = gear.filters
			note("GearHeading", "Equipment, goods and recipes")
			note("GearGuidance", "Bound or equipped items cannot be sold.")
			for _, axis in { "bookId", "slot", "level", "rarity", "family", "classId", "price" } do
				actFor(
					"GearFilter",
					axis,
					{ kind = "market_item_search", filters = Panel.itemFilterNext(content, filters, axis) },
					"Filter · %s",
					Panel.itemFilterLabel(content, filters, axis)
				)
			end
			if gear.total == 0 then
				note("GearEmpty", "No listings match these filters.")
			end
			for index, row in gear.rows do
				local price = coinText(row.unitPrice)
				noteFor(
					"GearRow",
					index,
					"%s · %s · level %d · %s · %d at %s each%s",
					row.name,
					row.slot or row.family or "goods",
					row.levelReq or 0,
					row.rarity or "common",
					row.count,
					price,
					if row.own then t("Yours", " · yours") else ""
				)
				local listingId = row.listingId
				if row.own then
					if listingId then
						local intent: Intent =
							{ kind = "market_cancel", materialId = row.bookId, listingId = listingId }
						actFor("GearCancel", index, intent, "Cancel this listing")
					end
				elseif coin >= row.unitPrice then
					buy(
						"GearBuy_" .. index,
						t("GearBuy", "Buy 1 %s · %s", row.name, price),
						t("MarketBuyingOne", "Buying · 1 %s", row.name),
						t("GearBuyFrom", "From · a market listing"),
						t("MarketPay", "You pay · %s", price),
						{
							kind = "market_item_buy",
							itemId = row.itemId,
							quantity = 1,
							ceilingUnitPrice = row.unitPrice,
						}
					)
				end
			end
			local previous = Panel.itemFilterPage(filters, -1, gear.total, gear.pageSize)
			local following = Panel.itemFilterPage(filters, 1, gear.total, gear.pageSize)
			if previous ~= nil then
				act("GearPrevious", "Previous page", { kind = "market_item_search", filters = previous })
			end
			if following ~= nil then
				act("GearNext", "Next page", { kind = "market_item_search", filters = following })
			end
			for index, row in gear.own do
				local price = coinText(row.unitPrice)
				noteFor("GearOwn", index, "Your listing · %s · %d at %s each", row.name, row.count, price)
				local listingId = row.listingId
				if listingId then
					local intent: Intent = { kind = "market_cancel", materialId = row.bookId, listingId = listingId }
					actFor("GearOwnCancel", index, intent, "Cancel your %s", row.name)
				end
			end
			note("GearSellHeading", "List an item from your bags")
			if #gear.inventory == 0 then
				note("GearSellEmpty", "You carry nothing the market accepts.")
			end
			for index, row in gear.inventory do
				if index > 8 then
					break
				end
				local key = tostring(index)
				local draft = Panel.itemDraft(row, state.marketDrafts[row.itemId])
				local count, price = draft.count, draft.price
				noteFor(
					"GearSell",
					key,
					"%s · you hold %d · listing %d at %s each",
					row.name,
					row.count,
					count,
					coinText(price)
				)
				local step = math.max(1, price // 10)
				local adjust = adjuster(key, row.itemId)
				adjust("GearFewer", t("GearFewer", "Sell fewer %s", row.name), count - 1, price)
				adjust("GearMore", t("GearMore", "Sell more %s", row.name), count + 1, price)
				adjust("GearLower", t("GearLower", "Lower price"), count, math.max(1, price - step))
				adjust("GearHigher", t("GearHigher", "Raise price"), count, price + step)
				listing(
					"GearList_" .. key,
					t("GearList", "List %d %s for %s each", count, row.name, coinText(price)),
					row.name,
					draft,
					{ kind = "market_item_list", itemId = row.itemId, count = count, unitPrice = price }
				)
			end
		end
		act("MarketRefresh", "Refresh market", { kind = "market_refresh" })
	elseif type(market) == "table" and market.available == false then
		note("MarketUnavailable", "The market is unavailable right now. Refresh to try again.")
		act("MarketRefresh", "Refresh market", { kind = "market_refresh" })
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
			local id, itemName = material.materialId, material.label
			labels[id] = itemName
			label(
				"GuildBank_" .. id,
				t("GuildBankRow", "%s · bank %d · you hold %d", itemName, material.stock, material.held)
			)
			if material.held >= 1 then
				ask(
					"GuildBankDeposit_" .. id,
					t("GuildBankDeposit", "Deposit 1 %s", itemName),
					t("GuildBankDepositTitle", "Deposit to the guild bank"),
					summary(
						t("GuildBankDepositing", "Depositing · 1 %s", itemName),
						t("GuildBankTo", "To · the guild bank")
					),
					t("GuildBankDepositConfirm", "Deposit"),
					sends({ kind = "guild_bank_deposit", materialId = id, count = 1 })
				)
			end
			if material.stock >= 1 then
				ask(
					"GuildBankWithdraw_" .. id,
					t("GuildBankWithdraw", "Take 1 %s", itemName),
					t("GuildBankWithdrawTitle", "Take from the guild bank"),
					summary(
						t("GuildBankTaking", "Taking · 1 %s", itemName),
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
			if material then
				local verb = if entry.kind == "deposit"
					then t("GuildBankDeposited", "deposited")
					else t("GuildBankTook", "took")
				noteFor("GuildBankLog", index, "A member %s %d %s", verb, entry.count, material)
			end
		end
	end

	section = "party"
	note("RallyHeading", "Realm rallies")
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
		act("RallyLeave", "Leave rally", { kind = "rally_leave" })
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

	local shown: { Row } = {}
	local review = state.review
	if review ~= nil and review.pane == pane then
		local function put(key: string, kind: RowKind, value: string, activated: (() -> ())?)
			table.insert(shown, { key = key, kind = kind, section = pane, text = value, activated = activated })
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
		return shown
	end
	for _, row in rows do
		if row.section == pane or row.section == "global" then
			table.insert(shown, row)
		end
	end
	return shown
end

return table.freeze(Panel)
