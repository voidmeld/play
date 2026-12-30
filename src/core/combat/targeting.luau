--!strict
--!native

local Value = require("../../kernel/value")

export type Config = {
	read rangeStuds: number,
	read closeStuds: number,
	read coneHalfAngleDeg: number,
	read aimWeight: number,
	read idleResetSec: number,
	read graceSec: number,
	read releaseStuds: number,
	read releaseSec: number,
	read tapIdleShare: number,
	read tapFriendlyShare: number,
}
export type Source = { read id: string, read faction: string?, read facingX: number, read facingZ: number }
export type Subject = {
	read id: string,
	read faction: string?,
	read alive: boolean,
	read ready: boolean,
	read sheltered: boolean,
	read sightClear: boolean,
	read attacking: boolean,
	read offsetX: number,
	read offsetZ: number,
}
export type Refusal =
	"target_dead"
	| "target_not_ready"
	| "target_self"
	| "target_friendly"
	| "target_sheltered"
	| "target_out_of_range"
	| "target_out_of_sight"
export type Candidate = {
	read id: string,
	read hostile: boolean,
	read distance: number,
	read inCone: boolean,
	read attacking: boolean,
	read aim: number,
}
export type Tap = { read id: string, read pixels: number, read hostile: boolean, read attacking: boolean }
export type Cycle = {
	signature: string,
	ids: { string },
	index: number,
	at: number,
	visited: { [string]: boolean },
}
export type Pick = { id: string, cycle: Cycle }
export type Standing = { read alive: boolean, read valid: boolean, read distance: number? }
export type Track = { read invalidSince: number?, read outsideSince: number? }
export type Rules = {
	read refusal: (source: Source, subject: Subject) -> Refusal?,
	read admit: (source: Source, subject: Subject, rangeStuds: number) -> Refusal?,
	read measure: (source: Source, subject: Subject) -> Candidate,
	read candidates: (source: Source, subjects: { Subject }) -> { Candidate },
	read choices: (visible: { Candidate }) -> ({ Candidate }, boolean),
	read order: (candidates: { Candidate }) -> { string },
	read press: (cycle: Cycle?, candidates: { Candidate }, selectedId: string?, now: number) -> Pick?,
	read tap: (choices: { Tap }, radius: number) -> string?,
	read keep: (track: Track, standing: Standing, now: number) -> (boolean, Track),
}

local EPSILON = 1e-6
local Targeting = {}

local function planar(x: number, z: number): number
	return math.sqrt(x * x + z * z)
end

function Targeting.aim(offsetX: number, offsetZ: number, facingX: number, facingZ: number): number
	local distance, facing = planar(offsetX, offsetZ), planar(facingX, facingZ)
	if distance <= EPSILON or facing <= EPSILON then
		return 1
	end
	return math.clamp((offsetX * facingX + offsetZ * facingZ) / (distance * facing), -1, 1)
end

