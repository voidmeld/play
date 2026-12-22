--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("../../kernel/codec")
local Fixture = require("../../../tools/fixtures/persistence/store")
local IndexedWrite = require("./indexed-write")
local Port = require("../../../tools/fixtures/persistence/port")
local Result = require("../../kernel/result")
local Store = require("../../kernel/store")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type Draft = {
	id: string,
	owner: string,
	recordKey: string,
	found: boolean,
	expected: unknown,
	desired: unknown,
	set: { IndexedWrite.Entry }?,
	clear: { string }?,
}

local function intentKey(recordKey: string): string
	return "intent:" .. recordKey
end

local function configure(store: Store.Port, unfenced: boolean?, maxHistory: number?): IndexedWrite.API
	return IndexedWrite.configure({
		store = store,
		intentKey = intentKey,
		maxIndexes = 4,
		maxIdBytes = 64,
		maxHistory = maxHistory or 4,
		unfenced = unfenced,
	})
end

local function renameFor(owner: string, id: string, revision: number, from: string?, to: string): Draft
	return {
		id = id,
		owner = owner,
		recordKey = "record:" .. owner,
		found = from ~= nil,
		expected = if from ~= nil then { name = from, revision = revision } else nil,
		desired = { name = to, revision = revision + 1 },
		set = { { key = "name:" .. to, value = owner }, { key = "recent:" .. owner, value = to } },
		clear = if from ~= nil and from ~= to then { "name:" .. from } else nil,
	}
end

local function rename(id: string, revision: number, from: string?, to: string): Draft
	return renameFor("actor-a", id, revision, from, to)
end

local function index(owner: string, value: unknown, record: string, seq: number): { [string]: unknown }
	return { kind = "play.index", version = 1, owner = owner, value = value, record = record, seq = seq }
end

local function field(value: unknown, name: string): unknown
	local row = Value.raw(value)
	return if row ~= nil then row[name] else nil
end

