--!strict
local Fields = require("../core/internal/fields")
local LeaseRepository = require("../core/identity/character-lease-store")
local Ops = require("./internal/account-ops")
local Read = require("../core/internal/read")
local Routing = require("../core/identity/routing")
local Stores = require("../core/persistence/store-host")
local Value = require("../kernel/value")
export type Subject = { read Character: unknown, read UserId: number, read Name: string? }
export type Context = {
	read userId: number,
	read characterId: string,
	read key: string,
	read sessionId: string,
	read acquisitionId: string,
	read leaseRevision: number,
}
export type ProfileFacts = { read userId: number, read characterId: string, read version: number }
export type CharacterOutcome<F> = {
	read ok: boolean,
	read reason: string?,
	read profile: F?,
	read lease: { read revision: number }?,
	read context: Context?,
	read releaseReason: string?,
}
export type Route = {
	read userId: number,
	read characterId: string,
	read destinationId: string,
	read routeId: string,
	read fence: number,
	read sourcePlaceId: number?,
}
export type Snapshot = {
	read userId: number,
	read characterId: string,
	read destinationId: string?,
	read routeId: string,
	read fence: number,
}
type Entry = {
	context: Context?,
	userId: number,
	characterId: string,
	sessionId: string,
	acquisitionId: string,
	leaseRevision: number,
	destinationId: string?,
	profile: boolean,
	session: boolean,
	actor: boolean,
	body: boolean,
	movement: boolean,
	renewing: boolean?,
	cleanupRequested: boolean?,
	cleanupDeliberate: boolean?,
	leaseExpiresAt: number?,
}
type Timeline<P> = {
	player: P,
	startedAt: number,
	lastMs: number,
	stages: { string },
	operations: { string },
	dropped: number,
}
export type Runtime<P> = {
	read phase: "character_admission_started",
	read dispose: () -> boolean,
	read cleanup: (P, boolean?) -> boolean,
	read isAdmitted: (P) -> boolean,
	read previewDeparture: (P) -> { read userId: number, read characterId: string, read fence: number }?,
	read prepareReturn: (P) -> (Snapshot?, Snapshot?),
	read recover: (P, unknown) -> boolean,
}
export type Refused = { read phase: "character_admission_refused", read reason: string? }
export type Dependencies<P, F> = NativePorts<P & Subject, F>
export type NativePorts<P, F> = {
	zoneKey: string,
	placeId: number,
	localScenarioCapability: boolean?,
	sessionId: string,
	timing: {
		clock: () -> number,
		publish: (P, string) -> (),
		storePrefix: string?,
		observe: (((Stores.Observation) -> ()) -> () -> ())?,
	}?,
	stage: ((P, string) -> ())?,
	routing: { projectPolicy: index<Routing.API, "projectPolicy">, accept: index<Routing.API, "accept"> },
	routingContent: { binding: unknown, budget: unknown, handoff: unknown, refusals: unknown, unroutedChannels: unknown },
	catalog: { destinations: unknown },
	reclaim: { attempts: number, seconds: number, wait: (number) -> () }?,
	clear: (P) -> boolean,
	preflight: (P) -> boolean,
	refuse: (P, string) -> boolean,
	clock: () -> number,
	identity: ((P) -> unknown)?,
	acquisitionId: (number, number) -> string,
	waitLeaseRenewal: (() -> ())?,
	scheduleLeaseRenewal: ((number, () -> ()) -> ())?,
	character: {
		admit: (unknown) -> CharacterOutcome<F>,
		release: (number, string, string, string, number) -> { read ok: boolean, read reason: string? },
		renew: ((string, string, string, number) -> LeaseRepository.Outcome)?,
	},
	fence: (unknown) -> { read ok: boolean },
	profile: { load: (Context?) -> F?, unload: (Context?) -> boolean, level: (Context?) -> number? },
	session: { bind: (P, Context?) -> (boolean, string?), release: (P, Context?) -> boolean },
	actor: { admitPlayer: (P, F) -> (boolean, string?), removePlayer: (P) -> boolean },
	body: { admitPlayer: (P, string) -> (boolean, string?), removePlayer: (P) -> boolean },
	movement: { admitPlayer: (P) -> (boolean, string?), removePlayer: (P) -> boolean },
	players: {
		present: (P) -> boolean,
		getJoinData: (P) -> unknown,
		getPlayers: () -> { P },
		connectRemoving: ((P) -> boolean) -> () -> (),
		connectAdded: ((P) -> ()) -> () -> (),
	},
	route: { arrive: (unknown, unknown) -> Route? },
	roster: {
		owns: (number, string) -> (boolean, unknown),
		markDeparted: (number, string, string, unknown) -> (boolean, unknown),
		markLevel: (number, string, number) -> boolean,
		markPlayed: (number, string, number) -> boolean,
	},
	warAdmission: {
		depart: (Route, boolean) -> boolean,
		authority: () -> boolean,
		reconnect: (number) -> Route?,
		claim: (Route) -> (boolean, string?),
		restoreDeparture: (Route) -> (boolean, string?),
		refusalCodes: { [string]: boolean },
	}?,
	receipt: (
		P,
		{ read userId: number, read characterId: string, read profileVersion: number, read zoneKey: string }
	) -> (boolean, string?),
}

