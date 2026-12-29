--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Assembly = require("./roster-lobby-assembly")
local Bdd = require("@verify/src/bdd")
local CoreDeletion = require("../core/identity/deletion")
local Creation = require("./character-creation")
local Deletion = require("./character-deletion")
local Lobby = require("./roster-lobby")
local Result = require("../kernel/result")
local Roster = require("../core/identity/roster")
local Routing = require("../core/identity/routing")
local Spec = require("../../tools/fixtures/spec")
local Store = require("../kernel/store")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type State = Accounts.State
type Profile = Accounts.Profile
type Config = Assembly.Config<Accounts.Extra, Accounts.Selection, Profile>
type Built = Assembly.Assembly<Accounts.Extra, Accounts.Selection, Profile>
type Options = {
	records: Store.Port?,
	retired: { [string]: boolean }?,
	refuseRetirement: string?,
	creation: ((Creation.AuthorityDependencies<Accounts.Extra>) -> (Creation.Authority<Accounts.Selection>?, string?))?,
	persistence: ((Deletion.PersistenceDependencies) -> (Deletion.Persistence?, string?))?,
}

local USER = 101
local FIRST = "character.a"
local SECOND = "character.b"
local LEASE_SECONDS = 180
local PROFILE_KEY = "profile/" .. FIRST

local roster = Roster.create(Accounts.policy)
local transactions = CoreDeletion.create(Accounts.policy)

local function retirementOf(retiredId: (Roster.CharacterIdentity) -> string?)
	local refused: { string } = {}
	local retired: { string } = {}
	return {
		prefix = Accounts.sealed,
		retiredId = retiredId,
		refused = function(_userId: number, characterId: string, reason: string)
			table.insert(refused, characterId .. ":" .. reason)
		end,
		retired = function(_userId: number, characterId: string, presetId: string)
			table.insert(retired, characterId .. ":" .. presetId)
		end,
	},
		refused,
		retired
end

local function retiringOver(account: State, submitError: string?)
	local retirement, refusals, reports = retirementOf(function(row: Roster.CharacterIdentity): string?
		return if row.characterId == FIRST then "retired.preset" else nil
	end)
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
		tombstoneFor = Spec.always({ ok = false, reason = "tombstone_absent" }),
		accountLimit = roster.ACCOUNT_LIMIT,
		retirement = retirement,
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
	local authorities = 0
	local retiredClasses = values.retired or {}
	local retirement, refused, retired = retirementOf(function(row: Roster.CharacterIdentity): string?
		return if retiredClasses[row.classId] then row.classId else nil
	end)
	local config: Config = {
		repository = world.repository,
		store = world.scene.store,
		records = values.records,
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
				return Accounts.liveHolder(record, at) ~= nil
			end,
			arrived = arrived,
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
					submit = Spec.always({ ok = false, error = reason }),
					restore = authority.restore,
					recentlyDeleted = authority.recentlyDeleted,
				},
					nil
			end
			return authority, nil
		end,
		retirement = if values.retired ~= nil then retirement else nil,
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
	}
end

local function assembled(options: Options?)
	local scene = harness(options)
	return scene, assert(scene.built, scene.reason)
end

local function inhabited(options: Options?)
	local scene, built = assembled(options)
	scene.world.commit(USER, FIRST, "First Hero")
	return scene, built, scene.world.scene.values
end

local function population(built: Built): number
	return #assert(built.accounts.load(USER).value).roster.characters
end