local function violations(scene: Port.Scene, owners: { string }): { string }
	local bad: { string } = {}
	for _, owner in owners do
		local record = scene.values["record:" .. owner]
		local name = field(record, "name")
		if type(name) == "string" then
			local held = scene.values["name:" .. name]
			if field(held, "owner") ~= owner then
				table.insert(bad, owner .. " is named " .. name .. " but does not hold name:" .. name)
			end
			if field(scene.values["recent:" .. owner], "value") ~= name then
				table.insert(bad, "recent:" .. owner .. " does not show " .. name)
			end
		end
	end
	for key, value in scene.values do
		if field(value, "reserve") ~= nil then
			table.insert(bad, key .. " keeps a reservation")
		end
		local holder = field(value, "owner")
		if string.sub(key, 1, 5) == "name:" and type(holder) == "string" then
			if field(scene.values["record:" .. holder], "name") ~= string.sub(key, 6) then
				table.insert(bad, key .. " is held by " .. holder .. " whose record has another name")
			end
		end
	end
	return bad
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("persistence indexed write", function()
		it("writes a record with its index keys in versioned formats and returns the proved record", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			local outcome = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(outcome.ok)
			expect(outcome.record):toEqual({ name = "ash", revision = 1 })
			expect(outcome.replayed):toBe(false)
			expect(outcome.repaired):toBe(false)
			expect(outcome.superseded):toBe(false)
			expect(scene.values["record:actor-a"]):toEqual({ name = "ash", revision = 1 })
			expect(scene.values["name:ash"]):toEqual(index("actor-a", "actor-a", "record:actor-a", 1))
			expect(scene.values["recent:actor-a"]):toEqual(index("actor-a", "ash", "record:actor-a", 1))
			expect(scene.values["intent:record:actor-a"]):toEqual({
				kind = "play.intent",
				version = 1,
				state = "closed",
				seq = 1,
				recent = { { id = "tx-1", digest = "62b7069b70bb78d5", outcome = "committed" } },
			})
			expect(Result.unwrap(writes.lookup("name:ash"))):toEqual({ owner = "actor-a", value = "actor-a" })
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBe(nil)
			expect(Result.unwrap(writes.record("record:actor-a"))):toEqual({ name = "ash", revision = 1 })

			local renamed = writes.commit(rename("tx-2", 1, "ash", "birch"))
			assert(renamed.ok)
			expect(renamed.record):toEqual({ name = "birch", revision = 2 })
			expect(Result.unwrap(writes.lookup("name:ash"))):toBe(nil)
			expect(scene.values["name:ash"]):toEqual({
				kind = "play.index",
				version = 1,
				record = "record:actor-a",
				seq = 2,
			})
			expect(scene.values["name:birch"]):toEqual(index("actor-a", "actor-a", "record:actor-a", 2))
			expect(Result.unwrap(writes.lookup("recent:actor-a"))):toEqual({ owner = "actor-a", value = "birch" })
			expect(violations(scene, { "actor-a" })):toEqual({})
		end)

		it("answers a repeat from its history without writing, and refuses changed content under one id", function()
			local scene = Port.new()
			local writes = configure(scene.port, true, 2)
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			local before = Codec.copyData(scene.values)
			assert(before.ok)
			local updates = scene.updates()
			local replay = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(replay.ok)
			expect(replay.replayed):toBe(true)
			expect(replay.superseded):toBe(false)
			expect(replay.record):toEqual({ name = "ash", revision = 1 })
			expect(scene.updates()):toBe(updates + 1)
			expect(scene.values):toEqual(before.value)
			local stored = scene.writes()
			local conflict = writes.commit(rename("tx-1", 0, nil, "cedar"))
			assert(not conflict.ok)
			expect(conflict.reason):toBe("transaction_conflict")
			expect(conflict.pending):toBe(false)
			expect(scene.writes()):toBe(stored)
			expect(scene.values["name:cedar"]):toBe(nil)

			assert(writes.commit(rename("tx-2", 1, "ash", "birch")).ok)
			local older = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(older.ok)
			expect(older.replayed):toBe(true)
			expect(older.superseded):toBe(true)
			expect(older.record):toEqual({ name = "ash", revision = 1 })
			expect(scene.values["record:actor-a"]):toEqual({ name = "birch", revision = 2 })

			assert(writes.commit(rename("tx-3", 2, "birch", "cedar")).ok)
			local forgotten = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(not forgotten.ok)
			expect(forgotten.reason):toBe("expected_mismatch")
			expect(forgotten.pending):toBe(false)
			expect(scene.values["record:actor-a"]):toEqual({ name = "cedar", revision = 3 })
			expect(violations(scene, { "actor-a" })):toEqual({})
		end)

		it("answers a retried older transaction that a later one finished", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			scene.failUpdate(4, "lost")
			local lost = writes.commit(rename("tx-2", 1, "ash", "birch"))
			assert(not lost.ok)
			expect(lost.pending):toBe(true)
			scene.heal()
			local following = writes.commit(rename("tx-3", 2, "birch", "cedar"))
			assert(following.ok)
			expect(following.repaired):toBe(true)
			local retried = writes.commit(rename("tx-2", 1, "ash", "birch"))
			assert(retried.ok)
			expect(retried.replayed):toBe(true)
			expect(retried.superseded):toBe(true)
			expect(retried.record):toEqual({ name = "birch", revision = 2 })
			expect(scene.values["record:actor-a"]):toEqual({ name = "cedar", revision = 3 })
		end)

		it("rolls back every reservation when another owner holds a key and keeps committed values", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			assert(writes.commit(renameFor("actor-b", "tx-7", 0, nil, "birch")).ok)
			local rival: Draft = {
				id = "tx-9",
				owner = "actor-b",
				recordKey = "record:actor-b",
				found = true,
				expected = { name = "birch", revision = 1 },
				desired = { name = "ash", revision = 2 },
				set = { { key = "recent:actor-b", value = "ash" }, { key = "name:ash", value = "actor-b" } },
				clear = { "name:birch" },
			}
			local refused = writes.commit(rival)
			assert(not refused.ok)
			expect(refused.reason):toBe("index_taken")
			expect(refused.key):toBe("name:ash")
			expect(refused.pending):toBe(false)
			expect(scene.values["record:actor-b"]):toEqual({ name = "birch", revision = 1 })
			expect(scene.values["recent:actor-b"]):toEqual(index("actor-b", "birch", "record:actor-b", 1))
			expect(scene.values["name:birch"]):toEqual(index("actor-b", "actor-b", "record:actor-b", 1))
			expect(scene.values["name:ash"]):toEqual(index("actor-a", "actor-a", "record:actor-a", 1))
			expect(violations(scene, { "actor-a", "actor-b" })):toEqual({})
			local again = writes.commit(rival)
			assert(not again.ok)
			expect(again.reason):toBe("index_taken")
			expect(again.key):toBe("name:ash")
			expect(again.pending):toBe(false)
			assert(writes.commit(renameFor("actor-b", "tx-10", 1, "birch", "cedar")).ok)
			expect(violations(scene, { "actor-a", "actor-b" })):toEqual({})
		end)

		it(
			"refuses a key that another of the owner's transactions has reserved and names the record to repair",
			function()
				local scene = Port.new()
				local writes = configure(scene.port, true)
				local function save(id: string, record: string, code: string): Draft
					return {
						id = id,
						owner = "player-1",
						recordKey = record,
						found = false,
						expected = nil,
						desired = { match = record, revision = 1 },
						set = { { key = "latest:player-1", value = record }, { key = "code:" .. code, value = record } },
					}
				end
				scene.failUpdate(2, "lost")
				local stranded = writes.commit(save("tx-1", "match-1", "abc"))
				assert(not stranded.ok)
				expect(stranded.pending):toBe(true)
				scene.heal()
				expect(Result.unwrap(writes.lookup("latest:player-1"))):toBe(nil)
				local blocked = writes.commit(save("tx-2", "match-2", "xyz"))
				assert(not blocked.ok)
				expect(blocked.reason):toBe("index_reserved")
				expect(blocked.key):toBe("latest:player-1")
				expect(blocked.blocker):toBe("match-1")
				expect(blocked.pending):toBe(false)
				expect(scene.values["match-2"]):toBe(nil)
				expect(scene.values["code:xyz"]):toBe(nil)
				expect(field(field(scene.values["latest:player-1"], "reserve"), "intent")):toBe("tx-1")
				expect(Result.unwrap(writes.lookup("latest:player-1"))):toBe(nil)
				local mended = writes.repair("match-1")
				expect(mended.outcome):toBe("committed")
				expect(Result.unwrap(writes.lookup("latest:player-1"))):toEqual({
					owner = "player-1",
					value = "match-1",
				})
				local next = writes.commit(save("tx-3", "match-2", "xyz"))
				assert(next.ok)
				expect(Result.unwrap(writes.lookup("latest:player-1"))):toEqual({
					owner = "player-1",
					value = "match-2",
				})
			end
		)

		it("lets the transaction that settles last own a key shared by two of the owner's records", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			local function save(id: string, record: string): Draft
				return {
					id = id,
					owner = "player-1",
					recordKey = record,
					found = false,
					expected = nil,
					desired = { match = record, revision = 1 },
					set = { { key = "latest:player-1", value = record } },
				}
			end
			scene.failUpdate(1, "lost")
			assert(not writes.commit(save("tx-1", "match-1")).ok)
			scene.heal()
			assert(writes.commit(save("tx-2", "match-2")).ok)
			expect(Result.unwrap(writes.lookup("latest:player-1"))):toEqual({ owner = "player-1", value = "match-2" })
			expect(writes.repair("match-1").outcome):toBe("committed")
			expect(Result.unwrap(writes.lookup("latest:player-1"))):toEqual({ owner = "player-1", value = "match-1" })
		end)

		it("leaves another owner's key alone when asked to clear it", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(renameFor("actor-b", "tx-1", 0, nil, "ash")).ok)
			local greedy = renameFor("actor-a", "tx-2", 0, nil, "birch")
			greedy.clear = { "name:ash", "name:never" }
			assert(writes.commit(greedy).ok)
			expect(scene.values["name:ash"]):toEqual(index("actor-b", "actor-b", "record:actor-b", 1))
			expect(scene.values["name:never"]):toBe(nil)
			expect(violations(scene, { "actor-a", "actor-b" })):toEqual({})
		end)

		it("rolls back when the record is not the expected one and writes it only by compare and swap", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			local stale = writes.commit(rename("tx-2", 5, "elm", "birch"))
			assert(not stale.ok)
			expect(stale.reason):toBe("expected_mismatch")
			expect(stale.key):toBe("record:actor-a")
			expect(stale.pending):toBe(false)
			expect(scene.values["record:actor-a"]):toEqual({ name = "ash", revision = 1 })
			expect(Result.unwrap(writes.lookup("recent:actor-a"))):toEqual({ owner = "actor-a", value = "ash" })
			expect(scene.values["name:birch"]):toBe(nil)
			expect(violations(scene, { "actor-a" })):toEqual({})

			local raced = Port.new()
			assert(configure(raced.port, true).commit(rename("tx-1", 0, nil, "ash")).ok)
			local racing = configure(
				raced.process(function(kind: string, key: string)
					if kind == "update" and key == "record:actor-a" then
						raced.seed("record:actor-a", { name = "ash", revision = 2, coins = 9 })
					end
				end),
				true
			)
			local lost = racing.commit(rename("tx-2", 1, "ash", "birch"))
			assert(not lost.ok)
			expect(lost.reason):toBe("expected_mismatch")
			expect(lost.pending):toBe(false)
			expect(raced.values["record:actor-a"]):toEqual({ name = "ash", revision = 2, coins = 9 })
			expect(field(raced.values["name:birch"], "owner")):toBe(nil)
			expect(field(raced.values["name:birch"], "reserve")):toBe(nil)
			expect(field(raced.values["name:ash"], "owner")):toBe("actor-a")
		end)

		it("keeps a transaction pending when a write is acknowledged with another value", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			scene.misreport(function(key: string): boolean
				return key == "name:birch"
			end)
			local doubtful = writes.commit(rename("tx-2", 1, "ash", "birch"))
			assert(not doubtful.ok)
			expect(doubtful.reason):toBe("readback_mismatch")
			expect(doubtful.key):toBe("name:birch")
			expect(doubtful.pending):toBe(true)
			expect(scene.values["record:actor-a"]):toEqual({ name = "ash", revision = 1 })
			scene.heal()
			assert(writes.commit(rename("tx-2", 1, "ash", "birch")).ok)
			expect(violations(scene, { "actor-a" })):toEqual({})
		end)

		it(
			"recovers from a failure at every write point, lost or dropped, by replaying the same transaction",
			function()
				local clean = Port.new()
				local cleanWrites = configure(clean.port, true)
				assert(cleanWrites.commit(rename("tx-1", 0, nil, "ash")).ok)
				local base = clean.updates()
				assert(cleanWrites.commit(rename("tx-2", 1, "ash", "birch")).ok)
				local points = clean.updates() - base
				expect(points):toBe(9)
				local modes: { Port.Fault } = { "dropped", "lost" }
				for _, mode in modes do
					for point = 1, points do
						local scene = Port.new()
						local writes = configure(scene.port, true)
						assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
						scene.failUpdate(point, mode)
						local broken = writes.commit(rename("tx-2", 1, "ash", "birch"))
						local label = mode .. ":" .. tostring(point)
						if broken.ok then
							error("expected a failure at " .. label)
						end
						expect(broken.pending):toBe(true)
						expect(broken.reason):toBe("store_failed")
						if Codec.equalData(scene.values["record:actor-a"], { name = "ash", revision = 1 }) then
							expect(Result.unwrap(writes.lookup("name:ash"))):toEqual({
								owner = "actor-a",
								value = "actor-a",
							})
							expect(Result.unwrap(writes.lookup("name:birch"))):toBe(nil)
						end
						scene.heal()
						local replay = writes.commit(rename("tx-2", 1, "ash", "birch"))
						if not replay.ok then
							error("replay failed at " .. label .. ": " .. replay.reason)
						end
						expect(replay.record):toEqual({ name = "birch", revision = 2 })
						expect(scene.values):toEqual(clean.values)
					end
				end
			end
		)

		it("repairs a stranded transaction from another process before the next one", function()
			local modes: { Port.Fault } = { "dropped", "lost" }
			for _, mode in modes do
				for point = 2, 7 do
					local scene = Port.new()
					local first = configure(scene.port, true)
					assert(first.commit(rename("tx-1", 0, nil, "ash")).ok)
					scene.failUpdate(point, mode)
					assert(not first.commit(rename("tx-2", 1, "ash", "birch")).ok)
					scene.heal()
					local second = configure(scene.process(nil), true)
					expect(Result.unwrap(second.pending("record:actor-a"))):toBe("tx-2")
					local mended = second.repair("record:actor-a")
					expect(mended.ok):toBe(true)
					expect(mended.repaired):toBe(true)
					expect(mended.outcome):toBe("committed")
					expect(mended.pending):toBe(false)
					expect(scene.values["record:actor-a"]):toEqual({ name = "birch", revision = 2 })
					expect(Result.unwrap(second.lookup("name:birch"))):toEqual({ owner = "actor-a", value = "actor-a" })
					expect(Result.unwrap(second.lookup("name:ash"))):toBe(nil)
					expect(second.repair("record:actor-a").repaired):toBe(false)
					local following = second.commit(rename("tx-3", 2, "birch", "cedar"))
					assert(following.ok)
					expect(following.record):toEqual({ name = "cedar", revision = 3 })
					expect(following.repaired):toBe(false)
					expect(violations(scene, { "actor-a" })):toEqual({})
				end
			end
		end)

		it("reports a commit whose record cannot be read afterwards as committed", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			local function closed(): boolean
				return field(scene.values["intent:record:actor-a"], "state") == "closed"
			end
			scene.failReads(function(key: string): boolean
				return key == "record:actor-a" and closed()
			end)
			local outcome = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(outcome.ok)
			expect(outcome.record):toEqual({ name = "ash", revision = 1 })
			local replay = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(replay.ok)
			expect(replay.replayed):toBe(true)

			local other = Port.new()
			local first = configure(other.port, true)
			other.failUpdate(4, "lost")
			assert(not first.commit(rename("tx-1", 0, nil, "ash")).ok)
			other.heal()
			other.failReads(function(key: string): boolean
				return key == "record:actor-a" and field(other.values["intent:record:actor-a"], "state") == "closed"
			end)
			local mended = first.repair("record:actor-a")
			expect(mended.ok):toBe(true)
			expect(mended.outcome):toBe("committed")
			expect(other.values["record:actor-a"]):toEqual({ name = "ash", revision = 1 })
		end)

		it("hides a reserved value until its record commits and holds the key against a rival", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			scene.failUpdate(4, "dropped")
			assert(not writes.commit(rename("tx-2", 1, "ash", "birch")).ok)
			scene.heal()
			expect(Result.unwrap(writes.lookup("name:birch"))):toBe(nil)
			expect(Result.unwrap(writes.lookup("recent:actor-a"))):toEqual({ owner = "actor-a", value = "ash" })
			local rival = writes.commit(renameFor("actor-b", "tx-9", 0, nil, "birch"))
			assert(not rival.ok)
			expect(rival.reason):toBe("index_taken")
			expect(rival.blocker):toBe(nil)
			expect(scene.values["record:actor-b"]):toBe(nil)
			assert(writes.commit(rename("tx-2", 1, "ash", "birch")).ok)
			expect(violations(scene, { "actor-a", "actor-b" })):toEqual({})
		end)

		it("needs a fence, checks it before and inside every write, and resumes when it returns", function()
			local scene = Port.new()
			expect(function()
				configure(scene.port).commit(rename("tx-1", 0, nil, "ash"))
			end):toThrow("indexed write needs a fence; pass one or configure unfenced = true")
			expect(function()
				configure(scene.port).repair("record:actor-a")
			end):toThrow("indexed write needs a fence; pass one or configure unfenced = true")
			expect(scene.updates()):toBe(0)

			local held = true
			local function fence(): boolean
				return held
			end
			held = false
			local refused = configure(scene.port).commit(rename("tx-1", 0, nil, "ash"), fence)
			assert(not refused.ok)
			expect(refused.reason):toBe("fence_lost")
			expect(scene.updates()):toBe(0)
			held = true

			for point = 1, 6 do
				local inside = Port.new()
				local seen = 0
				local holding = true
				local slow = configure(inside.process(function(kind: string, _key: string)
					if kind == "update" then
						seen += 1
						if seen == point then
							holding = false
						end
					end
				end))
				local stopped = slow.commit(rename("tx-1", 0, nil, "ash"), function(): boolean
					return holding
				end)
				assert(not stopped.ok)
				expect(stopped.reason):toBe("fence_lost")
				expect(stopped.pending):toBe(true)
				expect(inside.writes()):toBe(point - 1)
				expect(inside.values["record:actor-a"] == nil):toBe(point <= 5)
				holding = true
				local resumed = configure(inside.port).commit(rename("tx-1", 0, nil, "ash"), function(): boolean
					return holding
				end)
				assert(resumed.ok)
				expect(resumed.replayed):toBe(point > 1)
				expect(violations(inside, { "actor-a" })):toEqual({})
			end
		end)

		it("stays consistent when a fenced writer loses its lease at any step and a successor moves on", function()
			local targets = { "ash", "cedar" }
			for _, target in targets do
				local checked = 0
				for point = 1, 24 do
					local scene = Port.new()
					assert(configure(scene.port, true).commit(rename("tx-1", 0, nil, "ash")).ok)
					local held = true
					local stalled = coroutine.create(function()
						local slow = configure(scene.process(function(_kind: string, _key: string)
							coroutine.yield()
						end))
						slow.commit(rename("tx-2", 1, "ash", "birch"), function(): boolean
							return held
						end)
					end)
					local steps = 0
					while coroutine.status(stalled) ~= "dead" and steps < point do
						assert(coroutine.resume(stalled))
						steps += 1
					end
					if coroutine.status(stalled) == "dead" then
						break
					end
					held = false
					local successor = configure(scene.port, true)
					assert(successor.repair("record:actor-a").ok)
					local current = scene.values["record:actor-a"]
					local revision, name = field(current, "revision"), field(current, "name")
					assert(type(revision) == "number" and type(name) == "string")
					assert(successor.commit(rename("tx-3", revision, name, target)).ok)
					while coroutine.status(stalled) ~= "dead" do
						assert(coroutine.resume(stalled))
					end
					assert(successor.repair("record:actor-a").ok)
					expect(violations(scene, { "actor-a" })):toEqual({})
					expect(field(scene.values["record:actor-a"], "name")):toBe(target)
					checked += 1
				end
				expect(checked):toBe(10)
			end
		end)

		it("refuses its own stale steps after a later transaction of the same record, without a fence", function()
			local targets = { "ash", "cedar" }
			for _, target in targets do
				for point = 1, 24 do
					local scene = Port.new()
					assert(configure(scene.port, true).commit(rename("tx-1", 0, nil, "ash")).ok)
					local outcome: IndexedWrite.Outcome? = nil
					local stalled = coroutine.create(function()
						local slow = configure(
							scene.process(function(_kind: string, _key: string)
								coroutine.yield()
							end),
							true
						)
						outcome = slow.commit(rename("tx-2", 1, "ash", "birch"))
					end)
					local steps = 0
					while coroutine.status(stalled) ~= "dead" and steps < point do
						assert(coroutine.resume(stalled))
						steps += 1
					end
					if coroutine.status(stalled) == "dead" then
						break
					end
					local successor = configure(scene.port, true)
					assert(successor.repair("record:actor-a").ok)
					local current = scene.values["record:actor-a"]
					local revision, name = field(current, "revision"), field(current, "name")
					assert(type(revision) == "number" and type(name) == "string")
					assert(successor.commit(rename("tx-3", revision, name, target)).ok)
					assert(coroutine.resume(stalled))
					for key, value in scene.values do
						if field(value, "reserve") ~= nil then
							error("a stale step reserved " .. key .. " at point " .. tostring(point))
						end
					end
					while coroutine.status(stalled) ~= "dead" do
						assert(coroutine.resume(stalled))
					end
					assert(successor.repair("record:actor-a").ok)
					expect(violations(scene, { "actor-a" })):toEqual({})
					expect(field(scene.values["record:actor-a"], "name")):toBe(target)
					local late = assert(outcome)
					if name == "birch" then
						assert(late.ok)
						expect(late.record):toEqual({ name = "birch", revision = 2 })
					end
				end
			end
		end)

		it("never closes over a later transaction when its own close arrives late", function()
			local function stalledBeforeClose(scene: Port.Scene, history: number): (thread, () -> IndexedWrite.Outcome?)
				local outcome: IndexedWrite.Outcome? = nil
				local seen = 0
				local stalled = coroutine.create(function()
					local slow = configure(
						scene.process(function(kind: string, _key: string)
							if kind == "update" then
								seen += 1
								if seen == 8 then
									coroutine.yield()
								end
							end
						end),
						true,
						history
					)
					outcome = slow.commit(rename("tx-2", 1, "ash", "birch"))
				end)
				assert(coroutine.resume(stalled))
				expect(coroutine.status(stalled)):toBe("suspended")
				return stalled, function(): IndexedWrite.Outcome?
					return outcome
				end
			end

			local scene = Port.new()
			local successor = configure(scene.port, true)
			assert(successor.commit(rename("tx-1", 0, nil, "ash")).ok)
			local stalled, result = stalledBeforeClose(scene, 4)
			expect(successor.repair("record:actor-a").outcome):toBe("committed")
			scene.failUpdate(2, "dropped")
			assert(not successor.commit(rename("tx-3", 2, "birch", "cedar")).ok)
			scene.heal()
			assert(coroutine.resume(stalled))
			local late = assert(result())
			assert(late.ok)
			expect(late.record):toEqual({ name = "birch", revision = 2 })
			expect(Result.unwrap(successor.pending("record:actor-a"))):toBe("tx-3")
			assert(successor.commit(rename("tx-3", 2, "birch", "cedar")).ok)
			expect(violations(scene, { "actor-a" })):toEqual({})

			local short = Port.new()
			local next = configure(short.port, true, 1)
			assert(next.commit(rename("tx-1", 0, nil, "ash")).ok)
			local forgotten, answer = stalledBeforeClose(short, 1)
			expect(next.repair("record:actor-a").outcome):toBe("committed")
			assert(next.commit(rename("tx-3", 2, "birch", "cedar")).ok)
			local marker = Codec.copyData(short.values["intent:record:actor-a"])
			assert(marker.ok)
			assert(coroutine.resume(forgotten))
			local unknown = assert(answer())
			assert(not unknown.ok)
			expect(unknown.reason):toBe("intent_superseded")
			expect(unknown.pending):toBe(false)
			expect(short.values["intent:record:actor-a"]):toEqual(marker.value)
			expect(violations(short, { "actor-a" })):toEqual({})
		end)

		it("stays consistent when one transaction is committed and repaired by overlapping processes", function()
			local state = 20240
			local function random(limit: number): number
				state = (state * 1103515245 + 12345) % 2147483648
				return math.floor(state / 65536) % limit + 1
			end
			local function run(build: (scene: Port.Scene) -> { thread })
				for _ = 1, 150 do
					local scene = Port.new()
					assert(configure(scene.port, true).commit(rename("tx-1", 0, nil, "ash")).ok)
					local live = build(scene)
					while #live > 0 do
						local chosen = random(#live)
						for _ = 1, random(6) do
							assert(coroutine.resume(live[chosen]))
							if coroutine.status(live[chosen]) == "dead" then
								table.remove(live, chosen)
								break
							end
						end
					end
					assert(configure(scene.port, true).repair("record:actor-a").ok)
					assert(configure(scene.port, true).repair("record:actor-b").ok)
					expect(violations(scene, { "actor-a", "actor-b" })):toEqual({})
				end
			end
			local function yielding(scene: Port.Scene): IndexedWrite.API
				return configure(
					scene.process(function(_kind: string, _key: string)
						coroutine.yield()
					end),
					true
				)
			end
			run(function(scene: Port.Scene): { thread }
				return {
					coroutine.create(function()
						yielding(scene).commit(rename("tx-2", 1, "ash", "birch"))
					end),
					coroutine.create(function()
						yielding(scene).repair("record:actor-a")
					end),
				}
			end)
			run(function(scene: Port.Scene): { thread }
				scene.failUpdate(3, "lost")
				configure(scene.port, true).commit(rename("tx-2", 1, "ash", "birch"))
				scene.heal()
				return {
					coroutine.create(function()
						yielding(scene).repair("record:actor-a")
					end),
					coroutine.create(function()
						yielding(scene).repair("record:actor-a")
					end),
				}
			end)
			run(function(scene: Port.Scene): { thread }
				return {
					coroutine.create(function()
						yielding(scene).commit(rename("tx-2", 1, "ash", "birch"))
					end),
					coroutine.create(function()
						yielding(scene).commit(renameFor("actor-b", "tx-9", 0, nil, "birch"))
					end),
				}
			end)
		end)

		it("deletes a record with its index keys in one transaction and lets it be created again", function()
			local clean = Port.new()
			local cleanWrites = configure(clean.port, true)
			assert(cleanWrites.commit(rename("tx-1", 0, nil, "ash")).ok)
			local function removal(): Draft
				return {
					id = "tx-2",
					owner = "actor-a",
					recordKey = "record:actor-a",
					found = true,
					expected = { name = "ash", revision = 1 },
					desired = nil,
					clear = { "name:ash", "recent:actor-a" },
				}
			end
			local base = clean.updates()
			local gone = cleanWrites.commit(removal())
			assert(gone.ok)
			expect(gone.record):toBe(nil)
			local points = clean.updates() - base
			expect(points):toBe(6)
			expect(clean.values["record:actor-a"]):toEqual({ kind = "play.deleted", version = 1, id = "tx-2", seq = 2 })
			expect(IndexedWrite.deleted(clean.values["record:actor-a"])):toBe(true)
			expect(IndexedWrite.deleted({ name = "ash" })):toBe(false)
			expect(Result.unwrap(cleanWrites.record("record:actor-a"))):toBe(nil)
			expect(Result.unwrap(cleanWrites.lookup("name:ash"))):toBe(nil)
			expect(Result.unwrap(cleanWrites.lookup("recent:actor-a"))):toBe(nil)
			local replay = cleanWrites.commit(removal())
			assert(replay.ok)
			expect(replay.replayed):toBe(true)

			local modes: { Port.Fault } = { "dropped", "lost" }
			for _, mode in modes do
				for point = 1, points do
					local scene = Port.new()
					local writes = configure(scene.port, true)
					assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
					scene.failUpdate(point, mode)
					local broken = writes.commit(removal())
					assert(not broken.ok)
					expect(broken.pending):toBe(true)
					scene.heal()
					assert(writes.commit(removal()).ok)
					expect(scene.values):toEqual(clean.values)
				end
			end

			local stale = cleanWrites.commit(rename("tx-3", 1, "ash", "birch"))
			assert(not stale.ok)
			expect(stale.reason):toBe("expected_mismatch")
			local rival = cleanWrites.commit(renameFor("actor-b", "tx-8", 0, nil, "ash"))
			assert(rival.ok)
			local again = cleanWrites.commit(rename("tx-4", 0, nil, "cedar"))
			assert(again.ok)
			expect(clean.values["record:actor-a"]):toEqual({ name = "cedar", revision = 1 })
			expect(violations(clean, { "actor-a", "actor-b" })):toEqual({})
			local absent: Draft = removal()
			absent.id = "tx-5"
			absent.found = false
			absent.expected = nil
			local invalid = cleanWrites.commit(absent)
			assert(not invalid.ok)
			expect(invalid.reason):toBe("transaction_invalid")
		end)

		it("never treats a value that is not its own format as an index, an intent or a deletion", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			local save = { owner = "actor-a", value = 5, coins = 900 }
			scene.seed("save:1", save)
			local taking: Draft = {
				id = "tx-1",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = false,
				expected = nil,
				desired = { v = 1 },
				set = { { key = "name:ash", value = "actor-a" }, { key = "save:1", value = "x" } },
			}
			local refused = writes.commit(taking)
			assert(not refused.ok)
			expect(refused.reason):toBe("index_invalid")
			expect(refused.key):toBe("save:1")
			expect(refused.pending):toBe(false)
			expect(scene.values["save:1"]):toEqual(save)
			expect(scene.values["record:actor-a"]):toBe(nil)
			expect(field(scene.values["name:ash"], "reserve")):toBe(nil)
			expect(Result.reason(writes.lookup("save:1"))):toBe("index_invalid")

			local clearing: Draft = {
				id = "tx-2",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = false,
				expected = nil,
				desired = { v = 1 },
				clear = { "save:1" },
			}
			local before = scene.writes()
			local cleared = writes.commit(clearing)
			assert(cleared.ok)
			expect(scene.values["save:1"]):toEqual(save)
			expect(scene.writes()):toBe(before + 4)
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBeNil()
			expect(scene.values["record:actor-a"]):toEqual({ v = 1 })

			local later = Port.new()
			local ahead = configure(later.port, true)
			local unknown = { kind = "play.index", version = 2, owner = "actor-a", value = "x", extra = true }
			later.seed("save:2", unknown)
			local held = ahead.commit({
				id = "tx-2",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = false,
				expected = nil,
				desired = { v = 1 },
				clear = { "save:2" },
			})
			assert(not held.ok)
			expect(held.reason):toBe("index_unsupported")
			expect(held.key):toBe("save:2")
			expect(held.pending):toBe(true)
			expect(later.values["save:2"]):toEqual(unknown)
			expect(later.values["record:actor-a"]):toEqual({ v = 1 })

			local newer = Port.new()
			local next = configure(newer.port, true)
			local future = { kind = "play.index", version = 2, owner = "actor-b", value = "x", extra = true }
			newer.seed("name:ash", future)
			local unsupported = next.commit(rename("tx-1", 0, nil, "ash"))
			assert(not unsupported.ok)
			expect(unsupported.reason):toBe("index_unsupported")
			expect(newer.values["name:ash"]):toEqual(future)
			expect(Result.reason(next.lookup("name:ash"))):toBe("index_unsupported")

			local intents = Port.new()
			local guarded = configure(intents.port, true)
			local foreign = { kind = "play.intent", version = 2, state = "pending" }
			intents.seed("intent:record:actor-a", foreign)
			local blocked = guarded.commit(rename("tx-1", 0, nil, "ash"))
			assert(not blocked.ok)
			expect(blocked.reason):toBe("intent_unsupported")
			expect(blocked.pending):toBe(false)
			expect(intents.writes()):toBe(0)
			expect(Result.reason(guarded.pending("record:actor-a"))):toBe("intent_unsupported")
			expect(guarded.repair("record:actor-a").reason):toBe("intent_unsupported")
			intents.seed("intent:record:actor-a", { state = "pending", id = "tx-0" })
			local shapeless = guarded.commit(rename("tx-1", 0, nil, "ash"))
			assert(not shapeless.ok)
			expect(shapeless.reason):toBe("intent_invalid")
			expect(intents.writes()):toBe(0)

			local records = Port.new()
			local reader = configure(records.port, true)
			records.seed("record:actor-a", { kind = "play.deleted", version = 2, id = "tx-0", seq = 1 })
			expect(Result.reason(reader.record("record:actor-a"))):toBe("record_unsupported")
			local over = reader.commit(rename("tx-1", 0, nil, "ash"))
			assert(not over.ok)
			expect(over.reason):toBe("record_unsupported")
			expect(field(records.values["record:actor-a"], "version")):toBe(2)
		end)

		it("keeps a stranded transaction when its id returns with other content or its keys were disturbed", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			scene.failUpdate(6, "dropped")
			assert(not writes.commit(rename("tx-2", 1, "ash", "birch")).ok)
			scene.heal()
			local changed = writes.commit(rename("tx-2", 1, "ash", "cedar"))
			assert(not changed.ok)
			expect(changed.reason):toBe("transaction_conflict")
			expect(changed.pending):toBe(true)
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBe("tx-2")
			expect(scene.values["name:cedar"]):toBe(nil)

			scene.seed("name:birch", index("actor-b", "actor-b", "record:actor-b", 1))
			local taken = writes.repair("record:actor-a")
			expect(taken.ok):toBe(false)
			expect(taken.repaired):toBe(false)
			expect(taken.reason):toBe("index_taken")
			expect(taken.key):toBe("name:birch")
			expect(taken.pending):toBe(true)
			expect(scene.values["record:actor-a"]):toEqual({ name = "birch", revision = 2 })
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBe("tx-2")

			local disturbed = Port.new()
			assert(configure(disturbed.port, true).commit(rename("tx-1", 0, nil, "ash")).ok)
			local touched = 0
			local unsettled = configure(
				disturbed.process(function(kind: string, key: string)
					if kind == "update" and key == "name:birch" then
						touched += 1
						if touched == 2 then
							disturbed.seed("name:birch", { kind = "play.index", version = 1 })
						end
					end
				end),
				true
			).commit(rename("tx-2", 1, "ash", "birch"))
			assert(not unsettled.ok)
			expect(unsettled.reason):toBe("index_unsettled")
			expect(unsettled.key):toBe("name:birch")
			expect(unsettled.pending):toBe(true)
			expect(disturbed.values["record:actor-a"]):toEqual({ name = "birch", revision = 2 })
			assert(configure(disturbed.port, true).commit(rename("tx-2", 1, "ash", "birch")).ok)
			expect(violations(disturbed, { "actor-a" })):toEqual({})

			local misplaced = Port.new()
			local other = configure(misplaced.port, true)
			misplaced.failUpdate(2, "dropped")
			assert(not other.commit(rename("tx-1", 0, nil, "ash")).ok)
			misplaced.heal()
			misplaced.seed("intent:record:actor-b", misplaced.values["intent:record:actor-a"])
			local wrong = other.repair("record:actor-b")
			expect(wrong.ok):toBe(false)
			expect(wrong.reason):toBe("intent_invalid")
			expect(misplaced.values["record:actor-b"]):toBe(nil)

			local removed = Port.new()
			local deletes = configure(removed.port, true)
			assert(deletes.commit(rename("tx-1", 0, nil, "ash")).ok)
			local function removal(id: string): Draft
				return {
					id = id,
					owner = "actor-a",
					recordKey = "record:actor-a",
					found = true,
					expected = { name = "ash", revision = 1 },
					desired = nil,
					clear = { "name:ash", "recent:actor-a" },
				}
			end
			assert(deletes.commit(removal("tx-2")).ok)
			local twice = deletes.commit(removal("tx-3"))
			assert(not twice.ok)
			expect(twice.reason):toBe("expected_mismatch")
			expect(field(removed.values["record:actor-a"], "id")):toBe("tx-2")
		end)

		it("rolls forward when the record itself proves the transaction, whoever wrote since", function()
			local function receipts(record: unknown, id: string): boolean
				local list = Value.raw(field(record, "receipts"))
				return list ~= nil and list[id] == true
			end
			local function move(id: string, revision: number, prior: { [string]: boolean }): Draft
				local done = table.clone(prior)
				done[id] = true
				return {
					id = id,
					owner = "actor-a",
					recordKey = "record:actor-a",
					found = revision > 0,
					expected = if revision > 0 then { revision = revision, receipts = prior } else nil,
					desired = { revision = revision + 1, receipts = done },
					set = { { key = "turn:actor-a", value = revision + 1 } },
				}
			end
			local function build(scene: Port.Scene, proving: boolean): IndexedWrite.API
				return IndexedWrite.configure({
					store = scene.port,
					intentKey = intentKey,
					maxIndexes = 4,
					maxIdBytes = 64,
					maxHistory = 1,
					unfenced = true,
					applied = if proving then receipts else nil,
				})
			end
			for _, proving in { true, false } do
				local scene = Port.new()
				local writes = build(scene, proving)
				assert(writes.commit(move("tx-1", 0, {})).ok)
				scene.failUpdate(4, "dropped")
				assert(not writes.commit(move("tx-2", 1, { ["tx-1"] = true })).ok)
				scene.heal()
				scene.seed(
					"record:actor-a",
					{ revision = 3, receipts = { ["tx-1"] = true, ["tx-2"] = true, other = true } }
				)
				local mended = writes.repair("record:actor-a")
				expect(mended.ok):toBe(true)
				expect(mended.outcome):toBe(if proving then "committed" else "rolled_back")
				expect(field(scene.values["record:actor-a"], "revision")):toBe(3)
				if proving then
					expect(Result.unwrap(writes.lookup("turn:actor-a"))):toEqual({ owner = "actor-a", value = 2 })
				else
					expect(mended.reason):toBe("expected_mismatch")
					expect(Result.unwrap(writes.lookup("turn:actor-a"))):toEqual({ owner = "actor-a", value = 1 })
				end
				expect(field(scene.values["turn:actor-a"], "reserve")):toBe(nil)
			end

			local scene = Port.new()
			local writes = build(scene, true)
			assert(writes.commit(move("tx-1", 0, {})).ok)
			assert(writes.commit(move("tx-2", 1, { ["tx-1"] = true })).ok)
			assert(writes.commit(move("tx-3", 2, { ["tx-1"] = true, ["tx-2"] = true })).ok)
			local before = Codec.copyData(scene.values)
			assert(before.ok)
			local updates = scene.updates()
			local late = writes.commit(move("tx-1", 0, {}))
			assert(late.ok)
			expect(late.replayed):toBe(true)
			expect(late.superseded):toBe(true)
			expect(scene.values):toEqual(before.value)
			expect(scene.updates()):toBe(updates + 1)
			expect(scene.writes() > 0):toBe(true)
			local unknown = writes.commit(move("tx-9", 0, {}))
			assert(not unknown.ok)
			expect(unknown.reason):toBe("expected_mismatch")
		end)

		it("keeps intents in their own store, checks key lengths and classifies its own rows", function()
			local scene = Port.new()
			local side = Port.new()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intents = side.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
				maxHistory = 4,
				unfenced = true,
			})
			side.failUpdate(3, "dropped")
			scene.failUpdate(3, "dropped")
			assert(not writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			expect(scene.values["intent:record:actor-a"]):toBe(nil)
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBe("tx-1")
			expect(IndexedWrite.inspect(side.values["intent:record:actor-a"])):toEqual({
				kind = "play.intent",
				version = 1,
				id = "tx-1",
				owner = "actor-a",
				recordKey = "record:actor-a",
				keys = { "name:ash", "recent:actor-a" },
			})
			expect(IndexedWrite.inspect(scene.values["name:ash"])):toEqual({
				kind = "play.index",
				version = 1,
				id = "tx-1",
				owner = "actor-a",
				recordKey = "record:actor-a",
				keys = {},
			})
			scene.heal()
			side.heal()
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			expect(field(side.values["intent:record:actor-a"], "state")):toBe("closed")
			expect(IndexedWrite.inspect(scene.values["name:ash"])):toEqual({
				kind = "play.index",
				version = 1,
				owner = "actor-a",
				recordKey = "record:actor-a",
				keys = {},
			})
			expect(IndexedWrite.inspect(scene.values["record:actor-a"])):toBe(nil)
			expect(IndexedWrite.inspect("text")):toBe(nil)
			expect(IndexedWrite.inspect({ kind = "play.index" })):toBe(nil)

			local long = string.rep("k", 51)
			local longRecord = rename("tx-2", 0, nil, "birch")
			longRecord.recordKey = long
			local refused = writes.commit(longRecord)
			assert(not refused.ok)
			expect(refused.reason):toBe("transaction_invalid")
			expect(refused.detail):toBe("key_length")
			local longIndex = renameFor("actor-b", "tx-3", 0, nil, "birch")
			longIndex.set = { { key = long, value = 1 } }
			local second = writes.commit(longIndex)
			assert(not second.ok)
			expect(second.detail):toBe("key_length")
			local longClear = renameFor("actor-b", "tx-4", 0, nil, "birch")
			longClear.clear = { long }
			local third = writes.commit(longClear)
			assert(not third.ok)
			expect(third.detail):toBe("key_length")
			local tight = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
				maxKeyBytes = 20,
				maxHistory = 4,
				unfenced = true,
			})
			local prefixed = tight.commit(renameFor("actor-b", "tx-5", 0, nil, "birch"))
			assert(not prefixed.ok)
			expect(prefixed.detail):toBe("key_length")
			local wide = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
				maxKeyBytes = 80,
				maxHistory = 4,
				unfenced = true,
			})
			assert(wide.commit(longIndex).ok)
		end)

		it("erases a deleted record and its freed keys only when nothing is held, and keeps the sequence", function()
			local scene = Port.new()
			local function build(remove: IndexedWrite.Remove?): IndexedWrite.API
				return IndexedWrite.configure({
					store = scene.port,
					intentKey = intentKey,
					maxIndexes = 4,
					maxIdBytes = 64,
					maxHistory = 4,
					unfenced = true,
					remove = remove,
				})
			end
			local writes = build(scene.remove)
			local keys = { "name:ash", "recent:actor-a", "name:never" }
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			expect(Result.reason(build(nil).erase("record:actor-a", keys))):toBe("remove_unavailable")
			local live = writes.erase("record:actor-a", keys)
			assert(not live.ok)
			expect(live.reason):toBe("record_present")
			expect(live.detail):toBe("record:actor-a")
			local removal: Draft = {
				id = "tx-2",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = true,
				expected = { name = "ash", revision = 1 },
				desired = nil,
				clear = { "name:ash" },
			}
			scene.failUpdate(3, "dropped")
			assert(not writes.commit(removal).ok)
			scene.heal()
			expect(Result.reason(writes.erase("record:actor-a", keys))):toBe("intent_pending")
			assert(writes.commit(removal).ok)
			local held = writes.erase("record:actor-a", keys)
			assert(not held.ok)
			expect(held.reason):toBe("index_held")
			expect(held.detail):toBe("recent:actor-a")
			expect(scene.removals()):toBe(0)
			scene.seed("name:never", { owner = "someone" })
			expect(Result.reason(writes.erase("record:actor-a", { "name:ash", "name:never" }))):toBe("index_invalid")
			scene.seed("name:never", nil)
			local stopped = writes.erase("record:actor-a", { "name:ash", "name:never" }, function(): boolean
				return false
			end)
			expect(Result.reason(stopped)):toBe("fence_lost")
			expect(scene.removals()):toBe(0)
			local erased = Result.unwrap(writes.erase("record:actor-a", { "name:never" }))
			expect(erased):toEqual({ "record:actor-a" })
			expect(scene.values["record:actor-a"]):toBe(nil)
			expect(field(scene.values["name:ash"], "seq")):toBe(2)
			expect(scene.values["intent:record:actor-a"]):toEqual({
				kind = "play.intent",
				version = 1,
				state = "closed",
				seq = 2,
				recent = {},
			})
			expect(field(scene.values["recent:actor-a"], "owner")):toBe("actor-a")
			local settled = scene.writes()
			expect(Result.unwrap(writes.erase("record:actor-a", { "name:never" }))):toEqual({})
			expect(scene.writes()):toBe(settled)

			assert(writes.commit(rename("tx-3", 0, nil, "ash")).ok)
			expect(field(scene.values["intent:record:actor-a"], "seq")):toBe(3)
			expect(Result.unwrap(writes.lookup("name:ash"))):toEqual({ owner = "actor-a", value = "actor-a" })
			expect(field(scene.values["recent:actor-a"], "value")):toBe("ash")
			expect(field(scene.values["recent:actor-a"], "seq")):toBe(3)
			assert(writes.commit(rename("tx-4", 1, "ash", "birch")).ok)
			expect(Result.unwrap(writes.lookup("name:ash"))):toBeNil()
			expect(violations(scene, { "actor-a" })):toEqual({})
			assert(writes.commit(renameFor("actor-b", "tx-5", 0, nil, "ash")).ok)

			assert(writes.commit({
				id = "tx-6",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = true,
				expected = { name = "birch", revision = 2 },
				desired = nil,
				clear = { "name:birch", "recent:actor-a" },
			}).ok)
			local rival = writes.erase("record:actor-a", { "name:birch", "recent:actor-a", "name:ash" })
			assert(not rival.ok)
			expect(rival.reason):toBe("index_held")
			expect(rival.detail):toBe("name:ash")
			local all = Result.unwrap(writes.erase("record:actor-a", { "name:birch", "recent:actor-a" }))
			expect(all):toEqual({ "name:birch", "recent:actor-a", "record:actor-a" })
			expect(field(scene.values["name:ash"], "owner")):toBe("actor-b")
			expect(field(scene.values["intent:record:actor-a"], "seq")):toBe(5)
		end)

		it("rolls back a transaction that leaves its record unchanged when a rival holds a key", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(renameFor("actor-b", "tx-1", 0, nil, "ash")).ok)
			scene.seed("record:actor-a", { name = "ash", revision = 4 })
			local record = { name = "ash", revision = 4 }
			local function backfill(id: string, name: string): Draft
				return {
					id = id,
					owner = "actor-a",
					recordKey = "record:actor-a",
					found = true,
					expected = record,
					desired = record,
					set = { { key = "recent:actor-a", value = name }, { key = "name:" .. name, value = "actor-a" } },
				}
			end
			local before = scene.writes()
			local refused = writes.commit(backfill("tx-2", "ash"))
			assert(not refused.ok)
			expect(refused.reason):toBe("index_taken")
			expect(refused.key):toBe("name:ash")
			expect(refused.pending):toBe(false)
			expect(scene.writes()):toBe(before + 4)
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBeNil()
			expect(scene.values["recent:actor-a"]):toEqual({ kind = "play.index", version = 1 })
			expect(scene.values["record:actor-a"]):toEqual(record)
			expect(Result.unwrap(writes.lookup("name:ash"))):toEqual({ owner = "actor-b", value = "actor-b" })
			local repaired = writes.repair("record:actor-a")
			expect(repaired.ok):toBe(true)
			expect(repaired.repaired):toBe(false)
			local again = writes.commit(backfill("tx-2", "ash"))
			assert(not again.ok)
			expect(again.reason):toBe("index_taken")
			expect(again.pending):toBe(false)

			local moved = writes.commit({
				id = "tx-3",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = true,
				expected = record,
				desired = { name = "birch", revision = 5 },
				set = { { key = "name:birch", value = "actor-a" }, { key = "recent:actor-a", value = "birch" } },
			})
			assert(moved.ok)
			expect(violations(scene, { "actor-a", "actor-b" })):toEqual({})

			local kept = { name = "birch", revision = 5 }
			local extra: Draft = {
				id = "tx-4",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = true,
				expected = kept,
				desired = kept,
				set = { { key = "badge:actor-a", value = "gold" } },
				clear = { "recent:actor-a" },
			}
			local points = 0
			for _, mode in { "dropped", "lost" } do
				for offset = 1, 12 do
					local trial = Port.new()
					trial.seed("record:actor-a", kept)
					trial.seed("recent:actor-a", scene.values["recent:actor-a"])
					trial.seed("intent:record:actor-a", scene.values["intent:record:actor-a"])
					local unfenced = configure(trial.port, true)
					trial.failUpdate(offset, if mode == "lost" then "lost" else "dropped")
					local first = unfenced.commit(extra)
					trial.heal()
					if first.ok then
						break
					end
					points += 1
					expect(first.pending):toBe(true)
					local mended = unfenced.repair("record:actor-a")
					expect(mended.ok):toBe(true)
					expect(Result.unwrap(unfenced.pending("record:actor-a"))):toBeNil()
					if Result.unwrap(unfenced.lookup("badge:actor-a")) == nil then
						expect(mended.outcome):toBeNil()
						expect(field(trial.values["badge:actor-a"], "reserve")):toBeNil()
						assert(unfenced.commit({
							id = "tx-5",
							owner = "actor-a",
							recordKey = "record:actor-a",
							found = true,
							expected = kept,
							desired = kept,
							set = { { key = "badge:actor-a", value = "gold" } },
							clear = { "recent:actor-a" },
						}).ok)
					end
					expect(trial.values["record:actor-a"]):toEqual(kept)
					expect(Result.unwrap(unfenced.lookup("badge:actor-a"))):toEqual({
						owner = "actor-a",
						value = "gold",
					})
					expect(field(trial.values["badge:actor-a"], "reserve")):toBeNil()
					expect(field(trial.values["recent:actor-a"], "owner")):toBeNil()
				end
			end
			expect(points):toBe(12)
		end)

		it("leaves every record writable and no reservation after random commits, crashes and repairs", function()
			local owners = { "actor-a", "actor-b", "actor-c" }
			local names = { "ash", "birch", "cedar" }
			local committed, refused, stranded, unchanged, mended = 0, 0, 0, 0, 0
			for seed = 1, 60 do
				local state = seed * 7919
				local function random(limit: number): number
					state = (state * 1103515245 + 12345) % 2147483648
					return math.floor(state / 65536) % limit + 1
				end
				local scene = Port.new()
				local writes = configure(scene.port, true, 2)
				local serial = 0
				local function draft(owner: string): Draft
					serial += 1
					local key = "record:" .. owner
					local current = scene.values[key]
					local name = field(current, "name")
					local revision = field(current, "revision")
					local live = type(name) == "string" and type(revision) == "number"
					local kind = random(6)
					local target = names[random(#names)]
					local base: Draft = {
						id = "tx-" .. serial,
						owner = owner,
						recordKey = key,
						found = live,
						expected = if live then current else nil,
						desired = { name = target, revision = if type(revision) == "number" then revision + 1 else 1 },
						set = { { key = "name:" .. target, value = owner } },
						clear = if live and name ~= target then { "name:" .. tostring(name) } else nil,
					}
					if not live then
						return base
					end
					if kind == 1 then
						unchanged += 1
						base.desired = current
						base.set = {
							{ key = "name:" .. tostring(name), value = owner },
							{ key = "badge:" .. target, value = owner },
						}
						base.clear = nil
					elseif kind == 2 then
						unchanged += 1
						base.desired = current
						base.set = { { key = "badge:" .. target, value = owner } }
						base.clear = { "badge:" .. names[random(#names)] .. ":" .. owner }
					elseif kind == 3 then
						base.desired = nil
						base.set = nil
						base.clear = { "name:" .. tostring(name) }
					elseif kind == 4 then
						base.expected = { name = name, revision = 0 }
					end
					return base
				end
				for _ = 1, 40 do
					local owner = owners[random(#owners)]
					local action = random(10)
					if action == 1 then
						local repaired = writes.repair("record:" .. owner)
						if repaired.repaired then
							mended += 1
						end
					else
						if action <= 5 then
							scene.failUpdate(random(9), if random(2) == 1 then "dropped" else "lost")
						end
						local outcome = writes.commit(draft(owner))
						scene.heal()
						if outcome.ok then
							committed += 1
						elseif outcome.pending then
							stranded += 1
						else
							refused += 1
						end
					end
				end
				scene.heal()
				for _, owner in owners do
					local key = "record:" .. owner
					local repaired = writes.repair(key)
					expect(repaired.ok):toBe(true)
					expect(repaired.pending):toBe(false)
					expect(Result.unwrap(writes.pending(key))):toBeNil()
				end
				for key, value in scene.values do
					if field(value, "reserve") ~= nil then
						error(string.format("seed %d: %s keeps a reservation", seed, key))
					end
					local holder = field(value, "owner")
					if string.sub(key, 1, 5) == "name:" and type(holder) == "string" then
						if field(scene.values["record:" .. holder], "name") ~= string.sub(key, 6) then
							error(
								string.format(
									"seed %d: %s is held by %s whose record has another name",
									seed,
									key,
									holder
								)
							)
						end
					end
				end
				for _, owner in owners do
					local key = "record:" .. owner
					local current = scene.values[key]
					local name = field(current, "name")
					if type(name) == "string" then
						expect(field(scene.values["name:" .. name], "owner")):toBe(owner)
					end
					local revision = field(current, "revision")
					local live = type(name) == "string" and type(revision) == "number"
					local again = writes.commit({
						id = "final-" .. owner,
						owner = owner,
						recordKey = key,
						found = live,
						expected = if live then current else nil,
						desired = {
							name = if live then name else "none",
							revision = if type(revision) == "number" then revision + 1 else 1,
						},
					})
					if not again.ok then
						error(string.format("seed %d: %s cannot be written: %s", seed, key, again.reason))
					end
				end
			end
			expect(committed > 400):toBe(true)
			expect(refused > 100):toBe(true)
			expect(stranded > 100):toBe(true)
			expect(unchanged > 100):toBe(true)
			expect(mended > 10):toBe(true)
		end)

		it("clears a transaction stranded by an earlier format that recorded no progress", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			assert(writes.commit(renameFor("actor-b", "tx-1", 0, nil, "ash")).ok)
			local record = { name = "ash", revision = 4 }
			scene.seed("record:actor-a", record)
			scene.seed("intent:record:actor-a", {
				kind = "play.intent",
				version = 1,
				state = "pending",
				seq = 1,
				recent = {},
				id = "tx-old",
				digest = "0000000000000000",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = true,
				expected = record,
				desired = record,
				delete = false,
				set = { { key = "name:ash", value = "actor-a" } },
				clear = {},
			})
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBe("tx-old")
			local repaired = writes.repair("record:actor-a")
			expect(repaired.ok):toBe(true)
			expect(repaired.repaired):toBe(true)
			expect(repaired.outcome):toBe("rolled_back")
			expect(repaired.reason):toBe("index_taken")
			expect(repaired.pending):toBe(false)
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBeNil()
			expect(Result.unwrap(writes.lookup("name:ash"))):toEqual({ owner = "actor-b", value = "actor-b" })
			assert(writes.commit({
				id = "tx-2",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = true,
				expected = record,
				desired = { name = "birch", revision = 5 },
				set = { { key = "name:birch", value = "actor-a" } },
			}).ok)

			local landed = Port.new()
			local later = configure(landed.port, true)
			landed.seed("record:actor-a", { name = "cedar", revision = 2 })
			landed.seed("name:cedar", {
				kind = "play.index",
				version = 1,
				reserve = {
					intent = "tx-old",
					owner = "actor-a",
					record = "record:actor-a",
					seq = 3,
					value = "actor-a",
				},
			})
			landed.seed("intent:record:actor-a", {
				kind = "play.intent",
				version = 1,
				state = "pending",
				seq = 3,
				recent = {},
				id = "tx-old",
				digest = "0000000000000000",
				owner = "actor-a",
				recordKey = "record:actor-a",
				found = true,
				expected = { name = "ash", revision = 1 },
				desired = { name = "cedar", revision = 2 },
				delete = false,
				set = { { key = "name:cedar", value = "actor-a" } },
				clear = {},
			})
			local finished = later.repair("record:actor-a")
			expect(finished.ok):toBe(true)
			expect(finished.outcome):toBe("committed")
			expect(Result.unwrap(later.lookup("name:cedar"))):toEqual({ owner = "actor-a", value = "actor-a" })
			expect(field(landed.values["name:cedar"], "reserve")):toBeNil()
			expect(landed.values["record:actor-a"]):toEqual({ name = "cedar", revision = 2 })
		end)

		it("refuses malformed transactions and unreadable stores without writing", function()
			local scene = Port.new()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 1,
				maxIdBytes = 8,
				maxHistory = 1,
				unfenced = true,
			})
			local function refusal(transaction: IndexedWrite.Transaction): (string, string?)
				local outcome = writes.commit(transaction)
				assert(not outcome.ok)
				expect(outcome.pending):toBe(false)
				return outcome.reason, outcome.detail
			end
			local good: Draft =
				{ id = "tx-1", owner = "a", recordKey = "r", found = false, expected = nil, desired = { v = 1 } }
			local longId = table.clone(good)
			longId.id = "123456789"
			expect(refusal(longId)):toBe("transaction_invalid")
			local phantom = table.clone(good)
			phantom.found = true
			expect(refusal(phantom)):toBe("transaction_invalid")
			local unexpected = table.clone(good)
			unexpected.expected = { v = 0 }
			expect(refusal(unexpected)):toBe("transaction_invalid")
			local twice = table.clone(good)
			twice.set = { { key = "i", value = 1 } }
			twice.clear = { "i" }
			expect(refusal(twice)):toBe("transaction_invalid")
			local overRecord = table.clone(good)
			overRecord.set = { { key = "r", value = 1 } }
			expect(refusal(overRecord)):toBe("transaction_invalid")
			local many = table.clone(good)
			many.set = { { key = "i", value = 1 }, { key = "j", value = 1 } }
			expect(refusal(many)):toBe("indexes_exceeded")
			local sparse = table.clone(good)
			sparse.desired = { [10] = "x", [20] = "y" }
			local reason, detail = refusal(sparse)
			expect(reason):toBe("transaction_invalid")
			expect(detail):toBe("desired:table_invalid")
			local disguised = table.clone(good)
			disguised.desired = { kind = "play.deleted", version = 1, id = "x", seq = 1 }
			expect(refusal(disguised)):toBe("transaction_invalid")
			expect(scene.updates()):toBe(0)
			scene.failReads(function(_key: string): boolean
				return true
			end)
			expect(Result.reason(writes.lookup("i"))):toBe("read_failed")
			expect(Result.reason(writes.pending("r"))):toBe("read_failed")
			expect(Result.reason(writes.record("r"))):toBe("read_failed")
			local mended = writes.repair("r")
			expect(mended.ok):toBe(false)
			expect(mended.pending):toBe(true)
			for _, bad in { { -1, 8, 1 }, { 1, 0, 1 }, { 1, 8, 0 } } do
				expect(function()
					IndexedWrite.configure({
						store = scene.port,
						intentKey = intentKey,
						maxIndexes = bad[1],
						maxIdBytes = bad[2],
						maxHistory = bad[3],
					})
				end):toThrow()
			end
		end)

		it("commits through the budgeted store host when each transform runs twice", function()
			local now = 0
			local scene = Fixture.new(function()
				return now
			end, { rerun = true })
			local writes = configure(scene.store, true)
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			local renamed = writes.commit(rename("tx-2", 1, "ash", "birch"))
			assert(renamed.ok)
			expect(renamed.record):toEqual({ name = "birch", revision = 2 })
			expect(scene.values["name:birch"]):toEqual(index("actor-a", "actor-a", "record:actor-a", 2))
			expect(field(scene.values["name:ash"], "owner")):toBe(nil)
		end)

		it("leaves the supplied transaction untouched and returns a detached record", function()
			local scene = Port.new()
			local writes = configure(scene.port, true)
			local transaction = rename("tx-1", 0, nil, "ash")
			local snapshot = Codec.copyData(transaction)
			assert(snapshot.ok)
			local outcome = writes.commit(transaction)
			assert(outcome.ok)
			expect(transaction):toEqual(snapshot.value)
			expect(outcome.record == transaction.desired):toBe(false)
		end)
	end)
end
