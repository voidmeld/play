--!strict
--!native

local Read = require("../../internal/read")
local Result = require("../../../kernel/result")
local Value = require("../../../kernel/value")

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

type Change = Result.Result<State>

local MAX = 9007199254740991
local SLOT_STATES: { [string]: SlotState } = { reserved = "reserved", active = "active", reconnect = "reconnect" }
local need, check = Read.need, Read.check

local function fork(state: State): State
	local slots: { [string]: Slot } = table.clone(state.slots)
	for userId, slot in slots do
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

return function(config: Config)
	local function opaque(value: unknown): string?
		return Value.opaque(value, config.idLimit)
	end

	local function readSlot(value: unknown): Slot
		local row = need(Value.raw(value))
		local state = need(Read.lookup(SLOT_STATES, row.state))
		local slot: Slot = {
			state = state,
			expiresAt = need(Value.whole(row.expiresAt, 0, MAX)),
			partyExpiresAt = need(Value.whole(row.partyExpiresAt, 0, MAX)),
			partyId = need(opaque(row.partyId)),
			roster = need(Value.opaque(row.roster, config.partyLimit * 17)),
			cancelled = if row.cancelled == true then true else nil,
		}
		if row.characterId ~= nil or state ~= "reserved" then
			slot.characterId, slot.routeId = need(opaque(row.characterId)), need(opaque(row.routeId))
			slot.fence = need(Value.whole(row.fence, 1, MAX))
		end
		if state ~= "reserved" then
			slot.ownerFence = need(Value.whole(row.ownerFence, 1, MAX))
			slot.ownerExpiresAt = need(Value.whole(row.ownerExpiresAt, 0, MAX))
		end
		return slot
	end

	local function readRoute(source: Value.Raw): Route
		return {
			placeId = config.placeId,
			allocationId = Read.optText(source.allocationId, config.idLimit),
			allocationExpiry = Read.optWhole(source.allocationExpiry, 0, MAX),
			matchmakingType = Read.optText(source.matchmakingType, config.idLimit),
			accessCode = Read.optText(source.accessCode, config.idLimit),
			privateServerId = Read.optText(source.privateServerId, config.idLimit),
		}
	end

	local function copy(raw: unknown): (State?, string?)
		local source = Value.raw(raw)
		if source == nil then
			return nil, "admission_invalid"
		end
		if source.capacity ~= config.capacity then
			return nil, "capacity_mismatch"
		end
		local rawRoute = Value.raw(source.route)
		if rawRoute == nil or rawRoute.placeId ~= config.placeId then
			return nil, "route_place_mismatch"
		end
		local revision, rows = Value.whole(source.revision, 0, MAX - 1), Value.raw(source.slots)
		local route = Read.from(rawRoute, readRoute)
		if revision == nil or rows == nil or route == nil then
			return nil, "admission_invalid"
		end
		local count = 0
		local slots = Read.from(rows, function(): { [string]: Slot }
			local decoded: { [string]: Slot } = {}
			for key, row in rows do
				local userId = need(if type(key) == "string" then key else nil)
				local id = need(Value.whole(tonumber(userId), 1, MAX))
				check(tostring(id) == userId)
				decoded[userId] = readSlot(row)
				count += 1
			end
			return decoded
		end)
		if slots == nil then
			return nil, "slot_invalid"
		elseif count > config.capacity then
			return nil, "capacity_exceeded"
		end
		return { capacity = config.capacity, revision = revision, slots = slots, route = route }, nil
	end

	local function sweep(current: State, authority: Authority, now: number): State
		local state = fork(current)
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
		return state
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

	local function place(state: State, ownerFence: number, request: Request, members: { string }, now: number): string?
		local slots, self = state.slots, tostring(request.userId)
		local roster = table.concat(members, ",")
		local total = 0
		for _, slot in slots do
			total += 1
			if slot.partyId == request.partyId and slot.partyExpiresAt > now and slot.roster ~= roster then
				return "party_roster_changed"
			end
		end
		for _, name in members do
			local slot = slots[name]
			if slot == nil then
				total += 1
			elseif slot.state == "reserved" and slot.partyId ~= request.partyId then
				return "slot_reserved"
			end
		end
		if total > state.capacity then
			return "capacity_unavailable"
		end
		local own = slots[self]
		if
			own ~= nil
			and own.state == "reconnect"
			and own.ownerFence ~= ownerFence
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
			return "already_present"
		end
		local older = request.fence < (slot.fence or 0)
		if slot.state == "reconnect" then
			if slot.characterId ~= request.characterId or older then
				return "character_mismatch"
			end
		elseif slot.characterId == request.characterId and slot.cancelled ~= true and older then
			return "binding_mismatch"
		end
		slot.characterId, slot.routeId, slot.fence = request.characterId, request.routeId, request.fence
		slot.cancelled = nil
		slot.expiresAt = math.max(slot.expiresAt, now + config.reservationSeconds)
		return nil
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
		local held, lost = current.route, abandoned(current, authority, now)
		if held.matchmakingType ~= nil and held.matchmakingType ~= matchmakingType then
			return Result.fail("matchmaking_mismatch")
		elseif held.accessCode ~= nil and not lost then
			return Result.ok(current)
		elseif held.allocationId ~= allocationId and (held.allocationExpiry or 0) > now then
			return Result.fail("allocation_pending")
		end
		local state = fork(current)
		if lost then
			state.route.accessCode, state.route.privateServerId, state.slots = nil, nil, {}
		end
		state.route.matchmakingType, state.route.allocationId = matchmakingType, allocationId
		state.route.allocationExpiry = now + config.allocationSeconds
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
		local held = current.route
		if held.allocationId ~= allocationId then
			return Result.fail("allocation_stale")
		elseif held.accessCode ~= nil then
			return if held.accessCode == accessCode and held.privateServerId == privateServerId
				then Result.ok(current)
				else Result.fail("allocation_stale")
		end
		local state = fork(current)
		state.route.accessCode, state.route.privateServerId = accessCode, privateServerId
		state.route.allocationExpiry = now + config.bootSeconds
		return commit(state)
	end

	return {
		opaque = opaque,
		copy = copy,
		fork = fork,
		sweep = sweep,
		commit = commit,
		rosterOf = rosterOf,
		place = place,
		allocate = allocate,
		open = open,
		abandoned = abandoned,
		assignment = assignment,
		ownership = ownership,
	}
end
