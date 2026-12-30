--!strict

local Codec = require("../kernel/codec")
local Fellowship = require("../core/social/fellowship")
local Fields = require("../core/internal/fields")
local Formation = require("../core/social/formation")
local Inboxes = require("./internal/records-inbox")
local Index = require("./internal/records-index")
local Kind = require("./internal/records-kind")
local Ops = require("./internal/social-ops")
local ResultEnvelope = require("../kernel/result")
local Seats = require("./internal/records-seats")
local StorePort = require("../kernel/store")
local Value = require("../kernel/value")
local Warband = require("../core/social/warband")
local Warbands = require("./internal/records-warband")

local SocialRecords = {}

export type Outcome = ResultEnvelope.Result<unknown>
export type Store = StorePort.Port
export type FellowshipPort = {
	create: (unknown, unknown) -> Fellowship.Result,
	createFromFormation: (unknown, unknown) -> Fellowship.Result,
	projectState: (unknown) -> Fellowship.State?,
	transition: (unknown, unknown, unknown) -> Fellowship.Result,
}
export type FormationPort = {
	start: (unknown, unknown) -> Formation.Result,
	projectState: (unknown) -> Formation.State?,
	transition: (unknown, unknown, unknown) -> Formation.Result,
}
export type WarbandPort = Warbands.WarbandPort
export type Dependencies = {
	store: Store,
	keyFor: (string) -> string,
	memberKeyFor: (number) -> string,
	formationKeyFor: ((string) -> string)?,
	warbandKeyFor: ((string, string) -> string)?,
	clock: () -> number,
	fellowship: FellowshipPort,
	formation: FormationPort,
	warband: WarbandPort,
}
export type Refusal = { ok: false, state: nil, replayed: boolean, reason: string }
export type RecordResult<T> = { ok: true, state: T, replayed: boolean, reason: nil } | Refusal
export type Result = RecordResult<Fellowship.State>
export type FormationResult = RecordResult<Formation.State>
export type Status = Seats.Status
export type ProposerResult = Seats.ProposerResult
export type Membership = Seats.Membership
export type MembershipResult = Seats.MembershipResult
export type WarbandMembership = Warbands.WarbandMembership
export type WarbandMembershipResult = Warbands.WarbandMembershipResult
export type LedgerOutcome<State, Receipt> = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Receipt }?,
	fence: string?,
}
export type Settled<State, Receipt> = {
	ok: boolean,
	state: State?,
	replayed: boolean,
	reason: string?,
	receipts: { Receipt }?,
	ambiguous: boolean,
	fence: string?,
}
export type LedgerCore<Subject, State, Receipt> = {
	empty: (Subject) -> State?,
	project: (unknown) -> State?,
	apply: (State, unknown, number) -> LedgerOutcome<State, Receipt>,
	invalid: string,
}
export type LedgerDependencies<Subject, State, Receipt> = {
	store: Store,
	keyFor: (Subject) -> string,
	clock: () -> number,
	core: LedgerCore<Subject, State, Receipt>,
}
export type Ledger<Subject, State, Receipt> = {
	read read: (Subject) -> Settled<State, Receipt>,
	read apply: (Subject, unknown) -> Settled<State, Receipt>,
}
export type InboxCore = Inboxes.InboxCore
export type InboxDependencies = Inboxes.InboxDependencies
export type InboxResult = Inboxes.InboxResult
export type Inbox = Inboxes.Inbox
export type KeyedOutcome<Item> = { ok: boolean, value: Item?, reason: string? }
export type KeyedDependencies<Item> = {
	store: Store,
	keyFor: (string) -> string,
	project: (unknown) -> Item?,
	wire: (Item) -> unknown?,
	idOf: (Item) -> string,
	prefix: string,
	invalid: string,
}
export type Keyed<Item> = {
	read getOutcome: (string) -> KeyedOutcome<Item>,
	read updateOutcome: (string, (Item?) -> Item?) -> KeyedOutcome<Item>,
}
export type IndexDependencies<Entry> = Index.IndexDependencies<Entry>
export type IndexListing<Entry> = Index.IndexListing<Entry>
export type Index<Entry> = Index.Index<Entry>
export type Service = {
	read readWarband: (string) -> Warband.Result,
	read foundWarband: (string, string, Warband.Party, number) -> Warband.Result,
	read applyWarband: (string, Warband.Event, Warband.Parties) -> Warband.Result,
	read readWarbandMembership: (string) -> WarbandMembershipResult,
	read claimWarbandMembership: (string, string) -> WarbandMembershipResult,
	read confirmWarbandMembership: (string, WarbandMembership) -> WarbandMembershipResult,
	read releaseWarbandMembership: (string, WarbandMembership) -> WarbandMembershipResult,
	read read: (string) -> Result,
	read found: (Fellowship.FoundRequest) -> Result,
	read apply: (string, unknown) -> Result,
	read readFormation: (string) -> FormationResult,
	read startFormation: (Formation.StartRequest) -> FormationResult,
	read applyFormation: (string, unknown) -> FormationResult,
	read foundFromFormation: (Formation.State) -> Result,
	read readProposerFormation: (number) -> ProposerResult,
	read setProposerFormation: (number, string) -> Status,
	read clearProposerFormation: (number, string) -> Status,
	read readMembership: (number) -> MembershipResult,
	read claimMembership: (number, string) -> MembershipResult,
	read confirmMembership: (number, string) -> MembershipResult,
	read releaseMembership: (number, Membership) -> MembershipResult,
}

