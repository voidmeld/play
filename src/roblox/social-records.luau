--!strict

local Codec = require("../kernel/codec")
local Fellowship = require("../core/social/fellowship")
local Fields = require("../core/internal/fields")
local Formation = require("../core/social/formation")
local Notes = require("../core/social/notes")
local Ops = require("./internal/social-ops")
local ResultEnvelope = require("../kernel/result")
local StorePort = require("../kernel/store")
local Value = require("../kernel/value")
local Warband = require("../core/social/warband")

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
export type WarbandPort = {
	project: (unknown) -> Warband.State?,
	found: (string, string, Warband.Party, number, number) -> Warband.Result,
	transition: (Warband.State, Warband.Event, Warband.Parties, number) -> Warband.Result,
}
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
export type Status = { ok: boolean, reason: string? }
export type ProposerResult = Status & { formationId: string? }
export type Membership = { read fellowshipId: string, read pending: boolean, read revision: number }
export type MembershipResult = { ok: boolean, membership: Membership?, reason: string? }
export type WarbandMembership = { warbandId: string, revision: number, pending: boolean }
export type WarbandMembershipResult = { ok: boolean, membership: WarbandMembership?, reason: string? }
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
export type InboxCore = {
	emptyState: (unknown) -> Notes.State?,
	projectState: (unknown) -> Notes.State?,
	deliver: (unknown, unknown, unknown) -> Notes.Result,
	markRead: (unknown, unknown) -> Notes.Result,
}
export type InboxDependencies = {
	store: Store,
	keyFor: (number) -> string,
	clock: () -> number,
	guid: () -> string,
	core: InboxCore,
	invalid: string,
}
export type InboxResult = { ok: boolean, notes: { Notes.Note }?, reason: string? }
export type Inbox = {
	read inbox: (number) -> InboxResult,
	read deliver: (number, string, number, string) -> InboxResult,
	read markRead: (number, string) -> InboxResult,
}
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
export type IndexDependencies<Entry> = {
	store: Store,
	keyFor: (number) -> string,
	read: (unknown) -> Entry?,
	idOf: (Entry) -> string,
	owns: (Entry, number) -> boolean,
	same: (Entry, Entry) -> boolean,
	limit: number,
}
export type IndexListing<Entry> = { ok: boolean, entries: { [string]: Entry }?, reason: string? }
export type Index<Entry> = {
	read add: (number, Entry) -> (boolean, string?),
	read remove: (number, Entry) -> boolean,
	read list: (number) -> IndexListing<Entry>,
}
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

type MembershipValue = { schemaVersion: number, fellowshipId: string | false, pending: boolean, revision: number }
type MembershipDecision = (Membership?, number) -> (string?, MembershipValue?)
type Pointer = { id: string?, pending: boolean, revision: number }
type CoreResult<S> = { ok: boolean, state: S?, replayed: boolean, reason: string? }
type Kind<S> = {
	absent: string,
	exists: string,
	keyFor: (string) -> string,
	project: (unknown) -> S?,
	identity: (S) -> string,
	clockOf: (S) -> number,
	transition: (S, unknown, number) -> CoreResult<S>,
}

local MEMBERSHIP_SCHEMA_VERSION = 1
local MAX_ID = 128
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

local function pointer(value: unknown, field: string, accepts: (Value.Raw) -> boolean): Pointer?
	if value == nil then
		return { id = nil, pending = false, revision = 0 }
	end
	local raw = Value.raw(value)
	if raw == nil or not accepts(raw) then
		return nil
	end
	local pending, revision, held = raw.pending, raw.revision, raw[field]
	local id = Value.opaque(held, MAX_ID)
	if
		type(pending) ~= "boolean"
		or type(revision) ~= "number"
		or revision ~= math.floor(revision)
		or revision < 1
		or (id == nil and held ~= false)
	then
		return nil
	end
	return { id = id, pending = pending, revision = revision }
end

