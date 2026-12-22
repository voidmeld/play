--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("../../kernel/codec")
local Port = require("../../../tools/fixtures/persistence/port")
local ProjectedWrite = require("./projected-write")
local Result = require("../../kernel/result")
local Store = require("../../kernel/store")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type Match = {
	revision: number,
	players: { number },
	receipts: { [string]: boolean },
	moves: { [number]: number },
}
type Row = { revision: number }
type Inbox = { rows: { [string]: Row }, pending: { [string]: string } }
type Writes = ProjectedWrite.API<Match>
type Outcome = ProjectedWrite.Outcome<Match>
type Change = ProjectedWrite.Change<Match>
type Rules = {
	recordKey: (id: string) -> string,
	decode: (raw: unknown) -> (Match?, string?),
	encode: (record: Match) -> unknown,
	viewKeys: (record: Match) -> { string },
	mark: (raw: unknown, key: string, id: string, token: string, record: Match) -> (unknown, string?),
	project: (raw: unknown, key: string, id: string, record: Match?, token: string?) -> (unknown, string?),
}

local LIMIT = 2
local MATCH_FIELDS: { [string]: boolean } = { revision = true, players = true, receipts = true, moves = true }
local INBOX_FIELDS: { [string]: boolean } = { rows = true, pending = true }
local ROW_FIELDS: { [string]: boolean } = { revision = true }

local function recordKey(id: string): string
	return "match:" .. id
end

local function decodeMatch(raw: unknown): (Match?, string?)
	if raw == nil then
		error("the decoder received no value")
	end
	local row = Value.record(raw, MATCH_FIELDS, true)
	if row == nil then
		return nil, "match_invalid"
	end
	local revision = Value.whole(row.revision, 1, 1000000)
	local listed = Value.dense(row.players, 8)
	local held, counted = Value.raw(row.receipts), Value.raw(row.moves)
	if revision == nil or listed == nil or held == nil or counted == nil then
		return nil, "match_invalid"
	end
	local players: { number } = {}
	for _, player in listed do
		if type(player) ~= "number" then
			return nil, "match_invalid"
		end
		table.insert(players, player)
	end
	local receipts: { [string]: boolean } = {}
	for token, value in held do
		if type(token) ~= "string" or value ~= true then
			return nil, "match_invalid"
		end
		receipts[token] = true
	end
	local moves: { [number]: number } = {}
	for key, value in counted do
		local player = tonumber(key)
		if player == nil or type(value) ~= "number" then
			return nil, "match_invalid"
		end
		moves[player] = value
	end
	return { revision = revision, players = players, receipts = receipts, moves = moves }, nil
end

local function encodeMatch(record: Match): unknown
	return {
		revision = record.revision,
		players = table.clone(record.players),
		receipts = table.clone(record.receipts),
		moves = table.clone(record.moves),
	}
end

local function decodeInbox(raw: unknown): (Inbox?, string?)
	if raw == nil then
		return { rows = {}, pending = {} }, nil
	end
	local fields = Value.record(raw, INBOX_FIELDS)
	local listed = if fields ~= nil then Value.raw(fields.rows) else nil
	if fields == nil or listed == nil then
		return nil, "inbox_invalid"
	end
	local rows: { [string]: Row } = {}
	for id, value in listed do
		local row = Value.record(value, ROW_FIELDS, true)
		local revision = if row ~= nil then Value.whole(row.revision, 1, 1000000) else nil
		if type(id) ~= "string" or revision == nil then
			return nil, "inbox_invalid"
		end
		rows[id] = { revision = revision }
	end
	local pending: { [string]: string } = {}
	for id, token in Value.raw(fields.pending) or {} do
		if type(id) ~= "string" or type(token) ~= "string" then
			return nil, "inbox_invalid"
		end
		pending[id] = token
	end
	return { rows = rows, pending = pending }, nil
end

local function encodeInbox(inbox: Inbox): unknown
	local rows: { [string]: Row } = {}
	for id, row in inbox.rows do
		rows[id] = { revision = row.revision }
	end
	return { rows = rows, pending = table.clone(inbox.pending) }
end

local function inboxKey(player: number): string
	return "inbox:" .. tostring(player)
end

local function playerOf(key: string): number?
	return tonumber(string.match(key, "^inbox:(%d+)$") or "")
end

local function plays(record: Match, key: string): boolean
	local player = playerOf(key)
	return player ~= nil and table.find(record.players, player) ~= nil
end

local function viewKeys(record: Match): { string }
	local keys: { string } = {}
	for _, player in record.players do
		table.insert(keys, inboxKey(player))
	end
	return table.freeze(keys)
end

local function mark(raw: unknown, key: string, id: string, token: string, record: Match): (unknown, string?)
	local inbox, invalid = decodeInbox(raw)
	if inbox == nil then
		return nil, invalid
	end
	if inbox.pending[id] == token or (inbox.rows[id] == nil and not plays(record, key)) then
		return nil, nil
	end
	if inbox.rows[id] == nil and inbox.pending[id] == nil then
		local held = 0
		for _ in inbox.rows do
			held += 1
		end
		for waiting in inbox.pending do
			if inbox.rows[waiting] == nil then
				held += 1
			end
		end
		if held >= LIMIT then
			return nil, "inbox_full"
		end
	end
	inbox.pending[id] = token
	return encodeInbox(inbox), nil
end

local function project(raw: unknown, key: string, id: string, record: Match?, token: string?): (unknown, string?)
	local inbox, invalid = decodeInbox(raw)
	if inbox == nil then
		return nil, invalid
	end
	local row = inbox.rows[id]
	local changed = false
	if record == nil or not plays(record, key) then
		changed = row ~= nil
		inbox.rows[id] = nil
	elseif row == nil or row.revision < record.revision then
		changed = true
		inbox.rows[id] = { revision = record.revision }
	end
	if token ~= nil and inbox.pending[id] == token then
		changed = true
		inbox.pending[id] = nil
	end
	if not changed then
		return nil, nil
	end
	return encodeInbox(inbox), nil
end

local function rules(): Rules
	return {
		recordKey = recordKey,
		decode = decodeMatch,
		encode = encodeMatch,
		viewKeys = viewKeys,
		mark = mark,
		project = project,
	}
end

local function configureWith(records: Store.Port, views: Store.Port, rules: Rules): Writes
	return ProjectedWrite.configure({
		records = records,
		views = views,
		recordKey = rules.recordKey,
		decode = rules.decode,
		encode = rules.encode,
		viewKeys = rules.viewKeys,
		mark = rules.mark,
		project = rules.project,
	})
end

local function configure(store: Store.Port): Writes
	return configureWith(store, store, rules())
end

local function create(token: string, players: { number }): Change
	return function(current: Match?): (Match?, string?)
		if current ~= nil then
			if current.receipts[token] then
				return current, nil
			end
			return nil, "match_exists"
		end
		local started: Match =
			{ revision = 1, players = table.clone(players), receipts = { [token] = true }, moves = {} }
		return Value.freezeDeep(started), nil
	end
end

local function moved(current: Match, token: string, player: number): Match
	local receipts = table.clone(current.receipts)
	receipts[token] = true
	local moves = table.clone(current.moves)
	moves[player] = (moves[player] or 0) + 1
	local after: Match = {
		revision = current.revision + 1,
		players = table.clone(current.players),
		receipts = receipts,
		moves = moves,
	}
	return Value.freezeDeep(after)
end

local function move(token: string, player: number, revision: number?, quiet: boolean?): Change
	return function(current: Match?): (Match?, string?)
		if current == nil then
			return nil, "match_missing"
		end
		if current.receipts[token] then
			return if quiet then nil else current, nil
		end
		if revision ~= nil and current.revision ~= revision then
			return nil, "stale_revision"
		end
		if table.find(current.players, player) == nil then
			return nil, "not_playing"
		end
		return moved(current, token, player), nil
	end
end

local function join(token: string, player: number): Change
	return function(current: Match?): (Match?, string?)
		if current == nil then
			return nil, "match_missing"
		end
		if current.receipts[token] then
			return current, nil
		end
		local receipts = table.clone(current.receipts)
		receipts[token] = true
		local players = table.clone(current.players)
		table.insert(players, player)
		local after: Match = {
			revision = current.revision + 1,
			players = players,
			receipts = receipts,
			moves = table.clone(current.moves),
		}
		return Value.freezeDeep(after), nil
	end
end

