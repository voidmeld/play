--!strict
local Bdd = require("@verify/src/bdd")
local DataStore = require("../../roblox/data-store")
local StoreHost = require("./store-host")
local Value = require("../../kernel/value")
local Verify = require("@verify/src/core")
local retry = DataStore.retryPolicy({ attempts = 2, baseDelay = 0, maxDelay = 0 })
local host = StoreHost.create({
	clock = function()
		return 0
	end,
	maxKeyBytes = 50,
	maxAttempts = 2,
	backoff = retry.delay,
	retry = retry.run,
	warning = function() end,
})
local function fixture()
	local state = {
		now = 0,
		sequence = 0,
		queue = {},
		values = {},
		fail = true,
		writes = {},
	}
	local raw: StoreHost.RawStore = {
		GetAsync = function(_self, key)
			return state.values[key]
		end,
		SetAsync = function(_self, key, value)
			if state.fail and key == "a" then
				error("unavailable")
			end
			state.values[key] = value
			table.insert(state.writes, key .. ":" .. tostring(value))
		end,
		UpdateAsync = function(_self, key, transform)
			if state.fail then
				error("unavailable")
			end
			local value = transform(state.values[key])
			if value ~= nil then
				state.values[key] = value
			end
			return value
		end,
	}
	local function remove(id: string)
		for index, row in state.queue do
			if row.id == id then
				table.remove(state.queue, index)
				return
			end
		end
	end
	local circuit: StoreHost.Circuit = {
		success = function() end,
		failure = function() end,
		canAttempt = function()
			return true
		end,
		begin = function() end,
		enqueue = function(request, now)
			state.sequence += 1
			local row =
				{ id = tostring(state.sequence), storeName = request.storeName, key = request.key, nextAttemptAt = now }
			table.insert(state.queue, row)
			return true, nil, row
		end,
		markFailure = function(id, now)
			for _, row in state.queue do
				if row.id == id then
					row.nextAttemptAt = now + 1
				end
			end
		end,
		markSuccess = remove,
		hasQueued = function(name, key)
			for _, row in state.queue do
				if row.storeName == name and row.key == key then
					return true
				end
			end
			return false
		end,
		isReadOnly = function()
			return false
		end,
		list = function()
			return state.queue
		end,
	}
	local function make()
		return host.real("records", state, circuit, {
			raw = raw,
			sleep = function() end,
			jitter = function()
				return 0
			end,
			now = function()
				return state.now
			end,
			clock = function()
				return state.now
			end,
			requestBudget = function()
				return 1
			end,
			uncachedOptions = function()
				return { UseCache = false }
			end,
			validUncachedOptions = function(value)
				local fields = Value.raw(value)
				return fields ~= nil and fields.UseCache == false
			end,
		})
	end
	return state, make
end
type Returned = { count: number, value: unknown, userIds: unknown, metadata: unknown }
type Stored = { key: string, extra: number, userIds: unknown }
type Tagging = {
	userIdsOf: ((key: string, value: unknown) -> { number }?)?,
	attempts: number?,
}
local function keyInfo(userIds: { number }, metadata: { [string]: unknown }): StoreHost.RawKeyInfo
	return {
		GetUserIds = function(_self: StoreHost.RawKeyInfo): { number }
			return userIds
		end,
		GetMetadata = function(_self: StoreHost.RawKeyInfo): { [string]: unknown }
			return metadata
		end,
	}