local function projectMembership(value: unknown): (boolean, Membership?, number)
	local held = pointer(value, "fellowshipId", function(raw: Value.Raw): boolean
		return raw.schemaVersion == MEMBERSHIP_SCHEMA_VERSION
	end)
	if held == nil or held.id == nil then
		return held ~= nil, nil, if held ~= nil then held.revision else 0
	end
	return true,
		table.freeze({ fellowshipId = held.id, pending = held.pending, revision = held.revision }),
		held.revision
end

local function membershipValue(fellowshipId: string | false, pending: boolean, revision: number): MembershipValue
	return {
		schemaVersion = MEMBERSHIP_SCHEMA_VERSION,
		fellowshipId = fellowshipId,
		pending = pending,
		revision = revision,
	}
end

local function refused(reason: string?): Refusal
	return Ops.refused(reason or "not_durable")
end

local function accepted<S>(state: S, replayed: boolean): RecordResult<S>
	return { ok = true, state = state, replayed = replayed, reason = nil }
end

local function warbandMembership(value: unknown, partyId: string): (boolean, WarbandMembership?, number)
	local held = pointer(value, "warbandId", function(raw: Value.Raw): boolean
		return raw.partyId == partyId and raw.revision ~= math.huge
	end)
	if held == nil or held.id == nil then
		return held ~= nil, nil, if held ~= nil then held.revision else 0
	end
	return true, { warbandId = held.id, revision = held.revision, pending = held.pending }, held.revision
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
	local clock = deps.clock
	local store = deps.store
	local function formationKey(formationId: string): string
		return if deps.formationKeyFor ~= nil
			then deps.formationKeyFor(formationId)
			else deps.keyFor("formation:" .. formationId)
	end

	local fellowshipKind: Kind<Fellowship.State> = {
		absent = "fellowship_unknown",
		exists = "fellowship_exists",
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
	}
	local formationKind: Kind<Formation.State> = {
		absent = "formation_unknown",
		exists = "formation_exists",
		keyFor = formationKey,
		project = deps.formation.projectState,
		identity = function(state: Formation.State): string
			return state.formationId
		end,
		clockOf = function(state: Formation.State): number
			return state.lastClockSec
		end,
		transition = deps.formation.transition,
	}

	local function recordState<S>(kind: Kind<S>, value: unknown, id: string): S?
		local state = kind.project(value)
		return if state ~= nil and kind.identity(state) == id then state else nil
	end

	local function readRecord<S>(kind: Kind<S>, id: string): RecordResult<S>
		local outcome = store.read(kind.keyFor(id))
		if not outcome.ok then
			return refused(ResultEnvelope.reason(outcome))
		end
		if outcome.value == nil then
			return refused(kind.absent)
		end
		local state = recordState(kind, outcome.value, id)
		return if state == nil then refused("record_invalid") else accepted(state, false)
	end

	local function createRecord<S>(kind: Kind<S>, id: string, build: (number) -> CoreResult<S>): RecordResult<S>
		local created = false
		local settled = Ops.transact(store, kind.keyFor, id, function(current: unknown): Ops.Decision<S>
			created = false
			if current ~= nil then
				return { write = nil, refusal = kind.exists }
			end
			local result = build(clock())
			if not result.ok then
				return { write = nil, refusal = result.reason }
			end
			created = result.state ~= nil
			return { write = result.state }
		end)
		if not settled.ok or not created then
			return refused(settled.reason)
		end
		local record = recordState(kind, settled.value, id)
		return if record == nil then refused("readback_mismatch") else accepted(record, false)
	end

	local function applyRecord<S>(kind: Kind<S>, id: string, event: unknown): RecordResult<S>
		local key = kind.keyFor(id)
		local settled = Ops.transact(
			store,
			function(_id: string): string
				return key
			end,
			id,
			function(current: unknown): Ops.Decision<S>
				local state = recordState(kind, current, id)
				if state == nil then
					return { write = nil, refusal = if current == nil then kind.absent else "record_invalid" }
				end
				local result = kind.transition(state, event, math.max(clock(), kind.clockOf(state)))
				if not result.ok then
					return { write = nil, refusal = result.reason }
				end
				if result.replayed then
					return { write = nil, keep = result.state ~= nil, held = result.state }
				end
				return { write = result.state }
			end
		)
		if not settled.ok then
			return refused(settled.reason)
		end
		local state = if settled.kept then settled.held else recordState(kind, settled.value, id)
		return if state == nil then refused("record_invalid") else accepted(state, settled.kept)
	end

	local function read(fellowshipId: string): Result
		return readRecord(fellowshipKind, fellowshipId)
	end

	local function found(request: Fellowship.FoundRequest): Result
		return createRecord(fellowshipKind, request.fellowshipId, function(now: number): Fellowship.Result
			return deps.fellowship.create(request, now)
		end)
	end

	local function apply(fellowshipId: string, event: unknown): Result
		return applyRecord(fellowshipKind, fellowshipId, event)
	end

	local function readFormation(formationId: string): FormationResult
		return readRecord(formationKind, formationId)
	end

	local function startFormation(request: Formation.StartRequest): FormationResult
		return createRecord(formationKind, request.formationId, function(now: number): Formation.Result
			return deps.formation.start(request, now)
		end)
	end

	local function applyFormation(formationId: string, event: unknown): FormationResult
		return applyRecord(formationKind, formationId, event)
	end

	local function foundFromFormation(state: Formation.State): Result
		return createRecord(fellowshipKind, state.fellowshipId, function(now: number): Fellowship.Result
			return deps.fellowship.createFromFormation({
				fellowshipId = state.fellowshipId,
				nameId = state.nameId,
				realmId = state.realmId,
				homeSlotId = state.homeSlotId,
				founders = state.founders,
			}, now)
		end)
	end

	local function proposerKey(userId: number): string
		return formationKey("by:" .. tostring(userId))
	end

	local function pointsTo(current: unknown, formationId: string): boolean
		local held = Value.raw(current)
		return held ~= nil and held.formationId == formationId
	end

	local function readProposerFormation(userId: number): ProposerResult
		local outcome = store.read(proposerKey(userId))
		if not outcome.ok then
			return { ok = false, formationId = nil, reason = ResultEnvelope.reason(outcome) or "not_durable" }
		end
		if outcome.value == nil or outcome.value == false then
			return { ok = true, formationId = nil, reason = nil }
		end
		local held = Value.raw(outcome.value)
		local formationId = if held ~= nil then held.formationId else nil
		if type(formationId) ~= "string" or #formationId == 0 then
			return { ok = false, formationId = nil, reason = "pointer_invalid" }
		end
		return { ok = true, formationId = formationId, reason = nil }
	end

	local function setProposerFormation(userId: number, formationId: string): Status
		local settled = Ops.transact(store, proposerKey, userId, function(current: unknown): Ops.Decision<nil>
			if current == nil or current == false then
				return { write = { formationId = formationId } }
			end
			return if pointsTo(current, formationId)
				then { write = nil, keep = true }
				else { write = nil, refusal = "pointer_exists" }
		end)
		return { ok = settled.ok, reason = settled.reason }
	end

	local function clearProposerFormation(userId: number, formationId: string): Status
		local outcome = store.update(proposerKey(userId), function(current: unknown): unknown
			return if pointsTo(current, formationId) then false else nil
		end)
		return { ok = outcome.ok, reason = ResultEnvelope.reason(outcome) }
	end

	local function readMembership(userId: number): MembershipResult
		local outcome = store.read(deps.memberKeyFor(userId))
		if not outcome.ok then
			return { ok = false, membership = nil, reason = ResultEnvelope.reason(outcome) or "not_durable" }
		end
		local valid, membership = projectMembership(outcome.value)
		if not valid then
			return { ok = false, membership = nil, reason = "membership_invalid" }
		end
		return { ok = true, membership = membership, reason = nil }
	end

	local function writeMembership(userId: number, decide: MembershipDecision): MembershipResult
		local settled = Ops.transact(
			store,
			deps.memberKeyFor,
			userId,
			function(current: unknown): Ops.Decision<Membership>
				local valid, membership, revision = projectMembership(current)
				if not valid then
					return { write = nil, refusal = "membership_invalid" }
				end
				local reason, nextValue = decide(membership, revision)
				return {
					write = nextValue,
					refusal = reason,
					keep = reason == nil and nextValue == nil,
					held = membership,
				}
			end
		)
		if settled.kept or not settled.ok then
			return { ok = settled.ok, membership = settled.held, reason = settled.reason }
		end
		local _, membership = projectMembership(settled.value)
		return { ok = true, membership = membership, reason = nil }
	end

	local function claimMembership(userId: number, fellowshipId: string): MembershipResult
		return writeMembership(userId, function(current: Membership?, revision: number): (string?, MembershipValue?)
			if current == nil then
				return nil, membershipValue(fellowshipId, true, revision + 1)
			end
			return if current.fellowshipId == fellowshipId then nil else "membership_held", nil
		end)
	end

	local function confirmMembership(userId: number, fellowshipId: string): MembershipResult
		return writeMembership(userId, function(current: Membership?, revision: number): (string?, MembershipValue?)
			if current == nil or current.fellowshipId ~= fellowshipId then
				return "membership_moved", nil
			end
			return nil, if current.pending then membershipValue(fellowshipId, false, revision + 1) else nil
		end)
	end

	local function releaseMembership(userId: number, seen: Membership): MembershipResult
		return writeMembership(userId, function(current: Membership?, revision: number): (string?, MembershipValue?)
			if current == nil or current.fellowshipId ~= seen.fellowshipId or current.revision ~= seen.revision then
				return nil, nil
			end
			return nil, membershipValue(false, false, revision + 1)
		end)
	end

	local function warbandKey(kind: string, id: string): string
		return if deps.warbandKeyFor ~= nil
			then deps.warbandKeyFor(kind, id)
			else deps.keyFor("warband:" .. kind .. ":" .. id)
	end

	local function readWarband(id: string): Warband.Result
		local outcome = store.read(warbandKey("record", id))
		if not outcome.ok then
			return { ok = false, reason = ResultEnvelope.reason(outcome) or "not_durable" }
		end
		local state = deps.warband.project(outcome.value)
		if state == nil or state.warbandId ~= id then
			return { ok = false, reason = if outcome.value == nil then "warband_unknown" else "warband_invalid" }
		end
		return { ok = true, state = state }
	end

	local function warbandLanded(id: string, result: Warband.Result, outcome: Outcome): Warband.Result
		if outcome.ok then
			return readWarband(id)
		end
		return {
			ok = false,
			reason = if result.ok then ResultEnvelope.reason(outcome) or "not_durable" else result.reason,
		}
	end

	local function foundWarband(id: string, partyId: string, party: Warband.Party, revision: number): Warband.Result
		local result: Warband.Result = { ok = false, reason = "not_durable" }
		local outcome = store.update(warbandKey("record", id), function(current: unknown): unknown
			if current ~= nil then
				result = { ok = false, reason = "warband_exists" }
				return nil
			end
			result = deps.warband.found(id, partyId, party, revision, clock())
			return if result.ok then result.state else nil
		end)
		return warbandLanded(id, result, outcome)
	end

	local function applyWarband(id: string, event: Warband.Event, parties: Warband.Parties): Warband.Result
		local result: Warband.Result = { ok = false, reason = "not_durable" }
		local unchanged = false
		local expected: ResultEnvelope.Result<unknown> = ResultEnvelope.ok(nil)
		local outcome = store.update(warbandKey("record", id), function(current: unknown): unknown
			unchanged = false
			local state = deps.warband.project(current)
			if state == nil or state.warbandId ~= id then
				result = { ok = false, reason = "warband_invalid" }
				return nil
			end
			result = deps.warband.transition(state, event, parties, math.max(clock(), state.lastClockSec))
			unchanged = result.ok and result.state == state
			if unchanged then
				expected = Codec.copyData(current)
				return nil
			end
			return if result.ok then result.state else nil
		end)
		if unchanged and ResultEnvelope.reason(outcome) == "callback_cancelled" then
			local observed = StorePort.confirm(store, warbandKey("record", id), expected)
			return if observed.ok then result else { ok = false, reason = ResultEnvelope.reason(observed) }
		end
		return warbandLanded(id, result, outcome)
	end

	local function readWarbandMembership(partyId: string): WarbandMembershipResult
		local outcome = store.read(warbandKey("member", partyId))
		if not outcome.ok then
			return { ok = false, reason = ResultEnvelope.reason(outcome) or "not_durable" }
		end
		local valid, membership = warbandMembership(outcome.value, partyId)
		return if valid
			then { ok = true, membership = membership }
			else { ok = false, reason = "warband_membership_invalid" }
	end

	local function writeWarbandMembership(
		partyId: string,
		kind: string,
		seen: WarbandMembership
	): WarbandMembershipResult
		local function memberKey(id: string): string
			return warbandKey("member", id)
		end
		local settled = Ops.transact(
			store,
			memberKey,
			partyId,
			function(value: unknown): Ops.Decision<WarbandMembership>
				local valid, current, revision = warbandMembership(value, partyId)
				if not valid then
					return { write = nil, refusal = "warband_membership_invalid" }
				end
				if kind == "claim" then
					if current == nil then
						return {
							write = {
								partyId = partyId,
								warbandId = seen.warbandId,
								revision = revision + 1,
								pending = true,
							},
						}
					end
					return if current.warbandId == seen.warbandId
						then { write = nil, keep = true, held = current }
						else { write = nil, refusal = "warband_membership_held" }
				end
				if current == nil or current.warbandId ~= seen.warbandId or current.revision ~= seen.revision then
					return { write = nil, refusal = "warband_membership_moved" }
				end
				local release = kind == "release"
				return {
					write = {
						partyId = partyId,
						warbandId = if release then false else current.warbandId,
						revision = if release then revision + 1 else revision,
						pending = false,
					},
				}
			end
		)
		return if settled.kept or not settled.ok
			then { ok = settled.ok, membership = settled.held, reason = settled.reason }
			else readWarbandMembership(partyId)
	end

	local service: Service = {
		readWarband = readWarband,
		foundWarband = foundWarband,
		applyWarband = applyWarband,
		readWarbandMembership = readWarbandMembership,
		claimWarbandMembership = function(partyId: string, id: string): WarbandMembershipResult
			return writeWarbandMembership(partyId, "claim", { warbandId = id, revision = 0, pending = true })
		end,
		confirmWarbandMembership = function(partyId: string, seen: WarbandMembership): WarbandMembershipResult
			return writeWarbandMembership(partyId, "confirm", seen)
		end,
		releaseWarbandMembership = function(partyId: string, seen: WarbandMembership): WarbandMembershipResult
			return writeWarbandMembership(partyId, "release", seen)
		end,
		read = read,
		found = found,
		apply = apply,
		readFormation = readFormation,
		startFormation = startFormation,
		applyFormation = applyFormation,
		foundFromFormation = foundFromFormation,
		readProposerFormation = readProposerFormation,
		setProposerFormation = setProposerFormation,
		clearProposerFormation = clearProposerFormation,
		readMembership = readMembership,
		claimMembership = claimMembership,
		confirmMembership = confirmMembership,
		releaseMembership = releaseMembership,
	}
	return table.freeze(service), nil
