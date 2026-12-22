--!strict

local Value = require("../../kernel/value")

export type Config = {
	capacity: number,
	minimum: number,
	checkSeconds: number,
	maximumIdLength: number,
	teams: number?,
	checkGapSeconds: number?,
}
export type Check = { read id: number, read deadline: number, read accepted: { [string]: boolean } }
export type Launch = { read checkId: number, read at: number, read roster: { string }, read teams: { { string } }? }
export type State = {
	read members: { string },
	read ready: { [string]: boolean },
	read host: string?,
	read check: Check?,
	read launched: Launch?,
	read sequence: number,
	read revision: number,
	read beganAt: number?,
}
export type Outcome =
	{ read status: "idle" }
	| { read status: "waiting", read checkId: number, read deadline: number, read pending: { string } }
	| { read status: "launched", read launch: Launch }
	| { read status: "declined", read checkId: number, read memberId: string }
	| { read status: "expired", read checkId: number, read idle: { string } }
export type Step = { read state: State, read outcome: Outcome }
export type Refusal =
	"MEMBER_INVALID"
	| "ALREADY_MEMBER"
	| "FULL"
	| "NOT_MEMBER"
	| "NOT_HOST"
	| "BELOW_MINIMUM"
	| "CHECK_OPEN"
	| "LAUNCH_PENDING"
	| "CHECK_COOLDOWN"
	| "CHECK_STALE"
	| "CHECK_EXPIRED"
	| "STATE_INVALID"
	| "MEMBERS_INVALID"
	| "CHECK_INVALID"
	| "LAUNCH_INVALID"
export type API = {
	read empty: () -> State,
	read join: (state: State, memberId: string) -> (State?, Refusal?),
	read leave: (state: State, memberId: string) -> (State?, Refusal?),
	read setReady: (state: State, memberId: string, ready: boolean) -> (State?, Refusal?),
	read begin: (state: State, memberId: string, now: number) -> (State?, Refusal?),
	read respond: (
		state: State,
		memberId: string,
		checkId: number,
		accept: boolean,
		now: number
	) -> (Step?, Refusal?),
	read settle: (state: State, now: number) -> Step,
	read clearLaunch: (state: State, checkId: number) -> (State?, Refusal?),
	read copy: (raw: unknown) -> (State?, Refusal?),
}
type Draft = {
	members: { string },
	ready: { [string]: boolean },
	host: string?,
	check: Check?,
	launched: Launch?,
	sequence: number,
	revision: number,
	beganAt: number?,
}

local MAXIMUM_WHOLE = 2 ^ 53

local Lobby = {}

local function held<K, V>(source: { [K]: V }): { [K]: V }
	return if table.isfrozen(source) then source else table.freeze(table.clone(source))
end

local function draft(state: State): Draft
	return {
		members = state.members,
		ready = state.ready,
		host = state.host,
		check = state.check,
		launched = state.launched,
		sequence = state.sequence,
		revision = state.revision + 1,
		beganAt = state.beganAt,
	}
end

local function step(state: State, outcome: Outcome): Step
	return table.freeze({ state = state, outcome = table.freeze(outcome) })
end

local function waitingFor(check: Check, pending: { string }): Outcome
	return { status = "waiting", checkId = check.id, deadline = check.deadline, pending = table.freeze(pending) }
end

