--!strict

local Admission = require("./admission-types")
local Codec = require("../../kernel/codec")
local Ops = require("./account-ops")
local Routing = require("../../core/identity/routing")
local Types = require("./lobby-types")
local Visits = require("./lobby-visits")

local field, text = Visits.field, Visits.text

local UNBOUND_SESSION: Routing.Session =
	table.freeze({ sessionId = "unbound", acquisitionId = "unbound", leaseRevision = 1 })

local function sessionOf(context: Admission.Context): Routing.Session
	return {
		sessionId = context.sessionId,
		acquisitionId = context.acquisitionId,
		leaseRevision = context.leaseRevision,
	}
end

local function create<P, A, O>(ports: Types.Ports<P, A, O>, visits: Visits.Visits<P, A>, boundPlaceIds: { number })
	local policy, wire, send = ports.policy, ports.wire, ports.send.departure
	local state, entries, present = visits.state, visits.state.entries, visits.present

	local function refuse(player: P, requestId: string, reason: string, detail: string?)
		visits.refused(player, "departure", reason, detail)
		if reason == "released_recoverable" or reason == "handoff_refused" then
			Visits.quietly(visits.hooks.departed, false)
		end
		local payload = wire.departureRefused(requestId, reason)
		visits.respond("departure", send, player, payload, requestId, reason)
	end

	local function recoverable(entry: Visits.Entry<P>, requestId: string, detail: string?)
		entry.departureState = "recovering"
		if visits.resetToRoster(entry) then
			refuse(entry.player, requestId, "released_recoverable")
			return
		end
		entry.departureState = "release_failed"
		if entries[entry.player] == entry and present(entry.player) then
			refuse(entry.player, requestId, "handoff_refused", detail or "recovery_failed")
		end
	end

	local function unwelcome(player: P, rateAllowed: boolean): string?
		local entry, userId = entries[player], visits.identity(player)
		return if userId == nil or not present(player)
			then "not_present"
			elseif not rateAllowed then "rate_limited"
			elseif entry == nil or entry.userId ~= userId or state.attempts[player] == nil then "no_entry"
			elseif entry.cancelled then "cancelled"
			elseif not entry.admitted then "not_admitted"
			elseif entry.departureState ~= "ready" or entry.context == nil then entry.departureState
				or "no_departure_state"
			else nil
	end

	local function depart(rateAllowed: boolean, player: P, payload: unknown)
		local decoded = wire.decodeDeparture(payload)
		if decoded == nil then
			return
		end
		local requestId = decoded.requestId
		local cause = unwelcome(player, rateAllowed)
		if cause ~= nil then
			refuse(player, requestId, "departure_refused", "departure_unwelcome:" .. cause)
			return
		end
		local entry = assert(entries[player])
		local context, attempts = assert(entry.context), assert(state.attempts[player])
		if ports.travelPaused ~= nil and ports.travelPaused() then
			refuse(player, requestId, "travel_paused")
			return
		end
		entry.departureAttempts += 1
		state.attempts[player] = attempts + 1
		local phase = visits.phaseTimer(requestId, attempts + 1)
		phase("departure_received")
		entry.departureState = "inflight"
		local issuedAtUnix = ports.clock()
		local function liveFault(): string?
			return if state.closed
				then "server_closed"
				elseif entry.cancelled then "entry_cancelled"
				elseif not entry.admitted then "entry_not_admitted"
				elseif entry.departureState ~= "inflight" then "departure_state_changed"
				elseif not present(player) then "player_absent"
				else nil
		end
		local function refuseWith(reason: string)
			local deliverable = liveFault() == nil
			if entry.departureState == "inflight" then
				entry.departureState = "ready"
			end
			entry.faulted = true
			if deliverable then
				refuse(player, requestId, reason)
			end
		end
		local function ready<V>(value: V?, detail: string): V?
			if value ~= nil and liveFault() == nil then
				return value
			end
			visits.warn(if value ~= nil then "departure_abandoned:" .. (liveFault() or "unknown") else detail)
			local refused = ports.routing.refuse(policy, requestId, "handoff_refused", entry.departureAttempts).refusal
			refuseWith(if refused ~= nil then refused.reason else "handoff_refused")
			return nil
		end
		local account, roster = visits.loadAccount(entry.userId)
		phase("departure_roster")
		local profile = if account ~= nil then ports.profiles.current(context) else nil
		local projected = if profile ~= nil
			then ports.profiles.project(profile, entry.userId, context.characterId)
			else nil
		local selected = ready(
			if account ~= nil and projected ~= nil
				then ports.selection.revalidate(entry.state, account, entry.userId, projected)
				else nil,
			if account == nil
				then "account_unavailable"
				elseif projected == nil then "profile_unavailable"
				else "selection_stale"
		)
		if selected == nil then
			return
		end
		local heldSession = ports.sessions.current(player)
		local index = if roster ~= nil then Ops.indexOf(roster.characters, selected.characterId) else nil
		local card = if roster ~= nil and index ~= nil then roster.characters[index] else nil
		local chosen = ports.destinations.choose(selected, card, profile, decoded.destinationId)
		local destinationId = ready(chosen, "destination_unavailable")
		if destinationId == nil then
			return
		end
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
			resolution = ports.destinations.resolve(selected, card, destinationId),
		})
		if liveFault() ~= nil then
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
			and table.find(boundPlaceIds, route.destinationPlaceId) ~= nil
		if ready(if routed then route else nil, "route_mismatch") == nil then
			return
		end
		local issued = ports.handoff({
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
		local carrier = ready(issued, "carrier_unissued")
		if carrier == nil then
			return
		end
		local accessCode: string? = nil
		local reservation = ports.reservation
		if reservation ~= nil and reservation.applies(route.destinationId) then
			local partyFor = reservation.party
			local partyCalled, found = false, nil
			if partyFor ~= nil then
				partyCalled, found = pcall(partyFor, entry.userId)
			end
			local party = ready(if partyCalled then found else nil, "party_unavailable")
			if party == nil then
				return
			end
			phase("regional_party")
			local reserved, result = pcall(reservation.reserve, {
				userId = carrier.userId,
				characterId = carrier.characterId,
				routeId = carrier.routeId,
				fence = carrier.fence,
				matchmakingType = reservation.matchmakingType,
				partyId = party.partyId,
				members = party.members,
			})
			phase("reserved_server")
			local reservedOk = if reserved then field(result, "ok") else nil
			local reason = if reservedOk == false then field(result, "reason") else nil
			if reason == "already_present" or reason == "capacity_unavailable" then
				refuseWith(if reason == "already_present" then "handoff_pending" else "capacity_unavailable")
				return
			end
			if ready(if reservedOk == true then true else nil, "regional_unavailable") == nil then
				return
			end
			accessCode = text(field(result, "accessCode"))
			entry.reservedCarrier = carrier
		end
		local options, disposer = ports.teleport.createOptions()
		local function disposeOptions()
			if disposer then
				disposer()
			end
		end
		ports.teleport.carry(options, carrier, accessCode)
		local flight = { requestId = requestId, carrier = carrier, route = route, timing = phase }
		entry.flight = flight
		entry.departureState = "releasing"
		local released = visits.release(entry, phase)
		if
			not released
			or state.closed
			or entry.cancelled
			or not present(player)
			or entries[player] ~= entry
			or ports.clock() >= carrier.expiresAtUnix
		then
			disposeOptions()
			recoverable(entry, requestId, if released then nil else "release_refused")
			return
		end
		entry.departureState = "teleporting"
		visits.boundary(player, "teleport_init", "started", requestId)
		phase("teleport_call")
		local teleported, failure = pcall(ports.teleport.teleport, route.destinationPlaceId, player, options)
		phase(if teleported then "teleport_returned" else "teleport_threw")
		visits.boundary(player, "teleport_init", if teleported then "returned" else "failed", requestId)
		disposeOptions()
		if entries[player] ~= entry or entry.flight ~= flight or entry.departureState ~= "teleporting" then
			return
		end
		if not teleported then
			visits.warn(tostring(failure), entry.userId, requestId)
			recoverable(entry, requestId)
			return
		end
		ports.players.mark(player, "departing")
		Visits.quietly(visits.hooks.departed, true)
		local accepted = wire.departureAccepted(requestId, route.destinationId)
		visits.respond("departure", send, player, accepted, requestId, "accepted")
	end

	local function teleportFailed(player: P, placeId: number, options: O)
		local entry = entries[player]
		local flight = if entry ~= nil then entry.flight else nil
		if
			entry == nil
			or flight == nil
			or entry.departureState ~= "teleporting"
			or placeId ~= flight.carrier.destinationPlaceId
		then
			return
		end
		local read, data = pcall(ports.teleport.carried, options)
		if not read or not Codec.equalData(flight.carrier, data) then
			return
		end
		flight.timing("teleport_init_failed")
		visits.boundary(player, "teleport_init", "failed", flight.requestId)
		recoverable(entry, flight.requestId)
	end

	return { depart = depart, teleportFailed = teleportFailed }
end

return table.freeze({ create = create })
