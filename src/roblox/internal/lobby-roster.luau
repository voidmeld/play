--!strict

local Ops = require("./account-ops")
local Roster = require("../../core/identity/roster")
local Types = require("./lobby-types")
local Value = require("../../kernel/value")
local Visits = require("./lobby-visits")

local field, text = Visits.field, Visits.text

local function submission(name: unknown, choice: Value.Raw | Types.Choice): Value.Raw
	return {
		name = name,
		realmId = choice.realmId,
		peopleId = choice.peopleId,
		classId = choice.classId,
		appearancePresetId = choice.appearancePresetId,
	}
end

local function fresh<P>(player: P, userId: number, roster: unknown): Visits.Entry<P>
	return {
		player = player,
		userId = userId,
		state = roster,
		cancelled = false,
		admitted = false,
		creating = false,
		owned = { receipt = false, session = false, profile = false, lease = false },
		selectionAtUnix = 0,
		departureAttempts = 0,
		published = nil,
	}
end

local function projecting<P, A, O>(ports: Types.Ports<P, A, O>, visits: Visits.Visits<P, A>): (boolean, P, unknown) -> unknown
	local accounts, creation, wire = ports.accounts, ports.creation, ports.wire
	local state, entries, present = visits.state, visits.state.entries, visits.present
	local resuming: { [P]: boolean } = {}

	return function(rateAllowed: boolean, player: P, payload: unknown): unknown
		local decoded = wire.decodeProjection(payload)
		if decoded == nil then
			return nil
		end
		local function refused(detail: string, cause: string?): unknown
			visits.warn("projection reason=" .. detail .. " cause=" .. (cause or detail))
			visits.record(player, "projection", detail, cause or detail)
			return wire.projectionRefused(decoded.requestId, detail)
		end
		local userId = visits.identity(player)
		if userId == nil or not present(player) or not rateAllowed then
			return refused("projection_unwelcome")
		end
		local loaded, _, accountReason = visits.loadAccount(userId, false)
		if loaded == nil then
			local retiring = accountReason == "retirement_incomplete"
			return refused(if retiring then "account_retirement_pending" else "account_unavailable", accountReason)
		end
		local account: A = loaded
		local pending = Value.raw(field(account, "activeCreation"))
		if pending ~= nil and entries[player] == nil and creation ~= nil then
			if resuming[player] or (creation.paused ~= nil and creation.paused()) then
				return refused("selection_unreadable", "creation_in_progress")
			end
			resuming[player] = true
			local resumed = creation.submit(userId, submission(pending.displayName, pending))
			resuming[player] = nil
			local reloaded, _, reloadReason = visits.loadAccount(userId, false)
			if reloaded == nil or field(reloaded, "activeCreation") ~= false then
				return refused("selection_unreadable", reloadReason or text(field(resumed, "error")))
			end
			local settled: A = reloaded
			account = settled
		end
		local notice = field(account, "retirementNotice")
		local acknowledge = accounts.acknowledgeRetirement
		if notice ~= nil and acknowledge ~= nil then
			local acknowledged, reason = acknowledge(account)
			if acknowledged == nil then
				return refused("account_retirement_pending", reason)
			end
			local current: A = acknowledged
			account = current
		end
		local ready = visits.readyState(account, userId)
		if ready == nil then
			return refused("selection_unreadable")
		end
		local encoded = wire.projected(decoded.requestId, field(ready, "projection"), userId, notice)
		if encoded == nil then
			return refused("projection_unencodable")
		end
		if state.closed or not present(player) then
			return refused("projection_unwelcome")
		end
		local entry = entries[player]
		if entry == nil or entry.cancelled and not entry.admitted and visits.holdsNothing(entry) then
			entry = fresh(player, userId, ready)
			entries[player] = entry
		elseif entry.token == nil and not entry.admitted and not entry.creating and not entry.cancelled then
			entry.state = ready
		end
		entry.published = ready
		return encoded
	end
end

