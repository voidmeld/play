--!strict
--!native

local Atomic = require("../kernel/store")
local Codec = require("../kernel/codec")
local Read = require("../core/internal/read")
local Records = require("../core/persistence/record-store")
local Result = require("../kernel/result")
local StoreHost = require("../core/persistence/store-host")
local Value = require("../kernel/value")

export type Envelope<S> = {
	schemaVersion: number,
	zoneId: string,
	subjectId: string,
	revision: number,
	state: S,
	journal: { string },
}
export type Config<S, E> = {
	read state: Codec.Record<S>,
	read empty: (zoneId: string, subjectId: string) -> S,
	read apply: (S, E) -> (S?, string?),
	read migrate: ((unknown) -> unknown)?,
	read idLimit: number,
	read pendingLimit: number,
	read journalLimit: number,
	read flushDelay: number,
	read flushesPerStep: number,
	read maxAttempts: number,
	read backoff: (failures: number) -> number,
}
export type Dropped<E> = {
	read zoneId: string,
	read subjectId: string,
	read eventId: string,
	read event: E,
	read reason: string,
}
export type Deps<E> = {
	read store: Atomic.Port,
	read keyFor: (zoneId: string, subjectId: string) -> string,
	read clock: () -> number,
	read wait: (number) -> (),
	read dropped: (Dropped<E>) -> (),
}
export type Submission = { read status: "accepted" | "replayed" | "refused", read reason: string? }
export type Status = { read pending: number, read failures: number, read reason: string? }
export type Handle<S, E> = {
	read load: (zoneId: string, subjectId: string) -> Result.Result<S>,
	read read: (zoneId: string, subjectId: string) -> S?,
	read submit: (zoneId: string, subjectId: string, eventId: string, event: E) -> Submission,
	read committed: (zoneId: string, subjectId: string, eventId: string) -> boolean,
	read status: (zoneId: string, subjectId: string) -> Status?,
	read flush: (zoneId: string, subjectId: string) -> Result.Result<S>,
	read step: () -> number,
	read unload: (zoneId: string, subjectId: string) -> Result.Result<S>,
	read drain: (deadline: number) -> StoreHost.DrainOutcome,
}
export type Service<S, E> = { read new: (Deps<E>) -> Handle<S, E> }

type Pending<E> = { id: string, event: E }
type Entry<S, E> = {
	zoneId: string,
	subjectId: string,
	token: string,
	snapshot: Records.Accepted<Envelope<S>>,
	journaled: { [string]: boolean },
	pending: { Pending<E> },
	queued: { [string]: boolean },
	state: S,
	dueAt: number?,
	failures: number,
	reason: string?,
	stale: boolean,
	flushing: boolean,
	closing: boolean,
}

local MAX = 9007199254740991
local MAX_JOURNAL = 100000
local FIELDS = { schemaVersion = true, zoneId = true, subjectId = true, revision = true, state = true, journal = true }

local function envelope<S>(zoneId: string, subjectId: string, revision: number, state: S, journal: { string }): Envelope<S>
	return {
		schemaVersion = 1,
		zoneId = zoneId,
		subjectId = subjectId,
		revision = revision,
		state = state,
		journal = journal,
	}
end

