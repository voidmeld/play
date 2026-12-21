--!strict

local Value = require("../../kernel/value")

export type Config = {
	capacity: number,
	minimum: number,
	checkSeconds: number,
	maximumIdLength: number,
	teams: number?,
}
export type Check = { id: string, deadline: number, accepted: { [string]: boolean } }
export type Launch = { read checkId: string, read at: number, read roster: { string }, read teams: { { string } }? }
export type State = {
	members: { string },
	ready: { [string]: boolean },
	host: string?,
	check: Check?,
	launched: Launch?,
	revision: number,
}
export type Outcome =
	{ status: "idle" }
	| { status: "waiting", checkId: string, deadline: number, pending: { string } }
	| { status: "launched", launch: Launch }
	| { status: "declined", checkId: string, memberId: string }
	| { status: "expired", checkId: string, idle: { string } }
export type Step = { state: State, outcome: Outcome }
export type Refusal =
	"member_invalid"
	| "already_member"
	| "lobby_full"
	| "not_member"
	| "not_host"
	| "below_minimum"
	| "check_open"
	| "check_invalid"
	| "check_reused"
	| "check_stale"
	| "check_expired"
export type API = {
	read empty: () -> State,
	read join: (state: State, memberId: string) -> (State?, Refusal?),
	read leave: (state: State, memberId: string) -> (State?, Refusal?),
	read setReady: (state: State, memberId: string, ready: boolean) -> (State?, Refusal?),
	read begin: (state: State, memberId: string, checkId: string, now: number) -> (State?, Refusal?),
	read respond: (
		state: State,
		memberId: string,
		checkId: string,
		accept: boolean,
		now: number
	) -> (Step?, Refusal?),
	read settle: (state: State, now: number) -> Step,
	read copy: (raw: unknown) -> State?,
}

local MAXIMUM_REVISION = 2 ^ 53

local Lobby = {}

