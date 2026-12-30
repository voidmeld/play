--!strict

local Admission = require("./internal/admission-types")
local Departure = require("./internal/lobby-departure")
local RosterActions = require("./internal/lobby-roster")
local RosterKernel = require("../core/identity/roster")
local Selecting = require("./internal/lobby-selection")
local Types = require("./internal/lobby-types")
local Visits = require("./internal/lobby-visits")

export type Disconnectable = Types.Disconnectable
export type Subscription = Types.Subscription
export type Context = Admission.Context
export type Lease = Types.Lease
export type Card = RosterKernel.CharacterIdentity
export type Roster = RosterKernel.Roster
export type Selected = Types.Selected
export type Choice = Types.Choice
export type Carrier = Types.Carrier
export type Receipt = Types.Receipt
export type Boundary = Types.Boundary
export type Outcome = { read phase: string, read reason: string?, read stop: (() -> string)? }
export type Loaded<A> = Types.Loaded<A>
export type Released = Types.Released
export type Invalid = Types.Invalid
export type Admitted = Types.Admitted
export type AdmissionRequest<A> = Types.AdmissionRequest<A>
export type ProjectionRequest = Types.ProjectionRequest
export type SelectionRequest = Types.SelectionRequest
export type DepartureRequest = Types.DepartureRequest
export type CreationRequest = Types.CreationRequest
export type DeletionRequest = Types.DeletionRequest
export type Handler<P> = Types.Handler<P>
export type Channels = Types.Channels
export type Players<P> = Types.Players<P>
export type Accounts<A> = Types.Accounts<A>
export type Selection<A> = Types.Selection<A>
export type Admission<A> = Types.Admission<A>
export type Profiles = Types.Profiles
export type Sessions<P> = Types.Sessions<P>
export type Wire = Types.Wire
export type Creation<P> = Types.Creation<P>
export type Deletion = Types.Deletion
export type Destinations = Types.Destinations
export type Party = Types.Party
export type Reservation = Types.Reservation
export type Teleport<P, O> = Types.Teleport<P, O>
export type Serve<P> = Types.Serve<P>
export type Send<P> = Types.Send<P>
export type Hooks<P> = Types.Hooks<P>
export type Ports<P, A, O> = Types.Ports<P, A, O>
export type EntryStatus = Types.EntryStatus
export type Snapshot = Types.Snapshot
export type API = {
	read start: <P, A, O>(Ports<P, A, O>) -> Outcome,
	read refusal: (Snapshot) -> string?,
	read SELECTION_REASONS: { [string]: string },
	read CREATION_REASONS: { [string]: string },
	read DELETION_REASONS: { [string]: string },
}

local CREATION_REASONS: { [string]: string } = {
	invalid_authorship = "name_invalid",
	name_claim_invalid = "name_invalid",
	name_filtered = "name_filtered",
	name_filter_unavailable = "unavailable",
	name_taken = "name_taken",
	roster_conflict = "roster_full",
}
table.freeze(CREATION_REASONS)
local SELECTION_REASONS: { [string]: string } = {
	revision_stale = "stale_revision",
	intent_stale = "stale_revision",
	character_unowned = "character_unowned",
}
table.freeze(SELECTION_REASONS)
local DELETION_REASONS: { [string]: string } = {
	invalid_request = "invalid_request",
	identity_invalid = "invalid_request",
	character_absent = "character_absent",
	creation_in_progress = "creation_in_progress",
	deletion_in_progress = "deletion_in_progress",
	tombstone_absent = "tombstone_absent",
	tombstone_expired = "tombstone_expired",
	name_taken = "name_taken",
}
table.freeze(DELETION_REASONS)

local function refusal(snapshot: Snapshot): string?
	local entry = snapshot.entry
	return if snapshot.userId == nil
		then "selection_no_identity"
		elseif snapshot.present ~= true then "selection_not_present"
		elseif snapshot.allowed ~= true then "selection_rate_limited"
		elseif entry == nil then "selection_no_entry"
		elseif entry.userId ~= snapshot.userId then "selection_identity_mismatch"
		elseif entry.cancelled then "selection_cancelled"
		elseif
			entry.departureState == "teleporting" or entry.departureState == "releasing"
		then "selection_departure_pending"
		elseif entry.admitted then "selection_already_admitted"
		elseif entry.token ~= nil then "selection_request_pending"
		elseif entry.creating then "selection_creation_open"
		else nil
end

