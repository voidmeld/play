--!strict
--!native

export type Entry = {
	remainingSec: number,
	totalSec: number,
	stacks: number?,
	tickInSec: number?,
}

export type Application = {
	durationSec: number,
	stacks: number?,
	stackLimit: number?,
	tickInSec: number?,
}

export type Refresh = "reset" | "extend" | "keep"

local Timed = {}

function Timed.application(prior: Entry?, application: Application): Entry
	local stacks = application.stacks
	if application.stackLimit ~= nil then
		stacks = math.min(application.stackLimit, (if prior ~= nil then prior.stacks or 0 else 0) + 1)
	end
	return {
		remainingSec = application.durationSec,
		totalSec = application.durationSec,
		stacks = stacks,
		tickInSec = application.tickInSec,
	}
end

function Timed.advanceTimes(remainingSec: number, tickInSec: number?, dt: number): (number, number?)
	return math.max(0, remainingSec - dt), if tickInSec ~= nil then math.max(0, tickInSec - dt) else nil
end

function Timed.advance(effect: Entry, dt: number): Entry
	local updated = table.clone(effect)
	updated.remainingSec = math.max(0, effect.remainingSec - dt)
	local tickInSec = effect.tickInSec
	if tickInSec ~= nil then
		updated.tickInSec = math.max(0, tickInSec - dt)
	end
	return updated
end

function Timed.advanceTicks(effect: Entry, dt: number, intervalSec: number, epsilon: number?): (Entry, number)
	assert(intervalSec > 0 and intervalSec < math.huge, "tick interval must be positive and finite")
	local updated = table.clone(effect)
	if not (dt > -math.huge and dt < math.huge) then
		return updated, 0
	end
	updated.remainingSec = math.max(0, effect.remainingSec - dt)
	local due = effect.tickInSec
	if due == nil then
		return updated, 0
	end
	local slack = if epsilon ~= nil and epsilon > 0 and epsilon < math.huge then epsilon else 0
	local lived = if dt > effect.remainingSec then effect.remainingSec else dt
	local reach = lived + slack
	if not (lived >= 0 and reach >= due and reach < math.huge) then
		if lived > -math.huge and lived < math.huge then
			updated.tickInSec = due - lived
		end
		return updated, 0
	end
	local ticks = math.floor((reach - due) / intervalSec) + 1
	updated.tickInSec = due + ticks * intervalSec - lived
	return updated, ticks
end

function Timed.expired(effect: Entry, epsilon: number): boolean
	return effect.remainingSec <= epsilon
end

function Timed.refresh(effect: Entry, duration: number, mode: Refresh): Entry
	local updated = table.clone(effect)
	if mode == "reset" then
		updated.remainingSec = duration
		updated.totalSec = duration
	elseif mode == "extend" then
		updated.remainingSec += duration
		updated.totalSec += duration
	end
	return updated
end

function Timed.dispelFirst<T>(effects: { T }, matches: (T) -> boolean, copy: (T) -> T): ({ T }, T?)
	local kept: { T } = {}
	local removed: T? = nil
	for _, effect in effects do
		if removed == nil and matches(effect) then
			removed = copy(effect)
		else
			table.insert(kept, copy(effect))
		end
	end
	return kept, removed
end

function Timed.remainingFraction(endsAt: number, totalSec: number, now: number): number
	if totalSec <= 0 then
		return 0
	end
	local remaining = endsAt - now
	if remaining <= 0 then
		return 0
	end
	return math.clamp(remaining / totalSec, 0, 1)
end

function Timed.remainingSec(endsAt: number, now: number): number
	return math.max(0, endsAt - now)
end

function Timed.count<A, B>(buffs: { [string]: A }, debuffs: { [string]: B }): number
	local count = 0
	for _ in buffs do
		count += 1
	end
	for _ in debuffs do
		count += 1
	end
	return count
end

return table.freeze(Timed)
