--!strict
local Bdd = require("@verify/src/bdd")
local Board = require("./leaderboard")
local Spec = require("../../../tools/fixtures/spec")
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
			Spec.is(rules.start(1009), 10, rules.start(1010), 1010)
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
			Spec.is(empty.points, 0, rules.post(first, move("m", 1, 70)), first)
			expect(rules.post(first, move("other", 1, 80))):toBe(first)
			local late = rules.post(first, move("m", 2, 20))
			Spec.is(late.points, 60, late.achievedAt, 60)
			local full = rules.post(rules.post(late, move("m", 3, 90)), move("m", 4, 95))
			Spec.is(full.points, 100, rules.post(full, move("m", 5, 99)).achievedAt, 95)
		end)
		it("withholds open ties, breaks exact ties by player id and filters before ranking", function()
			local index = Board.index()
			for _, user in { 4, 2, 3 } do
				rules.append(index, 50, user, rules.packed(8, 40), "", "")
			end
			expect(#rules.prefix(index, false)):toBe(0)
			rules.append(index, 50, 1, rules.packed(7, 40), "", "")
			local page = rules.page(rules.prefix(index, false), 4, 0, 2, 50, nil, true)
			Spec.is(page.rows[1].userId, 2, assert(Board.pinned(page)).rank, 3, page.nextCursor, 2)
			local friends = rules.page(rules.prefix(index, true), 1, 0, 3, 50, { [3] = true })
			Spec.is(#friends.rows, 2, assert(friends.own).rank, 2, Board.pinned(friends), nil)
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
			Spec.is(worker.post(event, "a"), false, ranks["2"], nil)
			loss = "rank"
			expect(worker.post(event, "a")):toBe(false)
			loss = ""
			Spec.is(rules.writer(config).repair(2, 50, "a"), true, ranks["2"], (rules.packed(30, 50)))
			Spec.is(worker.post(event, "a"), true, read(ledger["a:10:2"]).points, 30)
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
			Spec.is(ok, false, code, "PERSISTENCE", rows.cursor, 3)
			lost = false
			Spec.is(Board.batch(batch), true, rows.cursor, 4, sent, 2)
		end)
	end)
end
