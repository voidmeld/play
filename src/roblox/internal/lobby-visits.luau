--!strict

local Admission = require("./admission-types")
local Roster = require("../../core/identity/roster")
local Routing = require("../../core/identity/routing")
local Types = require("./lobby-types")
local Value = require("../../kernel/value")

type Phase = (string) -> ()
type Deliver<P> = ((P, unknown) -> ())?
export type Flight = { requestId: string, carrier: Types.Carrier, route: Routing.Route, timing: Phase }
export type Entry<P> = {
	player: P,
	userId: number,
	state: unknown,
	published: unknown,
	cancelled: boolean,
	clearing: boolean?,
	faulted: boolean?,
	recovered: boolean?,
	admitted: boolean,
	creating: boolean,
	owned: { receipt: boolean, session: boolean, profile: boolean, lease: boolean },
	selectionAtUnix: number,
	departureAttempts: number,
	departureState: string?,
	token: string?,
	flight: Flight?,
	reservedCarrier: Types.Carrier?,
	lease: Types.Lease?,
	context: Admission.Context?,
}
export type State<P> = { entries: { [P]: Entry<P> }, attempts: { [P]: number }, closed: boolean, serial: number }
export type Visits<P, A> = {
	read state: State<P>,
	read hooks: Types.Hooks<P>,
	read warn: (string, number?, string?) -> (),
	read phaseTimer: (string, number) -> Phase,
	read present: (P) -> boolean,
	read identity: (P) -> number?,
	read boundary: (P, string, string, string) -> (),
	read fire: (string, Deliver<P>, P, unknown) -> boolean,
	read respond: (string, Deliver<P>, P, unknown, string, string) -> boolean,
	read record: (P, string, string, string?) -> (),
	read refused: (P, string, string, string?, string?) -> (),
	read hook: <Args...>(string, ((Args...) -> ())?, Args...) -> (),
	read loadAccount: (number, boolean?) -> (A?, Roster.Roster?, string?),
	read readyState: (A, number) -> unknown,
	read claim: (Entry<P>) -> string,
	read release: (Entry<P>, Phase) -> boolean,
	read holdsNothing: (Entry<P>) -> boolean,
	read cleanup: (Entry<P>) -> string,
	read visiting: (P) -> boolean,
	read lively: (Entry<P>) -> boolean,
	read resetToRoster: (Entry<P>) -> boolean,
	read revive: (Entry<P>) -> boolean,
	read welcome: (P, boolean) -> (Entry<P>?, string),
}

local function quietly<Args...>(callback: ((Args...) -> ())?, ...: Args...)
	if callback ~= nil then
		pcall(callback, ...)
	end
end

local function ignorePhase(_phase: string) end

local function field(value: unknown, key: string): unknown
	local raw = Value.raw(value)
	return if raw == nil then nil else raw[key]
end

local function text(value: unknown): string?
	return if type(value) == "string" then value else nil
end

