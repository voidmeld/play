--!strict
--!native

export type Point = { y: number?, x: number, z: number }

local Path = {}

local EPSILON = 1e-6

function Path.distance(a: Point, b: Point): number
	return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

function Path.length(points: { Point }): number
	local total = 0
	for index = 2, #points do
		total += Path.distance(points[index - 1], points[index])
	end
	return total
end

function Path.pointAt(points: { Point }, s: number): Point
	if #points == 0 then
		return { x = 0, z = 0 }
	end
	if s <= 0 or #points == 1 then
		return { x = points[1].x, z = points[1].z }
	end
	local walked = 0
	for index = 2, #points do
		local from, to = points[index - 1], points[index]
		local leg = Path.distance(from, to)
		if walked + leg >= s - EPSILON and leg > EPSILON then
			local t = math.clamp((s - walked) / leg, 0, 1)
			return { x = from.x + (to.x - from.x) * t, z = from.z + (to.z - from.z) * t }
		end
		walked += leg
	end
	local last = points[#points]
	return { x = last.x, z = last.z }
end

function Path.headingAt(points: { Point }, s: number): Point
	local behind = Path.pointAt(points, math.max(0, s - 2))
	local ahead = Path.pointAt(points, s + 2)
	local dx, dz = ahead.x - behind.x, ahead.z - behind.z
	local length = math.sqrt(dx * dx + dz * dz)
	if length <= EPSILON then
		return { x = 1, z = 0 }
	end
	return { x = dx / length, z = dz / length }
end

local function project(from: Point, to: Point, target: Point): (Point, number)
	local dx, dz = to.x - from.x, to.z - from.z
	local squared = dx * dx + dz * dz
	local fraction = if squared <= EPSILON * EPSILON
		then 0
		else math.clamp(((target.x - from.x) * dx + (target.z - from.z) * dz) / squared, 0, 1)
	return { x = from.x + dx * fraction, z = from.z + dz * fraction }, fraction
end

function Path.nearestS(points: { Point }, target: Point): number
	local best = math.huge
	local bestS = 0
	local walked = 0
	for index = 2, #points do
		local from, to = points[index - 1], points[index]
		local leg = Path.distance(from, to)
		if leg > EPSILON then
			local point, t = project(from, to, target)
			local away = Path.distance(point, target)
			if away < best - EPSILON then
				best = away
				bestS = walked + leg * t
			end
		end
		walked += leg
	end
	return bestS
end

function Path.truncate(points: { Point }, s: number): { Point }
	local out: { Point } = {}
	local walked = 0
	for index, point in points do
		if index == 1 then
			out[1] = { x = point.x, z = point.z }
			continue
		end
		local leg = Path.distance(points[index - 1], point)
		if walked + leg >= s - EPSILON then
			if s - walked > EPSILON then
				out[#out + 1] = Path.pointAt(points, s)
			end
			return out
		end
		walked += leg
		out[#out + 1] = { x = point.x, z = point.z }
	end
	return out
end

export type Avoid = { read at: Point, read radius: number }

export type Roads = {
	read nodes: { Point },
	read links: { { [number]: number } },
}

function Path.roads(routes: { { points: { Point } } }, joinDistance: number): Roads
	local nodes: { Point } = {}
	local links: { { [number]: number } } = {}
	local function link(a: number, b: number)
		if a ~= b then
			local length = Path.distance(nodes[a], nodes[b])
			links[a][b] = length
			links[b][a] = length
		end
	end
	for _, route in routes do
		local previous: number? = nil
		for _, point in route.points do
			local found: number? = nil
			for candidate, node in nodes do
				if Path.distance(node, point) <= EPSILON then
					found = candidate
					break
				end
			end
			local at: number
			if found == nil then
				nodes[#nodes + 1] = { x = point.x, z = point.z }
				links[#nodes] = {}
				at = #nodes
			else
				at = found
			end
			if previous ~= nil then
				link(previous, at)
			end
			previous = at
		end
	end
	for a = 1, #nodes do
		for b = a + 1, #nodes do
			if Path.distance(nodes[a], nodes[b]) <= joinDistance then
				link(a, b)
			end
		end
	end
	return table.freeze({ nodes = nodes, links = links })
end

local function segmentClear(a: Point, b: Point, avoid: { Avoid }): boolean
	for _, zone in avoid do
		if Path.distance(project(a, b, zone.at), zone.at) < zone.radius then
			return false
		end
	end
	return true
end

Path.SNAP_SLACK = 30

type Foot = { at: Point, a: number, b: number }

local function feet(roads: Roads, point: Point, avoid: { Avoid }): { Foot }
	local found: { Foot } = {}
	local best = math.huge
	for a, edges in roads.links do
		for b in edges do
			if a < b and segmentClear(roads.nodes[a], roads.nodes[b], avoid) then
				local foot = project(roads.nodes[a], roads.nodes[b], point)
				found[#found + 1] = { at = foot, a = a, b = b }
				best = math.min(best, Path.distance(foot, point))
			end
		end
	end
	local near: { Foot } = {}
	for _, foot in found do
		if Path.distance(foot.at, point) <= best + Path.SNAP_SLACK then
			near[#near + 1] = foot
		end
	end
	return near
end

function Path.alongRoads(roads: Roads, from: Point, to: Point, avoid: { Avoid }?): { Point }
	local zones = avoid or {}
	local straight: { Point } = { { x = from.x, z = from.z }, { x = to.x, z = to.z } }
	local starts, finishes = feet(roads, from, zones), feet(roads, to, zones)
	if #starts == 0 or #finishes == 0 then
		return straight
	end
	local count = #roads.nodes
	local origin = count + 1
	local goal = count + 2
	local points: { [number]: Point } = { [origin] = from, [goal] = to }
	local extra: { [number]: { [number]: number } } = { [origin] = {} }
	local function join(a: number, b: number, length: number)
		extra[a] = extra[a] or {}
		extra[a][b] = length
	end
	for index, foot in starts do
		local id = count + 2 + index
		points[id] = foot.at
		join(origin, id, Path.distance(from, foot.at))
		join(id, foot.a, Path.distance(foot.at, roads.nodes[foot.a]))
		join(id, foot.b, Path.distance(foot.at, roads.nodes[foot.b]))
		for _, other in finishes do
			if other.a == foot.a and other.b == foot.b then
				join(id, goal, Path.distance(foot.at, other.at) + Path.distance(other.at, to))
			end
		end
	end
	for index, foot in finishes do
		local id = count + 2 + #starts + index
		points[id] = foot.at
		join(foot.a, id, Path.distance(roads.nodes[foot.a], foot.at))
		join(foot.b, id, Path.distance(roads.nodes[foot.b], foot.at))
		join(id, goal, Path.distance(foot.at, to))
	end
	local function position(index: number): Point
		return points[index] or roads.nodes[index]
	end
	local function neighbours(index: number): { [number]: number }
		local out: { [number]: number } = {}
		if index <= count then
			for next, length in roads.links[index] do
				if segmentClear(roads.nodes[index], roads.nodes[next], zones) then
					out[next] = length
				end
			end
		end
		for next, length in extra[index] or {} do
			out[next] = length
		end
		return out
	end
	local best: { [number]: number } = { [origin] = 0 }
	local via: { [number]: number } = {}
	local settled: { [number]: boolean } = {}
	while true do
		local current: number? = nil
		local currentCost = 0
		for index, cost in best do
			if not settled[index] and (current == nil or cost < currentCost - EPSILON) then
				current = index
				currentCost = cost
			end
		end
		if current == nil or current == goal then
			break
		end
		local here: number = current
		settled[here] = true
		for next, length in neighbours(here) do
			local cost = best[here] + length
			if best[next] == nil or cost < best[next] - EPSILON then
				best[next] = cost
				via[next] = here
			end
		end
	end
	if best[goal] == nil then
		return straight
	end
	local reversed: { Point } = {}
	local step: number? = goal
	while step ~= nil do
		reversed[#reversed + 1] = position(step)
		step = via[step]
	end
	local out: { Point } = {}
	for index = #reversed, 1, -1 do
		local point = reversed[index]
		if #out == 0 or Path.distance(out[#out], point) > EPSILON then
			out[#out + 1] = { x = point.x, z = point.z }
		end
	end
	return out
end

return table.freeze(Path)