function Lobby.rules(config: Config): API
	assert(Value.whole(config.capacity, 1, math.huge) ~= nil, "invalid lobby capacity")
	assert(Value.whole(config.minimum, 1, config.capacity) ~= nil, "invalid lobby minimum")
	assert(Value.finite(config.checkSeconds) and config.checkSeconds > 0, "invalid ready check duration")
	assert(Value.whole(config.maximumIdLength, 1, math.huge) ~= nil, "invalid lobby id length")
	local teamCount = config.teams
	assert(teamCount == nil or Value.whole(teamCount, 1, config.minimum) ~= nil, "invalid lobby team count")
	local checkGap = if config.checkGapSeconds ~= nil then config.checkGapSeconds else 0
	assert(Value.finite(checkGap) and checkGap >= 0, "invalid ready check gap")
	local capacity, minimum, checkSeconds, idLength =
		config.capacity, config.minimum, config.checkSeconds, config.maximumIdLength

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

	local function record(checkId: number, at: number, members: { string }): Launch
		local roster = table.freeze(table.clone(members))
		return table.freeze({ checkId = checkId, at = at, roster = roster, teams = assign(roster) })
	end

	local function seal(result: Draft): State
		result.members = held(result.members)
		result.ready = held(result.ready)
		local check, launched = result.check, result.launched
		if check ~= nil and not table.isfrozen(check) then
			result.check = table.freeze({ id = check.id, deadline = check.deadline, accepted = held(check.accepted) })
		end
		if launched ~= nil and not table.isfrozen(launched) then
			result.launched = record(launched.checkId, launched.at, launched.roster)
		end
		return table.freeze(result)
	end

	local function pending(members: { string }, check: Check): { string }
		local waiting: { string } = {}
		for _, memberId in members do
			if check.accepted[memberId] ~= true then
				table.insert(waiting, memberId)
			end
		end
		return waiting
	end

	local function launch(state: State, ready: { [string]: boolean }, check: Check, now: number): Step
		local made = record(check.id, now, state.members)
		local result = draft(state)
		result.ready = ready
		result.check = nil
		result.launched = made
		return step(seal(result), { status = "launched", launch = made })
	end

	local function empty(): State
		local members: { string } = {}
		local ready: { [string]: boolean } = {}
		return table.freeze({ members = table.freeze(members), ready = table.freeze(ready), sequence = 0, revision = 0 })
	end

	local function join(state: State, memberId: string): (State?, Refusal?)
		if Value.opaque(memberId, idLength) == nil then
			return nil, "MEMBER_INVALID"
		end
		if state.ready[memberId] ~= nil then
			return nil, "ALREADY_MEMBER"
		end
		if state.check ~= nil then
			return nil, "CHECK_OPEN"
		end
		if #state.members >= capacity then
			return nil, "FULL"
		end
		local members = table.clone(state.members)
		table.insert(members, memberId)
		local ready = table.clone(state.ready)
		ready[memberId] = false
		local result = draft(state)
		result.members = table.freeze(members)
		result.ready = table.freeze(ready)
		result.host = members[1]
		return seal(result), nil
	end

	local function leave(state: State, memberId: string): (State?, Refusal?)
		local index = table.find(state.members, memberId)
		if index == nil then
			return nil, "NOT_MEMBER"
		end
		local members = table.clone(state.members)
		table.remove(members, index)
		local ready = table.clone(state.ready)
		ready[memberId] = nil
		local result = draft(state)
		result.members = table.freeze(members)
		result.ready = table.freeze(ready)
		result.host = members[1]
		result.check = nil
		return seal(result), nil
	end

	local function setReady(state: State, memberId: string, ready: boolean): (State?, Refusal?)
		local current = state.ready[memberId]
		if current == nil then
			return nil, "NOT_MEMBER"
		end
		local flag = ready == true
		if current == flag then
			return state, nil
		end
		local flags = table.clone(state.ready)
		flags[memberId] = flag
		local result = draft(state)
		result.ready = table.freeze(flags)
		local check = state.check
		if not flag and check ~= nil and check.accepted[memberId] == true then
			local accepted = table.clone(check.accepted)
			accepted[memberId] = nil
			result.check = table.freeze({ id = check.id, deadline = check.deadline, accepted = table.freeze(accepted) })
		end
		return seal(result), nil
	end

	local function begin(state: State, memberId: string, now: number): (State?, Refusal?)
		assert(Value.finite(now), "invalid time")
		if state.ready[memberId] == nil then
			return nil, "NOT_MEMBER"
		end
		if state.host ~= memberId then
			return nil, "NOT_HOST"
		end
		if state.check ~= nil then
			return nil, "CHECK_OPEN"
		end
		if state.launched ~= nil then
			return nil, "LAUNCH_PENDING"
		end
		if #state.members < minimum then
			return nil, "BELOW_MINIMUM"
		end
		local beganAt = state.beganAt
		if checkGap > 0 and beganAt ~= nil and now < beganAt + checkGap then
			return nil, "CHECK_COOLDOWN"
		end
		local flags = table.clone(state.ready)
		flags[memberId] = true
		local accepted: { [string]: boolean } = { [memberId] = true }
		local result = draft(state)
		result.sequence = state.sequence + 1
		result.beganAt = now
		result.ready = table.freeze(flags)
		result.check =
			table.freeze({ id = result.sequence, deadline = now + checkSeconds, accepted = table.freeze(accepted) })
		return seal(result), nil
	end

	local function respond(
		state: State,
		memberId: string,
		checkId: number,
		accept: boolean,
		now: number
	): (Step?, Refusal?)
		assert(Value.finite(now), "invalid time")
		local launched = state.launched
		if launched ~= nil and launched.checkId == checkId and table.find(launched.roster, memberId) ~= nil then
			return step(state, { status = "launched", launch = launched }), nil
		end
		if state.ready[memberId] == nil then
			return nil, "NOT_MEMBER"
		end
		local check = state.check
		if check == nil or check.id ~= checkId then
			return nil, "CHECK_STALE"
		end
		if now >= check.deadline then
			return nil, "CHECK_EXPIRED"
		end
		if not accept then
			local flags = table.clone(state.ready)
			flags[memberId] = false
			local result = draft(state)
			result.ready = table.freeze(flags)
			result.check = nil
			return step(seal(result), { status = "declined", checkId = check.id, memberId = memberId }), nil
		end
		local repeated = check.accepted[memberId] == true
		local open, flags = check, state.ready
		if not repeated then
			local accepted = table.clone(check.accepted)
			accepted[memberId] = true
			open = table.freeze({ id = check.id, deadline = check.deadline, accepted = table.freeze(accepted) })
			local marked = table.clone(state.ready)
			marked[memberId] = true
			flags = table.freeze(marked)
		end
		local waiting = pending(state.members, open)
		if #waiting == 0 then
			return launch(state, flags, open, now), nil
		end
		if repeated then
			return step(state, waitingFor(open, waiting)), nil
		end
		local result = draft(state)
		result.ready = flags
		result.check = open
		return step(seal(result), waitingFor(open, waiting)), nil
	end

	local function settle(state: State, now: number): Step
		assert(Value.finite(now), "invalid time")
		local check = state.check
		if check == nil then
			local launched = state.launched
			if launched ~= nil then
				return step(state, { status = "launched", launch = launched })
			end
			return step(state, { status = "idle" })
		end
		local waiting = pending(state.members, check)
		if #waiting == 0 then
			return launch(state, state.ready, check, now)
		end
		if now < check.deadline then
			return step(state, waitingFor(check, waiting))
		end
		local flags = table.clone(state.ready)
		for _, memberId in waiting do
			flags[memberId] = false
		end
		local result = draft(state)
		result.ready = table.freeze(flags)
		result.check = nil
		return step(seal(result), { status = "expired", checkId = check.id, idle = table.freeze(waiting) })
	end

	local function clearLaunch(state: State, checkId: number): (State?, Refusal?)
		local launched = state.launched
		if launched == nil or launched.checkId ~= checkId then
			return nil, "CHECK_STALE"
		end
		local result = draft(state)
		result.launched = nil
		return seal(result), nil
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

	local function copyCheck(raw: unknown, members: { string }, ready: { [string]: boolean }, sequence: number): Check?
		local data = Value.record(raw, { id = true, deadline = true, accepted = true }, true)
		if data == nil or #members < minimum or sequence < 1 or data.id ~= sequence then
			return nil
		end
		local deadline = data.deadline
		if type(deadline) ~= "number" or not Value.finite(deadline) then
			return nil
		end
		if Value.hasMetatable(data.accepted) then
			return nil
		end
		local marks = Value.raw(data.accepted)
		if marks == nil then
			return nil
		end
		local accepted: { [string]: boolean } = {}
		for key, mark in marks do
			if type(key) ~= "string" or ready[key] ~= true or mark ~= true then
				return nil
			end
			accepted[key] = true
		end
		return { id = sequence, deadline = deadline, accepted = accepted }
	end

	local function copyLaunch(raw: unknown, sequence: number): Launch?
		local data = Value.record(raw, { checkId = true, at = true, roster = true, teams = true })
		if data == nil then
			return nil
		end
		local checkId = Value.whole(data.checkId, 1, sequence)
		local at = data.at
		local roster = ids(data.roster, minimum)
		if checkId == nil or type(at) ~= "number" or not Value.finite(at) or roster == nil then
			return nil
		end
		local made = record(checkId, at, roster)
		local teams = made.teams
		if teams == nil then
			return if data.teams == nil then made else nil
		end
		local stored = Value.dense(data.teams, #teams)
		if stored == nil then
			return nil
		end
		for index, team in teams do
			local listed = Value.dense(stored[index], #team)
			if listed == nil then
				return nil
			end
			for position, memberId in team do
				if listed[position] ~= memberId then
					return nil
				end
			end
		end
		return made
	end

	local function copy(raw: unknown): (State?, Refusal?)
		local data = Value.record(raw, {
			members = true,
			ready = true,
			host = true,
			check = true,
			launched = true,
			sequence = true,
			revision = true,
			beganAt = true,
		})
		if data == nil then
			return nil, "STATE_INVALID"
		end
		local revision = Value.whole(data.revision, 0, MAXIMUM_WHOLE)
		local sequence = Value.whole(data.sequence, 0, MAXIMUM_WHOLE)
		if revision == nil or sequence == nil or (data.check ~= nil and data.launched ~= nil) then
			return nil, "STATE_INVALID"
		end
		local beganAt = data.beganAt
		if beganAt ~= nil and (type(beganAt) ~= "number" or not Value.finite(beganAt) or sequence < 1) then
			return nil, "STATE_INVALID"
		end
		local members = ids(data.members, 0)
		if members == nil or data.host ~= members[1] or Value.hasMetatable(data.ready) then
			return nil, "MEMBERS_INVALID"
		end
		local flags = Value.raw(data.ready)
		if flags == nil then
			return nil, "MEMBERS_INVALID"
		end
		local ready: { [string]: boolean } = {}
		local count = 0
		for key, flag in flags do
			if type(key) ~= "string" or type(flag) ~= "boolean" or table.find(members, key) == nil then
				return nil, "MEMBERS_INVALID"
			end
			ready[key] = flag
			count += 1
		end
		if count ~= #members then
			return nil, "MEMBERS_INVALID"
		end
		local state: Draft = {
			members = members,
			ready = ready,
			host = members[1],
			sequence = sequence,
			revision = revision,
			beganAt = beganAt,
		}
		if data.launched ~= nil then
			local launched = copyLaunch(data.launched, sequence)
			if launched == nil then
				return nil, "LAUNCH_INVALID"
			end
			state.launched = launched
		end
		if data.check ~= nil then
			local check = copyCheck(data.check, members, ready, sequence)
			if check == nil then
				return nil, "CHECK_INVALID"
			end
			state.check = check
		end
		return Value.freezeDeep(state), nil
	end

	return table.freeze({
		empty = empty,
		join = join,
		leave = leave,
		setReady = setReady,
		begin = begin,
		respond = respond,
		settle = settle,
		clearLaunch = clearLaunch,
		copy = copy,
	})
end

return table.freeze(Lobby)
