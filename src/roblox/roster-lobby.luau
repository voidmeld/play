--!strict

local Codec = require("../kernel/codec")
local RosterKernel = require("../core/identity/roster")
local Routing = require("../core/identity/routing")
local Value = require("../kernel/value")

type Raw = Value.Raw

export type Disconnectable = { Disconnect: (Disconnectable) -> () }
export type Subscription = (() -> ()) | Disconnectable
export type Context = {
	read userId: number,
	read characterId: string,
	read key: string,
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}
export type Lease = {
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read revision: number,
}
export type Card = RosterKernel.CharacterIdentity
export type Roster = RosterKernel.Roster
export type Selected = { read characterId: string, read realmId: string, read level: number }
export type Choice = {
	read realmId: string,
	read peopleId: string,
	read classId: string,
	read appearancePresetId: string,
}
export type Carrier = {
	read userId: number,
	read characterId: string,
	read routeId: string,
	read fence: number,
	read destinationPlaceId: number,
	read expiresAtUnix: number,
}
export type Receipt = { read userId: number, read characterId: string, read profileVersion: number }
export type Boundary = {
	read stage: string,
	read source: string,
	read outcome: string,
	read requestId: string,
	read actor: string,
}
export type Outcome = { read phase: string, read reason: string?, read stop: (() -> string)? }
export type Loaded<A> = { read ok: boolean, read value: A?, read reason: string? }
export type Released = { read ok: boolean }
export type Invalid = { read reason: string, read field: string? }
export type Admitted = {
	read ok: boolean,
	read reason: string?,
	read lease: Lease?,
	read context: Context?,
	read releaseReason: string?,
	read profileInvalid: Invalid?,
}
export type AdmissionRequest<A> = {
	read userId: number,
	read characterId: string,
	read sessionId: string,
	read acquisitionId: string,
	read account: A,
}
export type ProjectionRequest = { read requestId: string }
export type SelectionRequest = { read requestId: string, read characterId: string, read accountRevision: number }
export type DepartureRequest = { read requestId: string, read destinationId: string }
export type CreationRequest = Choice & { read requestId: string, read displayName: string }
export type DeletionRequest = { read requestId: string, read kind: string, read characterId: string? }
export type Handler<P> = (boolean, P, unknown) -> ()
export type Channels = {
	read projection: (unknown) -> unknown,
	read selection: (unknown) -> boolean,
	read departure: (unknown) -> boolean,
	read present: () -> boolean,
}
export type Players<P> = {
	read userId: (P) -> number?,
	read present: (P) -> boolean,
	read getPlayers: () -> { P },
	read connectAdded: ((P) -> ()) -> Subscription,
	read connectRemoving: ((P) -> ()) -> Subscription,
	read mark: (P, string) -> (),
}
export type Accounts<A> = {
	read load: (number) -> Loaded<A>,
	read validate: (unknown) -> Roster,
	read acknowledgeRetirement: ((A) -> (A?, string?))?,
	read releaseLease: (number, string, string, string, number) -> Released,
	read accountLimit: number,
	read realmLimit: number,
}
export type Selection<A> = {
	read initial: () -> unknown,
	read load: (unknown, A, number) -> unknown,
	read select: (unknown, A, number, unknown) -> unknown,
	read revalidate: (unknown, A, number, unknown) -> Selected?,
}
export type Admission<A> = {
	read admit: (AdmissionRequest<A>, ((string) -> ())?) -> Admitted,
	read leaseHeldSeconds: (string) -> number?,
}
export type Profiles = {
	read load: (Context) -> unknown,
	read current: (Context) -> unknown,
	read unload: (Context) -> boolean,
	read project: (unknown, number, string) -> unknown,
	read lockedByAnotherSession: (unknown) -> boolean,
}
export type Sessions<P> = {
	read bind: (P, Context) -> (boolean, string?),
	read release: (P, Context?) -> boolean,
	read current: (P) -> Context?,
}
export type Wire = {
	read decodeProjection: (unknown) -> ProjectionRequest?,
	read projected: (string, unknown, number, unknown) -> unknown,
	read projectionRefused: (string, string) -> unknown,
	read decodeSelection: (unknown) -> SelectionRequest?,
	read selectionAccepted: (string, string, number, number, unknown) -> unknown,
	read selectionRefused: (string, string, number?) -> unknown,
	read decodeDeparture: (unknown) -> DepartureRequest?,
	read departureAccepted: (string, string) -> unknown,
	read departureRefused: (string, string) -> unknown,
}
export type Creation<P> = {
	read decode: (unknown) -> CreationRequest?,
	read choose: (CreationRequest) -> (Choice?, string?),
	read submit: (number, unknown) -> unknown,
	read accepted: (string, string, unknown, number) -> unknown,
	read refused: (string, string) -> unknown,
	read paused: (() -> boolean)?,
	read created: ((P, Choice) -> ())?,
}
export type Deletion = {
	read decode: (unknown) -> DeletionRequest?,
	read recent: (number) -> { unknown }?,
	read delete: (number, string) -> unknown,
	read restore: (number, string) -> unknown,
	read published: (string, unknown, { unknown }, number) -> unknown,
	read refused: (string, string) -> unknown,
}
export type Destinations = {
	read choose: (Selected, Card?, unknown, string) -> string?,
	read resolve: (Selected, Card?, string) -> unknown,
}
export type Party = { read partyId: string, read members: { number } }
export type Reservation = {
	read applies: (string) -> boolean,
	read party: ((number) -> Party?)?,
	read reserve: (unknown) -> unknown,
	read cancel: (Carrier) -> unknown,
	read matchmakingType: string?,
}
export type Teleport<P, O> = {
	read createOptions: () -> (O, (() -> ())?),
	read carry: (O, Carrier, string?) -> (),
	read carried: (O) -> unknown,
	read teleport: (number, P, O) -> unknown,
	read connectFailed: ((P, number, O) -> ()) -> Subscription,
}
export type Serve<P> = {
	read projection: ((boolean, P, unknown) -> unknown) -> () -> (),
	read selection: (Handler<P>) -> Subscription,
	read departure: (Handler<P>) -> Subscription,
	read creation: ((Handler<P>) -> Subscription)?,
	read deletion: (Handler<P>) -> Subscription,
}
export type Send<P> = {
	read selection: (P, unknown) -> (),
	read departure: (P, unknown) -> (),
	read creation: ((P, unknown) -> ())?,
	read deletion: (P, unknown) -> (),
}
export type Hooks<P> = {
	read visitStarted: ((P) -> ())?,
	read visitEnded: ((P) -> ())?,
	read direct: ((P, Channels) -> ())?,
	read boundary: ((P, Boundary) -> ())?,
	read refusal: ((number, string, string?) -> ())?,
	read departed: ((boolean) -> ())?,
	read timing: ((string, number) -> (string) -> ())?,
	read log: ((string) -> ())?,
}
export type Ports<P, A, O> = {
	read players: Players<P>,
	read accounts: Accounts<A>,
	read selection: Selection<A>,
	read admission: Admission<A>,
	read profiles: Profiles,
	read sessions: Sessions<P>,
	read receipt: (P, Receipt?) -> boolean,
	read profileVersion: number,
	read wire: Wire,
	read creation: Creation<P>?,
	read deletion: Deletion,
	read destinations: Destinations,
	read routing: Routing.API,
	read policy: Routing.Policy,
	read handoff: (unknown) -> Carrier?,
	read reservation: Reservation?,
	read travelPaused: (() -> boolean)?,
	read teleport: Teleport<P, O>,
	read serve: Serve<P>,
	read send: Send<P>,
	read hooks: Hooks<P>?,
	read sessionId: string,
	read operationId: (number, number) -> string,
	read clock: () -> number,
	read registerClose: (() -> ()) -> () -> boolean,
	read dispose: () -> boolean,
	read report: (string) -> unknown,
}
export type EntryStatus = {
	read userId: number,
	read cancelled: boolean?,
	read departureState: string?,
	read admitted: boolean?,
	read token: string?,
	read creating: boolean?,
}
export type Snapshot = {
	read userId: number?,
	read present: boolean?,
	read allowed: boolean?,
	read entry: EntryStatus?,
}
export type API = {
	read start: <P, A, O>(Ports<P, A, O>) -> Outcome,
	read refusal: (Snapshot) -> string?,
	read SELECTION_REASONS: { [string]: string },
	read CREATION_REASONS: { [string]: string },
	read DELETION_REASONS: { [string]: string },
}

