--!strict
local Bdd = require("@verify/src/bdd")
local GridPath = require("./grid-path")
local Verify = require("@verify/src/core")

local function grid(rows: { string }, pass: ((number, number, number, number) -> boolean)?): GridPath.Grid
	return {
		width = #rows[1],
		height = #rows,
		open = function(x: number, y: number): boolean
			return string.sub(rows[y], x, x) ~= "#"
		end,
		pass = pass,
	}
end

local function cost(path: { GridPath.Cell }): number
	local total = 0
	for index = 2, #path do
		local a, b = path[index - 1], path[index]
		total += if a.x ~= b.x and a.y ~= b.y then math.sqrt(2) else 1
	end
	return total
end

local function last(path: { GridPath.Cell }): GridPath.Cell
	return path[#path]
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("grid path", function()
		it("returns the start and goal cells with the cheapest cost on an open grid", function()
			local path = GridPath.find(grid({ ".....", ".....", "....." }), { x = 1, y = 1 }, { x = 5, y = 3 })
			expect(path[1].x):toBe(1)
			expect(path[1].y):toBe(1)
			expect(last(path).x):toBe(5)
			expect(last(path).y):toBe(3)
			expect(math.abs(cost(path) - (2 + 2 * math.sqrt(2))) < 1e-9):toBe(true)
		end)

		it("walks around a wall through its only gap", function()
			local rows = { ".#...", ".#.#.", "...#." }
			local path = GridPath.find(grid(rows), { x = 1, y = 1 }, { x = 5, y = 1 })
			expect(#path > 0):toBe(true)
			for _, step in path do
				expect(string.sub(rows[step.y], step.x, step.x)):toBe(".")
			end
			expect(last(path).x):toBe(5)
		end)

		it("never cuts a diagonal past a blocked corner", function()
			local path = GridPath.find(grid({ ".#", ".." }), { x = 1, y = 1 }, { x = 2, y = 2 })
			expect(#path):toBe(3)
			expect(path[2].x):toBe(1)
			expect(path[2].y):toBe(2)
		end)

		it("snaps a blocked goal to the nearest open cell within the snap radius", function()
			local rows = { "....", "..##", "..##" }
			local path = GridPath.find(grid(rows), { x = 1, y = 1 }, { x = 4, y = 3 }, { snap = 2 })
			local goal = last(path)
			expect(string.sub(rows[goal.y], goal.x, goal.x)):toBe(".")
			expect(#GridPath.find(grid(rows), { x = 1, y = 1 }, { x = 4, y = 3 })):toBe(0)
		end)

		it("returns no path when the goal is walled off or the search budget runs out", function()
			local rows = { "..#..", "..#..", "..#.." }
			expect(#GridPath.find(grid(rows), { x = 1, y = 1 }, { x = 5, y = 1 })):toBe(0)
			local open = { "..........", "..........", ".........." }
			expect(#GridPath.find(grid(open), { x = 1, y = 1 }, { x = 10, y = 3 }, { budget = 2 })):toBe(0)
		end)

		it("lets a host rule open a step into a closed cell", function()
			local rows = { ".#.", ".#.", ".#." }
			local gate = function(x: number, y: number, nextX: number, nextY: number): boolean
				return x == 1 and y == 2 and nextX == 2 and nextY == 2
			end
			expect(#GridPath.find(grid(rows), { x = 1, y = 2 }, { x = 3, y = 2 })):toBe(0)
			local path = GridPath.find(grid(rows, gate), { x = 1, y = 2 }, { x = 3, y = 2 })
			expect(#path):toBe(3)
			expect(path[2].x):toBe(2)
			expect(path[2].y):toBe(2)
		end)

		it("rounds and clamps points into the grid and returns one cell when start and goal meet", function()
			local path = GridPath.find(grid({ "...", "..." }), { x = 9.4, y = -3 }, { x = 2.6, y = 0.6 })
			expect(path[1].x):toBe(3)
			expect(path[1].y):toBe(1)
			local still = GridPath.find(grid({ "..." }), { x = 2.2, y = 1 }, { x = 1.8, y = 1 })
			expect(#still):toBe(1)
		end)
	end)
end
