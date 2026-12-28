--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("../kernel/codec")
local Host = require("./zone-store-host")
local Result = require("../kernel/result")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Tally = { total: number }
type Add = { read amount: number }
type Fault = "none" | "refuse" | "lose_reply" | "raise"
type Scene = {
	data: { [string]: unknown },
	now: number,
	fault: Fault,
	reads: number,
	writes: number,
	dropped: { Host.Dropped<Add> },
	during: (() -> ())?,
	store: Host.Handle<Tally, Add>,
}

local function copyTally(raw: unknown): (Tally?, string?)
	local row = Value.record(raw, { total = true }, true)
	local total = if row ~= nil then Value.whole(row.total, 0, 1000) else nil
	if total == nil then
		return nil, "tally_invalid"
	end
	return { total = total }, nil
end

local CONFIG: Host.Config<Tally, Add> = {
	state = {
		copy = copyTally,
		equal = function(left: Tally, right: Tally): boolean
			return left.total == right.total
		end,
	},
	empty = function(): Tally
		return { total = 0 }
	end,
	apply = function(state: Tally, event: Add): (Tally?, string?)
		assert(event.amount ~= 666, "broken reducer")
		local total = state.total + event.amount
		if total > 100 then
			return nil, "tally_full"
		end
		return { total = total }, nil
	end,
	idLimit = 32,
	pendingLimit = 3,
	journalLimit = 4,
	flushDelay = 5,
	flushesPerStep = 2,
	maxAttempts = 3,
	backoff = function(failures: number): number
		return 10 * failures
	end,
}

local SERVICE = Host.configure<<Tally, Add>>(CONFIG)

local function keyFor(zoneId: string, subjectId: string): string
	return zoneId .. "/" .. subjectId
end

local function scene(shared: { [string]: unknown }?, service: Host.Service<Tally, Add>?): Scene
	local data: { [string]: unknown } = shared or {}
	local dropped: { Host.Dropped<Add> } = {}
	local self: Scene
	local store = (service or SERVICE).new({
		store = {
			read = function(key: string): Result.Result<unknown>
				self.reads += 1
				if self.fault == "refuse" then
					return Result.fail("offline")
				end
				return Codec.copyData(data[key])
			end,
			update = function(key: string, transform: (unknown) -> unknown): Result.Result<unknown>
				self.writes += 1
				local during = self.during
				if during ~= nil then
					self.during = nil
					during()
				end
				assert(self.fault ~= "raise", "backend raised")
				if self.fault == "refuse" then
					return Result.fail("offline")
				end
				local nextValue = transform(Result.unwrap(Codec.copyData(data[key])))
				if nextValue == nil then
					return Result.fail("callback_cancelled")
				end
				data[key] = Result.unwrap(Codec.copyData(nextValue))
				if self.fault == "lose_reply" then
					self.fault = "none"
					return Result.fail("reply_lost")
				end
				return Codec.copyData(nextValue)
			end,
		},
		keyFor = keyFor,
		clock = function(): number
			return self.now
		end,
		wait = function(seconds: number)
			self.now += seconds
		end,
		dropped = function(event: Host.Dropped<Add>)
			table.insert(dropped, event)
		end,
	})
	local opened: Scene = {
		data = data,
		now = 0,
		fault = "none",
		reads = 0,
		writes = 0,
		dropped = dropped,
		during = nil,
		store = store,
	}
	self = opened
	return self
end

