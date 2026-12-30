--!strict

local Economy = require("./economy-host")
local Fields = require("../../core/internal/fields")
local Parties = require("./trade-parties")
local RateWindow = require("../../core/internal/rate-window")
local Settlement = require("./trade-settlement")
local Value = require("../../kernel/value")

type Subject = Parties.Subject
type Context = Parties.Context
type State = Settlement.State
type Result = Settlement.Result
export type Service = {
	read intent: (Subject, unknown) -> Result,
	read recover: (string, number?) -> Result,
	read admit: (number) -> Result,
	read playerRemoving: (Subject) -> Result,
	read sweepExpired: () -> number,
	read state: (string) -> State?,
	read stateFor: (number) -> State?,
}

local INTENT_FIELDS = Fields.set("kind", "targetUserId", "tradeId", "revision", "offer")
local OPEN_FIELDS = Fields.set("kind", "targetUserId")

local refused, hosted = Settlement.refused, Settlement.hosted

local function userIdOf(player: Subject): unknown
	return player.UserId
end

local function create<P, Surface>(config: Parties.Config<P, Surface>, deps: Parties.Dependencies<P, Surface>): Service
	local settlement = Settlement.create(config, deps)
	local parties, trades, active = settlement.parties, settlement.trades, settlement.active
	local cancel, live = settlement.cancel, settlement.live
	local rates: RateWindow.Rates = {}
	local rate = RateWindow.create(rates, function(): number
		return deps.clock()
	end, config.rateWindowSec, config.rateLimit)

	local function actorOf(player: Subject): number?
		return Economy.actor(deps.identity or userIdOf, player, config.maxUserId)
	end

	local function playerRemoving(player: Subject): Result
		local userId = actorOf(player)
		if userId == nil then
			return refused("actor_invalid")
		end
		local tradeId = active[userId]
		rates[userId] = nil
		return if tradeId ~= nil then cancel(tradeId) else { ok = true }
	end

	local function sweepExpired(): number
		local expired = 0
		for tradeId, state in trades do
			if active[state.players[1]] == tradeId and deps.clock() >= state.expiresAt then
				cancel(tradeId)
				expired += 1
			end
		end
		return expired
	end

	local function vacant(userId: number?): boolean
		local profile = if userId ~= nil then parties.profileFor(userId) else nil
		local pending = if profile ~= nil then config.account(profile).pending else nil
		return profile ~= nil and (pending == nil or (type(pending) == "table" and next(pending) == nil))
	end

	local function open(userId: number, raw: Value.Raw): Result
		local targetId = Value.whole(raw.targetUserId, 1, config.maxUserId)
		local ownVacant, targetVacant = vacant(userId), vacant(targetId)
		if
			Value.record(raw, OPEN_FIELDS) == nil
			or targetId == nil
			or active[userId] ~= nil
			or active[targetId] ~= nil
			or not ownVacant
			or not targetVacant
			or not parties.present(userId, targetId)
		then
			return refused("trade_unavailable")
		end
		local tradeId = deps.newId()
		local initial = config.exchange.empty(tradeId, userId, targetId)
		if initial == nil then
			return refused("trade_id_invalid")
		end
		local state = hosted(initial, nil)
		state.expiresAt = deps.clock() + config.tradeTtlSec
		local sessions: { [number]: Context } = {}
		local characters: { [number]: string } = {}
		state.sessions, state.characters = sessions, characters
		for _, id in state.players do
			local context = deps.contextFor(id)
			if
				context == nil
				or type(context.characterId) ~= "string"
				or type(context.sessionId) ~= "string"
				or type(context.acquisitionId) ~= "string"
				or type(context.leaseRevision) ~= "number"
			then
				return refused("session_unavailable")
			end
			sessions[id] = table.freeze(table.clone(context))
			characters[id] = context.characterId
		end
		if active[userId] ~= nil or active[targetId] ~= nil then
			return refused("trade_unavailable")
		end
		active[userId], active[targetId] = tradeId, tradeId
		local existing, problem = settlement.receipts.read(tradeId)
		if problem ~= nil or existing ~= nil or trades[tradeId] ~= nil or not live(state) then
			for _, id in { userId, targetId } do
				if active[id] == tradeId then
					active[id] = nil
				end
			end
			return refused("trade_id_unavailable")
		end
		trades[tradeId] = state
		active[userId], active[targetId] = tradeId, tradeId
		if type(deps.schedule) == "function" then
			deps.schedule(config.tradeTtlSec, function()
				if active[userId] == tradeId then
					cancel(tradeId)
				end
			end)
		end
		return { ok = true, tradeId = tradeId, state = state }
	end

	local function lapse(tradeId: string, state: State): Result?
		local reason = if not live(state)
			then "session_replaced"
			elseif deps.clock() >= state.expiresAt then "trade_expired"
			else nil
		if reason == nil then
			return nil
		end
		cancel(tradeId)
		return refused(reason)
	end

	local function interrupted(player: Subject, userId: number, tradeId: string, state: State): Result?
		local lapsed = lapse(tradeId, state)
		if lapsed ~= nil then
			return lapsed
		end
		if not parties.present(state.players[1], state.players[2]) then
			return refused("trade_unavailable")
		end
		if active[userId] ~= tradeId or deps.playerFor(userId) ~= player then
			return refused("trade_unknown")
		end
		if trades[tradeId] ~= state then
			return refused("revision_stale")
		end
		return lapse(tradeId, state)
	end

	local function intent(player: Subject, request: unknown): Result
		local userId = actorOf(player)
		if userId == nil or deps.playerFor(userId) ~= player or not rate(userId) then
			return refused("rate_or_actor_invalid")
		end
		local raw = Value.record(request, INTENT_FIELDS)
		if raw == nil then
			return refused("request_invalid")
		end
		if raw.kind == "open" then
			return open(userId, raw)
		end
		local tradeId = Value.identifier(raw.tradeId, config.idLimit)
		if tradeId == nil or raw.targetUserId ~= nil then
			return refused("request_invalid")
		end
		local state = trades[tradeId]
		if state == nil or active[userId] ~= tradeId then
			return refused("trade_unknown")
		end
		if raw.kind == "cancel" then
			if raw.offer ~= nil or raw.revision ~= state.revision then
				return refused("revision_stale")
			end
			return cancel(tradeId)
		end
		local refusal = interrupted(player, userId, tradeId, state)
		if refusal ~= nil then
			return refusal
		end
		if raw.kind == "offer" and config.exchange.offer(raw.offer) == nil then
			return refused("offer_invalid")
		end
		local stepped, reason =
			config.exchange.step(state, userId, { kind = raw.kind, revision = raw.revision, offer = raw.offer })
		if stepped == nil then
			return refused(reason)
		end
		local nextState = hosted(stepped, state)
		if nextState.phase == "cancelled" then
			settlement.finish(tradeId, nextState)
			return { ok = true, state = nextState }
		end
		trades[tradeId] = nextState
		if nextState.phase == "confirmed" then
			local result = settlement.settle(tradeId)
			return { ok = result.ok, pending = result.pending, reason = result.reason, state = trades[tradeId] }
		end
		return { ok = true, state = nextState }
	end

	return table.freeze({
		intent = intent,
		recover = settlement.settle,
		admit = settlement.admit,
		playerRemoving = playerRemoving,
		sweepExpired = sweepExpired,
		state = function(tradeId: string): State?
			return trades[tradeId]
		end,
		stateFor = function(userId: number): State?
			return if active[userId] ~= nil then trades[active[userId]] else nil
		end,
	})
end

return table.freeze({ create = create })
