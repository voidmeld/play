--!strict
local Custody = require("./internal/admission-custody")
local Ops = require("./internal/account-ops")
local Read = require("../core/internal/read")
local Routes = require("./internal/admission-routing")
local Timing = require("./internal/admission-timing")
local Types = require("./internal/admission-types")
local Value = require("../kernel/value")

export type Subject = Types.Subject
export type Context = Types.Context
export type ProfileFacts = Types.ProfileFacts
export type CharacterOutcome<F> = Types.CharacterOutcome<F>
export type Route = Types.Route
export type Snapshot = Types.Snapshot
export type Runtime<P> = Types.Runtime<P>
export type Refused = Types.Refused
export type Dependencies<P, F> = Types.Dependencies<P, F>
export type NativePorts<P, F> = Types.NativePorts<P, F>
export type Config<F> = Types.Config<F>

local function result(reason: string): Refused
	local refused: Refused = { phase = "character_admission_refused", reason = reason }
	return table.freeze(refused)
end

local function start<P, F>(config: Config<F>, deps: Dependencies<P, F>): Runtime<P & Subject> | Refused
	config = table.freeze(table.clone(config))
	local actorRetryReasons = table.freeze(table.clone(config.actorRetryReasons))
	for _, limit in { config.idLimit, config.timingRecordLimit, config.timingOperationLimit, config.timingReasonLimit } do
		assert(limit >= 1 and limit < math.huge and limit % 1 == 0, "invalid admission bound")
	end
	for _, seconds in { config.cleanupSeconds, config.retrySeconds, config.renewSeconds, config.leaseSeconds } do
		assert(Value.finite(seconds) and seconds > 0, "invalid admission interval")
	end
	assert(
		config.retrySeconds <= config.renewSeconds and config.renewSeconds + config.retrySeconds < config.leaseSeconds,
		"invalid admission renewal cadence"
	)
	local zoneKey = deps.zoneKey
	if type(zoneKey) ~= "string" or string.match(zoneKey, "^%l[%l%d_]*$") == nil then
		return result("zone_key_invalid")
	end
	if not Ops.whole(deps.placeId, if deps.localScenarioCapability == true then 0 else 1) then
		return result("place_identity_invalid")
	end
	local policy = Routes.project(deps)
	if policy == nil then
		return result("routing_invalid")
	end
	if not Custody.reclaims(deps.reclaim) then
		return result("reclaim_invalid")
	end
	local timing = Timing.create(deps, config)
	local custody = Custody.create(deps, config, timing)
	local resolve = Routes.resolver(deps, policy, config.idLimit)
	local state, entries, cleanup, commanding = custody.state, custody.entries, custody.cleanup, custody.commanding
	local recoveries: { [P & Subject]: Routes.Recovery } = {}
	local serial = 0

	local function text(value: unknown): string?
		return Value.opaque(value, config.idLimit)
	end

	local function subjectFor(player: P & Subject): number?
		local mapped: unknown = player.UserId
		if type(deps.identity) == "function" then
			local called, candidate = pcall(deps.identity, player)
			mapped = if called then candidate else nil
		end
		return Ops.owner(mapped)
	end

	local function admission(player: P & Subject, need: Ops.Need, stop: Ops.Stop)
		local function command()
			stop(if commanding() then nil else "war_authority_lost")
		end
		local function reached(stage: string)
			timing.stamp(player, stage)
			command()
		end
		local function owned(reason: string, accepted: boolean, detail: unknown)
			stop(if accepted then nil else Ops.detailed(reason, detail))
		end
		local subjectId = need(subjectFor(player), "identity_invalid")
		timing.stamp(player, "callback_entered")
		stop(if Ops.call(deps.clear, player) then nil else "clear_refused")
		stop(if Ops.call(deps.preflight, player) then nil else "preflight_refused")
		timing.stamp(player, "preflight_passed")
		local ticked, rawNow = pcall(deps.clock)
		local nowUnix = need(if ticked and Ops.whole(rawNow, 0) then rawNow else nil, "tick_invalid")
		local recovery = recoveries[player]
		recoveries[player] = nil
		local joined, joinData = pcall(deps.players.getJoinData, player)
		timing.stamp(player, "join_data_returned")
		local carrier = if joined then joinData else nil
		local route, granted = resolve(need, subjectId, recovery, carrier, custody.boundRoutes[player], nowUnix)
		timing.stamp(player, "route_accepted")
		local ownedCalled, ownedByRoster, ownedAccount = pcall(deps.roster.owns, subjectId, route.characterId)
		stop(if ownedCalled and ownedByRoster == true then nil else "roster_ownership_refused")
		local war = deps.warAdmission
		if war ~= nil then
			custody.warClaims[player] = route
			local claimed, claimDetail =
				Ops.detailedCall(if recovery ~= nil then war.restoreDeparture else war.claim, route)
			if not claimed then
				local codes = war.refusalCodes
				local public = type(claimDetail) == "string"
					and Ops.plain(codes)
					and table.isfrozen(codes)
					and codes[claimDetail] == true
				stop(Ops.detailed("war_reservation_refused", if public then claimDetail else nil))
			end
		end
		local departedCalled, departed, departedAccount =
			pcall(deps.roster.markDeparted, subjectId, route.characterId, granted.destinationId, ownedAccount)
		stop(if departedCalled and departed == true then nil else "roster_departure_refused")
		timing.stamp(player, "roster_departed")
		serial += 1
		local acquisitionCalled, rawAcquisition = pcall(deps.acquisitionId, subjectId, serial)
		local acquisitionId = need(if acquisitionCalled then text(rawAcquisition) else nil, "acquisition_invalid")
		local entry, admittedProfile = custody.acquire(need, player, route, acquisitionId, departedAccount)
		timing.stamp(player, "character_admitted")
		custody.boundRoutes[player] = route.routeId
		stop(if custody.fenced(entry, route.fence, nowUnix) then nil else "fence_refused")
		timing.stamp(player, "fenced")
		local loaded, loadedProfile = pcall(deps.profile.load, entry.context)
		local profile: F =
			need(if loaded and type(loadedProfile) == "table" then loadedProfile else nil, "profile_unavailable")
		local facts = config.profileFacts(profile)
		local projected: F = if type(admittedProfile) == "table" then admittedProfile else profile
		entry.profile = true
		if
			facts.userId ~= entry.userId
			or facts.characterId ~= entry.characterId
			or not Ops.whole(facts.version, 1)
		then
			stop("profile_invalid")
		end
		stop(if config.sameIdentity(projected, profile) then nil else "profile_identity_divergent")
		command()
		timing.stamp(player, "profile_loaded")
		owned("session_bind_failed", Ops.detailedCall(deps.session.bind, player, entry.context))
		entry.session = true
		reached("session_bound")
		config.projectProfile(player, projected, player.Name)
		local actorAdmitted, actorDetail = Ops.detailedCall(deps.actor.admitPlayer, player, profile)
		local reclaimsLeft = custody.reclaimAttempts
		while
			not actorAdmitted
			and reclaimsLeft > 0
			and type(actorDetail) == "string"
			and actorRetryReasons[actorDetail] == true
		do
			reclaimsLeft -= 1
			timing.stamp(player, "actor_admission_wait")
			if not custody.waitReclaim() then
				break
			end
			if state.stopped or entries[player] ~= entry or deps.players.present(player) ~= true then
				return
			end
			command()
			actorAdmitted, actorDetail = Ops.detailedCall(deps.actor.admitPlayer, player, profile)
		end
		owned("actor_admit_failed", actorAdmitted, actorDetail)
		entry.actor = true
		reached("actor_admitted")
		owned("body_admit_failed", Ops.detailedCall(deps.body.admitPlayer, player, route.destinationId))
		entry.body = true
		reached("body_admitted")
		owned("movement_admit_failed", Ops.detailedCall(deps.movement.admitPlayer, player))
		entry.movement = true
		reached("movement_admitted")
		local receipted, receiptDetail = Ops.detailedCall(
			deps.receipt,
			player,
			table.freeze({
				userId = entry.userId,
				characterId = entry.characterId,
				profileVersion = facts.version,
				zoneKey = zoneKey,
			})
		)
		timing.stamp(player, if receipted then "receipt_written" else Ops.detailed("receipt_unwritten", receiptDetail))
		timing.settle(player, nil)
		custody.keepRenewed(player, entry, nowUnix + config.leaseSeconds)
	end

	local admitting: { [P & Subject]: boolean } = {}
	local function admit(player: P & Subject)
		if admitting[player] == true then
			return
		end
		admitting[player] = true
		local ok, failure = pcall(function()
			if state.stopped or entries[player] ~= nil or deps.players.present(player) ~= true then
				return
			end
			timing.begin(player)
			Ops.attempt(
				function(reason: string?): boolean
					custody.reject(player, assert(reason))
					return false
				end,
				nil,
				function(need: Ops.Need, stop: Ops.Stop): boolean
					admission(player, need, stop)
					return true
				end
			)
		end)
		admitting[player] = nil
		if not ok then
			error(failure, 0)
		end
	end

	local removedOk, disposeRemoved = pcall(deps.players.connectRemoving, function(player)
		return cleanup(player)
	end)
	if not removedOk or type(disposeRemoved) ~= "function" then
		return result("connections_invalid")
	end
	local addedOk, disposeAdded = pcall(deps.players.connectAdded, admit)
	if not addedOk or type(disposeAdded) ~= "function" then
		return result(if pcall(disposeRemoved) then "connections_invalid" else "connection_cleanup_failed")
	end
	local removingDisposed, addedDisposed = false, false
	local function disposeConnections(): boolean
		removingDisposed = removingDisposed or pcall(disposeRemoved)
		addedDisposed = addedDisposed or pcall(disposeAdded)
		return removingDisposed and addedDisposed
	end
	local listed, players = pcall(deps.players.getPlayers)
	if not listed or type(players) ~= "table" then
		return result(if disposeConnections() then "players_invalid" else "connection_cleanup_failed")
	end
	local stopObserving = timing.observe()
	local disposing = false
	for _, player in players do
		admit(player)
	end
	local runtime: Runtime<P & Subject> = {
		phase = "character_admission_started",
		dispose = function(): boolean
			if disposing then
				return false
			end
			disposing = true
			state.stopped = true
			local ok = disposeConnections()
			if stopObserving ~= nil then
				local observed = pcall(stopObserving)
				if observed then
					stopObserving = nil
				end
				ok = observed and ok
			end
			for player in entries do
				ok = Ops.call(cleanup, player, nil) and ok
			end
			disposing = false
			return ok
		end,
		cleanup = cleanup,
		isAdmitted = function(player): boolean
			local entry = entries[player]
			return not state.stopped and entry ~= nil and entry.movement == true and commanding()
		end,
		previewDeparture = function(
			player: P & Subject
		): { read userId: number, read characterId: string, read fence: number }?
			local entry = entries[player]
			if state.stopped or entry == nil or entry.movement ~= true then
				return nil
			end
			return table.freeze({
				userId = entry.userId,
				characterId = entry.characterId,
				fence = entry.leaseRevision,
			})
		end,
		prepareReturn = function(player: P & Subject): (Snapshot?, Snapshot?)
			local entry = entries[player]
			if state.stopped or entry == nil then
				return nil, nil
			end
			local snapshot = table.freeze({
				userId = entry.userId,
				characterId = entry.characterId,
				destinationId = entry.destinationId,
				routeId = "return:" .. entry.acquisitionId,
				fence = entry.leaseRevision,
			})
			if not Ops.call(cleanup, player, true) then
				return nil, snapshot
			end
			return snapshot, nil
		end,
		recover = function(player: P & Subject, value: unknown): boolean
			if state.stopped then
				return false
			end
			local snapshot = Read.from(if Ops.plain(value) then Value.raw(value) else nil, function(raw)
				Read.check(raw.userId == subjectFor(player))
				return {
					characterId = Read.need(text(raw.characterId)),
					destinationId = Read.need(text(raw.destinationId)),
					routeId = Read.need(text(raw.routeId)),
					fence = Read.need(Ops.owner(raw.fence)),
					userId = raw.userId,
				}
			end)
			if snapshot == nil then
				return false
			end
			local entry = entries[player]
			if
				entry ~= nil
				and (
					entry.userId ~= snapshot.userId
					or entry.characterId ~= snapshot.characterId
					or entry.destinationId ~= snapshot.destinationId
					or entry.leaseRevision ~= snapshot.fence
					or snapshot.routeId ~= "return:" .. entry.acquisitionId
					or not cleanup(player, true)
				)
			then
				return false
			end
			if state.stopped or deps.players.present(player) ~= true then
				return false
			end
			assert(subjectFor(player))
			recoveries[player] = snapshot
			admit(player)
			local restored = entries[player]
			return restored ~= nil
				and restored.profile
				and restored.session
				and restored.actor
				and restored.body
				and restored.movement
		end,
	}
	return table.freeze(runtime)
end
export type API = { read start: typeof(start) }
local api: API = { start = start }
return table.freeze(api)
