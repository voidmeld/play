--!strict

local Types = require("./lobby-types")
local Visits = require("./lobby-visits")

local field, text = Visits.field, Visits.text

local function create<P, A, O>(
	ports: Types.Ports<P, A, O>,
	visits: Visits.Visits<P, A>,
	reasons: { [string]: string }
): Types.Handler<P>
	local entries, wire, send = visits.state.entries, ports.wire, ports.send.selection

	local function refuse(player: P, requestId: string, reason: string, detail: string?, retryAfterSeconds: number?)
		visits.refused(player, "selection", reason, detail, requestId)
		local payload = wire.selectionRefused(requestId, reason, retryAfterSeconds)
		visits.respond("selection", send, player, payload, requestId, reason)
	end

	local function describes(profile: unknown, userId: number, characterId: string): boolean
		return field(profile, "userId") == userId and field(profile, "characterId") == characterId
	end

	local function reaccept(player: P, entry: Visits.Entry<P>, decoded: Types.SelectionRequest): boolean
		local context = entry.context
		if
			entry.userId ~= visits.identity(player)
			or not visits.visiting(player)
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
		local requestId, revision = decoded.requestId, field(field(entry.state, "selection"), "accountRevision")
		if type(revision) ~= "number" or revision ~= decoded.accountRevision then
			return false
		end
		local profile = ports.profiles.current(context)
		if not describes(profile, entry.userId, context.characterId) then
			return false
		end
		local payload = wire.selectionAccepted(requestId, context.characterId, entry.userId, revision, profile)
		local accepted = visits.respond("selection", send, player, payload, requestId, "accepted")
		if accepted then
			entry.selectionAtUnix = ports.clock()
		end
		return accepted
	end

	return function(rateAllowed: boolean, player: P, payload: unknown)
		local decoded = wire.decodeSelection(payload)
		if decoded == nil then
			return
		end
		local requestId, characterId = decoded.requestId, decoded.characterId
		local phase = visits.phaseTimer(requestId, 1)
		local current = entries[player]
		if rateAllowed and current ~= nil and reaccept(player, current, decoded) then
			phase("selection_reaccepted")
			return
		end
		local entry, unwelcome = visits.welcome(player, rateAllowed)
		phase("selection_welcome")
		if entry == nil then
			refuse(player, requestId, unwelcome, unwelcome)
			return
		end
		local userId, token = entry.userId, visits.claim(entry)
		local function live(): boolean
			return entry.token == token and visits.lively(entry)
		end
		local function held(ok: boolean, detail: string, reason: string?): boolean
			if ok and live() then
				return true
			end
			local recover = live()
			if
				visits.cleanup(entry) == "released"
				and recover
				and visits.visiting(player)
				and entries[player] == entry
				and entry.token == token
				and visits.holdsNothing(entry)
			then
				visits.revive(entry)
			end
			if not ok then
				refuse(player, requestId, reason or "unavailable", detail)
			end
			return false
		end
		local account = visits.loadAccount(userId)
		phase("selection_roster")
		if account == nil then
			entry.token = nil
			refuse(player, requestId, "unavailable", "account_unavailable")
			return
		end
		local priorState = entry.state
		local selected = ports.selection.select(
			priorState,
			account,
			userId,
			table.freeze({
				kind = "select_character",
				accountRevision = if entry.recovered then field(account, "revision") else decoded.accountRevision,
				characterId = characterId,
			})
		)
		if field(selected, "phase") ~= "selected" then
			entry.token = nil
			local detail = text(field(selected, "reason")) or "selection_unreadable"
			refuse(player, requestId, reasons[detail] or "selection_rejected", detail)
			return
		end
		entry.state = selected
		local admitted = ports.admission.admit({
			userId = userId,
			characterId = characterId,
			sessionId = ports.sessionId,
			acquisitionId = token,
			account = account,
		}, phase)
		phase("character_admission")
		local refusal = admitted.reason or "admission_refused"
		if admitted.ok ~= true and admitted.releaseReason ~= "release_failed" then
			entry.token = nil
			entry.state = priorState
			local invalid = admitted.profileInvalid
			if invalid ~= nil then
				local named = if invalid.field ~= nil then " field=" .. invalid.field else ""
				Visits.quietly(visits.hooks.log, "roster lobby profile_invalid reason=" .. invalid.reason .. named)
			end
			if refusal == "lease_held" then
				local retryAfter = ports.admission.leaseHeldSeconds(characterId)
				refuse(player, requestId, "selection_lease_held", refusal, retryAfter)
			else
				refuse(player, requestId, reasons[refusal] or "selection_rejected", refusal)
			end
			return
		end
		entry.lease, entry.context, entry.owned.lease = admitted.lease, admitted.context, true
		local context = admitted.context
		if not held(admitted.ok == true and context ~= nil, refusal) then
			return
		end
		assert(context)
		local loaded, profile = pcall(ports.profiles.load, context)
		phase("profile_load")
		entry.owned.profile = loaded
		local locked = not loaded and ports.profiles.lockedByAnotherSession(profile)
		local lockReason = if locked then "profile_still_leaving" else nil
		if not held(loaded, "profile_unavailable: " .. tostring(profile), lockReason) then
			return
		end
		local bound, bindReason = ports.sessions.bind(player, context)
		phase("session_bind")
		entry.owned.session = bound == true
		if not held(bound == true, bindReason or "session_unavailable") then
			return
		end
		local receipt = { userId = userId, characterId = characterId, profileVersion = ports.profileVersion }
		entry.owned.receipt = ports.receipt(player, table.freeze(receipt)) == true
		if not held(entry.owned.receipt, "receipt_unavailable") then
			return
		end
		ports.players.mark(player, "admitted")
		local currentProfile = ports.profiles.current(context)
		local revision = field(field(selected, "selection"), "accountRevision")
		local acceptedPayload = if live()
				and ports.sessions.current(player) == context
				and describes(currentProfile, userId, characterId)
				and type(revision) == "number"
			then wire.selectionAccepted(requestId, characterId, userId, revision, currentProfile)
			else nil
		if not held(acceptedPayload ~= nil, "equipment_snapshot_unavailable") then
			return
		end
		local accepted = visits.respond("selection", send, player, acceptedPayload, requestId, "accepted")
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
end

return table.freeze({ create = create })