local function leave(token: string, player: number): Change
	return function(current: Match?): (Match?, string?)
		if current == nil then
			return nil, "match_missing"
		end
		if current.receipts[token] then
			return current, nil
		end
		local receipts = table.clone(current.receipts)
		receipts[token] = true
		local players: { number } = {}
		for _, seated in current.players do
			if seated ~= player then
				table.insert(players, seated)
			end
		end
		local after: Match = {
			revision = current.revision + 1,
			players = players,
			receipts = receipts,
			moves = table.clone(current.moves),
		}
		return Value.freezeDeep(after), nil
	end
end

local function alone(token: string, player: number): Change
	return function(current: Match?): (Match?, string?)
		if current == nil then
			return nil, "match_missing"
		end
		if current.receipts[token] then
			return current, nil
		end
		local receipts = table.clone(current.receipts)
		receipts[token] = true
		local after: Match = {
			revision = current.revision + 1,
			players = { player },
			receipts = receipts,
			moves = table.clone(current.moves),
		}
		return Value.freezeDeep(after), nil
	end
end

local function seat(token: string): Change
	return function(current: Match?): (Match?, string?)
		if current == nil then
			return nil, "match_missing"
		end
		return join(token, 30 + current.revision)(current)
	end
end

local function field(value: unknown, name: string): unknown
	local row = Value.raw(value)
	return if row ~= nil then row[name] else nil
end

local function revisionOf(scene: Port.Scene, id: string): number
	local revision = field(scene.values[recordKey(id)], "revision")
	return if type(revision) == "number" then revision else 0
end

local function receiptsOf(scene: Port.Scene, id: string): number
	local count = 0
	for _ in Value.raw(field(scene.values[recordKey(id)], "receipts")) or {} do
		count += 1
	end
	return count
end

local function receipt(scene: Port.Scene, id: string, token: string): boolean
	return field(field(scene.values[recordKey(id)], "receipts"), token) == true
end

local function movesOf(scene: Port.Scene, id: string, player: number): unknown
	return field(field(scene.values[recordKey(id)], "moves"), tostring(player))
end

local function rowOf(scene: Port.Scene, player: number, id: string): number
	local revision = field(field(field(scene.values[inboxKey(player)], "rows"), id), "revision")
	return if type(revision) == "number" then revision else 0
end

local function pendingOf(scene: Port.Scene, player: number, id: string): unknown
	return field(field(scene.values[inboxKey(player)], "pending"), id)
end

local function unsettled(scene: Port.Scene, id: string, players: { number }): { string }
	local bad: { string } = {}
	local revision = revisionOf(scene, id)
	for _, player in players do
		local row = rowOf(scene, player, id)
		if row ~= revision then
			table.insert(
				bad,
				string.format("%s shows %s at %d, the record is at %d", inboxKey(player), id, row, revision)
			)
		end
		local waiting = pendingOf(scene, player, id)
		if waiting ~= nil then
			table.insert(bad, string.format("%s keeps the mark %s for %s", inboxKey(player), tostring(waiting), id))
		end
	end
	return bad
end

local function watcher(scene: Port.Scene, id: string, players: { number }): () -> ()
	local rows: { [number]: number } = {}
	local record = 0
	return function()
		local revision = revisionOf(scene, id)
		if revision < record then
			error(string.format("the record went back from %d to %d", record, revision))
		end
		if receiptsOf(scene, id) ~= revision then
			error(string.format("the record at %d holds %d receipts", revision, receiptsOf(scene, id)))
		end
		record = revision
		for _, player in players do
			local row = rowOf(scene, player, id)
			if row < (rows[player] or 0) then
				error(string.format("%s went back from %d to %d", inboxKey(player), rows[player], row))
			end
			if row > revision then
				error(string.format("%s is at %d ahead of the record at %d", inboxKey(player), row, revision))
			end
			rows[player] = row
		end
	end
end

local function snapshot(scene: Port.Scene): unknown
	local copied = Codec.copyData(scene.values)
	assert(copied.ok)
	return copied.value
end

local function logged(scene: Port.Scene, log: { string }): Store.Port
	return scene.process(function(kind: string, key: string)
		table.insert(log, kind .. " " .. key)
	end)
end

local function yielding(scene: Port.Scene): Writes
	return configure(scene.process(function(_kind: string, _key: string)
		coroutine.yield()
	end))
end

local function started(): Port.Scene
	local scene = Port.new()
	assert(configure(scene.port).commit("m1", "create-1", create("create-1", { 11, 22 })).ok)
	return scene
end

local function seeded(): Port.Scene
	local scene = Port.new()
	scene.seed("match:m1", { revision = 1, players = { 11, 22 }, receipts = { ["create-1"] = true }, moves = {} })
	scene.seed("inbox:11", { rows = { m1 = { revision = 1 } }, pending = {} })
	scene.seed("inbox:22", { rows = { m1 = { revision = 1 } }, pending = {} })
	return scene
end

local function bypass(scene: Port.Scene, id: string, token: string, player: number, rows: { number })
	local current = assert(decodeMatch(scene.values[recordKey(id)]))
	local after = moved(current, token, player)
	scene.seed(recordKey(id), encodeMatch(after))
	for _, seated in rows do
		local inbox = assert(decodeInbox(scene.values[inboxKey(seated)]))
		inbox.rows[id] = { revision = after.revision }
		scene.seed(inboxKey(seated), encodeInbox(inbox))
	end
end

local function admit(scene: Port.Scene, id: string, token: string, player: number)
	local current = assert(decodeMatch(scene.values[recordKey(id)]))
	scene.seed(recordKey(id), encodeMatch(assert(join(token, player)(current))))
end

