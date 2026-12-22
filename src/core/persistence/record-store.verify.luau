--!strict

local Bdd = require("@verify/src/bdd")
local RecordStore = require("./record-store")
local Result = require("../../kernel/result")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type Record = { partitionId: string, subjectId: string, revision: number, payload: string }
type Faults = { read: string?, update: string?, forge: ((unknown) -> unknown)? }
type Memory = {
	store: RecordStore.Store,
	values: { [string]: unknown },
	faults: Faults,
	reads: { string },
	updates: { string },
}

local FIELDS: { [string]: boolean } = { partitionId = true, subjectId = true, revision = true, payload = true }
local MAX_REVISION = 5

local function copy(value: unknown): (Record?, string?)
	local fields = Value.record(value, FIELDS, true)
	if fields == nil then
		return nil, "record_invalid"
	end
	local partitionId = Value.opaque(fields.partitionId, 16)
	local subjectId = Value.opaque(fields.subjectId, 16)
	local revision = Value.whole(fields.revision, 0, MAX_REVISION)
	local payload = fields.payload
	if partitionId == nil or subjectId == nil or revision == nil or type(payload) ~= "string" then
		return nil, "record_invalid"
	end
	return { partitionId = partitionId, subjectId = subjectId, revision = revision, payload = payload }, nil
end

local function equal(left: Record, right: Record): boolean
	return left.partitionId == right.partitionId
		and left.subjectId == right.subjectId
		and left.revision == right.revision
		and left.payload == right.payload
end

local function empty(partitionId: string, subjectId: string): (Record?, string?)
	if partitionId == "closed" then
		return nil, "partition_closed"
	end
	if partitionId == "shifted" then
		return { partitionId = "hall", subjectId = subjectId, revision = 0, payload = "" }, nil
	end
	return { partitionId = partitionId, subjectId = subjectId, revision = 0, payload = "" },
		if partitionId == "fresh" then "created" else nil
end

local function view(record: Record): RecordStore.View
	return { partitionId = record.partitionId, subjectId = record.subjectId, revision = record.revision }
end

local function withRevision(record: Record, revision: number): Record
	return {
		partitionId = record.partitionId,
		subjectId = record.subjectId,
		revision = revision,
		payload = record.payload,
	}
end

local function config(maxRevision: number?): RecordStore.Config<Record>
	return {
		codec = { copy = copy, equal = equal },
		empty = empty,
		view = view,
		withRevision = withRevision,
		maxRevision = maxRevision or MAX_REVISION,
	}
end

local function keyFor(partitionId: string, subjectId: string): string
	return partitionId .. "/" .. subjectId
end

local function record(revision: number, payload: string, subjectId: string?, partitionId: string?): Record
	return {
		partitionId = partitionId or "hall",
		subjectId = subjectId or "actor-a",
		revision = revision,
		payload = payload,
	}
end

local function memory(initial: { [string]: unknown }?): Memory
	local values: { [string]: unknown } = initial or {}
	local faults: Faults = {}
	local reads: { string } = {}
	local updates: { string } = {}
	local store: RecordStore.Store = {
		read = function(key: string): RecordStore.StoreOutcome
			table.insert(reads, key)
			if faults.read ~= nil then
				return Result.fail(faults.read)
			end
			return Result.ok(values[key])
		end,
		update = function(key: string, transform: (unknown) -> unknown): RecordStore.StoreOutcome
			table.insert(updates, key)
			if faults.update ~= nil then
				return Result.fail(faults.update)
			end
			local nextValue = transform(values[key])
			if nextValue == nil then
				return Result.fail("callback_cancelled")
			end
			values[key] = nextValue
			return Result.ok(if faults.forge ~= nil then faults.forge(nextValue) else nextValue)
		end,
	}
	return { store = store, values = values, faults = faults, reads = reads, updates = updates }
end