local function start<P, A, O>(ports: Ports<P, A, O>): Outcome
	local boundPlaceIds = ports.routing.boundPlaceIds(ports.policy)
	if #boundPlaceIds == 0 then
		return table.freeze({ phase = "startup_refused", reason = "routing" })
	end
	local creation, wire = ports.creation, ports.wire
	local visits: Visits.Visits<P, A> = Visits.create(ports, refusal)
	local state, entries, attempts, hooks = visits.state, visits.state.entries, visits.state.attempts, visits.hooks
	local project = RosterActions.projecting(ports, visits)
	local select = Selecting.create(ports, visits, SELECTION_REASONS)
	local departure = Departure.create(ports, visits, boundPlaceIds)
	local delete = RosterActions.deleting(ports, visits, DELETION_REASONS)
	local subscriptions: { Subscription } = {}
	local disposed = false
	local unregister: (() -> boolean)? = nil
	local terminal: string? = nil
	local releaseProjection: (() -> ())? = nil

	local function enter(player: P)
		if state.closed or attempts[player] or visits.identity(player) == nil or not visits.present(player) then
			return
		end
		local prior = entries[player]
		if prior ~= nil then
			if visits.cleanup(prior) ~= "released" then
				return
			end
			entries[player] = nil
		end
		attempts[player] = 0
		visits.hook("visitStarted", hooks.visitStarted, player)
		ports.players.mark(player, "awaiting_selection")
		local direct = hooks.direct
		if direct == nil then
			return
		end
		direct(player, {
			projection = function(request: unknown): unknown
				return project(true, player, request)
			end,
			selection = function(request: unknown): boolean
				select(true, player, request)
				local decoded = wire.decodeSelection(request)
				local entry = entries[player]
				local context = if entry ~= nil then entry.context else nil
				return decoded ~= nil
					and entry ~= nil
					and entry.admitted == true
					and context ~= nil
					and context.characterId == decoded.characterId
					and entry.departureState == "ready"
			end,
			departure = function(request: unknown): boolean
				departure.depart(true, player, request)
				local entry = entries[player]
				return entry ~= nil and entry.departureState == "teleporting"
			end,
			present = function(): boolean
				return visits.visiting(player)
			end,
		})
	end

	local function remove(player: P)
		local entry = entries[player]
		local flight = if entry ~= nil and entry.departureState == "teleporting" then entry.flight else nil
		if flight ~= nil then
			flight.timing("player_removing")
		end
		if attempts[player] then
			visits.hook("visitEnded", hooks.visitEnded, player)
		end
		attempts[player] = nil
		local current = entries[player]
		if current ~= nil then
			visits.cleanup(current)
		end
	end

	local function shutdown(fromClose: boolean): string
		state.closed = true
		local ok = true
		local projectionRelease = releaseProjection
		if projectionRelease ~= nil then
			releaseProjection = nil
			projectionRelease()
		end
		for _, unsubscribe in subscriptions do
			if type(unsubscribe) == "function" then
				unsubscribe()
			else
				unsubscribe:Disconnect()
			end
		end
		table.clear(subscriptions)
		local unregisterClose = unregister
		if not fromClose and unregisterClose then
			ok = unregisterClose() and ok
		end
		unregister = nil
		for _, entry in entries do
			ok = visits.cleanup(entry) == "released" and ok
		end
		if not disposed then
			disposed = true
			ok = ports.dispose() == true and ok
		end
		local final = if ok then "released" else "cleanup_refused"
		terminal = final
		ports.report(final)
		return final
	end

	local wired, wireError = pcall(function()
		releaseProjection = ports.serve.projection(project)
		table.insert(subscriptions, ports.serve.selection(select))
		table.insert(subscriptions, ports.serve.departure(departure.depart))
		local serveCreation = ports.serve.creation
		if creation ~= nil and serveCreation ~= nil then
			local create = RosterActions.creating(ports, creation, visits, CREATION_REASONS)
			table.insert(subscriptions, serveCreation(create))
		end
		table.insert(subscriptions, ports.serve.deletion(delete))
		table.insert(subscriptions, ports.teleport.connectFailed(departure.teleportFailed))
		table.insert(subscriptions, ports.players.connectRemoving(remove))
		table.insert(subscriptions, ports.players.connectAdded(enter))
	end)
	if not wired then
		shutdown(false)
		error(wireError, 0)
	end
	unregister = ports.registerClose(function()
		shutdown(true)
	end)
	for _, current in ports.players.getPlayers() do
		enter(current)
	end
	ports.report("started")
	return table.freeze({
		phase = "started",
		stop = function(): string
			return if terminal == "released" then terminal else shutdown(false)
		end,
	})
end

local api: API = {
	start = start,
	refusal = refusal,
	SELECTION_REASONS = SELECTION_REASONS,
	CREATION_REASONS = CREATION_REASONS,
	DELETION_REASONS = DELETION_REASONS,
}

return table.freeze(api)