export type Config<F> = {
	read profileFacts: (F) -> ProfileFacts,
	read projectProfile: (Subject, F, string?) -> (),
	read sameIdentity: (unknown, unknown) -> boolean,
	read leaseFailure: () -> (),
	read idLimit: number,
	read timingRecordLimit: number,
	read timingOperationLimit: number,
	read timingReasonLimit: number,
	read reclaimReason: string,
	read actorRetryReasons: { [string]: boolean },
	read cleanupSeconds: number,
	read retrySeconds: number,
	read renewSeconds: number,
	read leaseSeconds: number,
}

local MAX_SAFE_INTEGER = 9007199254740991
local CONTEXT_FIELDS = Fields.set("userId", "characterId", "key", "sessionId", "acquisitionId", "leaseRevision")

local function plain(value: unknown): boolean
	return type(value) == "table" and getmetatable(value) == nil
end

local function whole(value: unknown, minimum: number): boolean
	return Value.whole(value, minimum, MAX_SAFE_INTEGER) ~= nil
end

local function result(reason: string): Refused
	local refused: Refused = { phase = "character_admission_refused", reason = reason }
	return table.freeze(refused)
end

local function detailed(base: string, detail: unknown): string
	return if type(detail) == "string" and #detail > 0 then base .. ":" .. detail else base
end

local function refusalReason(decision: unknown): unknown
	if not plain(decision) then
		return nil
	end
	local fields = assert(Value.raw(decision))
	return if plain(fields.refusal) then assert(Value.raw(fields.refusal)).reason else fields.reason
end

local function call<Args...>(callback: (Args...) -> boolean, ...: Args...): boolean
	local called, accepted = pcall(callback, ...)
	return called and accepted == true
end

