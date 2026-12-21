--!strict

export type Gait = { name: string, speed: number }
export type Config = { gaits: { Gait }, settle: number }
export type Settle = { state: string?, since: number, last: number?, tally: { [string]: number } }

local function new(config: Config): Settle
	assert(#config.gaits > 0, "locomotion_needs_a_gait")
	for index = 2, #config.gaits do
		assert(config.gaits[index].speed > config.gaits[index - 1].speed, "locomotion_gaits_must_rise_in_speed")
	end
	assert(config.settle >= 0, "locomotion_settle_must_not_be_negative")
	return { state = nil, since = 0, last = nil, tally = {} }
end

local function classify(config: Config, speed: number): string
	local chosen = config.gaits[1].name
	for _, gait in config.gaits do
		if speed >= gait.speed then
			chosen = gait.name
		end
	end
	return chosen
end

local function settle(config: Config, state: Settle, candidate: string, now: number): string
	local last = state.last
	local dt = if last ~= nil then math.max(0, now - last) else 0
	state.last = now
	local current = state.state
	if current == nil or current == candidate or candidate == config.gaits[1].name then
		state.state, state.since = candidate, now
		table.clear(state.tally)
		return candidate
	end
	state.tally[candidate] = (state.tally[candidate] or 0) + dt
	if now - state.since < config.settle then
		return current
	end
	local chosen, held = candidate, state.tally[candidate]
	for name, time in state.tally do
		if time > held or (time == held and name < chosen) then
			chosen, held = name, time
		end
	end
	state.state, state.since = chosen, now
	table.clear(state.tally)
	return chosen
end

local function step(config: Config, state: Settle, speed: number, now: number): string
	return settle(config, state, classify(config, speed), now)
end

local function advance(config: Config, state: Settle, candidate: string, now: number): (Settle, string)
	local nextState: Settle =
		{ state = state.state, since = state.since, last = state.last, tally = table.clone(state.tally) }
	local chosen = settle(config, nextState, candidate, now)
	return nextState, chosen
end

return table.freeze({ new = new, classify = classify, settle = settle, step = step, advance = advance })
