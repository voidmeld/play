--!strict
local Bdd = require("@verify/src/bdd")
local DataStore = require("../../roblox/data-store")
local Spec = require("../../../tools/fixtures/spec")
local StoreHost = require("./store-host")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")

type Ret = { count: number, value: unknown, userIds: unknown, metadata: unknown }
type Stored = { key: string, extra: number, userIds: unknown }
type Opts = { userIdsOf: ((string, unknown) -> { number }?)?, attempts: number?, fail: boolean? }

local noop = function() end
local function makeHost(n: number)
	local p = DataStore.retryPolicy({ attempts = n, baseDelay = 0, maxDelay = 0 })
	local config: StoreHost.Config =
		{ clock = Spec.always(0), maxKeyBytes = 50, maxAttempts = n, backoff = p.delay, retry = p.run, warning = noop }
	return StoreHost.create(config)
end
local host = makeHost(2)
local function keyInfo(ids: { number }, meta: { [string]: unknown }): StoreHost.RawKeyInfo
	return { GetUserIds = Spec.always(ids), GetMetadata = Spec.always(meta) }
end
local function memStore(vals: { [string]: unknown }, name: string?): StoreHost.MemoryStore
	return {
		name = name or "records",
		get = function(k)
			return vals[k]
		end,
		set = function(k, v)
			vals[k] = v
		end,
		update = function(k, fn)
			local v = fn(vals[k])
			vals[k] = if v ~= nil then v else vals[k]
			return v
		end,
	}