end

local function ledgerFailure<State, Receipt>(reason: string?, ambiguous: boolean): Settled<State, Receipt>
	return {
		ok = false,
		state = nil,
		replayed = false,
		reason = if ambiguous then reason or "not_durable" else reason,
		receipts = nil,
		ambiguous = ambiguous,
		fence = nil,
	}
end

local function ledgerSettled<State, Receipt>(
	state: State?,
	replayed: boolean,
	receipts: { Receipt }?,
	fence: string?
): Settled<State, Receipt>
	return {
		ok = true,
		state = state,
		replayed = replayed,
		reason = nil,
		receipts = receipts,
		ambiguous = false,
		fence = fence,
	}
end

function SocialRecords.ledger<Subject, State, Receipt>(
	dependencies: LedgerDependencies<Subject, State, Receipt>
): (Ledger<Subject, State, Receipt>?, string?)
	local fields = Value.record(dependencies, LEDGER_FIELDS, true)
	if
		fields == nil
		or not Ops.storable(fields.store)
		or not Ops.callable(fields, "keyFor", "clock")
		or Value.raw(fields.core) == nil
	then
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
		if state == nil then
			return ledgerFailure(core.invalid, false)
		end
		return ledgerSettled(state, false, {}, nil)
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
			if not observed.ok then
				return ledgerFailure(ResultEnvelope.reason(observed), true)
			end
			return ledgerSettled(verdict.state, true, {}, verdict.fence)
		end
		if verdict ~= nil and not verdict.ok then
			return ledgerFailure(verdict.reason, produced)
		end
		if not outcome.ok or verdict == nil then
			return ledgerFailure(ResultEnvelope.reason(outcome), true)
		end
		local committed = core.project(outcome.value)
		if committed == nil then
			return ledgerFailure(core.invalid, true)
		end
		return ledgerSettled(committed, false, verdict.receipts, verdict.fence)
	end

	return table.freeze({ read = read, apply = apply }), nil
