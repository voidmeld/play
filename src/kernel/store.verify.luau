--!strict

local Backend = require("../core/persistence/store-host")
local Bdd = require("@verify/src/bdd")
local Codec = require("./codec")
local Native = require("../roblox/persistence/store")
local Result = require("./result")
local Scene = require("../../tools/fixtures/persistence/store")
local Store = require("./store")
local Value = require("./value")
local Verify = require("@verify/src/core")

type Record = { revision: number, payload: string }
local function copy(value: unknown): (Record?, string?)
	local fields = Value.record(value, { revision = true, payload = true }, true)
	if fields == nil or type(fields.payload) ~= "string" then
		return nil, "record_invalid"
	end
	local revision = Value.whole(fields.revision, 0, 100)
	if revision == nil then
		return nil, "record_invalid"
	end
	return { revision = revision, payload = fields.payload }, nil
end
local codec: Store.Codec<Record> = {
	copy = copy,
	equal = function(left: Record, right: Record): boolean
		return left.revision == right.revision and left.payload == right.payload
	end,
}
local function clock(): number
	return 0
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("atomic store port", function()
		it("confirms exact absence and refuses divergent or unavailable replay readback", function()
			local scene = Scene.new(clock)
			expect(Store.confirm(scene.store, "record", Result.ok(nil)).ok):toBe(true)
			local expected = Codec.copyData({ revision = 1, payload = "one" })
			scene.seed("record", { revision = 1, payload = "two" })
			expect(Result.reason(Store.confirm(scene.store, "record", expected))):toBe("readback_mismatch")
			scene.seed("record", { revision = 1, payload = "one" })
			expect(Store.confirm(scene.store, "record", expected).ok):toBe(true)
			local unreadable: Store.Reader = {
				read = function(): Result.Result<unknown>
					return Result.fail("offline")
				end,
			}
			expect(Result.reason(Store.confirm(unreadable, "record", expected))):toBe("offline")
			expect(Result.reason(Store.confirm(unreadable, "record", Result.fail("value_invalid")))):toBe(
				"value_invalid"
			)
			expect(scene.writes()):toBe(2)
		end)
		it("refuses malformed backend envelopes at both boundaries", function()
			local function malformed(): Backend.Outcome
				local outcome: Backend.Outcome = { ok = true, value = "untrusted" }
				return setmetatable(outcome, {})
			end
			local store = Native.new({
				getUncachedOutcome = malformed,
				updateOutcome = malformed,
			})
			expect(Result.reason(store.read("record"))):toBe("read_failed")
			expect(Result.reason(store.update("record", function(): unknown
				return nil
			end))):toBe("store_failure")
		end)
		it("distinguishes missing reads and compares the complete expected record", function()
			local scene = Scene.new(clock)
			expect(Result.unwrap(scene.store.read("record"))):toBeNil()
			local expected: Record = { revision = 0, payload = "one" }
			local desired: Record = { revision = 1, payload = "two" }
			scene.seed("record", { revision = 0, payload = "foreign" })
			local refused = scene.store.update("record", Store.compareAndSwap(true, expected, desired, codec))
			expect(Result.reason(refused)):toBe("callback_cancelled")
			expect(scene.writes()):toBe(1)
			scene.seed("record", expected)
			local saved =
				Result.unwrap(scene.store.update("record", Store.compareAndSwap(true, expected, desired, codec)))
			expect(Result.unwrap(Store.committed(saved, desired, codec))):toEqual(desired)
		end)
		it("never commits an earlier callback after the final comparison refuses", function()
			local scene = Scene.new(clock, { rerun = true })
			local empty: Record = { revision = 0, payload = "empty" }
			local desired: Record = { revision = 1, payload = "next" }
			local result = scene.store.update("record", Store.compareAndSwap(false, empty, desired, codec))
			expect(Result.reason(result)):toBe("callback_cancelled")
			expect(scene.writes()):toBe(0)
			expect(scene.updates()):toBe(1)
			expect(Result.unwrap(scene.store.read("record"))):toBeNil()
		end)
		it("retains uncertainty after a committed write until a successful readback", function()
			local offline = true
			local scene = Scene.new(clock, {
				fault = function(): string?
					return if offline then "offline" else nil
				end,
			})
			local desired: Record = { revision = 1, payload = "saved" }
			local result = scene.store.update("record", function(): unknown
				return desired
			end)
			expect(Result.reason(result)):toBe("offline")
			expect(scene.writes()):toBe(1)
			offline = false
			local read = Result.unwrap(scene.store.read("record"))
			expect(Result.unwrap(Store.committed(read, desired, codec))):toEqual(desired)
		end)
		it("returns the committed readback of a transaction or the reason its change refused", function()
			local now = 5
			local scene = Scene.new(clock)
			local transact = Store.transactor(scene.store, function(): number
				return now
			end)
			local seen: { number } = {}
			local function increment(current: unknown, at: number): (unknown, string?)
				table.insert(seen, at)
				local prior = copy(current)
				if current ~= nil and prior == nil then
					return nil, "record_invalid"
				end
				return { revision = if prior == nil then 0 else prior.revision + 1, payload = "p" }, nil
			end
			expect(Result.unwrap(transact("record", increment))):toEqual({ revision = 0, payload = "p" })
			now = 7
			expect(Result.unwrap(transact("record", increment))):toEqual({ revision = 1, payload = "p" })
			expect(seen):toEqual({ 5, 7 })
			scene.seed("record", "corrupt")
			expect(Result.reason(transact("record", increment))):toBe("record_invalid")
			expect(scene.values.record):toBe("corrupt")
			scene.seed("record", { revision = 1, payload = "p" })
			local writes = scene.writes()
			for _, at in { 6, math.huge } do
				now = at
				expect(Result.reason(transact("record", increment))):toBe("clock_invalid")
			end
			expect(scene.writes()):toBe(writes)
		end)
		it("holds time still through a clock step back within its tolerance and refuses a larger one", function()
			local now = 100
			local scene = Scene.new(clock)
			local transact = Store.transactor(scene.store, function(): number
				return now
			end, 2)
			local seen: { number } = {}
			local function stamp(_current: unknown, at: number): (unknown, string?)
				table.insert(seen, at)
				return { revision = #seen, payload = "p" }, nil
			end
			assert(transact("record", stamp).ok)
			now = 98
			assert(transact("record", stamp).ok)
			now = 99
			assert(transact("record", stamp).ok)
			now = 97
			expect(Result.reason(transact("record", stamp))):toBe("clock_invalid")
			now = 101
			assert(transact("record", stamp).ok)
			expect(seen):toEqual({ 100, 100, 100, 101 })
			expect(function()
				Store.transactor(scene.store, nil, -1)
			end):toThrow("invalid clock tolerance")
		end)
		it("prefers the final change refusal, passes backend reasons and refuses divergent readback", function()
			local attempts = 0
			local scene = Scene.new(clock, { rerun = true })
			local transact = Store.transactor(scene.store)
			local refusedOnRetry = transact("record", function(): (unknown, string?)
				attempts += 1
				if attempts == 2 then
					return { revision = 9, payload = "ignored" }, "lease_held"
				end
				return { revision = 1, payload = "first" }, nil
			end)
			expect(Result.reason(refusedOnRetry)):toBe("lease_held")
			expect(scene.writes()):toBe(0)
			local offline = Scene.new(clock, {
				fault = function(): string?
					return "offline"
				end,
			})
			local function write(): (unknown, string?)
				return { revision = 1, payload = "saved" }, nil
			end
			expect(Result.reason(Store.transactor(offline.store)("record", write))):toBe("offline")
			local throwing: Store.Writer = {
				update = function(): Result.Result<unknown>
					error("unavailable")
				end,
			}
			expect(Result.reason(Store.transactor(throwing)("record", write))):toBe("store_failed")
			local divergent: Store.Writer = {
				update = function(): Result.Result<unknown>
					return Result.ok({ revision = 2, payload = "saved" })
				end,
			}
			expect(Result.reason(Store.transactor(divergent)("record", write))):toBe("readback_mismatch")
			local calls = 0
			local diverging: Store.Writer = {
				update = function(_key: string, transform: Store.Transform): Result.Result<unknown>
					calls += 1
					local intended = transform(nil)
					expect(intended):toEqual({ revision = 1, payload = "saved" })
					return Result.ok({ revision = 1, payload = "other" })
				end,
			}
			expect(Result.reason(Store.transactor(diverging)("record", write))):toBe("readback_mismatch")
			expect(calls):toBe(1)
			local silent: Store.Writer = {
				update = function(_key: string, _transform: Store.Transform): Result.Result<unknown>
					return Result.ok({ revision = 1, payload = "saved" })
				end,
			}
			expect(Result.reason(Store.transactor(silent)("record", write))):toBe("readback_mismatch")
			local writeOnly = Native.new({
				updateOutcome = function(_key: string, transform: Store.Transform): Backend.Outcome
					return { ok = true, value = transform(nil) }
				end,
			})
			expect(Result.reason(writeOnly.read("record"))):toBe("read_unavailable")
			expect(Result.unwrap(Store.transactor(writeOnly)("record", write))):toEqual({
				revision = 1,
				payload = "saved",
			})
		end)
		it("rejects valid divergent readback and detaches successful values from storage", function()
			local scene = Scene.new(clock)
			local desired: Record = { revision = 1, payload = "saved" }
			scene.seed("record", desired)
			local raw = Result.unwrap(scene.store.read("record"))
			assert(type(raw) == "table")
			table.clear(raw)
			expect(Result.unwrap(scene.store.read("record"))):toEqual(desired)
			local mismatch = Store.committed({ revision = 1, payload = "different" }, desired, codec)
			expect(Result.reason(mismatch)):toBe("readback_conflict")
		end)
	end)
end
