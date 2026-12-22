--!strict

local Codec = require("../../src/kernel/codec")
local ProjectedWrite = require("../../src/core/persistence/projected-write")
local Result = require("../../src/kernel/result")
local Store = require("../../src/kernel/store")
local Value = require("../../src/kernel/value")

type Match = {
	revision: number,
	players: { number },
	turn: number,
	moves: number,
	chats: number,
	receipts: { [string]: boolean },
}
type Row = { revision: number, turn: number, chats: number }
type Inbox = { rows: { [string]: Row }, pending: { [string]: { [string]: boolean } } }
type Listed = { id: string, revision: number, yourTurn: boolean, chats: number, waiting: { string } }
type Change = ProjectedWrite.Change<Match>

local LIMIT = 20
local MATCH_FIELDS: { [string]: boolean } =
	{ revision = true, players = true, turn = true, moves = true, chats = true, receipts = true }
local ROW_FIELDS: { [string]: boolean } = { revision = true, turn = true, chats = true }

local values: { [string]: unknown } = {}
local fault: { key: string, skip: number, how: "dropped" | "lost" }? = nil
local pause: string? = nil
local saves = 0

local function copy(value: unknown): unknown
	return Result.unwrap(Codec.copyData(value))
end

local function failing(key: string): string?
	local planned = fault
	if planned == nil or planned.key ~= key then
		return nil
	end
	if planned.skip > 0 then
		planned.skip -= 1
		return nil
	end
	fault = nil
	return planned.how
end

local store: Store.Port = {
	read = function(key: string): Result.Result<Store.Readback>
		return Result.ok(copy(values[key]))
	end,
	update = function(key: string, transform: Store.Transform): Result.Result<Store.Readback>
		if pause == key then
			pause = nil
			coroutine.yield()
		end
		local how = failing(key)
		if how == "dropped" then
			return Result.fail("store_failure")
		end
		local written = transform(copy(values[key]))
		if written == nil then
			return Result.fail("callback_cancelled")
		end
		values[key] = copy(written)
		if string.sub(key, 1, 6) == "match:" then
			saves += 1
		end
		if how == "lost" then
			return Result.fail("store_failure")
		end
		return Result.ok(copy(written))
	end,
}

local function inboxKey(player: number): string
	return "inbox:" .. tostring(player)
end

local function decodeMatch(raw: unknown): (Match?, string?)
	local row = Value.record(raw, MATCH_FIELDS, true)
	if row == nil then
		return nil, "match_invalid"
	end
	local revision, turn = Value.whole(row.revision, 1, 1000000), Value.whole(row.turn, 1, 1000000000)
	local moves, chats = Value.whole(row.moves, 0, 1000000), Value.whole(row.chats, 0, 1000000)
	local seated, held = Value.dense(row.players, 2), Value.raw(row.receipts)
	if revision == nil or turn == nil or moves == nil or chats == nil or seated == nil or held == nil then
		return nil, "match_invalid"
	end
	local players: { number } = {}
	for _, player in seated do
		if type(player) ~= "number" then
			return nil, "match_invalid"
		end
		table.insert(players, player)
	end
	local receipts: { [string]: boolean } = {}
	for token in held do
		if type(token) ~= "string" then
			return nil, "match_invalid"
		end
		receipts[token] = true
	end
	return { revision = revision, players = players, turn = turn, moves = moves, chats = chats, receipts = receipts },
		nil
end

local function encodeMatch(record: Match): unknown
	return {
		revision = record.revision,
		players = table.clone(record.players),
		turn = record.turn,
		moves = record.moves,
		chats = record.chats,
		receipts = table.clone(record.receipts),
	}
end