end

local function inboxFailure(reason: string): InboxResult
	return { ok = false, notes = nil, reason = reason }
end

function SocialRecords.inbox(dependencies: InboxDependencies): (Inbox?, string?)
	local fields = Value.record(dependencies, INBOX_FIELDS, true)
	if
		fields == nil
		or not Ops.storable(fields.store)
		or not Ops.callable(fields, "keyFor", "clock", "guid")
		or type(fields.invalid) ~= "string"
		or Value.raw(fields.core) == nil
	then
		return nil, "dependencies_invalid"
	end
	local deps = dependencies
	local core = deps.core

	local function stateOf(current: unknown, userId: number): Notes.State?
		return if current == nil then core.emptyState(userId) else core.projectState(current)
	end

	local function projected(state: Notes.State?): InboxResult
		return if state == nil then inboxFailure(deps.invalid) else { ok = true, notes = state.notes, reason = nil }
	end

	local function update(userId: number, step: (Notes.State) -> Notes.Result): InboxResult
		local settled = Ops.transact(
			deps.store,
			deps.keyFor,
			userId,
			function(current: unknown): Ops.Decision<Notes.State>
				local state = stateOf(current, userId)
				if state == nil then
					return { write = nil, refusal = deps.invalid }
				end
				local stepped = step(state)
				if not stepped.ok then
					return { write = nil, refusal = stepped.reason }
				end
				return if stepped.changed
					then { write = stepped.state }
					else { write = nil, keep = stepped.state ~= nil, held = stepped.state }
			end
		)
		if not settled.ok then
			return inboxFailure(settled.reason or "not_durable")
		end
		return projected(if settled.kept then settled.held else core.projectState(settled.value))
	end

	local function inbox(userId: number): InboxResult
		local outcome = deps.store.read(deps.keyFor(userId))
		if not outcome.ok then
			return inboxFailure(ResultEnvelope.reason(outcome) or "not_durable")
		end
		return projected(stateOf(outcome.value, userId))
	end

	local function deliver(fromUserId: number, fromName: string, toUserId: number, phraseId: string): InboxResult
		if fromUserId == toUserId then
			return inboxFailure("self_target")
		end
		local noteId = deps.guid()
		local sentAtSec = deps.clock()
		return update(toUserId, function(state: Notes.State): Notes.Result
			return core.deliver(state, {
				noteId = noteId,
				fromUserId = fromUserId,
				fromName = fromName,
				phraseId = phraseId,
			}, sentAtSec)
		end)
	end

	local function markRead(userId: number, noteId: string): InboxResult
		return update(userId, function(state: Notes.State): Notes.Result
			return core.markRead(state, noteId)
		end)
	end

	return table.freeze({ inbox = inbox, deliver = deliver, markRead = markRead }), nil