end
local function tagging(options: Tagging?)
	local attempts = if options ~= nil and options.attempts ~= nil then options.attempts else 1
	local policy = DataStore.retryPolicy({ attempts = attempts, baseDelay = 0, maxDelay = 0 })
	local stores = StoreHost.create({
		clock = function()
			return 0
		end,
		maxKeyBytes = 50,
		maxAttempts = attempts,
		backoff = policy.delay,
		retry = policy.run,
		warning = function() end,
	})
	local values: { [string]: unknown } = {}
	local infos: { [string]: StoreHost.RawKeyInfo } = {}
	local returned: { Returned } = {}
	local stored: { Stored } = {}
	local queue: { StoreHost.QueuedWrite } = {}
	local control = { now = 0, sequence = 0, loseReply = false, updates = 0 }
	local raw: StoreHost.RawStore = {
		GetAsync = function(_self, key)
			return values[key]
		end,
		SetAsync = function(_self, key, value, ...)
			table.insert(stored, { key = key, extra = select("#", ...), userIds = (...) })
			values[key] = value
		end,
		UpdateAsync = function(_self, key, transform)
			control.updates += 1
			local results = table.pack(transform(values[key], infos[key]))
			table.insert(
				returned,
				{ count = results.n, value = results[1], userIds = results[2], metadata = results[3] }
			)
			if results[1] ~= nil then
				values[key] = results[1]
			end
			if control.loseReply then
				error("reply lost")
			end
			return results[1]
		end,
	}
	local circuit: StoreHost.Circuit = {
		success = function() end,
		failure = function() end,
		canAttempt = function()
			return true
		end,
		begin = function() end,
		enqueue = function(request, now)
			control.sequence += 1
			local row: StoreHost.QueuedWrite = {
				id = tostring(control.sequence),
				storeName = request.storeName,
				key = request.key,
				nextAttemptAt = now,
			}
			table.insert(queue, row)
			return true, nil, row
		end,
		markFailure = function(id, now)
			for _, row in queue do
				if row.id == id then
					row.nextAttemptAt = now + 1
				end
			end
		end,
		markSuccess = function(id)
			for index, row in queue do
				if row.id == id then
					table.remove(queue, index)
					return
				end
			end
		end,
		hasQueued = function(name, key)
			for _, row in queue do
				if row.storeName == name and row.key == key then
					return true
				end
			end
			return false
		end,
		isReadOnly = function()
			return false
		end,
		list = function()
			return queue
		end,
	}
	local store = stores.real("records", {}, circuit, {
		raw = raw,
		sleep = function() end,
		jitter = function()
			return 0
		end,
		now = function()
			return control.now
		end,
		clock = function()
			return control.now
		end,
		requestBudget = function()
			return 1
		end,
		uncachedOptions = function()
			return { UseCache = false }
		end,
		validUncachedOptions = function(value)
			local fields = Value.raw(value)
			return fields ~= nil and fields.UseCache == false
		end,
		userIdsOf = if options ~= nil then options.userIdsOf else nil,
	})
	return {
		store = store,
		values = values,
		infos = infos,
		returned = returned,
		stored = stored,
		control = control,
	}
