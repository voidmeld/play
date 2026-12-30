--!strict

local Exchange = require("../../core/trade/exchange")
local Parties = require("./trade-parties")
local ReceiptTypes = require("../../core/trade/receipt")
local Receipts = require("./trade-receipts")
local Ring = require("../../core/internal/receipts")
local Transfer = require("../profile-transfer")
local Value = require("../../kernel/value")

type Receipt = ReceiptTypes.Projected
type Context = Parties.Context
type Effect<P> = Parties.Effect<P>
export type State = Exchange.State & { sessions: { [number]: Context }?, characters: { [number]: string }? }
export type Result = {
	ok: boolean,
	reason: string?,
	pending: boolean?,
	tradeId: string?,
	state: State?,
	outcomes: { [string]: Result }?,
}

local sameSession = Transfer.sameSession

local function refused(reason: string?, pending: boolean?): Result
	return { ok = false, pending = pending, reason = reason }
end

local function hosted(state: Exchange.State, prior: State?): State
	return {
		tradeId = state.tradeId,
		expiresAt = state.expiresAt,
		players = state.players,
		phase = state.phase,
		revision = state.revision,
		offers = state.offers,
		locks = state.locks,
		confirms = state.confirms,
		sessions = if prior ~= nil then prior.sessions else nil,
		characters = if prior ~= nil then prior.characters else nil,
	}
end