local function stored(s: Scene, key: string): Value.Raw
	return assert(Value.raw(s.data[key]))
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("zone store host", function()
		it("coalesces events into one write once the flush delay passes", function()
			local s = scene()
			expect(Result.unwrap(s.store.load("zone-a", "actor-a")).total):toBe(0)
			expect(s.store.submit("zone-a", "actor-a", "e1", { amount = 2 }).status):toBe("accepted")
			s.now = 4
			expect(s.store.submit("zone-a", "actor-a", "e2", { amount = 3 }).status):toBe("accepted")
			expect(assert(s.store.read("zone-a", "actor-a")).total):toBe(5)
			expect(s.store.step()):toBe(0)
			expect(s.store.committed("zone-a", "actor-a", "e1")):toBe(false)
			s.now = 5
			expect(s.store.step()):toBe(1)
			expect(s.writes):toBe(1)
			expect(s.store.step()):toBe(0)
			expect(s.store.committed("zone-a", "actor-a", "e1")):toBe(true)
			local row = stored(s, "zone-a/actor-a")
			expect(row.revision):toBe(1)
			expect(row.journal):toEqual({ "e1", "e2" })
		end)

		it("replays an event id while pending, once committed and after a reload", function()
			local s = scene()
			s.store.load("zone-a", "actor-a")
			s.store.submit("zone-a", "actor-a", "e1", { amount = 2 })
			expect(s.store.submit("zone-a", "actor-a", "e1", { amount = 2 }).status):toBe("replayed")
			assert(s.store.flush("zone-a", "actor-a").ok)
			expect(s.store.submit("zone-a", "actor-a", "e1", { amount = 2 }).status):toBe("replayed")
			local other = scene(s.data)
			other.store.load("zone-a", "actor-a")
			expect(other.store.submit("zone-a", "actor-a", "e1", { amount = 2 }).status):toBe("replayed")
			expect(assert(other.store.read("zone-a", "actor-a")).total):toBe(2)
		end)

		it("rebases pending events when another server wrote first", function()
			local first = scene()
			local second = scene(first.data)
			first.store.load("zone-a", "actor-a")
			second.store.load("zone-a", "actor-a")
			second.store.submit("zone-a", "actor-a", "other", { amount = 10 })
			assert(second.store.flush("zone-a", "actor-a").ok)
			first.store.submit("zone-a", "actor-a", "mine", { amount = 1 })
			expect(Result.unwrap(first.store.flush("zone-a", "actor-a")).total):toBe(11)
			expect(first.writes):toBe(2)
			expect(stored(first, "zone-a/actor-a").journal):toEqual({ "other", "mine" })
			expect(#first.dropped):toBe(0)
		end)

		it("reports an accepted event that no longer applies after a rebase", function()
			local first = scene()
			local second = scene(first.data)
			first.store.load("zone-a", "actor-a")
			second.store.load("zone-a", "actor-a")
			second.store.submit("zone-a", "actor-a", "other", { amount = 95 })
			assert(second.store.flush("zone-a", "actor-a").ok)
			first.store.submit("zone-a", "actor-a", "large", { amount = 50 })
			first.store.submit("zone-a", "actor-a", "small", { amount = 5 })
			expect(Result.unwrap(first.store.flush("zone-a", "actor-a")).total):toBe(100)
			expect(#first.dropped):toBe(1)
			expect(first.dropped[1].eventId):toBe("large")
			expect(first.dropped[1].reason):toBe("tally_full")
			expect(first.store.committed("zone-a", "actor-a", "large")):toBe(false)
		end)

		it("applies an event once when the write lands and its reply is lost", function()
			local s = scene()
			s.store.load("zone-a", "actor-a")
			s.store.submit("zone-a", "actor-a", "e1", { amount = 7 })
			s.fault = "lose_reply"
			expect(Result.reason(s.store.flush("zone-a", "actor-a"))):toBe("reply_lost")
			expect(assert(s.store.status("zone-a", "actor-a")).pending):toBe(1)
			expect(Result.unwrap(s.store.flush("zone-a", "actor-a")).total):toBe(7)
			expect(s.writes):toBe(1)
			expect(stored(s, "zone-a/actor-a").revision):toBe(1)
			expect(s.store.committed("zone-a", "actor-a", "e1")):toBe(true)
		end)

		it("backs off after a refused or raised write and keeps the events", function()
			local faults: { Fault } = { "refuse", "raise" }
			for _, fault in faults do
				local s = scene()
				s.store.load("zone-a", "actor-a")
				s.store.submit("zone-a", "actor-a", "e1", { amount = 1 })
				s.fault = fault
				s.now = 5
				expect(s.store.step()):toBe(0)
				local status = assert(s.store.status("zone-a", "actor-a"))
				expect(status.failures):toBe(1)
				expect(status.reason):toBe(if fault == "refuse" then "offline" else "store_failed")
				s.fault = "none"
				s.now = 14
				expect(s.store.step()):toBe(0)
				s.now = 15
				expect(s.store.step()):toBe(1)
				expect(assert(s.store.status("zone-a", "actor-a")).failures):toBe(0)
				expect(stored(s, "zone-a/actor-a").revision):toBe(1)
			end
		end)

		it("stops after its attempts when every write conflicts", function()
			local s = scene()
			s.store.load("zone-a", "actor-a")
			s.store.submit("zone-a", "actor-a", "mine", { amount = 1 })
			local rounds = 0
			local function interfere()
				rounds += 1
				local other = scene(s.data)
				other.store.load("zone-a", "actor-a")
				other.store.submit("zone-a", "actor-a", "other" .. rounds, { amount = 1 })
				assert(other.store.flush("zone-a", "actor-a").ok)
				s.during = interfere
			end
			s.during = interfere
			expect(Result.reason(s.store.flush("zone-a", "actor-a"))):toBe("readback_conflict")
			expect(s.writes):toBe(3)
			s.during = nil
			expect(Result.unwrap(s.store.flush("zone-a", "actor-a")).total):toBe(4)
		end)

		it("keeps an event submitted while a write is in flight for the next flush", function()
			local s = scene()
			s.store.load("zone-a", "actor-a")
			s.store.submit("zone-a", "actor-a", "e1", { amount = 1 })
			s.during = function()
				expect(s.store.submit("zone-a", "actor-a", "e2", { amount = 2 }).status):toBe("accepted")
				expect(Result.reason(s.store.flush("zone-a", "actor-a"))):toBe("flush_in_progress")
			end
			expect(Result.unwrap(s.store.flush("zone-a", "actor-a")).total):toBe(3)
			expect(stored(s, "zone-a/actor-a").state):toEqual({ total = 1 })
			expect(assert(s.store.status("zone-a", "actor-a")).pending):toBe(1)
			s.now = 5
			expect(s.store.step()):toBe(1)
			expect(stored(s, "zone-a/actor-a").state):toEqual({ total = 3 })
		end)

		it("refuses invalid, unknown, rejected and excess events without changing state", function()
			local s = scene()
			expect(s.store.submit("zone-a", "actor-a", "e1", { amount = 1 }).reason):toBe("not_loaded")
			expect(Result.reason(s.store.load("", "actor-a"))):toBe("identity_invalid")
			s.store.load("zone-a", "actor-a")
			expect(s.store.submit("zone-a", "actor-a", "", { amount = 1 }).reason):toBe("event_id_invalid")
			expect(s.store.submit("zone-a", "actor-a", "big", { amount = 101 }).reason):toBe("tally_full")
			expect(s.store.submit("zone-a", "actor-a", "bad", { amount = 666 }).reason):toBe("apply_failed")
			for index = 1, 3 do
				s.store.submit("zone-a", "actor-a", "e" .. index, { amount = 1 })
			end
			expect(s.store.submit("zone-a", "actor-a", "e4", { amount = 1 }).reason):toBe("pending_full")
			expect(assert(s.store.read("zone-a", "actor-a")).total):toBe(3)
		end)

		it("keeps only the newest ids once the journal is full", function()
			local s = scene()
			s.store.load("zone-a", "actor-a")
			for index = 1, 6 do
				s.store.submit("zone-a", "actor-a", "e" .. index, { amount = 1 })
				assert(s.store.flush("zone-a", "actor-a").ok)
			end
			expect(stored(s, "zone-a/actor-a").journal):toEqual({ "e3", "e4", "e5", "e6" })
			expect(s.store.committed("zone-a", "actor-a", "e2")):toBe(false)
		end)

		it("flushes the oldest work first within the step budget and keeps identities apart", function()
			local s = scene()
			for index, pair in { { "a", "bc" }, { "ab", "c" }, { "a", "d" } } do
				s.now = index
				s.store.load(pair[1], pair[2])
				s.store.submit(pair[1], pair[2], "e1", { amount = index })
			end
			s.now = 20
			expect(s.store.step()):toBe(2)
			expect(stored(s, "a/bc").state):toEqual({ total = 1 })
			expect(stored(s, "ab/c").state):toEqual({ total = 2 })
			expect(s.data["a/d"]):toBeNil()
			expect(s.store.step()):toBe(1)
		end)

		it("unloads only once every event is saved", function()
			local s = scene()
			s.store.load("zone-a", "actor-a")
			s.store.submit("zone-a", "actor-a", "e1", { amount = 1 })
			s.fault = "refuse"
			expect(Result.reason(s.store.unload("zone-a", "actor-a"))):toBe("offline")
			expect(s.store.submit("zone-a", "actor-a", "e2", { amount = 1 }).status):toBe("accepted")
			s.fault = "none"
			s.during = function()
				expect(s.store.submit("zone-a", "actor-a", "e3", { amount = 1 }).reason):toBe("unloading")
				expect(Result.reason(s.store.unload("zone-a", "actor-a"))):toBe("unloading")
				expect(Result.reason(s.store.load("zone-a", "actor-a"))):toBe("unloading")
			end
			expect(Result.unwrap(s.store.unload("zone-a", "actor-a")).total):toBe(2)
			expect(s.store.read("zone-a", "actor-a")):toBeNil()
			expect(Result.reason(s.store.unload("zone-a", "actor-a"))):toBe("not_loaded")
		end)

		it("drains fresh work at once and reports what the deadline left behind", function()
			local s = scene()
			s.store.load("zone-a", "actor-a")
			s.store.load("zone-a", "actor-b")
			s.store.submit("zone-a", "actor-a", "e1", { amount = 1 })
			s.store.submit("zone-a", "actor-b", "e1", { amount = 1 })
			local drained = s.store.drain(10)
			expect(drained.ok):toBe(true)
			expect(drained.flushed):toBe(2)
			expect(s.store.submit("zone-a", "actor-a", "e2", { amount = 1 }).reason):toBe("draining")
			expect(Result.reason(s.store.load("zone-b", "actor-a"))):toBe("draining")

			local down = scene()
			down.store.load("zone-a", "actor-a")
			down.store.submit("zone-a", "actor-a", "e1", { amount = 1 })
			down.fault = "refuse"
			local expired = down.store.drain(3)
			expect(expired.reason):toBe("deadline_exceeded")
			expect(expired.remaining):toBe(1)
			expect(down.writes):toBe(1)
		end)

		it("refuses damaged records and reads migrated ones", function()
			local s = scene({ ["zone-a/actor-a"] = { total = 9 } })
			expect(Result.reason(s.store.load("zone-a", "actor-a"))):toBe("record_invalid")
			local migrated = Host.configure<<Tally, Add>>({
				state = CONFIG.state,
				empty = CONFIG.empty,
				apply = CONFIG.apply,
				idLimit = CONFIG.idLimit,
				pendingLimit = CONFIG.pendingLimit,
				journalLimit = CONFIG.journalLimit,
				flushDelay = CONFIG.flushDelay,
				flushesPerStep = CONFIG.flushesPerStep,
				maxAttempts = CONFIG.maxAttempts,
				backoff = CONFIG.backoff,
				migrate = function(raw: unknown): unknown
					local row = Value.record(raw, { total = true }, true)
					if row == nil then
						return raw
					end
					return {
						schemaVersion = 1,
						zoneId = "zone-a",
						subjectId = "actor-a",
						revision = 0,
						state = { total = row.total },
						journal = {},
					}
				end,
			})
			local upgraded = scene(s.data, migrated)
			expect(Result.unwrap(upgraded.store.load("zone-a", "actor-a")).total):toBe(9)
			upgraded.store.submit("zone-a", "actor-a", "e1", { amount = 1 })
			expect(Result.unwrap(upgraded.store.flush("zone-a", "actor-a")).total):toBe(10)
			expect(stored(upgraded, "zone-a/actor-a").schemaVersion):toBe(1)
			local moved = scene({ ["zone-b/actor-a"] = s.data["zone-a/actor-a"] })
			expect(Result.reason(moved.store.load("zone-b", "actor-a"))):toBe("identity_mismatch")
		end)

		it("refuses a journal too short to prove an uncertain write", function()
			expect(function()
				Host.configure<<Tally, Add>>({
					state = CONFIG.state,
					empty = CONFIG.empty,
					apply = CONFIG.apply,
					idLimit = 32,
					pendingLimit = 5,
					journalLimit = 4,
					flushDelay = 5,
					flushesPerStep = 1,
					maxAttempts = 1,
					backoff = CONFIG.backoff,
				})
			end):toThrow("the zone journal must hold every pending event")
		end)
	end)
end
