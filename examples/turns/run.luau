--!strict

local Inbox = require("../../src/core/match/inbox")
local Invitations = require("../../src/core/match/invitations")
local Mail = require("../../tools/fixtures/invitations")
local Pairing = require("../../src/core/match/pairing")
local Rating = require("../../src/core/match/rating")
local Search = require("../../src/core/match/search")
local Turns = require("../../src/core/match/turns")

type Count = { total: number, turn: number?, winner: number? }
type Row = { id: string, open: boolean, at: number, peer: number, revision: number }
type Entry = { token: string, peer: number? }

local DAY = 86400
local law = Turns.rules { deadlines = { friend = 3 * DAY }, clockSkew = 5, maximumPlayers = 2 }
local config: Inbox.Config<Row, Entry> = {
	activeLimit = 20,
	peerLimit = 2,
	retainedLimit = 50,
	open = function(row: Row): boolean
		return row.open
	end,
	updatedAt = function(row: Row): number
		return row.at
	end,
	rowPeer = function(row: Row): number?
		return row.peer
	end,
	entryPeer = function(entry: Entry): number?
		return entry.peer
	end,
	token = function(entry: Entry): string
		return entry.token
	end,
	newer = function(current: Row, incoming: Row): boolean
		return current.revision <= incoming.revision
	end,
}
local lists = Inbox.rules(config)

local inboxes: { [number]: Inbox.Inbox<Row, Entry> } = {}
local function inboxOf(player: number): Inbox.Inbox<Row, Entry>
	inboxes[player] = inboxes[player] or { ids = {}, rows = {}, pending = {} }
	return inboxes[player]
end

local function project(record: Turns.Record<Count>, token: string?)
	for seat, player in record.players do
		lists.project(inboxOf(player), record.id, {
			id = record.id,
			open = record.state.winner == nil,
			at = record.updatedAt,
			peer = record.players[3 - seat],
			revision = record.revision,
		}, token)
	end
end

local function create(id: string, players: { number }, now: number): Turns.Record<Count>
	for seat, player in players do
		assert(lists.reserve(inboxOf(player), id, { token = "create", peer = players[3 - seat] }) == nil)
	end
	local start: Count = { total = 0, turn = 1 }
	local record = law.new(id, players, "friend", start, now)
	project(record, "create")
	return record
end

local function add(
	record: Turns.Record<Count>,
	player: number,
	request: Turns.Request,
	amount: number,
	now: number
): (Turns.Record<Count>, Turns.Admission)
	local admission = law.admit(record, player, request, now, record.state.turn, false)
	if admission.status ~= "admitted" then
		return record, admission
	end
	assert(amount >= 1 and amount <= 3)
	local total = record.state.total + amount
	local won = total >= 21
	local state: Count =
		{ total = total, turn = if won then nil else 3 - admission.seat, winner = if won then admission.seat else nil }
	local saved = law.commit(record, player, request, state, admission.at, won)
	project(saved, request.id)
	return saved, admission
end

local match = create("m1", { 11, 22 }, 0)
match = add(match, 11, { id = "a", revision = 0, fingerprint = "3" }, 3, 60)
local replay
match, replay = add(match, 11, { id = "a", revision = 0, fingerprint = "3" }, 3, 61)
assert(replay.status == "applied" and match.state.total == 3)
local early
match, early = add(match, 11, { id = "b", revision = 1, fingerprint = "2" }, 2, 62)
assert(early.status == "refused" and early.reason == "TURN")
match = add(match, 22, { id = "c", revision = 1, fingerprint = "3" }, 3, DAY)
assert(match.state.total == 6 and match.deadline == 4 * DAY)

local timedOut = law.expire(match, 4 * DAY, function(state: Count, seat: number): Count
	return { total = state.total, turn = nil, winner = 3 - seat }
end, match.state.turn)
assert(timedOut.state.winner == 2 and timedOut.deadline == nil)
project(timedOut, nil)

local ratings = Rating.rules {
	initial = 1000,
	floor = 600,
	maximumGames = 100000,
	maximumFactor = 32,
	factor = function(standing: Rating.Standing): number
		return if standing.games < 10 then 32 else 16
	end,
}
local first, firstSaved = ratings.empty(), ratings.read({ rating = 1000, games = 0, wins = 0, losses = 0, draws = 0 })
assert(firstSaved ~= nil and firstSaved.rating == first.rating)
local settled = ratings.pair(first, ratings.empty(), timedOut.state.winner)
assert(settled[1].delta == -16 and settled[2].after.rating == 1016 and settled[2].after.wins == 1)