type Owned = { receipt: boolean, session: boolean, profile: boolean, lease: boolean }
type Entry<P> = {
	player: P,
	userId: number,
	state: unknown,
	cancelled: boolean,
	clearing: boolean?,
	faulted: boolean?,
	admitted: boolean,
	creating: boolean,
	owned: Owned,
	selectionAtUnix: number,
	departureAttempts: number,
	departureState: string?,
	token: string?,
	recovered: boolean?,
	requestId: string?,
	carrier: Carrier?,
	departureTiming: ((string) -> ())?,
	route: Routing.Route?,
	reservedCarrier: Carrier?,
	lease: Lease?,
	context: Context?,
	published: unknown,
}

local UNBOUND_SESSION: Routing.Session =
	table.freeze({ sessionId = "unbound", acquisitionId = "unbound", leaseRevision = 1 })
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

local function outcome(phase: string, reason: string?): Outcome
	return table.freeze({ phase = phase, reason = reason })
end

local function phaseOf(state: unknown): unknown
	local raw = Value.raw(state)
	return if raw == nil then nil else raw.phase
end

local function field(value: unknown, key: string): unknown
	local raw = Value.raw(value)
	return if raw == nil then nil else raw[key]
end

local function text(value: unknown): string?
	return if type(value) == "string" then value else nil
end

local function refusal(snapshot: Snapshot): string?
	if snapshot.userId == nil then
		return "selection_no_identity"
	end
	if snapshot.present ~= true then
		return "selection_not_present"
	end
	if snapshot.allowed ~= true then
		return "selection_rate_limited"
	end
	local entry = snapshot.entry
	if entry == nil then
		return "selection_no_entry"
	end
	if entry.userId ~= snapshot.userId then
		return "selection_identity_mismatch"
	end
	if entry.cancelled then
		return "selection_cancelled"
	end
	if entry.departureState == "teleporting" or entry.departureState == "releasing" then
		return "selection_departure_pending"
	end
	if entry.admitted then
		return "selection_already_admitted"
	end
	if entry.token ~= nil then
		return "selection_request_pending"
	end
	if entry.creating then
		return "selection_creation_open"
	end
	return nil
end

local function sessionOf(context: Context): Routing.Session
	return {
		sessionId = context.sessionId,
		acquisitionId = context.acquisitionId,
		leaseRevision = context.leaseRevision,
	}
end

