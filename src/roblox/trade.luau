--!strict

local Economy = require("./internal/economy-host")
local HubSession = require("./internal/hub-session")
local Parties = require("./internal/trade-parties")
local ReceiptTypes = require("../core/trade/receipt")
local Sessions = require("./internal/trade-sessions")
local Settlement = require("./internal/trade-settlement")
local Transfer = require("./profile-transfer")
local Value = require("../kernel/value")

export type Subject = Parties.Subject
export type Location = Parties.Location
export type Context = Transfer.Identity
export type Account = Parties.Account
export type State = Settlement.State
export type ReceiptOutcome = Parties.ReceiptOutcome
export type Dependencies<P, Surface> = Parties.Dependencies<P, Surface>
export type Result = Settlement.Result
export type Service = Sessions.Service
export type ExchangeOps = Parties.ExchangeOps
export type ReceiptOps = Parties.ReceiptOps
export type Effect<P> = Parties.Effect<P>
export type Config<P, Surface> = Parties.Config<P, Surface>
export type Host<P, Surface> = {
	read create: (Dependencies<P, Surface>) -> (Service?, string?),
	read mount: (MountDependencies<P, Surface>) -> (Mounted?, string?),
	read hub: (HubDependencies<P, Surface>) -> Hub,
	read MAX_DISTANCE: number,
	read RATE_LIMIT: number,
	read TRADE_TTL_SEC: number,
}
export type Bus = {
	read serve: (string, (Subject, unknown) -> ()) -> () -> (),
}
export type MountDependencies<P, Surface> = Dependencies<P, Surface> & {
	read bus: Bus,
	read result: (Subject, Result) -> (),
	read onProfileAdmitted: ((number) -> Result) -> () -> (),
	read onPlayerRemoving: ((Subject) -> Result) -> () -> (),
	read paused: (() -> boolean)?,
}
export type Mounted = { read service: Service, read dispose: () -> () }
export type HubItem = { itemId: string, label: string, count: number }
export type HubOffer = { coin: number, items: { HubItem } }
export type HubReply = { ok: boolean, pending: boolean?, reason: string?, phase: string? }
export type HubParticipant = { userId: number, displayName: string }
export type HubState = {
	tradeId: string,
	revision: number,
	phase: string,
	expiresAt: number?,
	players: { HubParticipant },
	offers: { [string]: HubOffer },
	locks: { [string]: boolean },
	confirms: { [string]: boolean },
}
export type View = {
	viewerUserId: number,
	coin: number,
	items: { HubItem },
	state: HubState | false,
	pendingId: string | false,
	reply: HubReply | false,
}
export type HubDependencies<P, Surface> = Dependencies<P, Surface> & {
	read itemFor: (string) -> { read label: string }?,
	read nameFor: ((number) -> string?)?,
	read absentName: string?,
	read unknownItem: string?,
}
export type Hub = {
	read projection: (number) -> View?,
	read intent: (Subject, unknown) -> Result,
	read forget: (number, Subject) -> (),
}