end
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("Persistence host operations", function()
		it("preserves per-key ordering across handles while independent keys can progress", function()
			local state, make = fixture()
			local first, second = make(), make()
			expect(first.set("a", 1).ok):toBe(false)
			expect(second.set("a", 2).ok):toBe(false)
			expect(first.set("b", 3).ok):toBe(true)
			expect(state.values.a):toBeNil()
			expect(state.values.b):toBe(3)
			state.fail, state.now = false, 1
			expect(second.flushQueuedWrites()):toBe(2)
			expect(state.values.a):toBe(2)
			expect(state.writes):toEqual({ "b:3", "a:1", "a:2" })
			expect(first.hasPendingWrite("a")):toBe(false)
		end)
		it("does not retain failed atomic transforms for later accidental replay", function()
			local state, make = fixture()
			local store = make()
			local invoked = 0
			local outcome = store.updateOutcome("a", function()
				invoked += 1
				return 4
			end)
			expect(outcome.reason):toBe("retry_exhausted")
			expect(store.hasPendingWrite("a")):toBe(false)
			state.fail, state.now = false, 10
			store.flushQueuedWrites()
			expect(invoked):toBe(0)
			expect(store.updateOutcome("a", function()
				return nil
			end).reason):toBe("callback_cancelled")
			expect(store.updateOutcome("a", function()
				return 4
			end).value):toBe(4)
		end)
		it("returns a key's existing UserIds and metadata from both update callbacks", function()
			local scene = tagging()
			local userIds, metadata = { 11, 12 }, { region = "eu" }
			scene.values.a, scene.infos.a = 1, keyInfo(userIds, metadata)
			scene.values.b, scene.infos.b = 1, keyInfo(userIds, metadata)
			expect(scene.store.updateOutcome("a", function(current)
				return if type(current) == "number" then current + 1 else nil
			end).value):toBe(2)
			expect(scene.store.update("b", function(current)
				return if type(current) == "number" then current + 2 else nil
			end)):toBe(3)
			expect(#scene.returned):toBe(2)
			for index, value in { 2, 3 } do
				expect(scene.returned[index].count):toBe(3)
				expect(scene.returned[index].value):toBe(value)
				expect(scene.returned[index].userIds):toBe(userIds)
				expect(scene.returned[index].metadata):toBe(metadata)
			end
			expect(userIds):toEqual({ 11, 12 })
			expect(metadata):toEqual({ region = "eu" })
		end)
		it("writes the adopter's UserIds over the existing ones and keeps the metadata", function()
			local seen: { string } = {}
			local scene = tagging({
				userIdsOf = function(key, value)
					table.insert(seen, key .. "=" .. tostring(value))
					return if key == "kept" then nil else { 99 }
				end,
			})
			local metadata = { region = "eu" }
			scene.values.a, scene.infos.a = 1, keyInfo({ 11 }, metadata)
			scene.values.kept, scene.infos.kept = 1, keyInfo({ 11 }, metadata)
			expect(scene.store.updateOutcome("a", function()
				return 5
			end).value):toBe(5)
			expect(scene.store.update("a", function()
				return 6
			end)):toBe(6)
			expect(scene.store.updateOutcome("kept", function()
				return 7
			end).value):toBe(7)
			expect(scene.store.updateOutcome("new", function()
				return 8
			end).value):toBe(8)
			expect(seen):toEqual({ "a=5", "a=6", "kept=7", "new=8" })
			expect(scene.returned[1]):toEqual({ count = 3, value = 5, userIds = { 99 }, metadata = { region = "eu" } })
			expect(scene.returned[1].metadata):toBe(metadata)
			expect(scene.returned[2]):toEqual({ count = 3, value = 6, userIds = { 99 }, metadata = { region = "eu" } })
			expect(scene.returned[3]):toEqual({ count = 3, value = 7, userIds = { 11 }, metadata = { region = "eu" } })
			expect(scene.returned[4]):toEqual({ count = 3, value = 8, userIds = { 99 } })
		end)
		it("returns only the value when no key info is passed and no UserIds are supplied", function()
			local scene = tagging()
			expect(scene.store.updateOutcome("a", function()
				return 4
			end).value):toBe(4)
			expect(scene.store.update("a", function()
				return 5
			end)):toBe(5)
			expect(scene.returned):toEqual({ { count = 1, value = 4 }, { count = 1, value = 5 } })
			local state, make = fixture()
			state.fail = false
			expect(make().updateOutcome("a", function()
				return 6
			end).value):toBe(6)
			expect(state.values.a):toBe(6)
		end)
		it("keeps writing when a key info lacks or fails its readers", function()
			local scene = tagging()
			local bare = keyInfo({ 11 }, { region = "eu" })
			table.clear(bare)
			scene.infos.bare = bare
			scene.infos.failing = {
				GetUserIds = function(_self: StoreHost.RawKeyInfo): { number }
					error("unreadable")
				end,
				GetMetadata = function(_self: StoreHost.RawKeyInfo): { [string]: unknown }
					return { region = "eu" }
				end,
			}
			scene.infos.untagged = {
				GetUserIds = function(_self: StoreHost.RawKeyInfo): { number }
					return { 11 }
				end,
				GetMetadata = function(_self: StoreHost.RawKeyInfo): { [string]: unknown }
					error("unreadable")
				end,
			}
			for _, key in { "bare", "failing", "untagged" } do
				expect(scene.store.updateOutcome(key, function()
					return key
				end).value):toBe(key)
			end
			expect(scene.returned[1]):toEqual({ count = 1, value = "bare" })
			expect(scene.returned[2]):toEqual({ count = 3, value = "failing", metadata = { region = "eu" } })
			expect(scene.returned[3]):toEqual({ count = 3, value = "untagged", userIds = { 11 } })
		end)
		it("cancels with one nil when the transform returns nil and never asks for UserIds", function()
			local asked = 0
			local scene = tagging({
				userIdsOf = function()
					asked += 1
					return { 99 }
				end,
			})
			scene.values.a, scene.infos.a = 1, keyInfo({ 11 }, { region = "eu" })
			expect(scene.store.updateOutcome("a", function()
				return nil
			end).reason):toBe("callback_cancelled")
			expect(scene.store.update("a", function()
				return nil
			end)):toBeNil()
			expect(scene.returned):toEqual({ { count = 1 }, { count = 1 } })
			expect(asked):toBe(0)
			expect(scene.values.a):toBe(1)
		end)
		it("passes the adopter's UserIds to a plain set and otherwise leaves the call unchanged", function()
			local scene = tagging({
				userIdsOf = function(key, value)
					return if key == "tagged" and value == 1 then { 99 } else nil
				end,
			})
			expect(scene.store.set("tagged", 1).ok):toBe(true)
			expect(scene.store.set("plain", 2).ok):toBe(true)
			local untagged = tagging()
			expect(untagged.store.set("plain", 3).ok):toBe(true)
			expect(scene.stored):toEqual({
				{ key = "tagged", extra = 1, userIds = { 99 } },
				{ key = "plain", extra = 0 },
			})
			expect(untagged.stored):toEqual({ { key = "plain", extra = 0 } })
			expect(scene.values):toEqual({ tagged = 1, plain = 2 })
		end)
		it("fails the write when the adopter's UserIds cannot be computed", function()
			local asked = 0
			local scene = tagging({
				attempts = 2,
				userIdsOf = function()
					asked += 1
					error("owner unknown")
				end,
			})
			expect(scene.store.updateOutcome("a", function()
				return 1
			end).reason):toBe("retry_exhausted")
			expect(scene.store.set("b", 2).reason):toBe("retry_exhausted")
			expect(asked):toBe(4)
			expect(scene.values):toEqual({})
			expect(scene.stored):toEqual({})
			expect(scene.store.hasPendingWrite("a")):toBe(false)
			expect(scene.store.hasPendingWrite("b")):toBe(true)
		end)
		it("never runs an atomic update again after reporting that it failed", function()
			local scene = tagging({ attempts = 2 })
			local invoked = 0
			scene.control.loseReply = true
			local outcome = scene.store.updateOutcome("a", function(current)
				invoked += 1
				return if type(current) == "number" then current + 1 else 1
			end)
			expect(outcome.reason):toBe("retry_exhausted")
			expect(invoked):toBe(2)
			expect(scene.control.updates):toBe(2)
			expect(scene.store.hasPendingWrite("a")):toBe(false)
			scene.control.loseReply, scene.control.now = false, 10
			expect(scene.store.flushQueuedWrites()):toBe(0)
			expect(invoked):toBe(2)
			expect(scene.control.updates):toBe(2)
			expect(scene.values.a):toBe(2)
		end)
		it("copies memory transaction inputs and readback and rejects cyclic values", function()
			local values: { [string]: unknown } = { a = { count = 3 } }
			local memory: StoreHost.MemoryStore = {
				name = "records",
				get = function(key)
					return values[key]
				end,
				set = function(key, value)
					values[key] = value
				end,
				update = function(key, transform)
					local value = transform(values[key])
					if value ~= nil then
						values[key] = value
					end
					return value
				end,
			}
			local store = host.memory(memory, nil, function()
				return nil
			end)
			local result = store.updateOutcome("a", function(value)
				assert(type(value) == "table")
				table.clear(value)
				return nil
			end)
			expect(result.reason):toBe("callback_cancelled")
			expect(assert(Value.raw(values.a)).count):toBe(3)
			local got = store.getOutcome("a").value
			assert(type(got) == "table")
			table.clear(got)
			expect(assert(Value.raw(values.a)).count):toBe(3)
			local cyclic: { [string]: unknown } = {}
			cyclic.self = cyclic
			expect(store.updateOutcome("a", function()
				return cyclic
			end).reason):toBe("value_invalid")
		end)
		it("drains until completion or the supplied deadline without declaring pending writes durable", function()
			local now, pending = 0, 2
			local result = host.drain(
				function()
					pending -= 1
					return 1
				end,
				function()
					return pending
				end,
				1,
				function()
					return now
				end,
				function(dt)
					now += dt
				end
			)
			expect(result.ok):toBe(true)
			expect(result.flushed):toBe(2)
			pending = 1
			local expired = host.drain(
				function()
					return 0
				end,
				function()
					return pending
				end,
				0.1,
				function()
					return now
				end,
				function(dt)
					now += dt
				end
			)
			expect(expired.ok):toBe(false)
			expect(expired.remaining):toBe(1)
			expect(expired.reason):toBe("deadline_exceeded")
		end)
	end)

	it("returns frozen real and memory stores", function()
		local _, make = fixture()
		expect(table.isfrozen(make())):toBe(true)
		local values: { [string]: unknown } = {}
		local memory: StoreHost.MemoryStore = {
			name = "memory",
			get = function(key: string): unknown
				return values[key]
			end,
			set = function(key: string, value: unknown)
				values[key] = value
			end,
			update = function(key: string, transform: (unknown) -> unknown): unknown
				values[key] = transform(values[key])
				return values[key]
			end,
		}
		local store = host.memory(memory, nil, function()
			return nil
		end)
		expect(table.isfrozen(store)):toBe(true)
		expect(table.isfrozen(memory)):toBe(false)
	end)
end