local search = Search.rules {
	maximumCandidates = 8,
	initialWindow = 20,
	step = 10,
	interval = 15,
	unrestrictedAfter = 120,
	ticket = function(entry: Search.Ticket): Search.Ticket
		return entry
	end,
	samePool = function(_a: Search.Ticket, _b: Search.Ticket): boolean
		return true
	end,
}
local start = 5 * DAY
local function enter(player: number, seat: number): Search.Ticket
	return {
		id = tostring(player),
		userId = player,
		rating = settled[seat].after.rating,
		createdAt = start - 30,
		expiresAt = start + 90,
	}
end
local host, guest = enter(11, 1), enter(22, 2)
assert(not search.compatible(host, guest, start - 1))
local opponent = assert(search.choose(host, { guest }, start, {}))
local function memory<T>(rows: { [string]: T }): Pairing.Store<T>
	return {
		get = function(id: string): (boolean, T?)
			return true, rows[id]
		end,
		update = function(id: string, transform: (T?) -> T?): (boolean, T?)
			local value = transform(rows[id])
			if value then
				rows[id] = value
			end
			return true, value
		end,
	}
end
local tickets: { [string]: Pairing.Ticket<Search.Ticket> } = {}
local pairs: { [string]: Pairing.Pair<Search.Ticket> } = {}
local games: { [string]: Turns.Record<Count> } = {}
local binding: Pairing.Config<Search.Ticket> = {
	tickets = memory(tickets),
	pairs = memory(pairs),
	now = function()
		return start
	end,
	project = function(entry)
		return entry
	end,
	equal = function(a, b)
		return a.id == b.id
			and a.userId == b.userId
			and a.rating == b.rating
			and a.createdAt == b.createdAt
			and a.expiresAt == b.expiresAt
	end,
	compatible = search.compatible,
	eligible = function(_a, _b)
		return true
	end,
	create = function(pair)
		if not games[pair.id] then
			games[pair.id] = create(pair.id, { pair.searches[1].userId, pair.searches[2].userId }, pair.createdAt)
			return { ok = false, code = "REPLY_LOST" }
		end
		return { ok = true, code = "FOUND" }
	end,
}
local coordinator = Pairing.new(binding)
assert(coordinator.enqueue(host).ok and coordinator.enqueue(opponent).ok)
assert(coordinator.claim("m2", { opponent.id, host.id }, 42).code == "REPLY_LOST")
local recovered = Pairing.new(binding).repair("m2")
local second = games[assert(recovered.matchId)]
assert((lists.reserve(inboxOf(11), "m3", { token = "create", peer = 22 })) == nil)
assert((lists.reserve(inboxOf(11), "m4", { token = "create", peer = 22 })) == "PEER_LIMIT")
local order: { string } = {}
for _, row in lists.ordered(inboxOf(11)) do
	table.insert(order, row.id .. (if row.open then ":open" else ":over"))
end
assert(table.concat(order, ",") == "m2:open,m1:over", table.concat(order, ","))
assert(inboxOf(11).pending.m3 ~= nil and second.revision == 0)

local nextGame = 3
local invites: Invitations.Config<string, string, Turns.Record<Count>> = {
	mail = Mail.mail(),
	sent = Mail.sent(),
	capacity = 8,
	blockLimit = 8,
	pageSize = 4,
	lifetime = DAY,
	retention = 3 * DAY,
	now = function()
		return start
	end,
	identity = function()
		local id = "m" .. tostring(nextGame)
		nextGame += 1
		return id, 42
	end,
	source = function(actor, id): (Invitations.Source<string, string>?, string)
		local seat = table.find(timedOut.players, actor)
		if id ~= timedOut.id or not seat or not timedOut.state.winner then
			return nil, "UNAVAILABLE"
		end
		return { opponent = timedOut.players[3 - seat], mode = "count", language = "en" }, "READY"
	end,
	create = function(item): ("saved" | "pending" | "closed", string)
		games[item.matchId] = games[item.matchId] or create(item.matchId, { item.from, item.to }, item.createdAt)
		return "saved", "CREATED"
	end,
	open = function(actor, id): (Turns.Record<Count>?, string)
		local game = games[id]
		if not game or not table.find(game.players, actor) then
			return nil, "FORBIDDEN"
		end
		return game, "READY"
	end,
}
local mail = Invitations.new(invites)
local offer = assert(mail.rematch(11, "m1", "again", "Host").invitation)
assert(offer.status == "pending" and not games[offer.matchId])
assert(assert(mail.rematch(11, "m1", "retry", "Host").invitation).id == offer.id)
local replayed = assert(mail.respond(22, offer.id, true).game)
assert(replayed.revision == 0 and replayed.id ~= timedOut.id and timedOut.state.winner == 2)
