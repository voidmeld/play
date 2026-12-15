--!strict

local Inbox = require("./match/inbox")
local Rating = require("./match/rating")
local Search = require("./match/search")
local Turns = require("./match/turns")

export type TurnsConfig = Turns.Config
export type TurnsRecord<S> = Turns.Record<S>
export type TurnsReceipt = Turns.Receipt
export type TurnsRequest = Turns.Request
export type TurnsRefusal = Turns.Refusal
export type TurnsAdmission = Turns.Admission
export type InboxConfig<Row, Entry> = Inbox.Config<Row, Entry>
export type Inbox<Row, Entry> = Inbox.Inbox<Row, Entry>
export type InboxRefusal = Inbox.Refusal
export type RatingConfig = Rating.Config
export type RatingStanding = Rating.Standing
export type RatingChange = Rating.Change

export type SearchTicket = Search.Ticket
export type SearchConfig<Entry> = Search.Config<Entry>

export type API = {
	read inbox: typeof(Inbox),
	read rating: typeof(Rating),
	read search: typeof(Search),
	read turns: typeof(Turns),
}

local api: API = {
	inbox = Inbox,
	rating = Rating,
	search = Search,
	turns = Turns,
}

return table.freeze(api)
