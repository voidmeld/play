--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local ProfileAdmission = require("./character-profile-admission")
local ProfileLayout = require("../core/persistence/profile-layout")
local Result = require("../kernel/result")
local SessionLock = require("../core/persistence/session-lock")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Profile = Accounts.Profile
type Context = Accounts.Context
type Profiles = ProfileAdmission.Profiles<Profile>

local CHARACTER = "character.a"
local OTHER = "character.b"
local REQUEST = { userId = 101, characterId = CHARACTER, sessionId = "session.1", acquisitionId = "acquire.1" }
local RELEASE = "release:" .. CHARACTER .. ":session.1:acquire.1:1"

type Overrides = {
	account: unknown?,
	loadAccount: ((number) -> unknown)?,
	acquireLease: ((number, string, string, string) -> unknown)?,
	releaseLease: ((number, string, string, string, number) -> unknown)?,
	readProfile: ((Context) -> unknown)?,
	createProfile: ((Context, Profile) -> unknown)?,
	clock: (() -> number)?,
	profiles: Profiles?,
}

local function committed(): Accounts.State
	local world = Accounts.new()
	world.commit(101, CHARACTER, "Example One")
	return Result.unwrap(world.repository.loadAccount(101))
end

local function both(): Accounts.State
	local world = Accounts.new()
	world.commit(101, CHARACTER, "Example One")
	world.commit(101, OTHER, "Example Two")
	return Result.unwrap(world.repository.loadAccount(101))
end

local function unsettled(): Accounts.State
	local world = Accounts.new()
	return (world.begin(101, CHARACTER, "Example One"))
end

local function profilesWith(context: ((Context?) -> Context?)?): Profiles
	return {
		key = Accounts.profiles.key,
		context = context or Accounts.profiles.context,
		normalize = Accounts.profiles.normalize,
		blank = Accounts.profiles.blank,
	}
end

local function admitter(values: Overrides, trace: { string }): ProfileAdmission.Admit<Profile>
	local account = if values.account ~= nil then values.account else committed()
	return Accounts.admission.admitter({
		loadAccount = values.loadAccount or function(): unknown
			table.insert(trace, "load")
			return { ok = true, value = account }
		end,
		acquireLease = values.acquireLease
			or function(_userId: number, characterId: string, sessionId: string, acquisitionId: string): unknown
				table.insert(trace, "acquire")
				return {
					ok = true,
					value = {
						characterId = characterId,
						sessionId = sessionId,
						acquisitionId = acquisitionId,
						revision = 1,
					},
				}
			end,
		releaseLease = values.releaseLease or function(
			_userId: number,
			characterId: string,
			sessionId: string,
			acquisitionId: string,
			revision: number
		): unknown
			table.insert(trace, `release:{characterId}:{sessionId}:{acquisitionId}:{revision}`)
			return { ok = true }
		end,
		readProfile = values.readProfile or function(): unknown
			table.insert(trace, "read")
			return { ok = false, reason = "not_found" }
		end,
		createProfile = values.createProfile or function(_context: Context, profile: Profile): unknown
			table.insert(trace, "create")
			return { ok = true, value = profile }
		end,
		clock = values.clock or function(): number
			return 10
		end,
		profiles = values.profiles or profilesWith(),
	})
end

local function created(): Profile
	return assert(admitter({}, {})(REQUEST).profile)
end

local function withField(profile: Profile, field: string, value: unknown): { [unknown]: unknown }
	local row = table.clone(assert(Value.raw(profile)))
	row[field] = value
	return row
end

local function memoryWorld(clock: { now: number }?)
	local time = clock or { now = 10 }
	local world = Accounts.new(nil, function(): number
		return time.now
	end)
	world.commit(101, CHARACTER, "Example One")
	return world, time
end

local function lockedProfile(world: typeof(Accounts.new()), sessionId: string, expiresAt: number)
	local key = assert(Accounts.profiles.key(CHARACTER))
	local row = table.clone(assert(Value.raw(world.scene.values[key])))
	row.lock = { sessionId = sessionId, expiresAt = expiresAt }
	world.scene.values[key] = table.freeze(row)
end

local function leaseRow(world: typeof(Accounts.new())): { [unknown]: unknown }
	return assert(Value.raw(world.scene.values[Accounts.leaseKey(CHARACTER)]))
end

local KEY = "profile/" .. CHARACTER

type Shape = { name: string, layout: ProfileLayout.Layout, created: (Value.Raw) -> Value.Raw }

local shapes: { Shape } = {
	{
		name = "envelope",
		layout = ProfileLayout.envelope,
		created = function(data: Value.Raw): Value.Raw
			return { kind = "play.profile", version = 1, lock = { lockExpiry = 0 }, revision = 1, data = data }
		end,
	},
	{
		name = "flat",
		layout = Accounts.flatLayout,
		created = function(data: Value.Raw): Value.Raw
			local row = table.clone(data)
			row.__revision = 1
			return row
		end,
	},
}

