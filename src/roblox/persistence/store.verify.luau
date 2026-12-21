--!strict

local Bdd = require("@verify/src/bdd")
local Host = require("../../core/persistence/store-host")
local Kernel = require("../../kernel/store")
local Result = require("../../kernel/result")
local Store = require("./store")
local Verify = require("@verify/src/core")

local function keep(current: unknown): unknown
	return current
end

local function fixed(outcome: Host.Outcome): (...unknown) -> Host.Outcome
	return function(...: unknown): Host.Outcome
		return outcome
	end
end

local function unreachable(): Host.Outcome
	error("unexpected host call")
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("persistence store port", function()
		it("passes successful host reads through with the same key and value", function()
			local stored = { revision = 3 }
			local keys: { string } = {}
			local store = Store.new({
				getUncachedOutcome = function(key: string): Host.Outcome
					table.insert(keys, key)
					return { ok = true, value = stored }
				end,
				updateOutcome = unreachable,
			})
			local read = store.read("record/a")
			expect(read.ok):toBe(true)
			expect(Result.unwrap(read)):toBe(stored)
			expect(keys):toEqual({ "record/a" })
			expect(stored):toEqual({ revision = 3 })
		end)
		it("reports an absent record as a successful empty read", function()
			local store = Store.new({
				getUncachedOutcome = fixed({ ok = true, value = nil }),
				updateOutcome = unreachable,
			})
			local read = store.read("record/a")
			expect(read.ok):toBe(true)
			expect(Result.unwrap(read)):toBeNil()
		end)
		it("refuses reads when the host has no uncached read", function()
			local updates = 0
			local store = Store.new({
				updateOutcome = function(_key: string, _transform: Kernel.Transform): Host.Outcome
					updates += 1
					return { ok = true, value = nil }
				end,
			})
			expect(Result.reason(store.read("record/a"))):toBe("read_unavailable")
			expect(updates):toBe(0)
		end)
		it("hands the key and transform to the host update and returns its committed value", function()
			local values: { [string]: unknown } = { ["record/a"] = 1 }
			local seen: { string } = {}
			local store = Store.new({
				getUncachedOutcome = unreachable,
				updateOutcome = function(key: string, transform: Kernel.Transform): Host.Outcome
					table.insert(seen, key)
					values[key] = transform(values[key])
					return { ok = true, value = values[key] }
				end,
			})
			local updated = store.update("record/a", function(current: unknown): unknown
				return if type(current) == "number" then current + 1 else nil
			end)
			expect(Result.unwrap(updated)):toBe(2)
			expect(values["record/a"]):toBe(2)
			expect(seen):toEqual({ "record/a" })
		end)
		it("keeps a bounded host reason on refused reads and updates", function()
			local store = Store.new({
				getUncachedOutcome = fixed({ ok = false, value = nil, reason = "throttled" }),
				updateOutcome = fixed({ ok = false, value = nil, reason = "callback_cancelled" }),
			})
			expect(Result.reason(store.read("record/a"))):toBe("throttled")
			expect(Result.reason(store.update("record/a", keep))):toBe("callback_cancelled")
		end)
		it("bounds the host reason at 128 bytes and falls back beyond it", function()
			local longest = string.rep("r", 128)
			local accepted = Store.new({
				getUncachedOutcome = fixed({ ok = false, value = nil, reason = longest }),
				updateOutcome = fixed({ ok = false, value = nil, reason = longest }),
			})
			expect(Result.reason(accepted.read("record/a"))):toBe(longest)
			expect(Result.reason(accepted.update("record/a", keep))):toBe(longest)
			local oversized = Store.new({
				getUncachedOutcome = fixed({ ok = false, value = nil, reason = longest .. "r" }),
				updateOutcome = fixed({ ok = false, value = nil, reason = longest .. "r" }),
			})
			expect(Result.reason(oversized.read("record/a"))):toBe("read_failed")
			expect(Result.reason(oversized.update("record/a", keep))):toBe("store_failure")
		end)
		it("falls back when a refusal has an empty or missing reason", function()
			local outcomes: { Host.Outcome } = {
				{ ok = false, value = nil, reason = "" },
				{ ok = false, value = nil },
				{ ok = false, value = "kept" },
			}
			for _, outcome in outcomes do
				local store = Store.new({ getUncachedOutcome = fixed(outcome), updateOutcome = fixed(outcome) })
				expect(Result.reason(store.read("record/a"))):toBe("read_failed")
				expect(Result.reason(store.update("record/a", keep))):toBe("store_failure")
			end
		end)
		it("never surfaces the value of a refused outcome", function()
			local refused: Host.Outcome = { ok = false, value = "leaked", reason = "offline" }
			local store = Store.new({ getUncachedOutcome = fixed(refused), updateOutcome = fixed(refused) })
			expect(store.read("record/a")):toEqual({ ok = false, reason = "offline" })
			expect(store.update("record/a", keep)):toEqual({ ok = false, reason = "offline" })
		end)
		it("refuses envelopes with unknown fields or a metatable", function()
			local function extended(): Host.Outcome
				local outcome: Host.Outcome & { extra: boolean } = { ok = true, value = 1, extra = true }
				return outcome
			end
			local function wrapped(): Host.Outcome
				local outcome: Host.Outcome = { ok = true, value = 1 }
				return setmetatable(outcome, {})
			end
			for _, malformed in { extended, wrapped } do
				local store = Store.new({ getUncachedOutcome = malformed, updateOutcome = malformed })
				expect(Result.reason(store.read("record/a"))):toBe("read_failed")
				expect(Result.reason(store.update("record/a", keep))):toBe("store_failure")
			end
		end)
		it("returns a frozen port and leaves the host table untouched", function()
			local host: Store.Backend = {
				getUncachedOutcome = fixed({ ok = true, value = 1 }),
				updateOutcome = fixed({ ok = true, value = 2 }),
			}
			local get, update = host.getUncachedOutcome, host.updateOutcome
			local store = Store.new(host)
			expect(table.isfrozen(store)):toBe(true)
			expect(table.isfrozen(Store)):toBe(true)
			expect(Result.unwrap(store.read("record/a"))):toBe(1)
			expect(Result.unwrap(store.update("record/a", keep))):toBe(2)
			expect(host.getUncachedOutcome):toBe(get)
			expect(host.updateOutcome):toBe(update)
			expect(table.isfrozen(host)):toBe(false)
		end)
	end)
end