local function start<P, A, O>(ports: Ports<P, A, O>): Outcome
	type Lobby = Entry<P>
	local hooks: Hooks<P> = ports.hooks or {}
	local policy = ports.policy
	local boundPlaceIds: { [number]: boolean } = {}
	for _, placeId in ports.routing.boundPlaceIds(policy) do
		boundPlaceIds[placeId] = true
	end
	if next(boundPlaceIds) == nil then
		return outcome("startup_refused", "routing")
	end
	local creation, deletion, wire, send = ports.creation, ports.deletion, ports.wire, ports.send
	local entries: { [P]: Lobby } = {}
	local visitAttempts: { [P]: number } = {}
	local resuming: { [P]: boolean } = {}
	local subscriptions: { Subscription } = {}
	local closed, disposed, serial = false, false, 0
	local unregister: (() -> boolean)? = nil
	local terminal: string? = nil
	local releaseProjection: (() -> ())? = nil

	local function log(message: string)
		local sink = hooks.log
		if sink ~= nil then
			pcall(sink, message)
		end
	end

	local function warnRefusal(reason: string, userId: number?, requestId: string?)
		log(("roster lobby refused: %s userId=%s requestId=%s"):format(reason, tostring(userId), tostring(requestId)))
	end

	local function phaseTimer(requestId: string, attempt: number): (string) -> ()
		local timing = hooks.timing
		if timing == nil then
			return function(_phase: string) end
		end
		local called, timer = pcall(timing, requestId, attempt)
		if not called or type(timer) ~= "function" then
			return function(_phase: string) end
		end
		return function(phase: string)
			pcall(timer, phase)
		end
	end

	local function hook(name: string, callback: (() -> ())?)
		if callback ~= nil then
			local ok, failure = pcall(callback)
			if not ok then
				ports.report("roster lobby hook failed: " .. name .. ": " .. tostring(failure))
			end
		end
	end

	local function present(player: P): boolean
		return ports.players.present(player) == true
	end

	local function identity(player: P): number?
		local userId = ports.players.userId(player)
		return if type(userId) == "number" and userId >= 1 and userId % 1 == 0 then userId else nil
	end

	local function entryBoundary(player: P, stage: string, result: string, requestId: string)
		local boundary = hooks.boundary
		if boundary ~= nil then
			pcall(
				boundary,
				player,
				{ stage = stage, source = "server", outcome = result, requestId = requestId, actor = "server" }
			)
		end
	end

	local function fire(channel: string, deliver: ((P, unknown) -> ())?, player: P, payload: unknown): boolean
		if deliver == nil or payload == nil or closed or not present(player) then
			return false
		end
		local ok, err = pcall(deliver, player, payload)
		if not ok then
			log(
				("roster lobby send failed channel=%s userId=%s error=%s"):format(
					channel,
					tostring(identity(player)),
					tostring(err)
				)
			)
		end
		return ok
	end

	local function mark(player: P, value: string)
		ports.players.mark(player, value)
	end

	local function loadAccount(userId: number, reportFailure: boolean?): (A?, Roster?, string?)
		local loaded = ports.accounts.load(userId)
		local account = loaded.value
		if loaded.ok ~= true or account == nil then
			local reason = loaded.reason or "account_failure_reason_missing"
			if reportFailure ~= false then
				warnRefusal(reason)
			end
			return nil, nil, reason
		end
		local lawful, roster = pcall(ports.accounts.validate, field(account, "roster"))
		if not lawful then
			if reportFailure ~= false then
				warnRefusal(tostring(roster))
			end
			return nil, nil, "roster_invalid"
		end
		return account, roster, nil
	end

	local function readyState(account: A, userId: number): unknown
		local state = ports.selection.load(ports.selection.initial(), account, userId)
		return if phaseOf(state) == "ready" then state else nil
	end

	local function hasRoom(roster: Roster, realmId: string): boolean
		local occupied = 0
		for _, character in roster.characters do
			occupied += if character.realmId == realmId then 1 else 0
		end
		return #roster.characters < ports.accounts.accountLimit and occupied < ports.accounts.realmLimit
	end

	local function release(entry: Lobby, phase: ((string) -> ())?): boolean
		local owned, lease = entry.owned, entry.lease
		if owned.receipt then
			if ports.receipt(entry.player, nil) ~= true then
				return false
			end
			owned.receipt = false
		end
		if owned.session then
			local released = ports.sessions.release(entry.player, entry.context)
			if phase then
				phase("session_release")
			end
			if released ~= true then
				return false
			end
			owned.session = false
		end
		if owned.profile then
			local context = entry.context
			local saved = context ~= nil and ports.profiles.unload(context)
			if phase then
				phase("profile_save_unlock")
			end
			if saved ~= true then
				return false
			end
			owned.profile = false
		end
		if owned.lease then
			if lease == nil then
				return false
			end
			local released = ports.accounts.releaseLease(
				entry.userId,
				lease.characterId,
				lease.sessionId,
				lease.acquisitionId,
				lease.revision
			)
			if phase then
				phase("lease_release")
			end
			if released.ok ~= true then
				return false
			end
			owned.lease = false
		end
		return true
	end

	local function holdsNothing(entry: Lobby): boolean
		local owned = entry.owned
		return owned.receipt == false and owned.session == false and owned.profile == false and owned.lease == false
	end

	local function cleanup(entry: Lobby): string
		entry.cancelled = true
		entry.clearing = true
		local phase = if release(entry) then "released" else "cleanup_refused"
		entry.clearing = nil
		mark(entry.player, phase)
		return phase
	end

	local function recordRefusal(userId: number?, stage: string, detail: string?)
		local record = hooks.refusal
		if record == nil or type(userId) ~= "number" then
			return
		end
		pcall(record, userId, stage, detail)
	end

	local function refuse(player: P, requestId: string, reason: string, detail: string?, retryAfterSeconds: number?)
		warnRefusal(detail or reason, identity(player), requestId)
		recordRefusal(identity(player), "selection_refused:" .. reason, detail)
		local delivered =
			fire("selection", send.selection, player, wire.selectionRefused(requestId, reason, retryAfterSeconds))
		entryBoundary(player, "selection_response", if delivered then reason else "undeliverable", requestId)
	end

	local function refuseCreate(player: P, requestId: string, reason: string, detail: string?)
		warnRefusal(detail or reason)
		recordRefusal(identity(player), "create_refused:" .. reason, detail)
		if creation ~= nil then
			fire("creation", send.creation, player, creation.refused(requestId, reason))
		end
	end

	local function refuseDeletion(player: P, requestId: string, reason: string, detail: string?)
		warnRefusal(detail or reason, identity(player), requestId)
		recordRefusal(identity(player), "deletion_refused:" .. reason, detail)
		fire("deletion", send.deletion, player, deletion.refused(requestId, reason))
	end

	local function refuseDeparture(player: P, requestId: string, reason: string, detail: string?)
		warnRefusal(detail or reason)
		recordRefusal(identity(player), "departure_refused:" .. reason, detail)
		local departed = hooks.departed
		if departed ~= nil and (reason == "released_recoverable" or reason == "handoff_refused") then
			pcall(departed, false)
		end
		local delivered = fire("departure", send.departure, player, wire.departureRefused(requestId, reason))
		entryBoundary(player, "departure_response", if delivered then reason else "undeliverable", requestId)
	end

	local function resetToRoster(entry: Lobby): boolean
		local carrier = entry.reservedCarrier
		local reservation = ports.reservation
		if carrier ~= nil then
			if reservation == nil then
				return false
			end
			local called, result = pcall(reservation.cancel, carrier)
			if not called or field(result, "ok") ~= true then
				return false
			end
			entry.reservedCarrier = nil
		end
		if not holdsNothing(entry) then
			return false
		end
		local account = loadAccount(entry.userId)
		if account == nil then
			return false
		end
		local state = readyState(account, entry.userId)
		if
			state == nil
			or closed
			or entry.cancelled
			or entries[entry.player] ~= entry
			or not visitAttempts[entry.player]
			or not present(entry.player)
		then
			return false
		end
		entry.state = state
		entry.token = nil
		entry.admitted = false
		entry.creating = false
		entry.requestId = nil
		entry.carrier = nil
		entry.departureTiming = nil
		entry.route = nil
		entry.departureState = "awaiting_selection"
		entry.departureAttempts = 0
		entry.recovered = true
		mark(entry.player, "awaiting_selection")
		return true
	end

	local function departureExpired(entry: Lobby): boolean
		local route = entry.route
		return entry.departureState == "teleporting" and route ~= nil and ports.clock() >= route.carrierExpiresAtUnix
	end

	local function rewelcome(entry: Lobby): boolean
		if entry.admitted ~= true then
			return true
		end
		if entry.departureState ~= "ready" and entry.departureState ~= "release_failed" then
			return true
		end
		entry.departureState = "releasing"
		if release(entry) and resetToRoster(entry) then
			return true
		end
		entry.departureState = "release_failed"
		return false
	end

	local function reopen(entry: Lobby): boolean
		if cleanup(entry) ~= "released" then
			return false
		end
		entry.cancelled = false
		if resetToRoster(entry) then
			return true
		end
		entry.cancelled = true
		return false
	end

	local function visiting(player: P): boolean
		return not closed and visitAttempts[player] ~= nil and present(player)
	end

	local function fresh(player: P, userId: number, state: unknown): Lobby
		return {
			player = player,
			userId = userId,
			state = state,
			cancelled = false,
			admitted = false,
			creating = false,
			owned = { receipt = false, session = false, profile = false, lease = false },
			selectionAtUnix = 0,
			departureAttempts = 0,
			published = nil,
		}
	end

	local function projection(rateAllowed: boolean, player: P, payload: unknown): unknown
		local decoded = wire.decodeProjection(payload)
		if decoded == nil then
			return nil
		end
		local function refused(detail: string, cause: string?): unknown
			warnRefusal("projection reason=" .. detail .. " cause=" .. (cause or detail))
			recordRefusal(identity(player), "projection_refused:" .. detail, cause or detail)
			return wire.projectionRefused(decoded.requestId, detail)
		end
		local userId = identity(player)
		if userId == nil or not present(player) or not rateAllowed then
			return refused("projection_unwelcome")
		end
		local loaded, _, accountReason = loadAccount(userId, false)
		if loaded == nil then
			return refused(
				if accountReason == "retirement_incomplete" then "account_retirement_pending" else "account_unavailable",
				accountReason
			)
		end
		local account: A = loaded
		local pending = Value.raw(field(account, "activeCreation"))
		if pending ~= nil and entries[player] == nil and creation ~= nil then
			if resuming[player] or (creation.paused ~= nil and creation.paused()) then
				return refused("selection_unreadable", "creation_in_progress")
			end
			resuming[player] = true
			local resumed = creation.submit(userId, {
				name = pending.displayName,
				realmId = pending.realmId,
				peopleId = pending.peopleId,
				classId = pending.classId,
				appearancePresetId = pending.appearancePresetId,
			})
			resuming[player] = nil
			local reloaded, _, reloadReason = loadAccount(userId, false)
			if reloaded == nil or field(reloaded, "activeCreation") ~= false then
				return refused("selection_unreadable", reloadReason or text(field(resumed, "error")))
			end
			local settled: A = reloaded
			account = settled
		end
		local notice = field(account, "retirementNotice")
		local acknowledge = ports.accounts.acknowledgeRetirement
		if notice ~= nil and acknowledge ~= nil then
			local acknowledged, reason = acknowledge(account)
			if acknowledged == nil then
				return refused("account_retirement_pending", reason)
			end
			local current: A = acknowledged
			account = current
		end
		local state = readyState(account, userId)
		if state == nil then
			return refused("selection_unreadable")
		end
		local encoded = wire.projected(decoded.requestId, field(state, "projection"), userId, notice)
		if encoded == nil then
			return refused("projection_unencodable")
		end
		if closed or not present(player) then
			return refused("projection_unwelcome")
		end
		local prior = entries[player]
		if prior ~= nil and not (prior.cancelled and not prior.admitted and holdsNothing(prior)) then
			prior.published = state
			if prior.token == nil and not prior.admitted and not prior.creating and not prior.cancelled then
				prior.state = state
			end
			return encoded
		end
		local entry = fresh(player, userId, state)
		entry.published = state
		entries[player] = entry
		return encoded
	end

	local function welcome(player: P, rateAllowed: boolean): (Lobby?, string?)
		local userId = identity(player)
		local entry = entries[player]
		if entry ~= nil and entry.userId == userId and rateAllowed and visiting(player) then
			if entry.clearing then
				return nil, "selection_request_pending"
			end
			if entry.cancelled and not reopen(entry) then
				return nil, if entry.clearing then "selection_request_pending" else "profile_still_leaving"
			end
			if departureExpired(entry) then
				resetToRoster(entry)
			end
			if not rewelcome(entry) then
				return nil, "profile_still_leaving"
			end
		end
		local reason = refusal({
			userId = userId,
			present = present(player),
			allowed = rateAllowed,
			entry = entry,
		})
		if reason ~= nil then
			return nil, reason
		end
		return entry, nil
	end

	local function reaccept(player: P, entry: Lobby, requestId: string, decoded: SelectionRequest): boolean
		local context = entry.context
		if
			entry.userId ~= identity(player)
			or not visiting(player)
			or not entry.admitted
			or entry.cancelled
			or entry.faulted
			or entry.departureState ~= "ready"
			or entry.token ~= nil
			or context == nil
			or context.characterId ~= decoded.characterId
			or ports.sessions.current(player) ~= context
		then
			return false
		end
		local revision = field(field(entry.state, "selection"), "accountRevision")
		if type(revision) ~= "number" or revision ~= decoded.accountRevision then
			return false
		end
		local profile = ports.profiles.current(context)
		if field(profile, "userId") ~= entry.userId or field(profile, "characterId") ~= context.characterId then
			return false
		end
		local payload = wire.selectionAccepted(requestId, context.characterId, entry.userId, revision, profile)
		local accepted = payload ~= nil and fire("selection", send.selection, player, payload)
		entryBoundary(player, "selection_response", if accepted then "accepted" else "undeliverable", requestId)
		if accepted then
			entry.selectionAtUnix = ports.clock()
		end
		return accepted
	end

	local function selectCharacter(rateAllowed: boolean, player: P, payload: unknown)
		local decoded = wire.decodeSelection(payload)
		if decoded == nil then
			return
		end
		local requestId, characterId = decoded.requestId, decoded.characterId
		local phase = phaseTimer(requestId, 1)
		local currentEntry = entries[player]
		if rateAllowed and currentEntry ~= nil and reaccept(player, currentEntry, requestId, decoded) then
			phase("selection_reaccepted")
			return
		end
		local welcomed, welcomeReason = welcome(player, rateAllowed)
		phase("selection_welcome")
		if welcomed == nil then
			refuse(player, requestId, welcomeReason or "selection_no_entry", welcomeReason)
			return
		end
		local entry: Lobby = welcomed
		serial += 1
		local token = ports.operationId(entry.userId, serial)
		entry.token = token
		local function live(): boolean
			return not closed
				and not entry.cancelled
				and entries[player] == entry
				and entry.token == token
				and present(player)
		end
		local function held(ok: boolean, detail: string, reason: string?): boolean
			if ok and live() then
				return true
			end
			local recover = live()
			if
				cleanup(entry) == "released"
				and recover
				and not closed
				and visitAttempts[player]
				and present(player)
				and entries[player] == entry
				and entry.token == token
				and holdsNothing(entry)
			then
				entry.cancelled = false
				if not resetToRoster(entry) then
					entry.cancelled = true
				end
			end
			if not ok then
				refuse(player, requestId, reason or "unavailable", detail)
			end
			return false
		end
		local account = loadAccount(entry.userId)
		phase("selection_roster")
		if account == nil then
			entry.token = nil
			refuse(player, requestId, "unavailable", "account_unavailable")
			return
		end
		local intent = {
			kind = "select_character",
			accountRevision = if entry.recovered then field(account, "revision") else decoded.accountRevision,
			characterId = characterId,
		}
		local priorState = entry.state
		local selected = ports.selection.select(entry.state, account, entry.userId, table.freeze(intent))
		if phaseOf(selected) ~= "selected" then
			entry.token = nil
			local detail = text(field(selected, "reason")) or "selection_unreadable"
			refuse(player, requestId, SELECTION_REASONS[detail] or "selection_rejected", detail)
			return
		end
		entry.state = selected
		local admitted = ports.admission.admit({
			userId = entry.userId,
			characterId = characterId,
			sessionId = ports.sessionId,
			acquisitionId = token,
			account = account,
		}, phase)
		phase("character_admission")
		if admitted.ok ~= true and admitted.releaseReason ~= "release_failed" then
			entry.token = nil
			entry.state = priorState
			local admissionDetail = admitted.reason or "admission_refused"
			local invalid = admitted.profileInvalid
			if invalid ~= nil then
				log(
					"roster lobby profile_invalid reason="
						.. invalid.reason
						.. (if invalid.field ~= nil then " field=" .. invalid.field else "")
				)
			end
			if admissionDetail == "lease_held" then
				refuse(
					player,
					requestId,
					"selection_lease_held",
					admissionDetail,
					ports.admission.leaseHeldSeconds(characterId)
				)
				return
			end
			refuse(player, requestId, SELECTION_REASONS[admissionDetail] or "selection_rejected", admissionDetail)
			return
		end
		entry.lease, entry.context, entry.owned.lease = admitted.lease, admitted.context, true
		local context = admitted.context
		if not held(admitted.ok == true and context ~= nil, admitted.reason or "admission_refused") then
			return
		end
		assert(context)
		local loaded, profile = pcall(ports.profiles.load, context)
		phase("profile_load")
		entry.owned.profile = loaded
		if
			not held(
				loaded,
				"profile_unavailable: " .. tostring(profile),
				if not loaded and ports.profiles.lockedByAnotherSession(profile) then "profile_still_leaving" else nil
			)
		then
			return
		end
		local bound, bindReason = ports.sessions.bind(player, context)
		phase("session_bind")
		entry.owned.session = bound == true
		if not held(bound == true, bindReason or "session_unavailable") then
			return
		end
		local receipt = { userId = entry.userId, characterId = characterId, profileVersion = ports.profileVersion }
		entry.owned.receipt = ports.receipt(player, table.freeze(receipt)) == true
		if not held(entry.owned.receipt, "receipt_unavailable") then
			return
		end
		mark(player, "admitted")
		local currentProfile = ports.profiles.current(context)
		local revision = field(field(selected, "selection"), "accountRevision")
		local acceptedPayload = if live()
				and ports.sessions.current(player) == context
				and field(currentProfile, "userId") == entry.userId
				and field(currentProfile, "characterId") == characterId
				and type(revision) == "number"
			then wire.selectionAccepted(requestId, characterId, entry.userId, revision, currentProfile)
			else nil
		if not held(acceptedPayload ~= nil, "equipment_snapshot_unavailable") then
			return
		end
		local accepted = fire("selection", send.selection, player, acceptedPayload)
		entryBoundary(player, "selection_response", if accepted then "accepted" else "undeliverable", requestId)
		if not held(accepted, "acceptance_undeliverable") then
			return
		end
		phase("selection_accepted")
		entry.admitted = true
		entry.faulted = nil
		entry.recovered = nil
		entry.departureState = "ready"
		entry.selectionAtUnix = ports.clock()
		entry.token = nil
	end

	local function createCharacter(rateAllowed: boolean, player: P, payload: unknown)
		if creation == nil then
			return
		end
		local decoded = creation.decode(payload)
		if decoded == nil then
			return
		end
		local requestId = decoded.requestId
		if creation.paused ~= nil and creation.paused() then
			refuseCreate(player, requestId, "unavailable", "creation_paused")
			return
		end
		local welcomed = welcome(player, rateAllowed)
		if welcomed == nil then
			refuseCreate(player, requestId, "unavailable", "creation_unwelcome")
			return
		end
		local entry: Lobby = welcomed
		entry.creating = true
		local function live(): boolean
			return not closed
				and not entry.cancelled
				and not entry.admitted
				and entries[player] == entry
				and present(player)
		end
		local function settle(reason: string?, detail: string?)
			entry.creating = false
			if reason ~= nil then
				refuseCreate(player, requestId, reason, detail)
			end
		end
		local choice, choiceReason = creation.choose(decoded)
		if choice == nil then
			settle(choiceReason or "create_refused")
			return
		end
		local account, roster = loadAccount(entry.userId)
		if account == nil or roster == nil or not hasRoom(roster, choice.realmId) then
			settle(
				if account == nil then "unavailable" else "roster_full",
				if account == nil then "account_unavailable" else nil
			)
			return
		end
		if not live() then
			settle(nil)
			return
		end
		local submitted = creation.submit(entry.userId, {
			name = decoded.displayName,
			realmId = choice.realmId,
			peopleId = choice.peopleId,
			classId = choice.classId,
			appearancePresetId = choice.appearancePresetId,
		})
		local characterId = text(field(field(submitted, "selection"), "characterId"))
		if field(submitted, "ok") ~= true or characterId == nil then
			local failure = text(field(submitted, "error"))
			settle(if failure ~= nil then CREATION_REASONS[failure] or "create_refused" else "create_refused", failure)
			return
		end
		local created = creation.created
		if created ~= nil then
			hook("created", function()
				created(player, choice)
			end)
		end
		local reloaded = loadAccount(entry.userId)
		local state = if reloaded ~= nil then readyState(reloaded, entry.userId) else nil
		local encoded = if state ~= nil
			then creation.accepted(requestId, characterId, field(state, "projection"), entry.userId)
			else nil
		if encoded == nil then
			settle("unavailable", if reloaded == nil then "reload_unavailable" else "projection_unencodable")
			return
		end
		entry.state = state
		settle(nil)
		if live() then
			fire("creation", send.creation, player, encoded)
		end
	end

	local function publishRoster(player: P, entry: Lobby, requestId: string, refresh: boolean?): boolean
		local state: unknown = nil
		if refresh == false and entry.published ~= nil and phaseOf(entry.published) == "ready" then
			state = entry.published
		else
			local account = loadAccount(entry.userId)
			state = if account ~= nil then readyState(account, entry.userId) else nil
		end
		local rows = deletion.recent(entry.userId)
		local encoded = if state ~= nil and rows ~= nil
			then deletion.published(requestId, field(state, "projection"), rows, entry.userId)
			else nil
		if encoded == nil then
			return false
		end
		entry.published = state
		if refresh ~= false then
			entry.state = state
		end
		return fire("deletion", send.deletion, player, encoded)
	end

	local function deleteCharacter(rateAllowed: boolean, player: P, payload: unknown)
		local decoded = deletion.decode(payload)
		if decoded == nil then
			return
		end
		local requestId = decoded.requestId
		local listing = decoded.kind == "list"
		local userId = identity(player)
		local current = entries[player]
		if
			userId == nil
			or not present(player)
			or not rateAllowed
			or current == nil
			or current.userId ~= userId
			or current.cancelled
			or current.creating
			or (current.token ~= nil and not listing)
			or (current.admitted and current.departureState ~= "ready")
		then
			refuseDeletion(player, requestId, "unavailable", "deletion_unwelcome")
			return
		end
		local entry: Lobby = current
		if listing then
			if not publishRoster(player, entry, requestId, false) then
				refuseDeletion(player, requestId, "unavailable", "publication_unavailable")
			end
			return
		end
		local characterId = decoded.characterId
		local removing = decoded.kind == "delete"
		if characterId == nil or (not removing and decoded.kind ~= "restore") then
			refuseDeletion(player, requestId, "invalid_request")
			return
		end
		if removing then
			local _, roster = loadAccount(userId)
			if roster == nil then
				refuseDeletion(player, requestId, "unavailable", "account_unavailable")
				return
			end
			local owned = false
			for _, character in roster.characters do
				if character.characterId == characterId then
					owned = true
					break
				end
			end
			if not owned then
				refuseDeletion(player, requestId, "character_unowned")
				return
			end
		end
		if entry.admitted then
			if cleanup(entry) ~= "released" then
				refuseDeletion(player, requestId, "unavailable", "cleanup_refused")
				return
			end
			entry = fresh(player, userId, entry.state)
			entries[player] = entry
			mark(player, "awaiting_selection")
		end
		serial += 1
		local token = ports.operationId(userId, serial)
		entry.token = token
		local result = if removing then deletion.delete(userId, characterId) else deletion.restore(userId, characterId)
		if entries[player] ~= entry or entry.token ~= token then
			return
		end
		entry.token = nil
		if field(result, "ok") ~= true then
			local detail = text(field(result, "error")) or "authority_callback_failed"
			refuseDeletion(
				player,
				requestId,
				DELETION_REASONS[detail] or (if removing then "delete_refused" else "restore_refused"),
				detail
			)
			return
		end
		if not publishRoster(player, entry, requestId) then
			refuseDeletion(player, requestId, "unavailable", "publication_unavailable")
		end
	end

	local function classified(entry: Lobby, requestId: string): string
		local refused = ports.routing.refuse(policy, requestId, "handoff_refused", entry.departureAttempts).refusal
		return if refused ~= nil then refused.reason else "handoff_refused"
	end

	local function recoverable(entry: Lobby, requestId: string, detail: string?)
		entry.departureState = "recovering"
		if not resetToRoster(entry) then
			entry.departureState = "release_failed"
			if entries[entry.player] == entry and present(entry.player) then
				refuseDeparture(entry.player, requestId, "handoff_refused", detail or "recovery_failed")
			end
			return
		end
		refuseDeparture(entry.player, requestId, "released_recoverable")
	end

	local function depart(rateAllowed: boolean, player: P, payload: unknown)
		local decoded = wire.decodeDeparture(payload)
		if decoded == nil then
			return
		end
		local requestId, destinationId = decoded.requestId, decoded.destinationId
		local userId = identity(player)
		local current = entries[player]
		local attempts = visitAttempts[player]
		if
			userId == nil
			or not present(player)
			or not rateAllowed
			or current == nil
			or current.userId ~= userId
			or attempts == nil
			or not current.admitted
			or current.cancelled
			or current.departureState ~= "ready"
			or current.context == nil
		then
			local cause = if userId == nil or not present(player)
				then "not_present"
				elseif not rateAllowed then "rate_limited"
				elseif current == nil or current.userId ~= userId or attempts == nil then "no_entry"
				elseif current.cancelled then "cancelled"
				elseif not current.admitted then "not_admitted"
				else current.departureState or "no_departure_state"
			refuseDeparture(player, requestId, "departure_refused", "departure_unwelcome:" .. cause)
			return
		end
		local entry: Lobby = current
		local context: Context = assert(current.context)
		if ports.travelPaused ~= nil and ports.travelPaused() then
			refuseDeparture(player, requestId, "travel_paused")
			return
		end
		entry.departureAttempts += 1
		visitAttempts[player] = attempts + 1
		local phase = phaseTimer(requestId, attempts + 1)
		phase("departure_received")
		entry.departureState = "inflight"
		local issuedAtUnix = ports.clock()
		local function liveFault(): string?
			if closed then
				return "server_closed"
			elseif entry.cancelled then
				return "entry_cancelled"
			elseif not entry.admitted then
				return "entry_not_admitted"
			elseif entry.departureState ~= "inflight" then
				return "departure_state_changed"
			elseif not present(player) then
				return "player_absent"
			end
			return nil
		end
		local function live(): boolean
			return liveFault() == nil
		end
		local function refuseWith(reason: string)
			local deliverable = live()
			if entry.departureState == "inflight" then
				entry.departureState = "ready"
			end
			entry.faulted = true
			if deliverable then
				refuseDeparture(player, requestId, reason)
			end
		end
		local function ready(ok: boolean, detail: string): boolean
			if ok and live() then
				return true
			end
			if not ok then
				warnRefusal(detail)
			else
				warnRefusal("departure_abandoned:" .. (liveFault() or "unknown"))
			end
			refuseWith(classified(entry, requestId))
			return false
		end
		local account, roster = loadAccount(entry.userId)
		phase("departure_roster")
		local profile = if account ~= nil then ports.profiles.current(context) else nil
		local projected = if profile ~= nil
			then ports.profiles.project(profile, entry.userId, context.characterId)
			else nil
		local selectedCandidate = if account ~= nil and projected ~= nil
			then ports.selection.revalidate(entry.state, account, entry.userId, projected)
			else nil
		local detail = if account == nil
			then "account_unavailable"
			elseif projected == nil then "profile_unavailable"
			else "selection_stale"
		if not ready(selectedCandidate ~= nil, detail) then
			return
		end
		local selected: Selected = assert(selectedCandidate)
		local heldSession = ports.sessions.current(player)
		local selectedCard: Card? = nil
		for _, card in if roster ~= nil then roster.characters else {} do
			if card.characterId == selected.characterId then
				selectedCard = card
				break
			end
		end
		local resolvedDestinationId = ports.destinations.choose(selected, selectedCard, profile, destinationId)
		if not ready(resolvedDestinationId ~= nil, "destination_unavailable") then
			return
		end
		destinationId = assert(resolvedDestinationId)
		local decision = ports.routing.decide(policy, {
			channel = policy.binding.channel,
			universeId = policy.binding.universeId,
			sourcePlaceId = policy.binding.sourcePlaceId,
			requestId = requestId,
			destinationId = destinationId,
			character = { characterId = selected.characterId, realmId = selected.realmId, level = selected.level },
			requestSession = if heldSession ~= nil then sessionOf(heldSession) else UNBOUND_SESSION,
			heldSession = sessionOf(context),
			selectionAtUnix = entry.selectionAtUnix,
			issuedAtUnix = issuedAtUnix,
			nowUnix = ports.clock(),
			attempt = entry.departureAttempts,
			resolution = ports.destinations.resolve(selected, selectedCard, destinationId),
		})
		if not live() then
			return
		end
		local route = decision.route
		if decision.outcome ~= "routed" or route == nil then
			local refused = decision.refusal
			refuseWith(if refused ~= nil then refused.reason else "handoff_refused")
			return
		end
		local routed = route.destinationId == destinationId
			and route.characterId == context.characterId
			and boundPlaceIds[route.destinationPlaceId] == true
		if not ready(routed, "route_mismatch") then
			return
		end
		local issuedCarrier = ports.handoff({
			userId = entry.userId,
			characterId = context.characterId,
			destinationId = route.destinationId,
			sourceUniverseId = route.universeId,
			sourcePlaceId = route.sourcePlaceId,
			destinationPlaceId = route.destinationPlaceId,
			routeId = string.format("%d:%d:%d", entry.userId, route.issuedAtUnix, route.attempt),
			issuedAtUnix = route.issuedAtUnix,
			expiresAtUnix = route.carrierExpiresAtUnix,
			fence = context.leaseRevision,
		})
		phase("route_carrier")
		if not ready(issuedCarrier ~= nil, "carrier_unissued") then
			return
		end
		local carrier: Carrier = assert(issuedCarrier)
		local accessCode: string? = nil
		local reservation = ports.reservation
		if reservation ~= nil and reservation.applies(route.destinationId) then
			local partyFor = reservation.party
			local partyCalled, party = false, nil
			if partyFor ~= nil then
				partyCalled, party = pcall(partyFor, entry.userId)
			end
			if not ready(partyCalled and party ~= nil, "party_unavailable") then
				return
			end
			phase("regional_party")
			local reserved, result = pcall(reservation.reserve, {
				userId = carrier.userId,
				characterId = carrier.characterId,
				routeId = carrier.routeId,
				fence = carrier.fence,
				matchmakingType = reservation.matchmakingType,
				partyId = if party ~= nil then party.partyId else nil,
				members = if party ~= nil then party.members else nil,
			})
			phase("reserved_server")
			local reservedOk = if reserved then field(result, "ok") else nil
			if reserved and reservedOk == false then
				local reason = field(result, "reason")
				if reason == "already_present" then
					refuseWith("handoff_pending")
					return
				elseif reason == "capacity_unavailable" then
					refuseWith("capacity_unavailable")
					return
				end
			end
			if not ready(reserved and reservedOk == true, "regional_unavailable") then
				return
			end
			accessCode = text(field(result, "accessCode"))
			entry.reservedCarrier = carrier
		end
		local options, disposeOptions = ports.teleport.createOptions()
		ports.teleport.carry(options, carrier, accessCode)
		entry.requestId, entry.carrier, entry.route = requestId, carrier, route
		entry.departureTiming = phase
		entry.departureState = "releasing"
		if not release(entry, phase) then
			if disposeOptions then
				disposeOptions()
			end
			recoverable(entry, requestId, "release_refused")
			return
		end
		if
			closed
			or entry.cancelled
			or not present(player)
			or entries[player] ~= entry
			or ports.clock() >= carrier.expiresAtUnix
		then
			if disposeOptions then
				disposeOptions()
			end
			recoverable(entry, requestId)
			return
		end
		entry.departureState = "teleporting"
		entryBoundary(player, "teleport_init", "started", requestId)
		phase("teleport_call")
		local teleported, failure = pcall(ports.teleport.teleport, route.destinationPlaceId, player, options)
		phase(if teleported then "teleport_returned" else "teleport_threw")
		entryBoundary(player, "teleport_init", if teleported then "returned" else "failed", requestId)
		if disposeOptions then
			disposeOptions()
		end
		if entries[player] ~= entry or entry.carrier ~= carrier or entry.departureState ~= "teleporting" then
			return
		end
		if not teleported then
			warnRefusal(tostring(failure), entry.userId, requestId)
			recoverable(entry, requestId)
			return
		end
		mark(player, "departing")
		local departed = hooks.departed
		if departed ~= nil then
			pcall(departed, true)
		end
		local delivered =
			fire("departure", send.departure, player, wire.departureAccepted(requestId, route.destinationId))
		entryBoundary(player, "departure_response", if delivered then "accepted" else "undeliverable", requestId)
	end

	local function teleportFailed(player: P, placeId: number, options: O)
		local entry = entries[player]
		local requestId = if entry then entry.requestId else nil
		local carrier = if entry then entry.carrier else nil
		if
			entry == nil
			or requestId == nil
			or entry.departureState ~= "teleporting"
			or carrier == nil
			or placeId ~= carrier.destinationPlaceId
		then
			return
		end
		local read, data = pcall(ports.teleport.carried, options)
		if not read or not Codec.equalData(carrier, data) then
			return
		end
		local timing = entry.departureTiming
		if timing then
			timing("teleport_init_failed")
		end
		entryBoundary(player, "teleport_init", "failed", requestId)
		recoverable(entry, requestId)
	end

	local function enter(player: P)
		if closed or visitAttempts[player] or identity(player) == nil or not present(player) then
			return
		end
		local prior = entries[player]
		if prior ~= nil then
			if cleanup(prior) ~= "released" then
				return
			end
			entries[player] = nil
		end
		visitAttempts[player] = 0
		local started = hooks.visitStarted
		if started ~= nil then
			hook("visitStarted", function()
				started(player)
			end)
		end
		mark(player, "awaiting_selection")
		local direct = hooks.direct
		if direct ~= nil then
			direct(player, {
				projection = function(request: unknown): unknown
					return projection(true, player, request)
				end,
				selection = function(request: unknown): boolean
					selectCharacter(true, player, request)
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
					depart(true, player, request)
					local entry = entries[player]
					return entry ~= nil and entry.departureState == "teleporting"
				end,
				present = function(): boolean
					return not closed and visitAttempts[player] ~= nil and present(player)
				end,
			})
		end
	end

	local function remove(player: P)
		local entry = entries[player]
		local timing = if entry ~= nil and entry.departureState == "teleporting" then entry.departureTiming else nil
		if timing then
			timing("player_removing")
		end
		if visitAttempts[player] then
			local ended = hooks.visitEnded
			if ended ~= nil then
				hook("visitEnded", function()
					ended(player)
				end)
			end
		end
		visitAttempts[player] = nil
		local current = entries[player]
		if current ~= nil then
			cleanup(current)
		end
	end

	local function shutdown(fromClose: boolean): string
		closed = true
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
			local unregistered = unregisterClose()
			ok = unregistered and ok
		end
		unregister = nil
		for _, entry in entries do
			ok = cleanup(entry) == "released" and ok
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
		releaseProjection = ports.serve.projection(projection)
		table.insert(subscriptions, ports.serve.selection(selectCharacter))
		table.insert(subscriptions, ports.serve.departure(depart))
		local serveCreation = ports.serve.creation
		if creation ~= nil and serveCreation ~= nil then
			table.insert(subscriptions, serveCreation(createCharacter))
		end
		table.insert(subscriptions, ports.serve.deletion(deleteCharacter))
		table.insert(subscriptions, ports.teleport.connectFailed(teleportFailed))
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
