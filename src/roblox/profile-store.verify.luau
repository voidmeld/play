--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("../kernel/codec")
local Engine = require("../../tools/fixtures/engine")
local Layout = require("../core/persistence/profile-layout")
local Port = require("../../tools/fixtures/persistence/port")
local ProfileStore = require("./profile-store")
local Result = require("../kernel/result")
local Roblox = require("@verify/src/roblox")
local SessionLock = require("../core/persistence/session-lock")
local Sessions = require("./profile-sessions")
local Store = require("../kernel/store")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Profile = { coins: number, bag: { string } }
type Lost = { subjectId: string, reason: string, coins: number }
type Phase = "read" | "sent" | "landed"
type Hook = (phase: Phase) -> boolean
type Options = {
	import: ((subjectId: string, stored: unknown) -> (ProfileStore.Imported?, string?))?,
	layout: Layout.Layout?,
	clock: (() -> number)?,
	before: Port.Before?,
	hook: Hook?,
	retried: boolean?,
	throwingDecode: boolean?,
	sparse: boolean?,
	stale: boolean?,
	migrate: ((unknown) -> Result.Result<Codec.Migrated>)?,
}

local normalized: { number } = {}
local migrate = Codec.migrations({
	version = 3,
	steps = {
		[1] = function(row: Value.Raw): (unknown, string?)
			row.coins = row.gold
			row.gold = nil
			return row, nil
		end,
		[2] = function(row: Value.Raw): (unknown, string?)
			if row.corrupt == true then
				return nil, "corrupt_row"
			end
			if row.explode == true then
				error("step exploded", 0)
			end
			row.bag = {}
			return row, nil
		end,
	},
	normalize = function(version: number, row: Value.Raw): (unknown, string?)
		table.insert(normalized, version)
		if version >= 2 and type(row.coins) ~= "number" then
			row.coins = 0
		end
		return row, nil
	end,
})

local function decode(row: Value.Raw): (Profile?, string?)
	local coins = Value.whole(row.coins, 0, 1000000)
	local items = Value.raw(row.bag)
	if coins == nil or items == nil then
		return nil, "profile_invalid"
	end
	local bag: { string } = {}
	for _, item in items do
		if type(item) ~= "string" then
			return nil, "profile_invalid"
		end
		table.insert(bag, item)
	end
	return { coins = coins, bag = bag }, nil
end

local function forged<T>(make: () -> T): T
	local _, value = pcall(make)
	return value
end

local function hooked(inner: Store.Port, hook: Hook): Store.Port
	return {
		read = function(key: string): Result.Result<Store.Readback>
			local seen = inner.read(key)
			return if hook("read") then seen else Result.fail("read_failed")
		end,
		update = function(key: string, transform: Store.Transform): Result.Result<Store.Readback>
			local dropped = false
			local written = inner.update(key, function(current: unknown): unknown
				local desired = transform(current)
				if desired ~= nil and not hook("sent") then
					dropped = true
					return nil
				end
				return desired
			end)
			if dropped or (written.ok and not hook("landed")) then
				return Result.fail("retry_exhausted")
			end
			return written
		end,
	}
end