local function decodeInbox(raw: unknown): (Inbox?, string?)
	local inbox: Inbox = { rows = {}, pending = {} }
	if raw == nil then
		return inbox, nil
	end
	local fields = Value.record(raw, { rows = true, pending = true }, true)
	local listed = if fields ~= nil then Value.raw(fields.rows) else nil
	local waiting = if fields ~= nil then Value.raw(fields.pending) else nil
	if listed == nil or waiting == nil then
		return nil, "inbox_invalid"
	end
	for id, value in listed do
		local row = Value.record(value, ROW_FIELDS, true)
		local revision = if row ~= nil then Value.whole(row.revision, 1, 1000000) else nil
		local turn = if row ~= nil then Value.whole(row.turn, 1, 1000000000) else nil
		local chats = if row ~= nil then Value.whole(row.chats, 0, 1000000) else nil
		if type(id) ~= "string" or revision == nil or turn == nil or chats == nil then
			return nil, "inbox_invalid"
		end
		inbox.rows[id] = { revision = revision, turn = turn, chats = chats }
	end
	for id, value in waiting do
		local held = Value.raw(value)
		if type(id) ~= "string" or held == nil then
			return nil, "inbox_invalid"
		end
		local tokens: { [string]: boolean } = {}
		for token in held do
			if type(token) ~= "string" then
				return nil, "inbox_invalid"
			end
			tokens[token] = true
		end
		inbox.pending[id] = tokens
	end
	return inbox, nil
end

local function encodeInbox(inbox: Inbox): unknown
	local rows: { [string]: Row } = {}
	for id, row in inbox.rows do
		rows[id] = { revision = row.revision, turn = row.turn, chats = row.chats }
	end
	local pending: { [string]: { [string]: boolean } } = {}
	for id, tokens in inbox.pending do
		pending[id] = table.clone(tokens)
	end
	return { rows = rows, pending = pending }
end

local function mark(raw: unknown, _key: string, id: string, token: string, _record: Match): (unknown, string?)
	local inbox, invalid = decodeInbox(raw)
	if inbox == nil then
		return nil, invalid
	end
	local tokens = inbox.pending[id] or {}
	if tokens[token] then
		return nil, nil
	end
	if inbox.rows[id] == nil and inbox.pending[id] == nil then
		local held = 0
		for _ in inbox.rows do
			held += 1
		end
		for waiting in inbox.pending do
			held += if inbox.rows[waiting] == nil then 1 else 0
		end
		if held >= LIMIT then
			return nil, "inbox_full"
		end
	end
	tokens[token] = true
	inbox.pending[id] = tokens
	return encodeInbox(inbox), nil
end

local function project(raw: unknown, _key: string, id: string, record: Match?, token: string?): (unknown, string?)
	local inbox, invalid = decodeInbox(raw)
	if inbox == nil then
		return nil, invalid
	end
	local row = inbox.rows[id]
	if record == nil then
		inbox.rows[id] = nil
	elseif row == nil or row.revision < record.revision then
		inbox.rows[id] = { revision = record.revision, turn = record.turn, chats = record.chats }
	end
	local tokens = inbox.pending[id]
	if token ~= nil and tokens ~= nil then
		tokens[token] = nil
		if next(tokens) == nil then
			inbox.pending[id] = nil
		end
	end
	return encodeInbox(inbox), nil
end

local function server(): ProjectedWrite.API<Match>
	return ProjectedWrite.configure({
		records = store,
		views = store,
		recordKey = function(id: string): string
			return "match:" .. id
		end,
		decode = decodeMatch,
		encode = encodeMatch,
		viewKeys = function(record: Match): { string }
			return { inboxKey(record.players[1]), inboxKey(record.players[2]) }
		end,
		mark = mark,
		project = project,
	})
end

local function receipted(current: Match, token: string): Match
	local after = table.clone(current)
	after.revision += 1
	after.receipts = table.clone(current.receipts)
	after.receipts[token] = true
	return after
end

local function create(token: string, challenger: number, challenged: number): Change
	return function(current: Match?): (Match?, string?)
		if current ~= nil and current.receipts[token] then
			return current, nil
		elseif current ~= nil then
			return nil, "match_exists"
		end
		return {
			revision = 1,
			players = { challenger, challenged },
			turn = challenged,
			moves = 0,
			chats = 0,
			receipts = { [token] = true },
		},
			nil
	end
end

local function move(token: string, player: number): Change
	return function(current: Match?): (Match?, string?)
		if current == nil then
			return nil, "match_missing"
		end
		if current.receipts[token] then
			return current, nil
		end
		if current.turn ~= player then
			return nil, "not_your_turn"
		end
		local after = receipted(current, token)
		after.moves += 1
		after.turn = if current.players[1] == player then current.players[2] else current.players[1]
		return after, nil
	end
end