local DEPENDENCY_FIELDS = Fields.set(
	"store",
	"keyFor",
	"memberKeyFor",
	"formationKeyFor",
	"warbandKeyFor",
	"clock",
	"fellowship",
	"formation",
	"warband"
)
local LEDGER_FIELDS = Fields.set("store", "keyFor", "clock", "core")
local INBOX_FIELDS = Fields.set("store", "keyFor", "clock", "guid", "core", "invalid")
local KEYED_FIELDS = Fields.set("store", "keyFor", "project", "wire", "idOf", "prefix", "invalid")
local INDEX_FIELDS = Fields.set("store", "keyFor", "read", "idOf", "owns", "same", "limit")

local function checked(raw: unknown, allowed: { [string]: boolean }, ...: string): Value.Raw?
	local fields = Value.record(raw, allowed, true)
	return if fields ~= nil and Ops.storable(fields.store) and Ops.callable(fields, ...) then fields else nil
end

local function validDependencies(raw: unknown): boolean
	local value = Value.record(raw, DEPENDENCY_FIELDS, false)
	return value ~= nil
		and Ops.storable(value.store)
		and Ops.callable(value, "keyFor", "memberKeyFor", "clock")
		and Value.raw(value.fellowship) ~= nil
		and Value.raw(value.formation) ~= nil
		and Value.raw(value.warband) ~= nil
end

