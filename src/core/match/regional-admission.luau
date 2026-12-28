--!strict
--!native

local Atomic = require("../../kernel/store")
local Codec = require("../../kernel/codec")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")

export type Config = {
	read placeId: number,
	read capacity: number,
	read partyLimit: number,
	read idLimit: number,
	read reservationSeconds: number,
	read partySeconds: number,
	read reconnectSeconds: number,
	read allocationSeconds: number,
	read bootSeconds: number,
}
export type Ticket = { read userId: number, read characterId: string, read routeId: string, read fence: number }
export type Request = Ticket & { read matchmakingType: string, read partyId: string, read members: { number } }
export type Authority = { read sessionId: string?, read fence: number, read expiresAt: number }
export type Server = {
	read privateServerId: string,
	read jobId: string,
	read matchmakingType: string,
	read fence: number,
}
export type SlotState = "reserved" | "active" | "reconnect"
export type Slot = {
	state: SlotState,
	expiresAt: number,
	partyExpiresAt: number,
	partyId: string,
	roster: string,
	characterId: string?,
	routeId: string?,
	fence: number?,
	cancelled: boolean?,
	ownerFence: number?,
	ownerExpiresAt: number?,
}
export type Route = {
	placeId: number,
	allocationId: string?,
	allocationExpiry: number?,
	matchmakingType: string?,
	accessCode: string?,
	privateServerId: string?,
}
export type State = { capacity: number, revision: number, slots: { [string]: Slot }, route: Route }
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

local function draft(state: State): State
	local slots: { [string]: Slot } = {}
	for userId, slot in state.slots do
		slots[userId] = table.clone(slot)
	end
	return { capacity = state.capacity, revision = state.revision, slots = slots, route = table.clone(state.route) }
end

local function commit(state: State): Change
	if state.revision >= MAX - 1 then
		return Result.fail("revision_max")
	end
	state.revision += 1
	return Result.ok(state)
end

local function count(slots: { [string]: Slot }): number
	local total = 0
	for _ in slots do
		total += 1
	end
	return total
