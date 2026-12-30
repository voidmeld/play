--!strict

local Run = require("../../core/quest/run")

type RunState = Run.RunState
type TransitionResult = Run.TransitionResult
export type Refused = { ok: false, reason: string }
export type Rejected<S> = { ok: false, reason: string, state: S? }
export type Refusal = { ok: false, reason: string, state: unknown }
export type Applied<V> = { ok: true, value: V, replayed: boolean }
export type Identity = {
	read requestId: string,
	read runId: string,
	read leaderId: string,
	read fingerprint: string,
	read memberIds: { string },
}
export type Plan<A> = { state: RunState, acceptance: A, expectedRevision: number }
export type Planned<A> = { ok: true, state: RunState, acceptance: A, expectedRevision: number }
export type Retired = { ok: true, replayed: boolean }
export type Steps<A, M> = {
	read accept: (unknown) -> Applied<A> | Refusal,
	read enter: (string, string, number) -> TransitionResult,
	read transition: (string, unknown, number) -> TransitionResult,
	read replacementPlan: (string, string, M, number) -> Planned<A> | Rejected<RunState>,
	read beginReplacement: (Plan<A>) -> boolean,
	read endReplacement: (string) -> (),
	read commitReplacement: (Plan<A>) -> { ok: true, state: RunState } | Rejected<RunState>,
	read runState: (string) -> RunState?,
	read retire: (string, number) -> Retired | Rejected<RunState>,
}
export type LedgerConfig<A, M> = {
	read core: Run.Core,
	read package: unknown,
	read recoveryWindowSec: number,
	read instanced: boolean,
	read admit: (unknown) -> (A?, string?),
	read identity: (A) -> Identity,
	read memberId: (M) -> string,
	read substitute: (A, string, M, string) -> (A?, string?),
}
export type PartyMember = { userId: number, displayName: string, present: boolean }
export type Party = { read partyId: string, read leaderUserId: number, read members: { PartyMember } }
export type PartyProjection = { party: Party | false | nil }
export type Run<Rd, X> = {
	runId: string,
	partyId: string,
	readiness: Rd,
	rejoinable: { [number]: boolean },
	closed: boolean,
	extension: X,
}
export type Admission<Rd> = {
	read ok: boolean,
	read reason: string?,
	read readiness: Rd?,
	read runId: string?,
	read request: unknown,
}
export type Replacement<M, Row> = { ok: true, member: M, row: Row } | Refused
export type ViewKind = "run" | "ready" | "refused"
export type View<Rd, Row, X> = {
	kind: ViewKind,
	userId: number,
	readiness: Rd,
	state: RunState?,
	run: Run<Rd, X>?,
	feedbackId: string?,
	reason: string?,
	seats: { Row }?,
	candidates: { PartyMember }?,
	replacementReady: boolean?,
	leaderUserId: number?,
}
export type Seat<Row> = { read user: (Row) -> number, read character: (Row) -> string? }
export type JourneyConfig<R, Row, Rd, P, X, A, M> = {
	read ledger: Steps<A, M>,
	read returnId: string,
	read recoveryWindowSec: number,
	read instanced: boolean,
	read phaseIds: { string },
	read runPrefix: string,
	read party: (number) -> PartyProjection,
	read recordFor: (number) -> R?,
	read seat: Seat<Row>,
	read members: (Rd) -> { Row },
	read readiness: ({ Row }, number) -> Rd,
	read readRows: (unknown) -> { Row }?,
	read admit: (number, PartyProjection, { [number]: R }, string, string, unknown?) -> Admission<Rd>,
	read replacement: (number, R) -> Replacement<M, Row>,
	read project: (View<Rd, Row, X>) -> P,
	read publish: (number, P) -> (),
	read recover: ({ string }, string, string) -> (),
	read clock: () -> number,
	read extension: () -> X,
	read replacementSafe: ((string) -> boolean)?,
	read commitReplacement: ((Run<Rd, X>, Plan<A>, { Row }, number, number) -> boolean)?,
	read beforeComplete: ((Run<Rd, X>, RunState, string, string) -> Refused?)?,
	read completed: ((Run<Rd, X>) -> ())?,
	read pending: ((Run<Rd, X>) -> boolean)?,
}
export type MemberResult = TransitionResult | Refused | { ok: true, pending: true } | { ok: true, closed: true }

return table.freeze({})