local function creating<P, A, O>(
	ports: Types.Ports<P, A, O>,
	creation: Types.Creation<P>,
	visits: Visits.Visits<P, A>,
	reasons: { [string]: string }
): Types.Handler<P>
	local accounts, send = ports.accounts, ports.send.creation

	local function refuse(player: P, requestId: string, reason: string, detail: string?)
		visits.refused(player, "create", reason, detail)
		visits.fire("creation", send, player, creation.refused(requestId, reason))
	end

	local function hasRoom(roster: Roster.Roster, realmId: string): boolean
		local occupied = 0
		for _, character in roster.characters do
			occupied += if character.realmId == realmId then 1 else 0
		end
		return #roster.characters < accounts.accountLimit and occupied < accounts.realmLimit
	end

	return function(rateAllowed: boolean, player: P, payload: unknown)
		local decoded = creation.decode(payload)
		if decoded == nil then
			return
		end
		local requestId = decoded.requestId
		if creation.paused ~= nil and creation.paused() then
			refuse(player, requestId, "unavailable", "creation_paused")
			return
		end
		local entry = visits.welcome(player, rateAllowed)
		if entry == nil then
			refuse(player, requestId, "unavailable", "creation_unwelcome")
			return
		end
		entry.creating = true
		local function live(): boolean
			return not entry.admitted and visits.lively(entry)
		end
		local function settle(reason: string, detail: string?)
			entry.creating = false
			refuse(player, requestId, reason, detail)
		end
		local choice, choiceReason = creation.choose(decoded)
		if choice == nil then
			settle(choiceReason or "create_refused")
			return
		end
		local account, roster = visits.loadAccount(entry.userId)
		if account == nil or roster == nil then
			settle("unavailable", "account_unavailable")
			return
		end
		if not hasRoom(roster, choice.realmId) then
			settle("roster_full")
			return
		end
		if not live() then
			entry.creating = false
			return
		end
		local submitted = creation.submit(entry.userId, submission(decoded.displayName, choice))
		local characterId = text(field(field(submitted, "selection"), "characterId"))
		if field(submitted, "ok") ~= true or characterId == nil then
			local failure = text(field(submitted, "error"))
			settle(reasons[failure or ""] or "create_refused", failure)
			return
		end
		visits.hook("created", creation.created, player, choice)
		local reloaded = visits.loadAccount(entry.userId)
		local ready = if reloaded ~= nil then visits.readyState(reloaded, entry.userId) else nil
		local encoded = if ready ~= nil
			then creation.accepted(requestId, characterId, field(ready, "projection"), entry.userId)
			else nil
		if encoded == nil then
			settle("unavailable", if reloaded == nil then "reload_unavailable" else "projection_unencodable")
			return
		end
		entry.state = ready
		entry.creating = false
		if live() then
			visits.fire("creation", send, player, encoded)
		end
	end
end

local function deleting<P, A, O>(
	ports: Types.Ports<P, A, O>,
	visits: Visits.Visits<P, A>,
	reasons: { [string]: string }
): Types.Handler<P>
	local deletion, send, entries = ports.deletion, ports.send.deletion, visits.state.entries

	local function publish(player: P, entry: Visits.Entry<P>, requestId: string, refresh: boolean): boolean
		local ready = entry.published
		if refresh or field(ready, "phase") ~= "ready" then
			local account = visits.loadAccount(entry.userId)
			ready = if account ~= nil then visits.readyState(account, entry.userId) else nil
		end
		local rows = deletion.recent(entry.userId)
		local encoded = if ready ~= nil and rows ~= nil
			then deletion.published(requestId, field(ready, "projection"), rows, entry.userId)
			else nil
		if encoded == nil then
			return false
		end
		entry.published = ready
		if refresh then
			entry.state = ready
		end
		return visits.fire("deletion", send, player, encoded)
	end

	return function(rateAllowed: boolean, player: P, payload: unknown)
		local decoded = deletion.decode(payload)
		if decoded == nil then
			return
		end
		local requestId = decoded.requestId
		local function refuse(reason: string, detail: string?)
			visits.refused(player, "deletion", reason, detail, requestId)
			visits.fire("deletion", send, player, deletion.refused(requestId, reason))
		end
		local listing, removing = decoded.kind == "list", decoded.kind == "delete"
		local userId = visits.identity(player)
		local entry = entries[player]
		if
			userId == nil
			or not visits.present(player)
			or not rateAllowed
			or entry == nil
			or entry.userId ~= userId
			or entry.cancelled
			or entry.creating
			or (entry.token ~= nil and not listing)
			or (entry.admitted and entry.departureState ~= "ready")
		then
			refuse("unavailable", "deletion_unwelcome")
			return
		end
		if listing then
			if not publish(player, entry, requestId, false) then
				refuse("unavailable", "publication_unavailable")
			end
			return
		end
		local characterId = decoded.characterId
		if characterId == nil or (not removing and decoded.kind ~= "restore") then
			refuse("invalid_request")
			return
		end
		if removing then
			local _, roster = visits.loadAccount(userId)
			if roster == nil then
				refuse("unavailable", "account_unavailable")
				return
			end
			if Ops.indexOf(roster.characters, characterId) == nil then
				refuse("character_unowned")
				return
			end
		end
		if entry.admitted then
			if visits.cleanup(entry) ~= "released" then
				refuse("unavailable", "cleanup_refused")
				return
			end
			entry = fresh(player, userId, entry.state)
			entries[player] = entry
			ports.players.mark(player, "awaiting_selection")
		end
		local token = visits.claim(entry)
		local result = if removing then deletion.delete(userId, characterId) else deletion.restore(userId, characterId)
		if entries[player] ~= entry or entry.token ~= token then
			return
		end
		entry.token = nil
		if field(result, "ok") ~= true then
			local detail = text(field(result, "error")) or "authority_callback_failed"
			refuse(reasons[detail] or (if removing then "delete_refused" else "restore_refused"), detail)
			return
		end
		if not publish(player, entry, requestId, true) then
			refuse("unavailable", "publication_unavailable")
		end
	end
end

return table.freeze({ projecting = projecting, creating = creating, deleting = deleting })