end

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

	local function empty(): State
		return { capacity = config.capacity, revision = 0, slots = {}, route = { placeId = config.placeId } }
	end

	local function opaque(value: unknown): string?
		return Value.opaque(value, config.idLimit)
	end

	local function validTicket(ticket: Ticket): boolean
		return Value.whole(ticket.userId, 1, MAX) ~= nil
			and opaque(ticket.characterId) ~= nil
			and opaque(ticket.routeId) ~= nil
			and Value.whole(ticket.fence, 1, MAX) ~= nil
	end

	local function copySlot(userId: unknown, raw: unknown): Slot?
		local row = Value.raw(raw)
		if row == nil or type(userId) ~= "string" then
			return nil
		end
		local id = Value.whole(tonumber(userId), 1, MAX)
		local expiresAt = Value.whole(row.expiresAt, 0, MAX)
		local partyExpiresAt = Value.whole(row.partyExpiresAt, 0, MAX)
		local partyId, roster = opaque(row.partyId), Value.opaque(row.roster, config.partyLimit * 17)
		local state: SlotState? = if row.state == "reserved"
			then "reserved"
			elseif row.state == "active" then "active"
			elseif row.state == "reconnect" then "reconnect"
			else nil
		if
			id == nil
			or tostring(id) ~= userId
			or expiresAt == nil
			or partyExpiresAt == nil
			or partyId == nil
			or roster == nil
			or state == nil
		then
			return nil
		end
		local slot: Slot = {
			state = state,
			expiresAt = expiresAt,
			partyExpiresAt = partyExpiresAt,
			partyId = partyId,
			roster = roster,
			cancelled = if row.cancelled == true then true else nil,
		}
		if row.characterId ~= nil or state ~= "reserved" then
			slot.characterId, slot.routeId = opaque(row.characterId), opaque(row.routeId)
			slot.fence = Value.whole(row.fence, 1, MAX)
			if slot.characterId == nil or slot.routeId == nil or slot.fence == nil then
				return nil
			end
		end
		if state ~= "reserved" then
			slot.ownerFence = Value.whole(row.ownerFence, 1, MAX)
			slot.ownerExpiresAt = Value.whole(row.ownerExpiresAt, 0, MAX)
			if slot.ownerFence == nil or slot.ownerExpiresAt == nil then
				return nil
			end
		end
		return slot
	end

	local function copy(raw: unknown): (State?, string?)
		local source = Value.raw(raw)
		if source == nil then
			return nil, "admission_invalid"
		end
		if source.capacity ~= config.capacity then
			return nil, "capacity_mismatch"
		end
		local route = Value.raw(source.route)
		if route == nil or route.placeId ~= config.placeId then
			return nil, "route_place_mismatch"
		end
		local revision, rows = Value.whole(source.revision, 0, MAX - 1), Value.raw(source.slots)
		if revision == nil or rows == nil then
			return nil, "admission_invalid"
		end
		local expiry = Value.whole(route.allocationExpiry, 0, MAX)
		if route.allocationExpiry ~= nil and expiry == nil then
			return nil, "admission_invalid"
		end
		local ids: { [string]: string } = {}
		for _, name in { "allocationId", "matchmakingType", "accessCode", "privateServerId" } do
			if route[name] ~= nil then
				local id = opaque(route[name])
				if id == nil then
					return nil, "admission_invalid"
				end
				ids[name] = id
			end
		end
		local slots: { [string]: Slot } = {}
		for userId, row in rows do
			local slot = copySlot(userId, row)
			if slot == nil or type(userId) ~= "string" then
				return nil, "slot_invalid"
			end
			slots[userId] = slot
		end
		if count(slots) > config.capacity then
			return nil, "capacity_exceeded"
		end
		return {
			capacity = config.capacity,
			revision = revision,
			slots = slots,
			route = {
				placeId = config.placeId,
				allocationId = ids.allocationId,
				allocationExpiry = expiry,
				matchmakingType = ids.matchmakingType,
				accessCode = ids.accessCode,
				privateServerId = ids.privateServerId,
			},
		},
			nil
	end

	local function sweep(state: State, authority: Authority, now: number)
		for userId, slot in state.slots do
			if slot.state == "active" and (slot.ownerFence ~= authority.fence or authority.expiresAt <= now) then
				local ended = slot.ownerExpiresAt or 0
				if slot.ownerFence == authority.fence then
					ended = math.max(ended, authority.expiresAt)
				end
				slot.state, slot.expiresAt = "reconnect", ended + config.reconnectSeconds
			end
			if slot.state ~= "active" and slot.expiresAt <= now then
				state.slots[userId] = nil
			end
		end
	end

	local function abandoned(state: State, authority: Authority, now: number): boolean
		return authority.fence > 0
			and authority.expiresAt <= now
			and (state.route.allocationExpiry or 0) <= now
			and state.route.accessCode ~= nil
	end

	local function assignment(state: State, server: Server): string?
		local route = state.route
		if route.privateServerId == nil then
			return "route_unavailable"
		elseif server.privateServerId ~= route.privateServerId then
			return "private_server_mismatch"
		elseif opaque(server.jobId) == nil then
			return "server_job_mismatch"
		elseif server.matchmakingType ~= route.matchmakingType then
			return "matchmaking_mismatch"
		end
		return nil
	end

	local function ownership(state: State, authority: Authority, server: Server, now: number): string?
		local refused = assignment(state, server)
		if refused ~= nil then
			return refused
		elseif server.jobId ~= authority.sessionId then
			return "server_job_mismatch"
		elseif authority.fence <= 0 or server.fence ~= authority.fence then
			return "authority_fence_mismatch"
		elseif authority.expiresAt <= now then
			return "authority_lease_expired"
		end
		return nil
	end

	local function allocate(
		current: State,
		authority: Authority,
		matchmakingType: string,
		allocationId: string,
		now: number
	): Change
		if opaque(matchmakingType) == nil or opaque(allocationId) == nil then
			return Result.fail("request_invalid")
		end
		local state = draft(current)
		local route = state.route
		if route.matchmakingType ~= nil and route.matchmakingType ~= matchmakingType then
			return Result.fail("matchmaking_mismatch")
		end
		if abandoned(state, authority, now) then
			route.accessCode, route.privateServerId, state.slots = nil, nil, {}
		end
		if route.accessCode ~= nil then
			return Result.ok(current)
		end
		if route.allocationId ~= allocationId and (route.allocationExpiry or 0) > now then
			return Result.fail("allocation_pending")
		end
		route.matchmakingType, route.allocationId = matchmakingType, allocationId
		route.allocationExpiry = now + config.allocationSeconds
		return commit(state)
	end

	local function open(
		current: State,
		allocationId: string,
		accessCode: string,
		privateServerId: string,
		now: number
	): Change
		if opaque(accessCode) == nil or opaque(privateServerId) == nil then
			return Result.fail("allocation_invalid")
		end
		local state = draft(current)
		local route = state.route
		if route.allocationId ~= allocationId then
			return Result.fail("allocation_stale")
		end
		if route.accessCode ~= nil then
			return if route.accessCode == accessCode and route.privateServerId == privateServerId
				then Result.ok(current)
				else Result.fail("allocation_stale")
		end
		route.accessCode, route.privateServerId = accessCode, privateServerId
		route.allocationExpiry = now + config.bootSeconds
		return commit(state)
	end

	local function rosterOf(request: Request): { string }?
		local members = Value.dense(request.members, config.partyLimit)
		if members == nil then
			return nil
		end
		local names: { string } = {}
		for _, member in members do
			local id = Value.whole(member, 1, MAX)
			local name = tostring(id)
			if id == nil or table.find(names, name) ~= nil then
				return nil
			end
			table.insert(names, name)
		end
		table.sort(names)
		return if table.find(names, tostring(request.userId)) ~= nil then names else nil
	end

	local function reserve(current: State, authority: Authority, request: Request, now: number): Change
		if not validTicket(request) or opaque(request.matchmakingType) == nil or opaque(request.partyId) == nil then
			return Result.fail("request_invalid")
		end
		local members = rosterOf(request)
		if members == nil then
			return Result.fail("roster_invalid")
		end
		local state = draft(current)
		if state.route.accessCode == nil or abandoned(state, authority, now) then
			return Result.fail("route_unavailable")
		end
		if state.route.matchmakingType ~= request.matchmakingType then
			return Result.fail("matchmaking_mismatch")
		end
		sweep(state, authority, now)
		local slots, self = state.slots, tostring(request.userId)
		local roster = table.concat(members, ",")
		local total = count(slots)
		for _, slot in slots do
			if slot.partyId == request.partyId and slot.partyExpiresAt > now and slot.roster ~= roster then
				return Result.fail("party_roster_changed")
			end
		end
		for _, name in members do
			local slot = slots[name]
			if slot == nil then
				total += 1
			elseif slot.state == "reserved" and slot.partyId ~= request.partyId then
				return Result.fail("slot_reserved")
			end
		end
		if total > state.capacity then
			return Result.fail("capacity_unavailable")
		end
		local own = slots[self]
		if
			own ~= nil
			and own.state == "reconnect"
			and own.ownerFence ~= authority.fence
			and (own.characterId ~= request.characterId or request.fence < (own.fence or 0))
		then
			slots[self] = nil
		end
		for _, name in members do
			if slots[name] == nil then
				slots[name] = {
					state = "reserved",
					expiresAt = now + config.partySeconds,
					partyExpiresAt = now + config.partySeconds,
					partyId = request.partyId,
					roster = roster,
				}
			end
		end
		local slot = slots[self]
		if slot.state == "active" then
			return Result.fail("already_present")
		end
		local older = request.fence < (slot.fence or 0)
		if slot.state == "reconnect" then
			if slot.characterId ~= request.characterId or older then
				return Result.fail("character_mismatch")
			end
		elseif slot.characterId == request.characterId and slot.cancelled ~= true and older then
			return Result.fail("binding_mismatch")
		end
		slot.characterId, slot.routeId, slot.fence = request.characterId, request.routeId, request.fence
		slot.cancelled = nil
		slot.expiresAt = math.max(slot.expiresAt, now + config.reservationSeconds)
		return commit(state)
	end

	local function assign(current: State, server: Server): Change
		local refused = assignment(current, server)
		return if refused ~= nil then Result.fail(refused) else Result.ok(current)
	end

	local function claim(current: State, authority: Authority, server: Server, ticket: Ticket, now: number): Change
		if not validTicket(ticket) then
			return Result.fail("request_invalid")
		end
		local refused = ownership(current, authority, server, now)
		if refused ~= nil then
			return Result.fail(refused)
		end
		local state = draft(current)
		sweep(state, authority, now)
		local self = tostring(ticket.userId)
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
	end

	local function restore(current: State, authority: Authority, server: Server, ticket: Ticket, now: number): Change
		if not validTicket(ticket) then
			return Result.fail("request_invalid")
		end
		local refused = ownership(current, authority, server, now)
		if refused ~= nil then
			return Result.fail(refused)
		end
		local state = draft(current)
		sweep(state, authority, now)
		local self = tostring(ticket.userId)
		local slot = state.slots[self]
		if slot ~= nil then
			return if slot.state == "active" and matches(slot, ticket)
				then Result.ok(current)
				else Result.fail("reservation_conflict")
		end
		if count(state.slots) >= state.capacity then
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
	end

	local function renew(current: State, authority: Authority, server: Server, now: number): Change
		local refused = ownership(current, authority, server, now)
		if refused ~= nil then
			return Result.fail(refused)
		end
		local state = draft(current)
		sweep(state, authority, now)
		for _, slot in state.slots do
			if slot.state == "active" then
				slot.ownerExpiresAt = authority.expiresAt
			end
		end
		return commit(state)
	end

	local function depart(
		current: State,
		authority: Authority,
		server: Server,
		ticket: Ticket,
		deliberate: boolean,
		now: number
	): Change
		local refused = ownership(current, authority, server, now)
		if refused ~= nil then
			return Result.fail(refused)
		end
		local state = draft(current)
		local self = tostring(ticket.userId)
		local slot = state.slots[self]
		if slot == nil then
			return Result.ok(current)
		end
		if not matches(slot, ticket) or (slot.state ~= "reserved" and slot.ownerFence ~= authority.fence) then
			return Result.fail("binding_mismatch")
		end
		if slot.state == "reserved" then
			if not deliberate then
				return Result.ok(current)
			end
			slot.cancelled = true
		elseif deliberate then
			state.slots[self] = nil
		elseif slot.state == "active" then
			slot.state, slot.expiresAt = "reconnect", now + config.reconnectSeconds
		else
			return Result.ok(current)
		end
		return commit(state)
	end

	local function cancel(current: State, ticket: Ticket): Change
		local state = draft(current)
		local slot = state.slots[tostring(ticket.userId)]
		if slot == nil or (slot.cancelled and matches(slot, ticket)) then
			return Result.ok(current)
		end
		if slot.state == "active" or not matches(slot, ticket) then
			return Result.fail("arrival_ambiguous")
		end
		slot.cancelled = true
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
		local refused = ownership(current, authority, server, now)
		if refused ~= nil then
			return Result.fail(refused)
		end
		local state = draft(current)
		sweep(state, authority, now)
		local slot = state.slots[tostring(userId)]
		if slot == nil or slot.state ~= "reconnect" or slot.cancelled then
			return Result.fail("reconnect_missing")
		end
		return commit(state)
	end

	return table.freeze({
		empty = empty,
		copy = copy,
		allocate = allocate,
		open = open,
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
	local write = Atomic.transactor(deps.store, deps.clock)

	local function retrying<T>(pending: string, run: () -> Result.Result<T>): Result.Result<T>
		local outcome = run()
		for _ = 2, deps.maxAttempts do
			if outcome.ok or outcome.reason ~= pending then
				break
			end
			deps.sleep(deps.retrySeconds)
			outcome = run()
		end
		return outcome
	end

	local function decode(raw: unknown, create: (() -> R)?): Result.Result<R>
		if raw == nil then
			return if create ~= nil then Result.ok(create()) else Result.fail("region_missing")
		end
		local record, reason = records.copy(raw)
		return if record == nil then Result.fail(reason or "record_invalid") else Result.ok(record)
	end

	local function transact(change: (State?, Authority, number) -> Change, create: (() -> R)?): Result.Result<R>
		local outcome = retrying("write_pending", function(): Result.Result<Atomic.Readback>
			return write(deps.key, function(raw: unknown, now: number): (unknown, string?)
				local current = decode(raw, create)
				if not current.ok then
					return nil, current.reason
				end
				local record = current.value
				local state, authority = records.view(record)
				local changed = change(state, authority, now)
				if not changed.ok then
					return nil, changed.reason
				end
				return records.install(record, changed.value), nil
			end)
		end)
		if not outcome.ok then
			return Result.fail(outcome.reason)
		end
		return decode(outcome.value)
	end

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
