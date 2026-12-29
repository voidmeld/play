--!strict

local Accounts = require("../../tools/fixtures/character-accounts")
local Bdd = require("@verify/src/bdd")
local ProfileAdmission = require("./character-profile-admission")
local Result = require("../kernel/result")
local Spec = require("../../tools/fixtures/spec")
local Store = require("../kernel/store")
local Value = require("../kernel/value")
local Verify = require("@verify/src/core")

type Profile = Accounts.Profile
type Context = Accounts.Context
type Profiles = ProfileAdmission.Profiles<Profile>

local CHARACTER = "character.a"
local OTHER = "character.b"
local REQUEST = { userId = 101, characterId = CHARACTER, sessionId = "session.1", acquisitionId = "acquire.1" }
local RELEASE = "release:" .. CHARACTER .. ":session.1:acquire.1:1"

type Holder = (unknown, number) -> string?
type Overrides = {
	account: unknown?,
	loaded: unknown?,
	acquireLease: ((number, string, string, string) -> unknown)?,
	releaseLease: ((number, string, string, string, number) -> unknown)?,
	readProfile: ((Context) -> unknown)?,
	createProfile: ((Context, Profile) -> unknown)?,
	clock: (() -> number)?,
	profiles: Profiles?,
}

local function committed(characterIds: { string }?): Accounts.State
	local world = Accounts.new()
	for _, characterId in characterIds or { CHARACTER } do
		world.commit(101, characterId, if characterId == CHARACTER then "Example One" else "Example Two")
	end
	return Result.unwrap(world.repository.loadAccount(101))
end

local function unsettled(): Accounts.State
	local world = Accounts.new()
	return (world.begin(101, CHARACTER, "Example One"))
end

local function traced(trace: { string }, step: string, outcome: unknown): (...unknown) -> unknown
	return function(...: unknown): unknown
		table.insert(trace, step)
		return outcome
	end
end

local function leaseFor(patch: { [string]: unknown }?): { [unknown]: unknown }
	return Spec.rawPatch(
		{ characterId = CHARACTER, sessionId = "session.1", acquisitionId = "acquire.1", revision = 1 },
		patch or {}
	)
end

local function requestWith(patch: { [string]: unknown }): { [unknown]: unknown }
	return Spec.rawPatch(REQUEST, patch)
end

local function unblank(): (Profile?, string?)
	return nil, "blank_unavailable"
end

local function profilesWith(context: ((Context?) -> Context?)?, blank: ((Context?, number) -> (Profile?, string?))?)
	return {
		key = Accounts.profiles.key,
		context = context or Accounts.profiles.context,
		normalize = Accounts.profiles.normalize,
		blank = blank or Accounts.profiles.blank,
	}
end

local function admitter(values: Overrides, trace: { string }): ProfileAdmission.Admit<Profile>
	local account = if values.account ~= nil then values.account else committed()
	return Accounts.admission.admitter({
		loadAccount = traced(
			trace,
			"load",
			if values.loaded ~= nil then values.loaded else { ok = true, value = account }
		),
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
		readProfile = values.readProfile or traced(trace, "read", { ok = false, reason = "not_found" }),
		createProfile = values.createProfile or function(_context: Context, profile: Profile): unknown
			table.insert(trace, "create")
			return { ok = true, value = profile }
		end,
		clock = values.clock or Spec.always(10),
		profiles = values.profiles or Accounts.profiles,
	})
end

local function created(): Profile
	return assert(admitter({}, {})(REQUEST).profile)
end

local function withField(profile: Profile, field: string, value: unknown): { [unknown]: unknown }
	return Spec.rawPatch(profile, { [field] = value })
end

local function memoryWorld()
	local world = Accounts.new()
	world.commit(101, CHARACTER, "Example One")
	return world
end

local function bindingOver(world: typeof(Accounts.new()), now: number, store: Store.Port?, holder: Holder?)
	return Accounts.admission.binding({
		loadAccount = function(userId: number): unknown
			return world.repository.loadAccount(userId)
		end,
		store = store or world.scene.store,
		leaseKey = Accounts.leaseKey,
		profiles = Accounts.profiles,
		liveHolder = holder or Accounts.liveHolder,
		clock = Spec.always(now),
	})
