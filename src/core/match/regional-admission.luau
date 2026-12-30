--!strict
--!native

local Atomic = require("../../kernel/store")
local Codec = require("../../kernel/codec")
local Read = require("../internal/read")
local Result = require("../../kernel/result")
local States = require("./internal/regional-state")
local Transactor = require("./internal/record-transactor")
local Value = require("../../kernel/value")

export type Config = States.Config
export type Ticket = States.Ticket
export type Request = States.Request
export type Authority = States.Authority
export type Server = States.Server
export type SlotState = States.SlotState
export type Slot = States.Slot
export type Route = States.Route
export type State = States.State
export type Change = Result.Result<State>
export type Rules = {
	read empty: () -> State,
	read copy: Codec.Decoder<State>,
	read allocate: (State, Authority, matchmakingType: string, allocationId: string, now: number) -> Change,
	read open: (
		State,
		allocationId: string,
		accessCode: string,
		privateServerId: string,
		now: number
	) -> Change,
	read reserve: (State, Authority, request: Request, now: number) -> Change,
	read assign: (State, server: Server) -> Change,
	read claim: (State, Authority, server: Server, ticket: Ticket, now: number) -> Change,
	read restore: (State, Authority, server: Server, ticket: Ticket, now: number) -> Change,
	read renew: (State, Authority, server: Server, now: number) -> Change,
	read depart: (
		State,
		Authority,
		server: Server,
		ticket: Ticket,
		deliberate: boolean,
		now: number
	) -> Change,
	read cancel: (State, ticket: Ticket) -> Change,
	read reconnect: (State, Authority, server: Server, userId: number, now: number) -> Change,
	read ticketOf: (State, userId: number) -> Ticket?,
}
export type Records<R> = {
	read copy: Codec.Decoder<R>,
	read create: (allocationId: string) -> R,
	read view: (R) -> (State?, Authority),
	read install: (R, State) -> R,
}
export type Deps<R> = {
	read key: string,
	read store: Atomic.Writer,
	read records: Records<R>,
	read clock: () -> number,
	read id: () -> string,
	read reserveServer: () -> (string, string),
	read sleep: (number) -> (),
	read retrySeconds: number,
	read maxAttempts: number,
}
export type Grant<R> = { read record: R, read accessCode: string, read privateServerId: string }
export type Handle<R> = {
	read reserve: (Request) -> Result.Result<Grant<R>>,
	read assign: (Server) -> Result.Result<R>,
	read claim: (Ticket, Server) -> Result.Result<R>,
	read restore: (Ticket, Server) -> Result.Result<R>,
	read renew: (Server) -> Result.Result<R>,
	read depart: (Ticket, Server, deliberate: boolean) -> Result.Result<R>,
	read cancel: (Ticket) -> Result.Result<R>,
	read reconnect: (userId: number, Server) -> Result.Result<Ticket>,
}

local MAX = 9007199254740991
local Admission = {}

local function matches(slot: Slot, ticket: Ticket): boolean
	return slot.characterId == ticket.characterId and slot.routeId == ticket.routeId and slot.fence == ticket.fence
end

