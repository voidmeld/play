--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Assembly = require("./roster-lobby-assembly")
local Bdd = require("@verify/src/bdd")
local CoreDeletion = require("../core/identity/deletion")
local Creation = require("./character-creation")
local Deletion = require("./character-deletion")
local Lobby = require("./roster-lobby")
local ProfileLayout = require("../core/persistence/profile-layout")
local Result = require("../kernel/result")
local Roster = require("../core/identity/roster")
local Routing = require("../core/identity/routing")
local SessionLock = require("../core/persistence/session-lock")
local Store = require("../kernel/store")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type State = Accounts.State
type Profile = Accounts.Profile
type Config = Assembly.Config<Accounts.Extra, Accounts.Selection, Profile>
type Built = Assembly.Assembly<Accounts.Extra, Accounts.Selection, Profile>
type Options = {
	records: Store.Port?,
	layout: ProfileLayout.Layout?,
	retired: { [string]: boolean }?,
	refuseRetirement: string?,
	creation: ((Creation.AuthorityDependencies<Accounts.Extra>) -> (Creation.Authority<Accounts.Selection>?, string?))?,
	persistence: ((Deletion.PersistenceDependencies) -> (Deletion.Persistence?, string?))?,
}

local USER = 101
local FIRST = "character.a"
local SECOND = "character.b"
local LEASE_SECONDS = 180

local roster = Roster.create(Accounts.policy)
local transactions = CoreDeletion.create(Accounts.policy)

local function retiringOver(account: State, submitError: string?)
	local refusals: { string } = {}
	local reports: { string } = {}
	local submits = 0
	local load = Assembly.retiring({
		loadAccount = function(): Result.Result<State>
			return Result.ok(account)
		end,
		submit = function(): Deletion.SubmitResult
			submits += 1
			if submitError ~= nil then
				return { ok = false, error = submitError }
			end
			return { ok = true, deletion = { deleted = true, characterId = FIRST, name = "First Hero" } }
		end,
		tombstoneFor = function(): Deletion.TombstoneResult
			return { ok = false, reason = "tombstone_absent" }
		end,
		accountLimit = roster.ACCOUNT_LIMIT,
		retirement = {
			prefix = Accounts.sealed,
			retiredId = function(row: Roster.CharacterIdentity): string?
				return if row.characterId == FIRST then "retired.preset" else nil
			end,
			refused = function(_userId: number, characterId: string, reason: string)
				table.insert(refusals, characterId .. ":" .. reason)
			end,
			retired = function(_userId: number, characterId: string)
				table.insert(reports, characterId)
			end,
		},
	})
	return load, refusals, reports, function(): number
		return submits
	end
end

local function arrived(record: unknown, userId: number, characterId: string, acquisitionId: string): boolean
	local fields = Value.raw(record)
	return fields ~= nil
		and fields.userId == userId
		and fields.characterId == characterId
		and fields.lock == nil
		and fields.admission == acquisitionId
end

