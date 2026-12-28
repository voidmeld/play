--!strict

local Inbox = require("./match/inbox")
local Invitations = require("./match/invitations")
local Leaderboard = require("./match/leaderboard")
local Pairing = require("./match/pairing")
local Rating = require("./match/rating")
local RegionalAdmission = require("./match/regional-admission")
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

export type PairTicket<E> = Pairing.Ticket<E>
export type Pair<E> = Pairing.Pair<E>
export type PairReply<E> = Pairing.Reply<E>
export type PairStore<T> = Pairing.Store<T>
export type PairEffect = Pairing.Effect
export type PairAPI<E> = Pairing.API<E>

export type InvitationStatus = Invitations.Status
export type InvitationCursor = Invitations.Cursor
export type Invitation<M, L> = Invitations.Invitation<M, L>
export type InvitationEntry<M, L> = Invitations.Entry<M, L>
export type InvitationReference<M, L> = Invitations.Reference<M, L>
export type InvitationMailbox<M, L> = Invitations.Mailbox<M, L>
export type InvitationOutbox<M, L> = Invitations.Outbox<M, L>
export type InvitationStore<T> = Invitations.Store<T>
export type InvitationReply<M, L, G> = Invitations.Reply<M, L, G>
export type InvitationConfig<M, L, G> = Invitations.Config<M, L, G>

export type RegionalConfig = RegionalAdmission.Config
export type RegionalTicket = RegionalAdmission.Ticket
export type RegionalRequest = RegionalAdmission.Request
export type RegionalAuthority = RegionalAdmission.Authority
export type RegionalServer = RegionalAdmission.Server
export type RegionalSlotState = RegionalAdmission.SlotState
export type RegionalSlot = RegionalAdmission.Slot
export type RegionalRoute = RegionalAdmission.Route
export type RegionalState = RegionalAdmission.State
export type RegionalChange = RegionalAdmission.Change
export type RegionalRules = RegionalAdmission.Rules
export type RegionalRecords<R> = RegionalAdmission.Records<R>
export type RegionalDeps<R> = RegionalAdmission.Deps<R>
export type RegionalGrant<R> = RegionalAdmission.Grant<R>
export type RegionalHandle<R> = RegionalAdmission.Handle<R>

export type LeaderboardLedger = Leaderboard.Ledger
export type LeaderboardEntry = Leaderboard.Entry
export type LeaderboardRow = Leaderboard.Row
export type LeaderboardPage = Leaderboard.Page
export type LeaderboardIndex = Leaderboard.Index
export type LeaderboardProjection<S> = Leaderboard.Projection<S>

export type API = {
	read inbox: typeof(Inbox),
	read invitations: typeof(Invitations),
	read leaderboard: typeof(Leaderboard),
	read pairing: typeof(Pairing),
	read rating: typeof(Rating),
	read regional_admission: typeof(RegionalAdmission),
	read search: typeof(Search),
	read turns: typeof(Turns),
}

local api: API = {
	inbox = Inbox,
	invitations = Invitations,
	leaderboard = Leaderboard,
	pairing = Pairing,
	rating = Rating,
	regional_admission = RegionalAdmission,
	search = Search,
	turns = Turns,
}

return table.freeze(api)
