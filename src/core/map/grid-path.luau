--!strict
--!native

export type Cell = { x: number, y: number }
export type Point = { read x: number, read y: number }
export type Grid = {
	read width: number,
	read height: number,
	read open: (x: number, y: number) -> boolean,
	read pass: ((x: number, y: number, nextX: number, nextY: number) -> boolean)?,
}
export type Options = { read budget: number?, read snap: number? }

local DIAGONAL = math.sqrt(2)
local STEPS: { { number } } = {
	{ 1, 0, 1 },
	{ -1, 0, 1 },
	{ 0, 1, 1 },
	{ 0, -1, 1 },
	{ 1, 1, DIAGONAL },
	{ -1, 1, DIAGONAL },
	{ 1, -1, DIAGONAL },
	{ -1, -1, DIAGONAL },
}

local function inside(grid: Grid, x: number, y: number): boolean
	return x >= 1 and y >= 1 and x <= grid.width and y <= grid.height
end

local function open(grid: Grid, x: number, y: number): boolean
	return inside(grid, x, y) and grid.open(x, y)
end

local function cell(grid: Grid, point: Point): (number, number)
	return math.clamp(math.floor(point.x + 0.5), 1, grid.width), math.clamp(math.floor(point.y + 0.5), 1, grid.height)
end

local function nearestOpen(grid: Grid, x: number, y: number, snap: number): (number?, number?)
	if open(grid, x, y) then
		return x, y
	end
	for radius = 1, snap do
		for dy = -radius, radius do
			for dx = -radius, radius do
				if open(grid, x + dx, y + dy) then
					return x + dx, y + dy
				end
			end
		end
	end
	return nil, nil
end

local function octile(ax: number, ay: number, bx: number, by: number): number
	local dx, dy = math.abs(ax - bx), math.abs(ay - by)
	return math.max(dx, dy) + (DIAGONAL - 1) * math.min(dx, dy)
end

type Heap = { keys: { number }, scores: { number }, order: { number }, size: number }

local function before(heap: Heap, a: number, b: number): boolean
	local sa, sb = heap.scores[a], heap.scores[b]
	if sa ~= sb then
		return sa < sb
	end
	return heap.order[a] < heap.order[b]
end

local function swap(heap: Heap, a: number, b: number)
	heap.keys[a], heap.keys[b] = heap.keys[b], heap.keys[a]
	heap.scores[a], heap.scores[b] = heap.scores[b], heap.scores[a]
	heap.order[a], heap.order[b] = heap.order[b], heap.order[a]
end

local function push(heap: Heap, key: number, score: number, order: number)
	heap.size += 1
	local at = heap.size
	heap.keys[at], heap.scores[at], heap.order[at] = key, score, order
	while at > 1 do
		local parent = at // 2
		if not before(heap, at, parent) then
			break
		end
		swap(heap, at, parent)
		at = parent
	end
end

local function pop(heap: Heap): (number, number)
	local key, score = heap.keys[1], heap.scores[1]
	swap(heap, 1, heap.size)
	heap.keys[heap.size], heap.scores[heap.size], heap.order[heap.size] = nil, nil, nil
	heap.size -= 1
	local at = 1
	while true do
		local left, right, best = at * 2, at * 2 + 1, at
		if left <= heap.size and before(heap, left, best) then
			best = left
		end
		if right <= heap.size and before(heap, right, best) then
			best = right
		end
		if best == at then
			break
		end
		swap(heap, at, best)
		at = best
	end
	return key, score
end

local function find(grid: Grid, from: Point, to: Point, options: Options?): { Cell }
	local budget = if options and options.budget then options.budget else grid.width * grid.height
	local snap = if options and options.snap then options.snap else 0
	local sx, sy = cell(grid, from)
	local tx, ty = cell(grid, to)
	local gx, gy = nearestOpen(grid, tx, ty, snap)
	if gx == nil or gy == nil then
		return {}
	end
	if sx == gx and sy == gy then
		return { { x = gx, y = gy } }
	end
	local width = grid.width
	local function key(x: number, y: number): number
		return (y - 1) * width + x
	end
	local start, goal = key(sx, sy), key(gx, gy)
	local cost: { [number]: number } = { [start] = 0 }
	local came: { [number]: number } = {}
	local closed: { [number]: boolean } = {}
	local heap: Heap = { keys = {}, scores = {}, order = {}, size = 0 }
	local pushed = 1
	push(heap, start, octile(sx, sy, gx, gy), pushed)
	local expanded = 0
	local pass = grid.pass
	while heap.size > 0 and expanded < budget do
		local current = pop(heap)
		if not closed[current] then
			if current == goal then
				local reversed: { Cell } = {}
				local walk: number? = goal
				while walk ~= nil do
					table.insert(reversed, { x = (walk - 1) % width + 1, y = (walk - 1) // width + 1 })
					walk = came[walk]
				end
				local path: { Cell } = {}
				for index = #reversed, 1, -1 do
					table.insert(path, reversed[index])
				end
				return path
			end
			closed[current] = true
			expanded += 1
			local cx, cy = (current - 1) % width + 1, (current - 1) // width + 1
			local base = cost[current]
			for _, step in STEPS do
				local nx, ny = cx + step[1], cy + step[2]
				local enter = open(grid, nx, ny) or (pass ~= nil and inside(grid, nx, ny) and pass(cx, cy, nx, ny))
				local diagonal = step[1] ~= 0 and step[2] ~= 0
				if enter and (not diagonal or (open(grid, cx + step[1], cy) and open(grid, cx, cy + step[2]))) then
					local neighbour = key(nx, ny)
					local reached = base + step[3]
					local known = cost[neighbour]
					if not closed[neighbour] and (known == nil or reached < known) then
						cost[neighbour] = reached
						came[neighbour] = current
						pushed += 1
						push(heap, neighbour, reached + octile(nx, ny, gx, gy), pushed)
					end
				end
			end
		end
	end
	return {}
end

local GridPath = { find = find }

return table.freeze(GridPath)
