--!strict

local Bdd = require("@verify/src/bdd")
local Codec = require("../kernel/codec")
local Engine = require("../../tools/fixtures/engine")
local Fixture = require("../../tools/fixtures/persistence/store")
local ProfileStore = require("./profile-store")
local Result = require("../kernel/result")
local Roblox = require("@verify/src/roblox")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Profile = { coins: number, bag: { string } }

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

local function encode(profile: Profile): unknown
	return { schemaVersion = 3, coins = profile.coins, bag = table.clone(profile.bag) }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("profile store", function()
		local function world(options: Fixture.Options?)
			local environment = Roblox.testEnvironment({ handlerErrors = "raise" })
			local clock = Engine.clock(environment)
			local scene = Fixture.new(clock.clock, options)
			local reports: { string } = {}
			local function server(sessionId: string)
				return ProfileStore.create({
					store = scene.store,
					owner = Engine.owner(environment, environment.root),
					schema = {
						migrate = migrate,
						decode = decode,
						encode = encode,
						create = function(_subjectId: string): Profile
							return { coins = 5, bag = {} }
						end,
					},
					sessionId = sessionId,
					keyFor = function(subjectId: string): string
						return "profile:" .. subjectId
					end,
					clock = clock.clock,
					schedule = clock.schedule,
					report = function(kind: string, key: string, reason: string?)
						table.insert(reports, kind .. ":" .. key .. ":" .. (reason or ""))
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
			return { clock = clock, scene = scene, server = server, stored = stored, reports = reports }
		end

		it("creates a profile under a session lock and proves it by readback", function()
			local f = world()
			local store = f.server("server-a")
			local loaded = Result.unwrap(store.load("player-1"))
			expect(loaded.created):toBe(true)
			expect(loaded.migratedFrom):toBe(nil)
			expect(loaded.profile):toEqual({ coins = 5, bag = {} })
			expect(loaded.revision):toBe(1)
			expect(f.stored("player-1")):toEqual({
				lock = { sessionId = "server-a", lockExpiry = 30 },
				revision = 1,
				data = { schemaVersion = 3, coins = 5, bag = {} },
			})
			expect(store.isLoaded("player-1")):toBe(true)
			expect(Result.reason(store.load("player-1"))):toBe("already_loaded")
			expect(Result.reason(store.load(""))):toBe("subject_invalid")
			loaded.profile.coins = 999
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
			expect(store.revision("player-1")):toBe(2)
			local updates = f.scene.updates()
			local rejected = store.commit("player-1", function(_profile: Profile): (Profile?, string?)
				return nil, "too_poor"
			end)
			expect(rejected.outcome):toBe("rejected")
			expect(rejected.reason):toBe("too_poor")
			expect(f.scene.updates()):toBe(updates)
			expect(store.read("player-1")):toEqual({ coins = 12, bag = { "copper_ore" } })
			expect(store.commit("player-2", function(profile: Profile): (Profile?, string?)
				return profile, nil
			end).reason):toBe("not_admitted")
		end)

		it("holds the profile against a second server until release or lease expiry", function()
			local f = world()
			local first = f.server("server-a")
			local second = f.server("server-b")
			assert(first.load("player-1").ok)
			expect(Result.reason(second.load("player-1"))):toBe("session_held")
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

		it("renews the lock on schedule and refuses to write after losing it", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			f.clock.advance(10)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 40 })
			expect(f.stored("player-1").revision):toBe(2)
			local thief = f.stored("player-1")
			thief.lock = { sessionId = "server-b", lockExpiry = 1000 }
			f.scene.seed("profile:player-1", thief)
			local outcome = store.commit("player-1", function(profile: Profile): (Profile?, string?)
				profile.coins += 1
				return profile, nil
			end)
			expect(outcome.outcome ~= "committed"):toBe(true)
			expect(outcome.saveReason):toBe("lock_lost")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 5, bag = {} })
			expect(store.save("player-1").reason):toBe("lock_lost")
		end)

		it("migrates a stored profile through ordered steps and saves the current schema", function()
			local f = world()
			f.scene.seed("profile:player-1", {
				lock = { lockExpiry = 0 },
				revision = 4,
				data = { schemaVersion = 1, gold = 9 },
			})
			table.clear(normalized)
			local store = f.server("server-a")
			local loaded = Result.unwrap(store.load("player-1"))
			expect(loaded.created):toBe(false)
			expect(loaded.migratedFrom):toBe(1)
			expect(loaded.profile):toEqual({ coins = 9, bag = {} })
			expect(loaded.revision):toBe(5)
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 9, bag = {} })
			expect(normalized[1]):toBe(1)
			expect(normalized[2]):toBe(2)
			expect(normalized[3]):toBe(3)
			expect(store.release("player-1").ok):toBe(true)
			local again = Result.unwrap(f.server("server-b").load("player-1"))
			expect(again.migratedFrom):toBe(nil)
		end)

		it("never overwrites a profile it cannot read", function()
			local f = world()
			local store = f.server("server-a")
			local cases: { [string]: unknown } = {
				newer = { lock = { lockExpiry = 0 }, revision = 1, data = { schemaVersion = 4, coins = 1, bag = {} } },
				corrupt = { lock = { lockExpiry = 0 }, revision = 1, data = { schemaVersion = 2, corrupt = true } },
				shapeless = { coins = 3 },
				undecodable = {
					lock = { lockExpiry = 0 },
					revision = 1,
					data = { schemaVersion = 3, coins = -1, bag = {} },
				},
			}
			local reasons: { [string]: string } = {
				newer = "schema_unsupported",
				corrupt = "migration_refused",
				shapeless = "record_invalid",
				undecodable = "profile_invalid",
			}
			for name, value in cases do
				f.scene.seed("profile:" .. name, value)
				local writes = f.scene.writes()
				expect(Result.reason(store.load(name))):toBe(reasons[name])
				expect(f.scene.writes()):toBe(writes)
				expect(f.scene.values["profile:" .. name]):toEqual(value)
				expect(store.isLoaded(name)):toBe(false)
			end
		end)

		it("keeps the profile recoverable when a commit loses its storage reply", function()
			local failing = false
			local f = world({
				fault = function(): string?
					return if failing then "store_failure" else nil
				end,
			})
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			failing = true
			local outcome = store.commit("player-1", function(profile: Profile): (Profile?, string?)
				profile.coins += 3
				return profile, nil
			end)
			expect(outcome.outcome ~= "committed"):toBe(true)
			failing = false
			local live = assert(store.read("player-1"))
			local retried = store.commit("player-1", function(profile: Profile): (Profile?, string?)
				profile.coins = 8
				return profile, nil
			end)
			expect(retried.outcome):toBe("committed")
			expect(f.stored("player-1").data):toEqual({ schemaVersion = 3, coins = 8, bag = {} })
			expect(live.coins == 5 or live.coins == 8):toBe(true)
			expect(f.stored("player-1").lock):toEqual({ sessionId = "server-a", lockExpiry = 30 })
		end)

		it("drains every loaded profile, releases each lock and stops renewing", function()
			local f = world()
			local store = f.server("server-a")
			assert(store.load("player-1").ok)
			assert(store.load("player-2").ok)
			assert(store.commit("player-2", function(profile: Profile): (Profile?, string?)
				profile.coins = 40
				return profile, nil
			end).outcome == "committed")
			local outcomes = store.drain()
			expect(outcomes["player-1"].ok):toBe(true)
			expect(outcomes["player-2"].ok):toBe(true)
			expect(f.stored("player-1").lock):toEqual({ lockExpiry = 0 })
			expect(f.stored("player-2").lock):toEqual({ lockExpiry = 0 })
			expect(f.stored("player-2").data):toEqual({ schemaVersion = 3, coins = 40, bag = {} })
			expect(store.isLoaded("player-1")):toBe(false)
			local updates = f.scene.updates()
			f.clock.advance(100)
			expect(f.scene.updates()):toBe(updates)
			expect(store.release("player-1").reason):toBe("not_admitted")
			store.dispose()
			store.dispose()
			expect(Result.reason(store.load("player-3"))):toBe("disposed")
			expect(f.reports):toEqual({})
		end)

		it("rejects invalid timing and identity configuration", function()
			local f = world()
			expect(function()
				ProfileStore.create({
					store = f.scene.store,
					owner = Engine.owner(),
					schema = {
						migrate = migrate,
						decode = decode,
						encode = encode,
						create = function(_subjectId: string): Profile
							return { coins = 0, bag = {} }
						end,
					},
					sessionId = "server-a",
					keyFor = function(subjectId: string): string
						return subjectId
					end,
					clock = f.clock.clock,
					schedule = f.clock.schedule,
					leaseSeconds = 30,
					renewalSeconds = 30,
					retrySeconds = 1,
					drainSeconds = 5,
				})
			end):toThrow("renewal must fall inside the lease")
		end)
	end)
end