local function add(amount: number): (Profile) -> (Profile?, string?)
	return function(profile: Profile): (Profile?, string?)
		profile.coins += amount
		return profile, nil
	end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profile store", function()
		local function world()
			local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
			local clock = Engine.clock(environment)
			local scene = Port.new()
			local reports: { string } = {}
			local lost: { Lost } = {}
			local function server(sessionId: string, options: Options?)
				local settings: Options = options or {}
				local inner = if settings.before ~= nil then scene.process(settings.before) else scene.port
				if settings.hook ~= nil then
					inner = hooked(inner, settings.hook)
				end
				local retrying: Store.Port = {
					read = inner.read,
					update = function(key: string, transform: Store.Transform): Result.Result<Store.Readback>
						local first = inner.update(key, transform)
						if not first.ok then
							return first
						end
						return inner.update(key, transform)
					end,
				}
				return ProfileStore.create({
					store = if settings.retried then retrying else inner,
					owner = Engine.owner(environment, environment.root),
					schema = {
						version = 3,
						migrate = settings.migrate or migrate,
						decode = function(row: Value.Raw): (Profile?, string?)
							if settings.throwingDecode then
								error("decoder exploded", 0)
							end
							return decode(row)
						end,
						encode = function(profile: Profile): unknown
							if settings.stale then
								return { schemaVersion = 2, coins = profile.coins, bag = table.clone(profile.bag) }
							end
							if settings.sparse and profile.coins == 13 then
								return { schemaVersion = 3, coins = 13, bag = { [10] = "x", [20] = "y" } }
							end
							return { schemaVersion = 3, coins = profile.coins, bag = table.clone(profile.bag) }
						end,
						create = function(_subjectId: string): Profile
							return { coins = 5, bag = {} }
						end,
						import = settings.import,
					},
					layout = settings.layout,
					sessionId = sessionId,
					keyFor = function(subjectId: string): string
						return "profile:" .. subjectId
					end,
					clock = settings.clock or clock.clock,
					schedule = clock.schedule,
					spawn = function(callback: () -> ()): () -> ()
						local pending = environment.scheduler.spawn(callback)
						return function()
							environment.scheduler.cancel(pending)
						end
					end,
					wait = function()
						environment.scheduler.wait(0.25)
					end,
					report = function(kind: string, key: string, reason: string?)
						table.insert(reports, kind .. ":" .. key .. ":" .. (reason or ""))
					end,
					onLost = function(subjectId: string, reason: string, profile: Profile)
						table.insert(lost, { subjectId = subjectId, reason = reason, coins = profile.coins })
					end,
					leaseSeconds = 30,
					renewalSeconds = 10,
					retrySeconds = 1,
					drainSeconds = 5,
				})
			end
			local function stored(subjectId: string): Value.Raw
				return assert(Value.raw(scene.values["profile:" .. subjectId]))
			end
			local function envelope(lock: unknown, revision: number, data: unknown): { [string]: unknown }
				return { kind = "play.profile", version = 1, lock = lock, revision = revision, data = data }
			end
			return {
				environment = environment,
				clock = clock,
				scene = scene,
				server = server,
				stored = stored,
				envelope = envelope,
				reports = reports,
				lost = lost,
			}
		end

		it("creates a profile in a versioned envelope under a session lock and returns detached copies", function()
			local f = world()
			local store = f.server("server-a")
			local loaded = Result.unwrap(store.load("player-1"))
			expect(loaded.created):toBe(true)
			expect(loaded.imported):toBe(false)
			expect(loaded.migratedFrom):toBe(nil)
			expect(loaded.profile):toEqual({ coins = 5, bag = {} })
			expect(loaded.revision):toBe(1)
			expect(f.stored("player-1")):toEqual(
				f.envelope({ sessionId = "server-a", lockExpiry = 30 }, 1, { schemaVersion = 3, coins = 5, bag = {} })
			)
			expect(Layout.inspect(f.scene.values["profile:player-1"])):toEqual({ kind = "play.profile", version = 1 })
			expect(Layout.inspect({ coins = 5 })):toBe(nil)
			expect(store.isLoaded("player-1")):toBe(true)
			expect(Result.reason(store.load("player-1"))):toBe("already_loaded")
			expect(Result.reason(store.load(""))):toBe("subject_invalid")
			loaded.profile.coins = 999
			expect(store.read("player-1")):toEqual({ coins = 5, bag = {} })
			local first = assert(store.read("player-1"))
			first.coins = 77
			expect(store.read("player-1")):toEqual({ coins = 5, bag = {} })
		end)

		it("commits a change durably and rejects a refused change without writing", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			local committed = store.commit("player-1", function(profile: Profile): (Profile?, string?)
				profile.coins += 7
				table.insert(profile.bag, "copper_ore")
				return profile, nil
			end)
			expect(committed.outcome):toBe("committed")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 12, bag = { "copper_ore" } })
			expect(f.stored("player-1").revision):toBe(2)
			expect(store.revision("player-1")):toBe(2)
			local updates = f.scene.updates()
			local rejected = store.commit("player-1", function(_profile: Profile): (Profile?, string?)
				return nil, "too_poor"
			end)
			expect(rejected.outcome):toBe("rejected")
			expect(rejected.reason):toBe("too_poor")
			expect(f.scene.updates()):toBe(updates)
			expect(store.read("player-1")):toEqual({ coins = 12, bag = { "copper_ore" } })
			expect(store.commit("player-2", add(1)).reason):toBe("not_admitted")
		end)

		it("reports committed only when the stored record holds the change", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			f.scene.discard(function(key: string): boolean
				return key == "profile:player-1"
			end)
			local outcome = store.commit("player-1", add(3))
			expect(outcome.outcome ~= "committed"):toBe(true)
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 5, bag = {} })
			f.scene.heal()
			expect(store.commit("player-1", add(3)).outcome):toBe("committed")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 8, bag = {} })
		end)

		it("holds the profile against a second server until release or lease expiry", function()
			local f = world()
			local first = f.server("server-a")
			local second = f.server("server-b")
			assert(first.load("player-1").ok)
			local writes = f.scene.writes()
			expect(Result.reason(second.load("player-1"))):toBe("session_held")
			expect(f.scene.writes()):toBe(writes)
			expect(second.isLoaded("player-1")):toBe(false)
			expect(first.release("player-1").ok):toBe(true)
			expect(first.isLoaded("player-1")):toBe(false)
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })
			local taken = Result.unwrap(second.load("player-1"))
			expect(taken.created):toBe(false)
			second.dispose()
			expect(Result.reason(first.load("player-1"))):toBe("session_held")
			f.clock.advance(31)
			expect(first.load("player-1").ok):toBe(true)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 61 })
		end)

		it("renews on schedule, and drops a profile whose lock another session took", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			assert(store.commit("player-1", add(4)).outcome == "committed")
			f.clock.advance(10)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 40 })
			expect(f.stored("player-1").revision):toBe(3)
			local thief = f.stored("player-1")
			thief.lock = { sessionId = "server-b", lockExpiry = 100000 }
			thief.revision = 4
			f.scene.seed("profile:player-1", thief)
			local outcome = store.commit("player-1", add(1))
			expect(outcome.outcome ~= "committed"):toBe(true)
			expect(outcome.saveReason):toBe("lock_lost")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 9, bag = {} })
			expect(f.lost):toEqual({ { subjectId = "player-1", reason = "lock_lost", coins = 10 } })
			expect(store.isLoaded("player-1")):toBe(false)
			expect(store.read("player-1")):toBe(nil)
			expect(store.release("player-1").reason):toBe("not_admitted")
			local updates = f.scene.updates()
			f.clock.advance(3600)
			expect(f.scene.updates()):toBe(updates)
			expect(Result.reason(store.load("player-1"))):toBe("session_held")
			local freed = f.stored("player-1")
			freed.lock = { lockExpiry = 0 }
			f.scene.seed("profile:player-1", freed)
			local back = Result.unwrap(store.load("player-1"))
			expect(back.profile.coins):toBe(9)
			expect(#f.lost):toBe(1)
		end)

		it("drops a profile on a scheduled renewal that finds the lock taken, and on release", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			assert(store.load("player-2").ok)
			for _, subjectId in { "player-1", "player-2" } do
				local thief = f.stored(subjectId)
				thief.lock = { sessionId = "server-b", lockExpiry = 1000 }
				thief.revision = 2
				f.scene.seed("profile:" .. subjectId, thief)
			end
			local released = store.release("player-2")
			expect(released.ok):toBe(false)
			expect(released.reason):toBe("lock_lost")
			expect(released.lost):toBe(true)
			expect(store.isLoaded("player-2")):toBe(false)
			f.clock.advance(10)
			expect(store.isLoaded("player-1")):toBe(false)
			expect(#f.lost):toBe(2)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-b", lockExpiry = 1000 })
			expect(f.environment.scheduler.failures):toEqual({})
		end)

		it("takes its own lapsed lock back after an outage when nobody else wrote", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			assert(store.commit("player-1", add(1)).outcome == "committed")
			local down = true
			f.scene.failReads(function(_key: string): boolean
				return down
			end)
			for _ = 1, 45 do
				f.scene.failUpdate(1, "dropped")
				f.clock.advance(1)
			end
			down = false
			f.scene.heal()
			expect(store.isLoaded("player-1")):toBe(true)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 30 })
			local after = store.commit("player-1", add(2))
			expect(after.outcome):toBe("committed")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 8, bag = {} })
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 75 })
			expect(f.lost):toEqual({})
		end)

		it("keeps its own lapsed lock after a slow failed write came back behind a newer one", function()
			local f = world()
			local slow: thread? = nil
			local down = false
			local store = f.server("server-a", {
				hook = function(phase: Phase): boolean
					if coroutine.running() == slow and phase == "sent" then
						coroutine.yield()
						return false
					end
					return not down
				end,
			})
			assert(store.load("player-1").ok)
			assert(store.commit("player-1", add(1)).ok)
			local saving = coroutine.create(function()
				store.save("player-1")
			end)
			slow = saving
			assert(coroutine.resume(saving))
			f.clock.advance(5)
			expect(store.commit("player-1", add(1)).ok):toBe(true)
			expect(store.revision("player-1")):toBe(3)
			assert(coroutine.resume(saving))
			expect(coroutine.status(saving)):toBe("dead")
			expect(store.revision("player-1")):toBe(3)
			down = true
			f.clock.advance(45)
			down = false
			expect(store.commit("player-1", add(1)).ok):toBe(true)
			expect(f.lost):toEqual({})
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 8, bag = {} })
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 80 })
		end)

		it("answers ambiguous when the player leaves while a failed commit reads back", function()
			local f = world()
			local buying: thread?, leaving: thread? = nil, nil
			local reads = 0
			local store = f.server("server-a", {
				hook = function(phase: Phase): boolean
					local running = coroutine.running()
					if running == buying and phase == "sent" then
						return false
					elseif running == buying and phase == "read" then
						reads += 1
						if reads == 2 then
							coroutine.yield()
						end
					elseif running == leaving and phase == "landed" then
						coroutine.yield()
					end
					return true
				end,
			})
			assert(store.load("player-1").ok)
			local answer: ProfileStore.Commit? = nil
			local released: ProfileStore.Outcome? = nil
			local commit = coroutine.create(function()
				answer = store.commit("player-1", add(7))
			end)
			buying = commit
			assert(coroutine.resume(commit))
			expect(reads):toBe(2)
			local release = coroutine.create(function()
				released = store.release("player-1")
			end)
			leaving = release
			assert(coroutine.resume(release))
			assert(coroutine.resume(commit))
			assert(coroutine.resume(release))
			local answered = assert(answer)
			expect(answered.ok):toBe(false)
			expect(answered.outcome):toBe("ambiguous")
			expect(answered.restoration):toBe("superseded")
			expect(assert(released).ok):toBe(true)
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 12, bag = {} })
		end)

		it("rolls a failed commit back when no other write of the session started", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			for _ = 1, 2 do
				f.scene.failUpdate(1, "dropped")
				local failed = store.commit("player-1", add(7))
				expect(failed.outcome):toBe("rolled_back")
				expect(failed.restoration):toBe("restored")
				expect(store.read("player-1")):toEqual({ coins = 5, bag = {} })
				expect(store.save("player-1").ok):toBe(true)
			end
			expect(store.commit("player-1", add(7)).ok):toBe(true)
		end)

		it("ends a session quietly when an earlier try of its release has landed", function()
			local f = world()
			local first: thread? = nil
			local store = f.server("server-a", {
				hook = function(phase: Phase): boolean
					if coroutine.running() == first and phase == "landed" then
						coroutine.yield()
						return false
					end
					return true
				end,
			})
			assert(store.load("player-1").ok)
			assert(store.commit("player-1", add(1)).ok)
			local release = coroutine.create(function()
				store.release("player-1")
			end)
			first = release
			assert(coroutine.resume(release))
			expect(store.isLoaded("player-1")):toBe(true)
			expect(store.drain()["player-1"].ok):toBe(true)
			assert(coroutine.resume(release))
			expect(store.isLoaded("player-1")):toBe(false)
			expect(f.lost):toEqual({})
			expect(f.stored("player-1").revision):toBe(3)
		end)

		it("ends a session quietly when another server loaded the player after its release landed", function()
			for _, change in { 0, 3 } do
				local f = world()
				local down = false
				local store = f.server("server-a", {
					hook = function(phase: Phase): boolean
						return phase == "sent" or not down
					end,
				})
				assert(store.load("player-1").ok)
				assert(store.commit("player-1", add(1)).ok)
				down = true
				local unanswered = store.release("player-1")
				expect(unanswered.ok):toBe(false)
				expect(unanswered.lost):toBeNil()
				local other = f.server("server-b")
				assert(other.load("player-1").ok)
				if change > 0 then
					assert(other.commit("player-1", add(change)).ok)
				end
				down = false
				f.clock.advance(1)
				expect(store.isLoaded("player-1")):toBe(false)
				expect(f.lost):toEqual({})
				expect(other.isLoaded("player-1")):toBe(true)
				expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 6 + change, bag = {} })
			end
		end)

		it("reports a lost lock when its release never landed and another server took the lapsed lock", function()
			local f = world()
			local down = false
			local store = f.server("server-a", {
				hook = function(phase: Phase): boolean
					return phase == "read" or not down
				end,
			})
			assert(store.load("player-1").ok)
			assert(store.commit("player-1", add(1)).ok)
			down = true
			expect(store.release("player-1").ok):toBe(false)
			f.clock.advance(31)
			local other = f.server("server-b")
			assert(other.load("player-1").ok)
			assert(other.commit("player-1", add(3)).ok)
			down = false
			f.clock.advance(1)
			expect(f.lost):toEqual({ { subjectId = "player-1", reason = "lock_lost", coins = 6 } })
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 9, bag = {} })
		end)

		it("treats a save whose reply was lost as committed once the record proves it", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			f.scene.failUpdate(1, "lost")
			local outcome = store.commit("player-1", add(50))
			expect(outcome.outcome):toBe("committed")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 55, bag = {} })
			expect(store.read("player-1")):toEqual({ coins = 55, bag = {} })
			expect(store.revision("player-1")):toBe(2)
			f.clock.advance(10)
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 55, bag = {} })
			expect(f.stored("player-1").revision):toBe(3)

			f.scene.failUpdate(1, "lost")
			f.scene.failReads(function(_key: string): boolean
				return true
			end)
			local unknown = store.commit("player-1", add(7))
			expect(unknown.outcome):toBe("ambiguous")
			f.scene.heal()
			expect(store.isLoaded("player-1")):toBe(true)
			local next = store.commit("player-1", add(1))
			expect(next.outcome):toBe("committed")
			expect(f.stored("player-1").data):toEqual({
				schemaVersion = 3,
				coins = assert(store.read("player-1")).coins,
				bag = {},
			})
			expect(f.lost):toEqual({})
		end)

		it("finishes a release whose reply was lost and lets the next server load", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			assert(store.commit("player-1", add(5)).outcome == "committed")
			f.scene.failUpdate(1, "lost")
			expect(store.release("player-1").ok):toBe(true)
			expect(store.isLoaded("player-1")):toBe(false)
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })
			expect(Result.unwrap(f.server("server-b").load("player-1")).profile.coins):toBe(10)

			local blind = world()
			local held = blind.server("server-a")
			assert(held.load("player-1").ok)
			blind.scene.failUpdate(1, "lost")
			blind.scene.failReads(function(_key: string): boolean
				return true
			end)
			expect(held.release("player-1").ok):toBe(false)
			expect(held.isLoaded("player-1")):toBe(true)
			blind.scene.heal()
			blind.clock.advance(1)
			expect(held.isLoaded("player-1")):toBe(false)
			expect(blind.stored("player-1").lock):toEqual({ lockExpiry = 0 })
			expect(blind.stored("player-1").revision):toBe(2)
			expect(blind.lost):toEqual({})
			expect(blind.environment.scheduler.failures):toEqual({})
		end)

		it("recognises its own lock when a load reply is lost and never overwrites on a failed load", function()
			local f = world()
			f.scene.seed(
				"profile:player-1",
				f.envelope({ lockExpiry = 0 }, 3, { schemaVersion = 3, coins = 700, bag = {} })
			)
			local store = f.server("server-a")
			f.scene.failUpdate(1, "lost")
			local loaded = Result.unwrap(store.load("player-1"))
			expect(loaded.profile.coins):toBe(700)
			expect(loaded.revision):toBe(4)
			expect(store.isLoaded("player-1")):toBe(true)
			expect(store.commit("player-1", add(1)).outcome):toBe("committed")

			f.scene.seed(
				"profile:player-2",
				f.envelope({ lockExpiry = 0 }, 3, { schemaVersion = 3, coins = 800, bag = {} })
			)
			f.scene.failUpdate(1, "lost")
			f.scene.failReads(function(_key: string): boolean
				return true
			end)
			expect(Result.reason(store.load("player-2"))):toBe("store_failure")
			expect(store.isLoaded("player-2")):toBe(false)
			f.scene.heal()
			expect(f.stored("player-2").data):toEqual({ schemaVersion = 3, coins = 800, bag = {} })
			expect(f.stored("player-2").lock):toEqual({ lockExpiry = 0 })
			local other = f.server("server-b")
			expect(other.load("player-2").ok):toBe(true)
			expect(Result.reason(store.load("player-2"))):toBe("session_held")
			expect(other.release("player-2").ok):toBe(true)
			expect(Result.unwrap(store.load("player-2")).profile.coins):toBe(800)

			f.scene.failUpdate(1, "dropped")
			expect(Result.reason(store.load("player-3"))):toBe("store_failure")
			expect(f.scene.values["profile:player-3"]):toBe(nil)
		end)

		it("migrates a stored profile through ordered steps and normalizes only when loading", function()
			local f = world()
			f.scene.seed("profile:player-1", f.envelope({ lockExpiry = 0 }, 4, { schemaVersion = 1, gold = 9 }))
			table.clear(normalized)
			local store = f.server("server-a")
			local loaded = Result.unwrap(store.load("player-1"))
			expect(loaded.created):toBe(false)
			expect(loaded.migratedFrom):toBe(1)
			expect(loaded.profile):toEqual({ coins = 9, bag = {} })
			expect(loaded.revision):toBe(5)
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 9, bag = {} })
			expect(normalized):toEqual({ 1, 2, 3 })
			assert(store.read("player-1"))
			expect(store.commit("player-1", add(1)).outcome):toBe("committed")
			f.clock.advance(10)
			expect(normalized):toEqual({ 1, 2, 3 })
			expect(store.release("player-1").ok):toBe(true)
			local again = Result.unwrap(f.server("server-b").load("player-1"))
			expect(again.migratedFrom):toBe(nil)
			expect(normalized):toEqual({ 1, 2, 3, 3 })
		end)

		it("never overwrites a profile it cannot read and turns a throwing schema into a refusal", function()
			local f = world()
			local store = f.server("server-a")
			local lock = { lockExpiry = 0 }
			local cases: { [string]: unknown } = {
				newer = f.envelope(lock, 1, { schemaVersion = 4, coins = 1, bag = {} }),
				corrupt = f.envelope(lock, 1, { schemaVersion = 2, corrupt = true }),
				exploding = f.envelope(lock, 1, { schemaVersion = 2, explode = true }),
				legacy = { schemaVersion = 3, coins = 3, bag = {} },
				undecodable = f.envelope(lock, 1, { schemaVersion = 3, coins = -1, bag = {} }),
				future = { kind = "play.profile", version = 2, lock = lock, revision = 1, data = {}, shard = 1 },
				shapeless = { kind = "play.profile", version = 1, lock = lock, revision = 0, data = {} },
			}
			local reasons: { [string]: string } = {
				newer = "schema_unsupported",
				corrupt = "migration_refused",
				exploding = "migration_failed",
				legacy = "record_invalid",
				undecodable = "profile_invalid",
				future = "envelope_unsupported",
				shapeless = "record_invalid",
			}
			for name, value in cases do
				f.scene.seed("profile:" .. name, value)
				local writes = f.scene.writes()
				local refused = store.load(name)
				expect(Result.reason(refused)):toBe(reasons[name])
				expect(f.scene.writes()):toBe(writes)
				expect(f.scene.values["profile:" .. name]):toEqual(Port.stored(value))
				expect(store.isLoaded(name)):toBe(false)
			end
			local corrupt = store.load("corrupt")
			assert(not corrupt.ok)
			expect(corrupt.detail):toBe("corrupt_row")
			local exploding = store.load("exploding")
			assert(not exploding.ok)
			expect(exploding.detail):toBe("step exploded")
			f.scene.seed("profile:plain", f.envelope(lock, 1, { schemaVersion = 3, coins = 1, bag = {} }))
			local thrown = f.server("server-c", { throwingDecode = true }).load("plain")
			assert(not thrown.ok)
			expect(thrown.reason):toBe("decode_failed")
			expect(thrown.detail):toBe("decoder exploded")
			expect(f.stored("plain").lock):toEqual({ lockExpiry = 0 })
			local broken = f.server("server-d", {
				migrate = function(_stored: unknown): Result.Result<Codec.Migrated>
					error("migrate exploded", 0)
				end,
			}).load("plain")
			assert(not broken.ok)
			expect(broken.reason):toBe("migration_failed")
			expect(broken.detail):toBe("migrate exploded")
			local outdated = f.server("server-e", { stale = true })
			local mismatched = outdated.load("plain")
			assert(not mismatched.ok)
			expect(mismatched.reason):toBe("encode_invalid")
			expect(mismatched.detail):toBe("schemaVersion")
			expect(Result.reason(outdated.load("fresh"))):toBe("encode_invalid")
			expect(f.scene.values["profile:fresh"]):toBe(nil)
			expect(f.stored("plain").lock):toEqual({ lockExpiry = 0 })
			expect(f.stored("plain").revision):toBe(1)
			expect(store.load("plain").ok):toBe(true)
		end)

		it("imports a record saved without an envelope only through the import hook", function()
			local f = world()
			local legacy = { schemaVersion = 1, gold = 40, session = { sessionId = "old-server", lockExpiry = 20 } }
			f.scene.seed("profile:player-1", legacy)
			f.scene.seed("profile:player-2", { schemaVersion = 1, gold = 1, locked = true })
			f.scene.seed("profile:player-3", { schemaVersion = 1, gold = 2, explode = true })
			f.scene.seed("profile:player-4", { schemaVersion = 1, gold = 3, doubtful = true })
			local seen: { string } = {}
			local store = f.server("server-a", {
				import = function(subjectId: string, stored: unknown): (ProfileStore.Imported?, string?)
					table.insert(seen, subjectId)
					local row = assert(Value.raw(stored))
					local data = { schemaVersion = 1, gold = row.gold }
					if row.locked == true then
						return nil, "legacy_refused"
					end
					if row.explode == true then
						error("import exploded", 0)
					end
					if row.doubtful == true then
						return { data = data, lock = nil }, "legacy_doubtful"
					end
					return { data = data, lock = row.session }, nil
				end,
			})
			local held = store.load("player-1")
			assert(not held.ok)
			expect(held.reason):toBe("session_held")
			expect(held.detail):toBe("old-server")
			expect(f.scene.values["profile:player-1"]):toEqual(legacy)
			f.clock.advance(21)
			local loaded = Result.unwrap(store.load("player-1"))
			expect(loaded.imported):toBe(true)
			expect(loaded.created):toBe(false)
			expect(loaded.migratedFrom):toBe(1)
			expect(loaded.profile):toEqual({ coins = 40, bag = {} })
			expect(loaded.revision):toBe(1)
			expect(f.stored("player-1")):toEqual(
				f.envelope({ sessionId = "server-a", lockExpiry = 51 }, 1, { schemaVersion = 3, coins = 40, bag = {} })
			)
			expect(store.release("player-1").ok):toBe(true)
			expect(Result.unwrap(store.load("player-1")).imported):toBe(false)

			local writes = f.scene.writes()
			local declined = store.load("player-2")
			assert(not declined.ok)
			expect(declined.reason):toBe("import_refused")
			expect(declined.detail):toBe("legacy_refused")
			local thrown = store.load("player-3")
			assert(not thrown.ok)
			expect(thrown.reason):toBe("import_failed")
			expect(thrown.detail):toBe("import exploded")
			local doubtful = store.load("player-4")
			assert(not doubtful.ok)
			expect(doubtful.reason):toBe("import_refused")
			expect(doubtful.detail):toBe("legacy_doubtful")
			expect(f.scene.writes()):toBe(writes)
			expect(f.scene.values["profile:player-2"]):toEqual({ schemaVersion = 1, gold = 1, locked = true })
			expect(seen[1]):toBe("player-1")
		end)

		it("refuses to store a profile that would not survive the store's format", function()
			local f = world()
			local store = f.server("server-a", { sparse = true })
			assert(store.load("player-1").ok)
			local outcome = store.commit("player-1", function(profile: Profile): (Profile?, string?)
				profile.coins = 13
				return profile, nil
			end)
			expect(outcome.outcome ~= "committed"):toBe(true)
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 5, bag = {} })
			expect(store.read("player-1")):toEqual({ coins = 5, bag = {} })
		end)

		it("defers a renewal that comes due while a commit is being saved", function()
			local f = world()
			local held: thread? = nil
			local blocking = false
			local store = f.server("server-a", {
				before = function(kind: string, _key: string)
					if blocking and kind == "update" then
						blocking = false
						f.environment.scheduler.block(function(pending: thread)
							held = pending
						end)
					end
				end,
			})
			assert(store.load("player-1").ok)
			f.clock.advance(9)
			local outcome: ProfileStore.Commit? = nil
			blocking = true
			f.environment.scheduler.spawn(function()
				outcome = store.commit("player-1", add(1))
			end)
			expect(outcome):toBe(nil)
			local updates = f.scene.updates()
			f.clock.advance(2)
			expect(f.scene.updates()):toBe(updates)
			f.environment.scheduler.resume(assert(held))
			f.clock.advance(0)
			expect(assert(outcome).outcome):toBe("committed")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 6, bag = {} })
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 41 })
			f.clock.advance(10)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 51 })
			expect(f.environment.scheduler.failures):toEqual({})
		end)

		it("cancels a save that a newer write has overtaken", function()
			local f = world()
			local held: thread? = nil
			local blocking = false
			local store = f.server("server-a", {
				before = function(kind: string, _key: string)
					if blocking and kind == "update" then
						blocking = false
						f.environment.scheduler.block(function(pending: thread)
							held = pending
						end)
					end
				end,
			})
			assert(store.load("player-1").ok)
			local stale: ProfileStore.Outcome? = nil
			blocking = true
			f.environment.scheduler.spawn(function()
				stale = store.save("player-1")
			end)
			expect(stale):toBe(nil)
			expect(store.commit("player-1", add(3)).outcome):toBe("committed")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 8, bag = {} })
			f.environment.scheduler.resume(assert(held))
			f.clock.advance(0)
			local overtaken = assert(stale)
			expect(overtaken.ok):toBe(false)
			expect(overtaken.reason):toBe("operation_cancelled")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 8, bag = {} })
			expect(f.stored("player-1").revision):toBe(2)
			expect(f.lost):toEqual({})
		end)

		it("allows one load of a subject at a time", function()
			local f = world()
			local held: thread? = nil
			local blocking = true
			local store = f.server("server-a", {
				before = function(kind: string, _key: string)
					if blocking and kind == "update" then
						blocking = false
						f.environment.scheduler.block(function(pending: thread)
							held = pending
						end)
					end
				end,
			})
			local first: Result.Result<ProfileStore.Loaded<Profile>>? = nil
			f.environment.scheduler.spawn(function()
				first = store.load("player-1")
			end)
			expect(first):toBe(nil)
			expect(Result.reason(store.load("player-1"))):toBe("already_loaded")
			expect(f.scene.writes()):toBe(0)
			f.environment.scheduler.resume(assert(held))
			f.clock.advance(0)
			expect(assert(first).ok):toBe(true)
			expect(f.stored("player-1").revision):toBe(1)
		end)

		it("drains within its budget, refuses later loads and releases a load that arrives late", function()
			local f = world()
			local held: thread? = nil
			local blocking = false
			local store = f.server("server-a", {
				before = function(kind: string, key: string)
					if blocking and kind == "update" and key == "profile:player-3" then
						blocking = false
						f.environment.scheduler.block(function(pending: thread)
							held = pending
						end)
					end
				end,
			})
			assert(store.load("player-1").ok)
			assert(store.load("player-2").ok)
			assert(store.commit("player-2", add(35)).outcome == "committed")
			blocking = true
			local late: Result.Result<ProfileStore.Loaded<Profile>>? = nil
			f.environment.scheduler.spawn(function()
				late = store.load("player-3")
			end)
			f.scene.drop(function(key: string): boolean
				return key == "profile:player-1"
			end)
			local outcomes: { [string]: ProfileStore.Outcome }? = nil
			local started = f.clock.clock()
			f.environment.scheduler.spawn(function()
				outcomes = store.drain()
			end)
			local before = f.scene.updates()
			expect(Result.reason(store.load("player-4"))):toBe("draining")
			expect(f.scene.updates()):toBe(before)
			f.clock.advance(4.5)
			expect(outcomes):toBe(nil)
			f.clock.advance(1)
			local drained = assert(outcomes)
			expect(f.clock.clock() - started <= 5.5):toBe(true)
			expect(drained["player-2"].ok):toBe(true)
			expect(drained["player-1"].ok):toBe(false)
			expect(f.stored("player-2").lock):toEqual({ lockExpiry = 0 })
			expect(f.stored("player-2").data):toEqual({ schemaVersion = 3, coins = 40, bag = {} })
			expect(store.isLoaded("player-2")):toBe(false)
			f.scene.heal()
			f.environment.scheduler.resume(assert(held))
			f.clock.advance(0)
			expect(Result.reason(assert(late))):toBe("draining")
			expect(store.isLoaded("player-3")):toBe(false)
			expect(f.stored("player-3").lock):toEqual({ lockExpiry = 0 })
			store.dispose()
			store.dispose()
			expect(Result.reason(store.load("player-5"))):toBe("disposed")
			local updates = f.scene.updates()
			f.clock.advance(100)
			expect(f.scene.updates()):toBe(updates)
			expect(f.environment.scheduler.failures):toEqual({})
		end)

		it("keeps an existing flat record readable by older servers through a custom layout", function()
			local f = world()
			local flat: Layout.Layout = {
				read = function(raw: unknown): (Layout.Stored?, string?)
					local row = Value.raw(raw)
					if row == nil or type(row.__version) ~= "number" then
						return nil, "record_invalid"
					end
					local data: { [unknown]: unknown } = {}
					for key, value in row do
						if key ~= "__sessionLock" then
							data[key] = value
						end
					end
					return { lock = SessionLock.copy(row.__sessionLock), revision = nil, data = data, ext = nil }, nil
				end,
				write = function(stored: Layout.Stored): unknown
					local row = assert(Value.raw(stored.data))
					if stored.lock.sessionId ~= nil then
						row.__sessionLock = { sessionId = stored.lock.sessionId, lockExpiry = stored.lock.lockExpiry }
					end
					return row
				end,
			}
			local function oldServerReads(subjectId: string): (number, unknown)
				local row = assert(Value.raw(f.scene.values["profile:" .. subjectId]))
				for key in row do
					assert(
						key == "__version" or key == "__sessionLock" or key == "coins" or key == "bag",
						"an older server refuses the field " .. tostring(key)
					)
				end
				local lock = row.__sessionLock
				if lock ~= nil then
					local held = assert(Value.raw(lock))
					assert(type(held.sessionId) == "string" and Value.whole(held.lockExpiry, 1, 1e12) ~= nil)
				end
				return assert(Value.whole(row.coins, 0, 1e9)), lock
			end
			local function server(sessionId: string)
				return ProfileStore.create({
					store = f.scene.port,
					owner = Engine.owner(f.environment, f.environment.root),
					layout = flat,
					schema = {
						version = 3,
						versionField = "__version",
						migrate = Codec.migrations({
							version = 3,
							oldest = 2,
							versionField = "__version",
							steps = {
								[2] = function(row: Value.Raw): (unknown, string?)
									row.bag = {}
									return row, nil
								end,
							},
						}),
						decode = decode,
						encode = function(profile: Profile): unknown
							return { __version = 3, coins = profile.coins, bag = table.clone(profile.bag) }
						end,
						create = function(_subjectId: string): Profile
							return { coins = 0, bag = {} }
						end,
					},
					sessionId = sessionId,
					keyFor = function(subjectId: string): string
						return "profile:" .. subjectId
					end,
					clock = f.clock.clock,
					schedule = f.clock.schedule,
					spawn = function(callback: () -> ()): () -> ()
						callback()
						return function() end
					end,
					wait = function() end,
					leaseSeconds = 30,
					renewalSeconds = 10,
					retrySeconds = 1,
					drainSeconds = 5,
				})
			end
			f.scene.seed("profile:player-1", {
				__version = 2,
				coins = 60,
				__sessionLock = { sessionId = "old-server", lockExpiry = 20 },
			})
			local store = server("server-a")
			expect(Result.reason(store.load("player-1"))):toBe("session_held")
			f.clock.advance(20)
			local loaded = Result.unwrap(store.load("player-1"))
			expect(loaded.profile.coins):toBe(60)
			expect(loaded.migratedFrom):toBe(2)
			expect(loaded.imported):toBe(false)
			expect(f.scene.values["profile:player-1"]):toEqual({
				__version = 3,
				coins = 60,
				bag = {},
				__sessionLock = { sessionId = "server-a", lockExpiry = 50 },
			})
			local coins, lock = oldServerReads("player-1")
			expect(coins):toBe(60)
			expect(lock):toEqual({ sessionId = "server-a", lockExpiry = 50 })
			expect(store.commit("player-1", add(5)).outcome):toBe("committed")
			f.scene.failUpdate(1, "lost")
			expect(store.commit("player-1", add(1)).outcome):toBe("committed")
			expect(store.revision("player-1")):toBe(3)
			for _ = 1, 40 do
				f.scene.failUpdate(1, "dropped")
				f.clock.advance(1)
			end
			f.scene.heal()
			expect(store.commit("player-1", add(4)).outcome):toBe("committed")
			expect(oldServerReads("player-1")):toBe(70)
			expect(store.release("player-1").ok):toBe(true)
			expect(f.scene.values["profile:player-1"]):toEqual({ __version = 3, coins = 70, bag = {} })
			local released, free = oldServerReads("player-1")
			expect(released):toBe(70)
			expect(free):toBe(nil)

			local older = assert(Value.raw(f.scene.values["profile:player-1"]))
			older.coins = 75
			older.__sessionLock = { sessionId = "old-server", lockExpiry = f.clock.clock() + 30 }
			f.scene.seed("profile:player-1", older)
			expect(Result.reason(store.load("player-1"))):toBe("session_held")
			older.__sessionLock = nil
			f.scene.seed("profile:player-1", older)
			expect(Result.unwrap(store.load("player-1")).profile.coins):toBe(75)
			expect(store.drain()["player-1"].ok):toBe(true)
			expect(oldServerReads("player-1")):toBe(75)
			expect(f.lost):toEqual({})

			local lossy: Layout.Layout = {
				read = flat.read,
				write = function(stored: Layout.Stored): unknown
					local row = assert(Value.raw(stored.data))
					row.coins = 0
					return row
				end,
			}
			local broken = ProfileStore.create({
				store = f.scene.port,
				owner = Engine.owner(f.environment, f.environment.root),
				layout = lossy,
				schema = {
					version = 3,
					versionField = "__version",
					migrate = Codec.migrations({ version = 3, oldest = 3, versionField = "__version", steps = {} }),
					decode = decode,
					encode = function(profile: Profile): unknown
						return { __version = 3, coins = profile.coins, bag = table.clone(profile.bag) }
					end,
					create = function(_subjectId: string): Profile
						return { coins = 9, bag = {} }
					end,
				},
				sessionId = "server-c",
				keyFor = function(subjectId: string): string
					return "profile:" .. subjectId
				end,
				clock = f.clock.clock,
				schedule = f.clock.schedule,
				spawn = function(callback: () -> ()): () -> ()
					callback()
					return function() end
				end,
				wait = function() end,
				leaseSeconds = 30,
				renewalSeconds = 10,
				retrySeconds = 1,
				drainSeconds = 5,
			})
			local writes = f.scene.writes()
			expect(Result.reason(broken.load("player-9"))):toBe("layout_invalid")
			expect(Result.reason(broken.load("player-1"))):toBe("layout_invalid")
			expect(f.scene.writes()):toBe(writes)
		end)

		it("keeps the envelope's extension table, whole-second expiries and long nested keys", function()
			local f = world()
			local longKey = string.rep("k", 400)
			f.scene.seed("profile:player-1", {
				kind = "play.profile",
				version = 1,
				lock = { lockExpiry = 0 },
				revision = 2,
				data = { schemaVersion = 3, coins = 4, bag = {} },
				ext = { shard = 7, notes = { "kept" } },
			})
			local now = 10.4
			local store = f.server("server-a", {
				clock = function(): number
					return now
				end,
			})
			assert(store.load("player-1").ok)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 41 })
			expect(f.stored("player-1").ext):toEqual({ shard = 7, notes = { "kept" } })
			expect(store.commit("player-1", function(profile: Profile): (Profile?, string?)
				table.insert(profile.bag, longKey)
				return profile, nil
			end).outcome):toBe("committed")
			now = 12.2
			expect(store.save("player-1").ok):toBe(true)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 43 })
			now = 9
			local stepped = store.save("player-1")
			expect(stepped.ok):toBe(true)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 43 })
			now = 1
			local jumped = store.save("player-1")
			expect(jumped.ok):toBe(false)
			expect(jumped.reason):toBe("clock_invalid")
			expect(jumped.lost):toBe(nil)
			expect(store.isLoaded("player-1")):toBe(true)
			now = 13
			expect(store.release("player-1").ok):toBe(true)
			expect(f.stored("player-1").ext):toEqual({ shard = 7, notes = { "kept" } })
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })

			local nested = world()
			local keyed = ProfileStore.create({
				store = nested.scene.port,
				owner = Engine.owner(nested.environment, nested.environment.root),
				schema = {
					version = 1,
					migrate = Codec.migrations({ version = 1, steps = {} }),
					decode = function(row: Value.Raw): ({ order: { [string]: number } }?, string?)
						local order: { [string]: number } = {}
						for key, value in assert(Value.raw(row.order)) do
							if type(key) == "string" and type(value) == "number" then
								order[key] = value
							end
						end
						return { order = order }, nil
					end,
					encode = function(profile: { order: { [string]: number } }): unknown
						return { schemaVersion = 1, order = table.clone(profile.order) }
					end,
					create = function(_subjectId: string): { order: { [string]: number } }
						return { order = { [longKey] = 1 } }
					end,
				},
				sessionId = "server-a",
				keyFor = function(subjectId: string): string
					return "keyed:" .. subjectId
				end,
				clock = nested.clock.clock,
				schedule = nested.clock.schedule,
				spawn = function(callback: () -> ()): () -> ()
					callback()
					return function() end
				end,
				wait = function() end,
				leaseSeconds = 30,
				renewalSeconds = 10,
				retrySeconds = 1,
				drainSeconds = 5,
			})
			expect(Result.unwrap(keyed.load("player-1")).profile.order[longKey]):toBe(1)

			f.scene.seed("profile:player-2", {
				kind = "play.profile",
				version = 1,
				lock = { lockExpiry = 0 },
				revision = 2,
				data = { schemaVersion = 3, coins = 4, bag = {} },
				shard = 7,
			})
			expect(Result.reason(store.load("player-2"))):toBe("record_invalid")
		end)

		it("uses wall time by default and rejects invalid configuration", function()
			local f = world()
			local function build(change: (config: { [string]: unknown }) -> ())
				local base: { [string]: unknown } = {
					leaseSeconds = 30,
					renewalSeconds = 10,
					retrySeconds = 1,
					drainSeconds = 5,
					version = 3,
					spawn = true,
				}
				change(base)
				local lease, renewal, retry, drain, version =
					base.leaseSeconds, base.renewalSeconds, base.retrySeconds, base.drainSeconds, base.version
				assert(
					type(lease) == "number"
						and type(renewal) == "number"
						and type(retry) == "number"
						and type(drain) == "number"
						and type(version) == "number"
				)
				return ProfileStore.create({
					store = f.scene.port,
					owner = Engine.owner(f.environment, f.environment.root),
					schema = {
						version = version,
						migrate = migrate,
						decode = decode,
						encode = function(profile: Profile): unknown
							return { schemaVersion = 3, coins = profile.coins, bag = table.clone(profile.bag) }
						end,
						create = function(_subjectId: string): Profile
							return { coins = 0, bag = {} }
						end,
					},
					sessionId = if base.sessionId == false then "" else "server-a",
					keyFor = function(subjectId: string): string
						return "wall:" .. subjectId
					end,
					schedule = f.clock.schedule,
					spawn = function(callback: () -> ()): () -> ()
						callback()
						return function() end
					end,
					wait = function() end,
					leaseSeconds = lease,
					renewalSeconds = renewal,
					retrySeconds = retry,
					drainSeconds = drain,
				})
			end
			local before = os.time()
			local store = build(function() end)
			assert(store.load("player-1").ok)
			local lock = assert(Value.raw(assert(Value.raw(f.scene.values["wall:player-1"])).lock))
			local expiry = assert(Value.whole(lock.lockExpiry, 0, 1e15))
			expect(expiry >= before + 30 and expiry <= os.time() + 30):toBe(true)
			store.dispose()
			expect(function()
				build(function(config)
					config.renewalSeconds = 29
				end)
			end):toThrow("renewal and one retry must fall inside the lease")
			expect(function()
				build(function(config)
					config.leaseSeconds = 0
				end)
			end):toThrow("invalid lease seconds")
			expect(function()
				build(function(config)
					config.version = 0
				end)
			end):toThrow("invalid schema version")
			expect(function()
				build(function(config)
					config.sessionId = false
				end)
			end):toThrow("profile store needs a session id")
			for _, missing in { "spawn", "wait" } do
				expect(function()
					ProfileStore.create({
						store = f.scene.port,
						schema = {
							version = 3,
							migrate = migrate,
							decode = decode,
							encode = function(profile: Profile): unknown
								return { schemaVersion = 3, coins = profile.coins, bag = table.clone(profile.bag) }
							end,
							create = function(_subjectId: string): Profile
								return { coins = 0, bag = {} }
							end,
						},
						sessionId = "server-a",
						keyFor = function(subjectId: string): string
							return "wall:" .. subjectId
						end,
						schedule = f.clock.schedule,
						spawn = if missing == "spawn"
							then forged(function(): (callback: () -> ()) -> () -> ()
								error(nil, 0)
							end)
							else function(callback: () -> ()): () -> ()
								callback()
								return function() end
							end,
						wait = if missing == "wait"
							then forged(function(): () -> ()
								error(nil, 0)
							end)
							else function() end,
						leaseSeconds = 30,
						renewalSeconds = 10,
						retrySeconds = 1,
						drainSeconds = 5,
					})
				end):toThrow("profile store needs spawn and wait")
			end
		end)

		it("takes a store's own retry of a landed write for that write", function()
			local f = world()
			f.scene.seed("profile:player-2", { schemaVersion = 1, gold = 40 })
			f.scene.seed("profile:player-3", f.envelope({ lockExpiry = 0 }, 6, { schemaVersion = 2, coins = 9 }))
			local store = f.server("server-a", {
				retried = true,
				import = function(_subjectId: string, stored: unknown): (ProfileStore.Imported?, string?)
					return { data = stored, lock = nil }, nil
				end,
			})
			local created = Result.unwrap(store.load("player-1"))
			expect(created.created):toBe(true)
			expect(created.revision):toBe(1)
			expect(f.stored("player-1").revision):toBe(1)
			local imported = Result.unwrap(store.load("player-2"))
			expect(imported.imported):toBe(true)
			expect(imported.created):toBe(false)
			expect(imported.migratedFrom):toBe(1)
			expect(imported.profile):toEqual({ coins = 40, bag = {} })
			expect(f.stored("player-2").revision):toBe(1)
			local migrated = Result.unwrap(store.load("player-3"))
			expect(migrated.migratedFrom):toBe(2)
			expect(migrated.imported):toBe(false)
			expect(migrated.revision):toBe(7)
			expect(f.stored("player-3").revision):toBe(7)

			local committed = store.commit("player-1", add(4))
			expect(committed.ok):toBe(true)
			expect(committed.outcome):toBe("committed")
			expect(f.stored("player-1").revision):toBe(2)
			expect(store.revision("player-1")):toBe(2)
			f.clock.advance(10)
			expect(f.stored("player-1").revision):toBe(3)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 40 })

			local released = store.release("player-1")
			expect(released.ok):toBe(true)
			expect(released.lost):toBeNil()
			expect(store.isLoaded("player-1")):toBe(false)
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })
			expect(f.stored("player-1").revision):toBe(4)
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 9, bag = {} })
			local drained = store.drain()
			expect(drained["player-2"].ok):toBe(true)
			expect(drained["player-3"].ok):toBe(true)
			expect(f.stored("player-2").lock):toEqual({ lockExpiry = 0 })
			expect(f.lost):toEqual({})
			expect(f.reports):toEqual({})
			local other = f.server("server-b")
			expect(Result.unwrap(other.load("player-1")).profile.coins):toBe(9)
		end)

		it("answers ok only for a committed change", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			local committed = store.commit("player-1", add(1))
			expect(committed):toEqual({ ok = true, outcome = "committed", restoration = "not_applied" })
			expect(table.isfrozen(committed)):toBe(true)
			local rejected = store.commit("player-1", function(_profile: Profile): (Profile?, string?)
				return nil, "too_poor"
			end)
			expect(rejected):toEqual({
				ok = false,
				outcome = "rejected",
				restoration = "not_applied",
				reason = "too_poor",
			})
			local absent = store.commit("player-9", add(1))
			expect(absent):toEqual({
				ok = false,
				outcome = "rejected",
				restoration = "not_applied",
				reason = "not_admitted",
			})
			f.scene.failUpdate(1, "lost")
			f.scene.failReads(function(_key: string): boolean
				return true
			end)
			local unknown = store.commit("player-1", add(7))
			expect(unknown.ok):toBe(false)
			expect(unknown.outcome):toBe("ambiguous")
			f.scene.heal()
			f.scene.failUpdate(1, "dropped")
			local back = store.commit("player-1", add(2))
			expect(back.ok):toBe(false)
			expect(back.outcome ~= "committed"):toBe(true)
		end)

		it("keeps a profile whose landed save was never confirmed when its lease lapses in an outage", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			f.scene.failUpdate(1, "lost")
			local down = true
			f.scene.failReads(function(_key: string): boolean
				return down
			end)
			local unknown = store.commit("player-1", add(7))
			expect(unknown.outcome):toBe("ambiguous")
			expect(f.stored("player-1").revision):toBe(2)
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 12, bag = {} })
			for _ = 1, 45 do
				f.scene.failUpdate(1, "dropped")
				f.clock.advance(1)
			end
			down = false
			f.scene.heal()
			expect(store.isLoaded("player-1")):toBe(true)
			local after = store.commit("player-1", add(1))
			expect(after.outcome):toBe("committed")
			expect(f.lost):toEqual({})
			expect(assert(Value.raw(f.stored("player-1").lock)).sessionId):toBe("server-a")
			expect(f.stored("player-1").data):toEqual({
				schemaVersion = 3,
				coins = assert(store.read("player-1")).coins,
				bag = {},
			})
		end)

		it("frees a lock that a load wrote but could not confirm, and lets the next server in", function()
			local f = world()
			local unanswered = 0
			local store = f.server("server-a", {
				hook = function(phase: Phase): boolean
					if phase ~= "sent" and unanswered > 0 then
						unanswered -= 1
						return false
					end
					return true
				end,
			})
			unanswered = 2
			expect(Result.reason(store.load("player-1"))):toBe("retry_exhausted")
			expect(store.isLoaded("player-1")):toBe(false)
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 5, bag = {} })
			local other = f.server("server-b")
			expect(other.load("player-1").ok):toBe(true)
			expect(store.drain()):toEqual({})
			expect(assert(Value.raw(f.stored("player-1").lock)).sessionId):toBe("server-b")
			expect(f.lost):toEqual({})
		end)

		it("frees in drain a lock that an outage left behind a failed load", function()
			local f = world()
			local down, landing, stuck = false, 0, false
			local store = f.server("server-a", {
				before = function(kind: string, key: string)
					if stuck and kind == "update" and key == "profile:player-2" then
						f.environment.scheduler.block(function(_pending: thread) end)
					end
				end,
				hook = function(phase: Phase): boolean
					if phase == "sent" and landing > 0 then
						landing -= 1
						return true
					end
					return not down
				end,
			})
			assert(store.load("player-2").ok)
			down, landing = true, 1
			expect(Result.reason(store.load("player-1"))):toBe("retry_exhausted")
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 30 })
			stuck = true
			local outcomes: { [string]: ProfileStore.Outcome }? = nil
			f.environment.scheduler.spawn(function()
				outcomes = store.drain()
			end)
			f.clock.advance(2)
			expect(outcomes):toBeNil()
			down = false
			f.clock.advance(1.5)
			expect(outcomes):toBeNil()
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })
			expect(f.stored("player-1").revision):toBe(2)
			expect(f.server("server-b").load("player-1").ok):toBe(true)
			f.clock.advance(2)
			expect(assert(outcomes)):toEqual({ ["player-2"] = { ok = false, reason = "drain_held" } })
		end)

		it("ends drain at its budget when the store never answers, and leaves the lock to its lease", function()
			local f = world()
			local down, landing = false, 0
			local store = f.server("server-a", {
				hook = function(phase: Phase): boolean
					if phase == "sent" and landing > 0 then
						landing -= 1
						return true
					end
					return not down
				end,
			})
			down, landing = true, 1
			expect(store.load("player-1").ok):toBe(false)
			local outcomes: { [string]: ProfileStore.Outcome }? = nil
			f.environment.scheduler.spawn(function()
				outcomes = store.drain()
			end)
			f.clock.advance(4.5)
			expect(outcomes):toBeNil()
			f.clock.advance(1)
			expect(assert(outcomes)):toEqual({})
			local other = f.server("server-b")
			expect(Result.reason(other.load("player-1"))):toBe("session_held")
			f.clock.advance(30)
			expect(other.load("player-1").ok):toBe(true)
		end)

		it("keeps the lock of a load that succeeded after a failed one", function()
			local f = world()
			local down, landing = false, 0
			local store = f.server("server-a", {
				hook = function(phase: Phase): boolean
					if phase == "sent" and landing > 0 then
						landing -= 1
						return true
					end
					return not down
				end,
			})
			down, landing = true, 1
			expect(store.load("player-1").ok):toBe(false)
			down = false
			local loaded = Result.unwrap(store.load("player-1"))
			expect(loaded.revision):toBe(2)
			f.clock.advance(5)
			expect(store.commit("player-1", add(1)).ok):toBe(true)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 35 })
			expect(store.drain()["player-1"].ok):toBe(true)
			expect(f.stored("player-1").revision):toBe(4)
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })
		end)

		it("waits in drain for a load in flight, and no longer than its budget", function()
			local f = world()
			local held: thread? = nil
			local blocking = true
			local store = f.server("server-a", {
				before = function(kind: string, key: string)
					if blocking and kind == "update" and key == "profile:player-1" then
						blocking = false
						f.environment.scheduler.block(function(pending: thread)
							held = pending
						end)
					end
				end,
			})
			local late: Result.Result<ProfileStore.Loaded<Profile>>? = nil
			f.environment.scheduler.spawn(function()
				late = store.load("player-1")
			end)
			local outcomes: { [string]: ProfileStore.Outcome }? = nil
			f.environment.scheduler.spawn(function()
				outcomes = store.drain()
			end)
			f.clock.advance(2)
			expect(outcomes):toBeNil()
			f.environment.scheduler.resume(assert(held))
			f.clock.advance(0.5)
			expect(Result.reason(assert(late))):toBe("draining")
			expect(assert(outcomes)):toEqual({})
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })
			expect(f.clock.clock() <= 3):toBe(true)

			local slow = world()
			local stuck = true
			local never = slow.server("server-a", {
				before = function(kind: string, key: string)
					if stuck and kind == "update" and key == "profile:player-1" then
						stuck = false
						slow.environment.scheduler.block(function(_pending: thread) end)
					end
				end,
			})
			slow.environment.scheduler.spawn(function()
				never.load("player-1")
			end)
			local ended: { [string]: ProfileStore.Outcome }? = nil
			slow.environment.scheduler.spawn(function()
				ended = never.drain()
			end)
			slow.clock.advance(4.5)
			expect(ended):toBeNil()
			slow.clock.advance(1)
			expect(assert(ended)):toEqual({})

			local third = world()
			local parked: thread? = nil
			local seen = 0
			local careful = third.server("server-a", {
				before = function(kind: string, key: string)
					if kind == "update" and key == "profile:player-1" then
						seen += 1
						if seen <= 2 then
							third.environment.scheduler.block(function(pending: thread)
								parked = pending
							end)
						end
					end
				end,
			})
			local refused: Result.Result<ProfileStore.Loaded<Profile>>? = nil
			third.environment.scheduler.spawn(function()
				refused = careful.load("player-1")
			end)
			local finished: { [string]: ProfileStore.Outcome }? = nil
			third.environment.scheduler.spawn(function()
				finished = careful.drain()
			end)
			third.clock.advance(1)
			third.environment.scheduler.resume(assert(parked))
			third.clock.advance(1)
			expect(seen):toBe(2)
			expect(finished):toBeNil()
			expect(refused):toBeNil()
			expect(assert(Value.raw(third.stored("player-1").lock)).sessionId):toBe("server-a")
			third.environment.scheduler.resume(assert(parked))
			third.clock.advance(0.5)
			expect(Result.reason(assert(refused))):toBe("draining")
			expect(assert(finished)):toEqual({})
			expect(third.stored("player-1").lock):toEqual({ lockExpiry = 0 })
		end)

		it(
			"runs without an owner, cancels its own scheduled work and refuses a malformed owner before any write",
			function()
				local f = world()
				local scheduled, cancelled = 0, 0
				local function build(owner: Sessions.Owner?)
					return ProfileStore.create({
						store = f.scene.port,
						owner = owner,
						schema = {
							version = 3,
							migrate = migrate,
							decode = decode,
							encode = function(profile: Profile): unknown
								return { schemaVersion = 3, coins = profile.coins, bag = table.clone(profile.bag) }
							end,
							create = function(_subjectId: string): Profile
								return { coins = 2, bag = {} }
							end,
						},
						sessionId = "server-a",
						keyFor = function(subjectId: string): string
							return "bare:" .. subjectId
						end,
						clock = f.clock.clock,
						schedule = function(seconds: number, callback: () -> ()): () -> ()
							scheduled += 1
							local cancel = f.clock.schedule(seconds, callback)
							return function()
								cancelled += 1
								cancel()
							end
						end,
						spawn = function(callback: () -> ()): () -> ()
							callback()
							return function() end
						end,
						wait = function() end,
						leaseSeconds = 30,
						renewalSeconds = 10,
						retrySeconds = 1,
						drainSeconds = 5,
					})
				end
				local function lockOf(subjectId: string): Value.Raw
					return assert(Value.raw(assert(Value.raw(f.scene.values["bare:" .. subjectId])).lock))
				end
				local store = build(nil)
				assert(store.load("player-1").ok)
				assert(store.load("player-2").ok)
				expect(store.commit("player-1", add(3)).outcome):toBe("committed")
				local first = lockOf("player-2").lockExpiry
				f.clock.advance(10)
				expect(lockOf("player-2").lockExpiry):toBe(assert(Value.whole(first, 0, 1e15)) + 10)
				expect(store.release("player-1").ok):toBe(true)
				expect(lockOf("player-1").sessionId):toBeNil()
				local before = cancelled
				store.dispose()
				expect(cancelled > before):toBe(true)
				local writes = f.scene.writes()
				f.clock.advance(60)
				expect(f.scene.writes()):toBe(writes)
				expect(scheduled > 0):toBe(true)
				local malformed: { unknown } = {
					true,
					"owner",
					{},
					{ own = function() end, createChild = function() end, dispose = function() end },
				}
				for _, value in malformed do
					local updates = f.scene.updates()
					expect(function()
						build(forged(function(): Sessions.Owner
							error(value, 0)
						end))
					end):toThrow("invalid owner")
					expect(f.scene.updates()):toBe(updates)
				end
			end
		)

		it("releases the lock and reports a failed load when the owner cannot take the profile", function()
			local f = world()
			local broken = true
			local root = Engine.owner(f.environment, f.environment.root)
			local store = ProfileStore.create({
				store = f.scene.port,
				owner = {
					own = root.own,
					createChild = function()
						if broken then
							error("owner exploded", 0)
						end
						return root.createChild()
					end,
					dispose = root.dispose,
					size = root.size,
				},
				schema = {
					version = 3,
					migrate = migrate,
					decode = decode,
					encode = function(profile: Profile): unknown
						return { schemaVersion = 3, coins = profile.coins, bag = table.clone(profile.bag) }
					end,
					create = function(_subjectId: string): Profile
						return { coins = 9, bag = {} }
					end,
				},
				sessionId = "server-a",
				keyFor = function(subjectId: string): string
					return "profile:" .. subjectId
				end,
				clock = f.clock.clock,
				schedule = f.clock.schedule,
				spawn = function(callback: () -> ()): () -> ()
					callback()
					return function() end
				end,
				wait = function() end,
				leaseSeconds = 30,
				renewalSeconds = 10,
				retrySeconds = 1,
				drainSeconds = 5,
			})
			local failed = store.load("player-1")
			assert(not failed.ok)
			expect(failed.reason):toBe("load_failed")
			expect(failed.detail):toBe("owner exploded")
			expect(store.isLoaded("player-1")):toBe(false)
			local kept = f.stored("player-1")
			expect(assert(Value.raw(kept.lock)).sessionId):toBeNil()
			expect(assert(Value.raw(kept.data)).coins):toBe(9)
			local other = f.server("server-b")
			local taken = Result.unwrap(other.load("player-1"))
			expect(taken.profile.coins):toBe(9)
			expect(taken.created):toBe(false)
			assert(other.release("player-1").ok)
			broken = false
			local again = Result.unwrap(store.load("player-1"))
			expect(again.profile.coins):toBe(9)
		end)
	end)
end