local function chat(token: string): Change
	return function(current: Match?): (Match?, string?)
		if current == nil then
			return nil, "match_missing"
		end
		if current.receipts[token] then
			return current, nil
		end
		local after = receipted(current, token)
		after.chats += 1
		return after, nil
	end
end

local function list(player: number): { Listed }
	local inbox = assert(decodeInbox(Result.unwrap(store.read(inboxKey(player)))))
	local ids: { string } = {}
	for id in inbox.rows do
		table.insert(ids, id)
	end
	table.sort(ids)
	local listed: { Listed } = {}
	for _, id in ids do
		local row = inbox.rows[id]
		local waiting: { string } = {}
		for token in inbox.pending[id] or {} do
			table.insert(waiting, token)
		end
		table.insert(listed, {
			id = id,
			revision = row.revision,
			yourTurn = row.turn == player,
			chats = row.chats,
			waiting = waiting,
		})
	end
	return listed
end

local function shows(player: number, revision: number, yourTurn: boolean, chats: number, waiting: string?): boolean
	local listed = list(player)
	local entry = listed[1]
	return #listed == 1
		and entry.id == "m-1"
		and entry.revision == revision
		and entry.yourTurn == yourTurn
		and entry.chats == chats
		and entry.waiting[1] == waiting
		and #entry.waiting <= 1
end

local serverA, serverB = server(), server()

local created = serverA.commit("m-1", "create-1", create("create-1", 11, 22))
assert(created.ok and created.saved and created.projected)
assert(shows(11, 1, false, 0, nil) and shows(22, 1, true, 0, nil))
assert(serverB.commit("m-1", "create-9", create("create-9", 22, 11)).reason == "match_exists")
assert(serverA.commit("m-1", "move-0", move("move-0", 11)).reason == "not_your_turn" and saves == 1)

pause = "match:m-1"
local moved: ProjectedWrite.Outcome<Match>? = nil
local moving = coroutine.create(function()
	moved = serverB.commit("m-1", "move-1", move("move-1", 22))
end)
assert(coroutine.resume(moving))
assert(coroutine.status(moving) == "suspended" and shows(11, 1, false, 0, "move-1"))
local chatted = serverA.commit("m-1", "chat-1", chat("chat-1"))
assert(chatted.ok and chatted.projected and assert(chatted.record).revision == 2)
assert(coroutine.resume(moving))
local merged = assert(assert(moved).record)
assert(assert(moved).ok and assert(moved).projected)
assert(merged.revision == 3 and merged.moves == 1 and merged.chats == 1 and merged.turn == 11)
assert(shows(11, 3, true, 1, nil) and shows(22, 3, false, 1, nil))

fault = { key = "inbox:22", skip = 1, how = "dropped" }
local behind = serverA.commit("m-1", "move-2", move("move-2", 11))
assert(behind.ok and behind.saved and not behind.projected)
assert(behind.key == "inbox:22" and behind.reason == "store_failed")
assert(shows(11, 4, false, 1, nil) and shows(22, 3, false, 1, "move-2"))
local repaired = serverB.repair("m-1", "move-2")
assert(repaired.ok and repaired.projected and assert(repaired.record).revision == 4)
assert(shows(22, 4, true, 1, nil))

fault = { key = "match:m-1", skip = 0, how = "lost" }
local uncertain = serverB.commit("m-1", "move-3", move("move-3", 22))
assert(not uncertain.ok and not uncertain.saved and uncertain.reason == "store_failed")
assert(saves == 5 and shows(11, 4, false, 1, "move-3") and shows(22, 4, true, 1, "move-3"))
local caught = serverA.repair("m-1", list(11)[1].waiting[1], { inboxKey(11) })
assert(caught.ok and caught.projected and assert(caught.record).revision == 5)
assert(shows(11, 5, true, 1, nil) and shows(22, 5, false, 1, nil))
local replayed = serverB.commit("m-1", "move-3", move("move-3", 22))
assert(replayed.ok and replayed.saved and replayed.projected and saves == 5)
assert(assert(replayed.record).moves == 3)

local gone = serverA.repair("m-7", nil, { inboxKey(11) })
assert(gone.ok and not gone.saved and gone.projected)
assert(shows(11, 5, true, 1, nil) and shows(22, 5, false, 1, nil))

print("Async inbox: one match at revision 5 with a merged move and chat, a repaired row and a replayed save")
