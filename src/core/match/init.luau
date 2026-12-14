--!strict

local Turns = require("./match/turns")

export type TurnsConfig = Turns.Config
export type TurnsRecord<S> = Turns.Record<S>
export type TurnsReceipt = Turns.Receipt
export type TurnsRequest = Turns.Request
export type TurnsRefusal = Turns.Refusal
export type TurnsAdmission = Turns.Admission

export type API = {
	read turns: typeof(Turns),
}

local api: API = {
	turns = Turns,
}

return table.freeze(api)