function Targeting.nextInCycle(
	previous: Cycle?,
	selectedId: string?,
	now: number,
	idleResetSec: number,
	signature: string,
	rankedIds: () -> { string }
): Pick?
	local function pick(ids: { string }, index: number, visited: { [string]: boolean }): Pick
		local id = ids[index]
		visited[id] = true
		return { id = id, cycle = { signature = signature, ids = ids, index = index, at = now, visited = visited } }
	end

	local live = previous ~= nil
		and selectedId ~= nil
		and now - previous.at <= idleResetSec
		and previous.ids[previous.index] == selectedId
	if live and previous ~= nil and previous.signature == signature then
		return pick(previous.ids, previous.index % #previous.ids + 1, table.clone(previous.visited))
	end

	local ids = rankedIds()
	if #ids == 0 then
		return nil
	end
	if live and previous ~= nil then
		local seen = table.clone(previous.visited)
		seen[assert(selectedId)] = true
		for index, id in ids do
			if not seen[id] then
				return pick(ids, index, seen)
			end
		end
	end
	return pick(ids, if #ids > 1 and ids[1] == selectedId then 2 else 1, {})
end

local function signatureOf(candidates: { Candidate }): string
	local ids: { string } = {}
	for _, candidate in candidates do
		table.insert(ids, if candidate.attacking then candidate.id .. "!" else candidate.id)
	end
	table.sort(ids)
	return table.concat(ids, "|")
end

local function holdsOnlyAttacker(candidates: { Candidate }, selectedId: string?): boolean
	local holds = false
	for _, candidate in candidates do
		if candidate.attacking then
			if candidate.id ~= selectedId then
				return false
			end
			holds = true
		end
	end
	return holds
end

function Targeting.rules(config: Config): Rules
	local bounds: { [string]: number } = {
		rangeStuds = config.rangeStuds,
		closeStuds = config.closeStuds,
		coneHalfAngleDeg = config.coneHalfAngleDeg,
		aimWeight = config.aimWeight,
		idleResetSec = config.idleResetSec,
		graceSec = config.graceSec,
		releaseStuds = config.releaseStuds,
		releaseSec = config.releaseSec,
		tapIdleShare = config.tapIdleShare,
		tapFriendlyShare = config.tapFriendlyShare,
	}
	for name, value in bounds do
		assert(Value.finite(value) and value >= 0, "invalid targeting " .. name)
	end
	assert(config.rangeStuds > 0 and config.releaseStuds > 0, "targeting needs positive ranges")
	assert(config.coneHalfAngleDeg <= 180, "invalid targeting coneHalfAngleDeg")
	config = table.freeze(table.clone(config))
	local coneAim = math.cos(math.rad(config.coneHalfAngleDeg))

	local function refusal(source: Source, subject: Subject): Refusal?
		if not subject.alive then
			return "target_dead"
		elseif not subject.ready then
			return "target_not_ready"
		elseif subject.id == source.id then
			return "target_self"
		elseif source.faction ~= nil and source.faction == subject.faction then
			return "target_friendly"
		elseif subject.sheltered then
			return "target_sheltered"
		end
		return nil
	end

	local function reachable(subject: Subject, distance: number): boolean
		return subject.sightClear or (subject.attacking and distance <= config.closeStuds)
	end

	local function admit(source: Source, subject: Subject, rangeStuds: number): Refusal?
		local refused = refusal(source, subject)
		if refused ~= nil then
			return refused
		end
		local distance = planar(subject.offsetX, subject.offsetZ)
		if not (distance <= rangeStuds) then
			return "target_out_of_range"
		end
		return if subject.sightClear then nil else "target_out_of_sight"
	end

	local function measure(source: Source, subject: Subject): Candidate
		local aim = Targeting.aim(subject.offsetX, subject.offsetZ, source.facingX, source.facingZ)
		return {
			id = subject.id,
			hostile = refusal(source, subject) == nil,
			distance = planar(subject.offsetX, subject.offsetZ),
			inCone = aim >= coneAim,
			attacking = subject.attacking,
			aim = aim,
		}
	end

	local function candidates(source: Source, subjects: { Subject }): { Candidate }
		local out: { Candidate } = {}
		for _, subject in subjects do
			local distance = planar(subject.offsetX, subject.offsetZ)
			if distance <= config.rangeStuds and reachable(subject, distance) and refusal(source, subject) == nil then
				table.insert(out, measure(source, subject))
			end
		end
		return out
	end

	local function choices(visible: { Candidate }): ({ Candidate }, boolean)
		local hostileInView = false
		for _, candidate in visible do
			hostileInView = hostileInView or candidate.hostile
		end
		local out: { Candidate } = {}
		for _, candidate in visible do
			if candidate.hostile == hostileInView and candidate.distance <= config.rangeStuds then
				table.insert(out, candidate)
			end
		end
		return out, hostileInView
	end

	local function rank(candidate: Candidate): number
		if candidate.attacking then
			return 0
		end
		return if candidate.inCone or candidate.distance <= config.closeStuds then 1 else 2
	end

	local function weighted(candidate: Candidate): number
		return candidate.distance * (1 + config.aimWeight * (1 - candidate.aim))
	end

	local function order(from: { Candidate }): { string }
		local sorted = table.clone(from)
		table.sort(sorted, function(left: Candidate, right: Candidate): boolean
			local leftRank, rightRank = rank(left), rank(right)
			if leftRank ~= rightRank then
				return leftRank < rightRank
			end
			local leftScore, rightScore = weighted(left), weighted(right)
			if leftScore ~= rightScore then
				return leftScore < rightScore
			end
			return left.id < right.id
		end)
		local ids: { string } = {}
		for _, candidate in sorted do
			table.insert(ids, candidate.id)
		end
		return ids
	end

	local function press(cycle: Cycle?, from: { Candidate }, selectedId: string?, now: number): Pick?
		if #from == 0 then
			return nil
		end
		local cycling = cycle ~= nil and now - cycle.at <= config.idleResetSec and cycle.ids[cycle.index] == selectedId
		local current = if not cycling and holdsOnlyAttacker(from, selectedId) then nil else selectedId
		return Targeting.nextInCycle(cycle, current, now, config.idleResetSec, signatureOf(from), function()
			return order(from)
		end)
	end

	local function tap(from: { Tap }, radius: number): string?
		local bestId: string? = nil
		local bestScore = math.huge
		for _, choice in from do
			if choice.pixels <= radius then
				local share = if not choice.hostile
					then config.tapFriendlyShare
					elseif choice.attacking then 0
					else config.tapIdleShare
				local score = choice.pixels + share * radius
				if score < bestScore or (score == bestScore and bestId ~= nil and choice.id < bestId) then
					bestId, bestScore = choice.id, score
				end
			end
		end
		return bestId
	end

	local function keep(track: Track, standing: Standing, now: number): (boolean, Track)
		if not standing.alive then
			return false, {}
		end
		local invalidSince = if standing.valid then nil else track.invalidSince or now
		local distance = standing.distance
		local outsideSince = if distance == nil or distance <= config.releaseStuds
			then nil
			else track.outsideSince or now
		local kept = (invalidSince == nil or now - invalidSince < config.graceSec)
			and (outsideSince == nil or now - outsideSince < config.releaseSec)
		return kept, if kept then { invalidSince = invalidSince, outsideSince = outsideSince } else {}
	end

	return table.freeze({
		refusal = refusal,
		admit = admit,
		measure = measure,
		candidates = candidates,
		choices = choices,
		order = order,
		press = press,
		tap = tap,
		keep = keep,
	})
end

return table.freeze(Targeting)