local function detailedCall<Args...>(callback: (Args...) -> (boolean, unknown), ...: Args...): (boolean, unknown)
	local packed = table.pack(pcall(callback, ...))
	if packed[1] ~= true then
		return false, packed[2]
	end
	if packed[2] ~= true then
		return false, packed[3]
	end
	return true, nil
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

	local function text(value: unknown): boolean
		return Value.opaque(value, config.idLimit) ~= nil
	end

	local function validContext(context: unknown, userId: number, characterId: string, acquisitionId: string): boolean
		local fields = Value.record(context, CONTEXT_FIELDS, true)
		return fields ~= nil
			and type(context) == "table"
			and table.isfrozen(context)
			and fields.userId == userId
			and fields.characterId == characterId
			and text(fields.key)
			and fields.sessionId == deps.sessionId
			and fields.acquisitionId == acquisitionId
			and whole(fields.leaseRevision, 1)
	end

	local timing = if type(deps.timing) == "table" then deps.timing else nil
	local storePrefix = if timing ~= nil and type(timing.storePrefix) == "string" then timing.storePrefix else ""
	local timelines: { [thread]: Timeline<P & Subject> } = (setmetatable({}, { __mode = "k" }))

	local function timelineOf(player: P & Subject): Timeline<P & Subject>?
		local timeline = timelines[coroutine.running()]
		return if timeline ~= nil and timeline.player == player then timeline else nil
	end

	local function beginTiming(player: P & Subject)
		if timing == nil then
			return
		end
		local ticked, startedAt = pcall(timing.clock)
		if ticked and type(startedAt) == "number" then
			timelines[coroutine.running()] = {
				player = player,
				startedAt = startedAt,
				lastMs = 0,
				stages = {},
				operations = {},
				dropped = 0,
			}
		end
	end

	local function observeStore(observation: Stores.Observation)
		local timeline = timelines[coroutine.running()]
		if timeline == nil then
			return
		end
		if #timeline.operations >= config.timingOperationLimit then
			timeline.dropped += 1
			return
		end
		local store = tostring(observation.store)
		if storePrefix ~= "" and string.sub(store, 1, #storePrefix) == storePrefix then
			store = string.sub(store, #storePrefix + 1)
		end
		table.insert(
			timeline.operations,
			("%s.%s(ms=%d,budgetMs=%d,budgetSleeps=%d,retries=%d)"):format(
				store,
				tostring(observation.operation),
				observation.durationMs,
				observation.budgetWaitMs,
				observation.budgetSleeps,
				observation.retries
			)
		)
	end

	local function settleTiming(player: P & Subject, reason: string?)
		local timeline = timelineOf(player)
		if timeline == nil then
			return
		end
		timelines[coroutine.running()] = nil
		local outcome = "admitted"
		if reason ~= nil then
			local condensed = string.gsub(reason, "%s+", "_")
			outcome = "refused reason=" .. string.sub(condensed, 1, config.timingReasonLimit)
		end
		local record = ("outcome=%s stages=%s"):format(outcome, table.concat(timeline.stages, ","))
		local kept: { string } = {}
		local length = #record + #" ops="
		for _, operation in timeline.operations do
			length += #operation + 1
			if length > config.timingRecordLimit - #" dropped=99999" then
				break
			end
			table.insert(kept, operation)
		end
		record ..= " ops=" .. (if #kept > 0 then table.concat(kept, ";") else "none")
		local dropped = timeline.dropped + #timeline.operations - #kept
		if dropped > 0 then
			record ..= " dropped=" .. tostring(dropped)
		end
		pcall(assert(timing).publish, player, record)
	end

	local function stamp(player: P & Subject, stage: string)
		if type(deps.stage) == "function" then
			pcall(deps.stage, player, stage)
		end
		local timeline = timelineOf(player)
		if timeline == nil then
			return
		end
		local ticked, now = pcall(assert(timing).clock)
		if ticked and type(now) == "number" then
			local ms = math.max(math.floor((now - timeline.startedAt) * 1000 + 0.5), timeline.lastMs)
			timeline.lastMs = ms
			table.insert(timeline.stages, stage .. ":" .. tostring(ms))
		end
	end

	local zoneKey = deps.zoneKey
	if type(zoneKey) ~= "string" or string.match(zoneKey, "^%l[%l%d_]*$") == nil then
		return result("zone_key_invalid")
	end
	if not whole(deps.placeId, if deps.localScenarioCapability == true then 0 else 1) then
		return result("place_identity_invalid")
	end
	local function projectedPolicy(...: Routing.Policy?): (number, Routing.Policy?)
		local policy = ...
		return select("#", ...), policy
	end
	local projectPolicy = deps.routing.projectPolicy
	local source = {
		binding = deps.routingContent.binding,
		budget = deps.routingContent.budget,
		handoff = deps.routingContent.handoff,
		refusals = deps.routingContent.refusals,
		unroutedChannels = deps.routingContent.unroutedChannels,
		destinations = deps.catalog.destinations,
	}
	local projectedOk, projectedCount, policy = pcall(function()
		return projectedPolicy(projectPolicy(source))
	end)
	if
		not projectedOk
		or projectedCount ~= 1
		or type(policy) ~= "table"
		or not plain(policy)
		or not table.isfrozen(policy)
	then
		return result("routing_invalid")
	end
	local binding = policy.binding
	local boundRoutes: { [P & Subject]: string } = {}
	local entries: { [P & Subject]: Entry } = {}
	local recoveries: { [P & Subject]: Route } = {}
	local warClaims: { [P & Subject]: Route } = {}
	local stopped = false
	local serial = 0
	local reclaim = deps.reclaim
	if
		reclaim ~= nil
		and (
			not plain(reclaim)
			or not whole(reclaim.attempts, 0)
			or type(reclaim.seconds) ~= "number"
			or reclaim.seconds ~= reclaim.seconds
			or reclaim.seconds < 0
			or type(reclaim.wait) ~= "function"
		)
	then
		return result("reclaim_invalid")
	end
	local reclaimAttempts = if reclaim ~= nil then reclaim.attempts else 0
	local reclaimSeconds = if reclaim ~= nil then reclaim.seconds else 0
	local reclaimWait = if reclaim ~= nil then reclaim.wait else nil

	local function waitReclaim(): boolean
		return (pcall(assert(reclaimWait), reclaimSeconds))
	end

	local function commanding(): boolean
		return deps.warAdmission == nil or call(deps.warAdmission.authority)
	end

	local function release(entry: Entry): boolean
		local called, released = pcall(
			deps.character.release,
			entry.userId,
			entry.characterId,
			entry.sessionId,
			entry.acquisitionId,
			entry.leaseRevision
		)
		return called and type(released) == "table" and released.ok == true
	end

	local function departWar(player: P & Subject, deliberate: boolean?): boolean
		if warClaims[player] == nil then
			return true
		end
		local departed = call(assert(deps.warAdmission).depart, warClaims[player], deliberate == true)
		if departed then
			warClaims[player] = nil
		end
		return departed
	end

	local function cleanup(player: P & Subject, deliberate: boolean?): boolean
		local entry = entries[player]
		if entry ~= nil and entry.renewing == true then
			entry.cleanupRequested = true
			entry.cleanupDeliberate = entry.cleanupDeliberate == true or deliberate == true
			if type(deps.waitLeaseRenewal) ~= "function" then
				return false
			end
			local deadline = deps.clock() + config.cleanupSeconds
			while entry.renewing == true and deps.clock() < deadline do
				deps.waitLeaseRenewal()
			end
			if entry.renewing == true then
				return false
			end
			entry = entries[player]
		end
		if entry == nil then
			boundRoutes[player] = nil
			return call(deps.clear, player) and departWar(player, deliberate)
		end
		local ok = call(deps.clear, player)
		if entry.movement then
			local removed = call(deps.movement.removePlayer, player)
			ok = removed and ok
			entry.movement = not removed
		end
		if entry.body then
			local removed = call(deps.body.removePlayer, player)
			ok = removed and ok
			entry.body = not removed
		end
		if entry.actor then
			local removed = call(deps.actor.removePlayer, player)
			local remaining = reclaimAttempts
			while not removed and remaining > 0 and deps.warAdmission ~= nil and commanding() do
				remaining -= 1
				if not waitReclaim() or entries[player] ~= entry or not call(deps.warAdmission.authority) then
					break
				end
				removed = call(deps.actor.removePlayer, player)
			end
			ok = removed and ok
			entry.actor = not removed
		end
		if ok and entry.session then
			ok = call(deps.session.release, player, entry.context)
			if ok then
				entry.session = false
			end
		end
		if ok and entry.profile then
			local read, settledLevel = pcall(deps.profile.level, entry.context)
			ok = call(deps.profile.unload, entry.context)
			if ok then
				entry.profile = false
				if read and type(settledLevel) == "number" and whole(settledLevel, 1) then
					call(deps.roster.markLevel, entry.userId, entry.characterId, settledLevel)
				end
				local ticked, settledAtUnix = pcall(deps.clock)
				if ticked and whole(settledAtUnix, 0) then
					call(deps.roster.markPlayed, entry.userId, entry.characterId, settledAtUnix)
				end
			end
		end
		ok = ok and release(entry) and departWar(player, deliberate)
		if ok then
			entries[player] = nil
			boundRoutes[player] = nil
		end
		return ok
	end

	local function reject(player: P & Subject, reason: string)
		stamp(player, "refused")
		settleTiming(player, reason)
		cleanup(player, true)
		call(deps.refuse, player, reason)
	end

	local renew: (P & Subject) -> ()
	local function scheduleRenewal(player: P & Subject, entry: Entry, delay: number)
		assert(deps.scheduleLeaseRenewal)(delay, function()
			if entries[player] == entry then
				renew(player)
			end
		end)
	end

	renew = function(player: P & Subject)
		local entry = entries[player]
		if stopped or entry == nil or entry.movement ~= true then
			return
		end
		entry.renewing = true
		local called, outcome = pcall(
			assert(deps.character.renew),
			entry.characterId,
			entry.sessionId,
			entry.acquisitionId,
			entry.leaseRevision
		)
		entry.renewing = false
		local delay = config.retrySeconds
		if
			called
			and plain(outcome)
			and outcome.ok == true
			and plain(outcome.value)
			and whole(outcome.value.revision, 1)
			and outcome.value.revision == entry.leaseRevision + 1
			and whole(outcome.value.expiresAt, 0)
			and outcome.value.characterId == entry.characterId
			and outcome.value.sessionId == entry.sessionId
			and outcome.value.acquisitionId == entry.acquisitionId
		then
			entry.leaseRevision = outcome.value.revision
			entry.leaseExpiresAt = outcome.value.expiresAt
			delay = config.renewSeconds
		else
			local ticked, now = pcall(deps.clock)
			if ticked and type(now) == "number" and now >= assert(entry.leaseExpiresAt) then
				config.leaseFailure()
				local detail = if called and plain(outcome) then outcome.reason else nil
				reject(player, detailed("lease_renewal_refused", detail))
				return
			end
		end
		if entry.cleanupRequested == true then
			cleanup(player, entry.cleanupDeliberate)
		elseif entries[player] == entry and not stopped then
			scheduleRenewal(player, entry, delay)
		end
	end

	local function fenced(entry: Entry, fence: unknown, nowUnix: number): boolean
		local called, outcome = pcall(deps.fence, {
			characterId = entry.characterId,
			sessionId = entry.sessionId,
			acquisitionId = entry.acquisitionId,
			revision = entry.leaseRevision,
			fence = fence,
			atUnix = nowUnix,
		})
		return called and type(outcome) == "table" and outcome.ok == true
	end

	local function subjectFor(player: P & Subject): number?
		local mapped: unknown = player.UserId
		if type(deps.identity) == "function" then
			local called, candidate = pcall(deps.identity, player)
			mapped = if called then candidate else nil
		end
		return Ops.owner(mapped)
	end

	local function held(
		context: Context?,
		userId: number,
		characterId: string,
		acquisitionId: string,
		leaseRevision: number,
		destinationId: string?
	): Entry
		return {
			context = context,
			userId = userId,
			characterId = characterId,
			sessionId = deps.sessionId,
			acquisitionId = acquisitionId,
			leaseRevision = leaseRevision,
			destinationId = destinationId,
			profile = false,
			session = false,
			actor = false,
			body = false,
			movement = false,
		}
	end

	local function admission(player: P & Subject, need: Ops.Need, stop: Ops.Stop)
		local function reached(stage: string)
			stamp(player, stage)
			if not commanding() then
				stop("war_authority_lost")
			end
		end
		local subjectId = need(subjectFor(player), "identity_invalid")
		stamp(player, "callback_entered")
		if not call(deps.clear, player) then
			stop("clear_refused")
		end
		if not call(deps.preflight, player) then
			stop("preflight_refused")
		end
		stamp(player, "preflight_passed")
		local ticked, rawNow = pcall(deps.clock)
		local nowUnix = need(if ticked then Value.whole(rawNow, 0, MAX_SAFE_INTEGER) else nil, "tick_invalid")
		local recovery = recoveries[player]
		recoveries[player] = nil
		local joined, joinData = pcall(deps.players.getJoinData, player)
		stamp(player, "join_data_returned")
		local routed: boolean, arrivedRoute: Route? = true, nil
		if recovery ~= nil then
			arrivedRoute = {
				userId = subjectId,
				characterId = recovery.characterId,
				destinationId = recovery.destinationId,
				routeId = recovery.routeId,
				sourcePlaceId = nil,
				fence = recovery.fence,
			}
		else
			routed, arrivedRoute = pcall(deps.route.arrive, if joined then joinData else nil, {
				userId = subjectId,
				sourceUniverseId = binding.universeId,
				sourcePlaceId = binding.sourcePlaceId,
				destinationPlaceId = deps.placeId,
				boundRouteId = boundRoutes[player] or false,
				nowUnix = nowUnix,
			})
		end
		if (not routed or type(arrivedRoute) ~= "table") and deps.warAdmission ~= nil then
			local restored, recoveredRoute = pcall(deps.warAdmission.reconnect, subjectId)
			if restored and type(recoveredRoute) == "table" then
				routed, arrivedRoute = true, recoveredRoute
			end
		end
		if
			not routed
			or arrivedRoute == nil
			or type(arrivedRoute) ~= "table"
			or arrivedRoute.userId ~= subjectId
			or not text(arrivedRoute.characterId)
			or not text(arrivedRoute.destinationId)
			or not text(arrivedRoute.routeId)
			or not whole(arrivedRoute.fence, 1)
		then
			stop("route_shape_invalid")
		end
		local route = assert(arrivedRoute)
		local decided, decision = pcall(deps.routing.accept, policy, {
			channel = binding.channel,
			universeId = binding.universeId,
			placeId = deps.placeId,
			sourceUniverseId = binding.universeId,
			sourcePlaceId = if whole(route.sourcePlaceId, 1) then route.sourcePlaceId else binding.sourcePlaceId,
			destinationId = route.destinationId,
			characterId = route.characterId,
		})
		if
			not decided
			or not plain(decision)
			or decision.outcome ~= "accepted"
			or decision.route == nil
			or not plain(decision.route)
		then
			stop(detailed("routing_refused", refusalReason(decision)))
			return
		end
		stamp(player, "route_accepted")
		local ownedCalled, ownedByRoster, ownedAccount = pcall(deps.roster.owns, subjectId, route.characterId)
		if not ownedCalled or ownedByRoster ~= true then
			stop("roster_ownership_refused")
		end
		if deps.warAdmission ~= nil then
			warClaims[player] = route
			local claimed, claimDetail = detailedCall(
				if recovery ~= nil then deps.warAdmission.restoreDeparture else deps.warAdmission.claim,
				route
			)
			if not claimed then
				local codes = deps.warAdmission.refusalCodes
				local public = type(claimDetail) == "string"
					and plain(codes)
					and table.isfrozen(codes)
					and codes[claimDetail] == true
				stop(detailed("war_reservation_refused", if public then claimDetail else nil))
			end
		end
		local departedCalled, departed, departedAccount =
			pcall(deps.roster.markDeparted, subjectId, route.characterId, decision.route.destinationId, ownedAccount)
		if not departedCalled or departed ~= true then
			stop("roster_departure_refused")
		end
		stamp(player, "roster_departed")
		serial += 1
		local acquisitionCalled, acquisitionId = pcall(deps.acquisitionId, subjectId, serial)
		if not acquisitionCalled or not text(acquisitionId) then
			stop("acquisition_invalid")
		end
		local admitted: boolean, outcome: CharacterOutcome<F>?
		local reclaimsLeft = reclaimAttempts
		while true do
			admitted, outcome = pcall(deps.character.admit, {
				userId = subjectId,
				characterId = route.characterId,
				sessionId = deps.sessionId,
				acquisitionId = acquisitionId,
				account = departedAccount,
			})
			if
				reclaimsLeft <= 0
				or not admitted
				or outcome == nil
				or type(outcome) ~= "table"
				or outcome.ok == true
				or outcome.reason ~= config.reclaimReason
			then
				break
			end
			reclaimsLeft -= 1
			stamp(player, "lease_reclaim_wait")
			if not waitReclaim() or deps.players.present(player) ~= true then
				break
			end
		end
		local context = if admitted and type(outcome) == "table" and outcome.ok == true then outcome.context else nil
		if
			outcome == nil
			or context == nil
			or not validContext(context, subjectId, route.characterId, acquisitionId)
		then
			local lease = if admitted and type(outcome) == "table" then outcome.lease else nil
			if
				type(outcome) == "table"
				and outcome.releaseReason == "release_failed"
				and type(lease) == "table"
				and whole(lease.revision, 1)
			then
				entries[player] =
					held(outcome.context, subjectId, route.characterId, acquisitionId, lease.revision, nil)
			end
			stop(detailed("lease_refused", if type(outcome) == "table" then outcome.reason else nil))
			return
		end
		stamp(player, "character_admitted")
		local entry = held(
			context,
			context.userId,
			context.characterId,
			context.acquisitionId,
			context.leaseRevision,
			route.destinationId
		)
		entries[player] = entry
		boundRoutes[player] = route.routeId
		if not fenced(entry, route.fence, nowUnix) then
			stop("fence_refused")
		end
		stamp(player, "fenced")
		local loaded, loadedProfile = pcall(deps.profile.load, entry.context)
		if not loaded or type(loadedProfile) ~= "table" then
			stop("profile_unavailable")
			return
		end
		local profile = loadedProfile
		local facts = config.profileFacts(profile)
		local projected = if type(outcome.profile) == "table" then outcome.profile else profile
		entry.profile = true
		if facts.userId ~= entry.userId or facts.characterId ~= entry.characterId or not whole(facts.version, 1) then
			stop("profile_invalid")
		end
		if not config.sameIdentity(projected, profile) then
			stop("profile_identity_divergent")
		end
		if not commanding() then
			stop("war_authority_lost")
		end
		stamp(player, "profile_loaded")
		local function owned(accepted: boolean, detail: unknown, reason: string)
			if not accepted then
				stop(detailed(reason, detail))
			end
		end
		local bound, bindDetail = detailedCall(deps.session.bind, player, entry.context)
		owned(bound, bindDetail, "session_bind_failed")
		entry.session = true
		reached("session_bound")
		config.projectProfile(player, projected, player.Name)
		local actorAdmitted, actorDetail = detailedCall(deps.actor.admitPlayer, player, profile)
		reclaimsLeft = reclaimAttempts
		while
			not actorAdmitted
			and reclaimsLeft > 0
			and type(actorDetail) == "string"
			and actorRetryReasons[actorDetail] == true
		do
			reclaimsLeft -= 1
			stamp(player, "actor_admission_wait")
			if not waitReclaim() then
				break
			end
			if stopped or entries[player] ~= entry or deps.players.present(player) ~= true then
				return
			end
			if not commanding() then
				stop("war_authority_lost")
			end
			actorAdmitted, actorDetail = detailedCall(deps.actor.admitPlayer, player, profile)
		end
		owned(actorAdmitted, actorDetail, "actor_admit_failed")
		entry.actor = true
		reached("actor_admitted")
		local bodyAdmitted, bodyDetail = detailedCall(deps.body.admitPlayer, player, route.destinationId)
		owned(bodyAdmitted, bodyDetail, "body_admit_failed")
		entry.body = true
		reached("body_admitted")
		local movementAdmitted, movementDetail = detailedCall(deps.movement.admitPlayer, player)
		owned(movementAdmitted, movementDetail, "movement_admit_failed")
		entry.movement = true
		reached("movement_admitted")
		local receipted, receiptDetail = detailedCall(
			deps.receipt,
			player,
			table.freeze({
				userId = entry.userId,
				characterId = entry.characterId,
				profileVersion = facts.version,
				zoneKey = zoneKey,
			})
		)
		stamp(player, if receipted then "receipt_written" else detailed("receipt_unwritten", receiptDetail))
		settleTiming(player, nil)
		if type(deps.character.renew) == "function" and type(deps.scheduleLeaseRenewal) == "function" then
			entry.leaseExpiresAt = nowUnix + config.leaseSeconds
			scheduleRenewal(player, entry, config.renewSeconds)
		end
	end

	local admitting: { [P & Subject]: boolean } = {}
	local function admit(player: P & Subject)
		if admitting[player] == true then
			return
		end
		admitting[player] = true
		local ok, failure = pcall(function()
			if stopped or entries[player] ~= nil or deps.players.present(player) ~= true then
				return
			end
			beginTiming(player)
			Ops.attempt(
				function(reason: string?): boolean
					reject(player, assert(reason))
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
	local stopObserving: (() -> ())? = nil
	local disposing = false
	if timing ~= nil and type(timing.observe) == "function" then
		local observing, halt = pcall(timing.observe, observeStore)
		stopObserving = if observing and type(halt) == "function" then halt else nil
	end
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
			stopped = true
			local ok = disposeConnections()
			if stopObserving ~= nil then
				local observed = pcall(stopObserving)
				if observed then
					stopObserving = nil
				end
				ok = observed and ok
			end
			for player in entries do
				ok = call(cleanup, player, nil) and ok
			end
			disposing = false
			return ok
		end,
		cleanup = cleanup,
		isAdmitted = function(player): boolean
			local entry = entries[player]
			return not stopped and entry ~= nil and entry.movement == true and commanding()
		end,
		previewDeparture = function(
			player: P & Subject
		): { read userId: number, read characterId: string, read fence: number }?
			local entry = entries[player]
			if stopped or entry == nil or entry.movement ~= true then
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
			if stopped or entry == nil then
				return nil, nil
			end
			local snapshot = table.freeze({
				userId = entry.userId,
				characterId = entry.characterId,
				destinationId = entry.destinationId,
				routeId = "return:" .. entry.acquisitionId,
				fence = entry.leaseRevision,
			})
			if not call(cleanup, player, true) then
				return nil, snapshot
			end
			return snapshot, nil
		end,
		recover = function(player: P & Subject, value: unknown): boolean
			if stopped then
				return false
			end
			local snapshot = Read.from(if plain(value) then Value.raw(value) else nil, function(raw)
				Read.check(raw.userId == subjectFor(player))
				return {
					characterId = Read.need(Value.opaque(raw.characterId, config.idLimit)),
					destinationId = Read.need(Value.opaque(raw.destinationId, config.idLimit)),
					routeId = Read.need(Value.opaque(raw.routeId, config.idLimit)),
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
			if stopped or deps.players.present(player) ~= true then
				return false
			end
			recoveries[player] = {
				userId = assert(subjectFor(player)),
				characterId = snapshot.characterId,
				destinationId = snapshot.destinationId,
				routeId = snapshot.routeId,
				fence = snapshot.fence,
			}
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