function Lobby.rules(config: Config): API
	assert(Value.whole(config.capacity, 1, math.huge) ~= nil, "invalid lobby capacity")
	assert(Value.whole(config.minimum, 1, config.capacity) ~= nil, "invalid lobby minimum")
	assert(Value.finite(config.checkSeconds) and config.checkSeconds > 0, "invalid ready check duration")
	assert(Value.whole(config.maximumIdLength, 1, math.huge) ~= nil, "invalid lobby id length")
	local teamCount = config.teams
	assert(teamCount == nil or Value.whole(teamCount, 1, config.minimum) ~= nil, "invalid lobby team count")
	local capacity, minimum, checkSeconds, idLength =
		config.capacity, config.minimum, config.checkSeconds, config.maximumIdLength

	local function advance(state: State): State
		local result = table.clone(state)
		result.revision = state.revision + 1
		return result
	end

	local function assign(roster: { string }): { { string } }?
		if teamCount == nil then
			return nil
		end
		local teams: { { string } } = {}
		for index = 1, teamCount do
			teams[index] = {}
		end
		for index, memberId in roster do
			table.insert(teams[(index - 1) % teamCount + 1], memberId)
		end
		for _, team in teams do
			table.freeze(team)
		end
		return table.freeze(teams)
	end

	local function pending(state: State, check: Check): { string }
		local waiting: { string } = {}
		for _, memberId in state.members do
			if check.accepted[memberId] ~= true then
				table.insert(waiting, memberId)
			end
		end
		return waiting
	end

	local function launch(state: State, check: Check, now: number): Step
		local roster = table.freeze(table.clone(state.members))
		local record: Launch = { checkId = check.id, at = now, roster = roster, teams = assign(roster) }
		table.freeze(record)
		local result = advance(state)
		result.check = nil
		result.launched = record
		return { state = result, outcome = { status = "launched", launch = record } }
	end

	local function empty(): State
		return { members = {}, ready = {}, revision = 0 }
	end

	local function join(state: State, memberId: string): (State?, Refusal?)
		if Value.opaque(memberId, idLength) == nil then
			return nil, "member_invalid"
		end
		if state.ready[memberId] ~= nil then
			return nil, "already_member"
		end
		if state.check ~= nil then
			return nil, "check_open"
		end
		if #state.members >= capacity then
			return nil, "lobby_full"
		end
		local result = advance(state)
		result.members = table.clone(state.members)
		table.insert(result.members, memberId)
		result.ready = table.clone(state.ready)
		result.ready[memberId] = false
		result.host = result.members[1]
		return result, nil
	end

	local function leave(state: State, memberId: string): (State?, Refusal?)
		local index = table.find(state.members, memberId)
		if index == nil then
			return nil, "not_member"
		end
		local result = advance(state)
		result.members = table.clone(state.members)
		table.remove(result.members, index)
		result.ready = table.clone(state.ready)
		result.ready[memberId] = nil
		result.host = result.members[1]
		result.check = nil
		return result, nil
	end

	local function setReady(state: State, memberId: string, ready: boolean): (State?, Refusal?)
		local current = state.ready[memberId]
		if current == nil then
			return nil, "not_member"
		end
		if current == ready then
			return state, nil
		end
		local result = advance(state)
		result.ready = table.clone(state.ready)
		result.ready[memberId] = ready
		return result, nil
	end

	local function begin(state: State, memberId: string, checkId: string, now: number): (State?, Refusal?)
		assert(Value.finite(now), "invalid time")
		if state.ready[memberId] == nil then
			return nil, "not_member"
		end
		if state.host ~= memberId then
			return nil, "not_host"
		end
		if state.check ~= nil then
			return nil, "check_open"
		end
		if Value.opaque(checkId, idLength) == nil then
			return nil, "check_invalid"
		end
		local launched = state.launched
		if launched ~= nil and launched.checkId == checkId then
			return nil, "check_reused"
		end
		if #state.members < minimum then
			return nil, "below_minimum"
		end
		local result = advance(state)
		result.ready = table.clone(state.ready)
		result.ready[memberId] = true
		result.check = { id = checkId, deadline = now + checkSeconds, accepted = { [memberId] = true } }
		return result, nil
	end

	local function respond(
		state: State,
		memberId: string,
		checkId: string,
		accept: boolean,
		now: number
	): (Step?, Refusal?)
		assert(Value.finite(now), "invalid time")
		local launched = state.launched
		if launched ~= nil and launched.checkId == checkId and table.find(launched.roster, memberId) ~= nil then
			return { state = state, outcome = { status = "launched", launch = launched } }, nil
		end
		if state.ready[memberId] == nil then
			return nil, "not_member"
		end
		local check = state.check
		if check == nil or check.id ~= checkId then
			return nil, "check_stale"
		end
		if now >= check.deadline then
			return nil, "check_expired"
		end
		if not accept then
			local result = advance(state)
			result.ready = table.clone(state.ready)
			result.ready[memberId] = false
			result.check = nil
			return { state = result, outcome = { status = "declined", checkId = checkId, memberId = memberId } }, nil
		end
		local marked = table.clone(state)
		marked.ready = table.clone(state.ready)
		marked.ready[memberId] = true
		local accepted = table.clone(check.accepted)
		accepted[memberId] = true
		local open: Check = { id = check.id, deadline = check.deadline, accepted = accepted }
		marked.check = open
		local waiting = pending(marked, open)
		if #waiting == 0 then
			return launch(marked, open, now), nil
		end
		if check.accepted[memberId] == true and state.ready[memberId] == true then
			return {
				state = state,
				outcome = { status = "waiting", checkId = checkId, deadline = check.deadline, pending = waiting },
			},
				nil
		end
		marked.revision = state.revision + 1
		return {
			state = marked,
			outcome = { status = "waiting", checkId = checkId, deadline = check.deadline, pending = waiting },
		},
			nil
	end

	local function settle(state: State, now: number): Step
		assert(Value.finite(now), "invalid time")
		local check = state.check
		if check == nil then
			local launched = state.launched
			if launched ~= nil then
				return { state = state, outcome = { status = "launched", launch = launched } }
			end
			return { state = state, outcome = { status = "idle" } }
		end
		local waiting = pending(state, check)
		if #waiting == 0 then
			return launch(state, check, now)
		end
		if now < check.deadline then
			return {
				state = state,
				outcome = { status = "waiting", checkId = check.id, deadline = check.deadline, pending = waiting },
			}
		end
		local result = advance(state)
		result.ready = table.clone(state.ready)
		for _, memberId in waiting do
			result.ready[memberId] = false
		end
		result.check = nil
		return { state = result, outcome = { status = "expired", checkId = check.id, idle = waiting } }
	end

	local function ids(raw: unknown, low: number): { string }?
		local list = Value.dense(raw, capacity)
		if list == nil or #list < low then
			return nil
		end
		local out: { string } = {}
		for _, entry in list do
			local id = Value.opaque(entry, idLength)
			if id == nil or table.find(out, id) ~= nil then
				return nil
			end
			table.insert(out, id)
		end
		return out
	end

	local function copyCheck(raw: unknown, members: { string }): Check?
		local data = Value.record(raw, { id = true, deadline = true, accepted = true }, true)
		if data == nil or #members < minimum then
			return nil
		end
		local id = Value.opaque(data.id, idLength)
		local deadline = data.deadline
		local marks = Value.raw(data.accepted)
		if id == nil or type(deadline) ~= "number" or not Value.finite(deadline) or marks == nil then
			return nil
		end
		if Value.hasMetatable(data.accepted) then
			return nil
		end
		local accepted: { [string]: boolean } = {}
		for key, mark in marks do
			if type(key) ~= "string" or table.find(members, key) == nil or mark ~= true then
				return nil
			end
			accepted[key] = true
		end
		return { id = id, deadline = deadline, accepted = accepted }
	end

	local function copyLaunch(raw: unknown): Launch?
		local data = Value.record(raw, { checkId = true, at = true, roster = true, teams = true })
		if data == nil then
			return nil
		end
		local checkId = Value.opaque(data.checkId, idLength)
		local at = data.at
		local roster = ids(data.roster, minimum)
		if checkId == nil or type(at) ~= "number" or not Value.finite(at) or roster == nil then
			return nil
		end
		local teams = assign(roster)
		if teams == nil then
			if data.teams ~= nil then
				return nil
			end
		else
			local stored = Value.dense(data.teams, #teams)
			if stored == nil or #stored ~= #teams then
				return nil
			end
			for index, team in teams do
				local listed = Value.dense(stored[index], #team)
				if listed == nil or #listed ~= #team then
					return nil
				end
				for position, memberId in team do
					if listed[position] ~= memberId then
						return nil
					end
				end
			end
		end
		local record: Launch = { checkId = checkId, at = at, roster = table.freeze(roster), teams = teams }
		table.freeze(record)
		return record
	end

	local function copy(raw: unknown): State?
		local data = Value.record(
			raw,
			{ members = true, ready = true, host = true, check = true, launched = true, revision = true }
		)
		if data == nil then
			return nil
		end
		local members = ids(data.members, 0)
		local flags = Value.raw(data.ready)
		local revision = Value.whole(data.revision, 0, MAXIMUM_REVISION)
		if members == nil or flags == nil or revision == nil or Value.hasMetatable(data.ready) then
			return nil
		end
		if data.host ~= members[1] then
			return nil
		end
		local ready: { [string]: boolean } = {}
		local count = 0
		for key, flag in flags do
			if type(key) ~= "string" or type(flag) ~= "boolean" or table.find(members, key) == nil then
				return nil
			end
			ready[key] = flag
			count += 1
		end
		if count ~= #members then
			return nil
		end
		local state: State = { members = members, ready = ready, host = members[1], revision = revision }
		if data.launched ~= nil then
			local launched = copyLaunch(data.launched)
			if launched == nil then
				return nil
			end
			state.launched = launched
		end
		if data.check ~= nil then
			local check = copyCheck(data.check, members)
			local launched = state.launched
			if check == nil or (launched ~= nil and launched.checkId == check.id) then
				return nil
			end
			state.check = check
		end
		return state
	end

	return table.freeze({
		empty = empty,
		join = join,
		leave = leave,
		setReady = setReady,
		begin = begin,
		respond = respond,
		settle = settle,
		copy = copy,
	})
end

return table.freeze(Lobby)