local function accountOf(characterIds: { string }): State
	local world = Accounts.new()
	for _, characterId in characterIds do
		world.commit(USER, characterId, if characterId == FIRST then "First Hero" else "Second Hero")
	end
	return Result.unwrap(world.repository.loadAccount(USER))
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

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roster lobby assembly admission", function()
		it("admits a committed character, seeds its profile once and releases the exact lease", function()
			local _, built, values = inhabited()
			local function storedName(): unknown
				return assert(Value.raw(values[PROFILE_KEY])).name
			end
			local first = admitted(built, FIRST, "s1")
			expect(first.ok):toBe(true)
			local lease = assert(first.lease)
			Spec.is(lease.acquisitionId, "admit:s1", storedName(), "First Hero")
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			local released = built.accounts.releaseLease(USER, FIRST, "s1", lease.acquisitionId, lease.revision)
			Spec.is(released.ok, true, admitted(built, FIRST, "s2").ok, true, storedName(), "First Hero")
		end)

		it("keeps a lapsed lease while its holder's profile session lives and takes it over once it ends", function()
			local scene, built, values = inhabited()
			expect(admitted(built, FIRST, "s1").ok):toBe(true)
			edit(values, PROFILE_KEY, function(fields: Value.Raw)
				fields.lock = { sessionId = "s1", expiresAt = scene.clock.now + 600 }
			end)
			scene.clock.now += LEASE_SECONDS + 1
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			expect(built.admission.leaseHeldSeconds(FIRST)):toBe(0)
			edit(values, PROFILE_KEY, function(fields: Value.Raw)
				fields.lock = nil
			end)
			expect(admitted(built, FIRST, "s2").ok):toBe(true)
		end)

		it("takes over an unexpired lease only once the holder's arrival has settled into the profile", function()
			local scene, built, values = inhabited()
			expect(admitted(built, FIRST, "s1").ok):toBe(true)
			local leaseKey = Accounts.leaseKey(FIRST)
			edit(values, leaseKey, function(fields: Value.Raw)
				fields.sessionId = "zone"
				fields.acquisitionId = "arrival:zone"
				fields.arrival = { sessionId = "zone", acquisitionId = "arrival:zone", fence = 1, arrivedAtUnix = 1000 }
				fields.expiresAt = scene.clock.now + 1000
			end)
			edit(values, PROFILE_KEY, function(fields: Value.Raw)
				fields.admission = "arrival:zone"
				fields.lock = { sessionId = "zone", expiresAt = scene.clock.now + 300 }
			end)
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			expect(built.admission.leaseHeldSeconds(FIRST)):toBe(1000)
			edit(values, PROFILE_KEY, function(fields: Value.Raw)
				fields.lock = nil
				fields.admission = "arrival:earlier"
			end)
			expect(admitted(built, FIRST, "s2").reason):toBe("lease_held")
			expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("arrival:zone")
			edit(values, PROFILE_KEY, function(fields: Value.Raw)
				fields.admission = "arrival:zone"
			end)
			expect(admitted(built, FIRST, "s2").ok):toBe(true)
			expect(assert(Value.raw(values[leaseKey])).acquisitionId):toBe("admit:s2")
		end)

		it("never turns an unreadable profile into a fresh one and releases the lease it took", function()
			local failing: Store.Port = {
				read = Spec.always(Result.fail("read_failed")),
				update = Spec.always(Result.fail("store_failure")),
			}
			local scene, built = inhabited({ records = failing })
			expect(admitted(built, FIRST, "s1").reason):toBe("profile_read_failed")
			expect(scene.world.scene.values[PROFILE_KEY]):toBeNil()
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
			Spec.is(held.ok, true, built.admission.leaseHeldSeconds(FIRST), 27)
		end)
	end)

	describe("roster lobby assembly accounts", function()
		it("acknowledges a retirement notice with one revision-checked write", function()
			local scene, built = inhabited()
			local account = assert(built.accounts.load(USER).value)
			local acknowledge = assert(built.accounts.acknowledgeRetirement)
			local saved = assert(acknowledge(account))
			expect(saved.revision):toBe(account.revision + 1)
			scene.world.commit(USER, SECOND, "Second Hero")
			local stale, reason = acknowledge(saved)
			Spec.is(stale, nil, reason ~= nil, true)
			expect(built.accounts.accountLimit):toBe(roster.ACCOUNT_LIMIT)
			expect(built.accounts.realmLimit):toBe(roster.REALM_LIMIT)
		end)

		it("retires characters the catalog stopped offering before the roster is read and reports each once", function()
			local scene, built = inhabited({ retired = { fighter = true } })
			scene.world.commit(USER, SECOND, "Second Hero")
			local loaded = built.accounts.load(USER)
			Spec.is(loaded.ok, true, #assert(loaded.value).roster.characters, 0)
			table.sort(scene.retired)
			expect(scene.retired):toEqual({ FIRST .. ":fighter", SECOND .. ":fighter" })
			expect(built.deletion.recent(USER)):toEqual({})
			local tombstone = built.persistence.tombstoneFor(USER, FIRST)
			Spec.is(tombstone.ok, true, population(built), 0, #scene.retired, 2)
		end)

		it("serves the roster when a retirement is refused, naming the refusal and settling nothing", function()
			local scene, built = inhabited({ retired = { fighter = true }, refuseRetirement = "lease_unavailable" })
			local loaded = built.accounts.load(USER)
			Spec.is(loaded.ok, true, #assert(loaded.value).roster.characters, 1)
			Spec.equal(scene.refused, { FIRST .. ":lease_unavailable" }, scene.retired, {})
		end)
	end)

	describe("roster lobby assembly retirement loader", function()
		it("keeps the retired character on the roster when its retirement is refused", function()
			local account = accountOf({ FIRST, SECOND })
			local load, refusals, reports, submits = retiringOver(account, "phase_order")
			expect(#Result.unwrap(load(USER)).roster.characters):toBe(2)
			Spec.equal(refusals, { FIRST .. ":phase_order" }, reports, {})
			expect(submits()):toBe(1)
		end)

		it("settles a stranded deletion view so the other characters stay selectable", function()
			local account = accountOf({ SECOND })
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
			Spec.is(Result.unwrap(load(USER)).activeDeletion, false, stranded.activeDeletion ~= false, true)
			expect(refusals):toEqual({ SECOND .. ":phase_order" })
		end)

		it("returns the untouched account when nothing is retired", function()
			local account = accountOf({ SECOND })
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
			Spec.is(port.resolve(selected, nil, "door.vault"), nil, seen[#seen], "door.vault:")
		end)
	end)

	describe("roster lobby assembly deletion", function()
		it("deletes and restores through the player's authority and lists only the countdown fields", function()
			local _, built = inhabited()
			expect(built.deletion.delete(USER, FIRST).ok):toBe(true)
			local rows = assert(built.deletion.recent(USER))
			expect(#rows):toBe(1)
			local row = assert(Value.raw(rows[1]))
			Spec.is(row.characterId, FIRST, row.displayName, "First Hero")
			Spec.is(row.restorableUntilUnix, nil, row.deletedAtUnix, nil)
			Spec.is(type(row.daysRemaining), "number", built.deletion.restore(USER, FIRST).ok, true)
			expect(built.deletion.recent(USER)):toEqual({})
			expect(population(built)):toBe(1)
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
				Spec.is(scene.built, nil, scene.reason, case.reason)
			end
		end)

		it("answers deletion and restoration with the authority's own result records", function()
			local _, built = inhabited()
			local deleted = built.deletion.delete(USER, FIRST)
			Spec.is(deleted.ok, true, deleted.error, nil)
			expect(deleted.deletion):toEqual({ deleted = true, characterId = FIRST, name = "First Hero" })
			local again = built.deletion.delete(USER, FIRST)
			Spec.is(again.ok, false, again.error, "character_absent", again.deletion, nil)
			local restored = built.deletion.restore(USER, FIRST)
			Spec.is(restored.ok, true, restored.error, nil)
			expect(restored.restoration):toEqual({ restored = true, characterId = FIRST, name = "First Hero" })
			local missing = built.deletion.restore(USER, FIRST)
			Spec.is(missing.ok, false, missing.error, "tombstone_absent", missing.restoration, nil)
		end)
	end)

	it("returns a frozen assembly with frozen account, admission and deletion groups", function()
		local _, built = assembled()
		Spec.is(table.isfrozen(built), true, table.isfrozen(built.accounts), true)
		Spec.is(table.isfrozen(built.admission), true, table.isfrozen(built.deletion), true)
	end)
end