local function configure<S, E>(config: Config<S, E>): Service<S, E>
	config = table.freeze(table.clone(config))
	assert(Value.whole(config.idLimit, 1, 1000) ~= nil, "invalid zone id limit")
	assert(Value.whole(config.pendingLimit, 1, MAX_JOURNAL) ~= nil, "invalid zone pending limit")
	assert(
		Value.whole(config.journalLimit, config.pendingLimit, MAX_JOURNAL) ~= nil,
		"the zone journal must hold every pending event"
	)
	assert(Value.finite(config.flushDelay) and config.flushDelay >= 0, "invalid zone flush delay")
	assert(Value.whole(config.flushesPerStep, 1, MAX_JOURNAL) ~= nil, "invalid zone flushes per step")
	assert(Value.whole(config.maxAttempts, 1, 100) ~= nil, "invalid zone attempts")

	local function decode(raw: Value.Raw): (Envelope<S>?, string?)
		local zoneId, subjectId = Value.opaque(raw.zoneId, config.idLimit), Value.opaque(raw.subjectId, config.idLimit)
		local revision, journal =
			Value.whole(raw.revision, 0, MAX), Read.uniqueStrings(raw.journal, MAX_JOURNAL, config.idLimit)
		if zoneId == nil or subjectId == nil or revision == nil then
			return nil, "record_invalid"
		end
		if journal == nil then
			return nil, "journal_invalid"
		end
		local state, reason = config.state.copy(raw.state)
		if state == nil then
			return nil, reason or "state_invalid"
		end
		return envelope(zoneId, subjectId, revision, state, journal), nil
	end

	local records = Records.configure<<Envelope<S>>>({
		codec = {
			copy = Codec.versioned<<Envelope<S>>>({
				version = 1,
				fields = FIELDS,
				required = true,
				migrate = config.migrate,
				decode = decode,
			}),
			equal = function(left: Envelope<S>, right: Envelope<S>): boolean
				return left.zoneId == right.zoneId
					and left.subjectId == right.subjectId
					and left.revision == right.revision
					and Codec.equalData(left.journal, right.journal)
					and config.state.equal(left.state, right.state)
			end,
		},
		empty = function(zoneId: string, subjectId: string): (Envelope<S>?, string?)
			return envelope(zoneId, subjectId, 0, config.empty(zoneId, subjectId), {}), nil
		end,
		view = function(envelope: Envelope<S>): Records.View
			return { partitionId = envelope.zoneId, subjectId = envelope.subjectId, revision = envelope.revision }
		end,
		withRevision = function(envelope: Envelope<S>, revision: number): Envelope<S>
			local nextEnvelope = table.clone(envelope)
			nextEnvelope.revision = revision
			return nextEnvelope
		end,
		maxRevision = MAX,
	})

	local function project(state: S, event: E): Result.Result<S>
		local called, nextState, reason = pcall(config.apply, state, event)
		if not called then
			return Result.fail("apply_failed")
		end
		return if nextState == nil then Result.fail(reason or "event_rejected") else Result.ok(nextState)
	end

	local function new(deps: Deps<E>): Handle<S, E>
		local zones: { [string]: { [string]: Entry<S, E> } } = {}
		local waiting: { [Entry<S, E>]: boolean? } = {}
		local draining = false

		local function find(zoneId: string, subjectId: string): Entry<S, E>?
			local zone = zones[zoneId]
			return if zone ~= nil then zone[subjectId] else nil
		end

		local function schedule(entry: Entry<S, E>, dueAt: number?)
			entry.dueAt = dueAt
			waiting[entry] = if dueAt ~= nil then true else nil
		end

		local function rebase(entry: Entry<S, E>, snapshot: Records.Accepted<Envelope<S>>, lost: { Dropped<E> })
			local journaled: { [string]: boolean } = {}
			for _, id in snapshot.value.journal do
				journaled[id] = true
			end
			local state = snapshot.value.state
			local kept: { Pending<E> }, queued: { [string]: boolean } = {}, {}
			for _, pending in entry.pending do
				if not journaled[pending.id] then
					local projected = project(state, pending.event)
					if not projected.ok then
						table.insert(lost, {
							zoneId = entry.zoneId,
							subjectId = entry.subjectId,
							eventId = pending.id,
							event = pending.event,
							reason = projected.reason,
						})
					else
						state = projected.value
						table.insert(kept, pending)
						queued[pending.id] = true
					end
				end
			end
			entry.snapshot, entry.journaled, entry.pending, entry.state = snapshot, journaled, kept, state
			entry.queued, entry.stale = queued, false
		end

		local function desired(entry: Entry<S, E>): Envelope<S>
			local base = entry.snapshot.value
			local saved, pending = #base.journal, entry.pending
			local first = math.max(1, saved + #pending - config.journalLimit + 1)
			local journal = table.move(base.journal, first, saved, 1, {})
			for index = math.max(1, first - saved), #pending do
				table.insert(journal, pending[index].id)
			end
			return envelope(entry.zoneId, entry.subjectId, base.revision, entry.state, journal)
		end

		local function write(entry: Entry<S, E>, lost: { Dropped<E> }): string?
			local reason = "readback_conflict"
			for _ = 1, config.maxAttempts do
				if entry.stale then
					local fresh = records.read(deps.store, deps.keyFor, entry.zoneId, entry.subjectId)
					if not fresh.ok then
						return fresh.reason or "read_failed"
					end
					rebase(entry, fresh, lost)
				end
				if #entry.pending == 0 then
					return nil
				end
				local wanted = desired(entry)
				entry.stale = true
				local saved = records.update(deps.store, deps.keyFor, entry.snapshot, wanted)
				if saved.ok then
					rebase(entry, { ok = true, value = saved.value, found = true }, lost)
					return nil
				end
				reason = saved.reason or "write_failed"
				if reason ~= "readback_conflict" then
					break
				end
			end
			return reason
		end

		local function flushEntry(entry: Entry<S, E>): Result.Result<S>
			if entry.flushing then
				return Result.fail("flush_in_progress")
			end
			if #entry.pending == 0 then
				return Result.ok(entry.state)
			end
			entry.flushing = true
			local lost: { Dropped<E> } = {}
			local reason: string? = "store_failed"
			pcall(function()
				reason = write(entry, lost)
			end)
			entry.flushing = false
			if reason == nil then
				entry.failures, entry.reason = 0, nil
				schedule(entry, if #entry.pending > 0 then deps.clock() + config.flushDelay else nil)
			else
				entry.failures += 1
				entry.reason = reason
				schedule(entry, deps.clock() + math.max(0, config.backoff(entry.failures)))
			end
			for _, dropped in lost do
				deps.dropped(dropped)
			end
			return if reason == nil then Result.ok(entry.state) else Result.fail(reason)
		end

		local function opened(entry: Entry<S, E>): Result.Result<S>
			return if entry.closing then Result.fail("unloading") else Result.ok(entry.state)
		end

		local function load(zoneId: string, subjectId: string): Result.Result<S>
			if Value.opaque(zoneId, config.idLimit) == nil or Value.opaque(subjectId, config.idLimit) == nil then
				return Result.fail("identity_invalid")
			end
			if draining then
				return Result.fail("draining")
			end
			local current = find(zoneId, subjectId)
			if current ~= nil then
				return opened(current)
			end
			local snapshot: Records.Outcome<Envelope<S>> = { ok = false, reason = "store_failed" }
			pcall(function()
				snapshot = records.read(deps.store, deps.keyFor, zoneId, subjectId)
			end)
			if not snapshot.ok then
				return Result.fail(snapshot.reason or "read_failed")
			end
			if draining then
				return Result.fail("draining")
			end
			local raced = find(zoneId, subjectId)
			if raced ~= nil then
				return opened(raced)
			end
			local entry: Entry<S, E> = {
				zoneId = zoneId,
				subjectId = subjectId,
				token = ("%d:%s%s"):format(#zoneId, zoneId, subjectId),
				snapshot = snapshot,
				journaled = {},
				pending = {},
				queued = {},
				state = snapshot.value.state,
				dueAt = nil,
				failures = 0,
				reason = nil,
				stale = false,
				flushing = false,
				closing = false,
			}
			rebase(entry, snapshot, {})
			local zone = zones[zoneId] or {}
			zone[subjectId] = entry
			zones[zoneId] = zone
			return Result.ok(entry.state)
		end

		local function refused(reason: string): Submission
			return { status = "refused", reason = reason }
		end

		local function submit(zoneId: string, subjectId: string, eventId: string, event: E): Submission
			if Value.opaque(eventId, config.idLimit) == nil then
				return refused("event_id_invalid")
			end
			local entry = find(zoneId, subjectId)
			if entry == nil then
				return refused("not_loaded")
			end
			if entry.journaled[eventId] or entry.queued[eventId] then
				return { status = "replayed" }
			end
			if draining or entry.closing then
				return refused(if draining then "draining" else "unloading")
			end
			if #entry.pending >= config.pendingLimit then
				return refused("pending_full")
			end
			local projected = project(entry.state, event)
			if not projected.ok then
				return refused(projected.reason)
			end
			entry.state = projected.value
			table.insert(entry.pending, { id = eventId, event = event })
			entry.queued[eventId] = true
			if entry.dueAt == nil then
				schedule(entry, deps.clock() + config.flushDelay)
			end
			return { status = "accepted" }
		end

		local function due(includeFresh: boolean): { Entry<S, E> }
			local now = deps.clock()
			local out: { Entry<S, E> } = {}
			for entry in waiting do
				local dueAt = entry.dueAt
				if
					dueAt ~= nil
					and #entry.pending > 0
					and not entry.flushing
					and (now >= dueAt or (includeFresh and entry.failures == 0))
				then
					table.insert(out, entry)
				end
			end
			table.sort(out, function(left: Entry<S, E>, right: Entry<S, E>): boolean
				local a, b = left.dueAt or 0, right.dueAt or 0
				return if a ~= b then a < b else left.token < right.token
			end)
			return out
		end

		local function flushAll(selected: { Entry<S, E> }, limit: number): number
			local flushed = 0
			for index = 1, math.min(#selected, limit) do
				local entry = selected[index]
				if #entry.pending > 0 and flushEntry(entry).ok then
					flushed += 1
				end
			end
			return flushed
		end

		local function remaining(): number
			local total = 0
			for entry in waiting do
				if #entry.pending > 0 or entry.flushing then
					total += 1
				end
			end
			return total
		end

		return table.freeze({
			load = load,
			read = function(zoneId: string, subjectId: string): S?
				local entry = find(zoneId, subjectId)
				return if entry ~= nil then entry.state else nil
			end,
			submit = submit,
			committed = function(zoneId: string, subjectId: string, eventId: string): boolean
				local entry = find(zoneId, subjectId)
				return entry ~= nil and entry.journaled[eventId] == true
			end,
			status = function(zoneId: string, subjectId: string): Status?
				local entry = find(zoneId, subjectId)
				return if entry == nil
					then nil
					else { pending = #entry.pending, failures = entry.failures, reason = entry.reason }
			end,
			flush = function(zoneId: string, subjectId: string): Result.Result<S>
				local entry = find(zoneId, subjectId)
				return if entry == nil then Result.fail("not_loaded") else flushEntry(entry)
			end,
			step = function(): number
				return flushAll(due(false), config.flushesPerStep)
			end,
			unload = function(zoneId: string, subjectId: string): Result.Result<S>
				local entry = find(zoneId, subjectId)
				if entry == nil then
					return Result.fail("not_loaded")
				end
				if entry.closing then
					return Result.fail("unloading")
				end
				entry.closing = true
				local outcome = flushEntry(entry)
				if outcome.ok then
					zones[zoneId][subjectId] = nil
					waiting[entry] = nil
					if next(zones[zoneId]) == nil then
						zones[zoneId] = nil
					end
				else
					entry.closing = false
				end
				return outcome
			end,
			drain = function(deadline: number): StoreHost.DrainOutcome
				draining = true
				return StoreHost.drain(function(): number
					return flushAll(due(true), math.huge)
				end, remaining, deadline, deps.clock, deps.wait)
			end,
		})
	end

	return table.freeze({ new = new })
end

export type API = { read configure: typeof(configure) }
local api: API = { configure = configure }
return table.freeze(api)