local function snapshot(found: boolean, value: Record): { ok: boolean, found: boolean, value: Record }
	return { ok = true, found = found, value = value }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("persistence record store", function()
		local records = RecordStore.configure(config())

		it("reads a stored record as a detached copy under the supplied key", function()
			local stored = record(2, "kept")
			local scene = memory({ ["hall/actor-a"] = stored })
			local outcome = records.read(scene.store, keyFor, "hall", "actor-a")
			assert(outcome.ok)
			expect(outcome.found):toBe(true)
			expect(outcome.reason):toBeNil()
			expect(outcome.value):toEqual(record(2, "kept"))
			expect(outcome.value == stored):toBe(false)
			outcome.value.payload = "changed"
			expect(stored):toEqual(record(2, "kept"))
			expect(scene.reads):toEqual({ "hall/actor-a" })
			expect(#scene.updates):toBe(0)
		end)
		it("reads an absent record as the configured empty value without writing", function()
			local scene = memory()
			local outcome = records.read(scene.store, keyFor, "hall", "actor-a")
			assert(outcome.ok)
			expect(outcome.found):toBe(false)
			expect(outcome.value):toEqual(record(0, ""))
			expect(next(scene.values)):toBeNil()
			local created = records.read(scene.store, keyFor, "fresh", "actor-a")
			expect(created.ok):toBe(true)
			expect(created.reason):toBe("created")
			expect(created.found):toBe(false)
		end)
		it("keeps the refusal of the empty factory and of the codec with what was found", function()
			local scene = memory({ ["hall/actor-a"] = { revision = 1 } })
			local closed = records.read(scene.store, keyFor, "closed", "actor-a")
			expect(closed.ok):toBe(false)
			expect(closed.value):toBeNil()
			expect(closed.reason):toBe("partition_closed")
			expect(closed.found):toBe(false)
			local corrupt = records.read(scene.store, keyFor, "hall", "actor-a")
			expect(corrupt.ok):toBe(false)
			expect(corrupt.reason):toBe("record_invalid")
			expect(corrupt.found):toBe(true)
		end)
		it("refuses a record that belongs to another partition or subject", function()
			local scene = memory({
				["hall/actor-a"] = record(1, "foreign", "actor-b"),
				["hall/actor-c"] = record(1, "foreign", "actor-c", "yard"),
			})
			for _, subjectId in { "actor-a", "actor-c" } do
				local outcome = records.read(scene.store, keyFor, "hall", subjectId)
				expect(outcome.ok):toBe(false)
				expect(outcome.reason):toBe("identity_mismatch")
				expect(outcome.found):toBe(true)
			end
			local shifted = records.read(scene.store, keyFor, "shifted", "actor-a")
			expect(shifted.reason):toBe("identity_mismatch")
			expect(shifted.found):toBe(false)
		end)
		it("passes each store read refusal through without a found flag", function()
			local scene = memory({ ["hall/actor-a"] = record(1, "kept") })
			for _, reason in { "offline", "read_unavailable", "read_failed" } do
				scene.faults.read = reason
				local outcome = records.read(scene.store, keyFor, "hall", "actor-a")
				expect(outcome.ok):toBe(false)
				expect(outcome.value):toBeNil()
				expect(outcome.reason):toBe(reason)
				expect(outcome.found):toBeNil()
			end
		end)
		it("creates an absent record at revision one from its empty read", function()
			local scene = memory()
			local base = records.read(scene.store, keyFor, "hall", "actor-a")
			assert(base.ok)
			local desired = record(0, "first")
			local outcome = records.update(scene.store, keyFor, base, desired)
			assert(outcome.ok)
			expect(outcome.value):toEqual(record(1, "first"))
			expect(scene.values["hall/actor-a"]):toEqual(record(1, "first"))
			expect(scene.updates):toEqual({ "hall/actor-a" })
			expect(desired):toEqual(record(0, "first"))
			expect(base.value):toEqual(record(0, ""))
		end)
		it("increments the revision by one per update and never mutates its inputs", function()
			local scene = memory({ ["hall/actor-a"] = record(2, "old") })
			local base = snapshot(true, record(2, "old"))
			local desired = record(2, "new")
			local outcome = records.update(scene.store, keyFor, base, desired)
			assert(outcome.ok)
			expect(outcome.value.revision):toBe(3)
			expect(outcome.value.payload):toBe("new")
			expect(outcome.found):toBeNil()
			expect(base):toEqual(snapshot(true, record(2, "old")))
			expect(desired):toEqual(record(2, "new"))
			outcome.value.payload = "changed"
			expect(scene.values["hall/actor-a"]):toEqual(record(3, "new"))
			local chained = records.update(scene.store, keyFor, records.read(scene.store, keyFor, "hall", "actor-a"), {
				partitionId = "hall",
				subjectId = "actor-a",
				revision = 3,
				payload = "third",
			})
			assert(chained.ok)
			expect(chained.value.revision):toBe(4)
		end)
		it("refuses a desired record the codec rejects before touching the store", function()
			local scene = memory({ ["hall/actor-a"] = record(1, "old") })
			local base = snapshot(true, record(1, "old"))
			local rejected: { unknown } =
				{ false, "record", { revision = 1 }, setmetatable(record(1, "new"), {}), record(1.5, "new") }
			for _, desired in rejected do
				local outcome = records.update(scene.store, keyFor, base, desired)
				expect(outcome.ok):toBe(false)
				expect(outcome.reason):toBe("record_invalid")
			end
			expect(records.update(scene.store, keyFor, base, nil).reason):toBe("record_invalid")
			expect(#scene.updates):toBe(0)
			expect(#scene.reads):toBe(0)
		end)
		it("allows the last revision below the limit and refuses the limit itself", function()
			local scene = memory({ ["hall/actor-a"] = record(4, "old") })
			local last = records.update(scene.store, keyFor, snapshot(true, record(4, "old")), record(4, "last"))
			assert(last.ok)
			expect(last.value.revision):toBe(MAX_REVISION)
			local refused =
				records.update(scene.store, keyFor, snapshot(true, record(5, "last")), record(MAX_REVISION, "over"))
			expect(refused.ok):toBe(false)
			expect(refused.reason):toBe("revision_max")
			expect(scene.values["hall/actor-a"]):toEqual(record(5, "last"))
			expect(#scene.updates):toBe(1)
			local narrow = RecordStore.configure(config(1))
			local empty = memory()
			local only = narrow.update(empty.store, keyFor, snapshot(false, record(0, "")), record(0, "only"))
			assert(only.ok)
			expect(only.value.revision):toBe(1)
			expect(narrow.update(empty.store, keyFor, snapshot(true, record(1, "only")), record(1, "more")).reason):toBe(
				"revision_max"
			)
		end)
		it("refuses a snapshot that is not an accepted read of a valid record", function()
			local scene = memory({ ["hall/actor-a"] = record(1, "old") })
			local desired = record(1, "new")
			local refusedRead = records.read(scene.store, keyFor, "closed", "actor-a")
			local snapshots: { unknown } = {
				false,
				"snapshot",
				{},
				refusedRead,
				{ ok = false, found = true, value = record(1, "old") },
				{ ok = true, value = record(1, "old") },
				{ ok = true, found = "yes", value = record(1, "old") },
				{ ok = true, found = true },
				{ ok = true, found = true, value = { revision = 1 } },
			}
			for _, base in snapshots do
				local outcome = records.update(scene.store, keyFor, base, desired)
				expect(outcome.ok):toBe(false)
				expect(outcome.reason):toBe("snapshot_invalid")
			end
			expect(records.update(scene.store, keyFor, nil, desired).reason):toBe("snapshot_invalid")
			expect(#scene.updates):toBe(0)
			expect(scene.values["hall/actor-a"]):toEqual(record(1, "old"))
		end)
		it("refuses a desired record that does not continue the snapshot", function()
			local scene = memory({ ["hall/actor-a"] = record(1, "old") })
			local base = snapshot(true, record(1, "old"))
			for _, desired in
				{
					record(1, "new", "actor-b"),
					record(1, "new", "actor-a", "yard"),
					record(2, "new"),
					record(0, "new"),
				}
			do
				local outcome = records.update(scene.store, keyFor, base, desired)
				expect(outcome.ok):toBe(false)
				expect(outcome.reason):toBe("expected_mismatch")
			end
			local absent = records.update(scene.store, keyFor, snapshot(false, record(1, "old")), record(1, "new"))
			expect(absent.reason):toBe("expected_mismatch")
			expect(#scene.updates):toBe(0)
		end)
		it("reports a compare-and-swap conflict when the stored record moved on", function()
			local scene = memory({ ["hall/actor-a"] = record(2, "newer") })
			local stale = records.update(scene.store, keyFor, snapshot(true, record(1, "old")), record(1, "mine"))
			expect(stale.ok):toBe(false)
			expect(stale.reason):toBe("readback_conflict")
			local samePayload =
				records.update(scene.store, keyFor, snapshot(true, record(2, "other")), record(2, "mine"))
			expect(samePayload.reason):toBe("readback_conflict")
			local raced = records.update(scene.store, keyFor, snapshot(false, record(0, "")), record(0, "mine"))
			expect(raced.reason):toBe("readback_conflict")
			local vanished = memory()
			expect(records.update(vanished.store, keyFor, snapshot(true, record(1, "old")), record(1, "mine")).reason):toBe(
				"readback_conflict"
			)
			expect(scene.values["hall/actor-a"]):toEqual(record(2, "newer"))
			expect(next(vanished.values)):toBeNil()
		end)
		it("maps a cancelled callback to a conflict and passes other store refusals through", function()
			local scene = memory({ ["hall/actor-a"] = record(1, "old") })
			local base, desired = snapshot(true, record(1, "old")), record(1, "new")
			scene.faults.update = "callback_cancelled"
			expect(records.update(scene.store, keyFor, base, desired).reason):toBe("readback_conflict")
			for _, reason in { "offline", "store_failure", "retry_exhausted" } do
				scene.faults.update = reason
				local outcome = records.update(scene.store, keyFor, base, desired)
				expect(outcome.ok):toBe(false)
				expect(outcome.value):toBeNil()
				expect(outcome.reason):toBe(reason)
			end
			expect(scene.values["hall/actor-a"]):toEqual(record(1, "old"))
			scene.faults.update = nil
			expect(records.update(scene.store, keyFor, base, desired).ok):toBe(true)
		end)
		it("refuses a committed readback that differs from the written record", function()
			local forgeries: { (unknown) -> unknown } = {
				function(): unknown
					return record(2, "forged")
				end,
				function(): unknown
					return record(3, "new")
				end,
				function(): unknown
					return { revision = 2 }
				end,
				function(): unknown
					return nil
				end,
			}
			for _, forge in forgeries do
				local scene = memory({ ["hall/actor-a"] = record(1, "old") })
				scene.faults.forge = forge
				local outcome = records.update(scene.store, keyFor, snapshot(true, record(1, "old")), record(1, "new"))
				expect(outcome.ok):toBe(false)
				expect(outcome.reason):toBe("readback_conflict")
				expect(scene.values["hall/actor-a"]):toEqual(record(2, "new"))
			end
		end)
		it("validates the revision limit and detaches from the supplied configuration", function()
			for _, limit in { 0, -1, 1.5, math.huge, 9007199254740992 } do
				expect(function()
					RecordStore.configure(config(limit))
				end):toThrowMatching("invalid record revision limit")
			end
			expect(RecordStore.configure(config(9007199254740991)) ~= nil):toBe(true)
			local supplied = config(2)
			local codec = supplied.codec
			local bounded = RecordStore.configure(supplied)
			expect(table.isfrozen(bounded)):toBe(true)
			expect(table.isfrozen(RecordStore)):toBe(true)
			expect(table.isfrozen(supplied)):toBe(false)
			expect(table.isfrozen(codec)):toBe(false)
			expect(supplied.codec):toBe(codec)
			local scene = memory({ ["hall/actor-a"] = record(2, "old") })
			expect(bounded.update(scene.store, keyFor, snapshot(true, record(2, "old")), record(2, "new")).reason):toBe(
				"revision_max"
			)
		end)
	end)

	it("returns a frozen record store", function()
		expect(table.isfrozen(RecordStore.configure(config()))):toBe(true)
	end)
end
