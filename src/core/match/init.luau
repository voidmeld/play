--!strict

local Inbox = require("./match/inbox")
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

export type API = {
	read inbox: typeof(Inbox),
	read turns: typeof(Turns),
}

local api: API = {
	inbox = Inbox,
	turns = Turns,
}

return table.freeze(api)
