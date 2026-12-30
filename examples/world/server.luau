--!strict

local Admission = require("../../src/roblox/character-admission")
local Chat = require("./chat")
local Combat = require("./combat")
local Content = require("./content")
local Lock = require("../../src/core/persistence/session-lock")
local Net = require("../../src/core/net/rate-limit")
local ProfileSession = require("../../src/core/persistence/profile-session")
local Profiles = require("./profiles")
local Protocol = require("./protocol")
local Records = require("../../src/core/persistence/record-store")
local Sessions = require("../../src/roblox/profile-sessions")
local State = require("./state")
local Trade = require("../../src/core/trade/exchange")
local Transfer = require("../../src/roblox/profile-transfer")
local Value = require("../../src/kernel/value")

export type ContactEvidence = Combat.ContactEvidence
export type Ports = {
	store: Records.Store,
	owner: Sessions.Owner,
	clock: () -> number,
	schedule: (number, () -> ()) -> () -> (),
	serverId: string,
	newId: () -> string,
	filter: (number, string, number) -> string?,
	deliver: (number, Protocol.Response) -> (),
	report: (string) -> (),
	contact: ((number) -> ContactEvidence?)?,
	elapsed: (() -> number)?,
}
type Active = { context: Admission.Context, token: string, session: ProfileSession.State }
local sessionRules = ProfileSession.create({
	leaseSeconds = Content.leaseSeconds,
	renewBeforeSeconds = 20,
	coalesceSeconds = 0,
	shutdownSeconds = 10,
	ordinaryReason = "change",
	immediateReasons = {},
})
local budget = { capacity = 16, refillPerSec = 8 }
local saveRetrySeconds = 2

local function worldKey(): string
	return "world:Harbor"
end

local function readWorld(store: Records.Store)
	return State.records.read(store, worldKey, "Harbor", "world")
end