function Admission.rules(config: Config): Rules
	config = table.freeze(table.clone(config))
	local bounds: { [string]: number } = {
		placeId = config.placeId,
		capacity = config.capacity,
		partyLimit = config.partyLimit,
		idLimit = config.idLimit,
		reservationSeconds = config.reservationSeconds,
		partySeconds = config.partySeconds,
		reconnectSeconds = config.reconnectSeconds,
		allocationSeconds = config.allocationSeconds,
		bootSeconds = config.bootSeconds,
	}
	for name, value in bounds do
		assert(Value.whole(value, 1, MAX) ~= nil, "invalid regional " .. name)
	end
	assert(config.partyLimit <= config.capacity, "a party must fit the region")
	local states = States(config)
	local opaque, fork, sweep, commit = states.opaque, states.fork, states.sweep, states.commit

	local function empty(): State
		return { capacity = config.capacity, revision = 0, slots = {}, route = { placeId = config.placeId } }
	end

	local function validTicket(ticket: Ticket): boolean
		return Value.whole(ticket.userId, 1, MAX) ~= nil
			and opaque(ticket.characterId) ~= nil
			and opaque(ticket.routeId) ~= nil
			and Value.whole(ticket.fence, 1, MAX) ~= nil
	end

	local function owned(
		current: State,
		authority: Authority,
		server: Server,
		now: number,
		apply: (State) -> Change
	): Change
		local refused = states.ownership(current, authority, server, now)
		if refused ~= nil then
			return Result.fail(refused)
		end
		return apply(sweep(current, authority, now))
	end

	local function reserve(current: State, authority: Authority, request: Request, now: number): Change
		if not validTicket(request) or opaque(request.matchmakingType) == nil or opaque(request.partyId) == nil then
			return Result.fail("request_invalid")
		end
		local members = states.rosterOf(request)
		if members == nil then
			return Result.fail("roster_invalid")
		end
		if current.route.accessCode == nil or states.abandoned(current, authority, now) then
			return Result.fail("route_unavailable")
		end
		if current.route.matchmakingType ~= request.matchmakingType then
			return Result.fail("matchmaking_mismatch")
		end
		local state = sweep(current, authority, now)
		local refused = states.place(state, authority.fence, request, members, now)
		return if refused ~= nil then Result.fail(refused) else commit(state)
	end

	local function assign(current: State, server: Server): Change
		local refused = states.assignment(current, server)
		return if refused ~= nil then Result.fail(refused) else Result.ok(current)
	end

	local function claim(current: State, authority: Authority, server: Server, ticket: Ticket, now: number): Change
		if not validTicket(ticket) then
			return Result.fail("request_invalid")
		end
		local self = tostring(ticket.userId)
		local held = current.slots[self]
		if
			held ~= nil
			and held.state == "active"
			and held.ownerFence == authority.fence
			and not held.cancelled
			and matches(held, ticket)
		then
			local refused = states.ownership(current, authority, server, now)
			return if refused ~= nil then Result.fail(refused) else Result.ok(current)
		end
		return owned(current, authority, server, now, function(state: State): Change
			local slot = state.slots[self]
			if slot == nil then
				return Result.fail(if current.slots[self] ~= nil then "reservation_expired" else "reservation_absent")
			elseif slot.cancelled then
				return Result.fail("reservation_cancelled")
			elseif not matches(slot, ticket) then
				return Result.fail("reservation_mismatch")
			elseif slot.state == "active" then
				return Result.ok(current)
			end
			slot.state, slot.ownerFence, slot.ownerExpiresAt = "active", authority.fence, authority.expiresAt
			return commit(state)
		end)
	end

	local function restore(current: State, authority: Authority, server: Server, ticket: Ticket, now: number): Change
		if not validTicket(ticket) then
			return Result.fail("request_invalid")
		end
		return owned(current, authority, server, now, function(state: State): Change
			local self = tostring(ticket.userId)
			local slot = state.slots[self]
			if slot ~= nil then
				return if slot.state == "active" and matches(slot, ticket)
					then Result.ok(current)
					else Result.fail("reservation_conflict")
			end
			if Read.count(state.slots) >= state.capacity then
				return Result.fail("capacity_unavailable")
			end
			state.slots[self] = {
				state = "active",
				expiresAt = now + config.partySeconds,
				partyExpiresAt = now + config.partySeconds,
				partyId = "solo:" .. self,
				roster = self,
				characterId = ticket.characterId,
				routeId = ticket.routeId,
				fence = ticket.fence,
				ownerFence = authority.fence,
				ownerExpiresAt = authority.expiresAt,
			}
			return commit(state)
		end)
	end

	local function renew(current: State, authority: Authority, server: Server, now: number): Change
		return owned(current, authority, server, now, function(state: State): Change
			for _, slot in state.slots do
				if slot.state == "active" then
					slot.ownerExpiresAt = authority.expiresAt
				end
			end
			return commit(state)
		end)
	end

	local function depart(
		current: State,
		authority: Authority,
		server: Server,
		ticket: Ticket,
		deliberate: boolean,
		now: number
	): Change
		local refused = states.ownership(current, authority, server, now)
		if refused ~= nil then
			return Result.fail(refused)
		end
		local self = tostring(ticket.userId)
		local held = current.slots[self]
		if held == nil then
			return Result.ok(current)
		end
		if not matches(held, ticket) or (held.state ~= "reserved" and held.ownerFence ~= authority.fence) then
			return Result.fail("binding_mismatch")
		end
		if not deliberate and held.state ~= "active" then
			return Result.ok(current)
		end
		local state = fork(current)
		local slot = state.slots[self]
		if slot.state == "reserved" then
			slot.cancelled = true
		elseif deliberate then
			state.slots[self] = nil
		else
			slot.state, slot.expiresAt = "reconnect", now + config.reconnectSeconds
		end
		return commit(state)
	end

	local function cancel(current: State, ticket: Ticket): Change
		local self = tostring(ticket.userId)
		local slot = current.slots[self]
		if slot == nil or (slot.cancelled and matches(slot, ticket)) then
			return Result.ok(current)
		end
		if slot.state == "active" or not matches(slot, ticket) then
			return Result.fail("arrival_ambiguous")
		end
		local state = fork(current)
		state.slots[self].cancelled = true
		return commit(state)
	end

	local function ticketOf(state: State, userId: number): Ticket?
		local slot = state.slots[tostring(userId)]
		if slot == nil or slot.characterId == nil or slot.routeId == nil or slot.fence == nil then
			return nil
		end
		return { userId = userId, characterId = slot.characterId, routeId = slot.routeId, fence = slot.fence }
	end

	local function reconnect(current: State, authority: Authority, server: Server, userId: number, now: number): Change
		return owned(current, authority, server, now, function(state: State): Change
			local slot = state.slots[tostring(userId)]
			if slot == nil or slot.state ~= "reconnect" or slot.cancelled then
				return Result.fail("reconnect_missing")
			end
			return commit(state)
		end)
	end

	return table.freeze({
		empty = empty,
		copy = states.copy,
		allocate = states.allocate,
		open = states.open,
		reserve = reserve,
		assign = assign,
		claim = claim,
		restore = restore,
		renew = renew,
		depart = depart,
		cancel = cancel,
		reconnect = reconnect,
		ticketOf = ticketOf,
	})