local function create<P, Surface>(config: Parties.Config<P, Surface>, deps: Parties.Dependencies<P, Surface>)
	local parties = Parties.create(config, deps)
	local receipts = Receipts.create(config, deps)
	local profileFor = parties.profileFor
	local trades: { [string]: State } = {}
	local active: { [number]: string } = {}
	local inFlight: { [string]: boolean } = {}
	local recoverySessions: { [string]: { [number]: Context | false } } = {}
	local cancelRequested: { [string]: boolean } = {}
	local completed: { string } = {}

	local function recoveryCurrent(tradeId: string, participantId: number?): boolean
		for userId, context in recoverySessions[tradeId] or {} do
			if participantId ~= nil and userId ~= participantId then
				continue
			end
			local current = deps.contextFor(userId)
			if (context == false and current ~= nil) or (context ~= false and not sameSession(context, current)) then
				return false
			end
		end
		return true
	end

	local function commit(receipt: Receipt, userId: number, phase: string, effect: Effect<P>): Transfer.Result
		local transactionId = config.transactionId(receipt.tradeId, phase, userId)
		if not recoveryCurrent(receipt.tradeId, userId) then
			return { ok = false, outcome = "not_durable", reason = "session_replaced" }
		end
		local _, context = profileFor(userId)
		if context == nil or context.characterId ~= receipt.characters[userId] then
			return { ok = false, outcome = "not_durable", reason = "session_unavailable" }
		end
		return Transfer.settle(deps.contextFor, userId, context, true, function(): Transfer.Result
			return config.commit(deps.profiles, context, transactionId, effect)
		end)
	end

	local function clear(receipt: Receipt, userId: number): boolean
		return commit(receipt, userId, "clear", function(source): (P?, string?)
			return parties.settled(source, source, receipt.tradeId), nil
		end).ok
	end

	local function receiptProfile(receipt: Receipt, userId: number): P?
		local profile, context = profileFor(userId)
		return if context ~= nil and context.characterId == receipt.characters[userId] then profile else nil
	end

	local function live(state: State): boolean
		if state.sessions == nil then
			return false
		end
		for _, userId in state.players do
			if not sameSession(state.sessions[userId], deps.contextFor(userId)) then
				return false
			end
		end
		return true
	end

	local function finish(tradeId: string, state: State)
		trades[tradeId] = state
		if state.phase ~= "settled" and state.phase ~= "cancelled" then
			return
		end
		for _, userId in state.players do
			if active[userId] == tradeId then
				active[userId] = nil
			end
		end
		if table.find(completed, tradeId) == nil then
			local evicted = Ring.push(completed, tradeId, config.maxCompleted)
			if evicted ~= nil then
				trades[evicted] = nil
			end
		end
	end

	local function finishCancelled(tradeId: string, state: State?): State?
		if state == nil then
			return nil
		end
		local cancelled = table.clone(state)
		cancelled.phase = "cancelled"
		finish(tradeId, cancelled)
		return cancelled
	end

	local function release(receipt: Receipt): boolean
		local tradeId = receipt.tradeId
		for _, userId in receipt.players do
			local profile = receiptProfile(receipt, userId)
			if profile == nil or not config.recorded(profile, config.transactionId(tradeId, "hold", userId)) then
				continue
			end
			local refunded = commit(receipt, userId, "refund", function(source): (P?, string?)
				local updated, reason = parties.credit(source, receipt.offers[userId])
				return if updated ~= nil then parties.settled(updated, source, tradeId) else nil, reason
			end)
			if not refunded.ok then
				return false
			end
		end
		return true
	end

	local function clearResolved(receipt: Receipt): boolean
		for _, userId in receipt.players do
			local pointers = parties.pendingOf(receiptProfile(receipt, userId))
			if pointers[receipt.tradeId] ~= nil and not clear(receipt, userId) then
				return false
			end
		end
		return true
	end

	local function observe(tradeId: string): (State?, Receipt?, Result?)
		local state = trades[tradeId]
		local receipt, problem = receipts.read(tradeId)
		if not recoveryCurrent(tradeId) then
			return state, nil, refused("session_replaced", true)
		end
		if problem == nil and receipt ~= nil and not receipts.valid(receipt, tradeId, state) then
			problem = "receipt_invalid"
		end
		return state, receipt, if problem ~= nil then refused(problem, true) else nil
	end

	local function cancelPrepared(tradeId: string, state: State?, reason: string): Result
		local cancelled = receipts.enter(tradeId, "prepared", "cancelled")
		if cancelled == nil then
			return refused("cancel_pending", true)
		end
		local released = release(cancelled)
		finishCancelled(tradeId, state)
		return refused(reason, not released)
	end

	local function interruption(tradeId: string, receipt: Receipt): string?
		return if cancelRequested[tradeId]
			then "trade_cancelled"
			elseif deps.clock() >= receipt.expiresAt then "trade_expired"
			else nil
	end

	local function checked(tradeId: string, state: State?, receipt: Receipt?, missing: string): (Receipt?, Result?)
		if receipt == nil then
			return nil, refused(missing, true)
		end
		if not receipts.valid(receipt, tradeId, state) then
			return nil, refused("receipt_invalid", true)
		end
		return receipt, nil
	end

	local function prepare(tradeId: string, state: State): (Receipt?, Result?)
		local refusal: string? = if live(state) then parties.inadmissible(state) else "session_replaced"
		if refusal ~= nil then
			finishCancelled(tradeId, state)
			return nil, refused(refusal, false)
		end
		local receipt = receipts.write(tradeId, "prepared", function(previous: Receipt?): Receipt?
			if previous ~= nil then
				return nil
			end
			return {
				tradeId = tradeId,
				players = table.clone(state.players),
				offers = table.clone(state.offers),
				characters = assert(state.characters),
				revision = state.revision,
				expiresAt = state.expiresAt,
				phase = "prepared",
				grants = {},
			}
		end)
		return checked(tradeId, state, receipt, "receipt_unavailable")
	end

	local function hold(tradeId: string, state: State?, receipt: Receipt): (Receipt?, Result?)
		if state ~= nil and not live(state) then
			return nil, cancelPrepared(tradeId, state, "session_replaced")
		end
		if deps.clock() >= receipt.expiresAt or cancelRequested[tradeId] then
			local reason = if cancelRequested[tradeId] then "trade_cancelled" else "trade_expired"
			return nil, cancelPrepared(tradeId, state, reason)
		end
		for _, userId in receipt.players do
			if receiptProfile(receipt, userId) == nil then
				return nil, refused("session_unavailable", true)
			end
			local result = commit(receipt, userId, "hold", function(profile): (P?, string?)
				return parties.hold(profile, receipt.offers[userId], receipt)
			end)
			local interrupted = interruption(tradeId, receipt)
			if interrupted ~= nil then
				return nil, cancelPrepared(tradeId, state, interrupted)
			end
			if not result.ok then
				local cancelled = if result.outcome == "rejected"
					then receipts.enter(tradeId, "prepared", "cancelled")
					else nil
				if cancelled == nil then
					return nil, refused("hold_pending", true)
				end
				finishCancelled(tradeId, state)
				return nil, refused("hold_rejected", not release(cancelled))
			end
			if state ~= nil and not live(state) then
				return nil, cancelPrepared(tradeId, state, "session_replaced")
			end
		end
		return checked(tradeId, state, receipts.enter(tradeId, "prepared", "committed"), "commit_pending")
	end

	local function grant(tradeId: string, state: State?, committed: Receipt): (Receipt?, Result?)
		local receipt = committed
		for _, userId in committed.players do
			if receiptProfile(receipt, userId) == nil then
				continue
			end
			if receipt.grants[userId] ~= true then
				local incoming =
					receipt.offers[if userId == receipt.players[1] then receipt.players[2] else receipt.players[1]]
				local granted = commit(receipt, userId, "grant", function(profile): (P?, string?)
					return parties.credit(profile, incoming)
				end)
				if not granted.ok then
					return nil, refused("grant_pending", true)
				end
				local written = receipts.write(tradeId, "committed", function(current: Receipt?): Receipt?
					if current == nil or current.phase ~= "committed" then
						return nil
					end
					local updated = table.clone(current)
					updated.grants = table.clone(current.grants)
					updated.grants[userId] = true
					return updated
				end)
				if written == nil or written.grants[userId] ~= true then
					return nil, refused("grant_receipt_pending", true)
				end
				receipt = written
			end
			if not clear(receipt, userId) then
				return nil, refused("cleanup_pending", true)
			end
		end
		local latest = receipts.read(tradeId)
		if
			latest == nil
			or not receipts.valid(latest, tradeId, state)
			or latest.grants[latest.players[1]] ~= true
			or latest.grants[latest.players[2]] ~= true
		then
			return nil, refused("grant_pending", true)
		end
		return checked(tradeId, state, receipts.enter(tradeId, "committed", "resolved"), "resolve_pending")
	end

	local function settleOwned(tradeId: string): Result
		local state, receipt, refusal = observe(tradeId)
		if refusal ~= nil then
			return refusal
		end
		if receipt == nil then
			if state == nil then
				return refused("trade_unknown", false)
			elseif state.phase ~= "confirmed" then
				return refused("not_confirmed", false)
			end
			receipt, refusal = prepare(tradeId, state)
		end
		if receipt ~= nil and receipt.phase == "cancelled" then
			local released = release(receipt)
			finishCancelled(tradeId, state)
			return refused("trade_cancelled", not released)
		end
		if receipt ~= nil and receipt.phase == "prepared" then
			receipt, refusal = hold(tradeId, state, receipt)
		end
		if receipt ~= nil and receipt.phase == "committed" then
			receipt, refusal = grant(tradeId, state, receipt)
		end
		if receipt == nil then
			return refusal or refused("grant_pending", true)
		end
		if state ~= nil then
			local settled = config.exchange.settled(state)
			finish(tradeId, if settled ~= nil then hosted(settled, state) else state)
		end
		local cleared = clearResolved(receipt)
		return { ok = cleared, pending = not cleared, reason = if cleared then nil else "cleanup_pending" }
	end

	local function cancelOwned(tradeId: string): Result
		local state, receipt, refusal = observe(tradeId)
		if refusal ~= nil then
			return refusal
		end
		if receipt == nil then
			local cancelled = finishCancelled(tradeId, state)
			return if cancelled ~= nil then { ok = true, state = cancelled } else refused("trade_unknown")
		end
		if receipt.phase == "prepared" and receipts.enter(tradeId, "prepared", "cancelled") == nil then
			return refused("cancel_pending", true)
		end
		return settleOwned(tradeId)
	end

	local function participantsOf(tradeId: string, userId: number?): { number }?
		local state = trades[tradeId]
		if state ~= nil or userId == nil then
			return if state ~= nil then state.players else nil
		end
		local pointer = parties.pendingOf((profileFor(userId)))[tradeId]
		if type(pointer) == "table" and type(pointer.receipt) == "table" and pointer.receipt.players ~= nil then
			return pointer.receipt.players
		end
		local receipt = receipts.read(tradeId)
		return if receipt ~= nil and table.find(receipt.players, userId) ~= nil then receipt.players else nil
	end

	local function serialized(tradeId: string, operation: (string) -> Result, userId: number?): Result
		local participants = participantsOf(tradeId, userId)
		if participants == nil then
			return refused("session_unavailable", true)
		end
		local sessions: { [number]: Context | false } = {}
		for _, participant in participants do
			local context = deps.contextFor(participant)
			sessions[participant] = if context ~= nil then table.freeze(table.clone(context)) else false
		end
		recoverySessions[tradeId] = sessions
		inFlight[tradeId] = true
		local ok, result = pcall(operation, tradeId)
		inFlight[tradeId], recoverySessions[tradeId], cancelRequested[tradeId] = nil, nil, nil
		return if ok then result else refused("recovery_pending", true)
	end

	local function settle(tradeId: string, userId: number?): Result
		return if inFlight[tradeId] then refused("trade_busy", true) else serialized(tradeId, settleOwned, userId)
	end

	local function cancel(tradeId: string): Result
		if inFlight[tradeId] then
			cancelRequested[tradeId] = true
			return refused("cancel_pending", true)
		end
		return serialized(tradeId, cancelOwned)
	end

	local function admit(userId: number): Result
		local profile = profileFor(userId)
		if profile == nil then
			return refused("session_unavailable", true)
		end
		local pointers = config.account(profile).pending or {}
		if type(pointers) ~= "table" then
			return refused("pending_trades_invalid", true)
		end
		local outcomes: { [string]: Result } = {}
		for tradeId, pointer in pointers do
			if
				Value.identifier(tradeId, config.idLimit) == nil
				or type(pointer) ~= "table"
				or pointer.tradeId ~= tradeId
				or type(pointer.receipt) ~= "table"
				or not receipts.valid(config.receipts.project(pointer.receipt), tradeId, nil)
				or (pointer.receipt.players[1] ~= userId and pointer.receipt.players[2] ~= userId)
			then
				return refused("pending_trade_invalid", true)
			end
			outcomes[tradeId] = settle(tradeId, userId)
		end
		return { ok = true, outcomes = outcomes }
	end

	return {
		parties = parties,
		receipts = receipts,
		trades = trades,
		active = active,
		live = live,
		finish = finish,
		settle = settle,
		cancel = cancel,
		admit = admit,
	}
end

return table.freeze({ hosted = hosted, refused = refused, create = create })