local function new(ports: Ports)
	local snapshot = readWorld(ports.store)
	local world: State.World? = if snapshot.ok then snapshot.value else nil
	if not snapshot.ok then
		ports.report(snapshot.reason or "read_failed")
	end
	local function stored(userId: number): State.Profile?
		local record = world
		return if record ~= nil then record.players[tostring(userId)] else nil
	end
	local active: { [number]: Active } = {}
	local closeQueued: { [number]: string } = {}
	local busy = false
	local held = false
	local stopped = false
	local buckets: Net.KeyedState = {}
	local requesting: { [number]: boolean } = {}
	local exchange: Trade.State? = nil
	local function schedule(seconds: number, callback: () -> ())
		local completed = false
		local detach: () -> () = function() end
		local cancel = ports.schedule(seconds, function()
			if completed then
				return
			end
			completed = true
			detach()
			callback()
		end)
		if not completed then
			detach = ports.owner.own(function()
				if not completed then
					completed = true
					cancel()
				end
			end)
		end
	end

	local function transact(edit: (State.World) -> (boolean, string?)): (boolean, string?)
		if stopped or held or busy then
			return false, if held then "storage_held" else "busy"
		end
		busy = true
		local ran, ok, reason = pcall(function(): (boolean, string?)
			local read = readWorld(ports.store)
			if not read.ok then
				return false, read.reason
			end
			local candidate = assert(State.copy(read.value))
			local accepted, refusal = edit(candidate)
			if not accepted then
				return false, refusal
			end
			local saved = State.records.update(ports.store, worldKey, read, candidate)
			if not saved.ok then
				held = true
				ports.report(saved.reason or "write_uncertain")
				return false, "storage_held"
			end
			world = saved.value
			return true, nil
		end)
		busy = false
		if not ran then
			held = true
			ports.report(tostring(ok))
			return false, "storage_held"
		end
		return ok, reason
	end

	local function live(profile: State.Profile?, entry: Active?, closing: boolean?): boolean
		return profile ~= nil
			and entry ~= nil
			and not held
			and not stopped
			and (not entry.session.closed or closing == true)
			and not entry.session.leaseLost
			and Lock.isLocked(profile.lock, entry.token, ports.clock())
	end
	local function current(userId: number): State.Profile?
		local profile = stored(userId)
		return if live(profile, active[userId]) then profile else nil
	end
	local function view(userId: number): Protocol.View?
		local profile = current(userId)
		if profile == nil then
			return nil
		end
		return Profiles.view(profile)
	end
	local function change(userId: number, edit: (State.World, State.Profile) -> (boolean, string?)): (boolean, string?)
		if busy then
			return false, "busy"
		end
		local entry = active[userId]
		if entry == nil or current(userId) == nil then
			return false, "not_admitted"
		end
		if not sessionRules.dirty(entry.session, ports.clock(), "change").ok then
			return false, "lease_lost"
		end
		if not sessionRules.begin(entry.session, ports.clock()).ok then
			return false, "busy"
		end
		local ok, reason = transact(function(candidate)
			local profile = candidate.players[tostring(userId)]
			if not live(profile, entry) then
				return false, "lease_lost"
			end
			local accepted, refusal = edit(candidate, profile)
			if not accepted then
				return false, refusal
			end
			profile.lock =
				assert(Lock.tryAcquire(profile.lock, entry.token, ports.clock(), Content.leaseSeconds).newState)
			return true, nil
		end)
		local finished = sessionRules.finish(entry.session, ports.clock(), ok)
		if ok and not finished.ok then
			held = true
		end
		return ok and finished.ok, reason or finished.reason
	end

	local seats = { active = active, current = current, change = change, schedule = schedule }
	local combat = Combat.new(ports, seats)
	local say = Chat.new(ports, seats)
	local function seated(profile: State.Profile?, userId: number): boolean
		return live(profile, active[userId])
	end

	local sessions = Sessions.new(ports.owner, {
		clock = ports.clock,
		schedule = ports.schedule,
		report = function(_kind, key, reason)
			ports.report(key .. ":" .. (reason or "held"))
		end,
		renewalDelay = 20,
		retryDelay = saveRetrySeconds,
		drainBudget = 10,
		jitter = function()
			return 0
		end,
		jitterFraction = 0,
		keyFor = function(context: Admission.Context)
			return tostring(context.userId)
		end,
		same = function(a: Admission.Context, b: Admission.Context)
			return a.acquisitionId == b.acquisitionId
		end,
		write = function(
			_profile: State.Profile,
			context: Admission.Context,
			_expiry,
			stillCurrent,
			release,
			_generation
		): Sessions.Outcome
			local entry = active[context.userId]
			if entry == nil or not stillCurrent() then
				return { ok = false, reason = "stale_session" }
			end
			if not release then
				local ok, reason = change(context.userId, function()
					return true, nil
				end)
				return { ok = ok, reason = reason, expiresAt = entry.session.leaseExpiresAt }
			end
			if not entry.session.closed then
				local closed = sessionRules.close(entry.session, ports.clock())
				if not closed.ok then
					return { ok = false, reason = closed.reason }
				end
			end
			local began = sessionRules.begin(entry.session, ports.clock())
			if not began.ok then
				return { ok = false, reason = began.reason }
			end
			local ok, reason = transact(function(candidate)
				local profile = candidate.players[tostring(context.userId)]
				if
					profile == nil
					or not Lock.isLocked(profile.lock, entry.token, ports.clock())
					or not stillCurrent()
				then
					return false, "lease_lost"
				end
				profile.roster = Content.roster.markPlayed(profile.roster, profile.characterId, ports.clock())
				profile.lock = assert(Lock.release(profile.lock, entry.token))
				return true, nil
			end)
			local finished = sessionRules.finish(entry.session, ports.clock(), ok)
			return { ok = ok and finished.ok, reason = reason or finished.reason, expiresAt = ports.clock() }
		end,
	})

	local function create(userId: number, displayName: string): boolean
		if Value.whole(userId, 1, 9007199254740991) == nil then
			return false
		end
		if stored(userId) ~= nil then
			return true
		end
		local ok = transact(function(candidate)
			if candidate.players[tostring(userId)] == nil then
				local total = 0
				for _ in candidate.players do
					total += 1
				end
				if total >= Content.playerLimit then
					return false, "world_full"
				end
				candidate.players[tostring(userId)] = State.create(userId, displayName, ports.clock())
			end
			return true, nil
		end)
		return ok
	end
	local function join(userId: number, acquisitionId: string): Admission.CharacterOutcome<State.Profile>
		if active[userId] ~= nil then
			return { ok = false, reason = "already_admitted" }
		end
		local token = ports.serverId .. ":" .. acquisitionId
		local ok, reason = transact(function(candidate)
			local profile = candidate.players[tostring(userId)]
			if profile == nil then
				return false, "character_missing"
			end
			local acquired = Lock.tryAcquire(profile.lock, token, ports.clock(), Content.leaseSeconds)
			if not acquired.granted then
				return false, "session_held"
			end
			profile.lock = assert(acquired.newState)
			profile.acquisitionId = acquisitionId
			profile.roster = Content.roster.markDeparted(profile.roster, profile.characterId, "harbor:entry")
			return true, nil
		end)
		if not ok then
			return { ok = false, reason = reason }
		end
		local profile = assert(stored(userId))
		local session = assert(sessionRules.openAcquired(ports.clock(), profile.lock.lockExpiry))
		local context: Admission.Context = table.freeze({
			userId = userId,
			characterId = profile.characterId,
			key = "world:Harbor",
			sessionId = ports.serverId,
			acquisitionId = acquisitionId,
			leaseRevision = 1,
		})
		active[userId] = { context = context, token = token, session = session }
		sessions.admit(context, profile.lock.lockExpiry, function()
			local saved = stored(userId)
			return if live(saved, active[userId], true) then saved else nil
		end, function()
			active[userId] = nil
			combat.forget(userId)
		end)
		return { ok = true, profile = assert(State.copyProfile(profile)), context = context, lease = { revision = 1 } }
	end
	local function close(userId: number, acquisitionId: string?): boolean
		local entry = active[userId]
		if entry == nil or (acquisitionId ~= nil and entry.context.acquisitionId ~= acquisitionId) then
			return true
		end
		if busy then
			if acquisitionId ~= nil and closeQueued[userId] ~= acquisitionId then
				closeQueued[userId] = acquisitionId
				schedule(saveRetrySeconds, function()
					if closeQueued[userId] == acquisitionId then
						closeQueued[userId] = nil
						close(userId, acquisitionId)
					end
				end)
			end
			return false
		end
		local outcome = sessions.unload(entry.context)
		if outcome.ok and exchange ~= nil and table.find(exchange.players, userId) ~= nil then
			exchange = nil
		end
		return outcome.ok
	end
	local function response(userId: number, ok: boolean, reason: string?): Protocol.Response
		local health, target = combat.enemy()
		local listings: { Protocol.Listing } = {}
		local record = world
		if record ~= nil and record.market ~= nil then
			for _, listing in assert(Content.market.search(record.market, {}, ports.clock())) do
				table.insert(listings, {
					id = listing.listingId,
					sellerId = listing.sellerId,
					count = listing.count,
					unitPrice = listing.unitPrice,
				})
			end
		end
		return {
			ok = ok,
			reason = reason,
			view = view(userId),
			activity = { health = health, target = target, listings = listings },
			trade = if exchange ~= nil and table.find(exchange.players, userId) ~= nil
				then Protocol.tradeView(exchange)
				else nil,
		}
	end
	local function publish()
		for userId in active do
			ports.deliver(userId, response(userId, true, nil))
		end
	end
	local function handle(userId: number, raw: unknown): Protocol.Response
		if busy then
			return { ok = false, reason = "busy" }
		end
		if current(userId) == nil then
			return { ok = false, reason = "not_admitted" }
		end
		local intent = Protocol.decode(raw)
		if intent == nil then
			return response(userId, false, "request_invalid")
		end
		if intent.kind == "snapshot" then
			return response(userId, true, nil)
		end
		if intent.kind == "attack" then
			return response(
				userId,
				combat.attack(userId, publish, function(reason)
					ports.deliver(userId, response(userId, false, reason))
				end)
			)
		end
		if intent.kind == "chat" then
			return response(userId, say(userId, intent.text))
		end
		if intent.kind == "trade" then
			if current(intent.targetId) == nil then
				return response(userId, false, "partner_unavailable")
			end
			if exchange ~= nil and exchange.phase ~= "settled" then
				return response(userId, false, "trade_busy")
			end
			exchange = Content.exchange.empty(ports.newId(), userId, intent.targetId)
			if exchange == nil then
				return response(userId, false, "trade_invalid")
			end
			return response(userId, true, nil)
		end
		if intent.kind == "offer" or intent.kind == "lock" or intent.kind == "confirm" then
			if exchange == nil then
				return response(userId, false, "trade_missing")
			end
			local nextTrade, reason = Content.exchange.step(exchange, userId, intent)
			if nextTrade == nil then
				return response(userId, false, reason)
			end
			if nextTrade.phase == "confirmed" then
				local ok, refusal = change(userId, function(candidate)
					return Profiles.settle(candidate, nextTrade, seated)
				end)
				if not ok then
					return response(userId, false, refusal)
				end
				exchange = assert(Content.exchange.settled(nextTrade))
				for _, participant in exchange.players do
					ports.deliver(participant, response(participant, true, nil))
				end
			else
				exchange = nextTrade
			end
			return response(userId, true, nil)
		end
		local seat: Profiles.Seat = { userId = userId, clock = ports.clock, newId = ports.newId, live = seated }
		local ok, reason = change(userId, function(candidate, profile)
			return Profiles.perform(seat, intent, candidate, profile)
		end)
		if ok and (intent.kind == "list" or intent.kind == "buy") then
			publish()
		end
		return response(userId, ok, reason)
	end
	local function request(userId: number, raw: unknown): Protocol.Response
		local permitted
		permitted, buckets = Net.consume(buckets, tostring(userId), budget, ports.clock())
		if not permitted then
			return { ok = false, reason = "rate_limited" }
		end
		local overlapped: Protocol.Response = { ok = false, reason = "busy" }
		return Transfer.exclusive(requesting, userId, overlapped, function(): Protocol.Response
			return handle(userId, raw)
		end)
	end
	return table.freeze({
		create = create,
		join = join,
		close = close,
		request = request,
		hit = combat.hit,
		view = view,
		profile = function(context: Admission.Context?): State.Profile?
			if context == nil then
				return nil
			end
			local entry = active[context.userId]
			local profile = current(context.userId)
			return if entry ~= nil
					and entry.context.acquisitionId == context.acquisitionId
					and profile ~= nil
				then State.copyProfile(profile)
				else nil
		end,
		context = function(userId: number): Admission.Context?
			local entry = active[userId]
			return if current(userId) ~= nil and entry ~= nil then entry.context else nil
		end,
		owns = function(userId: number, characterId: string): (boolean, unknown)
			local profile = stored(userId)
			return profile ~= nil and profile.characterId == characterId, if profile ~= nil then profile.roster else nil
		end,
		enemy = combat.enemy,
		drain = function(): boolean
			if busy then
				return false
			end
			local ok = true
			for _, outcome in sessions.drain() do
				ok = outcome.ok and ok
			end
			if ok then
				stopped = true
				sessions.dispose()
			end
			return ok
		end,
	})
end

return table.freeze({ new = new })