local function create<P, A, O>(ports: Types.Ports<P, A, O>, refusal: (Types.Snapshot) -> string?): Visits<P, A>
	local players = ports.players
	local hooks: Types.Hooks<P> = ports.hooks or {}
	local entries: { [P]: Entry<P> } = {}
	local attempts: { [P]: number } = {}
	local state: State<P> = { entries = entries, attempts = attempts, closed = false, serial = 0 }

	local function log(message: string)
		quietly(hooks.log, message)
	end

	local function warn(reason: string, userId: number?, requestId: string?)
		log(("roster lobby refused: %s userId=%s requestId=%s"):format(reason, tostring(userId), tostring(requestId)))
	end

	local function present(player: P): boolean
		return players.present(player) == true
	end

	local function identity(player: P): number?
		local userId = players.userId(player)
		return if type(userId) == "number" and userId >= 1 and userId % 1 == 0 then userId else nil
	end

	local function boundary(player: P, stage: string, outcome: string, requestId: string)
		local crossed = { stage = stage, source = "server", outcome = outcome, requestId = requestId, actor = "server" }
		quietly(hooks.boundary, player, crossed)
	end

	local function fire(channel: string, deliver: Deliver<P>, player: P, payload: unknown): boolean
		if deliver == nil or payload == nil or state.closed or not present(player) then
			return false
		end
		local ok, err = pcall(deliver, player, payload)
		if not ok then
			local userId = tostring(identity(player))
			log(("roster lobby send failed channel=%s userId=%s error=%s"):format(channel, userId, tostring(err)))
		end
		return ok
	end

	local function record(player: P, stage: string, reason: string, detail: string?)
		local userId = identity(player)
		if userId ~= nil then
			quietly(hooks.refusal, userId, stage .. "_refused:" .. reason, detail)
		end
	end

	local function loadAccount(userId: number, reportFailure: boolean?): (A?, Roster.Roster?, string?)
		local loaded = ports.accounts.load(userId)
		local account = loaded.value
		if loaded.ok ~= true or account == nil then
			local reason = loaded.reason or "account_failure_reason_missing"
			if reportFailure ~= false then
				warn(reason)
			end
			return nil, nil, reason
		end
		local lawful, roster = pcall(ports.accounts.validate, field(account, "roster"))
		if not lawful then
			if reportFailure ~= false then
				warn(tostring(roster))
			end
			return nil, nil, "roster_invalid"
		end
		return account, roster, nil
	end

	local function readyState(account: A, userId: number): unknown
		local loaded = ports.selection.load(ports.selection.initial(), account, userId)
		return if field(loaded, "phase") == "ready" then loaded else nil
	end

	local function holdsNothing(entry: Entry<P>): boolean
		local owned = entry.owned
		return not (owned.receipt or owned.session or owned.profile or owned.lease)
	end

	local function release(entry: Entry<P>, phase: Phase): boolean
		local owned, lease = entry.owned, entry.lease
		if owned.receipt then
			owned.receipt = ports.receipt(entry.player, nil) ~= true
		end
		if owned.session and not owned.receipt then
			local released = ports.sessions.release(entry.player, entry.context)
			phase("session_release")
			owned.session = released ~= true
		end
		if owned.profile and not (owned.receipt or owned.session) then
			local context = entry.context
			local saved = context ~= nil and ports.profiles.unload(context)
			phase("profile_save_unlock")
			owned.profile = saved ~= true
		end
		if owned.lease and lease ~= nil and not (owned.receipt or owned.session or owned.profile) then
			local characterId, sessionId = lease.characterId, lease.sessionId
			local released =
				ports.accounts.releaseLease(entry.userId, characterId, sessionId, lease.acquisitionId, lease.revision)
			phase("lease_release")
			owned.lease = released.ok ~= true
		end
		return holdsNothing(entry)
	end

	local function cleanup(entry: Entry<P>): string
		entry.cancelled = true
		entry.clearing = true
		local phase = if release(entry, ignorePhase) then "released" else "cleanup_refused"
		entry.clearing = nil
		players.mark(entry.player, phase)
		return phase
	end

	local function visiting(player: P): boolean
		return not state.closed and attempts[player] ~= nil and present(player)
	end

	local function lively(entry: Entry<P>): boolean
		return not state.closed and not entry.cancelled and entries[entry.player] == entry and present(entry.player)
	end

	local function resetToRoster(entry: Entry<P>): boolean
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
		local ready = if account ~= nil then readyState(account, entry.userId) else nil
		if ready == nil or attempts[entry.player] == nil or not lively(entry) then
			return false
		end
		entry.state = ready
		entry.token = nil
		entry.admitted = false
		entry.creating = false
		entry.flight = nil
		entry.departureState = "awaiting_selection"
		entry.departureAttempts = 0
		entry.recovered = true
		players.mark(entry.player, "awaiting_selection")
		return true
	end

	local function revive(entry: Entry<P>): boolean
		entry.cancelled = false
		if resetToRoster(entry) then
			return true
		end
		entry.cancelled = true
		return false
	end

	local function rewelcome(entry: Entry<P>): boolean
		if entry.admitted ~= true or entry.departureState ~= "ready" and entry.departureState ~= "release_failed" then
			return true
		end
		entry.departureState = "releasing"
		if release(entry, ignorePhase) and resetToRoster(entry) then
			return true
		end
		entry.departureState = "release_failed"
		return false
	end

	local function welcome(player: P, allowed: boolean): (Entry<P>?, string)
		local userId = identity(player)
		local entry = entries[player]
		if entry ~= nil and entry.userId == userId and allowed and visiting(player) then
			if entry.clearing then
				return nil, "selection_request_pending"
			end
			if entry.cancelled and not (cleanup(entry) == "released" and revive(entry)) then
				return nil, if entry.clearing then "selection_request_pending" else "profile_still_leaving"
			end
			local flight = entry.flight
			if
				entry.departureState == "teleporting"
				and flight ~= nil
				and ports.clock() >= flight.route.carrierExpiresAtUnix
			then
				resetToRoster(entry)
			end
			if not rewelcome(entry) then
				return nil, "profile_still_leaving"
			end
		end
		local reason = refusal({ userId = userId, present = present(player), allowed = allowed, entry = entry })
		return if reason == nil then entry else nil, reason or "selection_no_entry"
	end

	return {
		state = state,
		hooks = hooks,
		warn = warn,
		phaseTimer = function(requestId: string, attempt: number): Phase
			local timing = hooks.timing
			if timing == nil then
				return ignorePhase
			end
			local called, timer = pcall(timing, requestId, attempt)
			if not called or type(timer) ~= "function" then
				return ignorePhase
			end
			return function(phase: string)
				pcall(timer, phase)
			end
		end,
		present = present,
		identity = identity,
		boundary = boundary,
		fire = fire,
		respond = function(channel, deliver, player, payload, requestId, outcome): boolean
			local delivered = fire(channel, deliver, player, payload)
			boundary(player, channel .. "_response", if delivered then outcome else "undeliverable", requestId)
			return delivered
		end,
		record = record,
		refused = function(player: P, stage: string, reason: string, detail: string?, requestId: string?)
			warn(detail or reason, if requestId ~= nil then identity(player) else nil, requestId)
			record(player, stage, reason, detail)
		end,
		hook = function<Args...>(name: string, callback: ((Args...) -> ())?, ...: Args...)
			if callback ~= nil then
				local ok, failure = pcall(callback, ...)
				if not ok then
					ports.report("roster lobby hook failed: " .. name .. ": " .. tostring(failure))
				end
			end
		end,
		loadAccount = loadAccount,
		readyState = readyState,
		claim = function(entry: Entry<P>): string
			state.serial += 1
			local token = ports.operationId(entry.userId, state.serial)
			entry.token = token
			return token
		end,
		release = release,
		holdsNothing = holdsNothing,
		cleanup = cleanup,
		visiting = visiting,
		lively = lively,
		resetToRoster = resetToRoster,
		revive = revive,
		welcome = welcome,
	}
end

return table.freeze({ quietly = quietly, field = field, text = text, create = create })
