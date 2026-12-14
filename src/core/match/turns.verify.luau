--!strict

local Bdd = require("@verify/src/bdd")
local Turns = require("./turns")
local Verify = require("@verify/src/core")

type Board = { marks: { number }, turn: number?, winner: number? }

local config: Turns.Config =
	{ deadlines = { ranked = 600, friend = 1200, casual = 0 }, clockSkew = 5, maximumPlayers = 2 }

local function request(id: string, revision: number, fingerprint: string): Turns.Request
	return { id = id, revision = revision, fingerprint = fingerprint }
end

local function fresh(turn: number?, winner: number?): Board
	return { marks = {}, turn = turn, winner = winner }
end

local function play(board: Board, seat: number, cell: number): Board
	local marks = table.clone(board.marks)
	marks[cell] = seat
	return { marks = marks, turn = 3 - seat, winner = nil }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("turns", function()
		it("a new match starts at revision zero with a deadline for its kind", function()
			local law = Turns.rules(config)
			local record = law.new("m1", { 11, 22 }, "ranked", fresh(1), 100)
			expect(record.revision):toBe(0)
			expect(record.deadline):toBe(700)
			expect(law.new("m2", { 11, 22 }, "casual", fresh(1), 100).deadline):toBeNil()
			expect(pcall(law.new, "m3", { 11, 11 }, "ranked", { marks = {} }, 100)):toBe(false)
			expect(pcall(law.new, "m4", { 11, 22 }, "unknown", { marks = {} }, 100)):toBe(false)
		end)

		it("admits the seat whose turn it is and commits a receipt with a fresh deadline", function()
			local law = Turns.rules(config)
			local record = law.new("m1", { 11, 22 }, "ranked", fresh(1), 100)
			local admission = law.admit(record, 11, request("r1", 0, "place:5"), 160, 1, false)
			expect(admission.status):toBe("admitted")
			assert(admission.status == "admitted")
			expect(admission.seat):toBe(1)
			local next =
				law.commit(record, 11, request("r1", 0, "place:5"), play(record.state, 1, 5), admission.at, false)
			expect(next.revision):toBe(1)
			expect(next.updatedAt):toBe(160)
			expect(next.deadline):toBe(760)
			expect(next.receipts.r1.revision):toBe(1)
			expect(record.revision):toBe(0)
		end)

		it("replays a retried request as applied and refuses a reused request id", function()
			local law = Turns.rules(config)
			local record = law.new("m1", { 11, 22 }, "ranked", fresh(1), 100)
			local next = law.commit(record, 11, request("r1", 0, "place:5"), play(record.state, 1, 5), 120, false)
			expect(law.admit(next, 11, request("r1", 0, "place:5"), 130, 2, false).status):toBe("applied")
			local reused = law.admit(next, 11, request("r1", 1, "place:6"), 130, 2, false)
			expect(reused.status):toBe("refused")
			assert(reused.status == "refused")
			expect(reused.reason):toBe("REQUEST_REUSED")
			local other = law.admit(next, 22, request("r1", 0, "place:5"), 130, 2, false)
			assert(other.status == "refused")
			expect(other.reason):toBe("REQUEST_REUSED")
		end)

		it("refuses outsiders, the wrong seat, stale revisions, ended matches and a clock behind the record", function()
			local law = Turns.rules(config)
			local record = law.new("m1", { 11, 22 }, "ranked", fresh(1), 100)
			local function reason(admission: Turns.Admission): string?
				return if admission.status == "refused" then admission.reason else nil
			end
			expect(reason(law.admit(record, 33, request("r1", 0, "x"), 110, 1, false))):toBe("FORBIDDEN")
			expect(reason(law.admit(record, 22, request("r1", 0, "x"), 110, 1, false))):toBe("TURN")
			expect(reason(law.admit(record, 11, request("r1", 1, "x"), 110, 1, false))):toBe("REVISION")
			expect(reason(law.admit(record, 11, request("r1", 0, "x"), 110, nil, false))):toBe("ENDED")
			expect(reason(law.admit(record, 11, request("r1", 0, "x"), 94, 1, false))):toBe("CLOCK")
			local skewed = law.admit(record, 11, request("r1", 0, "x"), 96, 1, false)
			assert(skewed.status == "admitted")
			expect(skewed.at):toBe(100)
			expect(law.admit(record, 22, request("r1", 0, "resign"), 110, 1, true).status):toBe("admitted")
		end)

		it("an ended commit clears the deadline", function()
			local law = Turns.rules(config)
			local record = law.new("m1", { 11, 22 }, "ranked", fresh(1), 100)
			local done = law.commit(record, 11, request("r1", 0, "x"), fresh(nil, 1), 120, true)
			expect(done.deadline):toBeNil()
			expect(pcall(law.commit, done, 11, request("r1", 1, "x"), done.state, 130, true)):toBe(false)
			expect(pcall(law.commit, record, 11, request("r2", 0, "x"), record.state, 90, false)):toBe(false)
		end)

		it("expires only an overdue match with a turn and lets the game decide the timeout", function()
			local law = Turns.rules(config)
			local record = law.new("m1", { 11, 22 }, "ranked", fresh(2), 100)
			local timeouts = 0
			local function timeout(board: Board, seat: number): Board
				timeouts += 1
				return { marks = board.marks, turn = nil, winner = 3 - seat }
			end
			expect(law.expire(record, 699, timeout, 2)):toBe(record)
			expect(law.expire(record, 700, timeout, nil)):toBe(record)
			local expired = law.expire(record, 700, timeout, 2)
			expect(expired.state.winner):toBe(1)
			expect(expired.deadline):toBeNil()
			expect(expired.revision):toBe(1)
			expect(timeouts):toBe(1)
			local casual = law.new("m2", { 11, 22 }, "casual", fresh(1), 100)
			expect(law.expire(casual, 1e9, timeout, 1)):toBe(casual)
		end)

		it("rejects invalid configuration", function()
			expect(pcall(Turns.rules, { deadlines = {}, clockSkew = -1, maximumPlayers = 2 })):toBe(false)
			expect(pcall(Turns.rules, { deadlines = {}, clockSkew = 1, maximumPlayers = 1 })):toBe(false)
			expect(pcall(Turns.rules, { deadlines = { x = -5 }, clockSkew = 1, maximumPlayers = 2 })):toBe(false)
			expect(Turns.seat(Turns.rules(config).new("m", { 4, 9 }, "casual", 0, 0), 9)):toBe(2)
		end)
	end)
end
