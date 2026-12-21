--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("../../kernel/codec")
local Fixture = require("../../../tools/fixtures/persistence/store")
local IndexedWrite = require("./indexed-write")
local Result = require("../../kernel/result")
local Store = require("../../kernel/store")
local Verify = require("@verify/src/core")

type Fault = "none" | "dropped" | "lost"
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

local function memory()
	local values: { [string]: unknown } = {}
	local updates = 0
	local failAt = 0
	local mode: Fault = "none"
	local readsFail = false
	local port: Store.Port = {
		read = function(key: string): Result.Result<Store.Readback>
			if readsFail then
				return Result.fail("read_failed")
			end
			local copied = Codec.copyData(values[key])
			assert(copied.ok)
			return Result.ok(copied.value)
		end,
		update = function(key: string, transform: Store.Transform): Result.Result<Store.Readback>
			updates += 1
			local failing = updates == failAt
			if failing and mode == "dropped" then
				return Result.fail("store_failure")
			end
			local current = Codec.copyData(values[key])
			assert(current.ok)
			local nextValue = transform(current.value)
			if nextValue == nil then
				return Result.fail("callback_cancelled")
			end
			local stored = Codec.copyData(nextValue)
			assert(stored.ok)
			values[key] = stored.value
			if failing and mode == "lost" then
				return Result.fail("store_failure")
			end
			local readback = Codec.copyData(stored.value)
			assert(readback.ok)
			return Result.ok(readback.value)
		end,
	}
	return {
		port = port,
		values = values,
		updates = function(): number
			return updates
		end,
		failUpdate = function(offset: number, how: Fault)
			failAt, mode = updates + offset, how
		end,
		heal = function()
			failAt, mode, readsFail = 0, "none", false
		end,
		failReads = function()
			readsFail = true
		end,
	}
end

local function intentKey(recordKey: string): string
	return "intent:" .. recordKey
end