local function row(): Value.Raw
	return assert(Value.raw(created()))
end

local function sealed(layout: ProfileLayout.Layout, lock: SessionLock.LockState, data: unknown): unknown
	return assert(ProfileLayout.seal(layout, { lock = lock, revision = 2, data = data, ext = nil }))
end

local function layoutWorld(layout: ProfileLayout.Layout?)
	local world, time = memoryWorld()
	local normalized: { unknown } = {}
	local held: { unknown } = {}
	local updates = { count = 0 }
	local binding = Accounts.admission.binding({
		loadAccount = function(userId: number): unknown
			return world.repository.loadAccount(userId)
		end,
		store = {
			read = world.scene.store.read,
			update = function(key: string, transform: (unknown) -> unknown)
				if key == KEY then
					updates.count += 1
				end
				return world.scene.store.update(key, transform)
			end,
		},
		layout = layout,
		leaseKey = Accounts.leaseKey,
		profiles = {
			key = Accounts.profiles.key,
			context = Accounts.profiles.context,
			normalize = function(raw: unknown, context: Context?, now: number)
				table.insert(normalized, raw)
				return Accounts.profiles.normalize(raw, context, now)
			end,
			blank = Accounts.profiles.blank,
		},
		liveHolder = function(record: unknown, now: number): string?
			table.insert(held, if record == nil then "absent" else record)
			return Accounts.liveHolder(record, now)
		end,
		clock = function(): number
			return time.now
		end,
	})
	return {
		world = world,
		binding = binding,
		time = time,
		normalized = normalized,
		held = held,
		updates = updates,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roblox character-profile-admission requests", function()
		it("seeds a missing profile from the committed seed and keeps the acquired lease", function()
			local trace: { string } = {}
			local result = admitter({}, trace)(REQUEST)
			expect(result.ok):toBe(true)
			expect(result.lease):toEqual({
				characterId = CHARACTER,
				sessionId = "session.1",
				acquisitionId = "acquire.1",
				revision = 1,
			})
			expect(result.releaseReason):toBeNil()
			expect(result.context):toEqual({
				userId = 101,
				characterId = CHARACTER,
				key = "profile/" .. CHARACTER,
				sessionId = "session.1",
				acquisitionId = "acquire.1",
				leaseRevision = 1,
			})
			local profile = assert(result.profile)
			expect(profile.name):toBe("Example One")
			expect(profile.realmId):toBe("red")
			expect(trace):toEqual({ "load", "acquire", "read", "create" })
		end)

		it("replays an existing profile without a second create", function()
			local trace: { string } = {}
			local stored: unknown = nil
			local run = admitter({
				readProfile = function(): unknown
					table.insert(trace, "read")
					return if stored == nil then { ok = false, reason = "not_found" } else { ok = true, value = stored }
				end,
				createProfile = function(_context: Context, profile: Profile): unknown
					table.insert(trace, "create")
					stored = profile
					return { ok = true, value = profile }
				end,
			}, trace)
			expect(run(REQUEST).ok):toBe(true)
			expect(run(REQUEST).ok):toBe(true)
			expect(trace):toEqual({ "load", "acquire", "read", "create", "load", "acquire", "read" })
		end)

		it("refuses another character's stored profile and releases, while that character admits", function()
			local account = both()
			local requestB = table.clone(REQUEST)
			requestB.characterId = OTHER
			local storedB = assert(admitter({ account = account }, {})(requestB).profile)
			local trace: { string } = {}
			local reading = function(): unknown
				table.insert(trace, "read")
				return { ok = true, value = storedB }
			end
			local result = admitter({ account = account, readProfile = reading }, trace)(REQUEST)
			expect(result.reason):toBe("profile_mismatch")
			expect(trace):toEqual({ "load", "acquire", "read", RELEASE })
			trace = {}
			expect(admitter({ account = account, readProfile = reading }, trace)(requestB).ok):toBe(true)
			expect(trace):toEqual({ "load", "acquire", "read" })
		end)

		it("refuses unowned and unsettled selections before any lease", function()
			local trace: { string } = {}
			local foreign = table.clone(REQUEST)
			foreign.characterId = OTHER
			local unowned = admitter({}, trace)(foreign)
			expect(unowned.reason):toBe("character_unowned")
			expect(unowned.lease):toBeNil()
			expect(trace):toEqual({ "load" })
			trace = {}
			expect(admitter({ account = Accounts.accounts.empty(101) }, trace)(REQUEST).reason):toBe(
				"character_unowned"
			)
			expect(trace):toEqual({ "load" })
			trace = {}
			expect(admitter({ account = unsettled() }, trace)(REQUEST).reason):toBe("selection_invalid")
			expect(trace):toEqual({ "load" })
		end)

		it("refuses a seed its catalog no longer offers before any lease", function()
			local trace: { string } = {}
			local world = Accounts.new()
			world.commit(101, CHARACTER, "Example One", "green")
			local account = Result.unwrap(world.repository.loadAccount(101))
			local narrowed = ProfileAdmission.create({
				account = Accounts.accounts,
				seed = {
					offered = function(seed): boolean
						return seed.realmId == "red"
					end,
					project = Accounts.seeding.project,
					matches = Accounts.seeding.matches,
				},
				leases = Accounts.leases,
				leaseSeconds = 180,
			})
			local admit = narrowed.admitter({
				loadAccount = function(): unknown
					table.insert(trace, "load")
					return { ok = true, value = account }
				end,
				acquireLease = function(): unknown
					table.insert(trace, "acquire")
					return { ok = false, reason = "lease_held" }
				end,
				releaseLease = function(): unknown
					return { ok = true }
				end,
				readProfile = function(): unknown
					return { ok = false, reason = "not_found" }
				end,
				createProfile = function(): unknown
					return { ok = false, reason = "store_failure" }
				end,
				clock = function(): number
					return 10
				end,
				profiles = profilesWith(),
			})
			expect(admit(REQUEST).reason):toBe("selection_invalid")
			expect(trace):toEqual({ "load" })
		end)

		it("admits on a held account of the same user without loading one", function()
			local trace: { string } = {}
			local request = table.clone(REQUEST)
			request.account = committed()
			local checked = assert(Accounts.admission.validateRequest(request))
			expect(checked.account):toBe(request.account)
			local result = admitter({}, trace)(request)
			expect(result.ok):toBe(true)
			expect(trace):toEqual({ "acquire", "read", "create" })
		end)

		it("refuses a held account that is not this user's with the reason a load would give", function()
			local other = Accounts.new()
			other.commit(202, CHARACTER, "Example One")
			local foreign = Result.unwrap(other.repository.loadAccount(202))
			for _, held in { foreign, Accounts.accounts.empty(202), {}, true, "account", false } do
				local trace: { string } = {}
				local request = table.clone(REQUEST)
				request.account = held
				local refused = admitter({}, trace)(request)
				expect(refused.reason):toBe("account_invalid")
				expect(refused.lease):toBeNil()
				expect(trace):toEqual({})
				local loaded = admitter({ account = held }, trace)(REQUEST)
				expect(loaded.reason):toBe(refused.reason)
				expect(trace):toEqual({ "load" })
			end
		end)

		it("refuses malformed requests and failed account reads before any lease", function()
			local trace: { string } = {}
			local run = admitter({}, trace)
			for _, request in
				{
					{},
					{ userId = 0, characterId = CHARACTER, sessionId = "s", acquisitionId = "a" },
					{ userId = 101, characterId = "", sessionId = "s", acquisitionId = "a" },
					{ userId = 101, characterId = CHARACTER, sessionId = "s", acquisitionId = "a", extra = true },
				}
			do
				expect(run(request).reason):toBe("request_invalid")
			end
			expect(trace):toEqual({})
			for _, loaded in { { ok = false, reason = "store_failure" }, { ok = true }, "broken" } do
				local failed = admitter({
					loadAccount = function(): unknown
						table.insert(trace, "load")
						return loaded
					end,
				}, trace)(REQUEST)
				expect(failed.reason):toBe("account_read_failed")
			end
			expect(trace):toEqual({ "load", "load", "load" })
		end)
	end)

	describe("roblox character-profile-admission leases", function()
		it("rejects a refused, malformed or foreign lease without a release", function()
			for _, lease in
				{
					{ ok = false, reason = "held" },
					{ ok = true, value = {} },
					{
						ok = true,
						value = {
							characterId = CHARACTER,
							sessionId = "session.1",
							acquisitionId = "acquire.1",
							revision = 1,
							extra = true,
						},
					},
					{
						ok = true,
						value = {
							characterId = CHARACTER,
							sessionId = "session.2",
							acquisitionId = "acquire.1",
							revision = 1,
						},
					},
				}
			do
				local trace: { string } = {}
				local result = admitter({
					acquireLease = function(): unknown
						table.insert(trace, "acquire")
						return lease
					end,
				}, trace)(REQUEST)
				expect(result.ok):toBe(false)
				expect(result.lease):toBeNil()
				expect(trace):toEqual({ "load", "acquire" })
			end
			expect(admitter({
				acquireLease = function(): unknown
					return { ok = false, reason = "lease_held" }
				end,
			}, {})(REQUEST).reason):toBe("lease_held")
		end)

		it("withholds an invalid context and keeps the exact lease when its release fails", function()
			local trace: { string } = {}
			local result = admitter({
				profiles = profilesWith(function(): Context?
					return nil
				end),
				releaseLease = function(_userId, characterId, sessionId, acquisitionId, revision): unknown
					table.insert(trace, `release:{characterId}:{sessionId}:{acquisitionId}:{revision}`)
					return { ok = false, reason = "store_failure" }
				end,
			}, trace)(REQUEST)
			expect(result.reason):toBe("context_invalid")
			expect(result.context):toBeNil()
			expect(result.profile):toBeNil()
			expect(result.releaseReason):toBe("release_failed")
			expect(assert(result.lease).revision):toBe(1)
			expect(trace):toEqual({ "load", "acquire", RELEASE })
		end)

		it("releases exactly once on every failure after the lease is held", function()
			local cases: { { reason: string, overrides: Overrides } } = {
				{
					reason = "clock_invalid",
					overrides = {
						clock = function(): number
							return -1
						end,
					},
				},
				{
					reason = "profile_projection_failed",
					overrides = {
						profiles = {
							key = Accounts.profiles.key,
							context = Accounts.profiles.context,
							normalize = Accounts.profiles.normalize,
							blank = function(): (Profile?, string?)
								return nil, "blank_unavailable"
							end,
						},
					},
				},
				{
					reason = "profile_create_failed",
					overrides = {
						createProfile = function(): unknown
							return { ok = false, reason = "store_failed" }
						end,
					},
				},
			}
			for _, read in
				{
					{ ok = false, reason = "store_failed" },
					{ ok = false, reason = "broken" },
					{ ok = false, reason = "not_found", extra = true },
				}
			do
				table.insert(cases, {
					reason = "profile_read_failed",
					overrides = {
						readProfile = function(): unknown
							return read
						end,
					},
				})
			end
			for _, case in cases do
				local trace: { string } = {}
				local result = admitter(case.overrides, trace)(REQUEST)
				expect(result.reason):toBe(case.reason)
				expect(result.releaseReason):toBeNil()
				local releases = 0
				for _, step in trace do
					if step == RELEASE then
						releases += 1
					end
				end
				expect(releases):toBe(1)
				expect(trace[#trace]):toBe(RELEASE)
			end
		end)

		it("rereads only an already_exists collision and never converts it into a create", function()
			local trace: { string } = {}
			local result = admitter({
				readProfile = function(): unknown
					table.insert(trace, "read")
					return { ok = false, reason = "not_found" }
				end,
				createProfile = function(): unknown
					table.insert(trace, "create")
					return { ok = false, reason = "already_exists" }
				end,
			}, trace)(REQUEST)
			expect(result.reason):toBe("profile_collision")
			expect(trace):toEqual({ "load", "acquire", "read", "create", "read", RELEASE })
			local winner = created()
			local reads = 0
			trace = {}
			result = admitter({
				readProfile = function(): unknown
					reads += 1
					table.insert(trace, "read")
					return if reads == 1 then { ok = false, reason = "not_found" } else { ok = true, value = winner }
				end,
				createProfile = function(): unknown
					table.insert(trace, "create")
					return { ok = false, reason = "already_exists" }
				end,
			}, trace)(REQUEST)
			expect(result.ok):toBe(true)
			expect(result.profile):toEqual(winner)
			expect(trace):toEqual({ "load", "acquire", "read", "create", "read" })
		end)
	end)

	describe("roblox character-profile-admission stored profiles", function()
		it("refuses a record below the readable floor without changing it and releases", function()
			local stored = withField(created(), "version", 1)
			local before = table.clone(stored)
			local trace: { string } = {}
			local result = admitter({
				readProfile = function(): unknown
					table.insert(trace, "read")
					return { ok = true, value = stored }
				end,
			}, trace)(REQUEST)
			expect(result.reason):toBe("profile_invalid")
			expect(result.profileInvalid):toEqual({ reason = "below_floor", field = "version" })
			expect(result.profile):toBeNil()
			expect(stored):toEqual(before)
			expect(trace):toEqual({ "load", "acquire", "read", RELEASE })
		end)

		it("reports the unknown field of a current record and releases without admission", function()
			local trace: { string } = {}
			local result = admitter({
				readProfile = function(): unknown
					table.insert(trace, "read")
					return { ok = true, value = withField(created(), "futureField", true) }
				end,
			}, trace)(REQUEST)
			expect(result.reason):toBe("profile_invalid")
			expect(result.profileInvalid):toEqual({ reason = "unknown_field", field = "futureField" })
			expect(trace):toEqual({ "load", "acquire", "read", RELEASE })
		end)

		it("refuses a stored profile that drifted from its committed seed", function()
			local drifts: { { field: string, value: unknown } } = {
				{ field = "name", value = "Renamed" },
				{ field = "classId", value = "ranger" },
				{ field = "userId", value = 202 },
			}
			for _, drift in drifts do
				local trace: { string } = {}
				local result = admitter({
					readProfile = function(): unknown
						table.insert(trace, "read")
						return { ok = true, value = withField(created(), drift.field, drift.value) }
					end,
				}, trace)(REQUEST)
				expect(result.reason):toBe("profile_mismatch")
				expect(trace):toEqual({ "load", "acquire", "read", RELEASE })
			end
		end)

		it("carries a selection only from a settled account whose one seed matches the profile", function()
			local account = committed()
			local profile = created()
			expect(Accounts.admission.carrier(account, profile)):toEqual({ userId = 101, characterId = CHARACTER })
			local function rejected(rawAccount: unknown, rawProfile: unknown, reason: string)
				local carried, refusal = Accounts.admission.carrier(rawAccount, rawProfile)
				expect(carried):toBeNil()
				expect(refusal):toBe(reason)
			end
			rejected({}, profile, "account_invalid")
			rejected(setmetatable({}, {}), profile, "account_invalid")
			rejected(unsettled(), profile, "account_unsettled")
			rejected(account, {}, "profile_invalid")
			rejected(account, setmetatable(table.clone(assert(Value.raw(profile))), {}), "profile_invalid")
			rejected(account, withField(profile, "name", "Renamed"), "profile_invalid")
			rejected(account, table.freeze(withField(profile, "name", "Renamed")), "selection_invalid")
			rejected(account, table.freeze(withField(profile, "characterId", OTHER)), "selection_invalid")
			rejected(Accounts.accounts.empty(101), profile, "selection_invalid")
		end)
	end)

	describe("roblox character-profile-admission store binding", function()
		it("hydrates the committed character and shares the scoped lease with direct release", function()
			local world = memoryWorld()
			local binding = world.admission()
			local admitted = binding.admit(REQUEST)
			expect(admitted.ok):toBe(true)
			local profile = assert(Value.raw(world.scene.values["profile/" .. CHARACTER]))
			expect(profile.characterId):toBe(CHARACTER)
			expect(leaseRow(world).expiresAt):toBe(190)
			local revision = assert(admitted.lease).revision
			local competing = table.clone(REQUEST)
			competing.sessionId = "foreign"
			competing.acquisitionId = "foreign"
			expect(binding.admit(competing).reason):toBe("lease_held")
			expect(binding.lease.acquire(CHARACTER, "foreign", "foreign", 10, 180).ok):toBe(false)
			expect(binding.release(101, CHARACTER, "foreign", "foreign", revision)):toEqual({
				ok = false,
				reason = "release_failed",
			})
			expect(leaseRow(world).sessionId):toBe("session.1")
			expect(binding.release(101, CHARACTER, "session.1", "acquire.1", revision)):toEqual({ ok = true })
			expect(leaseRow(world).sessionId):toBeNil()
		end)

		it("renews the admission lease and releases only the renewed revision", function()
			local world = memoryWorld()
			local binding = world.admission()
			local admitted = binding.admit(REQUEST)
			local revision = assert(admitted.lease).revision
			local renewed = binding.lease.renew(CHARACTER, "session.1", "acquire.1", revision)
			expect(renewed.ok):toBe(true)
			local next = assert(renewed.value).revision
			expect(next):toBe(revision + 1)
			expect(binding.release(101, CHARACTER, "session.1", "acquire.1", revision).ok):toBe(false)
			expect(binding.release(101, CHARACTER, "session.1", "acquire.1", next).ok):toBe(true)
			expect(binding.lease.acquire(CHARACTER, "next", "next", 11, 180).ok):toBe(true)
		end)

		it("keeps a lapsed lease while its holder's profile session is live, then allows takeover", function()
			local world = memoryWorld()
			local binding = world.admission()
			expect(binding.admit(REQUEST).ok):toBe(true)
			lockedProfile(world, "session.1", 480)
			expect(binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).reason):toBe("lease_held")
			expect(leaseRow(world).sessionId):toBe("session.1")
			lockedProfile(world, "session.1", 200)
			expect(binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).ok):toBe(true)
			expect(leaseRow(world).sessionId):toBe("foreign")
		end)

		it("keeps a lapsed lease when the live-holder hook throws", function()
			local world = memoryWorld()
			expect(world.admission().admit(REQUEST).ok):toBe(true)
			lockedProfile(world, "session.1", 200)
			local binding = Accounts.admission.binding({
				loadAccount = function(userId: number): unknown
					return world.repository.loadAccount(userId)
				end,
				store = world.scene.store,
				leaseKey = Accounts.leaseKey,
				profiles = Accounts.profiles,
				liveHolder = function(): string?
					error("holder unavailable")
				end,
				clock = function(): number
					return 300
				end,
			})
			expect(binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).ok):toBe(false)
			expect(leaseRow(world).sessionId):toBe("session.1")
		end)

		it("reads the holder's profile outside the atomic lease update", function()
			local world = memoryWorld()
			local inside = false
			local reads = 0
			local port = {
				read = function(key: string)
					assert(not inside, "profile read inside an atomic update")
					reads += 1
					return world.scene.store.read(key)
				end,
				update = function(key: string, transform: (unknown) -> unknown)
					return world.scene.store.update(key, function(current: unknown): unknown
						inside = true
						local value = transform(current)
						inside = false
						return value
					end)
				end,
			}
			local binding = Accounts.admission.binding({
				loadAccount = function(userId: number): unknown
					return world.repository.loadAccount(userId)
				end,
				store = port,
				leaseKey = Accounts.leaseKey,
				profiles = Accounts.profiles,
				liveHolder = Accounts.liveHolder,
				clock = function(): number
					return 300
				end,
			})
			expect(binding.admit(REQUEST).ok):toBe(true)
			lockedProfile(world, "session.1", 200)
			expect(binding.lease.acquire(CHARACTER, "next", "next", 600, 180).ok):toBe(true)
			expect(reads > 0):toBe(true)
		end)

		it("consumes a departure fence once and refuses its replay by a later arrival", function()
			local world = memoryWorld()
			local binding = world.admission()
			local departure = binding.lease.acquire(CHARACTER, "door", "departure", 1, 180)
			expect(departure.ok):toBe(true)
			local fence = assert(departure.value).revision
			expect(binding.lease.release(CHARACTER, "door", "departure", fence).ok):toBe(true)
			local arrived = binding.admit(REQUEST)
			expect(arrived.ok):toBe(true)
			local claim = {
				characterId = CHARACTER,
				sessionId = "session.1",
				acquisitionId = "acquire.1",
				revision = assert(arrived.lease).revision,
				fence = fence,
				atUnix = 10,
			}
			expect(binding.fence(claim)):toEqual({ ok = true })
			expect(binding.release(101, CHARACTER, "session.1", "acquire.1", claim.revision).ok):toBe(true)
			local nextRequest = table.clone(REQUEST)
			nextRequest.sessionId, nextRequest.acquisitionId = "server.2", "arrival.2"
			local nextArrival = binding.admit(nextRequest)
			expect(nextArrival.ok):toBe(true)
			claim.sessionId = "server.2"
			claim.acquisitionId = "arrival.2"
			claim.revision = assert(nextArrival.lease).revision
			expect(binding.fence(claim).ok):toBe(false)
			expect(assert(Value.raw(leaseRow(world).arrival)).sessionId):toBe("session.1")
			expect(binding.release(101, CHARACTER, "server.2", "arrival.2", claim.revision).ok):toBe(true)
		end)

		it("releases its lease when the profile store read fails", function()
			local world = memoryWorld()
			local key = assert(Accounts.profiles.key(CHARACTER))
			local binding = Accounts.admission.binding({
				loadAccount = function(userId: number): unknown
					return world.repository.loadAccount(userId)
				end,
				store = {
					read = function(read: string)
						if read == key then
							return Result.fail("store_failure")
						end
						return world.scene.store.read(read)
					end,
					update = world.scene.store.update,
				},
				leaseKey = Accounts.leaseKey,
				profiles = Accounts.profiles,
				liveHolder = Accounts.liveHolder,
				clock = function(): number
					return 10
				end,
			})
			local result = binding.admit(REQUEST)
			expect(result.reason):toBe("profile_read_failed")
			expect(result.releaseReason):toBeNil()
			expect(leaseRow(world).sessionId):toBeNil()
			expect(world.scene.values[key]):toBeNil()
		end)

		it("returns a concurrent winner's profile instead of claiming its own create", function()
			local world = memoryWorld()
			local key = assert(Accounts.profiles.key(CHARACTER))
			local winner = created()
			local binding = Accounts.admission.binding({
				loadAccount = function(userId: number): unknown
					return world.repository.loadAccount(userId)
				end,
				store = {
					read = world.scene.store.read,
					update = function(updated: string, transform: (unknown) -> unknown)
						if updated == key then
							transform(nil)
							world.scene.values[key] = winner
							return world.scene.store.update(updated, transform)
						end
						return world.scene.store.update(updated, transform)
					end,
				},
				leaseKey = Accounts.leaseKey,
				profiles = Accounts.profiles,
				liveHolder = Accounts.liveHolder,
				clock = function(): number
					return 10
				end,
			})
			local result = binding.admit(REQUEST)
			expect(result.ok):toBe(true)
			expect(result.profile):toEqual(winner)
			expect(world.scene.values[key]):toEqual(winner)
		end)
	end)

	describe("roblox character-profile-admission profile layout", function()
		local function consulted(held: { unknown }, expected: unknown)
			expect(#held > 0):toBe(true)
			for _, record in held do
				expect(record):toEqual(expected)
			end
			table.clear(held)
		end

		it("stores a created profile in the layout's shape and admits it again through the layout", function()
			for _, shape in shapes do
				local f = layoutWorld(shape.layout)
				local admitted = f.binding.admit(REQUEST)
				expect(admitted.ok):toBe(true)
				local profile = assert(admitted.profile)
				expect(profile):toEqual(created())
				expect(f.world.scene.values[KEY]):toEqual(shape.created(row()))
				expect(f.normalized):toEqual({ row() })
				expect(f.updates.count):toBe(1)
				local revision = assert(admitted.lease).revision
				expect(f.binding.release(101, CHARACTER, "session.1", "acquire.1", revision).ok):toBe(true)
				local rival = table.clone(REQUEST)
				rival.sessionId, rival.acquisitionId = "session.2", "acquire.2"
				local again = f.binding.admit(rival)
				expect(again.ok):toBe(true)
				expect(again.profile):toEqual(profile)
				expect(f.world.scene.values[KEY]):toEqual(shape.created(row()))
				expect(f.normalized):toEqual({ row(), row() })
				expect(f.updates.count):toBe(1)
			end
		end)

		it("hands normalize and the live-holder hook only the layout's data", function()
			for _, shape in shapes do
				local f = layoutWorld(shape.layout)
				local data = row()
				data.level = 7
				data.lock = { sessionId = "session.1", expiresAt = 200 }
				f.world.scene.values[KEY] = sealed(shape.layout, { sessionId = "store.1", lockExpiry = 5 }, data)
				local admitted = f.binding.admit(REQUEST)
				expect(admitted.ok):toBe(true)
				expect(assert(admitted.profile).level):toBe(7)
				expect(f.normalized):toEqual({ data })
				expect(f.held):toEqual({})
				expect(f.binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).ok):toBe(true)
				consulted(f.held, data)
				expect(f.updates.count):toBe(0)
			end
		end)

		it("keeps a lapsed lease while the layout's lock is live and takes it over when the lock lapses", function()
			for _, shape in shapes do
				local f = layoutWorld(shape.layout)
				expect(f.binding.admit(REQUEST).ok):toBe(true)
				local values = f.world.scene.values
				values[KEY] = sealed(shape.layout, { sessionId = "store.9", lockExpiry = 301 }, row())
				expect(f.binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).reason):toBe("lease_held")
				expect(leaseRow(f.world).sessionId):toBe("session.1")
				expect(f.held):toEqual({})
				local playing = row()
				playing.lock = { sessionId = "session.1", expiresAt = 480 }
				values[KEY] = sealed(shape.layout, { sessionId = nil, lockExpiry = 0 }, playing)
				expect(f.binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).reason):toBe("lease_held")
				consulted(f.held, playing)
				values[KEY] = sealed(shape.layout, { sessionId = "store.9", lockExpiry = 301 }, row())
				expect(f.binding.lease.acquire(CHARACTER, "foreign", "foreign", 301, 180).ok):toBe(true)
				expect(leaseRow(f.world).sessionId):toBe("foreign")
				consulted(f.held, row())
			end
		end)

		it("takes over a lapsed lease whose stored lock names no session", function()
			local f = layoutWorld(ProfileLayout.envelope)
			expect(f.binding.admit(REQUEST).ok):toBe(true)
			f.world.scene.values[KEY] = sealed(ProfileLayout.envelope, { sessionId = nil, lockExpiry = 9000 }, row())
			expect(f.binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).ok):toBe(true)
			consulted(f.held, row())
		end)

		it("refuses a value the layout cannot open with the layout's reason and leaves it stored", function()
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
				local f = layoutWorld(case.layout)
				f.world.scene.values[KEY] = case.stored()
				local result = f.binding.admit(REQUEST)
				expect(result.ok):toBe(false)
				expect(result.reason):toBe(case.reason)
				expect(result.profile):toBeNil()
				expect(result.profileInvalid):toBeNil()
				expect(result.releaseReason):toBeNil()
				expect(leaseRow(f.world).sessionId):toBeNil()
				expect(f.world.scene.values[KEY]):toEqual(case.stored())
				expect(f.updates.count):toBe(0)
				expect(f.normalized):toEqual({})
			end
		end)

		it("counts a profile the layout cannot open as a live holder of a lapsed lease", function()
			local f = layoutWorld(ProfileLayout.envelope)
			expect(f.binding.admit(REQUEST).ok):toBe(true)
			local newer = assert(Value.raw(f.world.scene.values[KEY]))
			newer.version = 2
			f.world.scene.values[KEY] = newer
			expect(f.binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).reason):toBe("lease_held")
			expect(leaseRow(f.world).sessionId):toBe("session.1")
			expect(f.held):toEqual({})
			newer.version = 1
			f.world.scene.values[KEY] = newer
			expect(f.binding.lease.acquire(CHARACTER, "foreign", "foreign", 300, 180).ok):toBe(true)
			consulted(f.held, row())
		end)

		it("asks the live-holder hook about an absent profile under a layout as it does without one", function()
			for _, layout in { ProfileLayout.envelope, Accounts.flatLayout } do
				local f = layoutWorld(layout)
				expect(f.binding.lease.acquire(CHARACTER, "first", "first", 10, 180).ok):toBe(true)
				expect(f.binding.lease.acquire(CHARACTER, "next", "next", 300, 180).ok):toBe(true)
				consulted(f.held, "absent")
			end
			local bare = layoutWorld(nil)
			expect(bare.binding.lease.acquire(CHARACTER, "first", "first", 10, 180).ok):toBe(true)
			expect(bare.binding.lease.acquire(CHARACTER, "next", "next", 300, 180).ok):toBe(true)
			consulted(bare.held, "absent")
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
			local empty: ProfileLayout.Layout = {
				read = ProfileLayout.envelope.read,
				write = function(): unknown
					return nil
				end,
			}
			local cases: { { layout: ProfileLayout.Layout, reason: string } } = {
				{ layout = lossy, reason = "layout_invalid" },
				{ layout = throwing, reason = "layout_failed" },
				{ layout = empty, reason = "layout_failed" },
			}
			for _, case in cases do
				local f = layoutWorld(case.layout)
				local result = f.binding.admit(REQUEST)
				expect(result.ok):toBe(false)
				expect(result.reason):toBe(case.reason)
				expect(result.releaseReason):toBeNil()
				expect(f.world.scene.values[KEY]):toBeNil()
				expect(f.updates.count):toBe(0)
				expect(leaseRow(f.world).sessionId):toBeNil()
			end
		end)

		it("opens a concurrent winner's stored value through the layout instead of claiming its own create", function()
			for _, shape in shapes do
				local world = memoryWorld()
				local data = row()
				data.level = 3
				local winner = sealed(shape.layout, { sessionId = "store.2", lockExpiry = 40 }, data)
				local binding = Accounts.admission.binding({
					loadAccount = function(userId: number): unknown
						return world.repository.loadAccount(userId)
					end,
					store = {
						read = world.scene.store.read,
						update = function(updated: string, transform: (unknown) -> unknown)
							if updated == KEY then
								transform(nil)
								world.scene.values[KEY] = winner
							end
							return world.scene.store.update(updated, transform)
						end,
					},
					layout = shape.layout,
					leaseKey = Accounts.leaseKey,
					profiles = Accounts.profiles,
					liveHolder = Accounts.liveHolder,
					clock = function(): number
						return 10
					end,
				})
				local result = binding.admit(REQUEST)
				expect(result.ok):toBe(true)
				expect(assert(result.profile).level):toBe(3)
				expect(world.scene.values[KEY]):toEqual(
					sealed(shape.layout, { sessionId = "store.2", lockExpiry = 40 }, data)
				)
			end
		end)

		it("answers a layout refusal from the profile ports as the admission reason", function()
			for _, reason in
				{ "record_foreign", "record_invalid", "envelope_unsupported", "layout_failed", "layout_invalid" }
			do
				local trace: { string } = {}
				local read = admitter({
					readProfile = function(): unknown
						table.insert(trace, "read")
						return { ok = false, reason = reason }
					end,
				}, trace)(REQUEST)
				expect(read.reason):toBe(reason)
				expect(read.releaseReason):toBeNil()
				expect(trace):toEqual({ "load", "acquire", "read", RELEASE })
				trace = {}
				local made = admitter({
					createProfile = function(): unknown
						table.insert(trace, "create")
						return { ok = false, reason = reason }
					end,
				}, trace)(REQUEST)
				expect(made.reason):toBe(reason)
				expect(trace):toEqual({ "load", "acquire", "read", "create", RELEASE })
				trace = {}
				local reads = 0
				local collided = admitter({
					readProfile = function(): unknown
						reads += 1
						table.insert(trace, "read")
						return { ok = false, reason = if reads == 1 then "not_found" else reason }
					end,
					createProfile = function(): unknown
						table.insert(trace, "create")
						return { ok = false, reason = "already_exists" }
					end,
				}, trace)(REQUEST)
				expect(collided.reason):toBe(reason)
				expect(trace):toEqual({ "load", "acquire", "read", "create", "read", RELEASE })
			end
		end)
	end)
end