end

local function lockedProfile(world: typeof(Accounts.new()), sessionId: string, expiresAt: number)
	local key = assert(Accounts.profiles.key(CHARACTER))
	local lock = { sessionId = sessionId, expiresAt = expiresAt }
	world.scene.values[key] = table.freeze(Spec.rawPatch(world.scene.values[key], { lock = lock }))
end

local function leaseRow(world: typeof(Accounts.new())): { [unknown]: unknown }
	return assert(Value.raw(world.scene.values[Accounts.leaseKey(CHARACTER)]))
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("roblox character-profile-admission requests", function()
		it("seeds a missing profile from the committed seed and keeps the acquired lease", function()
			local trace: { string } = {}
			local result = admitter({}, trace)(REQUEST)
			expect(result.ok):toBe(true)
			expect(result.lease):toEqual(leaseFor())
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
			Spec.is(profile.name, "Example One", profile.realmId, "red")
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
			Spec.is(run(REQUEST).ok, true, run(REQUEST).ok, true)
			expect(trace):toEqual({ "load", "acquire", "read", "create", "load", "acquire", "read" })
		end)

		it("refuses another character's stored profile and releases, while that character admits", function()
			local account = committed({ CHARACTER, OTHER })
			local requestB = requestWith({ characterId = OTHER })
			local storedB = assert(admitter({ account = account }, {})(requestB).profile)
			local trace: { string } = {}
			local function admitB(request: unknown)
				local reading = traced(trace, "read", { ok = true, value = storedB })
				return admitter({ account = account, readProfile = reading }, trace)(request)
			end
			expect(admitB(REQUEST).reason):toBe("profile_mismatch")
			expect(trace):toEqual({ "load", "acquire", "read", RELEASE })
			trace = {}
			expect(admitB(requestB).ok):toBe(true)
			expect(trace):toEqual({ "load", "acquire", "read" })
		end)

		it("refuses unowned and unsettled selections before any lease", function()
			local cases: { { overrides: Overrides, request: unknown, reason: string } } = {
				{ overrides = {}, request = requestWith({ characterId = OTHER }), reason = "character_unowned" },
				{
					overrides = { account = Accounts.accounts.empty(101) },
					request = REQUEST,
					reason = "character_unowned",
				},
				{ overrides = { account = unsettled() }, request = REQUEST, reason = "selection_invalid" },
			}
			for _, case in cases do
				local trace: { string } = {}
				local refused = admitter(case.overrides, trace)(case.request)
				Spec.is(refused.reason, case.reason, refused.lease, nil)
				expect(trace):toEqual({ "load" })
			end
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
				loadAccount = traced(trace, "load", { ok = true, value = account }),
				acquireLease = traced(trace, "acquire", { ok = false, reason = "lease_held" }),
				releaseLease = Spec.always({ ok = true }),
				readProfile = Spec.always({ ok = false, reason = "not_found" }),
				createProfile = Spec.always({ ok = false, reason = "store_failure" }),
				clock = Spec.always(10),
				profiles = Accounts.profiles,
			})
			expect(admit(REQUEST).reason):toBe("selection_invalid")
			expect(trace):toEqual({ "load" })
		end)

		it("admits on a held account of the same user without loading one", function()
			local trace: { string } = {}
			local request = requestWith({ account = committed() })
			local checked = assert(Accounts.admission.validateRequest(request))
			Spec.is(checked.account, request.account, admitter({}, trace)(request).ok, true)
			expect(trace):toEqual({ "acquire", "read", "create" })
		end)

		it("refuses a held account that is not this user's with the reason a load would give", function()
			local other = Accounts.new()
			other.commit(202, CHARACTER, "Example One")
			local foreign = Result.unwrap(other.repository.loadAccount(202))
			for _, held in { foreign, Accounts.accounts.empty(202), {}, true, "account", false } do
				local trace: { string } = {}
				local refused = admitter({}, trace)(requestWith({ account = held }))
				Spec.is(refused.reason, "account_invalid", refused.lease, nil)
				expect(trace):toEqual({})
				expect(admitter({ account = held }, trace)(REQUEST).reason):toBe(refused.reason)
				expect(trace):toEqual({ "load" })
			end
		end)

		it("refuses malformed requests and failed account reads before any lease", function()
			local trace: { string } = {}
			local run = admitter({}, trace)
			expect(run({}).reason):toBe("request_invalid")
			local patches: { { [string]: unknown } } = { { userId = 0 }, { characterId = "" }, { extra = true } }
			for _, patch in patches do
				expect(run(requestWith(patch)).reason):toBe("request_invalid")
			end
			expect(trace):toEqual({})
			for _, loaded in { { ok = false, reason = "store_failure" }, { ok = true }, "broken" } do
				expect(admitter({ loaded = loaded }, trace)(REQUEST).reason):toBe("account_read_failed")
			end
			expect(trace):toEqual({ "load", "load", "load" })
		end)
	end)

	describe("roblox character-profile-admission leases", function()
		it("rejects a refused, malformed or foreign lease without a release", function()
			local refusedLeases: { unknown } = {
				{ ok = false, reason = "held" },
				{ ok = true, value = {} },
				{ ok = true, value = leaseFor({ extra = true }) },
				{ ok = true, value = leaseFor({ sessionId = "session.2" }) },
			}
			for _, lease in refusedLeases do
				local trace: { string } = {}
				local result = admitter({ acquireLease = traced(trace, "acquire", lease) }, trace)(REQUEST)
				Spec.is(result.ok, false, result.lease, nil)
				expect(trace):toEqual({ "load", "acquire" })
			end
			local held = Spec.always({ ok = false, reason = "lease_held" })
			expect(admitter({ acquireLease = held }, {})(REQUEST).reason):toBe("lease_held")
		end)

		it("withholds an invalid context and keeps the exact lease when its release fails", function()
			local trace: { string } = {}
			local result = admitter({
				profiles = profilesWith(Spec.none),
				releaseLease = function(_userId, characterId, sessionId, acquisitionId, revision): unknown
					table.insert(trace, `release:{characterId}:{sessionId}:{acquisitionId}:{revision}`)
					return { ok = false, reason = "store_failure" }
				end,
			}, trace)(REQUEST)
			Spec.is(result.reason, "context_invalid", result.releaseReason, "release_failed")
			Spec.is(result.context, nil, result.profile, nil)
			expect(assert(result.lease).revision):toBe(1)
			expect(trace):toEqual({ "load", "acquire", RELEASE })
		end)

		it("releases exactly once on every failure after the lease is held", function()
			local broken = { ok = false, reason = "store_failed" }
			local cases: { { reason: string, overrides: Overrides } } = {
				{ reason = "clock_invalid", overrides = { clock = Spec.always(-1) } },
				{ reason = "profile_projection_failed", overrides = { profiles = profilesWith(nil, unblank) } },
				{ reason = "profile_create_failed", overrides = { createProfile = Spec.always(broken) } },
			}
			local reads: { unknown } =
				{ broken, { ok = false, reason = "broken" }, { ok = false, reason = "not_found", extra = true } }
			for _, read in reads do
				table.insert(cases, { reason = "profile_read_failed", overrides = { readProfile = Spec.always(read) } })
			end
			for _, case in cases do
				local trace: { string } = {}
				local result = admitter(case.overrides, trace)(REQUEST)
				Spec.is(result.reason, case.reason, result.releaseReason, nil)
				local releases = 0
				for _, step in trace do
					if step == RELEASE then
						releases += 1
					end
				end
				Spec.is(releases, 1, trace[#trace], RELEASE)
			end
		end)

		it("rereads only an already_exists collision and never converts it into a create", function()
			local trace: { string } = {}
			local exists = { ok = false, reason = "already_exists" }
			local result = admitter({ createProfile = traced(trace, "create", exists) }, trace)(REQUEST)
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
				createProfile = traced(trace, "create", exists),
			}, trace)(REQUEST)
			expect(result.ok):toBe(true)
			Spec.equal(result.profile, winner, trace, { "load", "acquire", "read", "create", "read" })
		end)
	end)

	describe("roblox character-profile-admission stored profiles", function()
		local function admitStored(stored: unknown)
			local trace: { string } = {}
			local reading = traced(trace, "read", { ok = true, value = stored })
			local result = admitter({ readProfile = reading }, trace)(REQUEST)
			expect(trace):toEqual({ "load", "acquire", "read", RELEASE })
			return result
		end

		it("refuses a record below the readable floor without changing it and releases", function()
			local stored = withField(created(), "version", 1)
			local before = table.clone(stored)
			local result = admitStored(stored)
			Spec.is(result.reason, "profile_invalid", result.profile, nil)
			Spec.equal(result.profileInvalid, { reason = "below_floor", field = "version" }, stored, before)
		end)

		it("reports the unknown field of a current record and releases without admission", function()
			local result = admitStored(withField(created(), "futureField", true))
			expect(result.reason):toBe("profile_invalid")
			expect(result.profileInvalid):toEqual({ reason = "unknown_field", field = "futureField" })
		end)

		it("refuses a stored profile that drifted from its committed seed", function()
			local drifts: { { field: string, value: unknown } } = {
				{ field = "name", value = "Renamed" },
				{ field = "classId", value = "ranger" },
				{ field = "userId", value = 202 },
			}
			for _, drift in drifts do
				local stored = withField(created(), drift.field, drift.value)
				expect(admitStored(stored).reason):toBe("profile_mismatch")
			end
		end)

		it("carries a selection only from a settled account whose one seed matches the profile", function()
			local account = committed()
			local profile = created()
			expect(Accounts.admission.carrier(account, profile)):toEqual({ userId = 101, characterId = CHARACTER })
			local function rejected(rawAccount: unknown, rawProfile: unknown, reason: string)
				local carried, refusal = Accounts.admission.carrier(rawAccount, rawProfile)
				Spec.is(carried, nil, refusal, reason)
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
			Spec.is(profile.characterId, CHARACTER, leaseRow(world).expiresAt, 190)
			local revision = assert(admitted.lease).revision
			local competing = requestWith({ sessionId = "foreign", acquisitionId = "foreign" })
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
			local binding = bindingOver(world, 300, nil, function(): string?
				error("holder unavailable")
			end)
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
			local binding = bindingOver(world, 300, port)
			expect(binding.admit(REQUEST).ok):toBe(true)
			lockedProfile(world, "session.1", 200)
			Spec.is(binding.lease.acquire(CHARACTER, "next", "next", 600, 180).ok, true, reads > 0, true)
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
			local nextArrival = binding.admit(requestWith({ sessionId = "server.2", acquisitionId = "arrival.2" }))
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
			local binding = bindingOver(world, 10, {
				read = function(read: string)
					return if read == key then Result.fail("store_failure") else world.scene.store.read(read)
				end,
				update = world.scene.store.update,
			})
			local result = binding.admit(REQUEST)
			Spec.is(result.reason, "profile_read_failed", result.releaseReason, nil)
			Spec.is(leaseRow(world).sessionId, nil, world.scene.values[key], nil)
		end)

		it("returns a concurrent winner's profile instead of claiming its own create", function()
			local world = memoryWorld()
			local key = assert(Accounts.profiles.key(CHARACTER))
			local winner = created()
			local binding = bindingOver(world, 10, {
				read = world.scene.store.read,
				update = function(updated: string, transform: (unknown) -> unknown)
					if updated == key then
						transform(nil)
						world.scene.values[key] = winner
					end
					return world.scene.store.update(updated, transform)
				end,
			})
			local result = binding.admit(REQUEST)
			expect(result.ok):toBe(true)
			Spec.equal(result.profile, winner, world.scene.values[key], winner)
		end)
	end)
end