function SocialRecords.create(dependencies: Dependencies): (Service?, string?)
	if not validDependencies(dependencies) then
		return nil, "dependencies_invalid"
	end
	local deps = dependencies
	local store, clock = deps.store, deps.clock
	local function formationKey(formationId: string): string
		return if deps.formationKeyFor ~= nil
			then deps.formationKeyFor(formationId)
			else deps.keyFor("formation:" .. formationId)
	end
	local fellowships = Kind(store, clock, {
		name = "fellowship",
		keyFor = function(id: string): string
			return deps.keyFor(id)
		end,
		project = deps.fellowship.projectState,
		identity = function(state: Fellowship.State): string
			return state.fellowshipId
		end,
		clockOf = function(state: Fellowship.State): number
			return state.lastClockSec
		end,
		transition = deps.fellowship.transition,
	})
	local formations = Kind(store, clock, {
		name = "formation",
		keyFor = formationKey,
		project = deps.formation.projectState,
		identity = function(state: Formation.State): string
			return state.formationId
		end,
		clockOf = function(state: Formation.State): number
			return state.lastClockSec
		end,
		transition = deps.formation.transition,
	})
	local seats = Seats.create(store, function(userId: number): string
		return deps.memberKeyFor(userId)
	end)
	local warbands = Warbands(store, clock, deps.warband, function(kind: string, id: string): string
		return if deps.warbandKeyFor ~= nil
			then deps.warbandKeyFor(kind, id)
			else deps.keyFor("warband:" .. kind .. ":" .. id)
	end)
	local proposers = Seats.proposers(store, function(userId: number): string
		return formationKey("by:" .. tostring(userId))
	end)

	local service: Service = {
		readWarband = warbands.read,
		foundWarband = warbands.found,
		applyWarband = warbands.apply,
		readWarbandMembership = warbands.readMembership,
		claimWarbandMembership = function(partyId: string, id: string): WarbandMembershipResult
			return warbands.writeMembership(partyId, "claim", { warbandId = id, revision = 0, pending = true })
		end,
		confirmWarbandMembership = function(partyId: string, seen: WarbandMembership): WarbandMembershipResult
			return warbands.writeMembership(partyId, "confirm", seen)
		end,
		releaseWarbandMembership = function(partyId: string, seen: WarbandMembership): WarbandMembershipResult
			return warbands.writeMembership(partyId, "release", seen)
		end,
		read = fellowships.read,
		found = function(request: Fellowship.FoundRequest): Result
			return fellowships.create(request.fellowshipId, function(now: number): Fellowship.Result
				return deps.fellowship.create(request, now)
			end)
		end,
		apply = fellowships.apply,
		readFormation = formations.read,
		startFormation = function(request: Formation.StartRequest): FormationResult
			return formations.create(request.formationId, function(now: number): Formation.Result
				return deps.formation.start(request, now)
			end)
		end,
		applyFormation = formations.apply,
		foundFromFormation = function(state: Formation.State): Result
			return fellowships.create(state.fellowshipId, function(now: number): Fellowship.Result
				return deps.fellowship.createFromFormation({
					fellowshipId = state.fellowshipId,
					nameId = state.nameId,
					realmId = state.realmId,
					homeSlotId = state.homeSlotId,
					founders = state.founders,
				}, now)
			end)
		end,
		readProposerFormation = proposers.read,
		setProposerFormation = proposers.set,
		clearProposerFormation = proposers.clear,
		readMembership = seats.read,
		claimMembership = seats.claim,
		confirmMembership = seats.confirm,
		releaseMembership = seats.release,
	}
	return table.freeze(service), nil
end

local function ledgerFailure<State, Receipt>(reason: string?, ambiguous: boolean): Settled<State, Receipt>
	local named = if ambiguous then reason or "not_durable" else reason
	return { ok = false, replayed = false, reason = named, ambiguous = ambiguous }
end

local function ledgerSettled<State, Receipt>(
	state: State?,
	replayed: boolean,
	receipts: { Receipt }?,
	fence: string?
): Settled<State, Receipt>
	return { ok = true, state = state, replayed = replayed, receipts = receipts, ambiguous = false, fence = fence }
end