local function harness(options: Options?)
	local values: Options = options or {}
	local clock = { now = 1000 }
	local function now(): number
		return clock.now
	end
	local world = Accounts.new(nil, now)
	local serial = 0
	local retired: { string } = {}
	local refused: { string } = {}
	local authorities = 0
	local seen: { unknown } = {}
	local retiredClasses = values.retired
	local config: Config = {
		repository = world.repository,
		store = world.scene.store,
		records = values.records,
		layout = values.layout,
		keys = {
			lease = Accounts.leaseKey,
			tombstone = function(userId: number): string
				return "deleted/" .. tostring(userId)
			end,
		},
		leases = Accounts.leases,
		leaseRecord = Accounts.leaseRecord,
		leaseSeconds = LEASE_SECONDS,
		profiles = {
			key = Accounts.profiles.key,
			live = function(record: unknown, at: number): boolean
				table.insert(seen, { hook = "live", record = record })
				return Accounts.liveHolder(record, at) ~= nil
			end,
			arrived = function(record: unknown, userId: number, characterId: string, acquisitionId: string): boolean
				table.insert(seen, { hook = "arrived", record = record })
				return arrived(record, userId, characterId, acquisitionId)
			end,
		},
		admitter = function(ports: Assembly.AdmitterPorts<Profile>)
			return Accounts.admission.admitter({
				loadAccount = ports.loadAccount,
				acquireLease = ports.acquireLease,
				releaseLease = ports.releaseLease,
				readProfile = ports.readProfile,
				createProfile = ports.createProfile,
				clock = ports.clock,
				profiles = Accounts.profiles,
			})
		end,
		creation = values.creation or Accounts.family.authority,
		approveName = function(): (boolean, string?)
			return true, nil
		end,
		persistence = values.persistence or Accounts.deletion.persistence,
		deletion = function(deps: Deletion.AuthorityDependencies<Accounts.Extra>): (Deletion.Authority?, string?)
			authorities += 1
			local authority = Accounts.deletion.authority(deps)
			local reason = values.refuseRetirement
			if authority ~= nil and authorities == 2 and reason ~= nil then
				return {
					submit = function(): Deletion.SubmitResult
						return { ok = false, error = reason }
					end,
					restore = authority.restore,
					recentlyDeleted = authority.recentlyDeleted,
				},
					nil
			end
			return authority, nil
		end,
		retirement = if retiredClasses ~= nil
			then {
				prefix = Accounts.sealed,
				retiredId = function(row: Roster.CharacterIdentity): string?
					return if retiredClasses[row.classId] then row.classId else nil
				end,
				refused = function(_userId: number, characterId: string, reason: string)
					table.insert(refused, characterId .. ":" .. reason)
				end,
				retired = function(_userId: number, characterId: string, retiredId: string)
					table.insert(retired, characterId .. ":" .. retiredId)
				end,
			}
			else nil,
		roster = roster,
		guid = function(): string
			serial += 1
			return "g" .. tostring(serial)
		end,
		clock = now,
	}
	local built, reason = Assembly.assemble(config)
	return {
		world = world,
		clock = clock,
		built = built,
		reason = reason,
		retired = retired,
		refused = refused,
		config = config,
		seen = seen,
	}
end

local function assembled(options: Options?)
	local scene = harness(options)
	return scene, assert(scene.built, scene.reason)
end

local function admitted(built: Built, characterId: string, sessionId: string)
	return built.admission.admit({
		userId = USER,
		characterId = characterId,
		sessionId = sessionId,
		acquisitionId = "admit:" .. sessionId,
		account = assert(built.accounts.load(USER).value),
	})
end

local function edit(values: { [string]: unknown }, key: string, change: (Value.Raw) -> ())
	local fields = assert(Value.raw(values[key]))
	change(fields)
	values[key] = fields
end

local PROFILE = "profile/" .. FIRST

type Shape = { layout: ProfileLayout.Layout, created: (Value.Raw) -> Value.Raw }

local shapes: { Shape } = {
	{
		layout = ProfileLayout.envelope,
		created = function(data: Value.Raw): Value.Raw
			return { kind = "play.profile", version = 1, lock = { lockExpiry = 0 }, revision = 1, data = data }
		end,
	},
	{
		layout = Accounts.flatLayout,
		created = function(data: Value.Raw): Value.Raw
			local row = table.clone(data)
			row.__revision = 1
			return row
		end,
	},
}

local function row(): Value.Raw
	return {
		userId = USER,
		characterId = FIRST,
		name = "First Hero",
		realmId = "red",
		classId = "fighter",
		level = 1,
		version = 2,
	}
end

local function sealed(layout: ProfileLayout.Layout, lock: SessionLock.LockState, data: unknown): unknown
	return assert(ProfileLayout.seal(layout, { lock = lock, revision = 2, data = data, ext = nil }))
end

