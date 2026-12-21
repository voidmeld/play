--!strict

local Match = require("@play/src/core/match")

type Board = { marks: { [number]: number }, turn: number? }

local board: Board = { marks = {}, turn = 1 }
local played: Board = { marks = { [5] = 1 }, turn = 2 }

local turns = Match.turns.rules({ deadlines = { ranked = 600 }, clockSkew = 5, maximumPlayers = 2 })
local record = turns.new("match-1", { 11, 22 }, "ranked", board, 100)
local request = { id = "request-1", revision = record.revision, fingerprint = "place:5" }
local admission = turns.admit(record, 11, request, 160, record.state.turn, false)
assert(admission.status == "admitted" and admission.seat == 1)
local committed = turns.commit(record, 11, request, played, admission.at, false)
assert(committed.revision == 1 and committed.deadline == 760)
assert(turns.admit(committed, 11, request, 161, committed.state.turn, false).status == "applied")
local early = turns.admit(committed, 11, { id = "request-2", revision = 1, fingerprint = "place:1" }, 162, 2, false)
assert(early.status == "refused" and early.reason == "TURN")

assert(record.revision == 0 and record.deadline == 700 and next(record.receipts) == nil)
assert(committed.receipts["request-1"].revision == 1 and committed.state == played)
local reused = turns.admit(committed, 22, request, 163, 2, false)
assert(reused.status == "refused" and reused.reason == "REQUEST_REUSED")
local expired = turns.expire(committed, 760, function(state: Board, _seat: number): Board
	return { marks = state.marks, turn = nil }
end, committed.state.turn)
assert(expired.revision == 2 and expired.deadline == nil and expired.state.turn == nil)
assert(turns.expire(committed, 759, function(state: Board): Board
	return state
end, 2) == committed)

local ratings = Match.rating.rules({
	initial = 1000,
	floor = 100,
	maximumGames = 100000,
	maximumFactor = 32,
	factor = function(): number
		return 32
	end,
})
local changes = ratings.pair(ratings.empty(), ratings.empty(), 1)
assert(changes[1].delta == 16 and changes[2].delta == -16)
assert(changes[1].after.wins == 1 and changes[2].after.losses == 1)
assert(ratings.read(changes[1].after) ~= nil and ratings.read({ rating = 5000, games = 1 }) == nil)