function SocialRecords.ledger<Subject, State, Receipt>(
	dependencies: LedgerDependencies<Subject, State, Receipt>
): (Ledger<Subject, State, Receipt>?, string?)
	local fields = checked(dependencies, LEDGER_FIELDS, "keyFor", "clock")
	if fields == nil or Value.raw(fields.core) == nil then
		return nil, "dependencies_invalid"
	end
	local deps = dependencies
	local core = deps.core

	local function load(subject: Subject, current: unknown): State?
		return if current == nil then core.empty(subject) else core.project(current)
	end

	local function read(subject: Subject): Settled<State, Receipt>
		local outcome = deps.store.read(deps.keyFor(subject))
		if not outcome.ok then
			return ledgerFailure(ResultEnvelope.reason(outcome), true)
		end
		local state = load(subject, outcome.value)
		return if state == nil then ledgerFailure(core.invalid, false) else ledgerSettled(state, false, {}, nil)
	end

	local function apply(subject: Subject, command: unknown): Settled<State, Receipt>
		local nowSec = deps.clock()
		local last: LedgerOutcome<State, Receipt>? = nil
		local produced = false
		local expected: ResultEnvelope.Result<unknown> = ResultEnvelope.ok(nil)
		local outcome = deps.store.update(deps.keyFor(subject), function(current: unknown): unknown
			local state = load(subject, current)
			if state == nil then
				last = { ok = false, state = nil, replayed = false, reason = core.invalid, receipts = nil, fence = nil }
				return nil
			end
			local result = core.apply(state, command, nowSec)
			last = result
			if not result.ok or result.replayed then
				expected = Codec.copyData(current)
				return nil
			end
			produced = true
			return result.state
		end)
		local verdict = last
		if verdict ~= nil and verdict.ok and verdict.replayed then
			local observed = StorePort.confirm(deps.store, deps.keyFor(subject), expected)
			return if observed.ok
				then ledgerSettled(verdict.state, true, {}, verdict.fence)
				else ledgerFailure(ResultEnvelope.reason(observed), true)
		end
		if verdict ~= nil and not verdict.ok then
			return ledgerFailure(verdict.reason, produced)
		end
		if not outcome.ok or verdict == nil then
			return ledgerFailure(ResultEnvelope.reason(outcome), true)
		end
		local committed = core.project(outcome.value)
		return if committed == nil
			then ledgerFailure(core.invalid, true)
			else ledgerSettled(committed, false, verdict.receipts, verdict.fence)
	end

	return table.freeze({ read = read, apply = apply }), nil
end

function SocialRecords.inbox(dependencies: InboxDependencies): (Inbox?, string?)
	local fields = checked(dependencies, INBOX_FIELDS, "keyFor", "clock", "guid")
	if fields == nil or type(fields.invalid) ~= "string" or Value.raw(fields.core) == nil then
		return nil, "dependencies_invalid"
	end
	return table.freeze(Inboxes(dependencies)), nil
end

function SocialRecords.keyed<Item>(dependencies: KeyedDependencies<Item>): (Keyed<Item>?, string?)
	local fields = checked(dependencies, KEYED_FIELDS, "keyFor", "project", "wire", "idOf")
	if fields == nil or type(fields.prefix) ~= "string" or type(fields.invalid) ~= "string" then
		return nil, "dependencies_invalid"
	end
	local deps = dependencies

	local function decode(raw: Outcome, id: string): KeyedOutcome<Item>
		if not raw.ok or raw.value == nil then
			return { ok = raw.ok, value = nil, reason = ResultEnvelope.reason(raw) }
		end
		local value = deps.project(raw.value)
		if value == nil or deps.prefix .. deps.idOf(value) ~= id then
			return { ok = false, value = nil, reason = deps.invalid }
		end
		return { ok = true, value = value, reason = ResultEnvelope.reason(raw) }
	end

	local function getOutcome(id: string): KeyedOutcome<Item>
		return decode(deps.store.read(deps.keyFor(id)), id)
	end

	local function updateOutcome(id: string, transform: (Item?) -> Item?): KeyedOutcome<Item>
		local invalid = false
		local result = deps.store.update(deps.keyFor(id), function(raw: unknown): unknown
			local current: KeyedOutcome<Item> = decode({ ok = true, value = raw, reason = nil }, id)
			if not current.ok then
				invalid = true
				return nil
			end
			local nextValue = transform(current.value)
			if nextValue == nil then
				return nil
			end
			local wire = deps.wire(nextValue)
			if wire == nil or deps.prefix .. deps.idOf(nextValue) ~= id then
				invalid = true
				return nil
			end
			return wire
		end)
		return if invalid then { ok = false, value = nil, reason = deps.invalid } else decode(result, id)
	end

	return table.freeze({ getOutcome = getOutcome, updateOutcome = updateOutcome }), nil
end

function SocialRecords.index<Entry>(dependencies: IndexDependencies<Entry>): (Index<Entry>?, string?)
	local fields = checked(dependencies, INDEX_FIELDS, "keyFor", "read", "idOf", "owns", "same")
	if fields == nil or type(fields.limit) ~= "number" then
		return nil, "dependencies_invalid"
	end
	return table.freeze(Index(dependencies)), nil
end

return table.freeze(SocialRecords)
