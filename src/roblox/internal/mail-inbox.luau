--!strict

local Ledger = require("./mail-ledger")
local Mail = require("../../core/mail/mailbox")
local Records = require("../social-records")

type Envelope = Ledger.Envelope
type Outcome = Ledger.Outcome
export type InboxList = { ok: boolean, entries: { [string]: Envelope }?, reason: string? }
export type Inbox = {
	read envelopes: {
		read getOutcome: (string) -> Outcome,
		read updateOutcome: (string, (Envelope?) -> Envelope?) -> Outcome,
	},
	read reserve: (number, string, Envelope) -> (boolean, string?),
	read release: (number, string, Envelope) -> boolean,
	read releaseRecipient: ((number, string, Envelope) -> boolean)?,
	read list: (number) -> InboxList,
}
export type InboxDependencies = {
	read store: Records.Store,
	read envelopeKey: (string) -> string,
	read indexKey: (number) -> string,
	read limit: number,
}

local function idOf(envelope: Envelope): string
	return envelope.id
end

local function owns(envelope: Envelope, userId: number): boolean
	return envelope.senderId == userId or envelope.recipientId == userId
end

local function create<P>(core: Mail.Mailbox<P>, prefix: string, deps: InboxDependencies): (Inbox?, string?)
	local envelopes, envelopesReason = Records.keyed({
		store = deps.store,
		keyFor = deps.envelopeKey,
		project = core.read,
		wire = function(envelope: Envelope): unknown
			return if core.valid(envelope) then envelope else nil
		end,
		idOf = idOf,
		prefix = prefix,
		invalid = "envelope_invalid",
	})
	if envelopes == nil then
		return nil, envelopesReason
	end
	local index, indexReason = Records.index({
		store = deps.store,
		keyFor = deps.indexKey,
		read = core.read,
		idOf = idOf,
		owns = owns,
		same = core.sameRequest,
		limit = deps.limit,
	})
	if index == nil then
		return nil, indexReason
	end
	local inbox: Inbox = {
		envelopes = envelopes,
		reserve = function(_userId: number, _id: string, envelope: Envelope): (boolean, string?)
			local reserved, reason = index.add(envelope.senderId, envelope)
			if not reserved then
				return false, reason
			end
			return index.add(envelope.recipientId, envelope)
		end,
		release = function(_userId: number, _id: string, envelope: Envelope): boolean
			return index.remove(envelope.senderId, envelope) and index.remove(envelope.recipientId, envelope)
		end,
		releaseRecipient = function(_userId: number, _id: string, envelope: Envelope): boolean
			return index.remove(envelope.recipientId, envelope)
		end,
		list = index.list,
	}
	return table.freeze(inbox), nil
end

return table.freeze({ create = create })
