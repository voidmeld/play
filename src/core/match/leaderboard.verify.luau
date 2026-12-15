--!strict
local Bdd = require("@verify/src/bdd")
local Board = require("./leaderboard")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")
local rules = Board.rules({ period = 1000, anchor = 10, maximumPoints = 100 })
local function move(id: string, revision: number, at: number): Board.Contribution
	return {
		ranked = true,
		human = true,
		eligible = true,
		matchId = id,
		move = revision,
		at = at,
		userId = 2,
		opponentId = 3,
		points = 30,
	}
end
local function memory(rows: { [string]: unknown }, lost: () -> boolean): Board.Store
	return {
		get = function(key: string): (boolean, unknown)
			return true, rows[key]
		end,
		update = function(key: string, change: (unknown) -> unknown?): (boolean, unknown)
			change(rows[key])
			rows[key] = change(rows[key])
			return true, if lost() then nil else rows[key]
		end,
	}
end
local function read(raw: unknown): Board.Ledger
	if raw == nil then
		return Board.empty()
	end
	local fields = assert(Value.raw(raw))
	local known = Board.empty()
	assert(type(fields.points) == "number" and type(fields.achievedAt) == "number")
	known.points, known.achievedAt = fields.points, fields.achievedAt
	assert(type(fields.receipts) == "table" and type(fields.opponents) == "table")
	for key, value in fields.receipts do
		assert(type(key) == "string" and value == true)
		known.receipts[key] = true
	end
	for key, value in fields.opponents do
		assert(type(key) == "string" and type(value) == "string")
		known.opponents[key] = value
	end
	return known
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local it, expect = test.it, test.expect
	test.describe("period leaderboard", function()
		it("orders exact packed scores at period boundaries and rejects unsafe limits", function()
			expect(rules.start(1009)):toBe(10)
			expect(rules.start(1010)):toBe(1010)
			expect(rules.packed(5, 10) > rules.packed(5, 1009)):toBe(true)
			expect(rules.packed(6, 1009) > rules.packed(5, 10)):toBe(true)
			expect(rules.points(rules.packed(100, 1010))):toBe(100)
			expect(function()
				Board.rules({ period = 1000000000, anchor = 0, maximumPoints = 1000000000 })
			end):toThrow()
			expect(function()
				rules.packed(1, 20.5)
			end):toThrow()
		end)
		it("deduplicates receipts, prevents backdating and limits each opponent to one match", function()
			local empty = Board.empty()
			local first = rules.post(empty, move("m", 1, 60))
			expect(empty.points):toBe(0)
			expect(rules.post(first, move("m", 1, 70))):toBe(first)
			expect(rules.post(first, move("other", 1, 80))):toBe(first)
			local late = rules.post(first, move("m", 2, 20))
			expect(late.points):toBe(60)
			expect(late.achievedAt):toBe(60)
			local full = rules.post(rules.post(late, move("m", 3, 90)), move("m", 4, 95))
			expect(full.points):toBe(100)
			expect(rules.post(full, move("m", 5, 99)).achievedAt):toBe(95)
		end)
		it("withholds open ties, breaks exact ties by player id and filters before ranking", function()
			local index = Board.index()
			for _, user in { 4, 2, 3 } do
				rules.append(index, 50, user, rules.packed(8, 40), "", "")
			end
			expect(#rules.prefix(index, false)):toBe(0)
			rules.append(index, 50, 1, rules.packed(7, 40), "", "")
			local page = rules.page(rules.prefix(index, false), 4, 0, 2, 50, nil, true)
			expect(page.rows[1].userId):toBe(2)
			expect(assert(Board.pinned(page)).rank):toBe(3)
			expect(page.nextCursor):toBe(2)
			local friends = rules.page(rules.prefix(index, true), 1, 0, 3, 50, { [3] = true })
			expect(#friends.rows):toBe(2)
			expect(assert(friends.own).rank):toBe(2)
			expect(Board.pinned(friends)):toBe(nil)
			expect(function()
				rules.append(index, 50, 1, 0, "", "")
			end):toThrow()
			expect(function()
				rules.append(index, 50, 5, rules.packed(9, 40), "", "")
			end):toThrow()
		end)
		it("requires committed receipts before projection and projection readback before success", function()
			local ledger: { [string]: unknown } = {}
			local ranks: { [string]: unknown } = {}
			local loss = "ledger"
			local config: Board.Projection<string> = {
				ledger = memory(ledger, function()
					return loss == "ledger"
				end),
				decode = read,
				key = function(user, first, scope)
					return scope .. ":" .. first .. ":" .. user
				end,
				ordered = function(_first, _scope)
					return memory(ranks, function()
						return loss == "rank"
					end)
				end,
			}
			local worker = rules.writer(config)
			local event = move("m", 1, 50)
			expect(worker.post(event, "a")):toBe(false)
			expect(ranks["2"]):toBe(nil)
			loss = "rank"
			expect(worker.post(event, "a")):toBe(false)
			loss = ""
			expect(rules.writer(config).repair(2, 50, "a")):toBe(true)
			expect(ranks["2"]):toBe(rules.packed(30, 50))
			expect(worker.post(event, "a")):toBe(true)
			expect(read(ledger["a:10:2"]).points):toBe(30)
		end)
		it("bounds recovery and retries a missing cursor acknowledgement", function()
			local rows: { [string]: unknown } = {}
			local lost = true
			local sent = 0
			local batch: Board.Batch = {
				progress = memory(rows, function()
					return lost
				end),
				key = "cursor",
				revision = 4,
				maximumRevision = 100,
				minimumPerPlayer = 1,
				limit = 1,
				scoringKind = "score",
				history = {
					{ player = 1, revision = 1, kind = "score", points = 5, at = 10 },
					{ player = 2, revision = 2, kind = "pass", points = 0, at = 11 },
					{ player = 1, revision = 3, kind = "score", points = 2 },
					{ player = 2, revision = 4, kind = "score", points = 4, at = 12 },
				},
				emit = function(_revision, _seat, _points, _at)
					sent += 1
					return true
				end,
			}
			local ok, code = Board.batch(batch)
			expect(ok):toBe(false)
			expect(code):toBe("PERSISTENCE")
			expect(rows.cursor):toBe(3)
			lost = false
			expect((Board.batch(batch))):toBe(true)
			expect(rows.cursor):toBe(4)
			expect(sent):toBe(2)
		end)
	end)
end