local function rename(id: string, revision: number, from: string?, to: string): IndexedWrite.Transaction
	return {
		id = id,
		owner = "actor-a",
		recordKey = "record:actor-a",
		found = from ~= nil,
		expected = if from ~= nil then { name = from, revision = revision } else nil,
		desired = { name = to, revision = revision + 1 },
		set = { { key = "name:" .. to, value = "actor-a" }, { key = "recent:actor-a", value = to } },
		clear = if from ~= nil then { "name:" .. from } else nil,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("persistence indexed write", function()
		it("writes a record with its index keys and proves the record by readback", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			local outcome = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(outcome.ok)
			expect(outcome.record):toEqual({ name = "ash", revision = 1 })
			expect(outcome.replayed):toBe(false)
			expect(outcome.repaired):toBe(false)
			expect(scene.values["name:ash"]):toEqual({ owner = "actor-a", value = "actor-a" })
			expect(scene.values["recent:actor-a"]):toEqual({ owner = "actor-a", value = "ash" })
			expect(Result.unwrap(writes.lookup("name:ash"))):toEqual({ owner = "actor-a", value = "actor-a" })
			expect(Result.unwrap(writes.pending("record:actor-a"))):toBe(nil)

			local renamed = writes.commit(rename("tx-2", 1, "ash", "birch"))
			assert(renamed.ok)
			expect(renamed.record):toEqual({ name = "birch", revision = 2 })
			expect(Result.unwrap(writes.lookup("name:ash"))):toBe(nil)
			expect(scene.values["name:ash"]):toEqual({ free = true })
			expect(Result.unwrap(writes.lookup("recent:actor-a"))):toEqual({ owner = "actor-a", value = "birch" })
		end)

		it("replays the latest transaction without writing the record or its indexes again", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			local before = scene.updates()
			local replay = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(replay.ok)
			expect(replay.replayed):toBe(true)
			expect(replay.record):toEqual({ name = "ash", revision = 1 })
			expect(scene.updates()):toBe(before + 1)
			local changed = rename("tx-1", 0, nil, "cedar")
			local conflict = writes.commit(changed)
			assert(not conflict.ok)
			expect(conflict.reason):toBe("transaction_conflict")
			expect(conflict.pending):toBe(false)
			expect(scene.values["name:cedar"]):toBe(nil)
		end)

		it("rolls back every reserved index when another owner holds one", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			local rival: IndexedWrite.Transaction = {
				id = "tx-9",
				owner = "actor-b",
				recordKey = "record:actor-b",
				found = false,
				expected = nil,
				desired = { name = "ash", revision = 1 },
				set = { { key = "recent:actor-b", value = "ash" }, { key = "name:ash", value = "actor-b" } },
			}
			local refused = writes.commit(rival)
			assert(not refused.ok)
			expect(refused.reason):toBe("index_taken")
			expect(refused.key):toBe("name:ash")
			expect(refused.pending):toBe(false)
			expect(scene.values["record:actor-b"]):toBe(nil)
			expect(Result.unwrap(writes.lookup("recent:actor-b"))):toBe(nil)
			expect(Result.unwrap(writes.lookup("name:ash"))):toEqual({ owner = "actor-a", value = "actor-a" })
			local again = writes.commit(rival)
			assert(not again.ok)
			expect(again.reason):toBe("index_taken")
			expect(again.pending):toBe(false)
		end)

		it("restores an owner's earlier index value when its record moved on", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			local stale = writes.commit(rename("tx-2", 5, "elm", "birch"))
			assert(not stale.ok)
			expect(stale.reason):toBe("expected_mismatch")
			expect(stale.pending):toBe(false)
			expect(scene.values["record:actor-a"]):toEqual({ name = "ash", revision = 1 })
			expect(Result.unwrap(writes.lookup("recent:actor-a"))):toEqual({ owner = "actor-a", value = "ash" })
			expect(Result.unwrap(writes.lookup("name:birch"))):toBe(nil)
		end)

		it(
			"recovers from a failure at every write point, lost or dropped, by replaying the same transaction",
			function()
				local clean = memory()
				local cleanWrites = IndexedWrite.configure({
					store = clean.port,
					intentKey = intentKey,
					maxIndexes = 4,
					maxIdBytes = 64,
				})
				assert(cleanWrites.commit(rename("tx-1", 0, nil, "ash")).ok)
				local base = clean.updates()
				assert(cleanWrites.commit(rename("tx-2", 1, "ash", "birch")).ok)
				local points = clean.updates() - base
				expect(points):toBe(8)
				local modes: { Fault } = { "dropped", "lost" }
				for _, mode in modes do
					for point = 1, points do
						local scene = memory()
						local writes = IndexedWrite.configure({
							store = scene.port,
							intentKey = intentKey,
							maxIndexes = 4,
							maxIdBytes = 64,
						})
						assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
						scene.failUpdate(point, mode)
						local broken = writes.commit(rename("tx-2", 1, "ash", "birch"))
						local label = mode .. ":" .. tostring(point)
						if broken.ok then
							error("expected a failure at " .. label)
						end
						expect(broken.pending):toBe(true)
						local visible = Result.unwrap(writes.lookup("name:ash"))
						local record = scene.values["record:actor-a"]
						if Codec.equalData(record, { name = "ash", revision = 1 }) then
							expect(visible):toEqual({ owner = "actor-a", value = "actor-a" })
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
			local modes: { Fault } = { "dropped", "lost" }
			for _, mode in modes do
				for point = 2, 7 do
					local scene = memory()
					local first = IndexedWrite.configure({
						store = scene.port,
						intentKey = intentKey,
						maxIndexes = 4,
						maxIdBytes = 64,
					})
					assert(first.commit(rename("tx-1", 0, nil, "ash")).ok)
					scene.failUpdate(point, mode)
					assert(not first.commit(rename("tx-2", 1, "ash", "birch")).ok)
					scene.heal()
					local second = IndexedWrite.configure({
						store = scene.port,
						intentKey = intentKey,
						maxIndexes = 4,
						maxIdBytes = 64,
					})
					expect(Result.unwrap(second.pending("record:actor-a"))):toBe("tx-2")
					local mended = second.repair("record:actor-a")
					expect(mended.ok):toBe(true)
					expect(mended.repaired):toBe(true)
					expect(mended.outcome):toBe("committed")
					expect(scene.values["record:actor-a"]):toEqual({ name = "birch", revision = 2 })
					expect(Result.unwrap(second.lookup("name:birch"))):toEqual({ owner = "actor-a", value = "actor-a" })
					expect(Result.unwrap(second.lookup("name:ash"))):toBe(nil)
					expect(second.repair("record:actor-a").repaired):toBe(false)
					local following = second.commit(rename("tx-3", 2, "birch", "cedar"))
					assert(following.ok)
					expect(following.record):toEqual({ name = "cedar", revision = 3 })
				end
			end
		end)

		it("repairs a foreign pending transaction inside the next commit", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			scene.failUpdate(4, "dropped")
			assert(not writes.commit(rename("tx-2", 1, "ash", "birch")).ok)
			scene.heal()
			local following = writes.commit(rename("tx-3", 2, "birch", "cedar"))
			assert(following.ok)
			expect(following.repaired):toBe(true)
			expect(following.record):toEqual({ name = "cedar", revision = 3 })
			expect(Result.unwrap(writes.lookup("name:birch"))):toBe(nil)
			expect(Result.unwrap(writes.lookup("name:cedar"))):toEqual({ owner = "actor-a", value = "actor-a" })
		end)

		it("hides an uncommitted index value until its record commits", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			scene.failUpdate(4, "dropped")
			assert(not writes.commit(rename("tx-2", 1, "ash", "birch")).ok)
			scene.heal()
			expect(Result.unwrap(writes.lookup("name:birch"))):toBe(nil)
			expect(Result.unwrap(writes.lookup("recent:actor-a"))):toEqual({ owner = "actor-a", value = "ash" })
			local rival: IndexedWrite.Transaction = {
				id = "tx-9",
				owner = "actor-b",
				recordKey = "record:actor-b",
				found = false,
				expected = nil,
				desired = { name = "birch", revision = 1 },
				set = { { key = "name:birch", value = "actor-b" } },
			}
			local refused = writes.commit(rival)
			assert(not refused.ok)
			expect(refused.reason):toBe("index_taken")
		end)

		it("stops before the next write when the fence is lost and resumes when it returns", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			local allowed = 3
			local function fence(): boolean
				allowed -= 1
				return allowed >= 0
			end
			local stopped = writes.commit(rename("tx-1", 0, nil, "ash"), fence)
			assert(not stopped.ok)
			expect(stopped.reason):toBe("fence_lost")
			expect(stopped.pending):toBe(true)
			expect(scene.updates()):toBe(3)
			expect(scene.values["record:actor-a"]):toBe(nil)
			local resumed = writes.commit(rename("tx-1", 0, nil, "ash"))
			assert(resumed.ok)
			expect(resumed.replayed):toBe(true)
		end)

		it("refuses malformed transactions and unreadable stores without writing", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 1,
				maxIdBytes = 8,
			})
			local function refusal(transaction: IndexedWrite.Transaction): string
				local outcome = writes.commit(transaction)
				assert(not outcome.ok)
				expect(outcome.pending):toBe(false)
				return outcome.reason
			end
			local good: Draft =
				{ id = "tx-1", owner = "a", recordKey = "r", found = false, expected = nil, desired = { v = 1 } }
			local longId = table.clone(good)
			longId.id = "123456789"
			expect(refusal(longId)):toBe("transaction_invalid")
			local noValue = table.clone(good)
			noValue.desired = nil
			expect(refusal(noValue)):toBe("transaction_invalid")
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
			expect(scene.updates()):toBe(0)
			scene.failReads()
			expect(Result.reason(writes.lookup("i"))):toBe("read_failed")
			expect(Result.reason(writes.pending("r"))):toBe("read_failed")
			local mended = writes.repair("r")
			expect(mended.ok):toBe(false)
			expect(mended.pending):toBe(true)
			expect(function()
				IndexedWrite.configure({ store = scene.port, intentKey = intentKey, maxIndexes = -1, maxIdBytes = 8 })
			end):toThrow("invalid index limit")
		end)

		it("commits through the budgeted store host when each transform runs twice", function()
			local now = 0
			local scene = Fixture.new(function()
				return now
			end, { rerun = true })
			local writes = IndexedWrite.configure({
				store = scene.store,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			assert(writes.commit(rename("tx-1", 0, nil, "ash")).ok)
			local renamed = writes.commit(rename("tx-2", 1, "ash", "birch"))
			assert(renamed.ok)
			expect(renamed.record):toEqual({ name = "birch", revision = 2 })
			expect(scene.values["name:birch"]):toEqual({ owner = "actor-a", value = "actor-a" })
			expect(scene.values["name:ash"]):toEqual({ free = true })
		end)

		it("leaves the supplied transaction untouched", function()
			local scene = memory()
			local writes = IndexedWrite.configure({
				store = scene.port,
				intentKey = intentKey,
				maxIndexes = 4,
				maxIdBytes = 64,
			})
			local transaction = rename("tx-1", 0, nil, "ash")
			local snapshot = Codec.copyData(transaction)
			assert(snapshot.ok)
			assert(writes.commit(transaction).ok)
			expect(transaction):toEqual(snapshot.value)
		end)
	end)
end