end

function Admission.host<R>(rules: Rules, deps: Deps<R>): Handle<R>
	assert(Value.nonempty(deps.key), "invalid regional key")
	assert(Value.whole(deps.maxAttempts, 1, 1000) ~= nil, "invalid regional attempts")
	assert(Value.finite(deps.retrySeconds) and deps.retrySeconds >= 0, "invalid regional retry delay")
	local records = deps.records
	local transactor = Transactor(deps, Atomic.transactor(deps.store, deps.clock))

	local retrying, transact = transactor.retrying, transactor.transact

	local function update(change: (State, Authority, number) -> Change): Result.Result<R>
		return transact(function(state: State?, authority: Authority, now: number): Change
			return if state == nil then Result.fail("route_unavailable") else change(state, authority, now)
		end)
	end

	local function ensureRoute(matchmakingType: string): Result.Result<R>
		local allocationId = deps.id()
		local obtained = retrying("allocation_pending", function(): Result.Result<R>
			return transact(function(state: State?, authority: Authority, now: number): Change
				return rules.allocate(state or rules.empty(), authority, matchmakingType, allocationId, now)
			end, function(): R
				return records.create(allocationId)
			end)
		end)
		if not obtained.ok then
			return obtained
		end
		local state = records.view(obtained.value)
		if state ~= nil and state.route.accessCode ~= nil then
			return obtained
		end
		local called, accessCode, privateServerId = pcall(deps.reserveServer)
		if not called then
			return Result.fail("allocation_unavailable")
		end
		return update(function(current: State, _authority: Authority, now: number): Change
			return rules.open(current, allocationId, accessCode, privateServerId, now)
		end)
	end

	local function reserve(request: Request): Result.Result<Grant<R>>
		local function attempt(): Result.Result<R>
			return update(function(state: State, authority: Authority, now: number): Change
				return rules.reserve(state, authority, request, now)
			end)
		end
		local outcome = attempt()
		if not outcome.ok and (outcome.reason == "route_unavailable" or outcome.reason == "region_missing") then
			local route = ensureRoute(request.matchmakingType)
			if not route.ok then
				return Result.fail(route.reason)
			end
			outcome = attempt()
		end
		if not outcome.ok then
			return Result.fail(outcome.reason)
		end
		local state = records.view(outcome.value)
		local route = if state ~= nil then state.route else nil
		if route == nil or route.accessCode == nil or route.privateServerId == nil then
			return Result.fail("route_unavailable")
		end
		return Result.ok({
			record = outcome.value,
			accessCode = route.accessCode,
			privateServerId = route.privateServerId,
		})
	end

	return table.freeze({
		reserve = reserve,
		assign = function(server: Server): Result.Result<R>
			return update(function(state: State): Change
				return rules.assign(state, server)
			end)
		end,
		claim = function(ticket: Ticket, server: Server): Result.Result<R>
			return update(function(state: State, authority: Authority, now: number): Change
				return rules.claim(state, authority, server, ticket, now)
			end)
		end,
		restore = function(ticket: Ticket, server: Server): Result.Result<R>
			return update(function(state: State, authority: Authority, now: number): Change
				return rules.restore(state, authority, server, ticket, now)
			end)
		end,
		renew = function(server: Server): Result.Result<R>
			return update(function(state: State, authority: Authority, now: number): Change
				return rules.renew(state, authority, server, now)
			end)
		end,
		depart = function(ticket: Ticket, server: Server, deliberate: boolean): Result.Result<R>
			return update(function(state: State, authority: Authority, now: number): Change
				return rules.depart(state, authority, server, ticket, deliberate, now)
			end)
		end,
		cancel = function(ticket: Ticket): Result.Result<R>
			return update(function(state: State): Change
				return rules.cancel(state, ticket)
			end)
		end,
		reconnect = function(userId: number, server: Server): Result.Result<Ticket>
			local outcome = update(function(state: State, authority: Authority, now: number): Change
				return rules.reconnect(state, authority, server, userId, now)
			end)
			if not outcome.ok then
				return Result.fail(outcome.reason)
			end
			local state = records.view(outcome.value)
			local ticket = if state ~= nil then rules.ticketOf(state, userId) else nil
			return if ticket == nil then Result.fail("reconnect_missing") else Result.ok(ticket)
		end,
	})
end

return table.freeze(Admission)
