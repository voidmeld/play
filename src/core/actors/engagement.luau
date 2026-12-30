--!strict
--!native

local Route = require("./route")

local EPSILON = 1e-6
local Engagement = {}

export type Policy<T> = {
	side: (T) -> string,
	eligible: (T, T) -> boolean,
	resolve: (T, T) -> (),
}

function Engagement.step<T>(groups: { T }, policy: Policy<T>): number
	local matched: { [number]: boolean } = {}
	local pairsFound: { { T } } = {}
	for index, left in groups do
		if matched[index] then
			continue
		end
		for other = index + 1, #groups do
			local right = groups[other]
			if not matched[other] and policy.side(left) ~= policy.side(right) and policy.eligible(left, right) then
				matched[other] = true
				table.insert(pairsFound, { left, right })
				break
			end
		end
	end
	for _, pair in pairsFound do
		policy.resolve(pair[1], pair[2])
	end
	return #pairsFound
end

export type Fighter = { read id: string, read pos: Route.Point, read targetId: string? }

function Engagement.assignTargets(
	attackers: { read [number]: Fighter },
	rivals: { read [number]: Fighter },
	senseStuds: number,
	across: Route.Point?,
	lateralWeight: number?
): { [string]: string }
	local picks: { [string]: string } = {}
	if #rivals == 0 then
		return picks
	end
	local cap = math.ceil(#attackers / #rivals)
	local load: { [string]: number } = {}
	local byId: { [string]: Fighter } = {}
	local suitors: { [string]: { Fighter } } = {}
	for _, rival in rivals do
		load[rival.id] = 0
		byId[rival.id] = rival
		if rival.targetId ~= nil then
			local held = suitors[rival.targetId] or {}
			suitors[rival.targetId] = held
			table.insert(held, rival)
		end
	end
	local ordered: { Fighter } = {}
	for _, attacker in attackers do
		table.insert(ordered, attacker)
	end
	table.sort(ordered, function(a: Fighter, b: Fighter): boolean
		return a.id < b.id
	end)
	local function claim(mob: Fighter, rival: Fighter)
		picks[mob.id] = rival.id
		load[rival.id] += 1
	end
	local pending: { Fighter } = {}
	for _, mob in ordered do
		local suitor: Fighter? = nil
		local closest = senseStuds
		for _, rival in suitors[mob.id] or {} do
			local away = Route.distance(mob.pos, rival.pos)
			if load[rival.id] < cap and away < closest then
				suitor, closest = rival, away
			end
		end
		local current = if mob.targetId ~= nil then byId[mob.targetId] else nil
		if suitor ~= nil then
			claim(mob, suitor)
		elseif current ~= nil and Route.distance(mob.pos, current.pos) < senseStuds and load[current.id] < cap then
			claim(mob, current)
		else
			pending[#pending + 1] = mob
		end
	end
	for _, mob in pending do
		local best: Fighter? = nil
		local bestScore = math.huge
		for _, rival in rivals do
			local away = Route.distance(mob.pos, rival.pos)
			if away < senseStuds then
				local mutual = rival.targetId == mob.id
				local full = load[rival.id] >= cap
				local skew = if across ~= nil
					then math.abs((mob.pos.x - rival.pos.x) * across.x + (mob.pos.z - rival.pos.z) * across.z)
					else 0
				local score = away
					+ skew * (lateralWeight or 0)
					+ (if full then senseStuds * 2 else 0)
					- (if mutual then senseStuds else 0)
				if
					score < bestScore - EPSILON
					or (math.abs(score - bestScore) <= EPSILON and best ~= nil and rival.id < best.id)
				then
					best, bestScore = rival, score
				end
			end
		end
		if best ~= nil then
			claim(mob, best)
		end
	end
	return picks
end

return table.freeze(Engagement)