local function explore(start: () -> ({ thread }, (finished: boolean) -> ())): number
	local prefix: { number } = {}
	local runs = 0
	while true do
		local threads, observe = start()
		local choices: { number } = {}
		local options: { number } = {}
		while true do
			local live: { thread } = {}
			for _, thread in threads do
				if coroutine.status(thread) ~= "dead" then
					table.insert(live, thread)
				end
			end
			if #live == 0 then
				break
			end
			local choice = prefix[#choices + 1] or 1
			table.insert(choices, choice)
			table.insert(options, #live)
			assert(coroutine.resume(live[choice]))
			observe(false)
		end
		observe(true)
		runs += 1
		local last = #choices
		while last > 0 and choices[last] >= options[last] do
			last -= 1
		end
		if last == 0 then
			return runs
		end
		prefix = table.move(choices, 1, last, 1, {})
		prefix[last] += 1
	end
end

local function staggered(start: () -> ({ thread }, (finished: boolean) -> ())): number
	local runs = 0
	for lead = 1, 2 do
		for early = 0, 12 do
			for late = 0, 12 do
				local threads, observe = start()
				local first, second = threads[lead], threads[3 - lead]
				local function advance(thread: thread, steps: number)
					for _ = 1, steps do
						if coroutine.status(thread) == "dead" then
							return
						end
						assert(coroutine.resume(thread))
						observe(false)
					end
				end
				advance(first, early)
				advance(second, late)
				advance(first, 64)
				advance(second, 64)
				assert(coroutine.status(first) == "dead" and coroutine.status(second) == "dead")
				observe(true)
				runs += 1
			end
		end
	end
	return runs
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("persistence projected write", function()
		it("marks each view in sorted key order, saves the record, then derives each row from it", function()
			local scene = Port.new()
			local log: { string } = {}
			local seen: { unknown } = {}
			local writes = configure(scene.process(function(kind: string, key: string)
				table.insert(log, kind .. " " .. key)
				if kind == "update" and key == "match:m1" then
					table.insert(seen, snapshot(scene))
				end
			end))
			local outcome = writes.commit("m1", "create-1", create("create-1", { 22, 11 }))
			expect(outcome):toEqual({
				ok = true,
				record = { revision = 1, players = { 22, 11 }, receipts = { ["create-1"] = true }, moves = {} },
				projected = true,
				saved = true,
			})
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update match:m1",
				"update inbox:11",
				"update inbox:22",
			})
			expect(seen):toEqual({
				{
					["inbox:11"] = { rows = {}, pending = { m1 = "create-1" } },
					["inbox:22"] = { rows = {}, pending = { m1 = "create-1" } },
				},
			})
			expect(snapshot(scene)):toEqual({
				["match:m1"] = { revision = 1, players = { 22, 11 }, receipts = { ["create-1"] = true }, moves = {} },
				["inbox:11"] = { rows = { m1 = { revision = 1 } }, pending = {} },
				["inbox:22"] = { rows = { m1 = { revision = 1 } }, pending = {} },
			})

			table.clear(log)
			table.clear(seen)
			local second = writes.commit("m1", "move-1", move("move-1", 22, 1))
			expect(second):toEqual({
				ok = true,
				record = {
					revision = 2,
					players = { 22, 11 },
					receipts = { ["create-1"] = true, ["move-1"] = true },
					moves = { [22] = 1 },
				},
				projected = true,
				saved = true,
			})
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update match:m1",
				"update inbox:11",
				"update inbox:22",
			})
			expect(field(seen[1], "inbox:11")):toEqual({ rows = { m1 = { revision = 1 } }, pending = { m1 = "move-1" } })
			expect(field(seen[1], "inbox:22")):toEqual({ rows = { m1 = { revision = 1 } }, pending = { m1 = "move-1" } })
			expect(snapshot(scene)):toEqual({
				["match:m1"] = {
					revision = 2,
					players = { 22, 11 },
					receipts = { ["create-1"] = true, ["move-1"] = true },
					moves = { ["22"] = 1 },
				},
				["inbox:11"] = { rows = { m1 = { revision = 2 } }, pending = {} },
				["inbox:22"] = { rows = { m1 = { revision = 2 } }, pending = {} },
			})
		end)

		it("hands each rule the stored value, the key, the id, the token and the record", function()
			local scene = started()
			local calls: { unknown } = {}
			local spied: Rules = {
				recordKey = recordKey,
				decode = decodeMatch,
				encode = encodeMatch,
				viewKeys = viewKeys,
				mark = function(
					raw: unknown,
					key: string,
					id: string,
					token: string,
					record: Match
				): (unknown, string?)
					table.insert(calls, { "mark", raw, key, id, token, record.revision })
					return mark(raw, key, id, token, record)
				end,
				project = function(
					raw: unknown,
					key: string,
					id: string,
					record: Match?,
					token: string?
				): (unknown, string?)
					table.insert(
						calls,
						{ "project", raw, key, id, token, if record ~= nil then record.revision else 0 }
					)
					return project(raw, key, id, record, token)
				end,
			}
			local writes = configureWith(scene.port, scene.port, spied)
			assert(writes.commit("m1", "move-1", move("move-1", 11, 1)).ok)
			local row = { rows = { m1 = { revision = 1 } }, pending = {} }
			local marked = { rows = { m1 = { revision = 1 } }, pending = { m1 = "move-1" } }
			expect(calls):toEqual({
				{ "mark", row, "inbox:11", "m1", "move-1", 2 },
				{ "mark", row, "inbox:22", "m1", "move-1", 2 },
				{ "project", marked, "inbox:11", "m1", "move-1", 2 },
				{ "project", marked, "inbox:22", "m1", "move-1", 2 },
			})

			table.clear(calls)
			assert(writes.repair("m1", nil, { "inbox:33" }).ok)
			local current = { rows = { m1 = { revision = 2 } }, pending = {} }
			expect(calls):toEqual({
				{ "project", current, "inbox:11", "m1", nil, 2 },
				{ "project", current, "inbox:22", "m1", nil, 2 },
				{ "project", nil, "inbox:33", "m1", nil, 2 },
			})

			table.clear(calls)
			assert(writes.repair("m9", "late", { "inbox:22" }).ok)
			expect(calls):toEqual({ { "project", current, "inbox:22", "m9", "late", 0 } })
		end)

		it("keeps records and rows in their own stores and leaves the rows of other records alone", function()
			local records, views = Port.new(), Port.new()
			local writes = configureWith(records.port, views.port, rules())
			assert(writes.commit("m1", "create-1", create("create-1", { 11, 22 })).ok)
			assert(writes.commit("m2", "create-2", create("create-2", { 22, 11 })).ok)
			assert(writes.commit("m1", "move-1", move("move-1", 11, 1)).ok)
			expect(snapshot(records)):toEqual({
				["match:m1"] = {
					revision = 2,
					players = { 11, 22 },
					receipts = { ["create-1"] = true, ["move-1"] = true },
					moves = { ["11"] = 1 },
				},
				["match:m2"] = { revision = 1, players = { 22, 11 }, receipts = { ["create-2"] = true }, moves = {} },
			})
			expect(snapshot(views)):toEqual({
				["inbox:11"] = { rows = { m1 = { revision = 2 }, m2 = { revision = 1 } }, pending = {} },
				["inbox:22"] = { rows = { m1 = { revision = 2 }, m2 = { revision = 1 } }, pending = {} },
			})
			expect(Result.unwrap(records.port.read("inbox:11"))):toBe(nil)
			expect(Result.unwrap(views.port.read("match:m1"))):toBe(nil)

			local updates = records.updates() + views.updates()
			local empty = writes.commit("m3", "create-3", create("create-3", {}))
			expect(empty):toEqual({
				ok = true,
				record = { revision = 1, players = {}, receipts = { ["create-3"] = true }, moves = {} },
				projected = true,
				saved = true,
			})
			expect(records.updates() + views.updates() - updates):toBe(1)
		end)

		it("reports what is saved and what is derived when any one write is dropped or its reply is lost", function()
			local created: Match =
				{ revision = 1, players = { 11, 22 }, receipts = { ["create-1"] = true }, moves = {} }
			local played: Match = {
				revision = 2,
				players = { 11, 22 },
				receipts = { ["create-1"] = true, ["move-1"] = true },
				moves = { [22] = 1 },
			}
			local keys = { "inbox:11", "inbox:22", "match:m1", "inbox:11", "inbox:22" }
			local cases: { { before: number, token: string, change: Change, record: Match } } = {
				{ before = 0, token = "create-1", change = create("create-1", { 11, 22 }), record = created },
				{ before = 1, token = "move-1", change = move("move-1", 22, 1), record = played },
			}
			local modes: { Port.Fault } = { "dropped", "lost" }
			for _, case in cases do
				local function prepared(): Port.Scene
					return if case.before == 0 then Port.new() else started()
				end
				local clean = prepared()
				local base = clean.updates()
				assert(configure(clean.port).commit("m1", case.token, case.change).ok)
				expect(clean.updates() - base):toBe(#keys)
				for _, mode in modes do
					for point, key in keys do
						local scene = prepared()
						local writes = configure(scene.port)
						scene.failUpdate(point, mode)
						local stopped = writes.commit("m1", case.token, case.change)
						scene.heal()
						local landed = point > 3 or (point == 3 and mode == "lost")
						expect(revisionOf(scene, "m1")):toBe(if landed then case.record.revision else case.before)
						if point <= 3 then
							expect(stopped):toEqual({
								ok = false,
								reason = "store_failed",
								key = key,
								projected = false,
								saved = false,
							})
							local first = point > 1 or mode == "lost"
							local second = point > 2 or (point == 2 and mode == "lost")
							expect(pendingOf(scene, 11, "m1")):toBe(if first then case.token else nil)
							expect(pendingOf(scene, 22, "m1")):toBe(if second then case.token else nil)
							expect(rowOf(scene, 11, "m1")):toBe(case.before)
							expect(rowOf(scene, 22, "m1")):toBe(case.before)
						else
							expect(stopped):toEqual({
								ok = true,
								reason = "store_failed",
								key = key,
								record = case.record,
								projected = false,
								saved = true,
							})
							local other = if point == 4 then 22 else 11
							expect(rowOf(scene, other, "m1")):toBe(case.record.revision)
							expect(pendingOf(scene, other, "m1")):toBe(nil)
							local behind = if point == 4 then 11 else 22
							if mode == "dropped" then
								expect(rowOf(scene, behind, "m1")):toBe(case.before)
								expect(pendingOf(scene, behind, "m1")):toBe(case.token)
							end
						end
						local replayed = writes.commit("m1", case.token, case.change)
						expect(replayed):toEqual({ ok = true, record = case.record, projected = true, saved = true })
						expect(snapshot(scene)):toEqual(snapshot(clean))
					end
				end
			end
		end)

		it("ends equal to a clean run when a writer dies before any store call and the commit is replayed", function()
			local cases: { { before: number, token: string, change: Change } } = {
				{ before = 0, token = "create-1", change = create("create-1", { 11, 22 }) },
				{ before = 1, token = "move-1", change = move("move-1", 22, 1) },
				{ before = 1, token = "move-1", change = move("move-1", 22, nil, true) },
			}
			for _, case in cases do
				local function prepared(): Port.Scene
					return if case.before == 0 then Port.new() else started()
				end
				local clean = prepared()
				assert(configure(clean.port).commit("m1", case.token, case.change).ok)
				local stops = 0
				for point = 1, 16 do
					local scene = prepared()
					local dying = coroutine.create(function()
						yielding(scene).commit("m1", case.token, case.change)
					end)
					for _ = 1, point do
						assert(coroutine.resume(dying))
					end
					if coroutine.status(dying) == "dead" then
						break
					end
					stops += 1
					local replayed = configure(scene.port).commit("m1", case.token, case.change)
					assert(replayed.ok and replayed.saved and replayed.projected)
					expect(snapshot(scene)):toEqual(snapshot(clean))
					expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})
				end
				expect(stops):toBe(6)
			end
		end)

		it("lets a reader finish a dead writer's commit from the mark it left", function()
			local hinted, landed = 0, 0
			for point = 1, 16 do
				local scene = started()
				local dying = coroutine.create(function()
					yielding(scene).commit("m1", "move-1", move("move-1", 22, 1))
				end)
				for _ = 1, point do
					assert(coroutine.resume(dying))
				end
				if coroutine.status(dying) == "dead" then
					break
				end
				local reader = configure(scene.port)
				local found = false
				for _, player in { 11, 22 } do
					local token = pendingOf(scene, player, "m1")
					if type(token) == "string" then
						found = true
						local repaired = reader.repair("m1", token, { inboxKey(player) })
						assert(repaired.ok and repaired.saved and repaired.projected)
					end
				end
				hinted += if found then 1 else 0
				landed += if revisionOf(scene, "m1") == 2 then 1 else 0
				expect(found or revisionOf(scene, "m1") == 1):toBe(true)
				expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})
			end
			expect(hinted):toBe(4)
			expect(landed):toBe(2)
		end)

		it("applies two concurrent moves exactly once in every interleaving and never moves a row back", function()
			local merged = explore(function(): ({ thread }, (finished: boolean) -> ())
				local scene = seeded()
				local watch = watcher(scene, "m1", { 11, 22 })
				local first: Outcome?, second: Outcome? = nil, nil
				local threads = {
					coroutine.create(function()
						first = yielding(scene).commit("m1", "move-a", move("move-a", 11, nil))
					end),
					coroutine.create(function()
						second = yielding(scene).commit("m1", "move-b", move("move-b", 22, nil))
					end),
				}
				return threads,
					function(finished: boolean)
						watch()
						if finished then
							local a, b = assert(first), assert(second)
							assert(a.ok and a.saved and a.projected and b.ok and b.saved and b.projected)
							expect(scene.values["match:m1"]):toEqual({
								revision = 3,
								players = { 11, 22 },
								receipts = { ["create-1"] = true, ["move-a"] = true, ["move-b"] = true },
								moves = { ["11"] = 1, ["22"] = 1 },
							})
							expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})
						end
					end
			end)
			expect(merged):toBe(3432)
		end)

		it(
			"lets one of two moves at the same revision win at every pair of steps and clears the other's marks",
			function()
				local won: { [string]: number } = { ["move-a"] = 0, ["move-b"] = 0 }
				local ruled = staggered(function(): ({ thread }, (finished: boolean) -> ())
					local scene = seeded()
					local watch = watcher(scene, "m1", { 11, 22 })
					local first: Outcome?, second: Outcome? = nil, nil
					local threads = {
						coroutine.create(function()
							first = yielding(scene).commit("m1", "move-a", move("move-a", 11, 1))
						end),
						coroutine.create(function()
							second = yielding(scene).commit("m1", "move-b", move("move-b", 22, 1))
						end),
					}
					return threads,
						function(finished: boolean)
							watch()
							if finished then
								local a, b = assert(first), assert(second)
								local winner, loser = a, b
								local token = "move-a"
								if b.ok then
									winner, loser, token = b, a, "move-b"
								end
								won[token] += 1
								assert(winner.ok and winner.saved and winner.projected)
								expect(loser):toEqual({
									ok = false,
									reason = "stale_revision",
									key = "match:m1",
									projected = false,
									saved = false,
								})
								expect(revisionOf(scene, "m1")):toBe(2)
								expect(receipt(scene, "m1", token)):toBe(true)
								expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})
							end
						end
				end)
				expect(ruled):toBe(338)
				expect(won["move-a"]):toBe(169)
				expect(won["move-b"]):toBe(169)
			end
		)

		it("applies a token once when two servers commit it at every pair of steps", function()
			local replays = staggered(function(): ({ thread }, (finished: boolean) -> ())
				local scene = seeded()
				local watch = watcher(scene, "m1", { 11, 22 })
				local first: Outcome?, second: Outcome? = nil, nil
				local threads = {
					coroutine.create(function()
						first = yielding(scene).commit("m1", "move-a", move("move-a", 11, 1))
					end),
					coroutine.create(function()
						second = yielding(scene).commit("m1", "move-a", move("move-a", 11, 1, true))
					end),
				}
				return threads,
					function(finished: boolean)
						watch()
						if finished then
							local a, b = assert(first), assert(second)
							assert(a.ok and a.saved and a.projected and b.ok and b.saved and b.projected)
							expect(revisionOf(scene, "m1")):toBe(2)
							expect(movesOf(scene, "m1", 11)):toBe(1)
							expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})
						end
					end
			end)
			expect(replays):toBe(338)
		end)

		it("converges under a seeded random schedule of commits, a replay, a new record and a reader", function()
			local state = 20260
			local function random(limit: number): number
				state = (state * 1103515245 + 12345) % 2147483648
				return math.floor(state / 65536) % limit + 1
			end
			local stale = 0
			for _ = 1, 300 do
				local scene = seeded()
				local watch = watcher(scene, "m1", { 11, 22 })
				local first: Outcome?, second: Outcome?, again: Outcome?, other: Outcome? = nil, nil, nil, nil
				local live = {
					coroutine.create(function()
						first = yielding(scene).commit("m1", "move-a", move("move-a", 11, nil))
					end),
					coroutine.create(function()
						second = yielding(scene).commit("m1", "move-b", move("move-b", 22, 1))
					end),
					coroutine.create(function()
						again = yielding(scene).commit("m1", "move-a", move("move-a", 11, nil, true))
					end),
					coroutine.create(function()
						other = yielding(scene).commit("m2", "create-2", create("create-2", { 22, 11 }))
					end),
					coroutine.create(function()
						yielding(scene).repair("m1", "move-a", { "inbox:11" })
					end),
					coroutine.create(function()
						yielding(scene).repair("m1", nil, nil)
					end),
				}
				while #live > 0 do
					local chosen = random(#live)
					for _ = 1, random(4) do
						assert(coroutine.resume(live[chosen]))
						watch()
						if coroutine.status(live[chosen]) == "dead" then
							table.remove(live, chosen)
							break
						end
					end
				end
				local a, b, c, d = assert(first), assert(second), assert(again), assert(other)
				assert(a.ok and a.projected and c.ok and c.projected and d.ok and d.projected)
				expect(movesOf(scene, "m1", 11)):toBe(1)
				if b.ok then
					expect(revisionOf(scene, "m1")):toBe(3)
					expect(movesOf(scene, "m1", 22)):toBe(1)
				else
					stale += 1
					expect(b.reason):toBe("stale_revision")
					expect(revisionOf(scene, "m1")):toBe(2)
					expect(receipt(scene, "m1", "move-b")):toBe(false)
				end
				expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})
				expect(unsettled(scene, "m2", { 11, 22 })):toEqual({})
			end
			assert(stale > 30 and stale < 270)
		end)

		it(
			"merges over a writer that bypasses marks at any step, never moves a row back, and repair converges",
			function()
				local cases: { { change: Change, ruled: boolean } } = {
					{ change = move("move-a", 11, nil), ruled = false },
					{ change = move("move-a", 11, 1), ruled = true },
				}
				for _, case in cases do
					local applied, refused, stops = 0, 0, 0
					for point = 1, 16 do
						local scene = started()
						local watch = watcher(scene, "m1", { 11, 22 })
						local outcome: Outcome? = nil
						local slow = coroutine.create(function()
							outcome = yielding(scene).commit("m1", "move-a", case.change)
						end)
						for _ = 1, point do
							assert(coroutine.resume(slow))
							watch()
						end
						if coroutine.status(slow) == "dead" then
							break
						end
						stops += 1
						bypass(scene, "m1", "old-1", 22, { 22 })
						watch()
						while coroutine.status(slow) ~= "dead" do
							assert(coroutine.resume(slow))
							watch()
						end
						local result = assert(outcome)
						expect(receipt(scene, "m1", "old-1")):toBe(true)
						expect(movesOf(scene, "m1", 22)):toBe(1)
						if result.ok then
							applied += 1
							assert(result.saved)
							expect(revisionOf(scene, "m1")):toBe(3)
							expect(movesOf(scene, "m1", 11)):toBe(1)
						else
							refused += 1
							expect(result.reason):toBe("stale_revision")
							expect(result.saved):toBe(false)
							expect(revisionOf(scene, "m1")):toBe(2)
							expect(receipt(scene, "m1", "move-a")):toBe(false)
						end
						expect(pendingOf(scene, 11, "m1")):toBe(nil)
						expect(pendingOf(scene, 22, "m1")):toBe(nil)
						local repaired = configure(scene.port).repair("m1")
						assert(repaired.ok and repaired.saved and repaired.projected)
						watch()
						expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})
					end
					expect(stops):toBe(6)
					expect(applied):toBe(if case.ruled then 2 else 6)
					expect(refused):toBe(if case.ruled then 4 else 0)
				end
			end
		)

		it("answers a repeated token without writing the record again", function()
			local changes: { Change } = { move("move-1", 22, 1), move("move-1", 22, 1, true) }
			for _, change in changes do
				local scene = started()
				assert(configure(scene.port).commit("m1", "move-1", move("move-1", 22, 1)).ok)
				local before = snapshot(scene)
				local log: { string } = {}
				local replayed = configure(logged(scene, log)).commit("m1", "move-1", change)
				expect(replayed):toEqual({
					ok = true,
					record = {
						revision = 2,
						players = { 11, 22 },
						receipts = { ["create-1"] = true, ["move-1"] = true },
						moves = { [22] = 1 },
					},
					projected = true,
					saved = true,
				})
				expect(log):toEqual({ "read match:m1", "update inbox:11", "update inbox:22" })
				expect(snapshot(scene)):toEqual(before)
			end

			local empty = Port.new()
			local log: { string } = {}
			local nothing = configure(logged(empty, log)).commit(
				"m1",
				"noop",
				function(_current: Match?): (Match?, string?)
					return nil, nil
				end
			)
			expect(nothing):toEqual({ ok = true, projected = true, saved = false })
			expect(log):toEqual({ "read match:m1" })
			expect(snapshot(empty)):toEqual({})
		end)

		it("keeps the stored record when the token lands from another server between the read and the save", function()
			local changes: { Change } = { move("move-a", 11, nil), move("move-a", 11, nil, true) }
			for _, change in changes do
				local scene = started()
				local raced = false
				local log: { string } = {}
				local writes = configure(scene.process(function(kind: string, key: string)
					table.insert(log, kind .. " " .. key)
					if kind == "update" and key == "match:m1" and not raced then
						raced = true
						bypass(scene, "m1", "move-a", 11, {})
					end
				end))
				local outcome = writes.commit("m1", "move-a", change)
				expect(outcome):toEqual({
					ok = true,
					record = {
						revision = 2,
						players = { 11, 22 },
						receipts = { ["create-1"] = true, ["move-a"] = true },
						moves = { [11] = 1 },
					},
					projected = true,
					saved = true,
				})
				expect(log):toEqual({
					"read match:m1",
					"update inbox:11",
					"update inbox:22",
					"update match:m1",
					"update inbox:11",
					"update inbox:22",
				})
				expect(movesOf(scene, "m1", 11)):toBe(1)
				expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})
			end
		end)

		it("derives the rows of every view the kept record names, in sorted order", function()
			local scene = started()
			local raced = false
			local log: { string } = {}
			local writes = configure(scene.process(function(kind: string, key: string)
				table.insert(log, kind .. " " .. key)
				if kind == "update" and key == "match:m1" and not raced then
					raced = true
					bypass(scene, "m1", "move-a", 11, {})
					admit(scene, "m1", "join-1", 10)
				end
			end))
			local outcome = writes.commit("m1", "move-a", move("move-a", 11, nil, true))
			assert(outcome.ok and outcome.saved and outcome.projected)
			expect(field(outcome.record, "revision")):toBe(3)
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update match:m1",
				"update inbox:10",
				"update inbox:11",
				"update inbox:22",
			})
			expect(movesOf(scene, "m1", 11)):toBe(1)
			expect(unsettled(scene, "m1", { 10, 11, 22 })):toEqual({})
		end)

		it("marks and drops the row of a player a concurrent writer added and this change removes", function()
			local scene = started()
			local raced = false
			local log: { string } = {}
			local writes = configure(scene.process(function(kind: string, key: string)
				table.insert(log, kind .. " " .. key)
				if kind == "update" and key == "match:m1" and not raced then
					raced = true
					admit(scene, "m1", "join-1", 10)
					scene.seed("inbox:10", { rows = { m1 = { revision = 2 } }, pending = {} })
				end
			end))
			local outcome = writes.commit("m1", "alone-1", alone("alone-1", 11))
			assert(outcome.ok and outcome.saved and outcome.projected)
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update match:m1",
				"update inbox:10",
				"update match:m1",
				"update inbox:10",
				"update inbox:11",
				"update inbox:22",
			})
			expect(scene.values["match:m1"]):toEqual({
				revision = 3,
				players = { 11 },
				receipts = { ["create-1"] = true, ["join-1"] = true, ["alone-1"] = true },
				moves = {},
			})
			expect(scene.values["inbox:10"]):toEqual({ rows = {}, pending = {} })
			expect(scene.values["inbox:11"]):toEqual({ rows = { m1 = { revision = 3 } }, pending = {} })
			expect(scene.values["inbox:22"]):toEqual({ rows = {}, pending = {} })
		end)

		it("writes nothing when the change refuses, and clears its marks when it refuses at the save", function()
			local scene = started()
			local before = snapshot(scene)
			local updates = scene.updates()
			local early = configure(scene.port).commit("m1", "move-1", move("move-1", 33, 1))
			expect(early):toEqual({
				ok = false,
				reason = "not_playing",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(scene.updates()):toBe(updates)
			local missing = configure(scene.port).commit("m7", "move-1", move("move-1", 11, 1))
			expect(missing.reason):toBe("match_missing")
			expect(scene.updates()):toBe(updates)
			expect(snapshot(scene)):toEqual(before)

			local raced = false
			local log: { string } = {}
			local writes = configure(scene.process(function(kind: string, key: string)
				table.insert(log, kind .. " " .. key)
				if kind == "update" and key == "match:m1" and not raced then
					raced = true
					expect(pendingOf(scene, 11, "m1")):toBe("move-1")
					expect(pendingOf(scene, 22, "m1")):toBe("move-1")
					bypass(scene, "m1", "old-1", 22, {})
				end
			end))
			local late = writes.commit("m1", "move-1", move("move-1", 11, 1))
			expect(late):toEqual({
				ok = false,
				reason = "stale_revision",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update match:m1",
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
			})
			expect(snapshot(scene)):toEqual({
				["match:m1"] = {
					revision = 2,
					players = { 11, 22 },
					receipts = { ["create-1"] = true, ["old-1"] = true },
					moves = { ["22"] = 1 },
				},
				["inbox:11"] = { rows = { m1 = { revision = 2 } }, pending = {} },
				["inbox:22"] = { rows = { m1 = { revision = 2 } }, pending = {} },
			})
		end)

		it("saves nothing when a view refuses its mark and clears the marks written before it", function()
			local scene = Port.new()
			local writes = configure(scene.port)
			assert(writes.commit("m1", "create-1", create("create-1", { 22, 33 })).ok)
			assert(writes.commit("m2", "create-2", create("create-2", { 22, 44 })).ok)
			local before = snapshot(scene)
			local log: { string } = {}
			local full = configure(logged(scene, log)).commit("m3", "create-3", create("create-3", { 11, 22 }))
			expect(full):toEqual({
				ok = false,
				reason = "inbox_full",
				key = "inbox:22",
				projected = false,
				saved = false,
			})
			expect(log):toEqual({
				"read match:m3",
				"update inbox:11",
				"update inbox:22",
				"read match:m3",
				"update inbox:11",
			})
			expect(scene.values["match:m3"]):toBe(nil)
			expect(scene.values["inbox:11"]):toEqual({ rows = {}, pending = {} })
			expect(scene.values["inbox:22"]):toEqual(field(before, "inbox:22"))

			table.clear(log)
			local first = configure(logged(scene, log)).commit("m4", "create-4", create("create-4", { 22, 55 }))
			expect(first):toEqual({
				ok = false,
				reason = "inbox_full",
				key = "inbox:22",
				projected = false,
				saved = false,
			})
			expect(log):toEqual({ "read match:m4", "update inbox:22" })
			expect(scene.values["inbox:55"]):toBe(nil)
			expect(scene.values["match:m4"]):toBe(nil)

			table.clear(log)
			scene.failReads(function(key: string): boolean
				return #log >= 3 and key == "match:m3"
			end)
			local unread = configure(logged(scene, log)).commit("m3", "create-3", create("create-3", { 11, 22 }))
			expect(unread.reason):toBe("inbox_full")
			expect(log):toEqual({ "read match:m3", "update inbox:11", "update inbox:22", "read match:m3" })
			expect(pendingOf(scene, 11, "m3")):toBe("create-3")
			scene.heal()
			local cleared = writes.repair("m3", "create-3", { "inbox:11" })
			expect(cleared):toEqual({ ok = true, projected = true, saved = false })
			expect(scene.values["inbox:11"]):toEqual({ rows = {}, pending = {} })
		end)

		it("never overwrites a stored record its decoder refuses", function()
			local scene = Port.new()
			local garbled = { revision = "seven", players = { 11, 22 } }
			scene.seed("match:m1", garbled)
			local writes = configure(scene.port)
			local refusedCommit = writes.commit("m1", "move-1", move("move-1", 11, nil))
			expect(refusedCommit):toEqual({
				ok = false,
				reason = "match_invalid",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(scene.updates()):toBe(0)
			local refusedRepair = writes.repair("m1", "move-1", { "inbox:11" })
			expect(refusedRepair):toEqual({
				ok = false,
				reason = "match_invalid",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(scene.updates()):toBe(0)
			expect(snapshot(scene)):toEqual({ ["match:m1"] = garbled })

			local later = started()
			local raced = false
			local slow = configure(later.process(function(kind: string, key: string)
				if kind == "update" and key == "match:m1" and not raced then
					raced = true
					later.seed("match:m1", garbled)
				end
			end))
			local stopped = slow.commit("m1", "move-1", move("move-1", 11, nil))
			expect(stopped):toEqual({
				ok = false,
				reason = "match_invalid",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(later.values["match:m1"]):toEqual(garbled)
			expect(later.values["inbox:11"]):toEqual({ rows = { m1 = { revision = 1 } }, pending = { m1 = "move-1" } })
			expect(later.values["inbox:22"]):toEqual({ rows = { m1 = { revision = 1 } }, pending = { m1 = "move-1" } })

			local silent = rules()
			silent.decode = function(_raw: unknown): (Match?, string?)
				return nil, nil
			end
			local unnamed = configureWith(scene.port, scene.port, silent)
			expect(unnamed.commit("m1", "move-1", move("move-1", 11, nil)).reason):toBe("record_invalid")
			expect(unnamed.repair("m1").reason):toBe("record_invalid")
			expect(scene.updates()):toBe(0)
		end)

		it("refuses a record its encoder returns nothing for and clears its marks", function()
			local scene = started()
			local before = snapshot(scene)
			local empty = rules()
			empty.encode = function(record: Match): unknown
				return if record.revision > 1 then nil else encodeMatch(record)
			end
			local outcome = configureWith(scene.port, scene.port, empty).commit("m1", "move-1", move("move-1", 11, 1))
			expect(outcome):toEqual({
				ok = false,
				reason = "record_invalid",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(snapshot(scene)):toEqual(before)
		end)

		it("treats a failed read, a failed save and an unproved readback as uncertain and keeps the marks", function()
			local scene = started()
			local writes = configure(scene.port)
			local before = snapshot(scene)
			scene.failReads(nil)
			scene.failReads(function(key: string): boolean
				return key == "match:m1"
			end)
			local unread = writes.commit("m1", "move-1", move("move-1", 11, 1))
			expect(unread):toEqual({
				ok = false,
				reason = "store_failed",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(writes.repair("m1", "move-1")):toEqual({
				ok = false,
				reason = "store_failed",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(scene.updates()):toBe(5)
			expect(snapshot(scene)):toEqual(before)
			scene.heal()

			scene.misreport(function(key: string): boolean
				return key == "match:m1"
			end)
			local unproved = writes.commit("m1", "move-1", move("move-1", 11, 1))
			expect(unproved):toEqual({
				ok = false,
				reason = "readback_mismatch",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(revisionOf(scene, "m1")):toBe(2)
			expect(pendingOf(scene, 11, "m1")):toBe("move-1")
			expect(pendingOf(scene, 22, "m1")):toBe("move-1")
			expect(rowOf(scene, 11, "m1")):toBe(1)
			scene.heal()
			local retried = writes.commit("m1", "move-1", move("move-1", 11, 1))
			assert(retried.ok and retried.saved and retried.projected)
			expect(unsettled(scene, "m1", { 11, 22 })):toEqual({})

			scene.misreport(function(key: string): boolean
				return key == "inbox:11"
			end)
			local marking = writes.commit("m1", "move-2", move("move-2", 22, 2))
			expect(marking):toEqual({
				ok = false,
				reason = "readback_mismatch",
				key = "inbox:11",
				projected = false,
				saved = false,
			})
			expect(revisionOf(scene, "m1")):toBe(2)
			expect(pendingOf(scene, 22, "m1")):toBe(nil)
			scene.heal()

			local thrown: Store.Port = {
				read = scene.port.read,
				update = function(key: string, transform: Store.Transform): Result.Result<Store.Readback>
					if key == "inbox:22" then
						error("the store threw")
					end
					return scene.port.update(key, transform)
				end,
			}
			local asked = 0
			local failing = configure(thrown).commit("m1", "move-2", move("move-2", 22, 2))
			expect(failing):toEqual({
				ok = false,
				reason = "store_failed",
				key = "inbox:22",
				projected = false,
				saved = false,
			})
			expect(revisionOf(scene, "m1")):toBe(2)
			expect(pendingOf(scene, 11, "m1")):toBe("move-2")
			expect(pendingOf(scene, 22, "m1")):toBe(nil)

			local fresh = Port.new()
			fresh.misreport(function(key: string): boolean
				asked += 1
				return key == "match:m1"
			end)
			local unseen = configure(fresh.port).commit("m1", "create-1", create("create-1", { 11, 22 }))
			expect(unseen):toEqual({
				ok = false,
				reason = "readback_mismatch",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(asked):toBe(3)
			expect(revisionOf(fresh, "m1")):toBe(1)
			expect(pendingOf(fresh, 11, "m1")):toBe("create-1")
		end)

		it("derives every row it can, names the first one left behind, and repair catches it up", function()
			local scene = started()
			local writes = configure(scene.port)
			assert(writes.commit("m1", "join-1", join("join-1", 33)).ok)
			scene.drop(function(key: string): boolean
				return key == "inbox:22"
			end)
			local log: { string } = {}
			local behind = configure(logged(scene, log)).commit("m1", "move-1", move("move-1", 11, 2))
			expect(log):toEqual({ "read match:m1", "update inbox:11", "update inbox:22" })
			expect(behind):toEqual({
				ok = false,
				reason = "store_failed",
				key = "inbox:22",
				projected = false,
				saved = false,
			})
			scene.heal()

			local saving = false
			scene.drop(function(key: string): boolean
				return saving and key == "inbox:22"
			end)
			scene.misreport(function(key: string): boolean
				return saving and key == "inbox:33"
			end)
			table.clear(log)
			local partly = configure(scene.process(function(kind: string, key: string)
				table.insert(log, kind .. " " .. key)
				saving = saving or key == "match:m1" and kind == "update"
			end)).commit("m1", "move-1", move("move-1", 11, 2))
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update inbox:33",
				"update match:m1",
				"update inbox:11",
				"update inbox:22",
				"update inbox:33",
			})
			expect(partly.ok):toBe(true)
			expect(partly.saved):toBe(true)
			expect(partly.projected):toBe(false)
			expect(partly.reason):toBe("store_failed")
			expect(partly.key):toBe("inbox:22")
			expect(rowOf(scene, 11, "m1")):toBe(3)
			expect(pendingOf(scene, 11, "m1")):toBe(nil)
			expect(rowOf(scene, 22, "m1")):toBe(2)
			expect(pendingOf(scene, 22, "m1")):toBe("move-1")
			expect(rowOf(scene, 33, "m1")):toBe(3)
			scene.heal()

			local repaired = writes.repair("m1", "move-1")
			expect(repaired.ok):toBe(true)
			expect(repaired.saved):toBe(true)
			expect(repaired.projected):toBe(true)
			expect(repaired.reason):toBe(nil)
			expect(repaired.key):toBe(nil)
			expect(field(repaired.record, "revision")):toBe(3)
			expect(unsettled(scene, "m1", { 11, 22, 33 })):toEqual({})

			local strict = rules()
			strict.project = function(
				raw: unknown,
				key: string,
				id: string,
				record: Match?,
				token: string?
			): (unknown, string?)
				if key == "inbox:11" then
					return nil, "inbox_closed"
				end
				return project(raw, key, id, record, token)
			end
			local closed = configureWith(scene.port, scene.port, strict).commit("m1", "move-2", move("move-2", 22, 3))
			expect(closed.ok):toBe(true)
			expect(closed.saved):toBe(true)
			expect(closed.projected):toBe(false)
			expect(closed.reason):toBe("inbox_closed")
			expect(closed.key):toBe("inbox:11")
			expect(rowOf(scene, 11, "m1")):toBe(3)
			expect(rowOf(scene, 22, "m1")):toBe(4)
			expect(rowOf(scene, 33, "m1")):toBe(4)
			local stillClosed = configureWith(scene.port, scene.port, strict).repair("m1", "move-2")
			expect(stillClosed.ok):toBe(true)
			expect(stillClosed.saved):toBe(true)
			expect(stillClosed.projected):toBe(false)
			expect(stillClosed.reason):toBe("inbox_closed")
			expect(stillClosed.key):toBe("inbox:11")
			assert(writes.repair("m1", "move-2").projected)
			expect(unsettled(scene, "m1", { 11, 22, 33 })):toEqual({})
		end)

		it("repairs rows from the record, drops the row of a player who left, and clears rows of no record", function()
			local scene = Port.new()
			scene.seed("match:m1", {
				revision = 4,
				players = { 22, 11 },
				receipts = { a = true, b = true, c = true, d = true },
				moves = {},
			})
			scene.seed(
				"inbox:33",
				{ rows = { m1 = { revision = 3 }, m5 = { revision = 9 } }, pending = { m1 = "left" } }
			)
			scene.seed("inbox:22", { rows = { m1 = { revision = 2 } } })
			local log: { string } = {}
			local writes = configure(logged(scene, log))
			local frozen = table.freeze({ "inbox:33", "inbox:11", "inbox:33" })
			local repaired = writes.repair("m1", "left", frozen)
			expect(repaired):toEqual({
				ok = true,
				record = {
					revision = 4,
					players = { 22, 11 },
					receipts = { a = true, b = true, c = true, d = true },
					moves = {},
				},
				projected = true,
				saved = true,
			})
			expect(log):toEqual({ "read match:m1", "update inbox:11", "update inbox:22", "update inbox:33" })
			expect(frozen):toEqual({ "inbox:33", "inbox:11", "inbox:33" })
			expect(scene.values["inbox:11"]):toEqual({ rows = { m1 = { revision = 4 } }, pending = {} })
			expect(scene.values["inbox:22"]):toEqual({ rows = { m1 = { revision = 4 } }, pending = {} })
			expect(scene.values["inbox:33"]):toEqual({ rows = { m5 = { revision = 9 } }, pending = {} })

			scene.seed(
				"inbox:11",
				{ rows = { m1 = { revision = 4 }, m8 = { revision = 2 } }, pending = { m8 = "lost" } }
			)
			table.clear(log)
			local without = writes.repair("m8")
			expect(without):toEqual({ ok = true, projected = true, saved = false })
			expect(log):toEqual({ "read match:m8" })
			local other = writes.repair("m8", "other", { "inbox:11" })
			expect(other):toEqual({ ok = true, projected = true, saved = false })
			expect(scene.values["inbox:11"]):toEqual({ rows = { m1 = { revision = 4 } }, pending = { m8 = "lost" } })
			local gone = writes.repair("m8", "lost", { "inbox:11", "inbox:44" })
			expect(gone):toEqual({ ok = true, projected = true, saved = false })
			expect(scene.values["inbox:11"]):toEqual({ rows = { m1 = { revision = 4 } }, pending = {} })
			expect(scene.values["inbox:44"]):toBe(nil)
			expect(scene.values["match:m8"]):toBe(nil)

			scene.drop(function(key: string): boolean
				return key == "inbox:22"
			end)
			scene.seed("inbox:22", { rows = { m8 = { revision = 2 } }, pending = {} })
			local failed = writes.repair("m8", nil, { "inbox:22" })
			expect(failed):toEqual({
				ok = true,
				reason = "store_failed",
				key = "inbox:22",
				projected = false,
				saved = false,
			})
		end)

		it("marks the row of a player the change removes and drops that row after the save", function()
			local scene = Port.new()
			local writes = configure(scene.port)
			assert(writes.commit("m1", "create-1", create("create-1", { 11, 22, 33 })).ok)
			local log: { string } = {}
			local seen: { unknown } = {}
			local slow = configure(scene.process(function(kind: string, key: string)
				table.insert(log, kind .. " " .. key)
				if kind == "update" and key == "match:m1" then
					table.insert(seen, pendingOf(scene, 22, "m1"))
				end
			end))
			local left = slow.commit("m1", "leave-1", leave("leave-1", 22))
			assert(left.ok and left.saved and left.projected)
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update inbox:33",
				"update match:m1",
				"update inbox:11",
				"update inbox:22",
				"update inbox:33",
			})
			expect(seen):toEqual({ "leave-1" })
			expect(scene.values["inbox:22"]):toEqual({ rows = {}, pending = {} })
			expect(unsettled(scene, "m1", { 11, 33 })):toEqual({})

			local writesAgain = scene.writes()
			assert(writes.commit("m1", "join-2", join("join-2", 44)).ok)
			expect(scene.values["inbox:44"]):toEqual({ rows = { m1 = { revision = 3 } }, pending = {} })
			expect(scene.writes() - writesAgain):toBe(7)
		end)

		it(
			"leaves a mark on a view its change dropped when the writer dies, for that view's reader to repair",
			function()
				local function prepared(): Port.Scene
					local scene = Port.new()
					assert(configure(scene.port).commit("m1", "create-1", create("create-1", { 11, 22, 33 })).ok)
					return scene
				end
				local clean = prepared()
				assert(configure(clean.port).commit("m1", "leave-1", leave("leave-1", 22)).ok)
				local hinted = 0
				for point = 6, 8 do
					local scene = prepared()
					local dying = coroutine.create(function()
						yielding(scene).commit("m1", "leave-1", leave("leave-1", 22))
					end)
					for _ = 1, point do
						assert(coroutine.resume(dying))
					end
					expect(coroutine.status(dying)):toBe("suspended")
					expect(revisionOf(scene, "m1")):toBe(2)
					local replayed = configure(scene.port).commit("m1", "leave-1", leave("leave-1", 22))
					assert(replayed.ok and replayed.saved and replayed.projected)
					expect(unsettled(scene, "m1", { 11, 33 })):toEqual({})
					local token = pendingOf(scene, 22, "m1")
					if point < 8 then
						hinted += 1
						expect(token):toBe("leave-1")
						expect(rowOf(scene, 22, "m1")):toBe(1)
						local repaired = configure(scene.port).repair("m1", "leave-1", { "inbox:22" })
						assert(repaired.ok and repaired.saved and repaired.projected)
					end
					expect(snapshot(scene)):toEqual(snapshot(clean))
				end
				expect(hinted):toBe(2)
			end
		)

		it("marks a view a concurrent writer adds before it saves a record that names it", function()
			local scene = started()
			local raced = 0
			local log: { string } = {}
			local seen: { unknown } = {}
			local writes = configure(scene.process(function(kind: string, key: string)
				table.insert(log, kind .. " " .. key)
				if kind == "update" and key == "match:m1" then
					raced += 1
					table.insert(seen, tostring(pendingOf(scene, 33, "m1")))
					if raced == 1 then
						admit(scene, "m1", "join-1", 33)
					end
				end
			end))
			local outcome = writes.commit("m1", "move-a", move("move-a", 11, nil))
			assert(outcome.ok and outcome.saved and outcome.projected)
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update match:m1",
				"update inbox:33",
				"update match:m1",
				"update inbox:11",
				"update inbox:22",
				"update inbox:33",
			})
			expect(seen):toEqual({ "nil", "move-a" })
			expect(scene.values["match:m1"]):toEqual({
				revision = 3,
				players = { 11, 22, 33 },
				receipts = { ["create-1"] = true, ["join-1"] = true, ["move-a"] = true },
				moves = { ["11"] = 1 },
			})
			expect(unsettled(scene, "m1", { 11, 22, 33 })):toEqual({})

			local full = started()
			full.seed("inbox:33", { rows = { m5 = { revision = 1 }, m6 = { revision = 1 } }, pending = {} })
			local once = false
			local blocked = configure(full.process(function(kind: string, key: string)
				if kind == "update" and key == "match:m1" and not once then
					once = true
					admit(full, "m1", "join-1", 33)
				end
			end))
			local refusedMark = blocked.commit("m1", "move-a", move("move-a", 11, nil))
			expect(refusedMark):toEqual({
				ok = false,
				reason = "inbox_full",
				key = "inbox:33",
				projected = false,
				saved = false,
			})
			expect(revisionOf(full, "m1")):toBe(2)
			expect(receipt(full, "m1", "move-a")):toBe(false)
			expect(pendingOf(full, 11, "m1")):toBe(nil)
			expect(pendingOf(full, 22, "m1")):toBe(nil)
			expect(full.values["inbox:33"]):toEqual({
				rows = { m5 = { revision = 1 }, m6 = { revision = 1 } },
				pending = {},
			})
		end)

		it("marks a view its change first names at the save before it saves the record", function()
			local scene = started()
			local raced = false
			local log: { string } = {}
			local writes = configure(scene.process(function(kind: string, key: string)
				table.insert(log, kind .. " " .. key)
				if kind == "update" and key == "match:m1" and not raced then
					raced = true
					bypass(scene, "m1", "old-1", 22, {})
				end
			end))
			local outcome = writes.commit("m1", "seat-1", seat("seat-1"))
			assert(outcome.ok and outcome.saved and outcome.projected)
			expect(log):toEqual({
				"read match:m1",
				"update inbox:11",
				"update inbox:22",
				"update inbox:31",
				"update match:m1",
				"update inbox:32",
				"update match:m1",
				"update inbox:11",
				"update inbox:22",
				"update inbox:31",
				"update inbox:32",
			})
			expect(field(scene.values["match:m1"], "players")):toEqual({ 11, 22, 32 })
			expect(scene.values["inbox:31"]):toEqual({ rows = {}, pending = {} })
			expect(unsettled(scene, "m1", { 11, 22, 32 })):toEqual({})

			local full = started()
			full.seed("inbox:32", { rows = { m5 = { revision = 1 }, m6 = { revision = 1 } }, pending = {} })
			local once = false
			local blocked = configure(full.process(function(kind: string, key: string)
				if kind == "update" and key == "match:m1" and not once then
					once = true
					bypass(full, "m1", "old-1", 22, {})
				end
			end))
			local refusedMark = blocked.commit("m1", "seat-1", seat("seat-1"))
			expect(refusedMark):toEqual({
				ok = false,
				reason = "inbox_full",
				key = "inbox:32",
				projected = false,
				saved = false,
			})
			expect(field(full.values["match:m1"], "players")):toEqual({ 11, 22 })
			expect(receipt(full, "m1", "seat-1")):toBe(false)
			expect(full.values["inbox:31"]):toEqual({ rows = {}, pending = {} })
			expect(pendingOf(full, 11, "m1")):toBe(nil)
			expect(pendingOf(full, 22, "m1")):toBe(nil)
		end)

		it("gives up with views_changed when the record's views change before every save", function()
			local scene = started()
			local saves = 0
			local writes = configure(scene.process(function(kind: string, key: string)
				if kind == "update" and key == "match:m1" then
					saves += 1
					admit(scene, "m1", "join-" .. tostring(saves), 30 + saves)
				end
			end))
			local outcome = writes.commit("m1", "move-a", move("move-a", 11, nil))
			expect(outcome):toEqual({
				ok = false,
				reason = "views_changed",
				key = "match:m1",
				projected = false,
				saved = false,
			})
			expect(saves):toBe(4)
			expect(revisionOf(scene, "m1")):toBe(5)
			expect(receipt(scene, "m1", "move-a")):toBe(false)
			for _, player in { 11, 22, 31, 32, 33 } do
				expect(pendingOf(scene, player, "m1")):toBe(nil)
				expect(rowOf(scene, player, "m1")):toBe(5)
			end
			expect(scene.values["inbox:34"]):toBe(nil)

			local named = started()
			local own = configure(named.port).commit("m1", "move-a", function(_current: Match?): (Match?, string?)
				return nil, "views_changed"
			end)
			expect(own.reason):toBe("views_changed")
			expect(named.updates()):toBe(5)
		end)

		it("stores the same result when the store runs a transform again on the value it just wrote", function()
			local clean = started()
			assert(configure(clean.port).commit("m1", "move-1", move("move-1", 11, 1)).ok)
			local changes: { Change } = { move("move-1", 11, 1), move("move-1", 11, 1, true) }
			for _, change in changes do
				local scene = started()
				local twice: Store.Port = {
					read = scene.port.read,
					update = function(key: string, transform: Store.Transform): Result.Result<Store.Readback>
						local first = scene.port.update(key, transform)
						if not first.ok then
							return first
						end
						return scene.port.update(key, transform)
					end,
				}
				local outcome = configure(twice).commit("m1", "move-1", change)
				expect(outcome):toEqual({
					ok = true,
					record = {
						revision = 2,
						players = { 11, 22 },
						receipts = { ["create-1"] = true, ["move-1"] = true },
						moves = { [11] = 1 },
					},
					projected = true,
					saved = true,
				})
				expect(snapshot(scene)):toEqual(snapshot(clean))
			end
		end)

		it("judges a write by the last run of its transform", function()
			local scene = Port.new()
			local cancelled = 0
			local retrying: Store.Port = {
				read = scene.port.read,
				update = function(key: string, transform: Store.Transform): Result.Result<Store.Readback>
					local first = scene.port.update(key, transform)
					if first.ok or key ~= "inbox:11" then
						return first
					end
					cancelled += 1
					scene.seed("inbox:11", { rows = { m8 = { revision = 2 } }, pending = {} })
					scene.failUpdate(1, "lost")
					return scene.port.update(key, transform)
				end,
			}
			local lost = configure(retrying).repair("m8", nil, { "inbox:11" })
			expect(cancelled):toBe(1)
			expect(lost):toEqual({
				ok = true,
				reason = "store_failed",
				key = "inbox:11",
				projected = false,
				saved = false,
			})
			expect(scene.values["inbox:11"]):toEqual({ rows = {}, pending = {} })
		end)

		it("raises an error thrown by a game rule instead of reporting a store failure", function()
			local scene = Port.new()
			assert(configure(scene.port).commit("m1", "create-1", create("create-1", { 11, 22 })).ok)
			local before = Codec.copyData(scene.values)
			assert(before.ok)
			local calls = 0
			expect(function()
				configure(scene.port).commit("m1", "move-1", function(current: Match?): (Match?, string?)
					calls += 1
					if calls > 1 then
						error("rule exploded", 0)
					end
					return move("move-1", 11, 1)(current)
				end)
			end):toThrow("rule exploded")
			expect(calls):toBe(2)
			expect(field(scene.values["match:m1"], "revision")):toBe(1)
			local after = Codec.copyData(scene.values)
			assert(after.ok)
			expect(field(after.value, "match:m1")):toEqual(field(before.value, "match:m1"))
		end)

		it("does not change a caller's tables and rejects a configuration that lacks a rule", function()
			local scene = Port.new()
			local config = {
				records = scene.port,
				views = scene.port,
				recordKey = recordKey,
				decode = decodeMatch,
				encode = encodeMatch,
				viewKeys = function(record: Match): { string }
					local keys: { string } = { "inbox:22", "inbox:11", "inbox:22" }
					return if #record.players > 0 then table.freeze(keys) else {}
				end,
				mark = mark,
				project = project,
			}
			local writes = ProjectedWrite.configure(config)
			expect(table.isfrozen(config)):toBe(false)
			expect(table.isfrozen(writes)):toBe(true)
			config.mark = function(
				_raw: unknown,
				_key: string,
				_id: string,
				_token: string,
				_record: Match
			): (unknown, string?)
				return nil, "changed_later"
			end
			local outcome = writes.commit("m1", "create-1", create("create-1", { 22, 11 }))
			assert(outcome.ok)
			expect(scene.updates()):toBe(5)
			expect(scene.values["inbox:22"]):toEqual({ rows = { m1 = { revision = 1 } }, pending = {} })
			expect(table.isfrozen(outcome)):toBe(false)

			local fields = { "records", "views", "recordKey", "decode", "encode", "viewKeys", "mark", "project" }
			local messages = {
				"invalid record store",
				"invalid view store",
				"recordKey must be a function",
				"decode must be a function",
				"encode must be a function",
				"viewKeys must be a function",
				"mark must be a function",
				"project must be a function",
			}
			local function broken(name: string, replacement: unknown): ProjectedWrite.Config<Match>
				local lacking = {
					records = scene.port,
					views = scene.port,
					recordKey = recordKey,
					decode = decodeMatch,
					encode = encodeMatch,
					viewKeys = viewKeys,
					mark = mark,
					project = project,
				}
				rawset(lacking, name, replacement)
				return lacking
			end
			for index, name in fields do
				local wrong: { unknown } = if index <= 2
					then { { read = scene.port.read }, { update = scene.port.update }, "store" }
					else { "rule" }
				expect(function()
					ProjectedWrite.configure(broken(name, nil))
				end):toThrow(messages[index])
				for _, replacement in wrong do
					expect(function()
						ProjectedWrite.configure(broken(name, replacement))
					end):toThrow(messages[index])
				end
			end
			assert(
				ProjectedWrite.configure(broken("unused", "extra"))
					.commit("m1", "create-1", create("create-1", { 11 })).ok
			)
		end)
	end)
end
