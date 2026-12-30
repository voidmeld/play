--!strict

local Fields = require("../../core/internal/fields")
local Ops = require("./account-ops")
local Types = require("./admission-types")
local Value = require("../../kernel/value")

type Route = Types.Route
type Context = Types.Context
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
type Reclaim = { attempts: number, seconds: number, wait: (number) -> () }
type Timing<P> = { read stamp: (P, string) -> (), read settle: (P, string?) -> () }

local CONTEXT_FIELDS = Fields.set("userId", "characterId", "key", "sessionId", "acquisitionId", "leaseRevision")
local UNRECLAIMED: Reclaim = { attempts = 0, seconds = 0, wait = function() end }

local function reclaims(reclaim: Reclaim?): boolean
	return reclaim == nil
		or Ops.plain(reclaim)
			and Ops.whole(reclaim.attempts, 0)
			and type(reclaim.seconds) == "number"
			and reclaim.seconds >= 0
			and type(reclaim.wait) == "function"
end

local function create<P, F>(host: Types.NativePorts<P, F>, config: Types.Config<F>, timing: Timing<P>)
	local entries: { [P]: Entry } = {}
	local boundRoutes: { [P]: string } = {}
	local warClaims: { [P]: Route } = {}
	local custody = { stopped = false }
	local reclaim: Reclaim = if host.reclaim == nil then UNRECLAIMED else table.clone(host.reclaim)

	local function waitReclaim(): boolean
		return (pcall(reclaim.wait, reclaim.seconds))
	end

	local function commanding(): boolean
		return host.warAdmission == nil or Ops.call(host.warAdmission.authority)
	end

	local function valid(context: Context, route: Route, acquisitionId: string): boolean
		local fields = Value.record(context, CONTEXT_FIELDS, true)
		return fields ~= nil
			and table.isfrozen(context)
			and fields.userId == route.userId
			and fields.characterId == route.characterId
			and Value.opaque(fields.key, config.idLimit) ~= nil
			and fields.sessionId == host.sessionId
			and fields.acquisitionId == acquisitionId
			and Ops.whole(fields.leaseRevision, 1)
	end

	local function hold(
		player: P,
		route: Route,
		context: Context?,
		acquisitionId: string,
		leaseRevision: number,
		destinationId: string?
	): Entry
		local entry: Entry = {
			context = context,
			userId = route.userId,
			characterId = route.characterId,
			sessionId = host.sessionId,
			acquisitionId = acquisitionId,
			leaseRevision = leaseRevision,
			destinationId = destinationId,
			profile = false,
			session = false,
			actor = false,
			body = false,
			movement = false,
		}
		entries[player] = entry
		return entry
	end

	local function acquire(
		need: Ops.Need,
		player: P,
		route: Route,
		acquisitionId: string,
		account: unknown
	): (Entry, F?)
		local admitted: boolean, outcome: Types.CharacterOutcome<F>?
		local reclaimsLeft = reclaim.attempts
		while true do
			admitted, outcome = pcall(host.character.admit, {
				userId = route.userId,
				characterId = route.characterId,
				sessionId = host.sessionId,
				acquisitionId = acquisitionId,
				account = account,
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
			timing.stamp(player, "lease_reclaim_wait")
			if not waitReclaim() or host.players.present(player) ~= true then
				break
			end
		end
		local answered = need(if type(outcome) == "table" then outcome else nil, "lease_refused")
		local context = if admitted and answered.ok == true then answered.context else nil
		local accepted = if context ~= nil and valid(context, route, acquisitionId) then context else nil
		local lease = if admitted and accepted == nil then answered.lease else nil
		if answered.releaseReason == "release_failed" and type(lease) == "table" and Ops.whole(lease.revision, 1) then
			hold(player, route, answered.context, acquisitionId, lease.revision, nil)
		end
		local bound = need(accepted, Ops.detailed("lease_refused", answered.reason))
		return hold(player, route, bound, acquisitionId, bound.leaseRevision, route.destinationId), answered.profile
	end

	local function fenced(entry: Entry, fence: number, atUnix: number): boolean
		local called, outcome = pcall(host.fence, {
			characterId = entry.characterId,
			sessionId = entry.sessionId,
			acquisitionId = entry.acquisitionId,
			revision = entry.leaseRevision,
			fence = fence,
			atUnix = atUnix,
		})
		return called and type(outcome) == "table" and outcome.ok == true
	end

	local function released(entry: Entry): boolean
		local called, outcome = pcall(
			host.character.release,
			entry.userId,
			entry.characterId,
			entry.sessionId,
			entry.acquisitionId,
			entry.leaseRevision
		)
		return called and type(outcome) == "table" and outcome.ok == true
	end

	local function departWar(player: P, deliberate: boolean?): boolean
		if warClaims[player] == nil then
			return true
		end
		local departed = Ops.call(assert(host.warAdmission).depart, warClaims[player], deliberate == true)
		if departed then
			warClaims[player] = nil
		end
		return departed
	end

	local function removedActor(player: P, entry: Entry): boolean
		local removed = Ops.call(host.actor.removePlayer, player)
		local remaining = reclaim.attempts
		while not removed and remaining > 0 and host.warAdmission ~= nil and commanding() do
			remaining -= 1
			if not waitReclaim() or entries[player] ~= entry or not Ops.call(host.warAdmission.authority) then
				break
			end
			removed = Ops.call(host.actor.removePlayer, player)
		end
		return removed
	end

	local function unloaded(entry: Entry): boolean
		local read, level = pcall(host.profile.level, entry.context)
		if not Ops.call(host.profile.unload, entry.context) then
			return false
		end
		entry.profile = false
		if read and type(level) == "number" and Ops.whole(level, 1) then
			Ops.call(host.roster.markLevel, entry.userId, entry.characterId, level)
		end
		local ticked, settledAtUnix = pcall(host.clock)
		if ticked and Ops.whole(settledAtUnix, 0) then
			Ops.call(host.roster.markPlayed, entry.userId, entry.characterId, settledAtUnix)
		end
		return true
	end

	local function cleanup(player: P, deliberate: boolean?): boolean
		local entry = entries[player]
		if entry ~= nil and entry.renewing == true then
			entry.cleanupRequested = true
			entry.cleanupDeliberate = entry.cleanupDeliberate == true or deliberate == true
			if type(host.waitLeaseRenewal) ~= "function" then
				return false
			end
			local deadline = host.clock() + config.cleanupSeconds
			while entry.renewing == true and host.clock() < deadline do
				host.waitLeaseRenewal()
			end
			if entry.renewing == true then
				return false
			end
			entry = entries[player]
		end
		if entry == nil then
			boundRoutes[player] = nil
			return Ops.call(host.clear, player) and departWar(player, deliberate)
		end
		local cleared = Ops.call(host.clear, player)
		local halted = not entry.movement or Ops.call(host.movement.removePlayer, player)
		entry.movement = not halted
		local unbodied = not entry.body or Ops.call(host.body.removePlayer, player)
		entry.body = not unbodied
		local retired = not entry.actor or removedActor(player, entry)
		entry.actor = not retired
		local ok = cleared and halted and unbodied and retired
		if ok and entry.session then
			ok = Ops.call(host.session.release, player, entry.context)
			if ok then
				entry.session = false
			end
		end
		ok = ok and (not entry.profile or unloaded(entry)) and released(entry) and departWar(player, deliberate)
		if ok then
			entries[player] = nil
			boundRoutes[player] = nil
		end
		return ok
	end

	local function reject(player: P, reason: string)
		timing.stamp(player, "refused")
		timing.settle(player, reason)
		cleanup(player, true)
		Ops.call(host.refuse, player, reason)
	end

	local renew: (P) -> ()
	local function scheduleRenewal(player: P, entry: Entry, delay: number)
		assert(host.scheduleLeaseRenewal)(delay, function()
			if entries[player] == entry then
				renew(player)
			end
		end)
	end

	renew = function(player: P)
		local entry = entries[player]
		if custody.stopped or entry == nil or entry.movement ~= true then
			return
		end
		entry.renewing = true
		local called, outcome = pcall(
			assert(host.character.renew),
			entry.characterId,
			entry.sessionId,
			entry.acquisitionId,
			entry.leaseRevision
		)
		entry.renewing = false
		local delay = config.retrySeconds
		if
			called
			and Ops.plain(outcome)
			and outcome.ok == true
			and Ops.plain(outcome.value)
			and Ops.whole(outcome.value.revision, 1)
			and outcome.value.revision == entry.leaseRevision + 1
			and Ops.whole(outcome.value.expiresAt, 0)
			and outcome.value.characterId == entry.characterId
			and outcome.value.sessionId == entry.sessionId
			and outcome.value.acquisitionId == entry.acquisitionId
		then
			entry.leaseRevision = outcome.value.revision
			entry.leaseExpiresAt = outcome.value.expiresAt
			delay = config.renewSeconds
		else
			local ticked, now = pcall(host.clock)
			if ticked and type(now) == "number" and now >= assert(entry.leaseExpiresAt) then
				config.leaseFailure()
				local detail = if called and Ops.plain(outcome) then outcome.reason else nil
				reject(player, Ops.detailed("lease_renewal_refused", detail))
				return
			end
		end
		if entry.cleanupRequested == true then
			cleanup(player, entry.cleanupDeliberate)
		elseif entries[player] == entry and not custody.stopped then
			scheduleRenewal(player, entry, delay)
		end
	end

	return {
		state = custody,
		entries = entries,
		boundRoutes = boundRoutes,
		warClaims = warClaims,
		reclaimAttempts = reclaim.attempts,
		waitReclaim = waitReclaim,
		commanding = commanding,
		cleanup = cleanup,
		reject = reject,
		acquire = acquire,
		fenced = fenced,
		keepRenewed = function(player: P, entry: Entry, expiresAt: number)
			if type(host.character.renew) == "function" and type(host.scheduleLeaseRenewal) == "function" then
				entry.leaseExpiresAt = expiresAt
				scheduleRenewal(player, entry, config.renewSeconds)
			end
		end,
	}
end

return table.freeze({ create = create, reclaims = reclaims })