end
local function scene(opts: Opts?)
	local o: Opts = opts or {}
	local stores = if o.attempts then makeHost(o.attempts) elseif o.fail then host else makeHost(1)
	local vals: { [string]: unknown }, infos: { [string]: StoreHost.RawKeyInfo } = {}, {}
	local ret: { Ret }, stored: { Stored }, writes: { string }, q: { StoreHost.QueuedWrite } = {}, {}, {}, {}
	local state = { now = 0, seq = 0, fail = o.fail == true, values = vals, writes = writes }
	local raw: StoreHost.RawStore = {
		GetAsync = function(_s, k)
			return vals[k]
		end,
		SetAsync = function(_s, k, v, ...)
			assert(not (state.fail and k == "a"), "unavailable")
			table.insert(stored, { key = k, extra = select("#", ...), userIds = (...) })
			vals[k] = v
			table.insert(writes, k .. ":" .. tostring(v))
		end,
		UpdateAsync = function(_s, k, fn)
			assert(not state.fail, "unavailable")
			local result = table.pack(fn(vals[k], infos[k]))
			table.insert(ret, { count = result.n, value = result[1], userIds = result[2], metadata = result[3] })
			vals[k] = if result[1] ~= nil then result[1] else vals[k]
			return result[1]
		end,
	}
	local circuit: StoreHost.Circuit = {
		success = noop,
		failure = noop,
		canAttempt = Spec.always(true),
		begin = noop,
		isReadOnly = Spec.always(false),
		list = Spec.always(q),
		enqueue = function(request, now)
			state.seq += 1
			local r =
				{ id = tostring(state.seq), storeName = request.storeName, key = request.key, nextAttemptAt = now }
			table.insert(q, r)
			return true, nil, r
		end,
		markFailure = function(id, now)
			for _, r in q do
				r.nextAttemptAt = if r.id == id then now + 1 else r.nextAttemptAt
			end
		end,
		markSuccess = function(id)
			for i, r in q do
				if r.id == id then
					table.remove(q, i)
					return
				end
			end
		end,
		hasQueued = function(name, k)
			for _, r in q do
				if r.storeName == name and r.key == k then
					return true
				end
			end
			return false
		end,
	}
	local function clock()
		return state.now
	end
	local function make()
		local cfg: StoreHost.RealDependencies = {
			raw = raw,
			sleep = noop,
			jitter = Spec.always(0),
			now = clock,
			clock = clock,
			requestBudget = function(k)
				return if k == "get" then 7 else 1
			end,
			uncachedOptions = function()
				return { UseCache = false }
			end,
			validUncachedOptions = function(v)
				local f = Value.raw(v)
				return f ~= nil and f.UseCache == false
			end,
			userIdsOf = o.userIdsOf,
		}
		return stores.real("records", state, circuit, cfg)
	end
	return { state = state, store = make(), make = make, values = vals, infos = infos, returned = ret, stored = stored }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it = test.describe, test.it
	local is = Spec.is
	local equal = Spec.equal

	describe("Persistence host operations", function()
		it("preserves per-key ordering across handles while independent keys can progress", function()
			local s = scene({ fail = true })
			local a, b = s.make(), s.make()
			is(a.set("a", 1).ok, false, b.set("a", 2).ok, false, a.set("b", 3).ok, true, s.values.a, nil, s.values.b, 3)
			s.state.fail, s.state.now = false, 1
			is(b.flushQueuedWrites(), 2, s.values.a, 2, a.hasPendingWrite("a"), false)
			equal(s.state.writes, { "b:3", "a:1", "a:2" })
		end)
		it("reports the engine's read budget apart from its write budget", function()
			local state = scene({ fail = true }).store
			is(assert(state.readBudget)(), 7, assert(state.writeBudget)(), 1)
		end)
		it("does not retain failed atomic transforms for later accidental replay", function()
			local s, n = scene({ fail = true }), 0
			local out = s.store.updateOutcome("a", function()
				n += 1
				return 4
			end)
			s.state.fail, s.state.now = false, 10
			s.store.flushQueuedWrites()
			is(out.reason, "retry_exhausted", s.store.hasPendingWrite("a"), false, n, 0)
			is(s.store.updateOutcome("a", Spec.none).reason, "callback_cancelled")
			is(s.store.updateOutcome("a", Spec.always(4)).value, 4)
		end)
		it("returns a key's existing UserIds and metadata from both update callbacks", function()
			local s, ids, meta = scene(), { 11, 12 }, { region = "eu" }
			s.values.a, s.infos.a, s.values.b, s.infos.b = 1, keyInfo(ids, meta), 1, keyInfo(ids, meta)
			local function add(d: number)
				return function(c: unknown): unknown
					return if type(c) == "number" then c + d else nil
				end
			end
			is(s.store.updateOutcome("a", add(1)).value, 2, s.store.update("b", add(2)), 3, #s.returned, 2)
			for i, v in { 2, 3 } do
				is(s.returned[i].count, 3, s.returned[i].value, v, s.returned[i].userIds, ids)
				is(s.returned[i].metadata, meta)
			end
			equal(ids, { 11, 12 })
			equal(meta, { region = "eu" })
		end)
		it("writes the adopter's UserIds over the existing ones and keeps the metadata", function()
			local seen: { string }, meta = {}, { region = "eu" }
			local s = scene({
				userIdsOf = function(k, v)
					table.insert(seen, k .. "=" .. tostring(v))
					return if k == "kept" then nil else { 99 }
				end,
			})
			s.values.a, s.infos.a, s.values.kept, s.infos.kept = 1, keyInfo({ 11 }, meta), 1, keyInfo({ 11 }, meta)
			is(s.store.updateOutcome("a", Spec.always(5)).value, 5, s.store.update("a", Spec.always(6)), 6)
			is(s.store.updateOutcome("kept", Spec.always(7)).value, 7)
			is(s.store.updateOutcome("new", Spec.always(8)).value, 8, s.returned[1].metadata, meta)
			equal(seen, { "a=5", "a=6", "kept=7", "new=8" })
			equal(s.returned, {
				{ count = 3, value = 5, userIds = { 99 }, metadata = meta },
				{ count = 3, value = 6, userIds = { 99 }, metadata = meta },
				{ count = 3, value = 7, userIds = { 11 }, metadata = meta },
				{ count = 3, value = 8, userIds = { 99 } },
			})
		end)
		it("returns only the value when no key info is passed and no UserIds are supplied", function()
			local s, f = scene(), scene({ fail = true })
			f.state.fail = false
			is(s.store.updateOutcome("a", Spec.always(4)).value, 4, s.store.update("a", Spec.always(5)), 5)
			is(f.store.updateOutcome("a", Spec.always(6)).value, 6, f.values.a, 6)
			equal(s.returned, { { count = 1, value = 4 }, { count = 1, value = 5 } })
		end)
		it("keeps writing when a key info lacks or fails its readers", function()
			local s, bare = scene(), keyInfo({ 11 }, { region = "eu" })
			table.clear(bare)
			local function bad(): never
				error("unreadable")
			end
			s.infos.bare, s.infos.failing = bare, { GetUserIds = bad, GetMetadata = Spec.always({ region = "eu" }) }
			s.infos.untagged = { GetUserIds = Spec.always({ 11 }), GetMetadata = bad }
			for _, k in { "bare", "failing", "untagged" } do
				is(s.store.updateOutcome(k, Spec.always(k)).value, k)
			end
			equal(s.returned, {
				{ count = 1, value = "bare" },
				{ count = 3, value = "failing", metadata = { region = "eu" } },
				{ count = 3, value = "untagged", userIds = { 11 } },
			})
		end)
		it("cancels with one nil when the transform returns nil and never asks for UserIds", function()
			local asked = 0
			local s = scene({
				userIdsOf = function()
					asked += 1
					return { 99 }
				end,
			})
			s.values.a, s.infos.a = 1, keyInfo({ 11 }, { region = "eu" })
			is(s.store.updateOutcome("a", Spec.none).reason, "callback_cancelled")
			is(s.store.update("a", Spec.none), nil, asked, 0, s.values.a, 1)
			equal(s.returned, { { count = 1 }, { count = 1 } })
		end)
		it("passes the adopter's UserIds to a plain set and otherwise leaves the call unchanged", function()
			local s, plain =
				scene({
					userIdsOf = function(k, v)
						return if k == "tagged" and v == 1 then { 99 } else nil
					end,
				}), scene()
			is(s.store.set("tagged", 1).ok, true, s.store.set("plain", 2).ok, true)
			is(plain.store.set("plain", 3).ok, true)
			equal(s.stored, { { key = "tagged", extra = 1, userIds = { 99 } }, { key = "plain", extra = 0 } })
			equal(plain.stored, { { key = "plain", extra = 0 } })
			equal(s.values, { tagged = 1, plain = 2 })
		end)
		it("fails the write when the adopter's UserIds cannot be computed", function()
			local asked = 0
			local s = scene({
				attempts = 2,
				userIdsOf = function()
					asked += 1
					error("owner unknown")
				end,
			})
			is(s.store.updateOutcome("a", Spec.always(1)).reason, "retry_exhausted")
			is(s.store.set("b", 2).reason, "retry_exhausted", asked, 4)
			is(s.store.hasPendingWrite("a"), false, s.store.hasPendingWrite("b"), true)
			equal(s.values, {})
			equal(s.stored, {})
		end)
		it("copies memory transaction inputs and readback and rejects cyclic values", function()
			local vals: { [string]: unknown }, cyc: { [string]: unknown } = { a = { count = 3 } }, {}
			cyc.self = cyc
			local state = host.memory(memStore(vals), nil, Spec.none)
			local result = state.updateOutcome("a", function(v)
				assert(type(v) == "table")
				table.clear(v)
				return nil
			end)
			local got = state.getOutcome("a").value
			assert(type(got) == "table")
			table.clear(got)
			is(result.reason, "callback_cancelled", assert(Value.raw(vals.a)).count, 3)
			is(state.updateOutcome("a", Spec.always(cyc)).reason, "value_invalid")
		end)
		it("drains until completion or the supplied deadline without declaring pending writes durable", function()
			local now, pending = 0, 2
			local rem, clock = function()
				return pending
			end, function()
				return now
			end
			local function step(dt: number)
				now += dt
			end
			local ok = host.drain(function()
				pending -= 1
				return 1
			end, rem, 1, clock, step)
			pending = 1
			local exp = host.drain(Spec.always(0), rem, 0.1, clock, step)
			is(ok.ok, true, ok.flushed, 2, exp.ok, false, exp.remaining, 1, exp.reason, "deadline_exceeded")
		end)
	end)
	it("returns frozen real and memory stores", function()
		local member = memStore({}, "memory")
		is(table.isfrozen(scene({ fail = true }).store), true)
		is(table.isfrozen(host.memory(member, nil, Spec.none)), true, table.isfrozen(member), false)
	end)
end