end

function SocialRecords.keyed<Item>(dependencies: KeyedDependencies<Item>): (Keyed<Item>?, string?)
	local fields = Value.record(dependencies, KEYED_FIELDS, true)
	if
		fields == nil
		or not Ops.storable(fields.store)
		or not Ops.callable(fields, "keyFor", "project", "wire", "idOf")
		or type(fields.prefix) ~= "string"
		or type(fields.invalid) ~= "string"
	then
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
	local fields = Value.record(dependencies, INDEX_FIELDS, true)
	if
		fields == nil
		or not Ops.storable(fields.store)
		or not Ops.callable(fields, "keyFor", "read", "idOf", "owns", "same")
		or type(fields.limit) ~= "number"
	then
		return nil, "dependencies_invalid"
	end
	local deps = dependencies

	local function entriesOf(raw: unknown, userId: number): (boolean, { [string]: Entry })
		if raw == nil then
			return true, {}
		end
		if type(raw) ~= "table" or getmetatable(raw) ~= nil then
			return false, {}
		end
		local count = 0
		local entries: { [string]: Entry } = {}
		for id, candidate in raw do
			local entry = deps.read(candidate)
			count += 1
			if
				count > deps.limit
				or type(id) ~= "string"
				or entry == nil
				or deps.idOf(entry) ~= id
				or not deps.owns(entry, userId)
			then
				return false, {}
			end
			entries[id] = entry
		end
		return true, entries
	end

	local function change(userId: number, entry: Entry, remove: boolean): (boolean, string?)
		local valid = false
		local reason: string? = nil
		local id = deps.idOf(entry)
		local result = deps.store.update(deps.keyFor(userId), function(raw: unknown): unknown
			valid = false
			reason = nil
			local intact, entries = entriesOf(raw, userId)
			if not intact then
				return nil
			end
			if remove then
				entries[id] = nil
			else
				local before = entries[id]
				if before ~= nil then
					if not deps.same(before, entry) then
						reason = "request_conflict"
						return nil
					end
				else
					local count = 0
					for _ in entries do
						count += 1
					end
					if count >= deps.limit then
						return nil
					end
					entries[id] = entry
				end
			end
			valid = true
			return entries
		end)
		local function installed(outcome: Outcome): boolean
			if not outcome.ok then
				return false
			end
			local intact, entries = entriesOf(outcome.value, userId)
			local held = entries[id]
			return intact and (if remove then held == nil else valid and held ~= nil and deps.same(held, entry))
		end
		if valid and installed(result) then
			return true, nil
		end
		return installed(deps.store.read(deps.keyFor(userId))), reason
	end

	local function list(userId: number): IndexListing<Entry>
		local result = deps.store.read(deps.keyFor(userId))
		if not result.ok then
			return { ok = false, entries = nil, reason = "inbox_unavailable" }
		end
		local intact, entries = entriesOf(result.value, userId)
		return if intact
			then { ok = true, entries = entries, reason = nil }
			else { ok = false, entries = nil, reason = "inbox_unavailable" }
	end

	return table.freeze({
		add = function(userId: number, entry: Entry): (boolean, string?)
			return change(userId, entry, false)
		end,
		remove = function(userId: number, entry: Entry): boolean
			return (change(userId, entry, true))
		end,
		list = list,
	}),
		nil
end

return table.freeze(SocialRecords)
