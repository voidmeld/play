--!strict

local BankView = require("./internal/panel-bank")
local Gear = require("./internal/panel-gear")
local GuildView = require("./internal/panel-guild")
local Mail = require("./internal/panel-mail")
local MarketView = require("./internal/panel-market")
local Messages = require("./internal/panel-messages")
local Party = require("./social-party")
local PartyView = require("./internal/panel-party")
local Pen = require("./internal/panel-pen")
local TradeView = require("./internal/panel-trade")
local Types = require("./internal/panel-types")
local Vault = require("../core/bank/vault")

export type CreedDraft = Types.CreedDraft
export type Creed = Types.Creed
export type ItemFilters = Types.ItemFilters
export type BankTransfer = Vault.Request
export type MarketItems = Types.MarketItems
export type Projection = Types.Projection
export type TradeOffer = Types.TradeOffer
export type TradeCommand = Types.TradeCommand
export type MailCommand = Types.MailCommand
export type MailIntent = Types.MailIntent
export type TradeIntent = Types.TradeIntent
export type CreedIntent = Types.CreedIntent
export type MaterialIntent = Types.MaterialIntent
export type Intent = Types.Intent
export type Review = Types.Review
export type Slot = Types.Slot
export type TradeSide = Types.TradeSide
export type RowAction = Types.RowAction
export type RowKind = Types.RowKind
export type Row = Types.Row
export type MailDraft = Types.MailDraft
export type State = Types.State
export type Host = Types.Host
export type Builder = Types.Builder
export type Content = Types.Content
export type Input = Types.Input

type Candidate = Party.CandidateView
type Listing = { read count: number, read unitPrice: number }
type MaterialDraft = { read held: number, read listings: { read [number]: Listing } }
type Offer = { quantity: number, ceilingUnitPrice: number, maxCoin: number }
type Search = { materialId: string, ceilingUnitPrice: number }

local VIEWS: { [string]: { (Pen.Pen) -> () } } = {
	party = { PartyView.draw },
	mail = { Mail.mailbox, Messages.notes },
	bank = { BankView.personal },
	trade = { TradeView },
	chat = { Messages.chat },
	guild = { GuildView.draw, BankView.guild },
	market = { MarketView.browse },
}

local Panel = {}

local function say(text: { [string]: string }, key: string, default: string, ...: string | number): string
	return Pen.say(text, key, default, ...)
end
Panel.say = say

function Panel.inviteable(projection: Projection): { Candidate }?
	return PartyView.inviteable(projection)
end

function Panel.guildInviteable(projection: Projection): { Candidate }?
	return GuildView.inviteable(projection)
end

function Panel.noteComposer(projection: Projection, recipientUserId: number | false)
	local recipients, selected, phrases = Messages.compose(projection, recipientUserId)
	return { recipients = recipients, selected = selected, phrases = phrases }
end

function Panel.founded(epochSec: number?): string?
	return GuildView.founded(epochSec)
end

function Panel.creedText(content: Content, value: CreedDraft | false | nil): string
	return GuildView.creedText(content, value)
end

function Panel.creedNext(content: Content, value: CreedDraft | false | nil, field: string): Creed
	return GuildView.creedNext(content, value, field)
end

function Panel.amount(text: string, current: number, minimum: number, maximum: number): number
	return Mail.amount(text, current, minimum, maximum)
end

function Panel.marketDraft(
	material: MaterialDraft,
	draft: { read count: number?, read price: number? }?,
	market: { read maxQuantity: number?, read maxUnitPrice: number? }
): { count: number, price: number, canList: boolean }
	return MarketView.draft(material, draft, market)
end

function Panel.marketOffer(listings: { read [number]: Listing }, quantity: number): Offer?
	local ceiling = MarketView.ceiling(listings, quantity)
	if ceiling == nil then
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
		local materialId = MarketView.nextMaterial(search.materialId, materialIds)
		return { materialId = materialId, ceilingUnitPrice = search.ceilingUnitPrice }
	end
	local cycle, steps = Pen.cycle, MarketView.ceilings(maxUnitPrice)
	return { materialId = search.materialId, ceilingUnitPrice = cycle(steps, search.ceilingUnitPrice) }
end

function Panel.itemFilterLabel(content: Content, filters: ItemFilters, field: string): string
	return Gear.filterLabel(content, filters, field)
end

function Panel.itemFilterNext(content: Content, filters: ItemFilters?, field: string): ItemFilters
	return Gear.filterNext(content, filters, field)
end

function Panel.itemFilterPage(filters: ItemFilters?, delta: number, total: number, pageSize: number): ItemFilters?
	return Gear.filterPage(filters, delta, total, pageSize)
end

function Panel.itemDraft(
	row: { read count: number, read suggestedPrice: number },
	draft: { read count: number?, read price: number? }?
): { count: number, price: number }
	return Gear.draft(row, draft)
end

function Panel.summary(what: string, whom: string?, price: string?, fee: string?): { string }
	return Pen.summary(what, whom, price, fee)
end

local function reviewed(pen: Pen.Pen, review: Review)
	local projection, pane, label, close = pen.projection, review.pane, pen.label, pen.host.review
	local held = if pane == "market"
		then projection.market
		elseif pane == "mail" then projection.mail
		elseif pane == "trade" then projection.directTrade
		else nil
	local balance = if pane == "guild" then projection.purse elseif type(held) == "table" then held.coin else nil
	label("ReviewHeading", review.title)
	if balance ~= nil then
		label("ReviewPurse", pen.content.purse(balance))
	end
	for index, line in review.lines do
		label("ReviewLine_" .. index, line)
	end
	pen.button("ReviewConfirm", review.confirm, function()
		close(nil)
		review.commit()
	end)
	pen.button("ReviewBack", pen.t("ReviewBack", "Back"), function()
		close(nil)
	end)
end

function Panel.rows(input: Input): { Row }
	local projection, state = input.projection, input.state
	local pen, extend, review = Pen.create(input), input.content.extend, state.review
	local reviewing = review ~= nil and review.pane == state.pane
	if not reviewing then
		if projection.refusalId ~= false and projection.refusalId ~= nil then
			pen.section("global")
			pen.label("Refusal", pen.refusal(projection.refusalId))
			pen.act("RefusalRefresh", "Try again", { kind = "refresh" })
			pen.section(state.pane)
		end
		for _, draw in VIEWS[state.pane] or {} do
			draw(pen)
		end
	end
	if extend ~= nil then
		pen.section("party")
		extend({
			section = pen.section,
			append = pen.append,
			label = pen.label,
			button = pen.button,
			ask = pen.ask,
			say = pen.t,
		})
	end
	if review == nil or not reviewing then
		return pen.rows
	end
	local shown = Pen.create(input)
	reviewed(shown, review)
	return shown.rows
end

return table.freeze(Panel)