local function configure<P, Surface>(config: Config<P, Surface>): Host<P, Surface>
	config = table.freeze(table.clone(config))
	assert(
		config.intentRemote == nil or (type(config.intentRemote) == "string" and config.intentRemote ~= ""),
		"invalid trade remote"
	)
	Economy.bounds(
		"invalid trade bound",
		config.maxUserId,
		config.maxStack,
		config.idLimit,
		config.maxRecoverySlots,
		config.maxCompleted,
		config.rateLimit
	)
	assert(Value.whole(config.maxCoin, 0, 9007199254740991) ~= nil, "invalid trade coin bound")
	assert(Value.finite(config.maxDistance) and config.maxDistance >= 0, "invalid trade distance")
	assert(Value.finite(config.rateWindowSec) and config.rateWindowSec > 0, "invalid trade rate window")
	assert(Value.finite(config.tradeTtlSec) and config.tradeTtlSec > 0, "invalid trade lifetime")
	local accountOf, refused = config.account, Settlement.refused

	local TradeService = {}

	function TradeService.create(depsValue: Dependencies<P, Surface>): (Service?, string?)
		local deps = depsValue
		if
			type(deps) ~= "table"
			or type(deps.profiles) ~= "table"
			or type(deps.receipts) ~= "table"
			or not Economy.callable(deps.receipts.getOutcome, deps.receipts.updateOutcome)
			or not Economy.callable(deps.contextFor, deps.playerFor, deps.positionFor)
			or not Economy.callable(deps.allowed, deps.tradeable, deps.newId, deps.clock)
		then
			return nil, "dependencies_invalid"
		end
		return Sessions.create(config, deps), nil
	end

	function TradeService.mount(depsValue: MountDependencies<P, Surface>): (Mounted?, string?)
		local deps = depsValue
		if type(deps) ~= "table" then
			return nil, "dependencies_invalid"
		end
		local service, reason = TradeService.create(deps)
		if service == nil then
			return nil, reason
		end
		if
			type(deps.bus) ~= "table"
			or not Economy.callable(deps.bus.serve, deps.result, deps.onProfileAdmitted)
			or not Economy.callable(deps.onPlayerRemoving, deps.schedule)
		then
			return nil, "remote_unavailable"
		end
		local paused = deps.paused
		local disposeRemote = deps.bus.serve(
			config.intentRemote or "TradeIntent",
			function(player: Subject, request: unknown)
				deps.result(
					player,
					if paused ~= nil and paused() then refused("trade_paused") else service.intent(player, request)
				)
			end
		)
		local disposeAdmission = deps.onProfileAdmitted(service.admit)
		local disposeRemoving = deps.onPlayerRemoving(service.playerRemoving)
		local function dispose()
			disposeRemote()
			disposeAdmission()
			disposeRemoving()
		end
		return table.freeze({ service = service, dispose = dispose }), nil
	end

	function TradeService.hub(deps: HubDependencies<P, Surface>): Hub
		assert(type(deps) == "table" and type(deps.itemFor) == "function", "trade hub requires itemFor")
		local nameFor: (number) -> string? = deps.nameFor or function(_userId: number): string?
			return nil
		end
		local absentName = deps.absentName or "Absent player"
		local unknownItem = deps.unknownItem or "Unknown item"
		local service = assert(TradeService.create(deps))
		local function profileFor(userId: number): (P?, Context?)
			return config.profileFor(deps.profiles, deps.contextFor, userId)
		end
		local contexts: { [number]: Context } = {}
		local replies: { [number]: HubReply } = {}
		local lastTrades: { [number]: string } = {}
		local admitting: { [number]: boolean } = {}
		local function bind(userId: number): boolean
			local profile, context = profileFor(userId)
			if profile == nil or context == nil then
				return false
			end
			if contexts[userId] ~= context and not admitting[userId] then
				local player = deps.playerFor(userId)
				if contexts[userId] ~= nil and player ~= nil then
					service.playerRemoving(player)
				end
				contexts[userId], replies[userId], lastTrades[userId] = context, nil, nil
				admitting[userId] = true
				local ran, result = pcall(service.admit, userId)
				admitting[userId] = nil
				if deps.contextFor(userId) == context and (not ran or not result.ok) then
					replies[userId] = { ok = false, pending = true, reason = "recovery_pending" }
				end
			end
			return deps.contextFor(userId) == context
		end
		local function rendered(state: State): HubState
			local out: HubState = {
				tradeId = state.tradeId,
				revision = state.revision,
				phase = state.phase,
				expiresAt = state.expiresAt,
				players = {},
				offers = {},
				locks = {},
				confirms = {},
			}
			for _, id in state.players do
				local seated = deps.playerFor(id) ~= nil
				local name = if seated then nameFor(id) else nil
				local key = tostring(id)
				table.insert(out.players, { userId = id, displayName = name or absentName })
				local offer = state.offers[id]
				out.offers[key] =
					{ coin = offer.coin, items = HubSession.stacks(offer.items, deps.itemFor, unknownItem) }
				out.locks[key], out.confirms[key] = state.locks[id] == true, state.confirms[id] == true
			end
			return out
		end
		local function projection(userId: number): View?
			if not bind(userId) then
				return nil
			end
			local profile, context = profileFor(userId)
			if profile == nil or contexts[userId] ~= context then
				return nil
			end
			local state = service.stateFor(userId)
			if state ~= nil then
				lastTrades[userId] = state.tradeId
			end
			local reply = replies[userId]
			local prior = if lastTrades[userId] ~= nil then service.state(lastTrades[userId]) else nil
			if
				state == nil
				and reply ~= nil
				and reply.ok
				and prior ~= nil
				and (prior.phase == "settled" or prior.phase == "cancelled")
			then
				local terminal: HubReply = { ok = true, pending = false, phase = prior.phase, reason = nil }
				reply = terminal
			end
			local account = accountOf(profile)
			local pointers = account.pending
			local pendingId = if pointers ~= nil then next(pointers) else nil
			return {
				viewerUserId = userId,
				coin = account.coin,
				state = if state ~= nil then rendered(state) else false,
				pendingId = pendingId or false,
				reply = reply or false,
				items = HubSession.owned(
					userId,
					profile,
					account.inventory,
					deps.itemFor,
					deps.tradeable,
					config.unboundCount
				),
			}
		end
		local function retry(userId: number, request: Value.Raw): Result
			for key in request do
				if key ~= "kind" and key ~= "tradeId" then
					return refused("request_invalid")
				end
			end
			local tradeId = request.tradeId
			if type(tradeId) ~= "string" then
				return refused("trade_unknown")
			end
			local profile = profileFor(userId)
			local state = service.stateFor(userId)
			local pending: { [string]: ReceiptTypes.Pointer } = if profile ~= nil
				then accountOf(profile).pending or {}
				else {}
			if not ((state ~= nil and state.tradeId == tradeId) or pending[tradeId] ~= nil) then
				return refused("trade_unknown")
			end
			return service.recover(tradeId, userId)
		end
		local function intent(player: Subject, raw: unknown): Result
			local request = Value.raw(raw)
			local userId =
				Value.whole(if deps.identity ~= nil then deps.identity(player) else player.UserId, 1, config.maxUserId)
			if userId == nil or deps.playerFor(userId) ~= player or not bind(userId) then
				return refused("session_unavailable")
			end
			local context = deps.contextFor(userId)
			local ran, received = pcall(function(): Result
				if request ~= nil and request.kind == "retry" then
					return retry(userId, request)
				end
				return service.intent(player, raw)
			end)
			local result: Result = if ran then received else refused("recovery_pending", true)
			if deps.contextFor(userId) == context then
				local tradeId = if request ~= nil then request.tradeId else nil
				local state = if type(tradeId) == "string" then service.state(tradeId) else result.state
				replies[userId] = {
					ok = result.ok,
					pending = result.pending == true,
					reason = result.reason,
					phase = if state ~= nil then state.phase else nil,
				}
			end
			return result
		end
		return table.freeze({
			projection = projection,
			intent = intent,
			forget = function(userId: number, player: Subject)
				service.playerRemoving(player)
				contexts[userId], replies[userId], lastTrades[userId] = nil, nil, nil
			end,
		})
	end

	TradeService.MAX_DISTANCE = config.maxDistance
	TradeService.RATE_LIMIT = config.rateLimit
	TradeService.TRADE_TTL_SEC = config.tradeTtlSec
	return table.freeze(TradeService)
end

return table.freeze({ configure = configure })