local function counting(port: Store.Port)
	local updates = { count = 0 }
	local counted: Store.Port = {
		read = port.read,
		update = function(key: string, transform: Store.Transform): Result.Result<Store.Readback>
			if key == PROFILE then
				updates.count += 1
			end
			return port.update(key, transform)
		end,
	}
	return counted, updates
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roster lobby assembly admission", function()
		it("admits a committed character, seeds its profile once and releases the exact lease", function()
			local scene, built = assembled()
			scene.world.commit(USER, FIRST, "First Hero")
			local first = admitted(built, FIRST, "s1")
			expect(first.ok):toBe(true)
			local lease = assert(first.lease)
			expect(lease.acquisitionId):toBe("admit:s1")
			local profile = Value.raw(scene.world.scene.values["profile/" .. FIRST])
			expect(assert(profile).name):toBe("First Hero")
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			local released = built.accounts.releaseLease(USER, FIRST, "s1", lease.acquisitionId, lease.revision)
			expect(released.ok):toBe(true)
			local second = admitted(built, FIRST, "s2")
			expect(second.ok):toBe(true)
			expect(assert(Value.raw(scene.world.scene.values["profile/" .. FIRST])).name):toBe("First Hero")
		end)

		it("keeps a lapsed lease while its holder's profile session lives and takes it over once it ends", function()
			local scene, built = assembled()
			scene.world.commit(USER, FIRST, "First Hero")
			expect(admitted(built, FIRST, "s1").ok):toBe(true)
			local key = "profile/" .. FIRST
			edit(scene.world.scene.values, key, function(fields: Value.Raw)
				fields.lock = { sessionId = "s1", expiresAt = scene.clock.now + 600 }
			end)
			scene.clock.now += LEASE_SECONDS + 1
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			expect(built.admission.leaseHeldSeconds(FIRST)):toBe(0)
			edit(scene.world.scene.values, key, function(fields: Value.Raw)
				fields.lock = nil
			end)
			expect(admitted(built, FIRST, "s2").ok):toBe(true)
		end)

		it("takes over an unexpired lease only once the holder's arrival has settled into the profile", function()
			local scene, built = assembled()
			scene.world.commit(USER, FIRST, "First Hero")
			expect(admitted(built, FIRST, "s1").ok):toBe(true)
			local values = scene.world.scene.values
			local leaseKey, profileKey = Accounts.leaseKey(FIRST), "profile/" .. FIRST
			edit(values, leaseKey, function(fields: Value.Raw)
				fields.sessionId = "zone"
				fields.acquisitionId = "arrival:zone"
				fields.arrival = { sessionId = "zone", acquisitionId = "arrival:zone", fence = 1, arrivedAtUnix = 1000 }
				fields.expiresAt = scene.clock.now + 1000
			end)
			edit(values, profileKey, function(fields: Value.Raw)
				fields.admission = "arrival:zone"
				fields.lock = { sessionId = "zone", expiresAt = scene.clock.now + 300 }
			end)
			local live = admitted(built, FIRST, "s2")
			expect(live.reason):toBe("lease_held")
			expect(built.admission.leaseHeldSeconds(FIRST)):toBe(1000)
			edit(values, profileKey, function(fields: Value.Raw)
				fields.lock = nil
				fields.admission = "arrival:earlier"
			end)
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("arrival:zone")
			edit(values, profileKey, function(fields: Value.Raw)
				fields.admission = "arrival:zone"
			end)
			local taken = admitted(built, FIRST, "s2")
			expect(taken.ok):toBe(true)
			expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("admit:s2")
		end)

		it("never turns an unreadable profile into a fresh one and releases the lease it took", function()
			local failing: Store.Port = {
				read = function(): Result.Result<unknown>
					return Result.fail("read_failed")
				end,
				update = function(): Result.Result<unknown>
					return Result.fail("store_failure")
				end,
			}
			local scene, built = assembled({ records = failing })
			scene.world.commit(USER, FIRST, "First Hero")
			expect(admitted(built, FIRST, "s1").reason):toBe("profile_read_failed")
			expect(scene.world.scene.values["profile/" .. FIRST]):toBeNil()
			expect(admitted(built, FIRST, "s2").reason):toBe("profile_read_failed")
			expect(built.admission.leaseHeldSeconds(FIRST)):toBeNil()
			local held = Accounts.leases.acquire(
				scene.world.scene.store,
				Accounts.leaseKey,
				FIRST,
				"s3",
				"hold",
				scene.clock.now,
				27,
				nil,
				nil
			)
			expect(held.ok):toBe(true)
			expect(built.admission.leaseHeldSeconds(FIRST)):toBe(27)
		end)
	end)

	describe("roster lobby assembly accounts", function()
		it("acknowledges a retirement notice with one revision-checked write", function()
			local scene, built = assembled()
			scene.world.commit(USER, FIRST, "First Hero")
			local loaded = built.accounts.load(USER)
			local account = assert(loaded.value)
			local acknowledge = assert(built.accounts.acknowledgeRetirement)
			local saved = assert(acknowledge(account))
			expect(saved.revision):toBe(account.revision + 1)
			scene.world.commit(USER, SECOND, "Second Hero")
			local stale, reason = acknowledge(saved)
			expect(stale):toBeNil()
			expect(reason ~= nil):toBe(true)
			expect(built.accounts.accountLimit):toBe(roster.ACCOUNT_LIMIT)
			expect(built.accounts.realmLimit):toBe(roster.REALM_LIMIT)
		end)

		it("retires characters the catalog stopped offering before the roster is read and reports each once", function()
			local scene, built = assembled({ retired = { fighter = true } })
			scene.world.commit(USER, FIRST, "First Hero")
			scene.world.commit(USER, SECOND, "Second Hero")
			local loaded = built.accounts.load(USER)
			expect(loaded.ok):toBe(true)
			expect(#assert(loaded.value).roster.characters):toBe(0)
			table.sort(scene.retired)
			expect(scene.retired):toEqual({ FIRST .. ":fighter", SECOND .. ":fighter" })
			expect(built.deletion.recent(USER)):toEqual({})
			local tombstone = built.persistence.tombstoneFor(USER, FIRST)
			expect(tombstone.ok):toBe(true)
			expect(#assert(built.accounts.load(USER).value).roster.characters):toBe(0)
			expect(#scene.retired):toBe(2)
		end)

		it("serves the roster when a retirement is refused, naming the refusal and settling nothing", function()
			local scene, built = assembled({ retired = { fighter = true }, refuseRetirement = "lease_unavailable" })
			scene.world.commit(USER, FIRST, "First Hero")
			local loaded = built.accounts.load(USER)
			expect(loaded.ok):toBe(true)
			expect(#assert(loaded.value).roster.characters):toBe(1)
			expect(scene.refused):toEqual({ FIRST .. ":lease_unavailable" })
			expect(scene.retired):toEqual({})
		end)
	end)

	describe("roster lobby assembly retirement loader", function()
		it("keeps the retired character on the roster when its retirement is refused", function()
			local world = Accounts.new()
			world.commit(USER, FIRST, "First Hero")
			world.commit(USER, SECOND, "Second Hero")
			local load, refusals, reports, submits =
				retiringOver(Result.unwrap(world.repository.loadAccount(USER)), "phase_order")
			expect(#Result.unwrap(load(USER)).roster.characters):toBe(2)
			expect(refusals):toEqual({ FIRST .. ":phase_order" })
			expect(reports):toEqual({})
			expect(submits()):toBe(1)
		end)

		it("settles a stranded deletion view so the other characters stay selectable", function()
			local world = Accounts.new()
			world.commit(USER, SECOND, "Second Hero")
			local account = Result.unwrap(world.repository.loadAccount(USER))
			local prepared = transactions.prepare(nil, {
				userId = USER,
				operationId = "delete:1",
				characterId = SECOND,
				displayName = "Second Hero",
				requestedAtUnix = 90,
				fence = 30,
				leaseRevision = 1,
			})
			local stranded = assert(Accounts.accounts.transitionDeletion(account, prepared.state))
			local load, refusals = retiringOver(stranded, "phase_order")
			expect(Result.unwrap(load(USER)).activeDeletion):toBe(false)
			expect(stranded.activeDeletion ~= false):toBe(true)
			expect(refusals):toEqual({ SECOND .. ":phase_order" })
		end)

		it("returns the untouched account when nothing is retired", function()
			local world = Accounts.new()
			world.commit(USER, SECOND, "Second Hero")
			local account = Result.unwrap(world.repository.loadAccount(USER))
			local load, refusals, _, submits = retiringOver(account, nil)
			expect(Result.unwrap(load(USER))):toBe(account)
			expect(refusals):toEqual({})
			expect(submits()):toBe(0)
		end)
	end)

	describe("roster lobby assembly destinations", function()
		local function door(
			id: string,
			zoneId: string,
			starter: boolean,
			unlockId: string
		): Routing.DestinationProjection
			return {
				id = id,
				zoneId = zoneId,
				realm = "Red",
				isStarter = starter,
				requiresUnlock = unlockId ~= "",
				unlockId = unlockId,
				minLevel = 1,
			}
		end
		local rows = {
			door("door.vault", "vault", false, "vault.key"),
			door("door.harbor", "harbor", true, ""),
			door("door.meadow", "meadow", true, ""),
		}
		local selected: Lobby.Selected = { characterId = FIRST, realmId = "red", level = 1 }
		local function over(open: { [string]: boolean })
			local seen: { string } = {}
			local config: Assembly.Destinations = {
				destinations = rows,
				resolve = function(_selected: Lobby.Selected, unlocks: { string }, destinationId: string): unknown
					table.insert(seen, destinationId .. ":" .. table.concat(unlocks, ","))
					return if open[destinationId] or table.find(unlocks, "vault.key") ~= nil
						then { destinationId = destinationId }
						else nil
				end,
				homeZone = function(profile: unknown): string?
					local fields = Value.raw(profile)
					local zone = if fields ~= nil then fields.home else nil
					return if type(zone) == "string" then zone else nil
				end,
			}
			return config, seen
		end

		it("sends a never-departed character where it asked and a returning one back to its saved door", function()
			local config = over({ ["door.harbor"] = true, ["door.meadow"] = true })
			expect(Assembly.chooseDestination(config, selected, false, nil, "door.meadow")):toBe("door.meadow")
			expect(Assembly.chooseDestination(config, selected, "door.meadow", nil, "door.meadow")):toBe("door.meadow")
		end)

		it("falls back from a stale saved door to the profile's home starter, then the first starter", function()
			local config = over({ ["door.harbor"] = true, ["door.meadow"] = true })
			local home = { home = "MEADOW" }
			expect(Assembly.chooseDestination(config, selected, "door.gone", home, "door.gone")):toBe("door.meadow")
			expect(Assembly.chooseDestination(config, selected, "door.gone", nil, "door.gone")):toBe("door.harbor")
			local closed = over({})
			expect(Assembly.chooseDestination(closed, selected, "door.gone", home, "door.gone")):toBeNil()
		end)

		it("offers an unlock only for the door the character last left through", function()
			local config, seen = over({})
			local port = Assembly.destinations(config)
			local card: Lobby.Card = {
				characterId = FIRST,
				displayName = "First Hero",
				realmId = "red",
				peopleId = "first",
				classId = "fighter",
				appearancePresetId = "preset.first",
				createdAtUnix = 1,
				lastPlayedAtUnix = 1,
				level = 1,
				lastDestinationId = "door.vault",
			}
			expect(port.choose(selected, card, nil, "door.vault")):toBe("door.vault")
			expect(port.resolve(selected, card, "door.vault") ~= nil):toBe(true)
			expect(port.resolve(selected, nil, "door.vault")):toBeNil()
			expect(seen[#seen]):toBe("door.vault:")
		end)
	end)

	describe("roster lobby assembly deletion", function()
		it("deletes and restores through the player's authority and lists only the countdown fields", function()
			local scene, built = assembled()
			scene.world.commit(USER, FIRST, "First Hero")
			local deleted = Value.raw(built.deletion.delete(USER, FIRST))
			expect(assert(deleted).ok):toBe(true)
			local rows = assert(built.deletion.recent(USER))
			expect(#rows):toBe(1)
			local row = assert(Value.raw(rows[1]))
			expect(row.characterId):toBe(FIRST)
			expect(row.displayName):toBe("First Hero")
			expect(row.restorableUntilUnix):toBeNil()
			expect(row.deletedAtUnix):toBeNil()
			expect(type(row.daysRemaining)):toBe("number")
			local restored = Value.raw(built.deletion.restore(USER, FIRST))
			expect(assert(restored).ok):toBe(true)
			expect(built.deletion.recent(USER)):toEqual({})
			expect(#assert(built.accounts.load(USER).value).roster.characters):toBe(1)
		end)

		it("names the collaborator that could not be assembled", function()
			local cases: { { options: Options, reason: string } } = {
				{
					options = {
						creation = function(): (Creation.Authority<Accounts.Selection>?, string?)
							return nil, nil
						end,
					},
					reason = "authorship",
				},
				{
					options = {
						persistence = function(): (Deletion.Persistence?, string?)
							return nil, "store_unbound"
						end,
					},
					reason = "store_unbound",
				},
			}
			for _, case in cases do
				local scene = harness(case.options)
				expect(scene.built):toBeNil()
				expect(scene.reason):toBe(case.reason)
			end
		end)

		it("answers deletion and restoration with the authority's own result records", function()
			local scene, built = assembled()
			scene.world.commit(USER, FIRST, "First Hero")
			local deleted = built.deletion.delete(USER, FIRST)
			expect(deleted.ok):toBe(true)
			expect(deleted.error):toBeNil()
			expect(deleted.deletion):toEqual({ deleted = true, characterId = FIRST, name = "First Hero" })
			local again = built.deletion.delete(USER, FIRST)
			expect(again.ok):toBe(false)
			expect(again.error):toBe("character_absent")
			expect(again.deletion):toBeNil()
			local restored = built.deletion.restore(USER, FIRST)
			expect(restored.ok):toBe(true)
			expect(restored.error):toBeNil()
			expect(restored.restoration):toEqual({ restored = true, characterId = FIRST, name = "First Hero" })
			local missing = built.deletion.restore(USER, FIRST)
			expect(missing.ok):toBe(false)
			expect(missing.error):toBe("tombstone_absent")
			expect(missing.restoration):toBeNil()
		end)
	end)

	describe("roster lobby assembly profile layout", function()
		local function profileOf(built: Built, sessionId: string)
			return built.admit({
				userId = USER,
				characterId = FIRST,
				sessionId = sessionId,
				acquisitionId = "admit:" .. sessionId,
				account = assert(built.accounts.load(USER).value),
			})
		end

		local function consulted(seen: { unknown }, hooks: { string }, expected: unknown)
			local order: { string } = {}
			for _, entry in seen do
				local fields = assert(Value.raw(entry))
				table.insert(order, tostring(fields.hook))
				expect(fields.record):toEqual(expected)
			end
			expect(order):toEqual(hooks)
			table.clear(seen)
		end

		it("seeds a profile in the layout's shape and admits it again through the layout", function()
			for _, shape in shapes do
				local scene, built = assembled({ layout = shape.layout })
				scene.world.commit(USER, FIRST, "First Hero")
				local values = scene.world.scene.values
				local first = profileOf(built, "s1")
				expect(first.ok):toBe(true)
				expect(assert(first.profile).name):toBe("First Hero")
				expect(values[PROFILE]):toEqual(shape.created(row()))
				consulted(scene.seen, { "live" }, nil)
				local lease = assert(first.lease)
				expect(built.accounts.releaseLease(USER, FIRST, "s1", lease.acquisitionId, lease.revision).ok):toBe(
					true
				)
				local second = profileOf(built, "s2")
				expect(second.ok):toBe(true)
				expect(second.profile):toEqual(first.profile)
				expect(values[PROFILE]):toEqual(shape.created(row()))
				consulted(scene.seen, { "live" }, row())
			end
		end)

		it("keeps a lapsed lease while the layout's lock is live and hands the live hook only the data", function()
			for _, shape in shapes do
				local scene, built = assembled({ layout = shape.layout })
				scene.world.commit(USER, FIRST, "First Hero")
				expect(admitted(built, FIRST, "s1").ok):toBe(true)
				table.clear(scene.seen)
				local values = scene.world.scene.values
				scene.clock.now += LEASE_SECONDS + 1
				local now = scene.clock.now
				values[PROFILE] = sealed(shape.layout, { sessionId = "store.1", lockExpiry = now + 1 }, row())
				expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
				expect(built.admission.leaseHeldSeconds(FIRST)):toBe(0)
				consulted(scene.seen, {}, nil)
				local playing = row()
				playing.lock = { sessionId = "s1", expiresAt = now + 600 }
				values[PROFILE] = sealed(shape.layout, { sessionId = nil, lockExpiry = 0 }, playing)
				expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
				consulted(scene.seen, { "live" }, playing)
				values[PROFILE] = sealed(shape.layout, { sessionId = "store.1", lockExpiry = now }, row())
				expect(admitted(built, FIRST, "s2").ok):toBe(true)
				consulted(scene.seen, { "live" }, row())
			end
		end)

		it(
			"takes over an unexpired lease only once the arrival settled and the layout's lock is no longer live",
			function()
				for _, shape in shapes do
					local scene, built = assembled({ layout = shape.layout })
					scene.world.commit(USER, FIRST, "First Hero")
					expect(admitted(built, FIRST, "s1").ok):toBe(true)
					table.clear(scene.seen)
					local values = scene.world.scene.values
					local leaseKey = Accounts.leaseKey(FIRST)
					local now = scene.clock.now
					edit(values, leaseKey, function(fields: Value.Raw)
						fields.sessionId = "zone"
						fields.acquisitionId = "arrival:zone"
						fields.arrival =
							{ sessionId = "zone", acquisitionId = "arrival:zone", fence = 1, arrivedAtUnix = now }
						fields.expiresAt = now + 1000
					end)
					local settled = row()
					settled.admission = "arrival:zone"
					values[PROFILE] = sealed(shape.layout, { sessionId = "store.zone", lockExpiry = now + 1 }, settled)
					expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
					expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("arrival:zone")
					consulted(scene.seen, {}, nil)
					local earlier = row()
					earlier.admission = "arrival:earlier"
					values[PROFILE] = sealed(shape.layout, { sessionId = nil, lockExpiry = 0 }, earlier)
					expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
					expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("arrival:zone")
					consulted(scene.seen, { "live", "arrived" }, earlier)
					values[PROFILE] = sealed(shape.layout, { sessionId = "store.zone", lockExpiry = now }, settled)
					local taken = admitted(built, FIRST, "s2")
					expect(taken.ok):toBe(true)
					expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("admit:s2")
					consulted(scene.seen, { "live", "arrived" }, settled)
				end
			end
		)

		it("reads a stored lock that names no session as free for both the lapsed and the settled takeover", function()
			local layout = ProfileLayout.envelope
			local lapsed, first = assembled({ layout = layout })
			lapsed.world.commit(USER, FIRST, "First Hero")
			expect(admitted(first, FIRST, "s1").ok):toBe(true)
			lapsed.clock.now += LEASE_SECONDS + 1
			lapsed.world.scene.values[PROFILE] = sealed(layout, { sessionId = nil, lockExpiry = 9000000 }, row())
			expect(admitted(first, FIRST, "s2").ok):toBe(true)

			local scene, built = assembled({ layout = layout })
			scene.world.commit(USER, FIRST, "First Hero")
			expect(admitted(built, FIRST, "s1").ok):toBe(true)
			local values = scene.world.scene.values
			local now = scene.clock.now
			edit(values, Accounts.leaseKey(FIRST), function(fields: Value.Raw)
				fields.sessionId = "zone"
				fields.acquisitionId = "arrival:zone"
				fields.arrival = { sessionId = "zone", acquisitionId = "arrival:zone", fence = 1, arrivedAtUnix = now }
				fields.expiresAt = now + 1000
			end)
			local settled = row()
			settled.admission = "arrival:zone"
			values[PROFILE] = sealed(layout, { sessionId = nil, lockExpiry = 9000000 }, settled)
			expect(admitted(built, FIRST, "s2").ok):toBe(true)
		end)

		it("reports a value the layout cannot open with the layout's reason and never seeds over it", function()
			local throwing: ProfileLayout.Layout = {
				read = function(): (ProfileLayout.Stored?, string?)
					error("layout exploded")
				end,
				write = ProfileLayout.envelope.write,
			}
			local absent: ProfileLayout.Layout = {
				read = function(): (ProfileLayout.Stored?, string?)
					return nil, "not_found"
				end,
				write = ProfileLayout.envelope.write,
			}
			local cases: { { layout: ProfileLayout.Layout, stored: () -> unknown, reason: string } } = {
				{
					layout = ProfileLayout.envelope,
					stored = function(): unknown
						return {
							kind = "play.profile",
							version = 2,
							lock = { lockExpiry = 0 },
							revision = 1,
							data = row(),
						}
					end,
					reason = "envelope_unsupported",
				},
				{ layout = ProfileLayout.envelope, stored = row, reason = "record_foreign" },
				{
					layout = ProfileLayout.envelope,
					stored = function(): unknown
						return { kind = "play.profile", version = 1, revision = 1, data = "broken" }
					end,
					reason = "record_invalid",
				},
				{ layout = Accounts.flatLayout, stored = row, reason = "record_invalid" },
				{ layout = throwing, stored = row, reason = "layout_failed" },
				{ layout = absent, stored = row, reason = "record_invalid" },
			}
			for _, case in cases do
				local world = Accounts.new()
				local records, updates = counting(world.scene.store)
				local scene, built = assembled({ layout = case.layout, records = records })
				scene.world.commit(USER, FIRST, "First Hero")
				world.scene.values[PROFILE] = case.stored()
				local refused = admitted(built, FIRST, "s1")
				expect(refused.ok):toBe(false)
				expect(refused.reason):toBe(case.reason)
				expect(refused.releaseReason):toBeNil()
				expect(built.admission.leaseHeldSeconds(FIRST)):toBeNil()
				expect(world.scene.values[PROFILE]):toEqual(case.stored())
				expect(updates.count):toBe(0)
				expect(scene.world.scene.values[PROFILE]):toBeNil()
			end
		end)

		it("counts a profile the layout cannot open as live and as not arrived", function()
			local scene, built = assembled({ layout = ProfileLayout.envelope })
			scene.world.commit(USER, FIRST, "First Hero")
			expect(admitted(built, FIRST, "s1").ok):toBe(true)
			table.clear(scene.seen)
			local values = scene.world.scene.values
			local leaseKey = Accounts.leaseKey(FIRST)
			local now = scene.clock.now
			edit(values, leaseKey, function(fields: Value.Raw)
				fields.sessionId = "zone"
				fields.acquisitionId = "arrival:zone"
				fields.arrival = { sessionId = "zone", acquisitionId = "arrival:zone", fence = 1, arrivedAtUnix = now }
				fields.expiresAt = now + 100
			end)
			local settled = row()
			settled.admission = "arrival:zone"
			local newer =
				{ kind = "play.profile", version = 2, lock = { lockExpiry = 0 }, revision = 3, data = settled }
			values[PROFILE] = newer
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("arrival:zone")
			scene.clock.now += 101
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("arrival:zone")
			consulted(scene.seen, {}, nil)
			expect(values[PROFILE]):toBe(newer)
			values[PROFILE] = sealed(ProfileLayout.envelope, { sessionId = nil, lockExpiry = 0 }, settled)
			expect(admitted(built, FIRST, "s2").ok):toBe(true)
		end)

		it("writes nothing and names the layout's reason when the new profile cannot be sealed", function()
			local lossy: ProfileLayout.Layout = {
				read = ProfileLayout.envelope.read,
				write = function(stored: ProfileLayout.Stored): unknown
					local data = assert(Value.raw(stored.data))
					data.name = "Renamed"
					return ProfileLayout.envelope.write({
						lock = stored.lock,
						revision = stored.revision,
						data = data,
						ext = stored.ext,
					})
				end,
			}
			local throwing: ProfileLayout.Layout = {
				read = ProfileLayout.envelope.read,
				write = function(): unknown
					error("layout exploded")
				end,
			}
			local cases: { { layout: ProfileLayout.Layout, reason: string } } = {
				{ layout = lossy, reason = "layout_invalid" },
				{ layout = throwing, reason = "layout_failed" },
			}
			for _, case in cases do
				local world = Accounts.new()
				local records, updates = counting(world.scene.store)
				local scene, built = assembled({ layout = case.layout, records = records })
				scene.world.commit(USER, FIRST, "First Hero")
				local refused = admitted(built, FIRST, "s1")
				expect(refused.ok):toBe(false)
				expect(refused.reason):toBe(case.reason)
				expect(refused.releaseReason):toBeNil()
				expect(world.scene.values[PROFILE]):toBeNil()
				expect(updates.count):toBe(0)
				expect(built.admission.leaseHeldSeconds(FIRST)):toBeNil()
			end
		end)
	end)

	it("returns a frozen assembly with frozen account, admission and deletion groups", function()
		local _, built = assembled()
		expect(table.isfrozen(built)):toBe(true)
		expect(table.isfrozen(built.accounts)):toBe(true)
		expect(table.isfrozen(built.admission)):toBe(true)
		expect(table.isfrozen(built.deletion)):toBe(true)
	end)
end
